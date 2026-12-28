import Foundation
import Testing
@testable import DownlyCore

@Suite("Nomes de arquivo")
struct ArquivoTests {
    @Test("Título vira nome legível", arguments: [
        ("Serra da Canastra de bicicleta: 3 dias no chapadão", "Serra da Canastra de bicicleta - 3 dias no chapadão"),
        ("AC/DC - Back in Black", "AC-DC - Back in Black"),
        ("  ...oculto  ", "oculto"),
        ("linha\nquebrada\tcom\u{0}controle", "linha quebrada com controle"),
        ("", "Vídeo"),
        ("...", "Vídeo"),
    ])
    func limpa(titulo: String, esperado: String) {
        #expect(FileNaming.sanitize(titulo, fallback: "Vídeo") == esperado)
    }

    @Test("Título longo é cortado sem quebrar caracteres")
    func longo() {
        let nome = FileNaming.sanitize(String(repeating: "ção ", count: 100), fallback: "x")
        #expect(nome.utf8.count <= 180)
        #expect(nome.hasPrefix("ção"))
    }

    @Test("Nunca sobrescreve: (2), (3)…")
    func semSobrescrever() throws {
        let pasta = PastaTemporaria()
        let destino = pasta.url.appending(path: "Filmes")
        var criados: [URL] = []
        for i in 1...3 {
            let origem = pasta.url.appending(path: "parcial-\(i).mp4")
            try Data("conteúdo \(i)".utf8).write(to: origem)
            criados.append(try FileNaming.moveWithoutOverwriting(origem, to: destino, baseName: "Filme", fileExtension: "mp4", createFolder: true))
            #expect(!FileManager.default.fileExists(atPath: origem.path))
        }
        #expect(criados.map(\.lastPathComponent) == ["Filme.mp4", "Filme (2).mp4", "Filme (3).mp4"])
        #expect(try String(contentsOf: criados[0], encoding: .utf8) == "conteúdo 1")
        #expect(FileNaming.size(of: criados[2]) == Int64("conteúdo 3".utf8.count))
    }
}

@Suite("Versões do yt-dlp e atualização")
struct VersaoTests {
    @Test("Compara versões por data")
    func compara() {
        #expect(YtDlpVersion("2026.12.12") > YtDlpVersion("2026.11.23"))
        #expect(YtDlpVersion("2026.12.12.1") > YtDlpVersion("2026.12.12"))
        #expect(YtDlpVersion("2027.01.02") > YtDlpVersion("2026.12.31"))
        #expect(YtDlpVersion.isValid("2026.12.12"))
        #expect(YtDlpVersion.isValid("2026.12.12.232826"))
        #expect(!YtDlpVersion.isValid("v2026.12.12"))
        #expect(!YtDlpVersion.isValid("2026.12"))
        #expect(!YtDlpVersion.isValid("../../etc"))
    }

    @Test("Lê o SHA2-256SUMS publicado")
    func somas() {
        let somas = """
        1f5896e8d8f6a29c97ce1b9831923284cbe852d086a52b9d7286065e5bbed619  yt-dlp_macos
        29148ce37b511c90c7df1972b0c42746b20eef22dfc307224a1364ca3b5e1991  yt-dlp_macos.zip
        8376e3b29d340851a8e17fe1d061dc78c9e9ff137f0e3bc21581105039acec25 *yt-dlp.tar.gz
        """
        #expect(YtDlpUpdater.checksum(for: "yt-dlp_macos.zip", in: somas) == "29148ce37b511c90c7df1972b0c42746b20eef22dfc307224a1364ca3b5e1991")
        #expect(YtDlpUpdater.checksum(for: "yt-dlp.tar.gz", in: somas) == "8376e3b29d340851a8e17fe1d061dc78c9e9ff137f0e3bc21581105039acec25")
        #expect(YtDlpUpdater.checksum(for: "yt-dlp_linux.zip", in: somas) == nil)
    }
}
