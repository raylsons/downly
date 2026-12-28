import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import DownlyCore

extension ComProcessos {
    /// A etapa final da música (`FFmpegJobs.finishMusic`, a mesma que o `Downloader` chama
    /// depois de baixar) com arquivos locais: um tom gerado pelo ffmpeg das ferramentas
    /// preparadas e uma capa 16:9 como as miniaturas do YouTube. Não usa rede.
    @Suite("Música sem rede: conversão, tags e capa", .enabled(if: FerramentasPreparadas.disponiveis))
    struct MusicaLocalTests {
        let pasta = PastaTemporaria("downly-musica-local")
        var locator: ToolLocator {
            ToolLocator(embedded: .preparedFolder(FerramentasPreparadas.bin),
                        supportDirectory: pasta.url.appending(path: "Suporte", directoryHint: .isDirectory))
        }

        static let tags = MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno & Trio Cajueiro",
                                        album: "Varanda Sessions — Ao Vivo")

        @Test("M4A sem recodificar, MP3 e WAV: título, artista, álbum e capa quadrada lidos pelo AVFoundation",
              arguments: [(AudioFormat.m4a, true), (.m4a, false), (.mp3, false), (.wav, false)])
        func formato(_ formato: AudioFormat, copiar: Bool) async throws {
            let tools = try await locator.resolve()
            let trabalho = pasta.url.appending(path: "\(formato.fileExtension)-\(copiar)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: trabalho, withIntermediateDirectories: true)
            let audio = trabalho.appending(path: "audio.m4a")
            let capa = trabalho.appending(path: "capa.jpg")
            try await ffmpeg(tools, ["-f", "lavfi", "-i", "sine=frequency=440:duration=4",
                                     "-c:a", "aac_at", "-b:a", "128k", audio.path])
            try await ffmpeg(tools, ["-f", "lavfi", "-i", "testsrc2=size=1280x720",
                                     "-frames:v", "1", "-q:v", "3", capa.path])

            let saida = trabalho.appending(path: "final.\(formato.fileExtension)")
            try await FFmpegJobs.finishMusic(
                audio: audio, cover: capa, output: saida, format: formato, metadata: Self.tags,
                copyAudio: copiar, duration: 4, tools: tools, onFraction: { _, _ in }
            )

            #expect(await MediaCheck.inspect(saida).isPlayable)
            let lido = await MediaCheck.readMetadata(saida)
            #expect(lido.metadata == Self.tags, "tags de \(formato)")
            #expect(lido.hasArtwork, "capa de \(formato)")
            let lados = try await ladosDaCapa(saida)
            #expect(lados.0 == lados.1 && lados.0 == 720, "capa \(lados) de \(formato)")

            if formato == .m4a {
                // "Som original": com cópia, o áudio sai idêntico (mesmo tamanho, folga do contêiner).
                let antes = FileNaming.size(of: audio), depois = FileNaming.size(of: saida)
                let capaBytes = FileNaming.size(of: capa)
                if copiar {
                    #expect(depois < antes + capaBytes + 20_000, "M4A copiado cresceu demais: \(antes) → \(depois)")
                }
                let faixa = try #require(try await AVURLAsset(url: saida).loadTracks(withMediaType: .audio).first)
                let descricao = try #require(try await faixa.load(.formatDescriptions).first)
                #expect(MediaCheck.fourCC(CMFormatDescriptionGetMediaSubType(descricao)) == "aac ")
            }
            if formato == .wav {
                // O bloco id3 fica depois do áudio e o tamanho RIFF cobre o arquivo inteiro.
                let dados = try Data(contentsOf: saida)
                let riff = dados.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                #expect(Int(UInt32(littleEndian: riff)) + 8 == dados.count)
                #expect(dados.range(of: Data("id3 ".utf8)) != nil)
                // `-rf64 auto`: abaixo de 4 GB continua RIFF, com o JUNK reservado para virar RF64.
                #expect(dados.prefix(4) == Data("RIFF".utf8))
                #expect(dados.prefix(64).range(of: Data("JUNK".utf8)) != nil)
            }
        }

        func ffmpeg(_ tools: ResolvedTools, _ args: [String]) async throws {
            let r = try await ProcessRunner.run(tools.paths.ffmpeg,
                                                arguments: ["-hide_banner", "-nostdin", "-loglevel", "error", "-y"] + args,
                                                environment: tools.environment)
            #expect(r.exitCode == 0, "ffmpeg: \(r.stderr)")
        }

        /// Largura e altura da capa como o AVFoundation a entrega.
        func ladosDaCapa(_ url: URL) async throws -> (Int, Int) {
            let itens = try await AVURLAsset(url: url).load(.metadata)
            let capa = try #require(AVMetadataItem.metadataItems(from: itens, filteredByIdentifier: .commonIdentifierArtwork).first
                ?? itens.first { $0.commonKey == .commonKeyArtwork })
            let dados = try #require(try await capa.load(.dataValue))
            let fonte = try #require(CGImageSourceCreateWithData(dados as CFData, nil))
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(fonte, 0, nil) as? [CFString: Any])
            return (props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? -1)
        }
    }
}
