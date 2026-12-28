import Foundation
import Testing
@testable import DownlyCore

@Suite("Posts de Instagram, X e Pinterest")
struct PostsTests {
    @Test("Aceita e normaliza", arguments: [
        ("https://www.instagram.com/reel/Cop84x6u7CP/?igsh=abc==", "https://www.instagram.com/p/Cop84x6u7CP/"),
        ("instagram.com/reels/Cop84x6u7CP", "https://www.instagram.com/p/Cop84x6u7CP/"),
        ("https://www.instagram.com/conta.nome/reel/Cop84x6u7CP/", "https://www.instagram.com/p/Cop84x6u7CP/"),
        ("https://instagram.com/p/BQ0eAlwhDrw/?img_index=2", "https://www.instagram.com/p/BQ0eAlwhDrw/"),
        ("https://x.com/conta/status/1790637656616943991?s=20", "https://x.com/i/status/1790637656616943991"),
        ("https://twitter.com/conta/status/1600649710662213632/video/2", "https://x.com/i/status/1600649710662213632"),
        ("https://mobile.twitter.com/i/web/status/910031516746514432", "https://x.com/i/status/910031516746514432"),
        ("https://www.pinterest.com/pin/664281013778109217/", "https://www.pinterest.com/pin/664281013778109217/"),
        ("https://br.pinterest.com/pin/um-titulo-2024--2885187256207927/", "https://www.pinterest.com/pin/2885187256207927/"),
        ("https://www.pinterest.co.uk/pin/664281013778109217", "https://www.pinterest.com/pin/664281013778109217/"),
        ("https://pin.it/4b2Tq3z", "https://pin.it/4b2Tq3z"),
    ])
    func aceita(entrada: String, esperado: String) throws {
        let link = try VideoLink(entrada)
        #expect(link.url.absoluteString == esperado)
        #expect(link.isPost)
        // O endereço guardado em Baixados volta a ser o mesmo link.
        #expect(VideoLink.parse(link.url.absoluteString) == link)
    }

    @Test("Recusa o que não é post", arguments: [
        "https://www.instagram.com/conta/",
        "https://www.instagram.com/reels/audio/271328201351336/",
        "https://www.instagram.com/stories/conta/123/",
        "https://www.instagram.com/share/reel/BAbCdEf/",
        "https://instagram.com.exemplo.com/reel/Cop84x6u7CP/",
        "https://www.instagram.com/reel/Cop84;rm/",
        "https://usuario@x.com/conta/status/1790637656616943991",
        "https://x.com/conta",
        "https://x.com/conta/status/abc",
        "https://notx.com/conta/status/1790637656616943991",
        "https://x.com:8080/conta/status/1790637656616943991",
        "https://pinterest.exemplo.com/pin/664281013778109217/",
        "https://www.pinterest.com.exemplo.com/pin/664281013778109217/",
        "https://a.b.pinterest.com/pin/664281013778109217/",
        "https://www.pinterest.com/conta/pasta/",
        "https://www.pinterest.com/pin/abc/",
        "https://pin.it/",
        "https://pin.it/a/b",
        "https://www.tiktok.com/@conta/video/123",
    ])
    func recusa(entrada: String) {
        #expect(VideoLink.parse(entrada) == nil)
    }

    private func previa(_ amostra: String, _ link: String, av1: Bool = true) throws -> Preview {
        PreviewBuilder.post(try PostReader.entries(Amostra.data(amostra)), link: try VideoLink(link),
                            capabilities: MediaCapabilities(decodesAV1: av1))
    }

    @Test("Reel com som: melhor imagem mais a faixa de áudio")
    func reel() throws {
        let formats = try #require(try PostReader.entries(Amostra.data("post-instagram-reel.json")).first?.info.formats)
        let plans = FormatSelector.videoPlans(formats: formats, duration: nil, capabilities: .init(decodesAV1: true))
        #expect(plans.map(\.quality) == [.p720, .p480])
        #expect(plans.allSatisfy { $0.audioFormatID == "dash-724623455865596a" && !$0.needsConversion })

        guard case .video(let video) = try previa("post-instagram-reel.json", "https://www.instagram.com/reel/Cop84x6u7CP/")
        else { Issue.record("esperava um vídeo"); return }
        #expect(video.title == "Indiana Jones - Follow for more.")
        #expect(video.channel == "Enbiggen")
        #expect(video.link.url.absoluteString == "https://www.instagram.com/p/Cop84x6u7CP/")
        #expect(video.musicOptions.map(\.format) == AudioFormat.allCases)
    }

