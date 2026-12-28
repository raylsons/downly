#if DEBUG
import AppKit
import DownlyCore
import SwiftUI

/// Roteiros da revisão final, com o núcleo simulado e sem rede (`-DownlySimulated`,
/// `-DownlySupportDirectory`, `-DownlyDestination`, `-DownlyCaptureDir`):
///
/// - `final-preparar`: um vídeo avulso e uma música da playlist falham sem internet; o resto fica
///   no meio. Ao sair, a fila (com as falhas) vai para `fila.json`.
/// - `final` (na abertura seguinte, mesma pasta de suporte): confere que as falhas voltaram com
///   "Tentar de novo" e os parciais guardados, e captura `falha-ao-reabrir`; depois a fila inteira
///   pausada pelo bloqueio do YouTube (`fila-pausada-pelo-youtube`) e a pasta de destino que
///   sumiu (`pasta-sumida`), com "Escolher outra pasta" levando o arquivo a outra pasta.
extension DebugScript {
    private var bikeLink: String { "https://www.youtube.com/watch?v=\(SimulatedMediaService.bikeVideoID)" }
    private var playlistLink: String { "https://www.youtube.com/playlist?list=\(SimulatedMediaService.playlistID)" }

    private func state(_ id: UUID) -> QueueItem.State? {
        model.downloads.first { $0.id == id }?.state
    }

    private func isFailed(_ id: UUID) -> Bool {
        if case .failed = state(id) { true } else { false }
    }

    private func openBike() async -> VideoPreview? {
        model.submit(bikeLink)
        guard await waitScreen("prévia do vídeo", seconds: 10, {
            if case .preview(let v) = $0 { v.id == SimulatedMediaService.bikeVideoID } else { false }
        }), case .preview(let video) = model.screen else { return nil }
        await waitLargeThumbnail(video.thumbnailURL)
        model.mediaKind = .video
        model.selectedQuality = .p1080
        return video
    }

    private func startPlaylist(count: Int) async -> [UUID] {
        model.submit(playlistLink)
        guard await waitScreen("playlist", seconds: 10, { if case .playlist = $0 { true } else { false } }),
              case .playlist(let playlist) = model.screen
        else { return [] }
        model.mediaKind = .music
        for item in playlist.items.dropFirst(count) { model.setSelected(item, false) }
        await waitSmallThumbnails(playlist.items.map(\.thumbnailURL))
        return model.startPlaylistDownload()
    }

    func finalPrepare() async {
        guard options.simulatedImages != nil else { return fail("falta -DownlySimulated <pasta de imagens>") }
        let control = SimulationControl.shared
        let tracks = SimulatedMediaService.tracks
        await control.setHold(SimulatedMediaService.bikeVideoID, 0.4)
        await control.setHold(tracks[1].id, 0.56)
        for track in tracks.dropFirst(2) { await control.setHold(track.id, 0.16) }

        guard await openBike() != nil, let bikeID = model.startDownload() else { return fail("o vídeo não entrou na fila") }
        _ = await waitQueue("vídeo em 40%", id: bikeID, seconds: 10) { if case .running(let p) = $0 { p.percent == 40 } else { false } }
        await control.fail(SimulatedMediaService.bikeVideoID, with: .noInternet)
        _ = await waitUntil("vídeo falhar", seconds: 10) { self.isFailed(bikeID) }

        let ids = await startPlaylist(count: 4)
        guard ids.count == 4 else { return fail("o grupo não entrou na fila") }
        _ = await waitQueue("primeira pronta", id: ids[0], seconds: 10) { if case .completed = $0 { true } else { false } }
        _ = await waitQueue("segunda em 56%", id: ids[1], seconds: 10) { if case .running(let p) = $0 { p.percent == 56 } else { false } }
        await control.fail(tracks[1].id, with: .noInternet)
        _ = await waitUntil("segunda falhar", seconds: 10) { self.isFailed(ids[1]) }
        _ = await waitQueue("terceira em 16%", id: ids[2], seconds: 10) { if case .running(let p) = $0 { p.percent == 16 } else { false } }

        // O núcleo simulado não grava parciais: estes fazem o papel deles, para conferir que a
        // abertura seguinte não os apaga.
        for id in [bikeID, ids[1]] {
            let folder = model.debugPartialsFolder(for: id)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data(count: 1024).write(to: folder.appending(path: "midia.f137.mp4.part"))
        }
        log("preparado", [
            "video": bikeID.uuidString, "grupo": ids.map(\.uuidString),
            "estados": model.downloads.map { "\($0.metadata.title): \($0.state.kindName)" },
        ])
    }

