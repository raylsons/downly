#if DEBUG
import AppKit
import DownlyCore
import SwiftUI

/// Roteiro `fase-5` (com `-DownlySimulated <design/exemplos>`, `-DownlySupportDirectory`,
/// `-DownlyDestination`, `-DownlyFreeSpace 900000000` e `-DownlyCaptureDir`): todas as telas e
/// estados em claro e escuro, com os dados fictícios do protótipo e sem rede. Também captura o
/// foco do teclado, tela baixa, "Aumentar contraste" e textos longos, confere a troca de
/// aparência com a janela aberta e monta uma folha de contato por modo.
extension DebugScript {
    func phaseFive() async {
        guard let images = options.simulatedImages else { return fail("falta -DownlySimulated <pasta de imagens>") }
        guard let destination = options.destination else { return fail("falta -DownlyDestination <pasta>") }
        var shots: [String] = []
        func shot(_ name: String) async {
            await capture(name)
            shots.append(name)
        }
        func shotHighContrast(_ name: String) async {
            await captureRoot(name, appearances: [("claro", .aqua), ("escuro", .darkAqua)], increasedContrast: true)
            shots.append(name)
        }
        func shotLow(_ name: String) async {
            RootView.debugScreenHeight = 500
            await capture(name)
            RootView.debugScreenHeight = nil
            shots.append(name)
        }
        let control = SimulationControl.shared
        let tracks = SimulatedMediaService.tracks
        let bikeLink = "https://www.youtube.com/watch?v=\(SimulatedMediaService.bikeVideoID)"
        let musicLink = "https://www.youtube.com/watch?v=\(SimulatedMediaService.musicVideoID)"
        func isPreview(_ id: String) -> @MainActor (AppModel.Screen) -> Bool {
            { if case .preview(let v) = $0 { v.id == id } else { false } }
        }
        func openPreview(_ id: String, link: String? = nil) async -> VideoPreview? {
            model.submit(link ?? "https://www.youtube.com/watch?v=\(id)")
            guard await waitScreen("prévia \(id)", seconds: 10, isPreview(id)),
                  case .preview(let video) = model.screen
            else { return nil }
            await waitLargeThumbnail(video.thumbnailURL)
            return video
        }

        // 1. Colar link, arrastar, link com problema e lendo o link.
        await shot("1-inicial")
        model.isDropTargeted = true
        await shot("1-arrastando-link")
        model.isDropTargeted = false
        model.submit("vimeo.com/76979871")
        _ = await waitScreen("link com problema", seconds: 5) { if case .linkProblem = $0 { true } else { false } }
        await shot("7-link-com-problema")
        await control.setHoldsPreviews(true)
        model.submit(bikeLink)
        _ = await waitScreen("lendo o link", seconds: 5) { if case .loading = $0 { true } else { false } }
        await shot("2-lendo-o-link")
        await control.setHoldsPreviews(false)

        // 2. Prévia do vídeo, com foco no teclado, aviso de espaço, tela baixa e contraste.
        guard await waitScreen("prévia do vídeo", seconds: 10, isPreview(SimulatedMediaService.bikeVideoID)),
              case .preview(let bike) = model.screen
        else { return }
        await waitLargeThumbnail(bike.thumbnailURL)
        model.mediaKind = .video
        model.selectedQuality = .p1080
        await shot("2-previa-video")
        await captureFocused("2-previa-video-foco-no-teclado", tabs: 0)
        shots.append("2-previa-video-foco-no-teclado")
        model.selectedQuality = .p2160
        log("espaço 4K", ["aviso": model.spaceWarning(for: bike).map { "\($0.title): \($0.detail)" } ?? "nenhum"])
        await shot("2-previa-pode-nao-caber")
        model.selectedQuality = .p1080
        await shotLow("2-previa-video-tela-baixa")
        await shotHighContrast("2-previa-video-aumentar-contraste")

        // 3. Música e oferta de playlist.
        guard let song = await openPreview(SimulatedMediaService.musicVideoID) else { return }
        model.mediaKind = .music
        await waitLargeThumbnail(song.thumbnailURL)
        await shot("3-previa-musica")
        await shotLow("3-previa-musica-tela-baixa")
        _ = await openPreview(SimulatedMediaService.musicVideoID, link: musicLink + "&list=\(SimulatedMediaService.playlistID)")
        model.mediaKind = .video
        await shot("2-oferta-de-playlist")

        // 4. Playlist.
        model.submit("https://www.youtube.com/playlist?list=\(SimulatedMediaService.playlistID)")
        guard await waitScreen("playlist", seconds: 10, { if case .playlist = $0 { true } else { false } }),
              case .playlist(let playlist) = model.screen
        else { return }
        model.mediaKind = .music
        await waitSmallThumbnails(playlist.items.map(\.thumbnailURL))
        await shot("4-playlist")
        await shotLow("4-playlist-tela-baixa")

        // 7. Erros do link lido.
        model.submit("https://www.youtube.com/watch?v=\(SimulatedMediaService.offlineVideoID)")
        _ = await waitScreen("sem internet", seconds: 10) { if case .linkFailed = $0 { true } else { false } }
        await shot("7-sem-internet")
        model.submit("https://www.youtube.com/watch?v=\(SimulatedMediaService.changedVideoID)")
        _ = await waitScreen("YouTube mudou", seconds: 10) { if case .linkFailed = $0 { true } else { false } }
        await shot("7-youtube-mudou")

        // 5. Downloads como a imagem 5: o vídeo em 64%, uma música pronta, outra em 40%.
        await control.setHold(SimulatedMediaService.bikeVideoID, 0.64)
        await control.setHold(tracks[1].id, 0.40)
        for track in tracks.dropFirst(2) { await control.setHold(track.id, 0) }
        guard await openPreview(SimulatedMediaService.bikeVideoID) != nil else { return }
        model.mediaKind = .video
        model.selectedQuality = .p1080
        guard let bikeID = model.startDownload() else { return fail("o vídeo não entrou na fila") }
        model.submit("https://www.youtube.com/playlist?list=\(SimulatedMediaService.playlistID)")
        guard await waitScreen("playlist de novo", seconds: 10, { if case .playlist = $0 { true } else { false } }) else { return }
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
        await shot("5-downloads")
        await shotHighContrast("5-downloads-aumentar-contraste")
        model.toggleExpanded(groupID)
        await shot("5-downloads-grupo-expandido")
        model.toggleExpanded(groupID)
        model.pause(bikeID)
        _ = await waitQueue("vídeo pausado", id: bikeID, seconds: 10) { if case .paused = $0 { true } else { false } }
        await shot("5-download-pausado")
        model.resume(bikeID)
        // Sem vaga, ele volta para a fila: basta não estar mais pausado.
        _ = await waitQueue("vídeo de volta", id: bikeID, seconds: 10) { if case .paused = $0 { false } else { true } }

        // Espaço com downloads em andamento: 1440p (≈ 834 MB) caberia nos 900 MB livres, mas o
        // vídeo em 64% ainda vai gravar ≈ 136 MB no mesmo disco.
        guard let again = await openPreview(SimulatedMediaService.bikeVideoID) else { return }
        model.mediaKind = .video
        model.selectedQuality = .p1440
        log("espaço com downloads", ["aviso": model.spaceWarning(for: again).map { "\($0.title): \($0.detail)" } ?? "nenhum",
                                     "reservado": model.reservedBytes(onDiskOf: model.videoFolder)])
        await shot("2-previa-espaco-com-downloads-em-andamento")

        // Item com falha.
        await control.fail(tracks[2].id, with: .noInternet)
        await control.setHold(tracks[3].id, 0.24)
        await control.setHold(tracks[1].id, nil)
        _ = await waitQueue("segunda pronta", id: ids[1], seconds: 10) { if case .completed = $0 { true } else { false } }
        _ = await waitUntil("terceira falhar", seconds: 10) {
            self.model.downloads.first { $0.id == ids[2] }.map { if case .failed = $0.state { true } else { false } } ?? false
        }
        _ = await waitQueue("quarta em 24%", id: ids[3], seconds: 10) { if case .running(let p) = $0 { p.percent == 24 } else { false } }
        model.showDownloads()
        await shot("5-downloads-item-com-falha")
        model.cancelGroup(groupID)
        model.cancel(bikeID)
        _ = await waitUntil("fila parada", seconds: 10) { !self.model.hasActiveDownloads }

        // Textos longos: prévia e downloads.
        let longCases: [(String, String)] = [
            (SimulatedMediaService.longTitleVideoID, "titulo-enorme-sem-canal-3-horas"),
            (SimulatedMediaService.noSpacesVideoID, "titulo-sem-espacos"),
            (SimulatedMediaService.emojiArabicVideoID, "emoji-e-arabe"),
        ]
        var longIDs: [UUID] = []
        for (index, (videoID, name)) in longCases.enumerated() {
            guard await openPreview(videoID) != nil else { return }
            model.mediaKind = .video
            model.selectedQuality = .p1080
            await shot("textos-longos-previa-\(name)")
            if videoID == SimulatedMediaService.emojiArabicVideoID {
                model.mediaKind = .music
                await shot("textos-longos-musica-\(name)")
                model.mediaKind = .video
            }
            await control.setHold(videoID, [0.32, 0.56, 0.08][index])
            if let id = model.startDownload() { longIDs.append(id) }
        }
        // Os dois primeiros param em 32% e 56%; o terceiro espera vaga.
        for (index, id) in longIDs.prefix(2).enumerated() {
            let target = [32, 56][index]
            _ = await waitQueue("texto longo \(index)", id: id, seconds: 10) { if case .running(let p) = $0 { p.percent == target } else { false } }
        }
        model.showDownloads()
        try? await Task.sleep(for: .milliseconds(300))
        await shot("textos-longos-downloads")
        for id in longIDs { model.cancel(id) }
        _ = await waitUntil("fila parada", seconds: 10) { !self.model.hasActiveDownloads }

        // 6. Baixados, com textos longos e um arquivo ausente.
        let library = libraryRecords(images: images, destination: destination)
        await model.debugSetLibrary(library.standard)
        model.showLibrary()
        await waitBaixados()
        await shot("6-baixados")
        model.debugHoveredRecordID = library.standard[3].id
        await shot("6-baixados-linha-com-mouse")
        model.debugHoveredRecordID = nil
        await shotHighContrast("6-baixados-aumentar-contraste")
        try? FileManager.default.removeItem(atPath: library.standard[1].filePath)
        model.refreshLibraryAvailability()
        _ = await waitUntil("arquivo ausente", seconds: 5) { self.model.missingRecordIDs.count == 1 }
        await shot("6-baixados-arquivo-ausente")
        FileManager.default.createFile(atPath: library.standard[1].filePath, contents: Data("simulado".utf8))
        await model.debugSetLibrary(library.long + library.standard)
        await waitBaixados()
        await shot("textos-longos-baixados")

        // 8 e 9. Ajustes, Sobre e uma licença.
        await model.tools.refreshStatus()
        await captureSettings("8-ajustes")
        shots.append("8-ajustes")
        await captureView("9-sobre", AnyView(AboutScreen {}), chrome: false)
        shots.append("9-sobre")
        let components = AboutText.components(versions: AboutText.bundledVersions)
        if let ffmpeg = components.first(where: { $0.name.hasPrefix("ffmpeg") })?.licenses.first {
            await captureView("9-sobre-licenca-ffmpeg", AnyView(AboutScreen(license: ffmpeg) {}), chrome: false)
            shots.append("9-sobre-licenca-ffmpeg")
        }

        // Troca de aparência com a janela aberta: nenhum resto da anterior.
        await checkLiveAppearance()

        contactSheets(shots)
        log("capturas", ["total": shots.count])
    }

