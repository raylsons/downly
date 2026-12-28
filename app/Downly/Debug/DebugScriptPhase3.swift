#if DEBUG
import AppKit
import AVFoundation
import DownlyCore
import ImageIO
import SwiftUI

/// Roteiros da fase 3 (`-DownlyScript`):
///
/// - `musica`: lê `-DownlyInput`, passa para Música, captura, edita título e
///   álbum e baixa em M4A, MP3 e WAV. Confere cada arquivo no AVFoundation
///   (título, artista, álbum, capa quadrada, tocável), se o M4A saiu sem
///   reconverter e se sobrou processo filho.
/// - `playlist`: lê a playlist de `-DownlyInput`, captura a escolha parcial,
///   baixa os `-DownlyPlaylistCount` itens mais curtos em Música (com
///   `-DownlySecondInput`, antes um vídeo avulso), captura a fila com o grupo,
///   o grupo aberto e o item com falha (`-DownlyFailNth`), tenta de novo e
///   confere os arquivos. Com `-DownlyQuitDuringDownload YES`, no fim começa
///   outra parte da playlist e sai no meio.
/// - `playlist-longa`: lê uma playlist grande, mede o tempo até a tela e a
///   rolagem, e captura o topo e o meio da lista.
/// - `reabrir` (com grupo): continua a playlist pausada até o fim.
extension DebugScript {
    func music() async {
        guard let input = options.input else { return fail("falta -DownlyInput") }
        model.submit(input)
        guard await waitScreen("prévia", seconds: 90, { if case .preview = $0 { true } else { false } }),
              case .preview(let video) = model.screen
        else { return }
        await waitThumbnail(video.thumbnailURL)
        model.mediaKind = .music
        let suggested = model.musicTags
        log("prévia música", [
            "titulo": video.title, "sugerido": [suggested.title, suggested.artist, suggested.album],
            "formatos": video.musicOptions.map {
                "\($0.label) \($0.size.map(Formatting.size) ?? "sem tamanho") \($0.subtitle) original=\($0.keepsOriginalAudio)"
            },
        ])
        await capture("musica")

        let edited = MusicMetadata(title: "Macacos Girando", artist: suggested.artist, album: "Coletânea Downly")
        var expectedM4A: SizeEstimate?
        var ids: [(AudioFormat, UUID)] = []
        for format in AudioFormat.allCases {
            if !ids.isEmpty {
                model.submit(input)
                guard await waitScreen("prévia de novo", seconds: 90, { if case .preview = $0 { true } else { false } })
                else { return }
                model.mediaKind = .music
            }
            guard case .preview(let current) = model.screen else { return }
            // Alternar para Vídeo e voltar não perde o que foi editado.
            model.musicTags = edited
            model.mediaKind = .video
            model.mediaKind = .music
            if model.musicTags != edited { fail("a edição se perdeu ao alternar Vídeo/Música") }
            model.selectedAudioFormat = format
            if format == .m4a { expectedM4A = current.musicOptions.first { $0.format == .m4a }?.size }
            guard let id = model.startDownload() else { return fail("não começou \(format.label)") }
            ids.append((format, id))
            if format == .m4a {
                _ = await waitQueue("M4A baixando", id: id, seconds: 120) { state in
                    if case .running(let p) = state, p.fraction > 0.05 { return true }
                    if case .completed = state { return true }
                    return false
                }
                await capture("musica-baixando")
            }
        }
        for (format, id) in ids {
            guard await waitQueue("\(format.label) pronto", id: id, seconds: 300, { if case .completed = $0 { true } else { false } }),
                  case .completed(let result) = await queueState(id)
            else { return }
            let check = await Self.musicCheck(result.fileURL)
            var entry = check
            entry["arquivo"] = result.fileURL.lastPathComponent
            entry["bytes"] = result.byteCount
            if format == .m4a, let expected = expectedM4A {
                entry["bytesDaFonte"] = expected.bytes
                // Sem reconverter, o M4A tem o tamanho do AAC do YouTube mais a capa.
                let extra = result.byteCount - expected.bytes
                entry["semReconverter"] = !expected.isEstimate && extra >= 0 && extra < 1_000_000
                if entry["semReconverter"] as? Bool != true { fail("o M4A não parece ser o AAC original (\(extra) bytes a mais)") }
            }
            log("música \(format.label)", entry)
            let read = check["tags"] as? [String] ?? []
            if read != [edited.title, edited.artist, edited.album] { fail("\(format.label): tags lidas \(read)") }
            if check["capaQuadrada"] as? Bool != true { fail("\(format.label): capa ausente ou não quadrada") }
            if check["tocavel"] as? Bool != true { fail("\(format.label): não abre no AVFoundation") }
        }
        let children = await waitNoChildren()
        log("música fim", ["processosFilhos": children])
        if children > 0 { fail("sobraram \(children) processos filhos") }
        await capture("musica-pronta")
    }