    @Test("X: o arquivo pronto por HTTPS, com imagem e som, e a música pela faixa de áudio")
    func x() throws {
        let info = try #require(try PostReader.entries(Amostra.data("post-x.json")).first?.info)
        let plans = FormatSelector.videoPlans(formats: info.formats!, duration: info.duration, capabilities: .init(decodesAV1: true))
        #expect(plans.first?.videoFormatID == "http-2176")
        #expect(plans.allSatisfy { $0.audioFormatID == nil && !$0.needsConversion })
        let music = try #require(FormatSelector.audioPlan(.m4a, formats: info.formats!, duration: info.duration))
        #expect(music.audioFormatID == "hls-audio-128000-Audio")
        #expect(music.copiesAudio)
    }

    @Test("X com dois vídeos vira lista, e cada item aponta para o seu")
    func xDoisVideos() throws {
        guard case .playlist(let list) = try previa("post-x-dois-videos.json", "https://x.com/conta/status/1600649710662213632")
        else { Issue.record("esperava uma lista"); return }
        #expect(list.items.map { $0.link?.kind } == [
            .post(site: .x, id: "1600649710662213632", item: 1), .post(site: .x, id: "1600649710662213632", item: 2),
        ])
        #expect(Set(list.items.map(\.title)).count == 2)
        #expect(list.items[1].title.hasPrefix("Vídeo 2 – How Kirstie Alley's tragic death"))
        #expect(list.items[1].duration != nil && list.items[1].estimatedSize(for: .video(.p720)) == nil)
        #expect(!list.title.contains("http") && !list.title.contains("#"))
    }

    @Test("Pinterest: 1080p por HTTPS e a música tirada do próprio vídeo")
    func pinterest() throws {
        let info = try #require(try PostReader.entries(Amostra.data("post-pinterest.json")).first?.info)
        let plans = FormatSelector.videoPlans(formats: info.formats!, duration: info.duration, capabilities: .init(decodesAV1: true))
        #expect(plans.first?.quality == .p1080)
        #expect(plans.first?.videoFormatID == "V_720P")
        let music = try #require(FormatSelector.audioPlan(.m4a, formats: info.formats!, duration: info.duration))
        #expect(music.audioFormatID == "V_720P" && music.copiesAudio)
    }

    @Test("Vídeo mudo baixa, mas não oferece música")
    func mudo() throws {
        guard case .playlist(let list) = try previa("post-instagram-carrossel-mudo.json", "https://www.instagram.com/p/BQ0eAlwhDrw/")
        else { Issue.record("esperava uma lista"); return }
        #expect(list.items.count == 3)
        let formats = try PostReader.entries(Amostra.data("post-instagram-carrossel-mudo.json"))[0].info.formats!
        #expect(FormatSelector.videoPlans(formats: formats, duration: nil, capabilities: .init(decodesAV1: true)).first?.quality == .p480)
        #expect(FormatSelector.audioPlan(.mp3, formats: formats, duration: nil) == nil)
    }

    private func post(_ formats: String, extractor: String = "Instagram") -> Data {
        Data(#"{"id":"abcde","extractor_key":"\#(extractor)","uploader":"Ana","formats":[\#(formats)]}"#.utf8)
    }

    @Test("Sem faixa de áudio, usa o arquivo pronto que tem som, nunca a imagem muda")
    func naoSaiMudo() throws {
        let data = post(#"""
            {"format_id":"0","ext":"mp4","protocol":"https"},
            {"format_id":"dash-1v","ext":"mp4","protocol":"https","vcodec":"avc1.64001F","acodec":"none","width":720,"height":1280}
            """#)
        let formats = try PostReader.entries(data)[0].info.formats!
        let plans = FormatSelector.videoPlans(formats: formats, duration: nil, capabilities: .init(decodesAV1: true))
        #expect(plans.map(\.videoFormatID) == ["0"])
    }

    @Test("Só o arquivo pronto, sem medidas: ainda dá para baixar")
    func semMedidas() throws {
        let formats = try PostReader.entries(post(#"{"format_id":"0","ext":"mp4","protocol":"https"}"#))[0].info.formats!
        #expect(FormatSelector.videoPlans(formats: formats, duration: nil, capabilities: .init(decodesAV1: true)).count == 1)
    }

    @Test("Post só com foto, e link curto que leva a outro site")
    func semVideo() {
        #expect(throws: DownlyError.noVideo) { try PostReader.entries(post("")) }
        #expect(throws: DownlyError.noVideo) {
            try PostReader.entries(post(#"{"format_id":"0","ext":"mp4","protocol":"https"}"#, extractor: "Generic"))
        }
    }

    @Test("Carrossel com foto e vídeo: só o vídeo, na posição certa")
    func misto() throws {
        let data = Data(#"""
            {"_type":"playlist","id":"abcde","extractor_key":"Instagram","entries":[
              {"id":"foto1","extractor_key":"Instagram","playlist_index":1,"formats":[]}, null,
              {"id":"video","extractor_key":"Instagram","playlist_index":3,"formats":[{"format_id":"0","ext":"mp4","protocol":"https"}]}]}
            """#.utf8)
        let entries = try PostReader.entries(data)
        #expect(entries.map(\.item) == [3])
        #expect(PostReader.link(for: entries[0], from: try VideoLink("instagram.com/p/abcde")).kind
            == .post(site: .instagram, id: "abcde", item: 3))
    }

    @Test("Link curto vira o pin; pin que incorpora o YouTube vira o vídeo de lá")
    func curto() throws {
        let curto = try VideoLink("pin.it/4b2Tq3z")
        let pin = try PostReader.entries(Amostra.data("post-pinterest.json"))[0]
        #expect(PostReader.link(for: pin, from: curto).url.absoluteString == "https://www.pinterest.com/pin/664281013778109217/")
        var youtube = pin
        youtube.info.extractorKey = "Youtube"
        youtube.info.id = "aqz-KE-bpKQ"
        #expect(PostReader.link(for: youtube, from: curto).kind == .video(id: "aqz-KE-bpKQ"))
    }

    @Test("Título: primeira linha, sem link nem hashtags no fim; sem texto, o nome de quem postou")
    func titulos() {
        func titulo(_ texto: String?, _ item: Int? = nil) -> String {
            var info = try! YTInfo.decode(Data(#"{"id":"1","extractor_key":"Twitter","uploader":"Ana"}"#.utf8))
            info.description = texto
            return PostReader.title(info, item: item)
        }
        #expect(titulo("Olha isso #gato #fofo https://t.co/abc\nsegunda linha") == "Olha isso")
        #expect(titulo("🎉🎉\nAgora sim") == "Agora sim")
        #expect(titulo("https://t.co/abc") == "Vídeo de Ana")
        #expect(titulo("#gato #fofo") == "Vídeo de Ana")
        #expect(titulo(nil, 2) == "Vídeo 2 de Ana")
        let longo = titulo(String(repeating: "palavra ", count: 40))
        #expect(longo.count <= PostReader.titleLimit + 1 && longo.hasSuffix("palavra…"))
    }

    @Test("Erros de cada site", arguments: [
        ("ERROR: [twitter] 20: No video could be found in this tweet", VideoSite.x, DownlyError.noVideo),
        ("ERROR: [Pinterest] 9: No video formats found!; please report this issue on https://…", .pinterest, .noVideo),
        ("ERROR: [twitter] 1: NSFW tweet requires authentication. Use --cookies", .x, .ageRestricted),
        ("ERROR: [twitter] 1: You are not authorized to view this protected tweet. Use --cookies", .x, .privateVideo),
        ("ERROR: [twitter] 1: Requested tweet is unavailable", .x, .videoUnavailable),
        ("ERROR: [Instagram] a: Instagram sent an empty media response. Check if … use --cookies …, please report this issue", .instagram, .loginRequired),
        ("ERROR: [Instagram] a: The webpage request was redirected to the login page. You have exceeded the rate-limit for accessing posts anonymously. Use --cookies", .instagram, .blockedBySite),
        ("ERROR: [Instagram] a: This content is only available for registered users who follow this account. Use --cookies", .instagram, .privateVideo),
        ("ffmpeg: Stream map '0:a:0' matches no streams.", .pinterest, .noAudio),
    ])
    func erros(stderr: String, site: VideoSite, esperado: DownlyError) {
        #expect(ErrorClassifier.classify(stderr: stderr, exitCode: 1, site: site) == esperado)
    }

    @Test("A fila gravada pela versão 1.0 continua legível")
    func filaAntiga() throws {
        let link = try JSONDecoder().decode(VideoLink.self, from: Data(#"{"kind":{"video":{"id":"aqz-KE-bpKQ"}},"isMusic":false}"#.utf8))
        #expect(link.url.absoluteString == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
        #expect(try JSONDecoder().decode(DownlyError.self, from: Data(#"{"blockedByYouTube":{}}"#.utf8)) == .blockedBySite)
        #expect(try JSONDecoder().decode(DownlyError.self, from: Data(#"{"youtubeChanged":{"detail":"x"}}"#.utf8)) == .siteChanged(detail: "x"))
        let post = VideoLink(kind: .post(site: .x, id: "20", item: 2))
        #expect(try JSONDecoder().decode(VideoLink.self, from: JSONEncoder().encode(post)) == post)
    }
}
