import Foundation

/// Quem executa downloads para a `DownloadQueue`. O `Downloader` é a implementação real;
/// os testes usam uma falsa.
public protocol DownloadEngine: Sendable {
    /// Baixa e devolve o arquivo pronto. Cancelar a `Task` encerra os processos e mantém os
    /// parciais (é assim que a pausa funciona); chame `discardPartials` para cancelar de vez.
    /// Os erros lançados são sempre `DownlyError` (cancelamento vira `.cancelled`).
    func download(_ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> DownloadResult
    /// Apaga só os arquivos parciais deste item.
    func discardPartials(for id: UUID) async
}

/// O motor do Downly: lê links, monta prévias e baixa vídeo e música.
///
/// ```swift
/// let downloader = Downloader()
/// let preview = try await downloader.preview(try VideoLink(texto))
/// ```
public actor Downloader: DownloadEngine {
    public let locator: ToolLocator
    public let capabilities: MediaCapabilities
    let workArea: WorkArea

    /// JSON completo de cada link lido há pouco, pelo endereço: o download aproveita sem ler de novo.
    private var infoCache: [String: (data: Data, date: Date)] = [:]
    private static let infoLifetime: TimeInterval = 10 * 60

    /// - Parameters:
    ///   - locator: onde estão as ferramentas. Padrão: dentro do app.
    ///   - workDirectory: pasta dos parciais. Padrão: `Application Support/Downly/Parciais`.
    ///   - capabilities: o que este Mac abre sem conversão. Padrão: consulta o VideoToolbox.
    public init(
        locator: ToolLocator = ToolLocator(),
        workDirectory: URL? = nil,
        capabilities: MediaCapabilities = .current
    ) {
        self.locator = locator
        self.capabilities = capabilities
        self.workArea = WorkArea(root: workDirectory
            ?? locator.supportDirectory.appending(path: "Parciais", directoryHint: .isDirectory))
    }

    // MARK: - Prévia

    /// Lê um link. Vídeo: `--dump-single-json`, com as qualidades reais. Playlist:
    /// `--flat-playlist`, rápido e sem formatos. Link de vídeo dentro de playlist: devolve o
    /// vídeo e deixa a playlist em `VideoPreview.playlist`. Cancelável.
    public func preview(_ link: VideoLink) async throws(DownlyError) -> Preview {
        do {
            let tools = try await locator.resolve()
            switch link.kind {
            case .playlist:
                let data = try await dumpJSON(link, flatPlaylist: true, tools: tools)
                let info = try YTInfo.decode(data)
                return .playlist(PreviewBuilder.playlist(info, link: link))
            case .video, .videoInPlaylist:
                let videoLink = link.videoOnly ?? link
                let data = try await dumpJSON(videoLink, flatPlaylist: false, tools: tools)
                let info = try YTInfo.decode(data)
                infoCache[Self.cacheKey(videoLink)] = (data, Date())
                return .video(PreviewBuilder.video(info, link: link, capabilities: capabilities))
            case .post, .pinterestShort:
                let data = try await dumpJSON(link, flatPlaylist: false, tools: tools)
                let entries = try PostReader.entries(data)
                let preview = PreviewBuilder.post(entries, link: link, capabilities: capabilities)
                // Guarda pelo endereço final: o curto já virou o pin.
                let final = switch preview {
                case .video(let video): video.link
                case .playlist(let list): list.link
                }
                infoCache[Self.cacheKey(final)] = (data, Date())
                return preview
            }
        } catch {
            throw DownlyError.wrap(error)
        }
    }

    // MARK: - Download

    public func download(
        _ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadResult {
        do {
            // O arquivo já ficou pronto numa tentativa anterior e só faltou levá-lo ao destino:
            // não baixa nem converte de novo (nem precisa das ferramentas).
            if let (ready, file) = workArea.readyFile(request.id, choice: request.choice) {
                progress(DownloadProgress(phase: .finishing, fraction: 0.99))
                return try deliver(ready, file: file, request: request)
            }
            switch request.choice {
            case .video(let quality):
                return try await downloadVideo(request, quality: quality, progress: progress)
            case .music(let format, let metadata):
                return try await downloadMusic(request, format: format, metadata: metadata, progress: progress)
            }
        } catch {
            throw DownlyError.wrap(error)
        }
    }

    public func discardPartials(for id: UUID) async {
        workArea.discard(id)
    }

    /// Há arquivos parciais deste item (para retomar depois de reabrir o app).
    public func hasPartials(for id: UUID) -> Bool {
        workArea.hasPartials(id)
    }

    // MARK: - Vídeo

    private func downloadVideo(
        _ request: DownloadRequest, quality: VideoQuality, progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadResult {
        let reporter = ProgressReporter(weights: .video(converting: false), willConvert: false, sink: progress)
        reporter.phase(.preparing)
        let tools = try await locator.resolve()
        let folder = try workArea.prepare(request.id)
        let (info, infoFile) = try await freshInfo(for: request.link, into: folder, tools: tools)
        if info.isLive == true || info.liveStatus == "is_live" || info.liveStatus == "is_upcoming" {
            throw DownlyError.liveNotSupported
        }

        let formats = info.formats ?? []
        let plan: VideoPlan
        if let saved = workArea.loadState(request.id), saved.videoID == info.id, saved.choice == request.choice,
           let savedPlan = saved.videoPlan,
           formats.contains(where: { $0.formatID == savedPlan.videoFormatID }),
           savedPlan.audioFormatID.map({ id in formats.contains { $0.formatID == id } }) ?? true {
            plan = savedPlan // retomada: mesmos formatos, aproveita os .part
        } else {
            let plans = FormatSelector.videoPlans(formats: formats, duration: info.duration, capabilities: capabilities)
            guard let chosen = FormatSelector.plan(for: quality, in: plans) else {
                throw DownlyError.siteChanged(detail: "nenhum formato de vídeo utilizável para \(info.id)")
            }
            workArea.clearMedia(request.id)
            plan = chosen
            try workArea.saveState(.init(videoID: info.id, choice: request.choice, videoPlan: plan), for: request.id)
        }

        let converting = plan.needsConversion || plan.audioNeedsConversion
        reporter.configure(weights: .video(converting: converting), willConvert: converting)
        try checkSpace(need: plan.downloadSize, extra: converting ? plan.outputSize : nil, work: folder, destination: request.destination)

        var planned: [(formatID: String, expected: Int64?)] = []
        let videoFormat = formats.first { $0.formatID == plan.videoFormatID }
        planned.append((plan.videoFormatID, videoFormat?.size(duration: info.duration)?.bytes))
        if let audioID = plan.audioFormatID {
            planned.append((audioID, formats.first { $0.formatID == audioID }?.size(duration: info.duration)?.bytes))
        }

        let args = tools.ytDlpBaseArguments + [
            "--load-info-json", infoFile.path,
            "--format", plan.formatSelector,
            "--output", folder.appending(path: "midia.%(ext)s").path,
            "--merge-output-format", "mp4",
            "--embed-metadata",
        ] + Self.downloadArguments
        var file = try await runDownload(args, planned: planned, site: request.link.site, tools: tools, folder: folder, reporter: reporter)

        var converted = false
        if converting {
            file = try await convert(file, video: plan.needsConversion, audio: plan.audioNeedsConversion,
                                     duration: info.duration, folder: folder, tools: tools, reporter: reporter)
            converted = plan.needsConversion
        }

        // Confere no AVFoundation, não só no ffprobe. Se não abrir, converte e confere de novo.
        reporter.phase(.finishing, within: 0)
        var report = await MediaCheck.inspect(file)
        if !report.opensInQuickTime && !converted {
            reporter.configure(weights: .video(converting: true), willConvert: true)
            file = try await convert(file, video: true, audio: plan.audioNeedsConversion,
                                     duration: info.duration, folder: folder, tools: tools, reporter: reporter)
            converted = true
            report = await MediaCheck.inspect(file)
        }
        guard report.opensInQuickTime else {
            throw DownlyError.unknown(detail: "O arquivo final não abre no QuickTime (codec \(report.videoCodecTag ?? "?")).")
        }

        let title = PreviewBuilder.clean(info.title) ?? request.title ?? info.id
        let ready = WorkArea.ReadyFile(
            fileName: file.lastPathComponent, baseName: FileNaming.sanitize(title, fallback: "Vídeo"),
            fileExtension: "mp4", title: title, duration: info.duration ?? report.duration, quality: plan.quality,
            videoCodec: converted ? .hevc : plan.sourceCodec, audioFormat: nil, convertedToHEVC: converted
        )
        workArea.markReady(ready, videoID: info.id, choice: request.choice, for: request.id)
        let result = try deliver(ready, file: file, request: request)
        reporter.finished()
        return result
    }

    /// Leva o arquivo pronto ao destino, sem sobrescrever nada, e apaga a pasta de trabalho. Se não
    /// der (pasta sumida, disco cheio), o arquivo continua na pasta de trabalho, anotado como pronto.
    private func deliver(_ ready: WorkArea.ReadyFile, file: URL, request: DownloadRequest) throws -> DownloadResult {
        let final = try FileNaming.moveWithoutOverwriting(
            file, to: request.destination, baseName: ready.baseName, fileExtension: ready.fileExtension,
            createFolder: request.mayCreateDestination
        )
        workArea.discard(request.id)
        return DownloadResult(
            fileURL: final, byteCount: FileNaming.size(of: final), title: ready.title, duration: ready.duration,
            quality: ready.quality, videoCodec: ready.videoCodec, audioFormat: ready.audioFormat,
            convertedToHEVC: ready.convertedToHEVC
        )
    }

    private func convert(
        _ input: URL, video: Bool, audio: Bool, duration: Double?, folder: URL,
        tools: ResolvedTools, reporter: ProgressReporter
    ) async throws -> URL {
        reporter.phase(.converting, within: 0)
        let output = folder.appending(path: "convertido.mp4")
        try await FFmpegJobs.makeQuickTimeCompatible(
            input: input, output: output, convertVideo: video, convertAudio: audio,
            duration: duration, tools: tools
        ) { fraction, remaining in
            reporter.phase(.converting, within: fraction, secondsRemaining: remaining)
        }
        return output
    }

    // MARK: - Música

    private func downloadMusic(
        _ request: DownloadRequest, format: AudioFormat, metadata: MusicMetadata?,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadResult {
        let reporter = ProgressReporter(weights: .music(converting: format != .m4a), willConvert: format != .m4a, sink: progress)
        reporter.phase(.preparing)
        let tools = try await locator.resolve()
        let folder = try workArea.prepare(request.id)
        let (info, infoFile) = try await freshInfo(for: request.link, into: folder, tools: tools)
        if info.isLive == true || info.liveStatus == "is_live" || info.liveStatus == "is_upcoming" {
            throw DownlyError.liveNotSupported
        }
        let formats = info.formats ?? []

        let plan: AudioPlan
        if let saved = workArea.loadState(request.id), saved.videoID == info.id, saved.choice == request.choice,
           let savedPlan = saved.audioPlan, formats.contains(where: { $0.formatID == savedPlan.audioFormatID }) {
            plan = savedPlan
        } else {
            guard let chosen = FormatSelector.audioPlan(format, formats: formats, duration: info.duration) else {
                throw DownlyError.siteChanged(detail: "nenhum formato de áudio utilizável para \(info.id)")
            }
            workArea.clearMedia(request.id)
            plan = chosen
            try workArea.saveState(.init(videoID: info.id, choice: request.choice, audioPlan: plan), for: request.id)
        }
        let converting = !plan.copiesAudio
        reporter.configure(weights: .music(converting: converting), willConvert: converting)
        try checkSpace(need: plan.downloadSize, extra: plan.outputSize, work: folder, destination: request.destination)

        let audioFormat = formats.first { $0.formatID == plan.audioFormatID }
        let args = tools.ytDlpBaseArguments + [
            "--load-info-json", infoFile.path,
            "--format", plan.audioFormatID,
            "--output", folder.appending(path: "audio.%(ext)s").path,
            "--output", "thumbnail:" + folder.appending(path: "capa.%(ext)s").path,
            "--write-thumbnail",
        ] + Self.downloadArguments
        let audio = try await runDownload(
            args, planned: [(plan.audioFormatID, audioFormat?.size(duration: info.duration)?.bytes)],
            site: request.link.site, tools: tools, folder: folder, reporter: reporter
        )
        let cover = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .first { $0.lastPathComponent.hasPrefix("capa.") }

        let suggested = PreviewBuilder.suggestedMetadata(
            title: info.title, channel: info.channel ?? info.uploader, track: info.track,
            artists: info.artists, artist: info.artist ?? info.creator, album: info.album,
            categories: info.categories, fromMusicService: request.link.isMusic
        )
        let tags = metadata ?? suggested
        let output = folder.appending(path: "final.\(format.fileExtension)")
        let phase: DownloadProgress.Phase = converting ? .converting : .finishing
        reporter.phase(phase, within: 0)
        try await FFmpegJobs.finishMusic(
            audio: audio, cover: cover, output: output, format: format, metadata: tags,
            copyAudio: plan.copiesAudio, duration: info.duration, tools: tools
        ) { fraction, remaining in
            reporter.phase(phase, within: fraction, secondsRemaining: remaining)
        }

        reporter.phase(.finishing, within: 0.5)
        let report = await MediaCheck.inspect(output)
        guard report.isPlayable else {
            throw DownlyError.unknown(detail: "O arquivo de música não abre no QuickTime.")
        }

        let title = tags.title.isEmpty ? (PreviewBuilder.clean(info.title) ?? info.id) : tags.title
        let baseName = tags.artist.isEmpty ? title : "\(tags.artist) - \(title)"
        let ready = WorkArea.ReadyFile(
            fileName: output.lastPathComponent, baseName: FileNaming.sanitize(baseName, fallback: "Música"),
            fileExtension: format.fileExtension, title: title, duration: info.duration ?? report.duration, quality: nil,
            videoCodec: nil, audioFormat: format, convertedToHEVC: false
        )
        workArea.markReady(ready, videoID: info.id, choice: request.choice, for: request.id)
        let result = try deliver(ready, file: output, request: request)
        reporter.finished()
        return result
    }

    // MARK: - yt-dlp

    /// Argumentos de download comuns: retomada pelo `.part`, progresso em formato próprio.
    static let downloadArguments: [String] = [
        "--no-playlist",
        "--continue",
        "--part",
        "--no-mtime",
        "--no-overwrites",
        "--newline",
        "--progress",
        "--progress-delta", "0.3",
        "--progress-template", ProgressTemplate.download,
        "--progress-template", ProgressTemplate.postprocess,
        "--print", ProgressTemplate.file,
    ]

    private func dumpJSON(_ link: VideoLink, flatPlaylist: Bool, tools: ResolvedTools) async throws -> Data {
        var args = tools.ytDlpBaseArguments + ["--dump-single-json"]
        if link.isPost {
            args += PostReader.arguments(for: link.site)
        } else {
            args += flatPlaylist ? ["--flat-playlist", "--yes-playlist"] : ["--no-playlist"]
        }
        args += ["--", link.url.absoluteString]
        let result = try await ProcessRunner.run(
            tools.paths.ytDlp, arguments: args, environment: tools.environment, collectStdout: true
        )
        guard result.exitCode == 0, !result.stdout.isEmpty else {
            throw ErrorClassifier.classify(stderr: result.stderr, exitCode: result.exitCode, site: link.site)
        }
        return result.stdout
    }

    /// JSON do vídeo: do cache, se tiver menos de 10 minutos; senão lê de novo (os endereços
    /// de mídia do YouTube expiram, então a retomada depois de muito tempo sempre relê).
    private func freshInfo(for link: VideoLink, into folder: URL, tools: ResolvedTools) async throws -> (YTInfo, URL) {
        var data: Data
        let key = Self.cacheKey(link)
        if let cached = infoCache[key], Date().timeIntervalSince(cached.date) < Self.infoLifetime {
            data = cached.data
        } else {
            data = try await dumpJSON(link.videoOnly ?? link, flatPlaylist: false, tools: tools)
            infoCache[key] = (data, Date())
        }
        let info: YTInfo
        // Um pin que incorpora um vídeo do YouTube guarda a resposta do pin, que é igual à do vídeo.
        if case .post(_, _, let item) = link.kind {
            let entries = try PostReader.entries(data)
            // O post pode ter sido editado desde a prévia: sem o vídeo pedido, não baixa outro.
            guard let entry = item == nil ? entries.first : entries.first(where: { $0.item == item })
            else { throw DownlyError.videoUnavailable }
            info = PreviewBuilder.titled(entry)
            data = entry.data
        } else {
            info = try YTInfo.decode(data)
        }
        let file = folder.appending(path: "info.json")
        try data.write(to: file, options: .atomic)
        return (info, file)
    }

    /// Posts com vários vídeos são lidos de uma vez: os itens dividem a mesma resposta.
    private static func cacheKey(_ link: VideoLink) -> String {
        (link.videoOnly ?? link).url.absoluteString
    }

    private func runDownload(
        _ args: [String], planned: [(formatID: String, expected: Int64?)], site: VideoSite, tools: ResolvedTools,
        folder: URL, reporter: ProgressReporter
    ) async throws -> URL {
        let state = DownloadRunState(planned: planned)
        let result = try await ProcessRunner.run(
            tools.paths.ytDlp, arguments: args, environment: tools.environment, currentDirectory: folder
        ) { _, line in
            switch YtDlpLine.parse(line) {
            case .download(let sample):
                reporter.download(state.apply(sample))
            case .postprocess(let status, let name):
                guard status == "started" else { return }
                reporter.phase(name == "Merger" ? .merging : .finishing, within: 0)
            case .file(let path):
                state.setFile(path)
            case .other:
                break
            }
        }
        guard result.exitCode == 0 else {
            throw ErrorClassifier.classify(stderr: result.stderr, exitCode: result.exitCode, site: site)
        }
        guard let path = state.file, FileManager.default.fileExists(atPath: path) else {
            throw DownlyError.unknown(detail: "O yt-dlp terminou sem informar o arquivo. \(result.stderr.suffix(300))")
        }
        let url = URL(fileURLWithPath: path)
        // O arquivo tem de estar dentro da pasta de trabalho deste item.
        guard url.standardizedFileURL.resolvingSymlinksInPath().path
            .hasPrefix(folder.standardizedFileURL.resolvingSymlinksInPath().path + "/")
        else {
            throw DownlyError.unknown(detail: "Arquivo fora da pasta de trabalho: \(path)")
        }
        return url
    }

    private func checkSpace(need: SizeEstimate?, extra: SizeEstimate?, work: URL, destination: URL) throws {
        guard let need else { return }
        let margin: Int64 = 50 * 1024 * 1024
        let workNeeds = need.bytes + (extra?.bytes ?? 0) + margin
        if let free = FileNaming.availableCapacity(at: work), free < workNeeds { throw DownlyError.noDiskSpace }
        let finalBytes = (extra ?? need).bytes + margin
        if let free = FileNaming.availableCapacity(at: destination), free < finalBytes { throw DownlyError.noDiskSpace }
    }
}

/// Estado mutável de um download em andamento, compartilhado com o leitor de linhas.
private final class DownloadRunState: @unchecked Sendable {
    private let lock = NSLock()
    private var aggregator: ProgressAggregator
    private var filePath: String?

    init(planned: [(formatID: String, expected: Int64?)]) {
        aggregator = ProgressAggregator(planned: planned)
    }

    func apply(_ sample: DownloadSample) -> ProgressAggregator.Snapshot {
        lock.withLock { aggregator.apply(sample) }
    }

    func setFile(_ path: String) {
        lock.withLock { filePath = path }
    }

    var file: String? {
        lock.withLock { filePath }
    }
}
