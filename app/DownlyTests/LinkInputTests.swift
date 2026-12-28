import DownlyCore
import Testing
@testable import Downly

/// Os casos do antigo `VideoLink` do app, agora contra o `VideoLink` do
/// núcleo. Mudanças de comportamento herdadas do núcleo estão marcadas.
@Suite("Link do YouTube")
struct LinkInputTests {
    @Test("Aceita os formatos comuns de vídeo", arguments: [
        "https://www.youtube.com/watch?v=aqz-KE-bpKQ",
        "http://youtube.com/watch?v=aqz-KE-bpKQ",
        "youtube.com/watch?v=aqz-KE-bpKQ",
        "  https://m.youtube.com/watch?v=aqz-KE-bpKQ&t=42s \n",
        "https://youtu.be/aqz-KE-bpKQ?si=abc",
        "https://www.youtube.com/shorts/aqz-KE-bpKQ",
        "https://www.youtube.com/live/aqz-KE-bpKQ",
        "HTTPS://WWW.YOUTUBE.COM/watch?v=aqz-KE-bpKQ",
    ])
    func acceptsVideo(_ input: String) throws {
        let link = try LinkInput.parse(input).get()
        #expect(link.kind == .video(id: "aqz-KE-bpKQ"))
        #expect(link.url.absoluteString == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
        #expect(link.displayText == "youtube.com/watch?v=aqz-KE-bpKQ")
    }

    @Test("YouTube Music continua no music.youtube.com (o núcleo usa isso para artista e álbum)")
    func music() throws {
        let link = try LinkInput.parse("https://music.youtube.com/watch?v=aqz-KE-bpKQ&feature=share").get()
        #expect(link.kind == .video(id: "aqz-KE-bpKQ"))
        #expect(link.isMusic)
        #expect(link.url.absoluteString == "https://music.youtube.com/watch?v=aqz-KE-bpKQ")
        #expect(link.displayText == "music.youtube.com/watch?v=aqz-KE-bpKQ")
    }

    @Test("Reconhece playlist e vídeo dentro de playlist")
    func playlists() throws {
        let playlist = try LinkInput.parse("https://www.youtube.com/playlist?list=PL4cUxeGkcC9g").get()
        #expect(playlist.kind == .playlist(id: "PL4cUxeGkcC9g"))
        #expect(playlist.url.absoluteString == "https://www.youtube.com/playlist?list=PL4cUxeGkcC9g")

        let inList = try LinkInput.parse("youtube.com/watch?v=aqz-KE-bpKQ&list=PL4cUxeGkcC9g&index=2").get()
        #expect(inList.kind == .videoInPlaylist(videoID: "aqz-KE-bpKQ", playlistID: "PL4cUxeGkcC9g"))
        #expect(inList.videoOnly?.url.absoluteString == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
    }

    @Test("Recusa o que não é link do YouTube, com o motivo", arguments: [
        ("", LinkInput.Problem.empty),
        ("   ", .empty),
        ("olá mundo", .notALink),
        ("aqz-KE-bpKQ", .notALink),
        ("https://vimeo.com/76979871", .unsupportedSite),
        ("ftp://youtube.com/watch?v=aqz-KE-bpKQ", .unsupportedSite),
        ("file:///Users/x/video.mp4", .unsupportedSite),
        ("javascript:alert(1)", .notALink),
        ("https://youtube.com.evil.example/watch?v=aqz-KE-bpKQ", .unsupportedSite),
        ("https://user:pass@youtube.com/watch?v=aqz-KE-bpKQ", .unsupportedSite),
        ("https://youtube.com:8080/watch?v=aqz-KE-bpKQ", .unsupportedSite),
        ("https://www.youtube.com/", .unsupportedPage),
        ("https://www.youtube.com/@canal", .unsupportedPage),
        ("https://www.youtube.com/watch?v=curto", .unsupportedPage),
        ("https://www.youtube.com/watch?v=aqz-KE-bpK;rm", .unsupportedPage),
        ("https://youtu.be/", .unsupportedPage),
        ("-- --exec=whoami", .notALink),
        ("https://www.instagram.com/conta/", .unsupportedPage),
        ("https://x.com/conta", .unsupportedPage),
        ("https://br.pinterest.com/conta/pasta/", .unsupportedPage),
        ("https://instagram.com.evil.example/reel/Cop84x6u7CP/", .unsupportedSite),
        // Antes aceito pelo app; o núcleo recusa de propósito (link de incorporação).
        ("https://www.youtube.com/embed/aqz-KE-bpKQ", .unsupportedPage),
    ])
    func rejects(_ input: String, _ expected: LinkInput.Problem) {
        #expect(LinkInput.parse(input) == .failure(expected))
    }

    @Test("Posts de Instagram, X e Pinterest entram", arguments: [
        "https://www.instagram.com/reel/Cop84x6u7CP/?igsh=abc", "https://x.com/conta/status/1790637656616943991?s=20",
        "https://br.pinterest.com/pin/664281013778109217/", "https://pin.it/4b2Tq3z",
    ])
    func acceptsPosts(_ input: String) throws {
        #expect(try LinkInput.parse(input).get().isPost)
        #expect(LinkInput.looksPasted(input))
    }

    @Test("A URL final só carrega os identificadores")
    func canonicalURLDropsExtras() throws {
        let link = try LinkInput.parse("https://youtu.be/aqz-KE-bpKQ?t=10&exec=x#frag").get()
        #expect(link.url.absoluteString == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
    }
}
