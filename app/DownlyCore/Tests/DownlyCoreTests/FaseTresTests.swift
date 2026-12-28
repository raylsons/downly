import AppKit
import Foundation
import Testing
@testable import DownlyCore

@Suite("Música e playlist (fase 3)")
struct FaseTresTests {
    @Test("\"Som original\" só quando o M4A sai sem reconverter")
    func somOriginal() throws {
        let p = PreviewBuilder.video(
            try Amostra.info("musica-youtube-music.json"),
            link: try VideoLink("https://music.youtube.com/watch?v=MdzF0rFOC9Y"),
            capabilities: MediaCapabilities(decodesAV1: true)
        )
        let m4a = try #require(p.musicOptions.first { $0.format == .m4a })
        #expect(m4a.keepsOriginalAudio)
        #expect(m4a.subtitle == "Som original")
        #expect(p.musicOptions.first { $0.format == .mp3 }?.keepsOriginalAudio == false)

        // Sem AAC na fonte o M4A é reconvertido: não é "Som original".
        let semAAC = try Amostra.info("musica-youtube-music.json").formats!.filter { !$0.isAAC }
        let plano = try #require(FormatSelector.audioPlan(.m4a, formats: semAAC, duration: 125))
        #expect(!plano.copiesAudio)
        let opcao = MusicOption(format: .m4a, size: plano.outputSize, keepsOriginalAudio: plano.copiesAudio)
        #expect(opcao.subtitle == "Convertido para AAC")
    }

    @Test("Itens privados, removidos, só para membros e ao vivo ficam indisponíveis com o motivo")
    func indisponiveis() throws {
        let json = """
        {"_type": "playlist", "id": "PLteste", "title": "Teste", "channel": "Canal", "playlist_count": 6,
         "entries": [
          {"id": "aaaaaaaaaaa", "title": "Livre", "duration": 60},
          {"id": "bbbbbbbbbbb", "title": "[Private video]", "duration": null},
          {"id": "ccccccccccc", "title": "[Deleted video]", "duration": null},
          {"id": "ddddddddddd", "title": "Só membros", "duration": 90, "availability": "subscriber_only"},
          {"id": "eeeeeeeeeee", "title": "Estreia", "live_status": "is_upcoming"},
          {"id": "fffffffffff", "title": "[Vídeo privado]"}
         ]}
        """
        let info = try YTInfo.decode(Data(json.utf8))
        let p = PreviewBuilder.playlist(info, link: try VideoLink("https://www.youtube.com/playlist?list=PLteste"))
        #expect(p.items.map(\.unavailability) == [nil, .privateVideo, .removed, .membersOnly, .live, .privateVideo])
        #expect(p.items.map(\.isAvailable) == [true, false, false, false, false, false])
        #expect(p.items.first?.link?.videoID == "aaaaaaaaaaa")
    }

    @Test("WAV: título, artista, álbum (com acentos) e capa lidos pelo AVFoundation")
    func wavComTags() async throws {
        let pasta = PastaTemporaria()
        let wav = pasta.url.appending(path: "teste.wav")
        try Self.wavSilencioso(segundos: 1).write(to: wav)
        let tags = MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno", album: "Varanda Sessions")
        try WAVTags.append(to: wav, metadata: tags, coverJPEG: try Self.jpegQuadrado(64))

        let lido = await MediaCheck.readMetadata(wav)
        #expect(lido.metadata == tags)
        #expect(lido.hasArtwork)
        #expect(await MediaCheck.inspect(wav).isPlayable)
        // O cabeçalho RIFF continua batendo com o tamanho do arquivo.
        let bytes = try Data(contentsOf: wav)
        let riff = bytes[4..<8].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(Int(UInt32(littleEndian: riff)) == bytes.count - 8)
    }