    func playlist() async {
        guard let input = options.input else { return fail("falta -DownlyInput") }
        let defaults = UserDefaults.standard
        let wanted = max(1, defaults.integer(forKey: "DownlyPlaylistCount") == 0 ? 6 : defaults.integer(forKey: "DownlyPlaylistCount"))

        var single: UUID?
        if let second = defaults.string(forKey: "DownlySecondInput") {
            model.submit(second)
            guard await waitScreen("prévia do vídeo avulso", seconds: 90, { if case .preview = $0 { true } else { false } })
            else { return }
            model.mediaKind = .video
            model.selectedQuality = .p720
            single = model.startDownload()
            log("vídeo avulso", ["id": single?.uuidString ?? "-"])
        }

        let started = Date()
        model.submit(input)
        guard await waitScreen("playlist", seconds: 120, { if case .playlist = $0 { true } else { false } }),
              case .playlist(let playlist) = model.screen
        else { return }
        log("playlist", [
            "titulo": playlist.title, "itens": playlist.items.count, "segundos": Date().timeIntervalSince(started),
            "indisponiveis": playlist.items.filter { !$0.isAvailable }.map { "\($0.title): \(String(describing: $0.unavailability))" },
        ])
        model.mediaKind = .music
        // Escolha parcial, como na imagem 4: tudo menos os dois últimos.
        for item in playlist.items.suffix(2) { model.setSelected(item, false) }
        await waitSmallThumbnails(playlist.items.prefix(9).map(\.thumbnailURL))
        await capture("playlist-parcial")
        // Só a lista (sem baixar), por exemplo quando o YouTube recusa os vídeos.
        if defaults.bool(forKey: "DownlyOnlyList") { return }

        // Baixa os mais curtos, na ordem da playlist.
        let shortest = Set(playlist.items.filter { $0.isAvailable && $0.duration != nil }
            .sorted { ($0.duration ?? 0) < ($1.duration ?? 0) }.prefix(wanted).map(\.id))
        model.playlistSelection = shortest
        model.selectedAudioFormat = .m4a
        let ids = model.startPlaylistDownload()
        log("baixar playlist", ["itens": ids.count, "total": model.downloads.count])
        guard let groupID = model.downloadGroups.first?.id else { return fail("o grupo não apareceu") }

        // Fila com o grupo andando (congela a tela para capturar).
        _ = await waitUntil("item da playlist baixando", seconds: 180) {
            self.model.downloads.contains { item in
                guard item.metadata.group != nil, case .running(let p) = item.state else { return false }
                return p.phase == .downloading && p.fraction > 0.15
            }
        }
        model.holdsQueueUpdates = true
        await capture("fila-com-grupo")
        model.toggleExpanded(groupID)
        await capture("grupo-expandido")
        model.toggleExpanded(groupID)
        model.holdsQueueUpdates = false

        // Item com falha (simulada com -DownlyFailNth) e Tentar de novo.
        if options.failNthDownload != nil {
            guard await waitUntil("item com falha", seconds: 240, {
                self.model.downloads.contains { if case .failed = $0.state { true } else { false } }
            }) else { return }
            let failed = model.downloads.first { if case .failed = $0.state { true } else { false } }
            model.holdsQueueUpdates = true
            if let failed { model.focus(failed.id) }
            await capture("item-com-falha")
            model.holdsQueueUpdates = false
            log("item com falha", ["titulo": failed?.metadata.title ?? "-",
                                   "outrosAndando": model.downloads.filter { $0.state.isActive }.count])
            if let failed { model.resume(failed.id) }
        }

        let all = ids + (single.map { [$0] } ?? [])
        for id in all {
            guard await waitQueue("item pronto", id: id, seconds: 600, { if case .completed = $0 { true } else { false } })
            else { return }
        }
        var files: [[String: Any]] = []
        for id in ids {
            guard case .completed(let result) = await queueState(id) else { continue }
            var check = await Self.musicCheck(result.fileURL)
            check["arquivo"] = result.fileURL.lastPathComponent
            files.append(check)
            if check["capaQuadrada"] as? Bool != true || check["tocavel"] as? Bool != true {
                fail("\(result.fileURL.lastPathComponent): sem capa quadrada ou não toca")
            }
            if (check["tags"] as? [String])?.first?.isEmpty != false { fail("\(result.fileURL.lastPathComponent): sem título") }
        }
        let children = await waitNoChildren()
        for task in model.pendingRecordTasks { await task.value }
        let records = await model.library.load()
        log("playlist pronta", [
            "arquivos": files, "processosFilhos": children, "registros": records.count,
            "grupo": GroupPresentation(model.downloadGroups.first ?? DownloadGroup(id: UUID(), title: "-", kind: .music, items: []),
                                       isExpanded: false).readyText,
        ])
        if children > 0 { fail("sobraram \(children) processos filhos") }
        model.clearFocus()
        await capture("playlist-pronta")

        // Sair no meio de outra parte da playlist (a abertura seguinte continua).
        if defaults.bool(forKey: "DownlyQuitDuringDownload") {
            model.downloadAnother()
            model.submit(input)
            guard await waitScreen("playlist de novo", seconds: 120, { if case .playlist = $0 { true } else { false } }),
                  case .playlist(let again) = model.screen
            else { return }
            model.mediaKind = .music
            let next = again.items.filter { $0.isAvailable && $0.duration != nil && !shortest.contains($0.id) }
                .sorted { ($0.duration ?? 0) < ($1.duration ?? 0) }.prefix(3).map(\.id)
            model.playlistSelection = Set(next)
            let quitIDs = model.startPlaylistDownload()
            _ = await waitUntil("segunda parte baixando", seconds: 180) {
                self.model.downloads.contains { if case .running(let p) = $0.state { p.fraction > 0.05 } else { false } }
            }
            log("sair durante a playlist", ["itens": quitIDs.count, "filhosAntes": Self.childProcessCount()])
        }
    }

