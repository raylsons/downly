import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import DownlyCore

/// Conteúdo usado (licença livre):
/// - "The Daily Dweebs" (Blender Studio, CC BY 4.0, 60 s, até 8K): 1080p, 4K e playlist.
/// - "Big Buck Bunny 60fps 4K" (Blender Foundation, CC BY 3.0): pausa, retomada e cancelamento.
/// - "Caminandes 2: Gran Dillama" (Blender, CC BY): segundo item do cancelamento.
/// - "Monkeys Spinning Monkeys" (Kevin MacLeod, CC BY 4.0, YouTube Music): música e metadados.
/// - Playlist "Blender Open Movies" (Blender Studio).
///
/// Ligue com `DOWNLY_INTEGRACAO=1`. Usa só `app/Ferramentas/bin` (rode `preparar.sh` antes) e
/// grava tudo numa pasta temporária apagada no fim.
enum Integracao {
    static var ligada: Bool {
        ProcessInfo.processInfo.environment["DOWNLY_INTEGRACAO"] == "1" && FerramentasPreparadas.disponiveis
    }

    static let dailyDweebs = "https://www.youtube.com/watch?v=apiu3pTIwuY"
    static let bigBuckBunny = "https://www.youtube.com/watch?v=aqz-KE-bpKQ"
    static let caminandes = "https://www.youtube.com/watch?v=Z4C82eyhwgU"
    static let kevinMacLeod = "https://music.youtube.com/watch?v=MdzF0rFOC9Y"
    static let playlist = "https://www.youtube.com/playlist?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz"
}

/// Registra o progresso recebido.
final class Registro: Sendable {
    let eventos = Mutex<[DownloadProgress]>([])
    var sink: @Sendable (DownloadProgress) -> Void { { p in self.eventos.withLock { $0.append(p) } } }
    var lista: [DownloadProgress] { eventos.withLock { $0 } }

    func conferirMonotonico() {
        let l = lista
        for (a, b) in zip(l, l.dropFirst()) {
            #expect(b.fraction >= a.fraction, "a fração voltou: \(a.fraction) → \(b.fraction)")
            #expect(b.downloadedBytes >= a.downloadedBytes, "os bytes voltaram")
        }
        #expect(l.last?.fraction == 1)
    }
}

extension ComProcessos {
    @Suite("Integração com rede (DOWNLY_INTEGRACAO=1)", .enabled(if: Integracao.ligada), .timeLimit(.minutes(10)))
    struct IntegracaoTests {
        let pasta = PastaTemporaria("downly-integracao")
        var suporte: URL { pasta.url.appending(path: "Suporte", directoryHint: .isDirectory) }
        var destino: URL { pasta.url.appending(path: "Destino", directoryHint: .isDirectory) }
        var locator: ToolLocator { ToolLocator(embedded: .preparedFolder(FerramentasPreparadas.bin), supportDirectory: suporte) }

        func motor(_ caps: MediaCapabilities = .current) -> Downloader {
            Downloader(locator: locator, capabilities: caps)
        }

        func pedido(_ link: String, _ escolha: DownloadChoice) throws -> DownloadRequest {
            DownloadRequest(link: try VideoLink(link), choice: escolha, destination: destino)
        }

        /// Processos das ferramentas de teste abertos por este processo de testes (e só por ele).
        func ytDlpVivos() -> [pid_t] {
            let bin = FerramentasPreparadas.bin.path
            return ProcessTree.tree(root: getpid(), in: ProcessTree.snapshot()).compactMap { e in
                guard let path = ProcessTree.executablePath(e.pid), path.hasPrefix(bin) else { return nil }
                return e.pid
            }
        }

