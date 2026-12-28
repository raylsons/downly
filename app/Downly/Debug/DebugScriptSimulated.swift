#if DEBUG
import AppKit
import DownlyCore

/// Roteiro `simulado` (com `-DownlySimulated <design/exemplos>`): as telas da
/// fase 3 com os dados fictícios do protótipo, para comparar com as imagens
/// 3, 4 e 5 quando o YouTube não responde. Captura música, oferta de
/// playlist, fila com grupo (como a imagem 5), grupo expandido, item com
/// falha e o grupo pausado porque o YouTube recusou a conexão. Todas as
/// capturas saem com `-simulado` no nome.
extension DebugScript {
    func simulated() async {
        guard options.simulatedImages != nil else { return fail("falta -DownlySimulated <pasta de imagens>") }
        let control = SimulationControl.shared
        let tracks = SimulatedMediaService.tracks
        let musicLink = "https://www.youtube.com/watch?v=\(SimulatedMediaService.musicVideoID)"

        // Música (imagem 3).
        model.submit(musicLink)
        guard await waitScreen("prévia da música", seconds: 10, { if case .preview = $0 { true } else { false } }),
              case .preview(let video) = model.screen
        else { return }
        model.mediaKind = .music
        await waitLargeThumbnail(video.thumbnailURL)
        log("musica", ["titulo": model.musicTags.title, "artista": model.musicTags.artist, "album": model.musicTags.album,
                       "formatos": video.musicOptions.map(\.label)])
        await capture("musica-simulado")

        // Vídeo que também está numa playlist: a oferta discreta.
        model.submit(musicLink + "&list=\(SimulatedMediaService.playlistID)")
        guard await waitScreen("prévia com playlist", seconds: 10, {
            if case .preview(let v) = $0 { v.playlist != nil } else { false }
        }) else { return }
        model.mediaKind = .video
        await waitLargeThumbnail(video.thumbnailURL)
        await capture("oferta-de-playlist-simulado")

        // Fila como a imagem 5: o vídeo em 64%, a primeira música pronta, a
        // segunda em 40% e o resto na fila.
        await control.setHold(SimulatedMediaService.bikeVideoID, 0.64)
        await control.setHold(tracks[1].id, 0.40)
        for track in tracks.dropFirst(2) { await control.setHold(track.id, 0) }
        model.submit("https://www.youtube.com/watch?v=\(SimulatedMediaService.bikeVideoID)")
        guard await waitScreen("prévia do vídeo", seconds: 10, {
            if case .preview(let v) = $0 { v.id == SimulatedMediaService.bikeVideoID } else { false }
        }), case .preview(let bike) = model.screen else { return }
        model.mediaKind = .video
        model.selectedQuality = .p1080
        guard let bikeID = model.startDownload() else { return fail("o vídeo não entrou na fila") }

        model.submit("https://www.youtube.com/playlist?list=\(SimulatedMediaService.playlistID)")
        guard await waitScreen("playlist", seconds: 10, { if case .playlist = $0 { true } else { false } }),
              case .playlist(let playlist) = model.screen
        else { return }
        model.mediaKind = .music
        for item in playlist.items.suffix(2) { model.setSelected(item, false) }
        let ids = model.startPlaylistDownload()
        guard ids.count == 6, let groupID = model.downloadGroups.first?.id else { return fail("o grupo não apareceu") }

        _ = await waitQueue("primeira pronta", id: ids[0], seconds: 10) { if case .completed = $0 { true } else { false } }
        _ = await waitQueue("segunda em 40%", id: ids[1], seconds: 10) { if case .running(let p) = $0 { p.percent == 40 } else { false } }
        _ = await waitQueue("vídeo em 64%", id: bikeID, seconds: 10) { if case .running(let p) = $0 { p.percent == 64 } else { false } }
        model.showDownloads()
        await waitLargeThumbnail(bike.thumbnailURL)
        await waitSmallThumbnails(playlist.items.map(\.thumbnailURL))
        log("fila", ["destaque": model.focusedDownload?.metadata.title ?? "-",
                     "grupo": GroupPresentation(model.downloadGroups[0], isExpanded: false).readyText])
        await capture("fila-com-grupo-simulado")

        model.toggleExpanded(groupID)
        await capture("grupo-expandido-simulado")
        model.toggleExpanded(groupID)

        // Item com falha: a terceira não baixa; a quarta começa.
        await control.fail(tracks[2].id, with: .noInternet)
        await control.setHold(tracks[3].id, 0.24)
        await control.setHold(tracks[1].id, nil)
        _ = await waitQueue("segunda pronta", id: ids[1], seconds: 10) { if case .completed = $0 { true } else { false } }
        _ = await waitUntil("terceira falhar", seconds: 10) {
            self.model.downloads.first { $0.id == ids[2] }.map { if case .failed = $0.state { true } else { false } } ?? false
        }
        _ = await waitQueue("quarta em 24%", id: ids[3], seconds: 10) { if case .running(let p) = $0 { p.percent == 24 } else { false } }
        await capture("item-com-falha-simulado")

        // O YouTube recusa a conexão: o resto do grupo pausa sozinho.
        await control.fail(tracks[3].id, with: .blockedBySite)
        _ = await waitUntil("grupo pausado", seconds: 10) {
            ids.suffix(2).allSatisfy { id in
                self.model.downloads.first { $0.id == id }.map { if case .paused = $0.state { true } else { false } } ?? false
            }
        }
        model.toggleExpanded(groupID)
        log("bloqueio", ["estados": model.downloadGroups.first?.items.map { "\($0.metadata.title): \($0.state.kindName)" } ?? []])
        await capture("youtube-recusando-simulado")

        model.cancelGroup(groupID)
        model.cancel(bikeID)
        _ = await waitUntil("fila parada", seconds: 10) { !self.model.hasActiveDownloads }
    }

    func waitLargeThumbnail(_ url: URL?) async {
        model.thumbnails.load(url)
        _ = await waitUntil("miniatura", seconds: 10) { self.model.thumbnails.image(for: url) != nil }
    }
}
#endif
