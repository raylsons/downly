#if DEBUG
import AppKit
import AVFoundation
import Darwin
import DownlyCore
import SwiftUI

/// Roteiros automáticos do modo de depuração, para o teste ponta a ponta com
/// o app de verdade (`-DownlyScript`). Cada passo vai para um relatório JSON
/// (`-DownlyReport`); as capturas vão para `-DownlyCaptureDir`, em claro e
/// escuro.
///
/// - `ponta-a-ponta`: prévia, baixar, pausar, continuar, juntar, concluir,
///   conferir no AVFoundation, cancelar um segundo download e, com
///   `-DownlyQuitDuringDownload YES`, sair no meio de um terceiro.
/// - `reabrir`: confere o download trazido da abertura anterior, continua e
///   conclui.
/// - `capturar`: lê `-DownlyInput`, espera a resposta e captura
///   (`-DownlyCaptureName`).
@MainActor
final class DebugScript {
    let model: AppModel
    let options: DebugLaunchOptions
    private var steps: [[String: Any]] = []
    private var failures: [String] = []
    private let started = Date()

    private init(model: AppModel, options: DebugLaunchOptions) {
        self.model = model
        self.options = options
    }

    static func runIfRequested(model: AppModel) async {
        let options = DebugLaunchOptions.current
        guard let script = options.script else { return }
        let runner = DebugScript(model: model, options: options)
        NSApp.windows.forEach { $0.alphaValue = 0 }
        switch script {
        case "ponta-a-ponta": await runner.endToEnd()
        case "reabrir": await runner.reopen()
        case "capturar": await runner.captureInput()
        case "musica": await runner.music()
        case "playlist": await runner.playlist()
        case "playlist-longa": await runner.longPlaylist()
        case "simulado": await runner.simulated()
        case "baixados": await runner.library()
        case "fase-5": await runner.phaseFive()
        case "final-preparar": await runner.finalPrepare()
        case "final": await runner.finalStates()
        default: runner.fail("roteiro desconhecido: \(script)")
        }
        runner.writeReport(finished: true)
        AppTermination.request()
    }

    // MARK: - Roteiros

