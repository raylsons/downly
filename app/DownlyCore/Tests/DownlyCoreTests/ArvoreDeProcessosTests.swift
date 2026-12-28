import Darwin
import Synchronization
import Foundation

import Testing
@testable import DownlyCore

/// Defeito 5 da revisão 5B: um neto que ignora SIGTERM e passa para o launchd quando o pai
/// morre escapava do SIGKILL, e a pausa terminava com ele ainda escrevendo.
///
/// As árvores usam `/bin/sh -c` com textos fixos; o neto faz `trap '' TERM` antes do `exec`,
/// então o `sleep` herda o SIGTERM ignorado, como um ffmpeg ocupado terminando de escrever.
extension ComProcessos {
@Suite("Árvore de processos (revisão 5B, defeito 5)")
struct ArvoreDeProcessosTests {
    static let ambiente = ["PATH": "/usr/bin:/bin"]
    static let sh = URL(fileURLWithPath: "/bin/sh")

    /// Raiz que morre com SIGTERM; o neto ignora SIGTERM e herda o pipe de saída.
    static let netoTeimoso = "(trap '' TERM; exec /bin/sleep 60) & echo $!; wait"

    /// O processo existe e não é zumbi (um zumbi já morreu, só falta o launchd recolher).
    static func vivo(_ id: ProcessTree.Identity) -> Bool {
        guard let e = ProcessTree.entry(id.pid), e.start == id.start else { return false }
        return !e.isZombie
    }

    static func identidade(_ linha: String) -> ProcessTree.Identity? {
        guard let pid = pid_t(linha.trimmingCharacters(in: .whitespaces)), let e = ProcessTree.entry(pid) else { return nil }
        return e.identity
    }

    /// Roda o script e guarda os PIDs que ele imprimir.
    static func rodar(_ script: String, pids: PIDsVistos) -> Task<ProcessResult, any Error> {
        Task {
            try await ProcessRunner.run(sh, arguments: ["-c", script], environment: ambiente) { _, linha in
                if let id = identidade(linha) { pids.guardar(id) }
            }
        }
    }

    @Test("Cancelar só termina quando o neto que ignora SIGTERM também morreu")
    func netoQueIgnoraSIGTERM() async throws {
        let pids = PIDsVistos()
        let tarefa = Self.rodar(Self.netoTeimoso, pids: pids)
        try await esperar("o neto aparecer") { !pids.todos.isEmpty }
        let neto = pids.todos[0]
        #expect(Self.vivo(neto))

        let inicio = Date()
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        // Nenhuma espera aqui: quando o cancelamento volta, a árvore já morreu.
        #expect(!Self.vivo(neto), "o neto continuou vivo depois de o cancelamento terminar")
        #expect(Date().timeIntervalSince(inicio) < ChildProcess.terminationGrace + 2)
        if Self.vivo(neto) { kill(neto.pid, SIGKILL) }
    }

    @Test("Filho morto antes do neto: o neto já adotado pelo launchd também é encerrado")
    func filhoMortoAntes() async throws {
        let pids = PIDsVistos()
        // O filho abre o neto (sem herdar o pipe) e sai na hora; a raiz continua.
        let script = "/bin/sh -c '(trap \"\" TERM; exec /bin/sleep 60) </dev/null >/dev/null 2>&1 & echo $!'; /bin/sleep 60"
        let tarefa = Self.rodar(script, pids: pids)
        try await esperar("o neto aparecer") { !pids.todos.isEmpty }
        let neto = pids.todos[0]
        try await esperar("o neto passar para o launchd") { ProcessTree.entry(neto.pid)?.ppid == 1 }

        tarefa.cancel()
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        #expect(!Self.vivo(neto), "o neto órfão continuou vivo")
        if Self.vivo(neto) { kill(neto.pid, SIGKILL) }
    }

    @Test("Pausar e continuar logo em seguida: a pausa só aparece com a árvore morta, e só um processo escreve")
    func retomadaImediata() async throws {
        let motor = MotorDeProcessos()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 1)
        let pedido = pedidos(1)[0]
        await fila.enqueue([pedido])
        try await esperar("o primeiro neto aparecer") { motor.netos.todos.count == 1 }
        let primeiro = motor.netos.todos[0]

        await fila.pause(pedido.id)
        try await esperar("pausar") { if case .paused = await fila.estado(pedido.id) { true } else { false } }
        #expect(!Self.vivo(primeiro), "pausado com o neto antigo ainda vivo")

        await fila.resume(pedido.id)
        try await esperar("o segundo neto aparecer") { motor.netos.todos.count == 2 }
        let segundo = motor.netos.todos[1]
        #expect(Self.vivo(segundo))
        #expect(!Self.vivo(primeiro))

        await fila.cancel(pedido.id)
        try await esperar("cancelar") { await fila.estado(pedido.id) == .cancelled }
        #expect(!Self.vivo(segundo), "cancelado com o neto ainda vivo")
        for id in [primeiro, segundo] where Self.vivo(id) { kill(id.pid, SIGKILL) }
    }

    @Test("Sair do app logo depois de pausar: encerra o neto que sobrou, mesmo com a raiz já morta")
    func saidaDoAppDepoisDePausar() async throws {
        let pids = PIDsVistos()
        let tarefa = Self.rodar("echo $$; " + Self.netoTeimoso, pids: pids)
        try await esperar("a raiz e o neto aparecerem") { pids.todos.count == 2 }
        let (raiz, neto) = (pids.todos[0], pids.todos[1])

        tarefa.cancel()
        try await esperar("a raiz morrer") { !Self.vivo(raiz) }
        #expect(Self.vivo(neto))
        // applicationWillTerminate chega no meio da pausa.
        ProcessCleanup.terminateAllRunning()
        #expect(!Self.vivo(neto), "o app fechou deixando o neto vivo")
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        #expect(ProcessRegistry.shared.running.isEmpty)
        if Self.vivo(neto) { kill(neto.pid, SIGKILL) }
    }

