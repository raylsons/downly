import Testing
@testable import DownlyCore

@Suite("Links do YouTube")
struct LinkTests {
    @Test("Aceita e normaliza os formatos suportados", arguments: [
        ("https://www.youtube.com/watch?v=aqz-KE-bpKQ", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("http://youtube.com/watch?v=aqz-KE-bpKQ&t=42s", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("youtube.com/watch?v=aqz-KE-bpKQ", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("  https://m.youtube.com/watch?feature=share&v=aqz-KE-bpKQ \n", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("https://youtu.be/aqz-KE-bpKQ?si=abcdef", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("https://www.youtube.com/shorts/aqz-KE-bpKQ", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("https://www.youtube.com/live/aqz-KE-bpKQ?feature=shared", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("https://music.youtube.com/watch?v=MdzF0rFOC9Y&feature=share", "https://music.youtube.com/watch?v=MdzF0rFOC9Y"),
        ("https://www.youtube.com/playlist?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz",
         "https://www.youtube.com/playlist?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz"),
        ("https://music.youtube.com/playlist?list=OLAK5uy_abc123",
         "https://music.youtube.com/playlist?list=OLAK5uy_abc123"),
        ("https://www.youtube.com/watch?v=aqz-KE-bpKQ&list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz&index=3",
         "https://www.youtube.com/watch?v=aqz-KE-bpKQ&list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz"),
        ("HTTPS://WWW.YOUTUBE.COM./watch?v=aqz-KE-bpKQ", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
    ])
    func aceita(entrada: String, esperado: String) throws {
        let link = try VideoLink(entrada)
        #expect(link.url.absoluteString == esperado)
    }

    @Test("Recusa o que não é link do YouTube", arguments: [
        "",
        "   ",
        "olá mundo",
        "aqz-KE-bpKQ",
        "https://youtube.com.exemplo.com/watch?v=aqz-KE-bpKQ",
        "https://exemplo.com/youtube.com/watch?v=aqz-KE-bpKQ",
        "https://www.youtube.co/watch?v=aqz-KE-bpKQ",
        "https://y0utube.com/watch?v=aqz-KE-bpKQ",
        "https://www.yоutube.com/watch?v=aqz-KE-bpKQ", // "о" cirílico
        "https://notyoutube.com/watch?v=aqz-KE-bpKQ",
        "https://youtu.be.exemplo.com/aqz-KE-bpKQ",
        "https://youtube.com@exemplo.com/watch?v=aqz-KE-bpKQ",
        "https://usuario:senha@www.youtube.com/watch?v=aqz-KE-bpKQ",
        "https://www.youtube.com:8443/watch?v=aqz-KE-bpKQ",
        "ftp://www.youtube.com/watch?v=aqz-KE-bpKQ",
        "javascript:alert(1)//youtube.com/watch?v=aqz-KE-bpKQ",
        "file:///etc/passwd",
        "https://www.youtube.com/watch?v=curto",
        "https://www.youtube.com/watch?v=aqz-KE-bpKQ;rm",
        "https://www.youtube.com/watch",
        "https://www.youtube.com/channel/UCz75RVbH8q2jdBJ4SnwuZZQ",
        "https://www.youtube.com/@BlenderStudio",
        "https://www.youtube.com/embed/aqz-KE-bpKQ",
        "https://www.youtube.com/playlist?list=a b",
        "https://www.youtube.com/watch?v=aqz-KE-bpKQ https://outro.com",
        "https://youtu.be/",
    ])
    func recusa(entrada: String) {
        #expect(VideoLink.parse(entrada) == nil)
        #expect(throws: DownlyError.invalidLink) { try VideoLink(entrada) }
    }

    @Test("Vídeo dentro de playlist guarda os dois")
    func videoEmPlaylist() throws {
        let link = try VideoLink("https://www.youtube.com/watch?v=aqz-KE-bpKQ&list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz")
        #expect(link.videoID == "aqz-KE-bpKQ")
        #expect(link.playlistID == "PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz")
        #expect(link.videoOnly?.url.absoluteString == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
        #expect(link.playlistOnly?.url.absoluteString == "https://www.youtube.com/playlist?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz")
        #expect(link.displayText == "youtube.com/watch?v=aqz-KE-bpKQ&list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz")
    }

    @Test("Link de música e texto para a barra")
    func musica() throws {
        let link = try VideoLink("https://music.youtube.com/watch?v=MdzF0rFOC9Y")
        #expect(link.isMusic)
        #expect(link.displayText == "music.youtube.com/watch?v=MdzF0rFOC9Y")
        // O pedido de download guarda só o vídeo, mesmo vindo com playlist.
        let comLista = try VideoLink("https://youtu.be/MdzF0rFOC9Y?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz")
        let pedido = DownloadRequest(link: comLista, choice: .video(.p1080), destination: .temporaryDirectory)
        #expect(pedido.link.kind == .video(id: "MdzF0rFOC9Y"))
    }
}
