import AppKit
import Foundation
import Testing
@testable import Downly
@testable import DownlyCore

/// Monta um modelo com núcleo falso, pastas temporárias e preferências próprias.
@MainActor
struct Harness {
    let folder: TemporaryFolder
    let core: FakeCore
    let model: AppModel
    let paths: AppPaths
    let suite: TemporaryDefaults
    var defaults: MemoryPreferences { suite.defaults }
    var destination: URL { folder.url.appending(path: "Destino", directoryHint: .isDirectory) }
    var revealed: RevealLog
    /// O que o VoiceOver anunciaria.
    let spoken: SpokenLog

    @MainActor
    final class SpokenLog {
        var texts: [String] = []
    }

    final class RevealLog {
        var urls: [URL] = []
        var opened: [URL] = []
        var copied: [String] = []
    }

    /// - Parameters:
    ///   - overridesFolders: `false` usa as pastas gravadas nas preferências (testes dos Ajustes).
    ///   - freeSpace: espaço livre fingido no disco de destino (`nil`: sem informação).
    ///   - sharing: outro `Harness` cujas pastas e preferências este usa (reabrir o app).
    init(
        pasteboard: String? = nil, startsModel: Bool = true, overridesFolders: Bool = true,
        tools: ToolsModel? = nil, freeSpace: Int64?? = .none, sharing other: Harness? = nil,
        volumeOf: @escaping @Sendable (URL) -> String? = { _ in "disco" },
        now: @escaping @Sendable () -> Date = { Date() },
        prepare: (AppPaths) -> Void = { _ in }
    ) async {
        let folder = other?.folder ?? TemporaryFolder()
        self.folder = folder
        paths = AppPaths(support: folder.url.appending(path: "Suporte", directoryHint: .isDirectory))
        let destination = folder.url.appending(path: "Destino", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        core = FakeCore(destination: destination)
        suite = other?.suite ?? TemporaryDefaults()
        let defaults = suite.defaults
        let log = RevealLog()
        revealed = log
        let spoken = SpokenLog()
        self.spoken = spoken
        prepare(paths)
        let space: @Sendable (URL) -> Int64? = switch freeSpace {
        case .none: { _ in nil }
        case .some(let value): { _ in value }
        }
        model = AppModel(
            service: core, paths: paths,
            preferences: Preferences(defaults: defaults, overrideVideoFolder: overridesFolders ? destination : nil),
            pasteboard: FakePasteboard(text: pasteboard),
            thumbnails: ThumbnailStore(fetcher: { _ in Harness.pngData }),
            tools: tools,
            revealer: { log.urls.append(contentsOf: $0) },
            opener: { log.opened.append($0); return true },
            copier: { log.copied.append($0) },
            freeSpace: space,
            volumeOf: volumeOf,
            now: now,
            announcer: Announcer { spoken.texts.append($0) }
        )
        if startsModel { await model.start() }
    }

    nonisolated static let pngData: Data = {
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return bitmap.representation(using: .png, properties: [:])!
    }()

    /// Lê um link e espera a prévia.
    func openPreview(_ id: String = "aqz-KE-bpKQ") async throws -> VideoPreview {
        await core.setReply(id, .init(result: .success(FakeCore.video(id))))
        model.submit("https://youtu.be/\(id)")
        #expect(await eventually { if case .preview = model.screen { true } else { false } })
        guard case .preview(let video) = model.screen else { throw HarnessError.noPreview }
        return video
    }

    func state(of id: UUID) -> QueueItem.State? {
        model.downloads.first { $0.id == id }?.state
    }

    enum HarnessError: Error { case noPreview }
}

extension QueueItem.State {
    var isRunning: Bool { if case .running = self { true } else { false } }
    var isPaused: Bool { if case .paused = self { true } else { false } }
}

@Suite("Modelo de estado: link e prévia")
@MainActor
struct AppModelLinkTests {
    @Test("Começa na tela de colar link")
    func startsAtStart() async {
        let h = await Harness()
        #expect(h.model.screen == .start)
        #expect(h.model.linkDraft.isEmpty)
        #expect(h.model.downloads.isEmpty)
    }

