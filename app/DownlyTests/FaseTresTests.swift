import AppKit
import Foundation
import Testing
@testable import Downly
@testable import DownlyCore

extension Harness {
    /// Lê uma playlist do núcleo falso e espera a tela de escolha.
    func openPlaylist(_ id: String = "PLvarandaSessions", count: Int = 8,
                      unavailable: [Int: PlaylistItem.Unavailability] = [:],
                      withoutDuration: Set<Int> = [], music: Bool = false) async throws -> PlaylistPreview {
        await core.setReply(id, .init(result: .success(FakeCore.playlist(
            id, count: count, unavailable: unavailable, withoutDuration: withoutDuration, music: music))))
        model.submit("https://\(music ? "music." : "www.")youtube.com/playlist?list=\(id)")
        #expect(await eventually { if case .playlist = model.screen { true } else { false } })
        guard case .playlist(let playlist) = model.screen else { throw HarnessError.noPreview }
        return playlist
    }

    func items(ofGroup id: UUID) -> [DownloadItem] {
        model.downloads.filter { $0.metadata.group?.id == id }
    }
}

@Suite("Fase 3: música")
@MainActor
struct MusicModelTests {
    @Test("Título, artista e álbum vêm da prévia, são editáveis e não se perdem ao alternar Vídeo/Música")
    func tagsSurviveToggle() async throws {
        let h = await Harness()
        let suggested = MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno", album: "")
        await h.core.setReply("mR9vAranda2", .init(result: .success(
            FakeCore.video("mR9vAranda2", title: "Lia Moreno - Maré Mansa (ao vivo na varanda)", suggested: suggested))))
        h.model.submit("youtube.com/watch?v=mR9vAranda2")
        #expect(await eventually { if case .preview = h.model.screen { true } else { false } })
        #expect(h.model.mediaKind == .video)
        #expect(h.model.musicTags == suggested)
        #expect(h.model.musicTags.album.isEmpty)

        h.model.mediaKind = .music
        h.model.musicTags.album = "Varanda Sessions"
        h.model.musicTags.title = "  Maré Mansa (ao vivo)  "
        h.model.selectedAudioFormat = .mp3
        h.model.mediaKind = .video
        h.model.selectedQuality = .p720
        h.model.mediaKind = .music
        #expect(h.model.musicTags.album == "Varanda Sessions")
        #expect(h.model.selectedAudioFormat == .mp3)
        #expect(h.model.selectedQuality == .p720)

        let id = try #require(h.model.startDownload())
        #expect(await eventually { await h.model.queue.snapshotRequest(id) != nil })
        let request = try #require(await h.model.queue.snapshotRequest(id))
        let expected = MusicMetadata(title: "Maré Mansa (ao vivo)", artist: "Lia Moreno", album: "Varanda Sessions")
        #expect(request.choice == .music(.mp3, expected))
        #expect(request.destination == h.destination)
        let item = try #require(h.model.downloads.first)
        #expect(item.metadata.mediaKind == .music)
        #expect(item.metadata.artist == "Lia Moreno")
        #expect(item.metadata.qualityLabel == "MP3")

        #expect(await eventually { h.state(of: id)?.isCompleted == true })
        let info = DownloadPresentation(try #require(h.model.focusedDownload))
        #expect(info.shortStatus == "Pronta")
        #expect(info.detail.hasPrefix("Pronta · "))
        for task in h.model.pendingRecordTasks { await task.value }
        let record = try #require(await h.model.library.load().first)
        #expect(record.kind == .music)
        #expect(record.formatLabel == "MP3")
        #expect(record.artist == "Lia Moreno")
        #expect(record.album == "Varanda Sessions")
    }

    @Test("Título apagado volta para o sugerido; link do YouTube Music abre em Música")
    func emptyTitleAndMusicLink() async throws {
        let h = await Harness()
        await h.core.setReply("MdzF0rFOC9Y", .init(result: .success(FakeCore.video(
            "MdzF0rFOC9Y", title: "Monkeys Spinning Monkeys", music: true,
            suggested: MusicMetadata(title: "Monkeys Spinning Monkeys", artist: "Kevin MacLeod", album: "25 Years")))))
        h.model.submit("https://music.youtube.com/watch?v=MdzF0rFOC9Y")
        #expect(await eventually { if case .preview = h.model.screen { true } else { false } })
        #expect(h.model.mediaKind == .music)
        guard case .preview(let video) = h.model.screen else { return }
        h.model.musicTags.title = "   "
        #expect(h.model.musicTagsForDownload(video).title == "Monkeys Spinning Monkeys")
    }

    @Test("A pasta de músicas é lembrada à parte da de vídeos")
    func separateFolders() throws {
        let folder = TemporaryFolder()
        let suite = TemporaryDefaults()
        defer { withExtendedLifetime(suite) {} }
        let defaults = suite.defaults
        let videos = folder.url.appending(path: "Videos", directoryHint: .isDirectory)
        let songs = folder.url.appending(path: "Cancoes", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: videos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
        let first = Preferences(defaults: defaults)
        #expect(first.musicFolder == Preferences.defaultMusicFolder)
        first.videoFolder = videos
        first.musicFolder = songs
        let again = Preferences(defaults: defaults)
        #expect(again.videoFolder.standardizedFileURL.path == videos.standardizedFileURL.path)
        #expect(again.musicFolder.standardizedFileURL.path == songs.standardizedFileURL.path)
        try FileManager.default.removeItem(at: songs)
        #expect(Preferences(defaults: defaults).musicFolder == Preferences.defaultMusicFolder)
        #expect(Preferences(defaults: defaults).videoFolder.standardizedFileURL.path == videos.standardizedFileURL.path)
    }

    @Test("Concordância: vídeo pronto, música pronta, pausada quando o Downly fechou")
    func wording() {
        #expect(Wording.readyOf(1, total: 6, .music) == "1 de 6 músicas prontas")
        #expect(Wording.readyOf(0, total: 1, .music) == "0 de 1 música pronta")
        #expect(Wording.readyOf(2, total: 3, .video) == "2 de 3 vídeos prontos")
        #expect(Wording.readyOf(1, total: 1, .video) == "1 de 1 vídeo pronto")
        #expect(Wording.selected(6, of: 8) == "6 de 8 selecionados")
        #expect(Wording.selected(1, of: 8) == "1 de 8 selecionado")
        #expect(Wording.playlistCount(1) == "playlist com 1 vídeo")
        #expect(Wording.paused(.music) == "pausada" && Wording.paused(.video) == "pausado")

        let music = DownloadMetadata(videoID: "x", title: "T", channel: nil, duration: nil, thumbnailURL: nil,
                                     qualityLabel: "MP3", expectedSize: nil, folderName: "Música", willConvert: true, kind: .music)
        let restored = DownloadPresentation(DownloadItem(id: UUID(), metadata: music, state: .paused(nil), isRestored: true))
        #expect(restored.detail == "Pausada quando o Downly fechou")
        #expect(restored.shortStatus == "Pausada")
        let converting = DownloadPresentation(DownloadItem(
            id: UUID(), metadata: music, state: .running(DownloadProgress(phase: .converting, fraction: 0.8)), isRestored: false))
        #expect(converting.detail == "Convertendo para MP3")
        // Fila gravada pela fase 2 (sem `kind`) continua sendo vídeo.
        let legacy = try? JSONDecoder().decode(DownloadMetadata.self, from: Data("""
        {"videoID":"x","title":"T","qualityLabel":"1080p","folderName":"Filmes","willConvert":false}
        """.utf8))
        #expect(legacy?.mediaKind == .video)
        #expect(legacy?.group == nil)
    }
}

@Suite("Fase 3: playlist")
@MainActor
struct PlaylistModelTests {
    @Test("Abre marcando tudo o que dá para baixar; indisponíveis não entram nem por Selecionar tudo")
    func selection() async throws {
        let h = await Harness()
        let playlist = try await h.openPlaylist(count: 8, unavailable: [3: .privateVideo, 5: .removed])
        #expect(h.model.selectedItems(of: playlist).count == 6)
        #expect(h.model.allSelected(playlist))
        let privateItem = playlist.items[3]
        h.model.setSelected(privateItem, true)
        #expect(!h.model.isSelected(privateItem))

        h.model.setSelected(playlist.items[0], false)
        h.model.setSelected(playlist.items[1], false)
        #expect(h.model.selectedItems(of: playlist).count == 4)
        #expect(!h.model.allSelected(playlist))
        h.model.toggleSelectAll(playlist) // Selecionar tudo
        #expect(h.model.selectedItems(of: playlist).count == 6)
        h.model.toggleSelectAll(playlist) // Desmarcar tudo
        #expect(h.model.selectedItems(of: playlist).isEmpty)
        #expect(h.model.playlistTotal(playlist) == nil)
        #expect(h.model.startPlaylistDownload().isEmpty)
    }

    @Test("Total estimado só quando todos os marcados têm base; muda com o formato")
    func totals() async throws {
        let h = await Harness()
        let playlist = try await h.openPlaylist(count: 4, withoutDuration: [2])
        // O item 2 não tem duração: com ele marcado, nada de total.
        #expect(h.model.playlistTotal(playlist) == nil)
        h.model.setSelected(playlist.items[2], false)
        h.model.mediaKind = .music
        h.model.selectedAudioFormat = .m4a
        let m4a = try #require(h.model.playlistTotal(playlist))
        #expect(m4a.isEstimate)
        #expect(m4a.bytes == 3 * Int64(200 * 130_000 / 8))
        h.model.selectedAudioFormat = .wav
        #expect(try #require(h.model.playlistTotal(playlist)).bytes > m4a.bytes)
        h.model.mediaKind = .video
        h.model.playlistQuality = .p720
        #expect(try #require(h.model.playlistTotal(playlist)).bytes == 3 * Int64(200 * 1_630_000 / 8))
    }

    @Test("Baixar a playlist: um grupo na ordem, com a escolha da playlist inteira, e termina")
    func downloadGroup() async throws {
        let h = await Harness()
        let playlist = try await h.openPlaylist(count: 6)
        h.model.mediaKind = .music
        h.model.selectedAudioFormat = .m4a
        h.model.setSelected(playlist.items[4], false)
        let ids = h.model.startPlaylistDownload()
        #expect(ids.count == 5)
        #expect(h.model.screen == .downloads)
        let groups = h.model.downloadGroups
        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect(group.title == "Varanda Sessions")
        #expect(group.kind == .music)
        #expect(group.items.map(\.id) == ids)
        #expect(group.items.first?.metadata.title == "Faixa 0")
        #expect(group.items.first?.metadata.artist == "Artista 0")
        #expect(await eventually { await h.model.queue.snapshot.count == 5 })
        let requests = await h.model.queue.snapshot.map(\.request)
        #expect(requests.allSatisfy { $0.choice == .music(.m4a, nil) })
        #expect(requests.map { $0.link.videoID } == [0, 1, 2, 3, 5].map(FakeCore.itemID))
        // Com só a playlist, o destaque é o item que está baixando.
        #expect(await eventually { h.model.focusedDownload.map { h.state(of: $0.id)?.isRunning == true } ?? false })
        #expect(h.model.focusedDownload?.metadata.group?.id == group.id)

        #expect(await eventually(timeout: .seconds(10)) { h.items(ofGroup: group.id).allSatisfy { $0.state.isCompleted } })
        let done = GroupPresentation(try #require(h.model.downloadGroups.first), isExpanded: false)
        #expect(done.readyText == "5 de 5 músicas prontas")
        #expect(done.isFinished)
        // O título real (lido pelo núcleo ao baixar) substitui o da lista.
        #expect(h.model.downloads.first?.metadata.title == "Título real de \(FakeCore.itemID(0))")
        for task in h.model.pendingRecordTasks { await task.value }
        #expect(await h.model.library.load().filter { $0.kind == .music }.count == 5)
        h.model.removeGroup(group.id)
        #expect(h.model.downloads.isEmpty)
    }

    @Test("Falha de um item não derruba os outros; tentar de novo só nele")
    func partialFailure() async throws {
        let h = await Harness()
        _ = try await h.openPlaylist(count: 4)
        await h.core.setHolding(true)
        let ids = h.model.startPlaylistDownload()
        #expect(await eventually { h.state(of: ids[0])?.isRunning == true })
        await h.core.failNext(ids[0], with: .videoUnavailable)
        await h.core.setHolding(false)
        #expect(await eventually(timeout: .seconds(10)) {
            ids.dropFirst().allSatisfy { h.state(of: $0)?.isCompleted == true }
        })
        guard case .failed = h.state(of: ids[0]) else {
            Issue.record("o primeiro devia ter falhado: \(String(describing: h.state(of: ids[0])))")
            return
        }
        let groupID = try #require(h.model.downloadGroups.first?.id)
        let info = GroupPresentation(try #require(h.model.downloadGroups.first), isExpanded: false)
        #expect(info.readyText == "3 de 4 vídeos prontos")
        #expect(info.canRetry)
        #expect(info.isFinished) // nada mais anda até tentar de novo
        let failedRow = DownloadPresentation(try #require(h.model.downloads.first { $0.id == ids[0] }))
        #expect(failedRow.shortStatus == "Não baixou")
        h.model.retryFailed(groupID)
        #expect(await eventually { h.state(of: ids[0])?.isCompleted == true })
    }

    @Test("YouTube recusando a conexão: o grupo inteiro pausa (inclusive o item bloqueado), sem insistir")
    func blockedPausesGroup() async throws {
        let h = await Harness()
        _ = try await h.openPlaylist(count: 5)
        await h.core.setHolding(true)
        let ids = h.model.startPlaylistDownload()
        #expect(await eventually { h.state(of: ids[0])?.isRunning == true })
        await h.core.failNext(ids[0], with: .blockedBySite)
        #expect(await eventually { ids.allSatisfy { h.state(of: $0)?.isPaused == true } })
        await h.core.setHolding(false)
        try await Task.sleep(for: .milliseconds(200))
        // Ninguém mais tentou: os que esperavam nem começaram.
        #expect(await h.core.starts[ids[4]] == nil)
        #expect(ids.allSatisfy { h.state(of: $0)?.isPaused == true })
        #expect(!h.model.hasActiveDownloads)
        #expect(h.model.isPausedBySite)

        let message = ErrorMessage.forError(.blockedBySite)
        #expect(message.hint == "O YouTube está recusando pedidos desta conexão por enquanto. Espere um pouco e tente de novo.")
        #expect(message.action == .retry)

        // Depois da espera, "Continuar tudo" leva tudo ao fim.
        h.model.resumeAfterSitePause()
        #expect(await eventually(timeout: .seconds(10)) { ids.allSatisfy { h.state(of: $0)?.isCompleted == true } })
    }

    @Test("Pausar e continuar o grupo; cancelar o grupo mantém os prontos")
    func pauseAndCancelGroup() async throws {
        let h = await Harness()
        _ = try await h.openPlaylist(count: 5)
        let ids = h.model.startPlaylistDownload()
        // O primeiro termina; os outros ficam parados no meio.
        #expect(await eventually { h.state(of: ids[0])?.isCompleted == true })
        await h.core.setHolding(true)
        let pending = ids.filter { h.state(of: $0)?.isCompleted != true }
        #expect(pending.count >= 3)
        let groupID = try #require(h.model.downloadGroups.first?.id)

        h.model.pauseGroup(groupID)
        #expect(await eventually { pending.allSatisfy { h.state(of: $0)?.isPaused == true } })
        #expect(!h.model.hasActiveDownloads)
        // Nenhum começou no meio da pausa.
        #expect(await h.core.starts[ids[4]] == nil)
        let paused = GroupPresentation(try #require(h.model.downloadGroups.first), isExpanded: false)
        #expect(paused.canResume && !paused.canPause)

        h.model.resumeGroup(groupID)
        #expect(await eventually { pending.contains { h.state(of: $0)?.isRunning == true } })
        h.model.cancelGroup(groupID)
        let ready = ids.filter { !pending.contains($0) }
        #expect(await eventually { h.items(ofGroup: groupID).map(\.id) == ready })
        #expect(await eventually { await Set(h.core.discarded).isSuperset(of: pending) })
        #expect(h.state(of: ids[0])?.isCompleted == true)
        #expect(await eventually { await h.model.queue.snapshot.allSatisfy { !$0.state.isActive } })
    }

    @Test("Ao reabrir, a playlist volta agrupada e pausada; continua até o fim")
    func restoreGroup() async throws {
        let h = await Harness()
        _ = try await h.openPlaylist(count: 3, music: true)
        await h.core.setHolding(true)
        let ids = h.model.startPlaylistDownload()
        #expect(await eventually { h.state(of: ids[0])?.isRunning == true })
        await h.model.prepareForQuit()
        let saved = PendingDownloadsStore(url: h.paths.pendingDownloads).load()
        #expect(saved.map(\.item.id) == ids)
        #expect(Set(saved.compactMap(\.metadata.group?.title)) == ["Varanda Sessions"])

        let reopened = AppModel(
            service: h.core, paths: h.paths,
            preferences: Preferences(defaults: h.defaults, overrideVideoFolder: h.destination),
            thumbnails: ThumbnailStore(fetcher: { _ in Harness.pngData })
        )
        await reopened.start()
        #expect(reopened.screen == .downloads)
        let group = try #require(reopened.downloadGroups.first)
        #expect(group.items.map(\.id) == ids)
        #expect(group.items.allSatisfy { $0.state.isPaused && $0.isRestored })
        #expect(group.kind == .music)
        let row = DownloadPresentation(try #require(group.items.first))
        #expect(row.detail.hasPrefix("Pausada quando o Downly fechou"))
        await h.core.setHolding(false)
        reopened.resumeGroup(group.id)
        #expect(await eventually(timeout: .seconds(10)) { reopened.downloads.allSatisfy { $0.state.isCompleted } })
        #expect(await eventually { PendingDownloadsStore(url: h.paths.pendingDownloads).load().isEmpty })
    }

    @Test("Link de vídeo com playlist mostra o vídeo e oferece a playlist")
    func videoOffersPlaylist() async throws {
        let h = await Harness()
        await h.core.setReply("aqz-KE-bpKQ", .init(result: .success(FakeCore.video("aqz-KE-bpKQ", playlist: "PLvarandaSessions"))))
        await h.core.setReply("PLvarandaSessions", .init(result: .success(FakeCore.playlist("PLvarandaSessions", count: 3))))
        h.model.submit("youtube.com/watch?v=aqz-KE-bpKQ&list=PLvarandaSessions")
        #expect(await eventually { if case .preview = h.model.screen { true } else { false } })
        guard case .preview(let video) = h.model.screen else { return }
        #expect(video.playlist?.playlistID == "PLvarandaSessions")
        h.model.openPlaylist(of: video)
        #expect(await eventually { if case .playlist = h.model.screen { true } else { false } })
        #expect(h.model.linkDraft == "youtube.com/playlist?list=PLvarandaSessions")
    }

    @Test("Playlist sem nada para baixar vira aviso, não tela vazia")
    func emptyPlaylist() async throws {
        let h = await Harness()
        await h.core.setReply("PLvazia", .init(result: .success(FakeCore.playlist("PLvazia", count: 2, unavailable: [0: .privateVideo, 1: .removed]))))
        h.model.submit("https://www.youtube.com/playlist?list=PLvazia")
        #expect(await eventually { if case .linkFailed = h.model.screen { true } else { false } })
        guard case .linkFailed(let failure) = h.model.screen else { return }
        #expect(failure.reason == .emptyPlaylist)
        #expect(ErrorMessage.forLink(failure.reason).title == "Nada desta playlist pode ser baixado")
    }

    @Test("Playlist com 600 itens: marcar, somar e montar o grupo sem demora")
    func longPlaylist() async throws {
        let h = await Harness()
        let playlist = try await h.openPlaylist(count: 600, unavailable: [10: .privateVideo])
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for item in playlist.items.prefix(300) { h.model.setSelected(item, false) }
            _ = h.model.playlistTotal(playlist)
            h.model.toggleSelectAll(playlist)
            _ = h.model.playlistTotal(playlist)
        }
        #expect(elapsed < .milliseconds(500), "levou \(elapsed)")
        #expect(h.model.selectedItems(of: playlist).count == 599)
        await h.core.setHolding(true)
        let ids = h.model.startPlaylistDownload()
        #expect(ids.count == 599)
        let group = try #require(h.model.downloadGroups.first)
        let info = GroupPresentation(group, isExpanded: false)
        #expect(info.visibleItems.count == 3)
        #expect(info.toggleText == "Mais 596 vídeos na fila")
        #expect(GroupPresentation(group, isExpanded: true).visibleItems.count == 599)
        await h.model.queue.pauseAll()
    }
}

@Suite("Fase 3: fila agrupada")
@MainActor
struct GroupPresentationTests {
    func item(_ state: QueueItem.State, kind: MediaKind = .music) -> DownloadItem {
        DownloadItem(
            id: UUID(),
            metadata: DownloadMetadata(videoID: "x", title: "T", channel: nil, duration: nil, thumbnailURL: nil,
                                       qualityLabel: "M4A", expectedSize: nil, folderName: "Música", willConvert: false,
                                       kind: kind, group: DownloadGroupInfo(id: UUID(), title: "G")),
            state: state, isRestored: false
        )
    }

    @Test("Como na imagem 5: pronta, baixando, na fila e \"Mais 3 músicas na fila\"")
    func likeTheDesign() {
        let running = QueueItem.State.running(DownloadProgress(phase: .downloading, fraction: 0.4))
        let done = QueueItem.State.completed(DownloadResult(
            fileURL: URL(fileURLWithPath: "/tmp/x.m4a"), byteCount: 1, title: "T", duration: nil, quality: nil,
            videoCodec: nil, audioFormat: .m4a, convertedToHEVC: false))
        let items = [item(done), item(running)] + (0..<4).map { _ in item(.waiting) }
        let group = DownloadGroup(id: UUID(), title: "Varanda Sessions", kind: .music, items: items)
        let info = GroupPresentation(group, isExpanded: false)
        #expect(info.readyText == "1 de 6 músicas prontas")
        #expect(info.visibleItems.map(\.id) == items.prefix(3).map(\.id))
        #expect(info.toggleText == "Mais 3 músicas na fila")
        #expect(info.canPause && info.canCancel && !info.canResume && !info.isFinished)
        let open = GroupPresentation(group, isExpanded: true)
        #expect(open.visibleItems.count == 6)
        #expect(open.toggleText == "Mostrar menos")
        #expect(DownloadPresentation(items[0]).shortStatus == "Pronta")
        #expect(DownloadPresentation(items[2]).shortStatus == "Na fila")
    }

    @Test("A janela acompanha o andamento: o último pronto, o atual e o próximo")
    func windowFollowsProgress() {
        let done = QueueItem.State.completed(DownloadResult(
            fileURL: URL(fileURLWithPath: "/tmp/x.mp4"), byteCount: 1, title: "T", duration: nil, quality: .p1080,
            videoCodec: .h264, audioFormat: nil, convertedToHEVC: false))
        let running = QueueItem.State.running(DownloadProgress(phase: .downloading, fraction: 0.4))
        let items = (0..<4).map { _ in item(done, kind: .video) } + [item(running, kind: .video), item(.waiting, kind: .video), item(.waiting, kind: .video)]
        let info = GroupPresentation(DownloadGroup(id: UUID(), title: "G", kind: .video, items: items), isExpanded: false)
        #expect(info.visibleItems.map(\.id) == Array(items[3...5]).map(\.id))
        #expect(info.toggleText == "Mostrar mais 4 vídeos")
        #expect(info.readyText == "4 de 7 vídeos prontos")
        let all = (0..<4).map { _ in item(done, kind: .video) }
        let finished = GroupPresentation(DownloadGroup(id: UUID(), title: "G", kind: .video, items: all), isExpanded: false)
        #expect(finished.visibleItems.map(\.id) == Array(all[1...3]).map(\.id))
        #expect(finished.isFinished)
        #expect(finished.toggleText == "Mostrar mais 1 vídeo")
    }

    @Test("Destaque: um vídeo avulso fica em destaque mesmo com a playlist baixando")
    func standaloneStaysInFocus() async throws {
        let h = await Harness()
        _ = try await h.openPlaylist(count: 3)
        await h.core.setHolding(true)
        _ = h.model.startPlaylistDownload()
        _ = try await h.openPreview("aaaaaaaaaaa")
        let single = try #require(h.model.startDownload())
        #expect(h.model.focusedDownload?.id == single)
        #expect(h.model.otherDownloads.isEmpty)
        #expect(h.model.downloadGroups.first?.items.count == 3)
        await h.model.queue.pauseAll()
    }
}

extension DownloadQueue {
    func snapshotRequest(_ id: UUID) -> DownloadRequest? {
        snapshot.first { $0.id == id }?.request
    }
}
