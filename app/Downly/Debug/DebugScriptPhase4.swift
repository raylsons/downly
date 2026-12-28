#if DEBUG
import AppKit
import DownlyCore
import SwiftUI

/// Roteiro `baixados` (com `-DownlySimulated <design/exemplos>`, `-DownlySupportDirectory`,
/// `-DownlyDestination` e, para o aviso de espaço, `-DownlyFreeSpace`): as telas da fase 4.
///
/// Baixados usa os dados fictícios do protótipo (os mesmos de `6-baixados`), com arquivos
/// pequenos de verdade na pasta de destino; as capturas saem com `-simulado` no nome. Os Ajustes
/// mostram as ferramentas reais do app e a atualização do yt-dlp é real (consulta o GitHub
/// oficial e instala na pasta de suporte deste roteiro), por isso essas capturas não levam
/// `-simulado`.
extension DebugScript {
    func library() async {
        guard let images = options.simulatedImages else { return fail("falta -DownlySimulated <pasta de imagens>") }
        guard let destination = options.destination else { return fail("falta -DownlyDestination <pasta>") }
        let thumbnails = model.debugPaths.thumbnails
        let fm = FileManager.default
        try? fm.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)

        func makeRecord(_ title: String, kind: DownloadRecord.Kind, seconds: Double, bytes: Int64, image: String,
                        artist: String? = nil, age: Double) -> DownloadRecord {
            let id = UUID()
            let ext = kind == .music ? "m4a" : "mp4"
            let file = destination.appending(path: "\(artist.map { "\($0) - " } ?? "")\(title).\(ext)")
            if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: Data("simulado".utf8)) }
            let thumb = thumbnails.appending(path: "\(image).png")
            if !fm.fileExists(atPath: thumb.path) { try? fm.copyItem(at: images.appending(path: "\(image).png"), to: thumb) }
            return DownloadRecord(
                id: id, kind: kind, title: title, channel: kind == .music ? "Estúdio Varanda" : "Pedal Cerrado",
                duration: seconds, byteCount: bytes, filePath: file.path,
                completedAt: Date(timeIntervalSince1970: 1_797_000_000 - age), thumbnailPath: thumb.path,
                videoID: "sErRaCanas1", formatLabel: kind == .music ? "M4A" : "1080p", artist: artist,
                sourceURL: "https://www.youtube.com/watch?v=sErRaCanas1"
            )
        }

        // Como em `6-baixados`.
        let videos = [
            makeRecord("Serra da Canastra de bicicleta", kind: .video, seconds: 758, bytes: 379_000_000, image: "canastra", age: 0),
            makeRecord("Pão de fermentação natural", kind: .video, seconds: 1264, bytes: 632_000_000, image: "pao", age: 10),
        ]
        let songs: [(String, String, Double, Int64, String)] = [
            ("Maré Mansa", "Lia Moreno", 252, 4_000_000, "mare-mansa"),
            ("Quintal", "Trio Cajueiro", 218, 3_500_000, "quintal"),
            ("Céu de Barro", "Dito Amaral", 306, 4_900_000, "ceu-de-barro"),
            ("Linha do Trem", "Os Vizinhos do 12", 201, 3_200_000, "linha-do-trem"),
            ("Café das Seis", "Bia Fontes", 174, 2_800_000, "cafe-das-seis"),
            ("Vento Sul", "Duo Restinga", 287, 4_600_000, "vento-sul"),
        ]
        let music = songs.enumerated().map { index, song in
            makeRecord(song.0, kind: .music, seconds: song.2, bytes: song.3, image: song.4, artist: song.1, age: 100 + Double(index))
        }

        // Baixados como a imagem 6.
        await model.debugSetLibrary(videos + music)
        model.showLibrary()
        await waitLibraryThumbnails()
        log("baixados", ["videos": model.libraryPresentation.videos?.summary ?? "-",
                         "musicas": model.libraryPresentation.music?.summary ?? "-", "tela": "\(model.screen)"])
        await capture("baixados-simulado")

        // Linha "Quintal" com o mouse em cima.
        model.debugHoveredRecordID = music[1].id
        await capture("baixados-linha-com-mouse-simulado")
        model.debugHoveredRecordID = videos[0].id
        await capture("baixados-video-com-mouse-simulado")
        model.debugHoveredRecordID = nil

        // Arquivos apagados fora do app (um vídeo e uma música).
        try? fm.removeItem(atPath: videos[1].filePath)
        try? fm.removeItem(atPath: music[2].filePath)
        model.refreshLibraryAvailability()
        _ = await waitUntil("arquivos ausentes", seconds: 5) { self.model.missingRecordIDs.count == 2 }
        log("ausentes", ["ids": model.missingRecordIDs.count, "resumo": model.libraryPresentation.videos?.summary ?? "-"])
        await capture("baixados-arquivo-ausente-simulado")

        // Os arquivos voltam antes das próximas capturas.
        for path in [videos[1].filePath, music[2].filePath] {
            fm.createFile(atPath: path, contents: Data("simulado".utf8))
        }
        model.refreshLibraryAvailability()
        _ = await waitUntil("arquivos de volta", seconds: 5) { self.model.missingRecordIDs.isEmpty }

        // Só vídeos, só músicas.
        await model.debugSetLibrary(videos)
        await waitLibraryThumbnails()
        await capture("baixados-so-videos-simulado")
        await model.debugSetLibrary(music)
        await waitLibraryThumbnails()
        await capture("baixados-so-musicas-simulado")

        // Muitos itens: 240 vídeos e 1.600 músicas, com as seções recolhidas e depois abertas.
        let imageNames = ["canastra", "pao", "mare-mansa", "quintal", "ceu-de-barro", "linha-do-trem", "cafe-das-seis",
                          "vento-sul", "entrevista", "bastidores"]
        var many: [DownloadRecord] = []
        for index in 0..<240 {
            many.append(makeRecord("Vídeo \(index + 1) da temporada", kind: .video, seconds: 300 + Double(index),
                                   bytes: 120_000_000 + Int64(index) * 1_000_000, image: imageNames[index % imageNames.count],
                                   age: 1000 + Double(index)))
        }
        for index in 0..<1600 {
            let song = songs[index % songs.count]
            many.append(makeRecord("\(song.0) \(index + 1)", kind: .music, seconds: song.2, bytes: song.3,
                                   image: song.4, artist: song.1, age: 5000 + Double(index)))
        }
        let clock = ContinuousClock()
        var started = clock.now
        await model.debugSetLibrary(many)
        await waitLibraryThumbnails()
        log("muitos itens", ["itens": many.count, "ms": milliseconds(clock.now - started),
                             "videos": model.libraryPresentation.videos?.summary ?? "-",
                             "musicas": model.libraryPresentation.music?.summary ?? "-"])
        await capture("baixados-muitos-itens-simulado")
        started = clock.now
        model.toggleLibrarySection(.music)
        try? await Task.sleep(for: .milliseconds(300))
        log("abrir 1.600 músicas", ["ms": milliseconds(clock.now - started)])
        await capture("baixados-muitos-itens-aberto-simulado")
        model.toggleLibrarySection(.music)

        // Baixados com um download andando e com a prévia guardada.
        await model.debugSetLibrary(videos + music)
        let control = SimulationControl.shared
        await control.setHold(SimulatedMediaService.bikeVideoID, 0.4)
        model.submit("https://www.youtube.com/watch?v=\(SimulatedMediaService.bikeVideoID)")
        guard await waitScreen("prévia do vídeo", seconds: 10, { if case .preview = $0 { true } else { false } }),
              case .preview(let bike) = model.screen
        else { return }
        await waitLargeThumbnail(bike.thumbnailURL)

        // Espaço insuficiente (com -DownlyFreeSpace): 379 MB num disco com menos livre.
        model.mediaKind = .video
        model.selectedQuality = .p1080
        log("espaço", ["aviso": model.spaceWarning(for: bike).map { "\($0.title): \($0.detail)" } ?? "nenhum"])
        await capture("espaco-insuficiente-simulado")

        guard let bikeID = model.startDownload() else { return fail("o vídeo não entrou na fila") }
        _ = await waitQueue("vídeo em 40%", id: bikeID, seconds: 10) { if case .running(let p) = $0 { p.percent == 40 } else { false } }
        model.submit("https://www.youtube.com/watch?v=\(SimulatedMediaService.musicVideoID)")
        guard await waitScreen("prévia da música", seconds: 10, { if case .preview = $0 { true } else { false } }),
              case .preview(let song) = model.screen
        else { return }
        model.mediaKind = .music
        await waitLargeThumbnail(song.thumbnailURL)
        model.thumbnails.loadSmall(song.thumbnailURL)
        model.showLibrary()
        await waitLibraryThumbnails()
        await capture("baixados-com-download-e-previa-simulado")
        model.returnToPreview()
        log("voltar à prévia", ["tela": "\(model.screen)".prefix(40).description])
        model.cancel(bikeID)
        await control.setHold(SimulatedMediaService.bikeVideoID, nil)
        _ = await waitUntil("fila parada", seconds: 10) { !self.model.hasActiveDownloads }

        // "O YouTube mudou": a atualização fica na própria tela de erro.
        model.submit("https://www.youtube.com/watch?v=\(SimulatedMediaService.changedVideoID)")
        _ = await waitScreen("erro do YouTube", seconds: 10) { if case .linkFailed = $0 { true } else { false } }
        await capture("youtube-mudou-simulado")

        // Ajustes com as ferramentas reais.
        await model.tools.refreshStatus()
        log("ferramentas", ["linhas": model.tools.rows.map { "\($0.name) \($0.version ?? "-") \($0.detail)" }])
        await captureSettings("ajustes")

        // Atualização real do yt-dlp (GitHub oficial), instalada na pasta de suporte do roteiro.
        model.tools.checkForUpdate()
        let finished = await waitUntil("atualização terminar", seconds: 240) { !self.model.tools.update.isRunning }
        log("atualização", ["estado": "\(model.tools.update)", "terminou": finished])
        if finished {
            _ = await waitUntil("estado novo das ferramentas", seconds: 60) { !self.model.tools.isCheckingStatus }
            await captureSettings("ajustes-atualizacao-concluida")
            log("ferramentas depois", ["linhas": model.tools.rows.map { "\($0.name) \($0.version ?? "-") \($0.detail)" }])
        }
        // A resposta do GitHub chega em menos de um segundo e "já atual" não passa pelas outras
        // etapas: os estados abaixo são fixados à mão, com os textos que o app usa.
        model.tools.debugShow(.running(ToolsModel.text(for: .downloading(version: "2026.12.20"))))
        await captureSettings("ajustes-atualizacao-em-curso-simulado")
        model.tools.debugShow(.finished(ToolsModel.text(for: .updated(from: "2026.12.12", to: "2026.12.20"))))
        await captureSettings("ajustes-atualizacao-instalada-simulado")
        let failure = ToolsModel.failure(.noInternet)
        model.tools.debugShow(.failed(title: failure.title, hint: failure.hint, technicalDetail: "URLError -1009"))
        await captureSettings("ajustes-atualizacao-falhou-simulado")
        model.tools.debugShow(.idle)
        await model.debugSetLibrary(videos + music)
        await captureView("sobre-e-licencas", AnyView(AboutScreen {}), chrome: false)
    }

    private func milliseconds(_ duration: Duration) -> Int {
        Int(Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15)
    }

    private func waitLibraryThumbnails() async {
        try? await Task.sleep(for: .milliseconds(200))
        _ = await waitUntil("miniaturas de Baixados", seconds: 5) { self.model.thumbnails.localImages.count > 0 }
        try? await Task.sleep(for: .milliseconds(400))
    }

    func captureSettings(_ name: String) async {
        await captureView(name, AnyView(SettingsScreen(model: model)), chrome: true, title: "Ajustes")
    }

    func captureView(_ name: String, _ content: AnyView, chrome: Bool, title: String? = nil) async {
        guard let folder = options.captureDirectory else { return }
        for (suffix, appearance) in [("claro", NSAppearance.Name.aqua), ("escuro", .darkAqua)] {
            await WindowSnapshot.capture(
                content: content, size: NSSize(width: SettingsScreen.width, height: 600),
                to: folder.appending(path: "\(name)-\(suffix).png"),
                includeChrome: chrome, appearance: NSAppearance(named: appearance), fast: true,
                writesDiagnostics: false, windowTitle: title
            )
        }
    }
}
#endif