    func reopenGroups() async {
        let groups = model.downloadGroups
        log("reabrir com grupo", [
            "grupos": groups.map { ["titulo": $0.title, "tipo": $0.kind.rawValue,
                                    "estados": $0.items.map { "\($0.state.kindName)\($0.isRestored ? "*" : "")" }] },
        ])
        guard let group = groups.first, group.items.allSatisfy({ item in
            if case .paused = item.state { return item.isRestored }
            return item.state.isFinished
        })
        else { return fail("a playlist não voltou pausada") }
        let shown = DownloadPresentation(group.items.first { if case .paused = $0.state { true } else { false } } ?? group.items[0])
        log("texto ao reabrir", ["detalhe": shown.detail])
        await waitSmallThumbnails(group.items.prefix(3).map(\.metadata.thumbnailURL))
        await capture("retomar-playlist-ao-abrir")
        model.resumeGroup(group.id)
        for item in group.items {
            guard await waitQueue("item retomado pronto", id: item.id, seconds: 600, { if case .completed = $0 { true } else { false } })
            else { return }
            if case .completed(let result) = await queueState(item.id) {
                var check = await Self.musicCheck(result.fileURL)
                check["arquivo"] = result.fileURL.lastPathComponent
                log("retomado", check)
                if check["tocavel"] as? Bool != true { fail("retomado não toca") }
            }
        }
        let children = await waitNoChildren()
        log("reabrir fim", ["processosFilhos": children])
        if children > 0 { fail("sobraram processos filhos") }
    }