    // MARK: - Baixados

    private func libraryRecords(images: URL, destination: URL) -> (standard: [DownloadRecord], long: [DownloadRecord]) {
        let fm = FileManager.default
        let thumbnails = model.debugPaths.thumbnails
        try? fm.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
        func make(_ title: String, _ kind: DownloadRecord.Kind, _ seconds: Double, _ bytes: Int64, _ image: String,
                  channel: String? = "Pedal Cerrado", artist: String? = nil, age: Double) -> DownloadRecord {
            let ext = kind == .music ? "m4a" : "mp4"
            let safe = String(title.prefix(80)).replacingOccurrences(of: "/", with: "-")
            let file = destination.appending(path: "\(artist.map { "\($0) - " } ?? "")\(safe).\(ext)")
            if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: Data("simulado".utf8)) }
            let thumb = thumbnails.appending(path: "\(image).png")
            if !fm.fileExists(atPath: thumb.path) { try? fm.copyItem(at: images.appending(path: "\(image).png"), to: thumb) }
            return DownloadRecord(
                id: UUID(), kind: kind, title: title, channel: channel, duration: seconds, byteCount: bytes,
                filePath: file.path, completedAt: Date(timeIntervalSince1970: 1_797_000_000 - age),
                thumbnailPath: thumb.path, videoID: "sErRaCanas1", formatLabel: kind == .music ? "M4A" : "1080p",
                artist: artist, sourceURL: "https://www.youtube.com/watch?v=sErRaCanas1"
            )
        }
        // Como em `6-baixados`.
        let standard = [
            make("Serra da Canastra de bicicleta", .video, 758, 379_000_000, "canastra", age: 0),
            make("Pão de fermentação natural", .video, 1264, 632_000_000, "pao", age: 10),
            make("Maré Mansa", .music, 252, 4_000_000, "mare-mansa", channel: "Estúdio Varanda", artist: "Lia Moreno", age: 100),
            make("Quintal", .music, 218, 3_500_000, "quintal", channel: "Estúdio Varanda", artist: "Trio Cajueiro", age: 101),
            make("Céu de Barro", .music, 306, 4_900_000, "ceu-de-barro", channel: "Estúdio Varanda", artist: "Dito Amaral", age: 102),
            make("Linha do Trem", .music, 201, 3_200_000, "linha-do-trem", channel: "Estúdio Varanda", artist: "Os Vizinhos do 12", age: 103),
            make("Café das Seis", .music, 174, 2_800_000, "cafe-das-seis", channel: "Estúdio Varanda", artist: "Bia Fontes", age: 104),
            make("Vento Sul", .music, 287, 4_600_000, "vento-sul", channel: "Estúdio Varanda", artist: "Duo Restinga", age: 105),
        ]
        let long = [
            make(SimulatedMediaService.longTitle, .video, 13_327, 1_730_000_000, "entrevista", channel: nil, age: -30),
            make(SimulatedMediaService.noSpacesTitle, .video, 600, 52_740_000, "bastidores", channel: "Oficina", age: -20),
            make(SimulatedMediaService.emojiArabicTitle, .music, 300, 4_800_000, "vento-sul", channel: "قناة الصحراء",
                 artist: "فرقة الواحة الموسيقية الكبرى للتراث", age: -10),
        ]
        return (standard, long)
    }

    private func waitBaixados() async {
        try? await Task.sleep(for: .milliseconds(200))
        _ = await waitUntil("miniaturas de Baixados", seconds: 5) { self.model.thumbnails.localImages.count > 0 }
        try? await Task.sleep(for: .milliseconds(400))
    }

    // MARK: - Capturas especiais

    /// A janela inteira com "Aumentar contraste": as cores de alto contraste dos tokens e o
    /// `colorSchemeContrast` aumentado, como o sistema faria com o ajuste ligado.
    func captureRoot(_ name: String, appearances: [(String, NSAppearance.Name)], increasedContrast: Bool) async {
        guard let folder = options.captureDirectory else { return }
        ColorToken.debugIncreasedContrast = increasedContrast
        defer { ColorToken.debugIncreasedContrast = false }
        for (suffix, appearance) in appearances {
            await WindowSnapshot.capture(
                content: AnyView(RootView(model: model).environment(\._colorSchemeContrast, increasedContrast ? .increased : .standard)),
                size: NSSize(width: Metrics.windowWidth, height: 384),
                to: folder.appending(path: "\(name)-\(suffix).png"),
                includeChrome: true, appearance: NSAppearance(named: appearance), fast: true,
                writesDiagnostics: false
            )
        }
    }

    /// Com o anel de foco: a janela de captura vira a principal do app (sem ativar o app) e o
    /// foco anda `tabs` vezes, como o Tab.
    func captureFocused(_ name: String, tabs: Int) async {
        guard let folder = options.captureDirectory else { return }
        KeyboardFocus.shared.forcesVisible = true
        PreviewScreen.debugFocusesQualities = true
        defer {
            KeyboardFocus.shared.forcesVisible = false
            PreviewScreen.debugFocusesQualities = false
        }
        for (suffix, appearance) in [("claro", NSAppearance.Name.aqua), ("escuro", .darkAqua)] {
            await WindowSnapshot.capture(
                content: AnyView(RootView(model: model)),
                size: NSSize(width: Metrics.windowWidth, height: 384),
                to: folder.appending(path: "\(name)-\(suffix).png"),
                includeChrome: true, appearance: NSAppearance(named: appearance), fast: true,
                writesDiagnostics: false,
                prepare: { window in
                    window.makeKey()
                    // Tab de verdade, entregue só a esta janela (o foco do SwiftUI anda por keyDown).
                    for _ in 0..<tabs {
                        for type in [NSEvent.EventType.keyDown, .keyUp] {
                            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                                            windowNumber: window.windowNumber, context: nil, characters: "\t",
                                                            charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48) {
                                window.sendEvent(event)
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(80))
                    }
                    let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
                    self.log("foco", ["aparencia": suffix, "responder": responder])
                }
            )
        }
    }

    // MARK: - Aparência ao vivo

    /// Com a janela real aberta (abra com `-DownlyAppearance escuro`): escuro como abriu → claro
    /// → escuro → claro. Cada modo, depois da troca, tem de sair pixel a pixel igual ao mesmo modo
    /// antes dela: nenhum resto da aparência anterior. As cores dos tokens são conferidas nas
    /// capturas, que desenham em sRGB; a janela real passa pelo compositor e sai um pouco mais
    /// clara no escuro (#25263C no lugar de #1C1C2E, igual abrindo já no escuro).
    func checkLiveAppearance() async {
        guard let window = NSApp.windows.first(where: { !($0 is ScaledCaptureWindow) && $0.contentView != nil && $0.title == "Downly" }),
              let view = window.contentView
        else { return fail("janela principal não encontrada") }
        let original = NSApp.appearance
        defer { NSApp.appearance = original }
        let openedDark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        func render() -> NSBitmapImageRep? {
            view.needsDisplay = true
            view.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep
        }
        guard let first = render() else { return fail("não deu para desenhar a janela") }
        var reference: [Bool: NSBitmapImageRep] = [openedDark: first]
        var results: [[String: Any]] = []
        for dark in [!openedDark, openedDark, !openedDark] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try? await Task.sleep(for: .milliseconds(500))
            guard let rep = render() else { continue }
            let label = dark ? "escuro" : "claro"
            if let before = reference[dark] {
                let different = Self.differentPixels(before, rep)
                results.append(["modo": label, "pixelsDiferentes": different, "pixels": rep.pixelsWide * rep.pixelsHigh])
                if different > 0 { fail("troca de aparência: \(different) pixels do \(label) mudaram depois da troca") }
            } else {
                reference[dark] = rep
            }
        }
        log("troca de aparência ao vivo", ["abriuNoEscuro": openedDark, "comparacoes": results])
    }

    /// Pixels com diferença maior que 2 em algum canal.
    private static func differentPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh, a.bitsPerPixel == b.bitsPerPixel,
              let pa = a.bitmapData, let pb = b.bitmapData
        else { return Int.max }
        let bytes = a.bitsPerPixel / 8
        var count = 0
        for y in 0..<a.pixelsHigh {
            let rowA = pa + y * a.bytesPerRow
            let rowB = pb + y * b.bytesPerRow
            for x in 0..<a.pixelsWide {
                for c in 0..<min(bytes, 3) where abs(Int(rowA[x * bytes + c]) - Int(rowB[x * bytes + c])) > 2 {
                    count += 1
                    break
                }
            }
        }
        return count
    }

    // MARK: - Folha de contato

    /// Uma folha por modo, com todas as capturas em ordem e o nome de cada uma embaixo.
    func contactSheets(_ names: [String]) {
        guard let folder = options.captureDirectory else { return }
        for (mode, background, ink) in [("claro", NSColor(white: 0.93, alpha: 1), NSColor(white: 0.15, alpha: 1)),
                                        ("escuro", NSColor(white: 0.08, alpha: 1), NSColor(white: 0.9, alpha: 1))] {
            let images = names.compactMap { name -> (String, NSBitmapImageRep)? in
                let url = folder.appending(path: "\(name)-\(mode).png")
                guard let data = try? Data(contentsOf: url), let rep = NSBitmapImageRep(data: data) else { return nil }
                return (name, rep)
            }
            guard !images.isEmpty else { continue }
            let columns = 5
            let cell: CGFloat = 560
            let gap: CGFloat = 32
            let label: CGFloat = 40
            let rows = stride(from: 0, to: images.count, by: columns).map { Array(images[$0..<min($0 + columns, images.count)]) }
            let heights = rows.map { row in
                row.map { cell * CGFloat($0.1.pixelsHigh) / CGFloat($0.1.pixelsWide) }.max() ?? 0
            }
            let width = gap + CGFloat(columns) * (cell + gap)
            let height = gap + heights.reduce(0) { $0 + $1 + label + gap }
            guard let sheet = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            )?.retagging(with: .sRGB) else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
            background.setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: ink]
            var top: CGFloat = gap
            for (rowIndex, row) in rows.enumerated() {
                for (column, item) in row.enumerated() {
                    let imageHeight = cell * CGFloat(item.1.pixelsHigh) / CGFloat(item.1.pixelsWide)
                    let x = gap + CGFloat(column) * (cell + gap)
                    // O AppKit desenha de baixo para cima.
                    let rect = NSRect(x: x, y: height - top - imageHeight, width: cell, height: imageHeight)
                    item.1.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                    NSString(string: item.0).draw(at: NSPoint(x: x, y: height - top - heights[rowIndex] - 28), withAttributes: attributes)
                }
                top += heights[rowIndex] + label + gap
            }
            NSGraphicsContext.restoreGraphicsState()
            if let data = sheet.representation(using: .png, properties: [:]) {
                try? data.write(to: folder.appending(path: "folha-de-contato-\(mode).png"))
            }
        }
    }
}
#endif