    private func endToEnd() async {
        guard let input = options.input else { return fail("falta -DownlyInput") }
        let defaults = UserDefaults.standard

        // 0. A janela troca o fechar por um pedido de saída (com aviso).
        if let window = NSApp.windows.first(where: { !($0 is ScaledCaptureWindow) && $0.contentView != nil }) {
            log("janela", ["guardaDeFechar": WindowCloseGuard.isInstalled(on: window)])
            if !WindowCloseGuard.isInstalled(on: window) { fail("a guarda de fechar a janela não está instalada") }
        }

        // 1. Prévia
        model.submit(input)
        await capture("carregando")
        guard await waitScreen("prévia", seconds: 90, { if case .preview = $0 { true } else { false } }),
              case .preview(let video) = model.screen
        else { return }
        await waitThumbnail(video.thumbnailURL)
        log("prévia", [
            "titulo": video.title, "canal": video.channel ?? "-", "duracao": video.duration ?? -1,
            "data": video.uploadDate.map { Formatting.published($0) } ?? "-",
            "qualidades": video.videoOptions.map { "\($0.label) \($0.size.map(Formatting.size) ?? "sem tamanho")\($0.needsConversion ? " (converte)" : "")" },
            "emDestaque": model.visibleQualities(of: video).map(\.label),
            "marcada": model.selectedQuality?.label ?? "-",
            "pasta": model.videoFolder.path,
        ])
        await capture("previa")
        if let wanted = defaults.object(forKey: "DownlyQuality") as? Int ?? Int(defaults.string(forKey: "DownlyQuality") ?? ""),
           let quality = VideoQuality(rawValue: wanted), video.videoOptions.contains(where: { $0.quality == quality }) {
            model.selectedQuality = quality
        }

        // 2. Baixar, pausar no começo (a tela congela para a captura)
        var pauseRequested = false
        var mergingCaptured = false
        var heldForMerging = false
        model.onQueueUpdate = { [weak self] items in
            guard let self, let item = items.first else { return }
            if !pauseRequested, case .running(let p) = item.state, p.phase == .downloading, p.fraction >= 0.06 {
                pauseRequested = true
                self.model.holdsQueueUpdates = true
                self.model.pause(item.id)
            }
            if !mergingCaptured, case .running(let p) = item.state, p.phase == .merging {
                mergingCaptured = true
                heldForMerging = true
                self.model.holdsQueueUpdates = true
            }
        }
        guard let id = model.startDownload() else { return fail("não começou o download") }
        log("baixar", ["id": id.uuidString, "qualidade": model.selectedQuality?.label ?? "-"])
        guard await waitUntil("pausa pedida", seconds: 180, { pauseRequested }) else { return }
        await capture("baixando")
        let runningShown = model.downloads.first { $0.id == id }.map { DownloadPresentation($0) }
        log("baixando", ["porcentagem": runningShown?.percentText ?? "-", "detalhe": runningShown?.detail ?? "-"])
        model.holdsQueueUpdates = false
        guard await waitQueue("pausado", id: id, seconds: 30, { if case .paused = $0 { true } else { false } }) else { return }
        let pausedBytes: Int64 = await {
            if case .paused(let p) = await self.queueState(id) { return p?.downloadedBytes ?? 0 }
            return 0
        }()
        let partialFolder = model.debugPartialsFolder(for: id)
        let partialFiles = (try? FileManager.default.contentsOfDirectory(atPath: partialFolder.path)) ?? []
        let childrenWhilePaused = await waitNoChildren()
        let pausedShown = model.downloads.first { $0.id == id }.map { DownloadPresentation($0) }
        log("pausado", [
            "bytes": pausedBytes, "parciais": partialFiles, "processosFilhos": childrenWhilePaused,
            "detalhe": pausedShown?.detail ?? "-",
        ])
        if childrenWhilePaused > 0 { fail("sobraram \(childrenWhilePaused) processos filhos com o download pausado") }
        if !partialFiles.contains(where: { $0.hasSuffix(".part") }) { fail("pausado sem arquivo .part") }
        await capture("pausado")

        // 3. Continuar: a retomada começa do parcial.
        try? await Task.sleep(for: .milliseconds(500))
        model.resume(id)
        var resumedFrom: Int64 = -1
        guard await waitQueue("continuou", id: id, seconds: 60, { state in
            if case .running(let p) = state, p.phase == .downloading, p.downloadedBytes > 0 {
                return true
            }
            if case .completed = state { return true }
            return false
        }) else { return }
        if case .running(let p) = await queueState(id) { resumedFrom = p.downloadedBytes }
        log("continuou", ["primeiroBytes": resumedFrom, "bytesPausados": pausedBytes])
        if resumedFrom >= 0, resumedFrom < pausedBytes / 2 { fail("a retomada não aproveitou o parcial") }

        // 4. Juntar e concluir.
        guard await waitUntil("juntando ou pronto", seconds: 240, {
            if heldForMerging { return true }
            if let item = self.model.downloads.first(where: { $0.id == id }), case .completed = item.state { return true }
            return false
        }) else { return }
        if heldForMerging {
            await capture("juntando")
            let shown = model.downloads.first { $0.id == id }.map { DownloadPresentation($0) }
            log("juntando", ["detalhe": shown?.detail ?? "-", "porcentagem": shown?.percentText ?? "-"])
            model.holdsQueueUpdates = false
        } else {
            log("juntando", ["observado": false])
        }
        model.onQueueUpdate = nil
        guard await waitQueue("concluído", id: id, seconds: 240, { if case .completed = $0 { true } else { false } }),
              case .completed(let result) = await queueState(id)
        else { return }
        try? await Task.sleep(for: .milliseconds(300))
        await capture("concluido")
        let check = await Self.inspect(result.fileURL)
        let children = await waitNoChildren()
        for task in model.pendingRecordTasks { await task.value }
        let records = await model.library.load()
        let record = records.first { $0.filePath == result.fileURL.path }
        log("concluído", [
            "arquivo": result.fileURL.path, "bytes": result.byteCount, "avfoundation": check,
            "processosFilhos": children, "parciaisApagados": !FileManager.default.fileExists(atPath: partialFolder.path),
            "registro": record.map { ["titulo": $0.title, "miniatura": $0.thumbnailPath ?? "-", "duracao": $0.duration ?? -1] } ?? [:],
        ])
        if check["playable"] as? Bool != true { fail("o arquivo não abre no AVFoundation") }
        if children > 0 { fail("sobraram processos filhos depois de concluir") }
        if record == nil { fail("o concluído não foi para o registro") }
        if record?.thumbnailPath == nil { fail("o registro ficou sem miniatura local") }

        // 5. Segundo download: colar outro link no meio mostra a prévia com o
        //    download à vista; depois cancelar com ele baixando.
        model.downloadAnother()
        model.submit(input)
        guard await waitScreen("segunda prévia", seconds: 90, { if case .preview = $0 { true } else { false } }) else { return }
        guard let second = model.startDownload() else { return fail("não começou o segundo download") }
        guard await waitQueue("segundo baixando", id: second, seconds: 120, { state in
            if case .running(let p) = state, p.phase == .downloading, p.downloadedBytes > 0 { return true }
            return false
        }) else { return }
        model.pause(second)
        guard await waitQueue("segundo pausado", id: second, seconds: 30, { if case .paused = $0 { true } else { false } })
        else { return }
        model.submit(input)
        guard await waitScreen("prévia com download", seconds: 90, { if case .preview = $0 { true } else { false } })
        else { return }
        log("prévia com download", ["downloadsVisiveis": model.downloads.count, "tela": "preview"])
        await capture("previa-com-download")
        model.showDownloads()
        if model.screen != .downloads { fail("a faixa não levou de volta aos downloads") }
        model.resume(second)
        guard await waitQueue("segundo continuou", id: second, seconds: 60, { state in
            if case .running(let p) = state, p.phase == .downloading { return true }
            return false
        }) else { return }
        model.cancel(second)
        guard await waitUntil("cancelado sai da lista", seconds: 30, { !self.model.downloads.contains { $0.id == second } })
        else { return }
        let secondFolder = model.debugPartialsFolder(for: second)
        try? await Task.sleep(for: .milliseconds(500))
        let cancelChildren = await waitNoChildren()
        let destinationFiles = (try? FileManager.default.contentsOfDirectory(atPath: model.videoFolder.path)) ?? []
        log("cancelado", [
            "parciaisApagados": !FileManager.default.fileExists(atPath: secondFolder.path),
            "processosFilhos": cancelChildren, "arquivosNoDestino": destinationFiles, "tela": "\(model.screen)",
        ])
        if FileManager.default.fileExists(atPath: secondFolder.path) { fail("o cancelamento deixou parciais") }
        if cancelChildren > 0 { fail("sobraram processos filhos depois de cancelar") }

        // 6. Sair no meio de um download (o relatório termina aqui; quem chamou confere o resto).
        if defaults.bool(forKey: "DownlyQuitDuringDownload") {
            model.submit(input)
            guard await waitScreen("terceira prévia", seconds: 90, { if case .preview = $0 { true } else { false } }) else { return }
            guard let third = model.startDownload() else { return fail("não começou o terceiro download") }
            guard await waitQueue("terceiro baixando", id: third, seconds: 120, { state in
                if case .running(let p) = state, p.phase == .downloading, p.fraction >= 0.03 { return true }
                return false
            }) else { return }
            log("sair durante download", ["id": third.uuidString, "filhosAntes": Self.childProcessCount()])
        }
    }

