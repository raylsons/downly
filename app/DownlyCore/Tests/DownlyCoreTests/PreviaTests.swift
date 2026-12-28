import Foundation
import Testing
@testable import DownlyCore

@Suite("Prévia e escolha de formatos")
struct PreviaTests {
    let comAV1 = MediaCapabilities(decodesAV1: true)
    let semAV1 = MediaCapabilities(decodesAV1: false)

    func previa(_ amostra: String, _ caps: MediaCapabilities, link: String = "https://youtu.be/apiu3pTIwuY") throws -> VideoPreview {
        PreviewBuilder.video(try Amostra.info(amostra), link: try VideoLink(link), capabilities: caps)
    }

    @Test("Qualidades vêm só dos formatos reais, da maior para a menor")
    func qualidadesReais() throws {
        let p = try previa("video-4k-daily-dweebs.json", comAV1)
        #expect(p.title == "The Daily Dweebs - 8K UHD Stereoscopic 3D")
        #expect(p.channel == "Blender Studio")
        #expect(p.duration == 60)
        #expect(p.videoOptions.map(\.quality) == [.p4320, .p2160, .p1440, .p1080, .p720, .p480, .p360, .p240, .p144])
        #expect(p.defaultVideoOption?.quality == .p1080)

        let caminandes = try previa("video-1080-caminandes.json", comAV1, link: "https://youtu.be/Z4C82eyhwgU")
        #expect(caminandes.videoOptions.first?.quality == .p1080)
        let acimaDe1080 = caminandes.videoOptions.contains { $0.quality > .p1080 }
        #expect(!acimaDe1080)
    }

    @Test("Até 1080p: H.264 + AAC, sem conversão, tamanho exato")
    func ate1080H264() throws {
        let p = try previa("video-4k-daily-dweebs.json", comAV1)
        let hd = try #require(p.videoOptions.first { $0.quality == .p1080 })
        #expect(hd.sourceCodec == .h264)
        #expect(!hd.needsConversion)
        // 137 (9.360.360) + 140 (973.035): o YouTube informou os dois.
        #expect(hd.size == SizeEstimate(bytes: 9_360_360 + 973_035, isEstimate: false))

        let plans = FormatSelector.videoPlans(formats: try Amostra.info("video-4k-daily-dweebs.json").formats!, duration: 60, capabilities: comAV1)
        let plan = try #require(FormatSelector.plan(for: .p1080, in: plans))
        #expect(plan.formatSelector == "137+140")
    }

    @Test("4K com AV1 em hardware: AV1 sem conversão")
    func quatroKComAV1() throws {
        let p = try previa("video-4k-daily-dweebs.json", comAV1)
        let uhd = try #require(p.videoOptions.first { $0.quality == .p2160 })
        #expect(uhd.label == "4K")
        #expect(uhd.sourceCodec == .av1)
        #expect(uhd.outputCodec == .av1)
        #expect(!uhd.needsConversion)
        #expect(uhd.size?.isEstimate == false)
    }

    @Test("4K sem AV1 em hardware: converte para HEVC e o tamanho vira estimativa")
    func quatroKSemAV1() throws {
        let p = try previa("video-4k-daily-dweebs.json", semAV1)
        let uhd = try #require(p.videoOptions.first { $0.quality == .p2160 })
        #expect(uhd.needsConversion)
        #expect(uhd.sourceCodec == .av1) // baixa o AV1 (menor) e o ffmpeg decodifica com dav1d
        #expect(uhd.outputCodec == .hevc)
        #expect(uhd.size?.isEstimate == true)
        // 1080p continua em H.264 sem conversão.
        #expect(p.videoOptions.first { $0.quality == .p1080 }?.needsConversion == false)
    }

    @Test("Cinema 3840×1608 conta como 4K; Short em pé pelo lado curto")
    func degraus() throws {
        let p = try previa("video-cinema-charge.json", comAV1, link: "https://youtu.be/UXqq0ZvbOnk")
        #expect(p.videoOptions.first?.quality == .p2160)
        #expect(p.videoOptions.first?.height == 1608)
        #expect(VideoQuality(width: 1080, height: 1920) == .p1080)
        #expect(VideoQuality(width: 1440, height: 1080) == .p1080)
        #expect(VideoQuality(width: 3840, height: 2160) == .p2160)
        #expect(VideoQuality(width: 1280, height: 534) == .p720)
        #expect(VideoQuality(width: 7680, height: 4320).label == "8K")
    }

    @Test("60 fps: prefere HTTPS ao HLS e evita áudio DRC e 5.1")
    func sessentaQuadros() throws {
        let info = try Amostra.info("video-60fps-bbb.json")
        let plans = FormatSelector.videoPlans(formats: info.formats!, duration: info.duration, capabilities: comAV1)
        let hd = try #require(FormatSelector.plan(for: .p1080, in: plans))
        #expect(hd.videoFormatID == "299") // avc1 60 fps por HTTPS, não o 312 (m3u8)
        #expect(hd.audioFormatID == "140")
        #expect(hd.fps == 60)
    }

