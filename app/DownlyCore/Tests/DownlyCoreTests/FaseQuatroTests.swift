import CryptoKit
import Foundation
import Testing
@testable import DownlyCore

@Suite("Artista e título de música (fase 4)")
struct ArtistaConservadorTests {
    private func sugerido(
        _ titulo: String, canal: String?, artista: String? = nil, categorias: [String]? = nil, youtubeMusic: Bool = false
    ) -> MusicMetadata {
        PreviewBuilder.suggestedMetadata(
            title: titulo, channel: canal, track: nil, artists: nil, artist: artista, album: nil,
            categories: categorias, fromMusicService: youtubeMusic
        )
    }

    @Test("Canal que não é de música: a obra não vira artista")
    func canalNaoMusical() {
        #expect(sugerido("Sprite Fright - Blender Open Movie", canal: "Blender Studio")
            == MusicMetadata(title: "Sprite Fright - Blender Open Movie", artist: "Blender Studio"))
        #expect(sugerido("Receita | Pão de fermentação natural", canal: "Cozinha da Vó")
            == MusicMetadata(title: "Receita | Pão de fermentação natural", artist: "Cozinha da Vó"))
    }

    @Test("A regra vale com sinal de música", arguments: [
        // A esquerda é o canal (com acento e caixa diferentes).
        ("Lia Moreno - Maré Mansa (Clipe Oficial)", "LIA MORENO", nil as [String]?, false),
        // A esquerda contém o nome do canal.
        ("Lia Moreno - Maré Mansa", "Lia Moreno Oficial", nil, false),
        // Canal de música do YouTube.
        ("Lia Moreno - Maré Mansa", "Lia Moreno - Topic", nil, false),
        ("Lia Moreno - Maré Mansa", "LiaMorenoVEVO", nil, false),
        // Categoria Music da leitura completa.
        ("Lia Moreno - Maré Mansa", "Estúdio Varanda", ["Music"], false),
        // Link do YouTube Music.
        ("Lia Moreno - Maré Mansa", "Estúdio Varanda", nil, true),
    ])
    func comSinalDeMusica(titulo: String, canal: String, categorias: [String]?, youtubeMusic: Bool) {
        #expect(sugerido(titulo, canal: canal, categorias: categorias, youtubeMusic: youtubeMusic)
            == MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno"))
    }

    @Test("Artista informado pelo YouTube confirma a esquerda; sem confirmar, ele mesmo é o artista")
    func artistaInformado() {
        #expect(sugerido("Lia Moreno - Maré Mansa", canal: "Estúdio Varanda", artista: "Lia Moreno")
            == MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno"))
        #expect(sugerido("Ao vivo - Maré Mansa", canal: "Estúdio Varanda", artista: "Lia Moreno")
            == MusicMetadata(title: "Ao vivo - Maré Mansa", artist: "Lia Moreno"))
    }

    @Test("Nomes curtos não casam por \"contém\"")
    func nomesCurtos() {
        #expect(!PreviewBuilder.sameName("MC", "MC Kevin e Amigos"))
        #expect(PreviewBuilder.sameName("Céu", "ceu"))
        #expect(PreviewBuilder.sameName("Os Vizinhos do 12", "os vizinhos do 12 oficial"))
    }

    @Test("Playlist rápida: Blender Open Movies fica com o título inteiro e o canal")
    func playlistBlender() throws {
        let link = try VideoLink("https://www.youtube.com/playlist?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz")
        let p = PreviewBuilder.playlist(try Amostra.info("playlist-blender.json"), link: link)
        for item in p.items where item.title.contains(" - ") || item.title.contains(" | ") {
            #expect(item.suggestedMetadata.artist == (item.channel ?? "Blender Studio"), "\(item.title)")
            #expect(!item.suggestedMetadata.title.isEmpty)
        }
    }
}

