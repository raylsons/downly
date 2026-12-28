import Darwin
import Foundation
import Synchronization
import Testing
@testable import DownlyCore

/// Os testes daqui usam `/bin/sh -c` com textos fixos só para montar árvores de processos.
/// O código do Downly nunca usa shell.
///
/// Tudo que abre processos de verdade fica dentro de `ComProcessos`, em série: um teste chama
/// `terminateAllRunning`, que encerraria processos de testes rodando em paralelo.
@Suite("Com processos reais", .serialized)
enum ComProcessos {}

extension ComProcessos {
@Suite("Processos")
struct ProcessoTests {
    let ambiente = ["PATH": "/usr/bin:/bin"]

    func vivo(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    @Test("Lê stdout e stderr inteiros, em linhas")
    func leSaidas() async throws {
        let linhas = Mutex<[String]>([])
        let r = try await ProcessRunner.run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo um; echo dois >&2; printf 'tres\\rquatro\\n'; exit 3"],
            environment: ambiente, collectStdout: true
        ) { canal, linha in linhas.withLock { $0.append("\(canal == .stdout ? "o" : "e"):\(linha)") } }
        #expect(r.exitCode == 3)
        #expect(String(decoding: r.stdout, as: UTF8.self) == "um\ntres\rquatro\n")
        #expect(r.stderr == "dois\n")
        #expect(Set(linhas.withLock { $0 }) == ["o:um", "e:dois", "o:tres", "o:quatro"])
    }

    @Test("Saída grande não trava o pipe")
    func saidaGrande() async throws {
        let r = try await ProcessRunner.run(
            URL(fileURLWithPath: "/bin/dd"), arguments: ["if=/dev/zero", "bs=1048576", "count=8"],
            environment: ambiente, collectStdout: true
        )
        #expect(r.exitCode == 0)
        #expect(r.stdout.count == 8 * 1_048_576)
    }

    @Test("Ferramenta ausente vira toolMissing")
    func ausente() async {
        await #expect(throws: DownlyError.toolMissing(tool: "nao-existe")) {
            _ = try await ProcessRunner.run(URL(fileURLWithPath: "/tmp/nao-existe"), arguments: [], environment: ambiente)
        }
    }

    @Test("Cancelar encerra o processo e os netos")
    func cancelaArvore() async throws {
        let neto = Mutex<pid_t>(0)
        let tarefa = Task {
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "/bin/sleep 300 & echo $!; wait"],
                environment: ambiente
            ) { _, linha in if let pid = pid_t(linha) { neto.withLock { $0 = pid } } }
        }
        try await esperar("o neto aparecer") { neto.withLock { $0 } > 0 }
        let pid = neto.withLock { $0 }
        #expect(vivo(pid))
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        try await esperar("o neto morrer") { !vivo(pid) }
    }

    @Test("terminateAllRunning encerra o que estiver rodando (fechar o app)")
    func encerraTudo() async throws {
        let comecou = Mutex(false)
        let tarefa = Task {
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo pronto; /bin/sleep 300"],
                environment: ambiente
            ) { _, _ in comecou.withLock { $0 = true } }
        }
        try await esperar("começar") { comecou.withLock { $0 } }
        ProcessCleanup.terminateAllRunning()
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        #expect(ProcessRegistry.shared.running.isEmpty)
    }

    @Test("Órfãos de uma execução anterior são encerrados ao abrir")
    func orfaos() async throws {
        let pasta = PastaTemporaria("downly-orfaos")
        let sleep = pasta.url.appending(path: "sleep")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: sleep)
        // Cópia de binário do sistema fora de /bin só roda re-assinada (ad hoc).
        let assinatura = try await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["-f", "-s", "-", sleep.path], environment: ambiente
        )
        try #require(assinatura.exitCode == 0)
        let r = try await ProcessRunner.run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "'\(sleep.path)' 300 >/dev/null 2>&1 & echo $!"],
            environment: ambiente, collectStdout: true
        )
        let pid = try #require(pid_t(String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        try await esperar("virar órfão") { ProcessTree.snapshot().first { $0.pid == pid }?.ppid == 1 }
        // Outra pasta: não mexe.
        ProcessCleanup.terminateOrphans(inside: [FileManager.default.temporaryDirectory.appending(path: "outra-\(UUID())")])
        try await Task.sleep(for: .milliseconds(100))
        #expect(vivo(pid))
        ProcessCleanup.terminateOrphans(inside: [pasta.url])
        try await esperar("o órfão morrer") { !vivo(pid) }
    }
}
}
