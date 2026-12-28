import AppKit
import Foundation
import Testing
@testable import Downly
@testable import DownlyCore

/// Defeitos da revisão 5B (`REVISAO.md`), cada um com o teste que falhava antes da correção.
@Suite("Revisão final: fila guardada")
@MainActor
struct RevisaoFilaTests {
    /// Reabre o app sobre as mesmas pastas e preferências.
    func reopen(_ h: Harness) async -> AppModel {
        let model = AppModel(
            service: h.core, paths: h.paths,
            preferences: Preferences(defaults: h.defaults, overrideVideoFolder: h.destination),
            thumbnails: ThumbnailStore(fetcher: { _ in Harness.pngData })
        )
        await model.start()
        return model
    }

    func writePartial(_ h: Harness, _ id: UUID) throws -> URL {
        let partial = h.paths.partials.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try Data(count: 1024).write(to: partial.appending(path: "midia.mp4"))
        return partial
    }

    @Test("Defeito 1: download com falha volta ao reabrir, com o erro e o parcial guardados")
    func failedSurvivesReopen() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        let partial = try writePartial(h, id)
        await h.core.failNext(id, with: .noInternet)
        #expect(await eventually { if case .failed = h.state(of: id) { true } else { false } })
        await h.model.prepareForQuit()

        let saved = PendingDownloadsStore(url: h.paths.pendingDownloads).load()
        #expect(saved.map(\.item.id) == [id])

        let reopened = await reopen(h)
        #expect(reopened.downloads.map(\.id) == [id])
        #expect(reopened.downloads.first?.state == .failed(.noInternet))
        #expect(reopened.screen == .downloads)
        #expect(FileManager.default.fileExists(atPath: partial.path), "o parcial do item com falha foi apagado")
        // "Tentar de novo" baixa de verdade.
        await h.core.setHolding(false)
        reopened.resume(id)
        #expect(await eventually { reopened.downloads.first?.state.isCompleted == true })
    }

    @Test("Defeito 1: item de playlist com falha volta no grupo ao reabrir")
    func failedPlaylistItemSurvivesReopen() async throws {
        let h = await Harness()
        _ = try await h.openPlaylist(count: 3, music: true)
        await h.core.setHolding(true)
        let ids = h.model.startPlaylistDownload()
        #expect(await eventually { h.state(of: ids[0])?.isRunning == true })
        let partial = try writePartial(h, ids[0])
        await h.core.failNext(ids[0], with: .noInternet)
        #expect(await eventually { if case .failed = h.state(of: ids[0]) { true } else { false } })
        await h.model.prepareForQuit()

        let reopened = await reopen(h)
        let group = try #require(reopened.downloadGroups.first)
        #expect(group.items.map(\.id) == ids)
        #expect(group.items.first?.state == .failed(.noInternet))
        #expect(group.items.dropFirst().allSatisfy { $0.state.isPaused })
        #expect(FileManager.default.fileExists(atPath: partial.path))
        await h.core.setHolding(false)
        reopened.resumeGroup(group.id)
        reopened.retryFailed(group.id)
        #expect(await eventually(timeout: .seconds(10)) { reopened.downloads.allSatisfy { $0.state.isCompleted } })
    }

    @Test("Defeito 1: tirar da lista um item com falha apaga os parciais dele")
    func removingFailedDiscardsPartials() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        await h.core.failNext(id, with: .noInternet)
        #expect(await eventually { if case .failed = h.state(of: id) { true } else { false } })
        h.model.remove(id)
        #expect(await eventually { await h.core.discarded.contains(id) })
        #expect(await eventually { PendingDownloadsStore(url: h.paths.pendingDownloads).load().isEmpty })
    }

    @Test("Baixados: a faixa do topo só aparece com algo em andamento, na fila, pausado ou com falha")
    func libraryStripOnlyForUnfinished() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isCompleted == true })
        #expect(h.model.libraryStripDownload == nil, "a faixa repete um item que já está na lista")

        _ = try await h.openPreview("bbbbbbbbbbb")
        await h.core.setHolding(true)
        let running = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: running)?.isRunning == true })
        #expect(h.model.libraryStripDownload?.id == running)
        await h.core.failNext(running, with: .noInternet)
        #expect(await eventually { if case .failed = h.state(of: running) { true } else { false } })
        #expect(h.model.libraryStripDownload?.id == running)
    }

    @Test("Defeito 2: fila.json ilegível não apaga nenhum parcial e fica guardado numa cópia")
    func unreadableQueueKeepsPartials() async throws {
        let keep = UUID()
        let h = await Harness(startsModel: false, prepare: { paths in
            let folder = paths.partials.appending(path: keep.uuidString)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data(count: 4096).write(to: folder.appending(path: "midia.f137.mp4.part"))
            try? Data("[{\"item\": {\"versao\": 99}}]".utf8).write(to: paths.pendingDownloads)
        })
        await h.model.start()
        #expect(FileManager.default.fileExists(atPath: h.paths.partials.appending(path: keep.uuidString).path))
        let backups = PendingDownloadsStore(url: h.paths.pendingDownloads).backups()
        #expect(backups.count == 1)
    }

    @Test("Defeito 2: um item ilegível não derruba os outros")
    func readsItemByItem() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        await h.model.prepareForQuit()
        // Um item de uma versão futura, que esta não sabe ler, entra no meio.
        let stranger = UUID()
        let strangerPartial = try writePartial(h, stranger)
        var list = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: h.paths.pendingDownloads)) as? [Any])
        list.insert(["item": ["request": ["id": stranger.uuidString], "state": ["novoEstado": [:]]]], at: 0)
        try JSONSerialization.data(withJSONObject: list).write(to: h.paths.pendingDownloads)

        let reopened = await reopen(h)
        #expect(reopened.downloads.map(\.id) == [id])
        #expect(FileManager.default.fileExists(atPath: strangerPartial.path))
        #expect(PendingDownloadsStore(url: h.paths.pendingDownloads).backups().count == 1)
    }
}

