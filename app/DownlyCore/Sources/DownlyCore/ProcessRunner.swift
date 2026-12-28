import Darwin
import Foundation
import Synchronization

/// De qual saída veio uma linha.
enum OutputChannel: Sendable {
    case stdout, stderr
}

/// Resultado de um processo que terminou.
struct ProcessResult: Sendable {
    var exitCode: Int32
    var wasSignaled: Bool
    /// Toda a saída padrão, quando pedida (`collectStdout`).
    var stdout: Data
    /// O fim da saída de erro (até 64 KB), para classificar falhas.
    var stderr: String
}

/// Executa uma ferramenta com `Process` e lista de argumentos (nunca uma string de shell),
/// lendo stdout e stderr o tempo todo para o pipe não encher e travar.
///
/// Cancelar a `Task` encerra o processo e todos os descendentes (o yt-dlp abre ffmpeg e deno)
/// e só devolve `CancellationError` depois que todos morreram.
enum ProcessRunner {
    static func run(
        _ executable: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectory: URL? = nil,
        collectStdout: Bool = false,
        onLine: (@Sendable (OutputChannel, String) -> Void)? = nil
    ) async throws -> ProcessResult {
        try Task.checkCancellation()
        let child = ChildProcess(
            executable: executable, arguments: arguments,
            environment: environment, currentDirectory: currentDirectory
        )
        let collector = OutputCollector(collectStdout: collectStdout, onLine: onLine)

        defer { ProcessRegistry.shared.remove(child) }

        let result: ProcessResult
        do {
            result = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    child.start(collector: collector) { outcome in
                        continuation.resume(with: outcome)
                    }
                }
            } onCancel: {
                child.terminateTree()
            }
        } catch {
            await child.waitForTermination()
            throw error
        }
        if Task.isCancelled || child.wasKilled {
            // Pausar e cancelar só terminam quando a árvore inteira morreu: uma retomada logo
            // em seguida não pode encontrar um ffmpeg antigo escrevendo no mesmo arquivo.
            await child.waitForTermination()
            throw CancellationError()
        }
        return result
    }
}

/// Junta a saída em linhas (separadas por `\n` ou `\r`) e guarda o que for pedido.
final class OutputCollector: Sendable {
    private struct State {
        var stdout = Data()
        var stderrTail = Data()
        var pending: [OutputChannel: Data] = [.stdout: Data(), .stderr: Data()]
    }

    private let collectStdout: Bool
    private let onLine: (@Sendable (OutputChannel, String) -> Void)?
    private let state = Mutex(State())
    private static let stderrLimit = 64 * 1024

    init(collectStdout: Bool, onLine: (@Sendable (OutputChannel, String) -> Void)?) {
        self.collectStdout = collectStdout
        self.onLine = onLine
    }

    func append(_ data: Data, from stream: OutputChannel) {
        let lines: [String] = state.withLock { s in
            if stream == .stdout, collectStdout { s.stdout.append(data) }
            if stream == .stderr {
                s.stderrTail.append(data)
                if s.stderrTail.count > Self.stderrLimit {
                    s.stderrTail.removeFirst(s.stderrTail.count - Self.stderrLimit)
                }
            }
            guard onLine != nil else { return [] }
            var buffer = s.pending[stream]! + data
            var lines: [String] = []
            while let i = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let line = buffer[buffer.startIndex..<i]
                if !line.isEmpty { lines.append(String(decoding: line, as: UTF8.self)) }
                buffer = Data(buffer[buffer.index(after: i)...])
            }
            s.pending[stream] = buffer
            return lines
        }
        for line in lines { onLine?(stream, line) }
    }

    func flush(_ stream: OutputChannel) {
        let rest: String? = state.withLock { s in
            guard let data = s.pending[stream], !data.isEmpty else { return nil }
            s.pending[stream] = Data()
            return String(decoding: data, as: UTF8.self)
        }
        if let rest, onLine != nil { onLine?(stream, rest) }
    }

    func result(exitCode: Int32, signaled: Bool) -> ProcessResult {
        state.withLock { s in
            ProcessResult(exitCode: exitCode, wasSignaled: signaled, stdout: s.stdout,
                          stderr: String(decoding: s.stderrTail, as: UTF8.self))
        }
    }
}