        @Test("Ferramentas embutidas, ambiente sem Homebrew")
        func ferramentas() async throws {
            let tools = try await locator.resolve()
            #expect(tools.ytDlpVersion == "2026.12.12")
            #expect(tools.ytDlpOrigin == .embedded)
            #expect(tools.environment["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")
            #expect(!tools.environment.values.contains { $0.contains("homebrew") })
            for url in [tools.paths.ytDlp, tools.paths.ffmpeg, tools.paths.ffprobe, tools.paths.deno] {
                #expect(url.path.hasPrefix(FerramentasPreparadas.bin.path))
            }
            #expect(tools.ytDlpBaseArguments.contains("--ignore-config"))
            let status = await locator.status()
            #expect(status.map(\.name) == ["yt-dlp", "ffmpeg", "ffprobe", "deno"])
            let todasFuncionam = status.allSatisfy(\.isWorking)
            #expect(todasFuncionam)
            #expect(status.first { $0.name == "ffmpeg" }?.version == "9.1")
            #expect(status.first { $0.name == "deno" }?.version == "2.9.9")
        }

        @Test("Prévia de vídeo com qualidades reais")
        func previaVideo() async throws {
            let previa = try await motor().preview(try VideoLink(Integracao.dailyDweebs))
            guard case .video(let v) = previa else { Issue.record("esperava vídeo"); return }
            #expect(v.title == "The Daily Dweebs - 8K UHD Stereoscopic 3D")
            #expect(v.videoOptions.contains { $0.quality == .p2160 })
            let hd = try #require(v.videoOptions.first { $0.quality == .p1080 })
            #expect(hd.sourceCodec == .h264 && !hd.needsConversion && hd.size?.isEstimate == false)
            #expect(v.musicOptions.map(\.format) == [.m4a, .mp3, .wav])
        }

        @Test("Prévia de playlist e erros tipados")
        func previaPlaylistEErros() async throws {
            let m = motor()
            guard case .playlist(let p) = try await m.preview(try VideoLink(Integracao.playlist)) else {
                Issue.record("esperava playlist"); return
            }
            #expect(p.title == "Blender Open Movies")
            #expect(p.items.count >= 10)
            let todasComDuracao = p.items.allSatisfy { $0.duration != nil }
            #expect(todasComDuracao)
            await #expect(throws: DownlyError.videoUnavailable) {
                _ = try await m.preview(try VideoLink("https://youtu.be/a8hYJHrRm2M"))
            }
        }

        @Test("Vídeo 1080p: H.264 + AAC em MP4, abre no AVFoundation, nome sem sobrescrever")
        func video1080() async throws {
            let m = motor()
            let registro = Registro()
            let r = try await m.download(try pedido(Integracao.dailyDweebs, .video(.p1080)), progress: registro.sink)
            registro.conferirMonotonico()
            let fases = Set(registro.lista.map(\.phase))
            #expect(fases.isSuperset(of: [.preparing, .downloading, .merging, .finishing]))
            #expect(!fases.contains(.converting))
            #expect(r.fileURL.lastPathComponent == "The Daily Dweebs - 8K UHD Stereoscopic 3D.mp4")
            #expect(r.byteCount == FileNaming.size(of: r.fileURL))
            #expect(r.byteCount > 9_000_000)
            #expect(r.quality == .p1080 && r.videoCodec == .h264 && !r.convertedToHEVC)
            let relatorio = await MediaCheck.inspect(r.fileURL)
            #expect(relatorio.opensInQuickTime && relatorio.hasAudio)
            #expect(relatorio.videoCodecTag == "avc1")
            #expect(registro.lista.contains { $0.totalBytes == 9_360_360 + 973_035 })

            // De novo: não sobrescreve.
            let r2 = try await m.download(try pedido(Integracao.dailyDweebs, .video(.p1080)), progress: { _ in })
            #expect(r2.fileURL.lastPathComponent == "The Daily Dweebs - 8K UHD Stereoscopic 3D (2).mp4")
            #expect(FileManager.default.fileExists(atPath: r.fileURL.path))
            // Pasta de trabalho limpa.
            let parciais = suporte.appending(path: "Parciais")
            #expect(((try? FileManager.default.contentsOfDirectory(atPath: parciais.path)) ?? []).isEmpty)
        }