    @Test("Qualidade pedida acima do que o vídeo tem cai para a maior disponível")
    func planoMaisProximo() throws {
        let info = try Amostra.info("video-1080-caminandes.json")
        let plans = FormatSelector.videoPlans(formats: info.formats!, duration: info.duration, capabilities: comAV1)
        #expect(FormatSelector.plan(for: .p2160, in: plans)?.quality == .p1080)
        #expect(FormatSelector.plan(for: .p720, in: plans)?.quality == .p720)
    }

    @Test("Música: M4A sem reconverter, MP3 e WAV estimados, metadados do YouTube Music")
    func musica() throws {
        let p = try previa("musica-youtube-music.json", comAV1, link: "https://music.youtube.com/watch?v=MdzF0rFOC9Y")
        #expect(p.musicOptions.map(\.format) == [.m4a, .mp3, .wav])
        let m4a = try #require(p.musicOptions.first { $0.format == .m4a })
        #expect(m4a.size == SizeEstimate(bytes: 2_025_774, isEstimate: false))
        #expect(p.musicOptions.first { $0.format == .mp3 }?.size == SizeEstimate(bytes: 125 * 32_000, isEstimate: true))
        #expect(p.musicOptions.first { $0.format == .wav }?.size == SizeEstimate(bytes: 125 * 48_000 * 4, isEstimate: true))
        #expect(p.suggestedMetadata == MusicMetadata(title: "Monkeys Spinning Monkeys", artist: "Kevin MacLeod", album: "25 Years (Volume 2)"))
        #expect(p.link.isMusic)

        let plan = try #require(FormatSelector.audioPlan(.m4a, formats: try Amostra.info("musica-youtube-music.json").formats!, duration: 125))
        #expect(plan.audioFormatID == "140")
        #expect(plan.copiesAudio)
        let mp3 = try #require(FormatSelector.audioPlan(.mp3, formats: try Amostra.info("musica-youtube-music.json").formats!, duration: 125))
        #expect(mp3.audioFormatID == "251") // melhor fonte para reconverter
    }

    @Test("Metadados sugeridos a partir do título", arguments: [
        // Canal que não é de música e não é o artista: na dúvida, o título fica inteiro (fase 4).
        ("Lia Moreno – Maré Mansa (ao vivo na varanda)", "Estúdio Varanda", MusicMetadata(title: "Lia Moreno – Maré Mansa", artist: "Estúdio Varanda")),
        ("Lia Moreno – Maré Mansa (ao vivo na varanda)", "Lia Moreno", MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno")),
        ("Artista - Canção (Official Music Video)", "ArtistaVEVO", MusicMetadata(title: "Canção", artist: "Artista")),
        ("Canção (feat. Fulana)", "Artista - Topic", MusicMetadata(title: "Canção (feat. Fulana)", artist: "Artista")),
        ("Só o título [Clipe Oficial]", "Canal", MusicMetadata(title: "Só o título", artist: "Canal")),
    ])
    func metadadosPorTitulo(titulo: String, canal: String, esperado: MusicMetadata) {
        let m = PreviewBuilder.suggestedMetadata(title: titulo, channel: canal, track: nil, artists: nil, artist: nil, album: nil)
        #expect(m == esperado)
    }

    @Test("Data de publicação e miniatura")
    func dataEMiniatura() throws {
        let p = try previa("video-60fps-bbb.json", comAV1, link: "https://youtu.be/aqz-KE-bpKQ")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Cuiaba")!
        let date = try #require(p.uploadDate)
        #expect(calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: 2014, month: 11, day: 10))
        #expect(p.thumbnailURL?.scheme == "https")
        #expect(!p.isLive)
    }

    @Test("Playlist rápida: itens, durações e tamanho estimado")
    func playlist() throws {
        let link = try VideoLink("https://www.youtube.com/playlist?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz")
        let p = PreviewBuilder.playlist(try Amostra.info("playlist-blender.json"), link: link)
        #expect(p.title == "Blender Open Movies")
        #expect(p.channel == "Blender Studio")
        #expect(p.itemCount == 18)
        #expect(p.items.count == 18)
        let primeiro = try #require(p.items.first)
        #expect(primeiro.id == "39h7ZJbRcsw")
        #expect(primeiro.duration == 82)
        #expect(primeiro.isAvailable)
        #expect(primeiro.thumbnailURL?.host == "i.ytimg.com")
        #expect(primeiro.suggestedMetadata.album == "Blender Open Movies")
        let m4a = try #require(primeiro.estimatedSize(for: .music(.m4a, nil)))
        #expect(m4a.isEstimate)
        #expect(m4a.bytes == Int64(82 * 130_000 / 8))
        let total = try #require(p.estimatedSize(of: Set(p.items.prefix(2).map(\.id)), choice: .music(.m4a, nil)))
        #expect(total.bytes == Int64(82 * 130_000 / 8) + Int64(391 * 130_000 / 8))
    }

    @Test("Tamanho legível em português")
    func tamanhoLegivel() {
        #expect(SizeEstimate.format(379_000_000) == "379 MB")
        #expect(SizeEstimate.format(1_700_000_000) == "1,7 GB")
    }
}
