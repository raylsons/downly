import AVFoundation
import Foundation
import Testing
@testable import DownlyCore

/// Posts públicos que o próprio yt-dlp usa nos testes dele. Um pedido por site; os arquivos ficam
/// numa pasta temporária apagada no fim. `DOWNLY_INTEGRACAO=1 swift test --filter PostsReais`.
/// `DOWNLY_PIN_CURTO=https://pin.it/…` confere também um link curto.
extension ComProcessos {
    @Suite("Posts reais (DOWNLY_INTEGRACAO=1)", .enabled(if: Integracao.ligada), .timeLimit(.minutes(10)))
    struct PostsReais {
        let pasta = PastaTemporaria("downly-posts")
        var destino: URL { pasta.url.appending(path: "Destino", directoryHint: .isDirectory) }
        var motor: Downloader {
            Downloader(locator: ToolLocator(
                embedded: .preparedFolder(FerramentasPreparadas.bin),
                supportDirectory: pasta.url.appending(path: "Suporte", directoryHint: .isDirectory)
            ))
        }

        private func conferir(_ link: VideoLink, _ escolha: DownloadChoice, motor: Downloader, som: Bool = true, imagem: Bool = true) async throws {
            let registro = Registro()
            let pedido = DownloadRequest(link: link, choice: escolha, destination: destino, mayCreateDestination: true)
            let result = try await motor.download(pedido, progress: registro.sink)
            registro.conferirMonotonico()
            let asset = AVURLAsset(url: result.fileURL)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let video = try await asset.loadTracks(withMediaType: .video)
            #expect(audio.isEmpty != som, "som em \(result.fileURL.lastPathComponent)")
            if imagem { #expect(!video.isEmpty) }
            let size = try await video.first?.load(.naturalSize)
            print("   ok:", result.fileURL.lastPathComponent, result.byteCount, size.map { "\(Int($0.width))x\(Int($0.height))" } ?? "-",
                  "convertido:", result.convertedToHEVC)
        }

        @Test("Vídeo e música", arguments: [
            "https://www.instagram.com/reel/Cop84x6u7CP/",
            "https://x.com/historyinmemes/status/1790637656616943991",
            "https://www.pinterest.com/pin/1084663891475263837/",
        ])
        func avulso(endereco: String) async throws {
            let motor = motor
            guard case .video(let video) = try await motor.preview(try VideoLink(endereco)) else {
                Issue.record("esperava um vídeo"); return
            }
            print("prévia:", video.title, "|", video.channel ?? "-", "|", video.videoOptions.map(\.label), video.thumbnailURL != nil)
            try await conferir(video.link, .video(try #require(video.defaultVideoOption).quality), motor: motor)
            try await conferir(video.link, .music(.m4a, nil), motor: motor, imagem: false)
            try await conferir(video.link, .music(.mp3, nil), motor: motor, imagem: false)
        }

        @Test("Segundo vídeo de um post com dois")
        func doisVideos() async throws {
            let motor = motor
            guard case .playlist(let list) = try await motor.preview(try VideoLink("https://x.com/i/status/1600649710662213632")) else {
                Issue.record("esperava uma lista"); return
            }
            #expect(list.items.count == 2)
            try await conferir(try #require(list.items[1].link), .video(.p360), motor: motor)
        }

        @Test("Post só com texto")
        func semVideo() async throws {
            let link = try VideoLink("https://x.com/jack/status/20")
            await #expect(throws: DownlyError.noVideo) { try await motor.preview(link) }
        }

        @Test("Link curto do Pinterest", .enabled(if: ProcessInfo.processInfo.environment["DOWNLY_PIN_CURTO"] != nil))
        func curto() async throws {
            let link = try VideoLink(ProcessInfo.processInfo.environment["DOWNLY_PIN_CURTO"]!)
            guard case .video(let video) = try await motor.preview(link) else { Issue.record("esperava um vídeo"); return }
            print("curto:", link.url, "→", video.link.url, video.title)
            #expect(video.link.url.absoluteString.hasPrefix("https://www.pinterest.com/pin/"))
        }
    }
}