@Suite("Atualização do yt-dlp sem rede (fase 4)", .enabled(if: FerramentasPreparadas.disponiveis))
struct AtualizacaoEtapasTests {
    final class Etapas: @unchecked Sendable {
        private let lock = NSLock()
        private var lista: [YtDlpUpdater.Stage] = []
        func add(_ etapa: YtDlpUpdater.Stage) { lock.withLock { lista.append(etapa) } }
        var todas: [YtDlpUpdater.Stage] { lock.withLock { lista } }
    }

    private func locator(_ suporte: URL) -> ToolLocator {
        ToolLocator(embedded: .preparedFolder(FerramentasPreparadas.bin), supportDirectory: suporte)
    }

    @Test("Já na versão mais nova: só a etapa de procurar")
    func jaAtual() async throws {
        let pasta = PastaTemporaria()
        let etapas = Etapas()
        let updater = YtDlpUpdater(locator: locator(pasta.url)) { url in
            #expect(url.host == "api.github.com")
            return Data(#"{"tag_name":"2020.01.01"}"#.utf8)
        }
        let resultado = try await updater.update { etapas.add($0) }
        guard case .alreadyCurrent(let versao) = resultado else { Issue.record("esperava alreadyCurrent"); return }
        #expect(YtDlpVersion.isValid(versao))
        #expect(etapas.todas == [.checking])
    }

    @Test("Sem internet: a falha chega como noInternet")
    func semInternet() async {
        let pasta = PastaTemporaria()
        let updater = YtDlpUpdater(locator: locator(pasta.url)) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: DownlyError.noInternet) { _ = try await updater.update() }
    }

    @Test("Versão nova: baixa, confere a soma, testa e ativa, com as quatro etapas")
    func instala() async throws {
        let pasta = PastaTemporaria()
        // Um "yt-dlp" de mentira que responde à --version, zipado como o release.
        let fonte = pasta.url.appending(path: "fonte/yt-dlp_macos_dir", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: fonte, withIntermediateDirectories: true)
        let executavel = fonte.appending(path: "yt-dlp_macos")
        try Data("#!/bin/sh\necho 2099.01.02\n".utf8).write(to: executavel)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executavel.path)
        let zip = pasta.url.appending(path: "fonte/yt-dlp_macos.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", fonte.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        let zipData = try Data(contentsOf: zip)
        let soma = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()

        let etapas = Etapas()
        let suporte = pasta.url.appending(path: "suporte", directoryHint: .isDirectory)
        let updater = YtDlpUpdater(locator: locator(suporte)) { url in
            switch url.lastPathComponent {
            case "latest": return Data(#"{"tag_name":"2099.01.02"}"#.utf8)
            case "SHA2-256SUMS": return Data("\(soma)  yt-dlp_macos.zip\n".utf8)
            case "yt-dlp_macos.zip": return zipData
            default: throw URLError(.badURL)
            }
        }
        let resultado = try await updater.update { etapas.add($0) }
        guard case .updated(_, let para) = resultado else { Issue.record("esperava updated"); return }
        #expect(para == "2099.01.02")
        #expect(etapas.todas == [.checking, .downloading(version: "2099.01.02"), .verifying(version: "2099.01.02"),
                                 .installing(version: "2099.01.02")])
        let resolvido = try await locator(suporte).resolve()
        #expect(resolvido.ytDlpVersion == "2099.01.02")
        #expect(resolvido.ytDlpOrigin == .updated)
    }

    @Test("Soma que não confere: não instala nada")
    func somaErrada() async throws {
        let pasta = PastaTemporaria()
        let updater = YtDlpUpdater(locator: locator(pasta.url)) { url in
            switch url.lastPathComponent {
            case "latest": return Data(#"{"tag_name":"2099.01.03"}"#.utf8)
            case "SHA2-256SUMS": return Data("\(String(repeating: "0", count: 64))  yt-dlp_macos.zip\n".utf8)
            default: return Data("zip falso".utf8)
            }
        }
        await #expect(throws: DownlyError.self) { _ = try await updater.update() }
        let atual = pasta.url.appending(path: "yt-dlp/atual")
        #expect(!FileManager.default.fileExists(atPath: atual.path))
    }
}