    func finalStates() async {
        guard options.simulatedImages != nil else { return fail("falta -DownlySimulated <pasta de imagens>") }
        guard let destination = options.destination else { return fail("falta -DownlyDestination <pasta>") }
        let control = SimulationControl.shared
        let tracks = SimulatedMediaService.tracks

        // 1. Falhas que voltam ao reabrir.
        guard await waitUntil("fila restaurada", seconds: 10, { !self.model.downloads.isEmpty }) else { return }
        let failed = model.downloads.filter { if case .failed = $0.state { true } else { false } }
        let partialsKept = failed.map { FileManager.default.fileExists(atPath: model.debugPartialsFolder(for: $0.id).path) }
        log("reaberto", [
            "itens": model.downloads.map { "\($0.metadata.title): \($0.state.kindName)\($0.metadata.group == nil ? "" : " (grupo)")" },
            "falhas": failed.map { "\($0.metadata.title): \(DownloadPresentation($0).detail)" },
            "parciaisGuardados": partialsKept,
            "tela": "\(model.screen)",
        ])
        if failed.count != 2 { fail("esperava 2 itens com falha ao reabrir, vieram \(failed.count)") }
        if partialsKept.contains(false) { fail("um parcial de item com falha foi apagado ao abrir") }
        guard let bike = failed.first(where: { $0.metadata.group == nil }),
              let groupItem = failed.first(where: { $0.metadata.group != nil })
        else { return fail("as falhas não vieram como esperado") }
        await waitLargeThumbnail(model.focusedDownload?.metadata.thumbnailURL)
        await waitSmallThumbnails(model.downloads.map(\.metadata.thumbnailURL))
        await capture("falha-ao-reabrir")
        model.focus(bike.id)
        await waitLargeThumbnail(bike.metadata.thumbnailURL)
        await capture("falha-ao-reabrir-video")
        model.clearFocus()

        // 2. "Tentar de novo" e o bloqueio do YouTube: a fila inteira pausa, com um aviso só.
        await control.setHold(SimulatedMediaService.bikeVideoID, 0.64)
        for track in tracks.prefix(4) { await control.setHold(track.id, 0.3) }
        model.resume(bike.id)
        model.resume(groupItem.id)
        if let groupID = groupItem.metadata.group?.id { model.resumeGroup(groupID) }
        _ = await waitUntil("vídeo baixando de novo", seconds: 10) {
            if case .running(let p) = self.state(bike.id) { p.percent == 64 } else { false }
        }
        await control.fail(SimulatedMediaService.bikeVideoID, with: .blockedBySite)
        let pausedAll = await waitUntil("fila inteira pausada", seconds: 10) {
            self.model.isPausedBySite && !self.model.hasActiveDownloads
                && self.model.downloads.allSatisfy { item in
                    switch item.state {
                    case .paused, .completed: true
                    default: false
                    }
                }
        }
        log("bloqueio", [
            "pausouTudo": pausedAll,
            "estados": model.downloads.map { "\($0.metadata.title): \($0.state.kindName)" },
        ])
        model.focus(bike.id)
        await waitLargeThumbnail(bike.metadata.thumbnailURL)
        await capture("fila-pausada-pelo-youtube")
        model.clearFocus()
        model.resumeAfterSitePause()
        let resumed = await waitUntil("continuar tudo", seconds: 10) { self.model.hasActiveDownloads && !self.model.isPausedBySite }
        log("continuar tudo", ["voltou": resumed, "estados": model.downloads.map { "\($0.metadata.title): \($0.state.kindName)" }])
        for item in model.downloads where !item.state.isCompleted { model.cancel(item.id) }
        _ = await waitUntil("fila parada", seconds: 10) { !self.model.hasActiveDownloads }
        for item in model.downloads { model.remove(item.id) }

        // 3. A pasta escolhida sumiu no meio do download.
        let gone = destination.appending(path: "Vídeos do passeio", directoryHint: .isDirectory)
        await control.setReached(SimulatedMediaService.bikeVideoID, 0)
        await control.setHold(SimulatedMediaService.bikeVideoID, 0.5)
        guard await openBike() != nil, let id = model.startDownload() else { return fail("o vídeo não entrou na fila") }
        _ = await waitQueue("vídeo em 50%", id: id, seconds: 10) { if case .running(let p) = $0 { p.percent == 50 } else { false } }
        await control.fail(SimulatedMediaService.bikeVideoID, with: .destinationMissing(path: gone.path))
        _ = await waitUntil("pasta sumida", seconds: 10) { self.isFailed(id) }
        let item = model.downloads.first { $0.id == id }
        log("pasta sumida", [
            "texto": item.map { DownloadPresentation($0).detail } ?? "-",
            "escolherOutraPasta": item.map { DownloadActions($0).choosesFolder } ?? false,
        ])
        await waitLargeThumbnail(item?.metadata.thumbnailURL)
        await capture("pasta-sumida")
        await control.setHold(SimulatedMediaService.bikeVideoID, nil)
        let other = destination.appending(path: "Outra pasta", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        model.retry(id, in: other)
        _ = await waitUntil("nova tentativa", seconds: 5) { !self.isFailed(id) }
        let done = await waitQueue("salvo na outra pasta", id: id, seconds: 15) { if case .completed = $0 { true } else { false } }
        if case .completed(let result)? = state(id) {
            log("outra pasta", ["arquivo": result.fileURL.path, "pastaMostrada": model.downloads.first { $0.id == id }?.metadata.folderName ?? "-"])
        } else if !done {
            fail("o item não terminou na outra pasta")
        }
    }
}
#endif