    @Test("Sair do app com tudo rodando: o neto que ignora SIGTERM morre dentro do prazo")
    func saidaDoApp() async throws {
        let pids = PIDsVistos()
        let tarefa = Self.rodar(Self.netoTeimoso, pids: pids)
        try await esperar("o neto aparecer") { !pids.todos.isEmpty }
        let neto = pids.todos[0]
        let inicio = Date()
        ProcessCleanup.terminateAllRunning()
        #expect(Date().timeIntervalSince(inicio) < 4.5)
        #expect(!Self.vivo(neto))
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        if Self.vivo(neto) { kill(neto.pid, SIGKILL) }
    }

    @Test("Processo alheio e PID reaproveitado nunca recebem sinal")
    func processoAlheio() async throws {
        // Um processo nosso, mas fora de qualquer árvore do ProcessRunner.
        let alheio = Process()
        alheio.executableURL = URL(fileURLWithPath: "/bin/sleep")
        alheio.arguments = ["60"]
        try alheio.run()
        defer { if alheio.isRunning { alheio.terminate() } }
        let id = try #require(ProcessTree.entry(alheio.processIdentifier)).identity
        let caminho = ProcessTree.executablePath(id.pid)

        // Mesmo PID com outra hora de início: é o que acontece quando o PID é reaproveitado.
        #expect(!ProcessTree.signal(ProcessTree.Identity(pid: id.pid, start: id.start - 1), expectedPath: caminho, SIGKILL))
        // Mesmo PID e hora, outro executável.
        #expect(!ProcessTree.signal(id, expectedPath: "/bin/outro", SIGKILL))
        #expect(Self.vivo(id))

        // Uma árvore cancelada perto dele não o atinge.
        let pids = PIDsVistos()
        let tarefa = Self.rodar(Self.netoTeimoso, pids: pids)
        try await esperar("o neto aparecer") { !pids.todos.isEmpty }
        tarefa.cancel()
        _ = try? await tarefa.value
        #expect(Self.vivo(id), "o encerramento da árvore atingiu um processo alheio")

        // Com a identidade certa, o sinal vai.
        #expect(ProcessTree.signal(id, expectedPath: caminho, SIGKILL))
        // Sem waitUntilExit: numa thread do pool cooperativo ele pode não voltar.
        try await esperar("o alheio morrer") { !Self.vivo(id) }
    }

    @Test("Quem entra na árvore: grupo da raiz, filhos dos conhecidos; PID reaproveitado fica de fora")
    func membros() {
        let raiz = ProcessTree.Identity(pid: 500, start: 1_000)
        func e(_ pid: pid_t, pai: pid_t, grupo: pid_t, inicio: Int64, zumbi: Bool = false) -> ProcessTree.Entry {
            ProcessTree.Entry(pid: pid, ppid: pai, pgid: grupo, start: inicio, isZombie: zumbi)
        }
        let entradas = [
            e(500, pai: 1, grupo: 500, inicio: 1_000, zumbi: true), // raiz morta, ainda não recolhida
            e(501, pai: 1, grupo: 500, inicio: 1_100),              // neto adotado pelo launchd, mesmo grupo
            e(502, pai: 501, grupo: 777, inicio: 1_200),            // bisneto que mudou de grupo
            e(503, pai: 1, grupo: 500, inicio: 900),                // no grupo, mas mais velho que a raiz
            e(504, pai: 1, grupo: 504, inicio: 2_000),              // alheio com o PID de um que morreu
            e(505, pai: 88, grupo: 88, inicio: 1_500),              // alheio qualquer
        ]
        let conhecidos: Set = [ProcessTree.Identity(pid: 504, start: 1_050)]
        let membros = ProcessTree.members(root: raiz, group: 500, known: conhecidos, in: entradas)
        #expect(membros == [ProcessTree.Identity(pid: 501, start: 1_100), ProcessTree.Identity(pid: 502, start: 1_200)])
    }
}
}

/// Motor que abre uma árvore de verdade (raiz que morre com SIGTERM, neto que ignora) e
/// guarda o neto de cada execução.
final class MotorDeProcessos: DownloadEngine {
    let netos = PIDsVistos()

    func download(_ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> DownloadResult {
        do {
            _ = try await ProcessRunner.run(
                ComProcessos.ArvoreDeProcessosTests.sh, arguments: ["-c", ComProcessos.ArvoreDeProcessosTests.netoTeimoso],
                environment: ComProcessos.ArvoreDeProcessosTests.ambiente
            ) { _, linha in
                if let id = ComProcessos.ArvoreDeProcessosTests.identidade(linha) { self.netos.guardar(id) }
            }
        } catch {
            throw DownlyError.cancelled
        }
        throw DownlyError.unknown(detail: "a árvore terminou sozinha")
    }

    func discardPartials(for id: UUID) async {}
}

/// PIDs (com a hora de início) que os scripts imprimem.
final class PIDsVistos: Sendable {
    private let lista = Mutex<[ProcessTree.Identity]>([])
    func guardar(_ id: ProcessTree.Identity) { lista.withLock { $0.append(id) } }
    var todos: [ProcessTree.Identity] { lista.withLock { $0 } }
}