    @Test("Link válido mostra o carregando e depois a prévia real")
    func loadingThenPreview() async throws {
        let h = await Harness()
        await h.core.setReply("aqz-KE-bpKQ", .init(result: .success(FakeCore.video("aqz-KE-bpKQ")), delay: .milliseconds(150)))
        h.model.linkDraft = "youtu.be/aqz-KE-bpKQ"
        h.model.submitDraft()
        let link = try #require(VideoLink.parse("youtube.com/watch?v=aqz-KE-bpKQ"))
        #expect(h.model.screen == .loading(link))
        #expect(h.model.linkDraft == "youtube.com/watch?v=aqz-KE-bpKQ")
        #expect(await eventually { if case .preview = h.model.screen { true } else { false } })
        #expect(h.model.selectedQuality == .p1080)
        #expect(h.model.mediaKind == .video)
        #expect(await h.core.previewCalls == ["youtube.com/watch?v=aqz-KE-bpKQ"])
    }

    @Test("Colar lê a área de transferência")
    func paste() async throws {
        let h = await Harness(pasteboard: "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
        await h.core.setReply("aqz-KE-bpKQ", .init(result: .success(FakeCore.video("aqz-KE-bpKQ"))))
        h.model.pasteFromClipboard()
        #expect(await eventually { if case .preview = h.model.screen { true } else { false } })
    }

    @Test("Colar sem nada copiado e link de outro site mostram o problema sem chamar o núcleo")
    func localProblems() async {
        let empty = await Harness()
        empty.model.pasteFromClipboard()
        #expect(empty.model.screen == .linkProblem(.init(reason: .empty, input: "")))

        let other = await Harness(pasteboard: " https://vimeo.com/1 ")
        other.model.pasteFromClipboard()
        #expect(other.model.screen == .linkProblem(.init(reason: .unsupportedSite, input: "https://vimeo.com/1")))
        #expect(other.model.linkDraft == "https://vimeo.com/1")
        other.model.linkDraft = "https://vimeo.com/12"
        other.model.draftDidChange()
        #expect(other.model.screen == .start)
        #expect(await other.core.previewCalls.isEmpty)
    }

    @Test("Erro do núcleo vira a tela de link com problema, com mensagem própria")
    func coreError() async throws {
        let h = await Harness()
        await h.core.setReply("pR1vad0xxxx", .init(result: .failure(.privateVideo)))
        h.model.submit("youtube.com/watch?v=pR1vad0xxxx")
        #expect(await eventually { if case .linkFailed = h.model.screen { true } else { false } })
        guard case .linkFailed(let failure) = h.model.screen else { return }
        #expect(failure.reason == .core(.privateVideo))
        let message = ErrorMessage.forLink(failure.reason)
        #expect(message.title == "Este vídeo é privado")
        #expect(message.hint == "Quem publicou restringiu o acesso. Confira o link ou cole outro.")
        #expect(message.action == .pasteAnother)
        // Editar o campo volta à chamada normal.
        h.model.linkDraft = "youtube.com/watch?v=outro"
        h.model.draftDidChange()
        #expect(h.model.screen == .start)
    }

    @Test("Cada erro tipado tem título e dica próprios, sem repetir")
    func everyErrorHasItsMessage() {
        let errors: [DownlyError] = [
            .invalidLink, .videoUnavailable, .privateVideo, .ageRestricted, .loginRequired, .regionBlocked,
            .liveNotSupported, .blockedBySite, .noInternet, .noDiskSpace, .toolMissing(tool: "yt-dlp"),
            .siteChanged(detail: "nsig"), .cancelled, .unknown(detail: "x"), .noVideo, .noAudio,
        ]
        let messages = errors.map { ErrorMessage.forError($0) }
        #expect(Set(messages.map(\.title)).count == errors.count)
        #expect(Set(messages.map(\.hint)).count == errors.count)
        for message in messages {
            #expect(!message.title.isEmpty && !message.hint.isEmpty)
            for jargon in ["yt-dlp", "ffmpeg", "HTTP", "403", "Ajustes"] {
                #expect(!message.title.contains(jargon) && !message.hint.contains(jargon), "\(message.title)")
            }
        }
        #expect(ErrorMessage.forError(.siteChanged(detail: "nsig")).technicalDetail == "nsig")
        #expect(ErrorMessage.forError(.unknown(detail: "x")).action == .retry)
    }

    @Test("Sem internet: estado próprio com Tentar de novo, que lê o mesmo link")
    func offlineRetry() async throws {
        let h = await Harness()
        await h.core.setReply("aqz-KE-bpKQ", .init(result: .failure(.noInternet)))
        h.model.submit("youtu.be/aqz-KE-bpKQ")
        #expect(await eventually { if case .linkFailed = h.model.screen { true } else { false } })
        guard case .linkFailed(let failure) = h.model.screen else { return }
        let message = ErrorMessage.forLink(failure.reason)
        #expect(message.symbol == "wifi.slash")
        #expect(message.action == .retry)
        #expect(message.isError == false)

        await h.core.setReply("aqz-KE-bpKQ", .init(result: .success(FakeCore.video("aqz-KE-bpKQ"))))
        h.model.retryLink()
        #expect(h.model.screen == .loading(failure.link))
        #expect(await eventually { if case .preview = h.model.screen { true } else { false } })
        #expect(await h.core.previewCalls.count == 2)
    }

    @Test("O × cancela a leitura e a resposta que chega depois é ignorada")
    func cancelLoading() async throws {
        let h = await Harness()
        await h.core.setReply("aqz-KE-bpKQ", .init(result: .success(FakeCore.video("aqz-KE-bpKQ")), delay: .milliseconds(200)))
        h.model.submit("youtu.be/aqz-KE-bpKQ")
        h.model.clearLink()
        #expect(h.model.screen == .start)
        #expect(h.model.linkDraft.isEmpty)
        try await Task.sleep(for: .milliseconds(400))
        #expect(h.model.screen == .start)
    }

    @Test("Troca rápida de links: a resposta atrasada do link antigo não aparece")
    func rapidSwitch() async throws {
        let h = await Harness()
        await h.core.setReply("aaaaaaaaaaa", .init(result: .success(FakeCore.video("aaaaaaaaaaa", title: "Antigo")), delay: .milliseconds(300)))
        await h.core.setReply("bbbbbbbbbbb", .init(result: .success(FakeCore.video("bbbbbbbbbbb", title: "Novo")), delay: .milliseconds(30)))
        h.model.submit("youtu.be/aaaaaaaaaaa")
        h.model.submit("youtu.be/bbbbbbbbbbb")
        #expect(await eventually { if case .preview(let v) = h.model.screen { v.title == "Novo" } else { false } })
        try await Task.sleep(for: .milliseconds(450))
        guard case .preview(let video) = h.model.screen else {
            Issue.record("saiu da prévia: \(h.model.screen)")
            return
        }
        #expect(video.title == "Novo")
        #expect(h.model.linkDraft == "youtube.com/watch?v=bbbbbbbbbbb")
    }

    @Test("Erro atrasado de um link antigo também é ignorado")
    func lateErrorIgnored() async throws {
        let h = await Harness()
        await h.core.setReply("aaaaaaaaaaa", .init(result: .failure(.noInternet), delay: .milliseconds(250)))
        h.model.submit("youtu.be/aaaaaaaaaaa")
        _ = try await h.openPreview("bbbbbbbbbbb")
        try await Task.sleep(for: .milliseconds(400))
        #expect({ if case .preview = h.model.screen { true } else { false } }())
    }

    @Test("Playlist pura: lê a playlist e mostra a escolha dos itens")
    func playlistOpens() async throws {
        let h = await Harness()
        let playlist = try await h.openPlaylist("PL4cUxeGkcC9g", count: 3)
        #expect(playlist.items.count == 3)
        #expect(await h.core.previewCalls == ["youtube.com/playlist?list=PL4cUxeGkcC9g"])
    }

    @Test("Vídeo dentro de playlist: lê e baixa só o vídeo")
    func videoInPlaylist() async throws {
        let h = await Harness()
        await h.core.setReply("aqz-KE-bpKQ", .init(result: .success(FakeCore.video("aqz-KE-bpKQ"))))
        h.model.submit("youtube.com/watch?v=aqz-KE-bpKQ&list=PL4cUxeGkcC9g")
        #expect(await eventually { if case .preview = h.model.screen { true } else { false } })
        let id = try #require(h.model.startDownload())
        #expect(await eventually { await h.model.queue.snapshot.first?.request.link.kind == .video(id: "aqz-KE-bpKQ") })
        _ = id
    }

    @Test("Três qualidades em destaque e o resto a um clique")
    func featuredQualities() async throws {
        let h = await Harness()
        let video = try await h.openPreview()
        #expect(h.model.visibleQualities(of: video).map(\.quality) == [.p2160, .p1080, .p720])
        h.model.showsAllQualities = true
        #expect(h.model.visibleQualities(of: video).count == 5)
        h.model.selectedQuality = .p360
        h.model.showsAllQualities = false
        // A escolhida continua à vista mesmo fora do destaque.
        #expect(h.model.visibleQualities(of: video).map(\.quality) == [.p2160, .p1080, .p720, .p360])
    }

    @Test("Regra das qualidades em destaque", arguments: [
        ([4320, 2160, 1440, 1080, 720, 480], 1080, [2160, 1080, 720]),
        ([1080, 720, 480, 360, 240, 144], 1080, [1080, 720, 480]),
        ([720, 480, 360, 240], 720, [720, 480, 360]),
        ([1080, 720], 1080, [1080, 720]),
    ])
    func featuredRule(_ available: [Int], _ preferred: Int, _ expected: [Int]) {
        let options = available.compactMap(VideoQuality.init(rawValue:)).map {
            VideoOption(quality: $0, width: $0.standardWidth, height: $0.rawValue, fps: nil, sourceCodec: .h264,
                        outputCodec: .h264, needsConversion: false, size: nil)
        }
        let featured = QualityChoice.featured(options, default: VideoQuality(rawValue: preferred))
        #expect(featured.map(\.quality.rawValue) == expected)
    }

    @Test("A pasta escolhida é lembrada; se sumir, volta para Filmes")
    func folderMemory() throws {
        let folder = TemporaryFolder()
        let suite = TemporaryDefaults()
        defer { withExtendedLifetime(suite) {} }
        let defaults = suite.defaults
        let chosen = folder.url.appending(path: "Escolhida", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let first = Preferences(defaults: defaults)
        #expect(first.videoFolder == Preferences.defaultVideoFolder)
        first.videoFolder = chosen
        #expect(Preferences(defaults: defaults).videoFolder.standardizedFileURL.path == chosen.standardizedFileURL.path)
        try FileManager.default.removeItem(at: chosen)
        #expect(Preferences(defaults: defaults).videoFolder == Preferences.defaultVideoFolder)
    }
}

@Suite("Modelo de estado: downloads")
@MainActor
struct AppModelDownloadTests {
    @Test("Baixar: aparece na hora, anda, termina, grava o registro e mostra no Finder")
    func downloadCompletes() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        let id = try #require(h.model.startDownload())
        #expect(h.model.screen == .downloads)
        #expect(h.model.downloads.map(\.id) == [id])
        #expect(h.model.linkDraft.isEmpty)
        #expect(await eventually { h.state(of: id)?.isCompleted == true })
        let item = try #require(h.model.focusedDownload)
        let info = DownloadPresentation(item)
        #expect(info.status == .completed)
        #expect(info.detail == "Pronto · 50 MB · em Destino")

        for task in h.model.pendingRecordTasks { await task.value }
        let records = await h.model.library.load()
        #expect(records.count == 1)
        let record = try #require(records.first)
        #expect(record.title == "Vídeo de teste")
        #expect(record.channel == "Canal")
        #expect(record.byteCount == 50_000_000)
        #expect(record.kind == .video)
        #expect(record.formatLabel == "1080p")
        let thumbnail = try #require(record.thumbnailPath)
        #expect(NSImage(contentsOfFile: thumbnail) != nil)

        h.model.revealInFinder(id)
        #expect(h.revealed.urls.map(\.lastPathComponent) == ["Vídeo de teste.mp4"])

        h.model.downloadAnother()
        #expect(h.model.screen == .start)
        #expect(h.model.downloads.isEmpty)
    }

    @Test("Pausar e continuar: a continuação parte de onde parou")
    func pauseAndResume() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        let id = try #require(h.model.startDownload())
        #expect(await eventually { await h.core.reachedStep(id) >= 3 })
        await h.core.setHolding(true)
        h.model.pause(id)
        #expect(await eventually { h.state(of: id)?.isPaused == true })
        let item = try #require(h.model.focusedDownload)
        let info = DownloadPresentation(item)
        #expect(info.status == .paused)
        #expect(info.detail.hasPrefix("Pausado · "))
        #expect(!h.model.hasActiveDownloads)
        let stepAtPause = await h.core.reachedStep(id)

        await h.core.setHolding(false)
        h.model.resume(id)
        #expect(await eventually { h.state(of: id)?.isCompleted == true })
        #expect(await h.core.starts[id] == 2)
        #expect(stepAtPause >= 3)
        #expect(await h.core.discarded.isEmpty)
    }