@Suite("Revisão final: bloqueio do YouTube e pasta sumida")
@MainActor
struct RevisaoBloqueioTests {
    @Test("Defeito 8: o bloqueio do YouTube pausa toda a fila ativa, com um aviso só e Continuar tudo")
    func blockPausesEverything() async throws {
        let h = await Harness()
        _ = try await h.openPreview("aqz-KE-bpKQ")
        await h.core.setHolding(true)
        let single = try #require(h.model.startDownload())
        _ = try await h.openPreview("bqz-KE-bpKQ")
        let other = try #require(h.model.startDownload())
        _ = try await h.openPlaylist(count: 3)
        let group = h.model.startPlaylistDownload()
        let all = [single, other] + group
        #expect(await eventually { h.state(of: single)?.isRunning == true })

        await h.core.failNext(single, with: .blockedBySite)
        #expect(await eventually { all.allSatisfy { h.state(of: $0)?.isPaused == true } })
        #expect(!h.model.hasActiveDownloads)
        #expect(h.model.isPausedBySite)
        await h.core.setHolding(false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(all.allSatisfy { h.state(of: $0)?.isPaused == true }, "alguém continuou pedindo ao YouTube")
        #expect(h.spoken.texts.filter { $0.contains("O YouTube pediu uma pausa") }.count == 1)

        h.model.resumeAfterSitePause()
        #expect(!h.model.isPausedBySite)
        #expect(await eventually(timeout: .seconds(10)) { all.allSatisfy { h.state(of: $0)?.isCompleted == true } })
    }

    @Test("Bloqueio de um site pausa só os downloads dele, com o nome certo no aviso")
    func blockPausesOnlyThatSite() async throws {
        let h = await Harness()
        _ = try await h.openPreview("aqz-KE-bpKQ")
        await h.core.setHolding(true)
        let youtube = try #require(h.model.startDownload())
        let post = try #require(VideoLink.parse("https://www.instagram.com/reel/Cop84x6u7CP/"))
        await h.core.setReply("Cop84x6u7CP", .init(result: .success(FakeCore.post(post, title: "Reel de teste"))))
        h.model.submit("https://www.instagram.com/reel/Cop84x6u7CP/?igsh=abc")
        #expect(await eventually { if case .preview(let v) = h.model.screen { v.link == post } else { false } })
        let reel = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: youtube)?.isRunning == true && h.state(of: reel)?.isRunning == true })

        await h.core.failNext(reel, with: .blockedBySite)
        #expect(await eventually { h.state(of: reel)?.isPaused == true })
        #expect(h.state(of: youtube)?.isRunning == true)
        #expect(h.model.pausedSites == [.instagram])
        #expect(h.spoken.texts.contains { $0.contains("O Instagram pediu uma pausa") })

        await h.core.setHolding(false)
        h.model.resumeAfterSitePause()
        #expect(await eventually(timeout: .seconds(10)) { h.state(of: youtube)?.isCompleted == true && h.state(of: reel)?.isCompleted == true })
        // O endereço guardado serve para "Copiar link original".
        #expect(await eventually { h.model.libraryRecords.first { $0.videoID == "Cop84x6u7CP" }?.originalLink == post.url })
    }

    @Test("Textos com o nome do site")
    func siteNames() {
        #expect(ErrorMessage.forError(.siteChanged(detail: "x"), site: .pinterest).title == "O Pinterest mudou o jeito de entregar este vídeo")
        #expect(ErrorMessage.forError(.loginRequired, site: .instagram).title == "O Instagram não mostrou este post")
        #expect(ErrorMessage.forDownload(.blockedBySite, site: .x).hint.hasPrefix("O X está recusando"))
        #expect(SitePauseText.title([.x]) == "O X pediu uma pausa")
        #expect(SitePauseText.title([.instagram, .youtube]) == "YouTube e Instagram pediram uma pausa")
    }

    @Test("Defeito 9: pasta escolhida que sumiu não é recriada; Escolher outra pasta termina o item")
    func missingFolder() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        let request = try #require(await h.model.queue.snapshot.first { $0.id == id }?.request)
        #expect(request.mayCreateDestination == false)
        await h.core.failNext(id, with: .destinationMissing(path: h.destination.path))
        #expect(await eventually { if case .failed(.destinationMissing) = h.state(of: id) { true } else { false } })
        let row = DownloadPresentation(try #require(h.model.downloads.first))
        #expect(row.detail == "A pasta “Destino” sumiu. Escolha outra pasta.")
        #expect(DownloadActions(try #require(h.model.downloads.first)).choosesFolder)

        let other = h.folder.url.appending(path: "Outra", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        await h.core.setHolding(false)
        h.model.retry(id, in: other)
        #expect(await eventually { h.state(of: id)?.isCompleted == true })
        let moved = try #require(await h.model.queue.snapshot.first { $0.id == id }?.request)
        #expect(moved.destination == other)
        #expect(h.model.downloads.first?.metadata.folderName == "Outra")
    }

    @Test("Defeito 9: só a pasta padrão (Filmes, Música) pode ser criada")
    func defaultFolderMayBeCreated() async throws {
        let h = await Harness(overridesFolders: false)
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        let request = try #require(await eventually { await h.model.queue.snapshot.contains { $0.id == id } } ? await h.model.queue.snapshot.first { $0.id == id }?.request : nil)
        #expect(request.destination.standardizedFileURL == Preferences.defaultVideoFolder.standardizedFileURL)
        #expect(request.mayCreateDestination == true)
        h.model.cancel(id)
    }
}