    private func reopen() async {
        _ = await waitUntil("itens restaurados", seconds: 5) { !self.model.downloads.isEmpty }
        if !model.downloadGroups.isEmpty { return await reopenGroups() }
        log("reabrir", [
            "tela": "\(model.screen)",
            "itens": model.downloads.map { ["id": $0.id.uuidString, "estado": $0.state.kindName, "restaurado": $0.isRestored] },
        ])
        guard let item = model.downloads.first, item.isRestored, case .paused = item.state else {
            return fail("nenhum download pausado voltou da abertura anterior")
        }
        let partialFolder = model.debugPartialsFolder(for: item.id)
        let partialFiles = (try? FileManager.default.contentsOfDirectory(atPath: partialFolder.path)) ?? []
        await waitThumbnail(item.metadata.thumbnailURL)
        await capture("retomar-ao-abrir")
        model.resume(item.id)
        guard await waitQueue("concluído depois de reabrir", id: item.id, seconds: 240, {
            if case .completed = $0 { true } else { false }
        }), case .completed(let result) = await queueState(item.id) else { return }
        let check = await Self.inspect(result.fileURL)
        log("concluído depois de reabrir", [
            "parciaisAoAbrir": partialFiles, "arquivo": result.fileURL.path, "avfoundation": check,
            "processosFilhos": await waitNoChildren(),
        ])
        if check["playable"] as? Bool != true { fail("o arquivo retomado não abre no AVFoundation") }
    }

    func captureInput() async {
        guard let input = options.input else { return fail("falta -DownlyInput") }
        let name = UserDefaults.standard.string(forKey: "DownlyCaptureName") ?? "captura"
        model.submit(input)
        guard await waitScreen("resposta", seconds: 90, { if case .loading = $0 { false } else { true } }) else { return }
        if let kind = options.mediaKind { model.mediaKind = kind }
        if case .preview(let video) = model.screen { await waitThumbnail(video.thumbnailURL) }
        if case .playlist(let playlist) = model.screen { await waitSmallThumbnails(playlist.items.prefix(9).map(\.thumbnailURL)) }
        log("resposta", ["tela": "\(model.screen)"])
        await capture(name)
    }