    func longPlaylist() async {
        guard let input = options.input else { return fail("falta -DownlyInput") }
        let started = Date()
        model.submit(input)
        guard await waitScreen("playlist longa", seconds: 180, { if case .playlist = $0 { true } else { false } }),
              case .playlist(let playlist) = model.screen
        else { return }
        let loaded = Date().timeIntervalSince(started)
        model.mediaKind = .video
        await waitSmallThumbnails(playlist.items.prefix(9).map(\.thumbnailURL))
        await capture("playlist-longa")

        // Rola até o meio e mede quanto o laço principal fica preso.
        let middle = playlist.items[playlist.items.count / 2]
        let hitch = await Self.mainThreadHitch {
            self.model.playlistScrollID = middle.id
        }
        let index = playlist.items.count / 2
        await waitSmallThumbnails(playlist.items[index..<min(index + 9, playlist.items.count)].map(\.thumbnailURL))
        let toggle = await Self.mainThreadHitch {
            self.model.toggleSelectAll(playlist)
            self.model.toggleSelectAll(playlist)
        }
        log("playlist longa", [
            "itens": playlist.items.count, "segundosAteATela": loaded,
            "travamentoAoRolarMs": hitch * 1000, "travamentoAoMarcarTudoMs": toggle * 1000,
            "miniaturasNaMemoria": model.thumbnails.smallImages.count,
            "total": model.playlistTotal(playlist).map(Formatting.size) ?? "-",
        ])
        if hitch > 0.5 { fail("a rolagem prendeu a tela por \(hitch) s") }
        await capture("playlist-longa-rolando")
    }

    // MARK: - Apoio

    func waitSmallThumbnails(_ urls: [URL?]) async {
        for url in urls { model.thumbnails.loadSmall(url) }
        _ = await waitUntil("miniaturas da lista", seconds: 15) {
            urls.allSatisfy { self.model.thumbnails.smallImage(for: $0) != nil }
        }
    }

    /// Roda a ação e mede o maior intervalo em que o laço principal não
    /// respondeu, durante 1,5 s.
    static func mainThreadHitch(_ action: @MainActor () -> Void) async -> Double {
        var worst = 0.0
        var last = Date()
        action()
        let end = Date().addingTimeInterval(1.5)
        while Date() < end {
            try? await Task.sleep(for: .milliseconds(8))
            let now = Date()
            worst = max(worst, now.timeIntervalSince(last))
            last = now
        }
        return worst
    }

    /// Título, artista e álbum lidos pelo AVFoundation, capa (e se é
    /// quadrada), tocável e o codec de áudio.
    static func musicCheck(_ url: URL) async -> [String: Any] {
        let read = await MediaCheck.readMetadata(url)
        let asset = AVURLAsset(url: url)
        var result: [String: Any] = [
            "tags": [read.metadata.title, read.metadata.artist, read.metadata.album],
            "temCapa": read.hasArtwork,
            "tocavel": (try? await asset.load(.isPlayable)) ?? false,
        ]
        if let items = try? await asset.load(.commonMetadata),
           let artwork = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
           let data = try? await artwork.load(.dataValue),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            result["capa"] = "\(width)×\(height)"
            result["capaQuadrada"] = width == height && width >= 100
        } else {
            result["capaQuadrada"] = false
        }
        if let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let description = try? await track.load(.formatDescriptions).first {
            let code = CMFormatDescriptionGetMediaSubType(description)
            result["codecDeAudio"] = String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "?"
            result["kbps"] = ((try? await track.load(.estimatedDataRate)) ?? 0) / 1000
        }
        return result
    }
}
#endif