        @Test("4K: AV1 direto quando o chip decodifica; confere no AVFoundation", .enabled(if: MediaCheck.hardwareDecodesAV1))
        func quatroKAV1() async throws {
            let registro = Registro()
            let r = try await motor().download(try pedido(Integracao.dailyDweebs, .video(.p2160)), progress: registro.sink)
            registro.conferirMonotonico()
            #expect(r.quality == .p2160 && r.videoCodec == .av1 && !r.convertedToHEVC)
            let relatorio = await MediaCheck.inspect(r.fileURL)
            #expect(relatorio.opensInQuickTime)
            #expect(relatorio.videoCodecTag == "av01")
        }

        @Test("4K sem AV1 em hardware: converte para HEVC (VideoToolbox) e abre no QuickTime")
        func quatroKHEVC() async throws {
            let registro = Registro()
            let r = try await motor(MediaCapabilities(decodesAV1: false))
                .download(try pedido(Integracao.dailyDweebs, .video(.p2160)), progress: registro.sink)
            registro.conferirMonotonico()
            let avisouConversao = registro.lista.contains { $0.willConvert }
            #expect(avisouConversao)
            #expect(registro.lista.contains { $0.phase == .converting && ($0.phaseFraction ?? 0) > 0.5 })
            #expect(r.convertedToHEVC && r.videoCodec == .hevc && r.quality == .p2160)
            let relatorio = await MediaCheck.inspect(r.fileURL)
            #expect(relatorio.opensInQuickTime && relatorio.hasAudio)
            #expect(relatorio.videoCodecTag == "hvc1")
        }

        @Test("Música M4A, MP3 e WAV com título, artista, álbum e capa quadrada")
        func musica() async throws {
            let m = motor()
            let tags = MusicMetadata(title: "Macacos Girando", artist: "Kevin MacLeod", album: "Coletânea de Teste")
            for formato in [AudioFormat.m4a, .mp3] {
                let registro = Registro()
                let r = try await m.download(try pedido(Integracao.kevinMacLeod, .music(formato, tags)), progress: registro.sink)
                registro.conferirMonotonico()
                #expect(r.fileURL.lastPathComponent == "Kevin MacLeod - Macacos Girando.\(formato.fileExtension)")
                #expect(r.audioFormat == formato)
                let lido = await MediaCheck.readMetadata(r.fileURL)
                #expect(lido.metadata == tags, "metadados de \(formato)")
                #expect(lido.hasArtwork, "capa de \(formato)")
                #expect(await MediaCheck.inspect(r.fileURL).isPlayable)
                let capa = try await capaQuadrada(r.fileURL)
                #expect(capa.0 == capa.1 && capa.0 >= 300, "capa \(capa) de \(formato)")
            }
            // Sem metadados: usa os do YouTube Music.
            let wav = try await m.download(try pedido(Integracao.kevinMacLeod, .music(.wav, nil)), progress: { _ in })
            #expect(wav.fileURL.lastPathComponent == "Kevin MacLeod - Monkeys Spinning Monkeys.wav")
            #expect(await MediaCheck.inspect(wav.fileURL).isPlayable)
            let tagsWav = try await ffprobeTags(wav.fileURL)
            #expect(tagsWav["album"] == "25 Years (Volume 2)")
            #expect(tagsWav["artist"] == "Kevin MacLeod")
            // O bloco id3 é o que o macOS lê (AVFoundation e app Música), com capa.
            let lidoWav = await MediaCheck.readMetadata(wav.fileURL)
            #expect(lidoWav.metadata == MusicMetadata(title: "Monkeys Spinning Monkeys", artist: "Kevin MacLeod", album: "25 Years (Volume 2)"))
            #expect(lidoWav.hasArtwork)
        }