    // MARK: - Espera

    func waitUntil(_ what: String, seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        fail("tempo esgotado esperando \(what)")
        return false
    }

    func waitScreen(_ what: String, seconds: Double, _ matches: @MainActor (AppModel.Screen) -> Bool) async -> Bool {
        let ok = await waitUntil(what, seconds: seconds) { matches(self.model.screen) }
        if !ok { log("tela ao esgotar", ["tela": "\(model.screen)"]) }
        return ok
    }

    func queueState(_ id: UUID) async -> QueueItem.State? {
        await model.queue.snapshot.first { $0.id == id }?.state
    }

    func waitQueue(_ what: String, id: UUID, seconds: Double, _ matches: (QueueItem.State) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let state = await queueState(id) {
                if matches(state) { return true }
                if case .failed(let error) = state {
                    fail("\(what): o download falhou: \(error.title) \(error.technicalDetail ?? "")")
                    return false
                }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        fail("tempo esgotado esperando \(what)")
        return false
    }

    func waitThumbnail(_ url: URL?) async {
        guard url != nil else { return }
        _ = await waitUntil("miniatura", seconds: 10) { self.model.thumbnails.image(for: url) != nil }
    }

    /// Espera até 6 s os processos filhos terminarem e devolve quantos sobraram.
    func waitNoChildren() async -> Int {
        for _ in 0..<60 {
            if Self.childProcessCount() == 0 { return 0 }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return Self.childProcessCount()
    }

    /// Descendentes vivos deste processo (yt-dlp, ffmpeg, deno…).
    static func childProcessCount() -> Int {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return -1 }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return -1 }
        let entries = procs.prefix(size / stride).map { ($0.kp_proc.p_pid, $0.kp_eproc.e_ppid) }
        var parents: Set<pid_t> = [getpid()]
        var count = 0
        var changed = true
        var counted: Set<pid_t> = []
        while changed {
            changed = false
            for (pid, ppid) in entries where parents.contains(ppid) && !counted.contains(pid) && pid != getpid() {
                counted.insert(pid)
                parents.insert(pid)
                count += 1
                changed = true
            }
        }
        return count
    }

    // MARK: - Conferência

    static func inspect(_ url: URL) async -> [String: Any] {
        let asset = AVURLAsset(url: url)
        do {
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            let video = try await asset.loadTracks(withMediaType: .video)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            var size: [CGFloat] = []
            var codec = "-"
            if let track = video.first {
                let natural = try await track.load(.naturalSize)
                size = [natural.width, natural.height]
                if let format = try await track.load(.formatDescriptions).first {
                    let fourCC = CMFormatDescriptionGetMediaSubType(format)
                    codec = String(bytes: withUnsafeBytes(of: fourCC.bigEndian, Array.init), encoding: .ascii) ?? "?"
                }
            }
            return [
                "playable": playable, "duracao": duration.seconds, "faixasDeVideo": video.count,
                "faixasDeAudio": audio.count, "tamanho": size, "codec": codec,
            ]
        } catch {
            return ["playable": false, "erro": "\(error)"]
        }
    }

    // MARK: - Capturas e relatório

    func capture(_ name: String) async {
        guard let folder = options.captureDirectory else { return }
        for (suffix, appearance) in [("claro", NSAppearance.Name.aqua), ("escuro", .darkAqua)] {
            await WindowSnapshot.capture(
                content: AnyView(RootView(model: model)),
                size: NSSize(width: Metrics.windowWidth, height: 384),
                to: folder.appending(path: "\(name)-\(suffix).png"),
                includeChrome: true, appearance: NSAppearance(named: appearance), fast: true,
                writesDiagnostics: false
            )
        }
    }

    func log(_ step: String, _ data: [String: Any]) {
        var entry = data
        entry["passo"] = step
        entry["segundos"] = (Date().timeIntervalSince(started) * 10).rounded() / 10
        steps.append(entry)
        writeReport(finished: false)
    }

    func fail(_ message: String) {
        failures.append(message)
        writeReport(finished: false)
    }

    private func writeReport(finished: Bool) {
        guard let url = options.reportPath else { return }
        let report: [String: Any] = ["passos": steps, "falhas": failures, "terminou": finished, "ok": failures.isEmpty]
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: url, options: .atomic)
    }
}

extension AppModel {
    /// Pasta de parciais de um item (modo de depuração).
    func debugPartialsFolder(for id: UUID) -> URL {
        debugPaths.partials.appending(path: id.uuidString, directoryHint: .isDirectory)
    }
}
#endif