/// Um processo filho com encerramento da árvore inteira.
final class ChildProcess: @unchecked Sendable {
    // `Process` não é Sendable; todo acesso mutável passa pelo `lock`.
    private let process = Process()
    private let lock = NSLock()
    private var started = false
    private var finished = false
    private var killRequested = false
    private var remaining = 3
    private var exit: (code: Int32, signaled: Bool) = (0, false)
    private var completion: (@Sendable (Result<ProcessResult, any Error>) -> Void)?
    private var collector: OutputCollector?
    /// A raiz (PID + hora de início) e o grupo de processos dela, guardados ao iniciar.
    private var root: ProcessTree.Identity?
    private var group: pid_t?
    private var terminator: TreeTerminator?

    /// Tempo que a árvore tem para sair com SIGTERM antes do SIGKILL.
    static let terminationGrace: TimeInterval = 3

    init(executable: URL, arguments: [String], environment: [String: String], currentDirectory: URL?) {
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        process.standardInput = FileHandle.nullDevice
    }

    var wasKilled: Bool {
        lock.withLock { killRequested }
    }

    var executablePath: String { process.executableURL?.path ?? "" }

    func start(collector: OutputCollector, completion: @escaping @Sendable (Result<ProcessResult, any Error>) -> Void) {
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err

        lock.lock()
        self.collector = collector
        self.completion = completion
        if killRequested {
            lock.unlock()
            completion(.failure(CancellationError()))
            return
        }

        for (pipe, stream) in [(out, OutputChannel.stdout), (err, OutputChannel.stderr)] {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    collector.flush(stream)
                    self?.partDone()
                } else {
                    collector.append(data, from: stream)
                }
            }
        }
        process.terminationHandler = { [weak self] p in
            guard let self else { return }
            self.lock.withLock { self.exit = (p.terminationStatus, p.terminationReason == .uncaughtSignal) }
            self.partDone()
            // Se um neto herdou o pipe e não fechou, não espera para sempre.
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [weak self] in
                self?.forceFinish(out: out, err: err)
            }
        }

        do {
            try process.run()
            started = true
            // O `Process` põe cada filho num grupo de processos próprio (pgid = pid), e os netos
            // herdam o grupo. Ele continua valendo depois que a raiz morre e os netos passam
            // para o launchd, por isso é a referência para achar a árvore, não o ppid.
            let pid = process.processIdentifier
            root = ProcessTree.entry(pid).map { ProcessTree.Identity(pid: pid, start: $0.start) }
            group = getpgid(pid) == pid ? pid : nil
            lock.unlock()
            ProcessRegistry.shared.add(self)
        } catch {
            for pipe in [out, err] { pipe.fileHandleForReading.readabilityHandler = nil }
            finished = true
            lock.unlock()
            completion(.failure(DownlyError.toolMissing(tool: process.executableURL?.lastPathComponent ?? "ferramenta")))
        }
    }

    private func partDone() {
        lock.lock()
        remaining -= 1
        guard remaining == 0, !finished else { lock.unlock(); return }
        finished = true
        let completion = self.completion
        let result = collector?.result(exitCode: exit.code, signaled: exit.signaled)
        lock.unlock()
        if let result { completion?(.success(result)) }
    }

    private func forceFinish(out: Pipe, err: Pipe) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        lock.unlock()
        for pipe in [out, err] {
            pipe.fileHandleForReading.readabilityHandler = nil
        }
        lock.lock()
        remaining = 1
        lock.unlock()
        partDone()
    }

    /// Começa a encerrar o processo e todos os descendentes: SIGTERM e, depois de
    /// `terminationGrace`, SIGKILL. Não espera; veja `waitForTermination`.
    func terminateTree() {
        _ = beginTermination(grace: Self.terminationGrace)
    }

    /// Para o fechamento do app: encerra e espera até `grace` segundos (mais um pouco para o SIGKILL).
    func terminateTreeAndWait(grace: TimeInterval) {
        beginTermination(grace: grace)?.wait(timeout: grace + 2)
    }

    /// Espera a árvore inteira morrer, se o encerramento foi pedido.
    func waitForTermination() async {
        let terminator = lock.withLock { self.terminator }
        await terminator?.wait()
    }

    /// Marca o pedido de encerramento e começa (ou apressa) o encerramento da árvore.
    @discardableResult
    private func beginTermination(grace: TimeInterval) -> TreeTerminator? {
        lock.lock()
        defer { lock.unlock() }
        killRequested = true
        // Ainda não começou: `start` vê o pedido e não abre o processo.
        guard started else { return nil }
        if let terminator {
            terminator.hasten(grace: grace)
            return terminator
        }
        guard root != nil || group != nil else { return nil }
        let terminator = TreeTerminator(root: root, group: group, grace: grace)
        self.terminator = terminator
        terminator.start()
        return terminator
    }
}