        @Test("Pausa encerra os processos e a retomada continua do arquivo parcial")
        func pausaERetomada() async throws {
            let m = motor()
            let fila = DownloadQueue(engine: m, maxConcurrent: 1)
            let p = try pedido(Integracao.bigBuckBunny, .video(.p1080))
            await fila.enqueue([p])
            try await esperarMuito("passar de 10%") {
                if case .running(let pr) = await fila.estado(p.id), pr.phase == .downloading { pr.fraction > 0.1 } else { false }
            }
            await fila.pause(p.id)
            try await esperarMuito("pausar") { if case .paused = await fila.estado(p.id) { true } else { false } }
            guard case .paused(let pausado?) = await fila.estado(p.id) else { Issue.record("sem progresso na pausa"); return }
            #expect(pausado.fraction < 1)
            try await esperarMuito("processos encerrarem") { ytDlpVivos().isEmpty }

            let pastaItem = suporte.appending(path: "Parciais/\(p.id.uuidString)")
            let parciais = try FileManager.default.contentsOfDirectory(at: pastaItem, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasSuffix(".part") }
            let tamanhoParcial = parciais.map(FileNaming.size(of:)).reduce(0, +)
            #expect(!parciais.isEmpty && tamanhoParcial > 10_000_000, "parciais: \(parciais)")

            // Retomada: o primeiro progresso já parte do que estava no disco.
            let primeiro = Mutex<DownloadProgress?>(nil)
            let observador = Task {
                for await itens in fila.updates() {
                    if case .running(let pr)? = itens.first?.state, pr.phase == .downloading {
                        primeiro.withLock { if $0 == nil { $0 = pr } }
                    }
                }
            }
            await fila.resume(p.id)
            try await esperarMuito("terminar", segundos: 400) { if case .completed = await fila.estado(p.id) { true } else { false } }
            observador.cancel()
            let inicio = try #require(primeiro.withLock { $0 })
            #expect(inicio.downloadedBytes >= tamanhoParcial - 2_000_000, "recomeçou do zero: \(inicio.downloadedBytes) < \(tamanhoParcial)")
            guard case .completed(let r) = await fila.estado(p.id) else { return }
            #expect(await MediaCheck.inspect(r.fileURL).opensInQuickTime)
            #expect(!FileManager.default.fileExists(atPath: pastaItem.path))
        }

        @Test("Cancelar apaga só os parciais do item cancelado")
        func cancelar() async throws {
            let m = motor()
            let parciais = suporte.appending(path: "Parciais")
            // Parcial de outro item, que não pode ser tocado.
            let outro = parciais.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: outro, withIntermediateDirectories: true)
            try Data("parcial".utf8).write(to: outro.appending(path: "midia.f137.mp4.part"))