@Suite("Revisão final: memória e preferências")
@MainActor
struct RevisaoMemoriaTests {
    static let jpeg: Data = {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 720, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        for x in stride(from: 0, to: 1280, by: 7) {
            for y in stride(from: 0, to: 720, by: 5) {
                rep.setColor(NSColor(red: CGFloat(x % 255) / 255, green: CGFloat(y % 255) / 255, blue: 0.5, alpha: 1),
                             atX: x, y: y)
            }
        }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])!
    }()

    static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return Double(info.resident_size) / 1_048_576
    }

    final class MainThreadLog: @unchecked Sendable {
        private let lock = NSLock()
        private var onMain = 0
        func record() { lock.withLock { if Thread.isMainThread { onMain += 1 } } }
        var count: Int { lock.withLock { onMain } }
    }

    @Test("Defeito 3: 300 concluídos não deixam as miniaturas inteiras na memória nem ocupam o ator principal")
    func thumbnailsStayBounded() async throws {
        let bytes = Self.jpeg
        let log = MainThreadLog()
        let store = ThumbnailStore(fetcher: { _ in log.record(); return bytes })
        let urls = (0..<300).map { URL(string: "https://i.ytimg.com/vi/\($0)/maxresdefault.jpg")! }
        let folder = TemporaryFolder()
        let before = Self.residentMB()
        let clock = ContinuousClock()
        let start = clock.now
        for (index, url) in urls.enumerated() {
            // Como no app: a prévia mostra a miniatura grande e, ao concluir, o registro grava a dele.
            store.load(url)
            _ = await store.saveLibraryThumbnail(url, to: folder.url.appending(path: "\(index).jpg"))
        }
        let elapsed = clock.now - start
        #expect(await eventually { urls.suffix(5).allSatisfy { store.image(for: $0) != nil } })
        let after = Self.residentMB()
        let cached = urls.filter { store.image(for: $0) != nil }.count
        let saved = try #require(NSBitmapImageRep(data: Data(contentsOf: folder.url.appending(path: "0.jpg"))))
        print("Defeito 3: 300 concluídos → \(cached) imagens grandes na memória (limite \(ThumbnailStore.largeLimit)); memória \(Int(before)) → \(Int(after)) MB; \(elapsed / 300) por item; miniatura gravada \(saved.pixelsWide)x\(saved.pixelsHigh); leituras no ator principal \(log.count) (só as da prévia)")
        #expect(cached <= ThumbnailStore.largeLimit)
        #expect(after - before < 120)
        #expect(saved.pixelsWide == ThumbnailStore.libraryPixelSize && saved.pixelsHigh == 360)
        // As 300 leituras da prévia rodam no ator principal (como antes); as 300 do registro, fora dele.
        #expect(log.count <= 300)
    }

    @Test("Defeito 11: as preferências dos testes não viram arquivo em ~/Library/Preferences")
    func testDefaultsStayInMemory() async throws {
        let suite = TemporaryDefaults()
        let preferences = Preferences(defaults: suite.defaults)
        preferences.setMaxConcurrentDownloads(3)
        preferences.setPreferredVideoQuality(.p720)
        #expect(Preferences(defaults: suite.defaults).maxConcurrentDownloads == 3)
        try await Task.sleep(for: .milliseconds(300))
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Preferences/\(suite.name).plist")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Defeito 11: com o app hospedando os testes, a janela não grava a posição nas preferências")
    func windowDoesNotAutosave() async throws {
        try await Task.sleep(for: .milliseconds(100))
        let names = NSApp.windows.map(\.frameAutosaveName).filter { !$0.isEmpty }
        #expect(names.isEmpty, "janelas com posição guardada: \(names)")
    }
}