/// Todos os processos filhos vivos, para encerrar quando o app fecha.
final class ProcessRegistry: Sendable {
    static let shared = ProcessRegistry()
    private let children = Mutex<[ObjectIdentifier: ChildProcess]>([:])

    func add(_ child: ChildProcess) {
        children.withLock { $0[ObjectIdentifier(child)] = child }
    }

    func remove(_ child: ChildProcess) {
        _ = children.withLock { $0.removeValue(forKey: ObjectIdentifier(child)) }
    }

    var running: [ChildProcess] {
        children.withLock { Array($0.values) }
    }
}

/// Limpeza de processos para o ciclo de vida do app.
public enum ProcessCleanup {
    /// Chame em `applicationWillTerminate`: encerra yt-dlp, ffmpeg e deno que este app abriu
    /// (com os descendentes, inclusive os que já perderam o pai): SIGTERM, SIGKILL em quem
    /// sobrar depois de 2 s, e espera todos morrerem (no máximo 4 s). Os parciais ficam.
    public static func terminateAllRunning() {
        let children = ProcessRegistry.shared.running
        DispatchQueue.concurrentPerform(iterations: children.count) { i in
            children[i].terminateTreeAndWait(grace: 2)
        }
    }

    /// Chame ao abrir o app: encerra ferramentas que ficaram órfãs de uma execução anterior
    /// (app forçado a fechar). Só toca em processos cujo executável está nas pastas dadas
    /// e cujo pai já morreu.
    public static func terminateOrphans(inside folders: [URL]) {
        // realpath, como o proc_pidpath devolve (/private/var/…, não /var/…).
        let prefixes = folders.compactMap { folder -> String? in
            guard let real = realpath(folder.path, nil) else { return nil }
            defer { free(real) }
            return String(cString: real) + "/"
        }
        for entry in ProcessTree.snapshot() where entry.ppid == 1 && !entry.isZombie {
            guard let path = ProcessTree.executablePath(entry.pid),
                  prefixes.contains(where: { path.hasPrefix($0) })
            else { continue }
            ProcessTree.terminate(root: entry.pid, grace: 2)
        }
    }
}

/// Árvore de processos lida com `sysctl`.
enum ProcessTree {
    struct Entry: Hashable {
        var pid: pid_t
        var ppid: pid_t
        var pgid: pid_t
        /// Hora de início em microssegundos: junto com o PID, identifica o processo
        /// mesmo que o PID seja reaproveitado depois.
        var start: Int64
        var isZombie: Bool

        var identity: Identity { Identity(pid: pid, start: start) }
    }

    /// Um processo: PID e hora de início. Dois processos nunca têm os dois iguais.
    struct Identity: Hashable {
        var pid: pid_t
        var start: Int64
    }

    static func snapshot() -> [Entry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        return procs.prefix(size / stride).map(Entry.init)
    }

    /// Um processo só, lido agora.
    static func entry(_ pid: pid_t) -> Entry? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        return Entry(info)
    }

    /// O processo e todos os descendentes, do mais velho para o mais novo.
    static func tree(root: pid_t, in entries: [Entry]) -> [Entry] {
        let byParent = Dictionary(grouping: entries, by: \.ppid)
        guard let rootEntry = entries.first(where: { $0.pid == root }) else { return [] }
        var result = [rootEntry]
        var queue = [root]
        while let pid = queue.popLast() {
            for child in byParent[pid] ?? [] where child.pid != pid {
                result.append(child)
                queue.append(child.pid)
            }
        }
        return result
    }

    /// Os processos vivos que pertencem à árvore, sem depender de quem é o pai agora:
    /// a raiz (mesma hora de início), os já conhecidos que continuam sendo o mesmo processo,
    /// os filhos deles e os membros do grupo da raiz que nasceram depois dela.
    /// Um PID reaproveitado tem outra hora de início e fica de fora.
    static func members(root: Identity?, group: pid_t?, known: Set<Identity>, in entries: [Entry]) -> Set<Identity> {
        let alive = entries.filter { !$0.isZombie }
        let current = Set(alive.map(\.identity))
        var result = known.intersection(current)
        if let root, current.contains(root) { result.insert(root) }
        var changed = true
        while changed {
            changed = false
            let starts = Dictionary(result.map { ($0.pid, $0.start) }, uniquingKeysWith: max)
            for e in alive where !result.contains(e.identity) {
                let childOfMember = starts[e.ppid].map { e.start >= $0 } ?? false
                let inGroup = group.map { e.pgid == $0 && e.start >= (root?.start ?? .max) } ?? false
                if childOfMember || inGroup {
                    result.insert(e.identity)
                    changed = true
                }
            }
        }
        return result
    }

    /// Encerra a árvore sem esperar (órfãos ao abrir o app).
    static func terminate(root pid: pid_t, grace: TimeInterval) {
        guard let entry = entry(pid), !entry.isZombie else { return }
        TreeTerminator(root: entry.identity, group: entry.pgid == pid ? pid : nil, grace: grace).start()
    }

    /// Manda o sinal só se o PID ainda é o mesmo processo: mesma hora de início e mesmo
    /// executável visto na última leitura da árvore.
    @discardableResult
    static func signal(_ identity: Identity, expectedPath: String?, _ sig: Int32) -> Bool {
        guard let now = entry(identity.pid), now.start == identity.start, !now.isZombie,
              executablePath(identity.pid) == expectedPath
        else { return false }
        return kill(identity.pid, sig) == 0
    }

    static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard n > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

