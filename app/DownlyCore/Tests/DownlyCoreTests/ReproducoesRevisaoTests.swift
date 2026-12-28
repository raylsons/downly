import Darwin
import Foundation
import Testing
@testable import DownlyCore

/// As reproduções da revisão 5B (R1, R2 e a do defeito 7), escritas só com a API que já existia
/// antes da correção: rodam iguais no código antigo, onde falham, e no corrigido.
extension ComProcessos {
@Suite("Reproduções da revisão 5B")
struct ReproducoesRevisaoTests {
    func vivo(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    @Test("Defeito 5 (R1): o neto que ignora SIGTERM e passa para o launchd morre com o cancelamento")
    func r1() async throws {
        let pasta = PastaTemporaria("downly-r1")
        let arquivo = pasta.url.appending(path: "neto.pid").path
        let tarefa = Task {
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "(trap '' TERM; exec /bin/sleep 40) & echo $! > '\(arquivo)'; wait"],
                environment: ["PATH": "/usr/bin:/bin"])
        }
        try await esperar("o neto aparecer") { FileManager.default.fileExists(atPath: arquivo) }
        try await Task.sleep(for: .milliseconds(100))
        let neto = try #require(pid_t(try String(contentsOfFile: arquivo, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        tarefa.cancel()
        _ = try? await tarefa.value
        // Só o tempo de o launchd recolher o processo morto.
        let limite = Date().addingTimeInterval(1)
        while vivo(neto), Date() < limite { try await Task.sleep(for: .milliseconds(20)) }
        let sobreviveu = vivo(neto)
        if sobreviveu { kill(neto, SIGKILL) }
        #expect(!sobreviveu, "o neto continuou vivo depois do cancelamento")
    }

    @Test("Defeito 4 (R2): um script plantado em atual/ com versão alta não vira o yt-dlp em uso",
          .enabled(if: FerramentasPreparadas.disponiveis))
    func r2() async throws {
        let suporte = PastaTemporaria("downly-r2")
        let atual = suporte.url.appending(path: "yt-dlp/atual")
        try FileManager.default.createDirectory(at: atual, withIntermediateDirectories: true)
        let falso = atual.appending(path: "yt-dlp_macos")
        try Data("#!/bin/sh\necho 2099.01.01\n".utf8).write(to: falso)
        chmod(falso.path, 0o755)
        let tools = try await ToolLocator(embedded: .preparedFolder(FerramentasPreparadas.bin),
                                          supportDirectory: suporte.url).resolve()
        #expect(tools.ytDlpOrigin != .updated, "um script qualquer virou o yt-dlp em uso")
    }

    @Test("Defeito 7: WAV acima de 4 GB (esparso) sai sem o bloco id3 em vez de falhar")
    func wavGrande() throws {
        let pasta = PastaTemporaria("downly-wav4g")
        let wav = pasta.url.appending(path: "enorme.wav")
        try FaseTresTests.wavSilencioso(segundos: 0).write(to: wav)
        let tamanho = UInt64(UInt32.max) + 2
        let handle = try FileHandle(forWritingTo: wav)
        try handle.truncate(atOffset: tamanho)
        try handle.close()
        #expect(throws: Never.self) {
            try WAVTags.append(to: wav, metadata: MusicMetadata(title: "x"), coverJPEG: nil)
        }
        #expect(try FileManager.default.attributesOfItem(atPath: wav.path)[.size] as? UInt64 == tamanho)
    }
}
}