    @Test("Cancelar apaga os parciais, tira da lista e volta ao início")
    func cancel() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        h.model.cancel(id)
        #expect(await eventually { h.model.downloads.isEmpty })
        #expect(h.model.screen == .start)
        #expect(await eventually { await h.core.discarded.contains(id) })
        #expect(await eventually { await h.model.queue.snapshot.isEmpty })
    }

    @Test("Colar outro link durante o download mostra a prévia e o download segue à vista")
    func newLinkDuringDownload() async throws {
        let h = await Harness()
        _ = try await h.openPreview("aaaaaaaaaaa")
        await h.core.setHolding(true)
        let first = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: first)?.isRunning == true })

        _ = try await h.openPreview("bbbbbbbbbbb")
        #expect(h.model.downloads.map(\.id) == [first])
        #expect(h.model.focusedDownload?.id == first)
        #expect(h.state(of: first)?.isRunning == true)

        // O × da prévia volta para os downloads.
        h.model.clearLink()
        #expect(h.model.screen == .downloads)

        // Baixar outro vídeo põe na fila do núcleo.
        _ = try await h.openPreview("ccccccccccc")
        h.model.selectedQuality = .p720
        let second = try #require(h.model.startDownload())
        #expect(h.model.downloads.map(\.id) == [first, second])
        #expect(await eventually { await h.model.queue.snapshot.map(\.id) == [first, second] })
        #expect(await h.model.queue.snapshot.last?.request.choice == .video(.p720))
        await h.core.setHolding(false)
        #expect(await eventually { h.model.downloads.allSatisfy { $0.state.isCompleted } })
    }

    @Test("Falha no download fica na lista com Tentar de novo")
    func failureAndRetry() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        await h.core.failNext(id, with: .noInternet)
        await h.core.setHolding(false)
        #expect(await eventually { if case .failed = h.state(of: id) { true } else { false } })
        let info = DownloadPresentation(try #require(h.model.focusedDownload))
        #expect(info.status == .failed)
        #expect(info.detail == "Sem internet. Confira a conexão e tente de novo.")
        h.model.resume(id)
        #expect(await eventually { h.state(of: id)?.isCompleted == true })
    }

    @Test("Antes de sair: pausa, encerra e grava a fila; ao reabrir oferece continuar")
    func quitAndRestore() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        await h.model.prepareForQuit()
        #expect(h.state(of: id)?.isPaused == true)
        let saved = PendingDownloadsStore(url: h.paths.pendingDownloads).load()
        #expect(saved.map(\.item.id) == [id])
        #expect(saved.first?.metadata.title == "Vídeo de teste")

        // Nova abertura com os mesmos dados: um parcial do item e um órfão.
        let orphan = UUID()
        let partials = h.paths.partials
        try FileManager.default.createDirectory(at: partials.appending(path: id.uuidString), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: partials.appending(path: orphan.uuidString), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: partials.appending(path: "nao-e-do-downly"), withIntermediateDirectories: true)
        let reopened = AppModel(
            service: h.core, paths: h.paths,
            preferences: Preferences(defaults: h.defaults, overrideVideoFolder: h.destination),
            thumbnails: ThumbnailStore(fetcher: { _ in Harness.pngData })
        )
        await reopened.start()
        #expect(reopened.screen == .downloads)
        #expect(reopened.downloads.map(\.id) == [id])
        #expect(reopened.downloads.first?.isRestored == true)
        #expect(reopened.downloads.first?.state.isPaused == true)
        let shown = DownloadPresentation(try #require(reopened.focusedDownload))
        #expect(shown.detail.hasPrefix("Pausado quando o Downly fechou"))
        #expect(FileManager.default.fileExists(atPath: partials.appending(path: id.uuidString).path))
        #expect(!FileManager.default.fileExists(atPath: partials.appending(path: orphan.uuidString).path))
        #expect(FileManager.default.fileExists(atPath: partials.appending(path: "nao-e-do-downly").path))

        await h.core.setHolding(false)
        reopened.resume(id)
        #expect(await eventually { reopened.downloads.first?.state.isCompleted == true })
        #expect(await eventually { PendingDownloadsStore(url: h.paths.pendingDownloads).load().isEmpty })
    }

    @Test("Textos do andamento por fase")
    func presentation() {
        let meta = DownloadMetadata(videoID: "x", title: "T", channel: nil, duration: nil, thumbnailURL: nil,
                                    qualityLabel: "1080p", expectedSize: nil, folderName: "Filmes", willConvert: false)
        func detail(_ p: DownloadProgress) -> String {
            DownloadPresentation(DownloadItem(id: UUID(), metadata: meta, state: .running(p), isRestored: false)).detail
        }
        #expect(detail(DownloadProgress(phase: .downloading, fraction: 0.64, downloadedBytes: 243_000_000,
                                        totalBytes: 379_000_000, secondsRemaining: 16)) == "243 de 379 MB · faltam 16 segundos")
        #expect(detail(DownloadProgress(phase: .downloading, fraction: 0.9, downloadedBytes: 340_000_000,
                                        totalBytes: 379_000_000, secondsRemaining: 1)) == "340 de 379 MB · falta 1 segundo")
        #expect(detail(DownloadProgress(phase: .merging, fraction: 0.96)) == "Juntando vídeo e áudio…")
        #expect(detail(DownloadProgress(phase: .converting, fraction: 0.7, secondsRemaining: 120))
            == "Convertendo para abrir no QuickTime · faltam 2 minutos")
        #expect(detail(DownloadProgress(phase: .finishing, fraction: 0.99)) == "Finalizando…")
        #expect(detail(DownloadProgress(phase: .preparing, fraction: 0)) == "Preparando…")
        let waiting = DownloadPresentation(DownloadItem(id: UUID(), metadata: meta, state: .waiting, isRestored: false))
        #expect(waiting.detail == "Na fila")
    }
}