    @Test("WAV sem álbum e sem capa: grava só o que existe")
    func wavParcial() async throws {
        let pasta = PastaTemporaria()
        let wav = pasta.url.appending(path: "teste.wav")
        try Self.wavSilencioso(segundos: 1).write(to: wav)
        try WAVTags.append(to: wav, metadata: MusicMetadata(title: "Só título", artist: "Fulana"), coverJPEG: nil)
        let lido = await MediaCheck.readMetadata(wav)
        #expect(lido.metadata == MusicMetadata(title: "Só título", artist: "Fulana", album: ""))
        #expect(!lido.hasArtwork)
    }

    @Test("Arquivo que não é WAV não é alterado")
    func naoEWAV() throws {
        let pasta = PastaTemporaria()
        let arquivo = pasta.url.appending(path: "x.wav")
        try Data("não é wav".utf8).write(to: arquivo)
        #expect(throws: WAVTags.Failure.notWAV) {
            try WAVTags.append(to: arquivo, metadata: MusicMetadata(title: "x"), coverJPEG: nil)
        }
        #expect(try Data(contentsOf: arquivo) == Data("não é wav".utf8))
    }

    @Test("Tamanho sincronizado do cabeçalho ID3")
    func syncsafe() {
        #expect(ID3v23.syncsafe(0) == Data([0, 0, 0, 0]))
        #expect(ID3v23.syncsafe(257) == Data([0, 0, 2, 1]))
        #expect(ID3v23.syncsafe(0x0FFF_FFFF) == Data([0x7F, 0x7F, 0x7F, 0x7F]))
    }

    // MARK: - Apoio

    /// WAV PCM 16 bits estéreo 44,1 kHz com silêncio.
    static func wavSilencioso(segundos: Int) -> Data {
        let dados = 44_100 * 4 * segundos
        var d = Data("RIFF".utf8)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        u32(36 + dados)
        d.append(Data("WAVEfmt ".utf8))
        u32(16); u16(1); u16(2); u32(44_100); u32(44_100 * 4); u16(4); u16(16)
        d.append(Data("data".utf8))
        u32(dados)
        d.append(Data(count: dados))
        return d
    }

    static func jpegQuadrado(_ lado: Int) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: lado, pixelsHigh: lado, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: .jpeg, properties: [:]))
    }
}

@Suite("YouTube recusando esta conexão")
struct BloqueioTests {
    /// Saída real do yt-dlp 2026.11.23 neste Mac em 16/12/2026, quando o
    /// YouTube passou a recusar todo vídeo a partir deste IP.
    static let saidaReal = """
        WARNING: [youtube] No title found in player responses; falling back to title from initial data. Other metadata may also be missing
        ERROR: [youtube] MdzF0rFOC9Y: Sign in to confirm you’re not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication. See  https://github.com/yt-dlp/yt-dlp/wiki/FAQ#how-do-i-pass-cookies-to-yt-dlp  for how to manually pass cookies. Also see  https://github.com/yt-dlp/yt-dlp/wiki/Extractors#exporting-youtube-cookies  for tips on effectively exporting YouTube cookies
        """

    @Test("A mensagem real vira bloqueio, não login nem 'atualize o yt-dlp'")
    func mensagemReal() {
        let erro = ErrorClassifier.classify(stderr: Self.saidaReal, exitCode: 1)
        #expect(erro == .blockedBySite)
        #expect(erro != .loginRequired)
        #expect(erro != .ageRestricted)
        #expect(!erro.suggestsUpdatingYtDlp)
        #expect(erro.suggestion.contains("recusando pedidos desta conexão"))
    }
}

@Suite("Pausar um grupo")
struct PausarGrupoTests {
    @Test("Pausar vários de uma vez não deixa a fila começar o próximo")
    func pausarVarios() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 2)
        let lista = pedidos(5)
        await fila.enqueue(lista)
        try await esperar("dois começarem") { await motor.controle.iniciados.count == 2 }
        await fila.pause(lista.map(\.id))
        try await esperar("todos pausados") {
            await fila.snapshot.allSatisfy { if case .paused = $0.state { true } else { false } }
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await motor.controle.iniciados.count == 2)
    }
}