            let fila = DownloadQueue(engine: m, maxConcurrent: 2)
            let grande = try pedido(Integracao.bigBuckBunny, .video(.p1080))
            let pequeno = try pedido(Integracao.caminandes, .video(.p720))
            await fila.enqueue([grande, pequeno])
            try await esperarMuito("o grande baixar") {
                if case .running(let pr) = await fila.estado(grande.id), pr.phase == .downloading { pr.fraction > 0.05 } else { false }
            }
            await fila.cancel(grande.id)
            try await esperarMuito("cancelar") { await fila.estado(grande.id) == .cancelled }
            try await esperarMuito("apagar os parciais") {
                !FileManager.default.fileExists(atPath: parciais.appending(path: grande.id.uuidString).path)
            }
            try await esperarMuito("o pequeno terminar", segundos: 300) {
                if case .completed = await fila.estado(pequeno.id) { true } else { false }
            }
            #expect(FileManager.default.fileExists(atPath: outro.appending(path: "midia.f137.mp4.part").path))
            try await esperarMuito("processos encerrarem") { ytDlpVivos().isEmpty }
            let arquivos = try FileManager.default.contentsOfDirectory(atPath: destino.path)
            #expect(arquivos == ["\"Caminandes 2 - Gran Dillama\" - Blender Animated Short.mp4"])
        }

        @Test("Playlist: escolhe itens e baixa música pela fila, na ordem")
        func playlist() async throws {
            let m = motor()
            guard case .playlist(let p) = try await m.preview(try VideoLink(Integracao.playlist)) else {
                Issue.record("esperava playlist"); return
            }
            let escolhidos = p.items.filter { $0.isAvailable && ($0.duration ?? 999) <= 90 }.prefix(2)
            #expect(escolhidos.count == 2)
            let fila = DownloadQueue(engine: m, maxConcurrent: 1)
            let pedidos = try escolhidos.map {
                DownloadRequest(link: try #require($0.link), choice: .music(.m4a, $0.suggestedMetadata),
                                destination: destino, title: $0.title, thumbnailURL: $0.thumbnailURL)
            }
            await fila.enqueue(pedidos)
            try await esperarMuito("todos prontos", segundos: 300) {
                await fila.snapshot.allSatisfy { if case .completed = $0.state { true } else { false } }
            }
            for (item, pedido) in zip(escolhidos, pedidos) {
                guard case .completed(let r) = await fila.estado(pedido.id) else { continue }
                let lido = await MediaCheck.readMetadata(r.fileURL)
                #expect(lido.metadata.album == "Blender Open Movies")
                #expect(lido.metadata.title == item.suggestedMetadata.title)
                #expect(lido.hasArtwork)
            }
        }

        @Test("Atualização do yt-dlp: GitHub oficial, soma conferida, troca atômica, embutida intacta")
        func atualizacao() async throws {
            let embutido = FerramentasPreparadas.bin.appending(path: "yt-dlp/yt-dlp_macos")
            let antes = SHA256.hash(data: try Data(contentsOf: embutido))
            let updater = YtDlpUpdater(locator: locator)
            let ultima = try await updater.latestVersion()
            #expect(YtDlpVersion.isValid(ultima))
            if ultima == "2026.12.12" {
                #expect(try await updater.update() == .alreadyCurrent(version: "2026.12.12"))
            }
            try await updater.install(version: ultima)
            let atual = suporte.appending(path: "yt-dlp/atual")
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: atual.path) == "versoes/\(ultima)")
            let tools = try await locator.resolve()
            // Empate fica com a embutida; mais nova fica com a atualizada.
            #expect(tools.ytDlpOrigin == (ultima == "2026.12.12" ? .embedded : .updated))
            #expect(SHA256.hash(data: try Data(contentsOf: embutido)) == antes)

            // Atualizada quebrada: a embutida assume.
            let falsa = suporte.appending(path: "yt-dlp/versoes/2099.01.01")
            try FileManager.default.createDirectory(at: falsa, withIntermediateDirectories: true)
            try Data("não é um executável".utf8).write(to: falsa.appending(path: "yt-dlp_macos"))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: falsa.appending(path: "yt-dlp_macos").path)
            try FileManager.default.removeItem(at: atual)
            try FileManager.default.createSymbolicLink(atPath: atual.path, withDestinationPath: "versoes/2099.01.01")
            VersionProbe.clearCache()
            let reserva = try await locator.resolve()
            #expect(reserva.ytDlpOrigin == .embedded)
            #expect(reserva.ytDlpVersion == "2026.12.12")
        }

        // MARK: - Apoio

        func esperarMuito(_ descricao: String, segundos: Double = 120, ate condicao: @Sendable () async -> Bool) async throws {
            let limite = Date().addingTimeInterval(segundos)
            while !(await condicao()) {
                guard Date() < limite else {
                    Issue.record("tempo esgotado: \(descricao)")
                    throw CancellationError()
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        func ffprobe(_ url: URL, _ args: [String]) async throws -> String {
            let tools = try await locator.resolve()
            let r = try await ProcessRunner.run(tools.paths.ffprobe, arguments: ["-v", "error"] + args + [url.path],
                                                environment: tools.environment, collectStdout: true)
            return String(decoding: r.stdout, as: UTF8.self)
        }

        func capaQuadrada(_ url: URL) async throws -> (Int, Int) {
            let saida = try await ffprobe(url, ["-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0"])
            let n = saida.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",").compactMap { Int($0) }
            return n.count == 2 ? (n[0], n[1]) : (0, -1)
        }

        func ffprobeTags(_ url: URL) async throws -> [String: String] {
            let saida = try await ffprobe(url, ["-show_entries", "format_tags", "-of", "default=nw=1"])
            var tags: [String: String] = [:]
            for linha in saida.split(separator: "\n") where linha.hasPrefix("TAG:") {
                let partes = linha.dropFirst(4).split(separator: "=", maxSplits: 1)
                if partes.count == 2 { tags[String(partes[0]).lowercased()] = String(partes[1]) }
            }
            return tags
        }
    }
}
