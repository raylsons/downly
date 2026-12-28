import Foundation
import Testing
@testable import DownlyCore

/// Defeito 7 da revisão 5B: WAV que passava de 4 GB falhava no fim, depois de converter tudo,
/// e ainda ficava com um byte a mais.
@Suite("WAV acima de 4 GB (revisão 5B, defeito 7)")
struct WAVGrandeTests {
    let tags = MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno", album: "Varanda Sessions")

    @Test("Acima do limite: o WAV fica intacto, válido e sem o bloco id3, sem erro")
    func acimaDoLimite() async throws {
        let pasta = PastaTemporaria()
        let wav = pasta.url.appending(path: "longo.wav")
        let original = FaseTresTests.wavSilencioso(segundos: 1)
        try original.write(to: wav)
        // Limite injetado: o próprio arquivo já ocupa tudo, o bloco não cabe.
        let resultado = try WAVTags.append(to: wav, metadata: tags, coverJPEG: try FaseTresTests.jpegQuadrado(64),
                                           limit: UInt64(original.count - 8))
        #expect(resultado == .skippedTooLarge)
        #expect(try Data(contentsOf: wav) == original, "o arquivo foi alterado")
        let midia = await MediaCheck.inspect(wav)
        #expect(midia.isPlayable)
    }

    @Test("No limite exato o bloco ainda entra; um byte abaixo, não")
    func fronteira() throws {
        let pasta = PastaTemporaria()
        let wav = pasta.url.appending(path: "x.wav")
        let original = FaseTresTests.wavSilencioso(segundos: 1)
        let semCapa = MusicMetadata(title: "Só título")
        let bloco = 8 + ID3v23.tag(metadata: semCapa, coverJPEG: nil).count
        let necessario = UInt64(original.count + bloco + bloco % 2 - 8)

        try original.write(to: wav)
        #expect(try WAVTags.append(to: wav, metadata: semCapa, coverJPEG: nil, limit: necessario - 1) == .skippedTooLarge)
        #expect(try Data(contentsOf: wav) == original)
        #expect(try WAVTags.append(to: wav, metadata: semCapa, coverJPEG: nil, limit: necessario) == .tagged)
        #expect(UInt64(try Data(contentsOf: wav).count - 8) == necessario)
    }

    @Test("Arquivo de mais de 4 GB (esparso, não ocupa disco): não falha nem ganha byte a mais")
    func esparsoDeQuatroGB() throws {
        let pasta = PastaTemporaria()
        let wav = pasta.url.appending(path: "enorme.wav")
        try FaseTresTests.wavSilencioso(segundos: 0).write(to: wav)
        // Tamanho ímpar: a versão antiga gravava o byte de alinhamento e só depois desistia.
        let tamanho = UInt64(UInt32.max) + 2
        let handle = try FileHandle(forWritingTo: wav)
        try handle.truncate(atOffset: tamanho)
        try handle.close()

        let resultado = try WAVTags.append(to: wav, metadata: tags, coverJPEG: nil)
        #expect(resultado == .skippedTooLarge)
        let depois = try FileManager.default.attributesOfItem(atPath: wav.path)[.size] as? UInt64
        #expect(depois == tamanho)
    }
}

extension ComProcessos {
    @Suite("WAV em RF64 pelo ffmpeg (revisão 5B, defeito 7)", .enabled(if: FerramentasPreparadas.disponiveis))
    struct WAVRF64Tests {
        @Test("RF64 do ffmpeg: aceito sem o bloco id3 e aberto pelo AVFoundation com a duração inteira")
        func rf64() async throws {
            let pasta = PastaTemporaria("downly-rf64")
            let tools = try await ToolLocator(embedded: .preparedFolder(FerramentasPreparadas.bin),
                                              supportDirectory: pasta.url.appending(path: "Suporte")).resolve()
            let wav = pasta.url.appending(path: "rf64.wav")
            // `always` força o RF64 num arquivo pequeno: é o que `auto` grava acima de 4 GB.
            let r = try await ProcessRunner.run(tools.paths.ffmpeg, arguments: [
                "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
                "-c:a", "pcm_s16le", "-rf64", "always", wav.path,
            ], environment: tools.environment)
            try #require(r.exitCode == 0, "ffmpeg: \(r.stderr)")
            let antes = try Data(contentsOf: wav)
            #expect(antes.prefix(4) == Data("RF64".utf8))

            #expect(try WAVTags.append(to: wav, metadata: MusicMetadata(title: "x"), coverJPEG: nil) == .skippedTooLarge)
            #expect(try Data(contentsOf: wav) == antes)
            let midia = await MediaCheck.inspect(wav)
            #expect(midia.isPlayable)
            #expect(abs((midia.duration ?? 0) - 2) < 0.05)
        }
    }
}