extension ProcessTree.Entry {
    init(_ p: kinfo_proc) {
        let t = p.kp_proc.p_un.__p_starttime
        self.init(pid: p.kp_proc.p_pid, ppid: p.kp_eproc.e_ppid, pgid: p.kp_eproc.e_pgid,
                  start: Int64(t.tv_sec) * 1_000_000 + Int64(t.tv_usec),
                  isZombie: Int32(p.kp_proc.p_stat) == SZOMB)
    }
}

/// Encerra uma árvore de processos e só dá o trabalho por concluído quando todos morreram.
///
/// A cada 20 ms relê a árvore (`ProcessTree.members`), manda SIGTERM a quem aparecer e, passado
/// o prazo, SIGKILL a quem sobrar. Cada sinal confere antes PID, hora de início e executável,
/// então um processo alheio que pegou um PID reaproveitado nunca é tocado.
final class TreeTerminator: @unchecked Sendable {
    private let root: ProcessTree.Identity?
    private let group: pid_t?
    private let lock = NSLock()
    private var killAt: Date
    private var finished = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let done = DispatchGroup()

    /// Depois do SIGKILL, quanto tempo esperar por um processo preso no kernel antes de desistir.
    static let killTimeout: TimeInterval = 10

    init(root: ProcessTree.Identity?, group: pid_t?, grace: TimeInterval) {
        self.root = root
        self.group = group
        killAt = Date().addingTimeInterval(grace)
        done.enter()
    }

    func start() {
        DispatchQueue.global(qos: .userInitiated).async { self.loop() }
    }

    /// Antecipa o SIGKILL (fechamento do app com prazo menor).
    func hasten(grace: TimeInterval) {
        lock.withLock { killAt = min(killAt, Date().addingTimeInterval(grace)) }
    }

    var isFinished: Bool { lock.withLock { finished } }

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow: Bool = lock.withLock {
                if finished { return true }
                waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    @discardableResult
    func wait(timeout: TimeInterval) -> Bool {
        done.wait(timeout: .now() + timeout) == .success
    }

    private func loop() {
        var known: Set<ProcessTree.Identity> = []
        var paths: [ProcessTree.Identity: String?] = [:]
        var termSent: Set<ProcessTree.Identity> = []
        while true {
            known = ProcessTree.members(root: root, group: group, known: known, in: ProcessTree.snapshot())
            if known.isEmpty { break }
            let killAt = lock.withLock { self.killAt }
            let now = Date()
            if now.timeIntervalSince(killAt) > Self.killTimeout { break }
            for member in known {
                paths[member] = ProcessTree.executablePath(member.pid)
                if !termSent.contains(member) {
                    termSent.insert(member)
                    ProcessTree.signal(member, expectedPath: paths[member] ?? nil, SIGTERM)
                }
                if now >= killAt {
                    ProcessTree.signal(member, expectedPath: paths[member] ?? nil, SIGKILL)
                }
            }
            paths = paths.filter { known.contains($0.key) }
            usleep(20_000)
        }
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            finished = true
            defer { self.waiters = [] }
            return self.waiters
        }
        for waiter in waiters { waiter.resume() }
        done.leave()
    }
}
