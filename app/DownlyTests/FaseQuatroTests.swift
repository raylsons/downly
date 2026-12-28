import AppKit
import Foundation
import Testing
@testable import Downly
@testable import DownlyCore

// MARK: - Apoio

extension Harness {
    /// Baixa um vídeo pelo núcleo falso até o fim e espera o registro ser gravado.
    @discardableResult
    func downloadVideo(_ id: String = "aqz-KE-bpKQ") async throws -> UUID {
        _ = try await openPreview(id)
        let download = try #require(model.startDownload())
        #expect(await eventually { state(of: download)?.isCompleted == true })
        for task in model.pendingRecordTasks { await task.value }
        return download
    }

    var libraryFile: URL { paths.library }

    /// Arquivo de verdade no destino, para o registro apontar.
    func makeFile(_ name: String, bytes: Int = 16) throws -> URL {
        let url = destination.appending(path: name)
        try Data(repeating: 0x2A, count: bytes).write(to: url)
        return url
    }
}

/// Registro de exemplo.
func sampleRecord(
    _ title: String, kind: DownloadRecord.Kind = .video, bytes: Int64 = 379_000_000, path: String,
    completedAt: Date = Date(timeIntervalSince1970: 1_797_000_000), videoID: String? = "aqz-KE-bpKQ",
    thumbnailPath: String? = nil, artist: String? = nil
) -> DownloadRecord {
    DownloadRecord(
        id: UUID(), kind: kind, title: title, channel: "Canal", duration: 758, byteCount: bytes, filePath: path,
        completedAt: completedAt, thumbnailPath: thumbnailPath, videoID: videoID,
        formatLabel: kind == .music ? "M4A" : "1080p", artist: artist
    )
}

func writeLibrary(_ records: [DownloadRecord], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    struct Envelope: Encodable { let versao: Int; let itens: [DownloadRecord] }
    try encoder.encode(Envelope(versao: 2, itens: records)).write(to: url)
}

// MARK: - Baixados

@Suite("Fase 4: Baixados")
@MainActor
struct LibraryTests {
    @Test("Guardado entre aberturas: ao reabrir sem nada em andamento, o app abre em Baixados")
    func persistsAndOpensLibrary() async throws {
        let first = await Harness()
        try await first.downloadVideo()
        #expect(first.model.libraryRecords.count == 1)
        let record = try #require(first.model.libraryRecords.first)
        #expect(record.sourceURL == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
        #expect(record.originalLink?.absoluteString == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")

        let reopened = await Harness(sharing: first)
        #expect(reopened.model.screen == .library)
        #expect(reopened.model.libraryRecords.map(\.id) == [record.id])
        let raw = try String(contentsOf: reopened.libraryFile, encoding: .utf8)
        #expect(raw.contains("\"versao\" : 2"))
    }

    @Test("Sem nada baixado, o app abre em colar link; com download em andamento, nos downloads")
    func homeScreen() async throws {
        let empty = await Harness()
        #expect(empty.model.screen == .start)
        #expect(empty.model.homeScreen == .start)

        let h = await Harness()
        try await h.downloadVideo()
        _ = try await h.openPreview("bbbbbbbbbbb")
        h.model.clearLink()
        // O download concluído ainda está na lista de downloads.
        #expect(h.model.screen == .downloads)
        h.model.downloadAnother()
        #expect(h.model.screen == .start)
        _ = try await h.openPreview("bbbbbbbbbbb")
        h.model.clearLink()
        #expect(h.model.screen == .library)
    }

    @Test("Migração: o registro das fases 2 e 3 (lista solta) abre igual e vira versão 2 na próxima mudança")
    func migratesVersion1() async throws {
        let h = await Harness(startsModel: false)
        let keep = try h.makeFile("Caminandes 2.mp4")
        let phase3 = """
        [
          {
            "byteCount" : 55000000,
            "channel" : "Blender Studio",
            "completedAt" : "2026-12-15T20:10:00Z",
            "duration" : 146,
            "filePath" : "\(keep.path)",
            "formatLabel" : "1080p",
            "id" : "6B1F3A52-1111-4C3A-9D7B-1E2F3A4B5C6D",
            "kind" : "video",
            "thumbnailPath" : null,
            "title" : "Caminandes 2: Gran Dillama",
            "videoID" : "Z4C82eyhwgU"
          },
          {
            "album" : "25 Years",
            "artist" : "Kevin MacLeod",
            "byteCount" : 2025774,
            "completedAt" : "2026-12-15T20:12:00Z",
            "filePath" : "/caminho/que/nao/existe.m4a",
            "formatLabel" : "M4A",
            "id" : "6B1F3A52-2222-4C3A-9D7B-1E2F3A4B5C6D",
            "kind" : "music",
            "title" : "Monkeys Spinning Monkeys",
            "videoID" : "MdzF0rFOC9Y"
          }
        ]
        """
        try FileManager.default.createDirectory(at: h.paths.libraryFolder, withIntermediateDirectories: true)
        try Data(phase3.utf8).write(to: h.libraryFile)

        let report = await h.model.library.loadReport()
        #expect(report.migratedFromVersion1)
        #expect(report.backup == nil)
        await h.model.library.invalidate()
        await h.model.start()
        #expect(h.model.screen == .library)
        #expect(h.model.libraryRecords.count == 2)
        let video = try #require(h.model.libraryRecords.first { $0.kind == .video })
        #expect(video.sourceURL == nil)
        #expect(video.originalLink?.absoluteString == "https://www.youtube.com/watch?v=Z4C82eyhwgU")
        let song = try #require(h.model.libraryRecords.first { $0.kind == .music })
        #expect(song.artist == "Kevin MacLeod")

        h.model.removeRecords([song.id])
        for task in h.model.pendingRecordTasks { await task.value }
        let data = try Data(contentsOf: h.libraryFile)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["versao"] as? Int == 2)
        #expect((json["itens"] as? [[String: Any]])?.count == 1)
        #expect(FileManager.default.fileExists(atPath: keep.path))
    }

    @Test("Arquivo movido ou apagado: o item mostra isso, não abre e sai da lista sem erro")
    func missingFile() async throws {
        let h = await Harness(startsModel: false)
        let present = try h.makeFile("Serra.mp4")
        let gone = try h.makeFile("Pão.mp4")
        let presentRecord = sampleRecord("Serra da Canastra de bicicleta", bytes: 379_000_000, path: present.path)
        let goneRecord = sampleRecord("Pão de fermentação natural", bytes: 632_000_000, path: gone.path,
                                      completedAt: Date(timeIntervalSince1970: 1_797_100_000))
        try writeLibrary([presentRecord, goneRecord], to: h.libraryFile)
        try FileManager.default.removeItem(at: gone)
        await h.model.start()
        #expect(await eventually { h.model.missingRecordIDs == [goneRecord.id] })
        #expect(h.model.isMissing(goneRecord))

        // Não abre e não mostra no Finder; nada de erro genérico.
        #expect(!h.model.openRecord(goneRecord.id))
        h.model.revealRecord(goneRecord.id)
        #expect(h.revealed.opened.isEmpty)
        #expect(h.revealed.urls.isEmpty)
        #expect(LibraryPresentation.missingDetail(goneRecord).contains("movido ou apagado"))
        // O tamanho da seção só conta o que está no disco; a quantidade conta os dois.
        let section = try #require(h.model.libraryPresentation.videos)
        #expect(section.summary == "2 vídeos · 379 MB")
        // O mais novo primeiro.
        #expect(section.records.first?.id == goneRecord.id)

        #expect(h.model.openRecord(presentRecord.id))
        #expect(h.revealed.opened.map(\.path) == [present.path])
        h.model.revealRecord(presentRecord.id)
        #expect(h.revealed.urls.map(\.path) == [present.path])

        // O arquivo volta para o lugar: deixa de aparecer como ausente.
        try Data("de volta".utf8).write(to: gone)
        h.model.refreshLibraryAvailability()
        #expect(await eventually { h.model.missingRecordIDs.isEmpty })
        try FileManager.default.removeItem(at: gone)
        h.model.refreshLibraryAvailability()
        #expect(await eventually { h.model.missingRecordIDs == [goneRecord.id] })

        h.model.removeRecords([goneRecord.id])
        #expect(!h.model.missingRecordIDs.contains(goneRecord.id))
        #expect(h.model.libraryRecords.map(\.id) == [presentRecord.id])
    }

    @Test("Registro ilegível: o app abre, guarda uma cópia idêntica e segue")
    func corruptedLibrary() async throws {
        let h = await Harness(startsModel: false)
        try FileManager.default.createDirectory(at: h.paths.libraryFolder, withIntermediateDirectories: true)
        let garbage = Data("{ \"versao\": 2, \"itens\": [ isto não é JSON".utf8)
        try garbage.write(to: h.libraryFile)
        await h.model.start()
        #expect(h.model.screen == .start)
        #expect(h.model.libraryRecords.isEmpty)
        let backup = try #require(h.model.libraryBackup)
        #expect(try Data(contentsOf: backup) == garbage)
        #expect(backup.lastPathComponent.hasPrefix("registro-ilegivel-"))
        // O registro volta a ser válido (vazio) e o próximo download entra normalmente.
        try await h.downloadVideo()
        #expect(await h.model.library.load().count == 1)
        let backups = try FileManager.default.contentsOfDirectory(atPath: h.paths.libraryFolder.path)
            .filter { $0.hasPrefix("registro-ilegivel-") }
        #expect(backups.count == 1)
    }

    @Test("Registro com um item estragado: os outros ficam, com cópia do original")
    func partiallyCorrupted() async throws {
        let h = await Harness(startsModel: false)
        let file = try h.makeFile("Bom.mp4")
        let good = sampleRecord("Bom", path: file.path)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let goodJSON = String(decoding: try encoder.encode(good), as: UTF8.self)
        let text = "{\"versao\": 2, \"itens\": [\(goodJSON), {\"id\": \"não é uuid\", \"title\": 3}]}"
        try FileManager.default.createDirectory(at: h.paths.libraryFolder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: h.libraryFile)

        let report = await h.model.library.loadReport()
        #expect(report.records.map(\.id) == [good.id])
        #expect(report.unreadableCount == 1)
        let backup = try #require(report.backup)
        #expect(try String(contentsOf: backup, encoding: .utf8) == text)
    }

    @Test("Tirar da lista: só o registro sai; o arquivo fica, a miniatura própria sai")
    func removeKeepsFile() async throws {
        let h = await Harness()
        try await h.downloadVideo()
        let record = try #require(h.model.libraryRecords.first)
        let thumbnail = try #require(record.thumbnailPath)
        #expect(FileManager.default.fileExists(atPath: thumbnail))
        h.model.showLibrary()
        h.model.downloadAnother()
        h.model.showLibrary()
        #expect(h.model.screen == .library)

        h.model.copyOriginalLink(record.id)
        #expect(h.revealed.copied == ["https://www.youtube.com/watch?v=aqz-KE-bpKQ"])

        h.model.removeRecords([record.id])
        for task in h.model.pendingRecordTasks { await task.value }
        #expect(h.model.libraryRecords.isEmpty)
        #expect(await h.model.library.load().isEmpty)
        #expect(FileManager.default.fileExists(atPath: record.filePath))
        #expect(!FileManager.default.fileExists(atPath: thumbnail))
        #expect(h.model.screen == .start)
        #expect(LibraryPresentation.removeTitle.contains("o arquivo fica"))
    }

    @Test("Totais por seção, separador de milhar e seções recolhidas")
    func totals() {
        let videos = [
            sampleRecord("Serra", bytes: 379_000_000, path: "/a"),
            sampleRecord("Pão", bytes: 632_000_000, path: "/b"),
        ]
        // As músicas da imagem 6: somam 23,0 MB (com 23,1 a regra única mostraria "23,1 MB").
        let sizes: [Int64] = [4_000_000, 3_500_000, 4_900_000, 3_200_000, 2_800_000, 4_600_000]
        let songs = sizes.enumerated().map { index, bytes in
            sampleRecord("Faixa \(index)", kind: .music, bytes: bytes, path: "/m\(index)",
                         completedAt: Date(timeIntervalSince1970: 1_797_000_000 + Double(index)), artist: "Artista \(index)")
        }
        let info = LibraryPresentation(records: videos + songs, missing: [])
        #expect(info.videos?.summary == "2 vídeos · 1,01 GB")
        #expect(info.music?.summary == "6 músicas · 23 MB")
        #expect(info.music?.records.first?.title == "Faixa 5")
        #expect(info.collapsesSections)
        #expect(info.toggleText(info.videos!, expanded: false) == nil)
        #expect(LibraryPresentation.videoDetail(videos[0]) == "12:38 · 379 MB")
        #expect(LibraryPresentation.musicSubtitle(songs[0]) == "Artista 0")

        let many = (0..<1597).map { sampleRecord("M\($0)", kind: .music, bytes: 1_000_000, path: "/x\($0)") }
            + (0..<12).map { sampleRecord("V\($0)", bytes: 1_000_000, path: "/v\($0)") }
        let big = LibraryPresentation(records: many, missing: [])
        guard let music = big.music else { Issue.record("sem músicas"); return }
        #expect(music.summary == "1.597 músicas · 1,6 GB")
        #expect(big.visible(music, expanded: false).count == LibraryPresentation.collapsedMusic)
        #expect(big.visible(music, expanded: true).count == 1597)
        #expect(big.toggleText(music, expanded: false) == "Mostrar todas as 1.597 músicas")
        #expect(big.toggleText(big.videos!, expanded: false) == "Mostrar todos os 12 vídeos")
        #expect(big.toggleText(music, expanded: true) == "Mostrar menos")

        // Só uma seção: tudo à vista, sem recolher.
        let onlyMusic = LibraryPresentation(records: Array(many.prefix(40)), missing: [])
        #expect(onlyMusic.videos == nil)
        #expect(!onlyMusic.collapsesSections)
        #expect(onlyMusic.visible(onlyMusic.music!, expanded: false).count == 40)

        #expect(Formatting.bytes(1_011_000_000) == "1,01 GB")
        #expect(Formatting.bytes(2_000_000_000) == "2,0 GB")
        #expect(Formatting.bytes(23_000_000) == "23 MB")
        #expect(Formatting.bytes(12_400_000_000) == "12,4 GB")
    }

    @Test("Ida e volta: a prévia fica guardada ao ir para Baixados ou downloads e volta sem ler de novo")
    func navigation() async throws {
        let h = await Harness()
        try await h.downloadVideo()
        let video = try await h.openPreview("bbbbbbbbbbb")
        let draft = h.model.linkDraft
        let calls = await h.core.previewCalls.count
        h.model.showLibrary()
        #expect(h.model.screen == .library)
        #expect(h.model.parkedTitle == video.title)
        #expect(h.model.linkDraft.isEmpty)
        h.model.showDownloads()
        #expect(h.model.screen == .downloads)
        h.model.returnToPreview()
        #expect(h.model.screen == .preview(video))
        #expect(h.model.linkDraft == draft)
        #expect(h.model.parkedScreen == nil)
        #expect(await h.core.previewCalls.count == calls)

        // Outro link descarta a prévia guardada.
        h.model.showLibrary()
        _ = try await h.openPreview("ccccccccccc")
        h.model.showLibrary()
        #expect(h.model.parkedTitle != nil)
        h.model.submit("https://youtu.be/ddddddddddd")
        #expect(h.model.parkedScreen == nil)
    }
}

// MARK: - Ajustes

@Suite("Fase 4: Ajustes")
@MainActor
struct SettingsTests {
    @Test("Qualidade preferida ausente: a mais próxima abaixo; sem nenhuma abaixo, a menor que houver")
    func preferredQuality() {
        func options(_ qualities: [VideoQuality]) -> [VideoOption] {
            guard case .video(let video) = FakeCore.video("aqz-KE-bpKQ", qualities: qualities) else { return [] }
            return video.videoOptions
        }
        #expect(QualityChoice.preferred(options([.p2160, .p1080, .p720]), preferred: .p1440)?.quality == .p1080)
        #expect(QualityChoice.preferred(options([.p2160, .p1080, .p720]), preferred: .p2160)?.quality == .p2160)
        #expect(QualityChoice.preferred(options([.p1080, .p720]), preferred: .p480)?.quality == .p720)
        #expect(QualityChoice.preferred([], preferred: .p1080) == nil)
    }

    @Test("Qualidade e formato preferidos valem na hora, sem desfazer a escolha da pessoa")
    func appliesImmediately() async throws {
        let h = await Harness()
        h.model.setPreferredVideoQuality(.p720)
        h.model.setPreferredAudioFormat(.mp3)
        _ = try await h.openPreview()
        #expect(h.model.selectedQuality == .p720)
        #expect(h.model.selectedAudioFormat == .mp3)
        // A prévia aberta acompanha a mudança enquanto a pessoa não escolheu outra.
        h.model.setPreferredVideoQuality(.p1440)
        #expect(h.model.selectedQuality == .p1080)
        h.model.setPreferredAudioFormat(.wav)
        #expect(h.model.selectedAudioFormat == .wav)
        h.model.selectedQuality = .p480
        h.model.setPreferredVideoQuality(.p2160)
        #expect(h.model.selectedQuality == .p480)
        // Gravado: outra abertura lê o mesmo.
        let again = Preferences(defaults: h.defaults)
        #expect(again.preferredVideoQuality == .p2160)
        #expect(again.preferredAudioFormat == .wav)
    }

    @Test("Downloads ao mesmo tempo: de 1 a 4, a fila muda na hora")
    func concurrency() async {
        let h = await Harness()
        #expect(await h.model.queue.maxConcurrent == 2)
        h.model.setMaxConcurrentDownloads(1)
        #expect(await eventually { await h.model.queue.maxConcurrent == 1 })
        h.model.setMaxConcurrentDownloads(9)
        #expect(h.model.preferences.maxConcurrentDownloads == 4)
        #expect(await eventually { await h.model.queue.maxConcurrent == 4 })
        h.model.setMaxConcurrentDownloads(0)
        #expect(h.model.preferences.maxConcurrentDownloads == 1)
        #expect(Preferences(defaults: h.defaults).maxConcurrentDownloads == 1)
        // A preferência abre o próximo app já com o limite.
        let reopened = await Harness(sharing: h)
        #expect(await reopened.model.queue.maxConcurrent == 1)
    }

    @Test("Pasta que deixou de existir ou sem permissão: o Ajuste diz e deixa escolher outra")
    func invalidFolder() async throws {
        let h = await Harness(overridesFolders: false)
        let chosen = h.folder.url.appending(path: "Vídeos do curso", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        #expect(h.model.chooseFolder(chosen, for: .video) == nil)
        #expect(h.model.videoFolder.standardizedFileURL.path == chosen.standardizedFileURL.path)
        #expect(h.model.preferences.folderProblem(for: .video) == nil)

        try FileManager.default.removeItem(at: chosen)
        h.model.preferences.recheckFolders()
        #expect(h.model.preferences.folderProblem(for: .video) == .missing)
        #expect(h.model.videoFolder == Preferences.defaultVideoFolder)
        let message = SettingsText.problem(chosen, .missing, kind: .video)
        #expect(message.contains("“Vídeos do curso” não existe mais"))
        #expect(message.contains("até você escolher outra"))

        // Escolher uma pasta que não existe ou sem permissão não é aceito.
        #expect(h.model.chooseFolder(chosen, for: .music) == .missing)
        let locked = h.folder.url.appending(path: "Trancada", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        #expect(h.model.chooseFolder(locked, for: .music) == .notWritable)
        #expect(h.model.preferences.chosenFolder(for: .music) == nil)
        #expect(SettingsText.rejected(locked, .notWritable).contains("não tem permissão"))

        // Outra pasta resolve.
        let fresh = h.folder.url.appending(path: "Nova", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        #expect(h.model.chooseFolder(fresh, for: .video) == nil)
        #expect(h.model.preferences.folderProblem(for: .video) == nil)
    }

    @Test("Estado das ferramentas: o yt-dlp mais novo que funciona; ffmpeg depende do ffprobe")
    func toolRows() {
        let bin = URL(fileURLWithPath: "/x")
        let rows = ToolsModel.rows(from: [
            ToolStatus(name: "yt-dlp", path: bin, version: "2026.12.12", origin: .embedded),
            ToolStatus(name: "yt-dlp", path: bin, version: "2026.12.20", origin: .updated),
            ToolStatus(name: "ffmpeg", path: bin, version: "9.1", origin: .embedded),
            ToolStatus(name: "ffprobe", path: bin, version: nil, origin: .embedded),
            ToolStatus(name: "deno", path: bin, version: "2.9.9", origin: .embedded),
        ])
        #expect(rows.map(\.name) == ["yt-dlp", "ffmpeg", "deno"])
        #expect(rows[0] == ToolsModel.Row(name: "yt-dlp", version: "2026.12.20", detail: "Atualizado pelo Downly", isWorking: true))
        #expect(!rows[1].isWorking)
        #expect(rows[1].detail.contains("ffprobe"))
        #expect(rows[2].isWorking)
        let broken = ToolsModel.rows(from: [ToolStatus(name: "yt-dlp", path: bin, version: nil, origin: .embedded)])
        #expect(broken.first?.isWorking == false)
    }

    @Test("Atualizar o yt-dlp: etapas, resultado e estado novo das ferramentas")
    func updateSucceeds() async {
        let statusCalls = Counter()
        let tools = ToolsModel(
            statusProvider: {
                await statusCalls.increment()
                return [ToolStatus(name: "yt-dlp", path: URL(fileURLWithPath: "/x"), version: "2026.12.20", origin: .updated)]
            },
            updater: { onStage throws(DownlyError) in
                onStage(.checking)
                onStage(.downloading(version: "2026.12.20"))
                try? await Task.sleep(for: .milliseconds(300))
                return .updated(from: "2026.12.12", to: "2026.12.20")
            }
        )
        tools.checkForUpdate()
        #expect(tools.update.isRunning)
        tools.checkForUpdate() // Um segundo clique não começa outra.
        #expect(await eventually { tools.update == .running("Baixando a versão 2026.12.20…") })
        #expect(await eventually { if case .finished = tools.update { true } else { false } })
        #expect(tools.update == .finished("Atualizado para a versão 2026.12.20. Vale a partir do próximo link."))
        #expect(tools.didInstallUpdate)
        #expect(await eventually { tools.rows.first?.version == "2026.12.20" })
        #expect(await statusCalls.value == 1)
    }

    @Test("Já na versão mais nova e falhas em linguagem comum")
    func updateOutcomes() async {
        let current = ToolsModel(statusProvider: { [] }, updater: { _ throws(DownlyError) in .alreadyCurrent(version: "2026.12.12") })
        current.checkForUpdate()
        #expect(await eventually { current.update == .finished("Você já tem a versão mais nova (2026.12.12).") })
        #expect(!current.didInstallUpdate)

        let offline = ToolsModel(statusProvider: { [] }, updater: { _ throws(DownlyError) in throw .noInternet })
        offline.checkForUpdate()
        #expect(await eventually {
            offline.update == .failed(title: "Sem conexão com a internet",
                                      hint: "Confira o Wi-Fi ou o cabo de rede e tente de novo.", technicalDetail: nil)
        })

        let broken = ToolsModel(statusProvider: { [] }, updater: { _ throws(DownlyError) in
            throw .unknown(detail: "SHA-256 do yt-dlp_macos.zip não confere")
        })
        broken.checkForUpdate()
        #expect(await eventually { if case .failed = broken.update { true } else { false } })
        guard case .failed(let title, let hint, let detail) = broken.update else { return }
        #expect(title == "Não deu para atualizar agora")
        #expect(hint.contains("continua funcionando"))
        #expect(detail?.contains("SHA-256") == true)
        for text in [title, hint] { #expect(!text.contains("SHA") && !text.contains("HTTP")) }

        // Depois da falha, dá para tentar de novo.
        broken.checkForUpdate()
        #expect(broken.update.isRunning)
    }

    @Test("A tela de erro \"O YouTube mudou\" oferece a atualização ali mesmo")
    func siteChangedOffersUpdate() async {
        #expect(ErrorMessage.forError(.siteChanged(detail: "nsig")).offersToolUpdate)
        #expect(!ErrorMessage.forError(.noInternet).offersToolUpdate)
        let tools = ToolsModel(statusProvider: { [] }, updater: { _ throws(DownlyError) in .alreadyCurrent(version: "1") })
        let h = await Harness(tools: tools)
        #expect(h.model.tools === tools)
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

// MARK: - Correções da fase 3

@Suite("Fase 4: correções da revisão da fase 3")
@MainActor
struct PhaseThreeFixesTests {
    @Test("Separador de milhar em pt-BR em toda a interface")
    func thousands() {
        #expect(Wording.count(1597, .video) == "1.597 vídeos")
        #expect(Wording.selected(1597, of: 1597) == "1.597 de 1.597 selecionados")
        #expect(Wording.readyOf(1200, total: 1597, .music) == "1.200 de 1.597 músicas prontas")
        #expect(Wording.playlistCount(1597) == "playlist com 1.597 vídeos")
        #expect(Wording.moreDownloads(1200) == "Mais 1.200 downloads")
        #expect(Wording.moreDownloads(1) == "Mais 1 download")
        #expect(Wording.readyOfAny(3, total: 1200) == "3 de 1.200 prontos")
        #expect(Formatting.integer(999) == "999")
        #expect(Formatting.integer(1_000_000) == "1.000.000")
        let group = DownloadGroup(id: UUID(), title: "Longa", kind: .music, items: (0..<1500).map { index in
            DownloadItem(id: UUID(), metadata: DownloadMetadata(
                videoID: FakeCore.itemID(index), title: "F\(index)", qualityLabel: "M4A", folderName: "Música",
                willConvert: false, kind: .music), state: .waiting, isRestored: false)
        })
        #expect(GroupPresentation(group, isExpanded: false).toggleText == "Mais 1.497 músicas na fila")
    }

    @Test("Espaço insuficiente: aviso claro, comparado com o disco de destino; sem tamanho, nada")
    func diskSpace() async throws {
        let h = await Harness(freeSpace: 100_000_000)
        _ = try await h.openPreview()
        // 1080p tem 108 MB exatos no núcleo falso.
        #expect(h.model.selectedQuality == .p1080)
        let warning = try #require(h.model.spaceWarning(for: video(h)))
        #expect(warning.title == "Não cabe no disco")
        #expect(warning.detail == "Precisa de 108 MB e o disco de Destino tem 100 MB livres. Libere espaço ou escolha outra pasta.")
        // 4K é estimado: "pode não caber" e "cerca de".
        h.model.selectedQuality = .p2160
        let estimated = try #require(h.model.spaceWarning(for: video(h)))
        #expect(estimated.title == "Pode não caber no disco")
        #expect(estimated.detail.hasPrefix("Precisa de cerca de 216 MB"))
        // Cabe: sem aviso. Sem tamanho (360p): sem aviso, nada inventado.
        h.model.selectedQuality = .p720
        #expect(h.model.spaceWarning(for: video(h)) == nil)
        h.model.selectedQuality = .p360
        #expect(h.model.spaceWarning(for: video(h)) == nil)

        // Sem saber o espaço livre: nada.
        let unknown = await Harness()
        _ = try await unknown.openPreview()
        #expect(unknown.model.spaceWarning(for: video(unknown)) == nil)
    }

    @Test("Espaço na playlist: soma dos marcados; com item sem duração, a soma conhecida vale como mínimo")
    func diskSpacePlaylist() async throws {
        let h = await Harness(freeSpace: 5_000_000)
        let playlist = try await h.openPlaylist(count: 4, withoutDuration: [3], music: true)
        let warning = try #require(h.model.spaceWarning(for: playlist))
        #expect(warning.isLowerBound)
        #expect(warning.title == "Pode não caber no disco")
        #expect(warning.detail.hasPrefix("Precisa de pelo menos "))
        // Só itens sem base marcados: nada a dizer.
        for item in playlist.items.prefix(3) { h.model.setSelected(item, false) }
        #expect(h.model.spaceWarning(for: playlist) == nil)
    }

    @Test("Playlist em Música: título e artista separados, como as tags; em Vídeo, nome e canal")
    func playlistMusicRows() {
        let item = PlaylistItem(
            id: "mareMansa01", link: nil, unavailability: nil, title: "Lia Moreno - Maré Mansa (ao vivo)",
            channel: "Lia Moreno", duration: 252, thumbnailURL: nil,
            suggestedMetadata: MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno", album: "Varanda Sessions")
        )
        #expect(PlaylistText.title(item, kind: .music) == "Maré Mansa")
        #expect(PlaylistText.subtitle(item, kind: .music) == "Lia Moreno")
        #expect(PlaylistText.title(item, kind: .video) == "Lia Moreno - Maré Mansa (ao vivo)")
        #expect(PlaylistText.subtitle(item, kind: .video) == "Lia Moreno")
        // Canal não musical: o núcleo mantém o título inteiro e o canal como artista.
        let film = PreviewBuilder.suggestedMetadata(
            title: "Sprite Fright - Blender Open Movie", channel: "Blender Studio",
            track: nil, artists: nil, artist: nil, album: "Blender Open Movies"
        )
        let filmItem = PlaylistItem(id: "x", link: nil, unavailability: nil, title: "Sprite Fright - Blender Open Movie",
                                    channel: "Blender Studio", duration: 600, thumbnailURL: nil, suggestedMetadata: film)
        #expect(PlaylistText.title(filmItem, kind: .music) == "Sprite Fright - Blender Open Movie")
        #expect(PlaylistText.subtitle(filmItem, kind: .music) == "Blender Studio")
    }
}

/// A prévia aberta (o teste já confirmou que ela abriu).
@MainActor
private func video(_ h: Harness) -> VideoPreview {
    guard case .preview(let video) = h.model.screen else { fatalError("sem prévia aberta") }
    return video
}

@Suite("Sobre e licenças")
@MainActor
struct AboutTests {
    @Test("Cada componente tem nome, versão, licença e origem, sem nome de script nem soma SHA")
    func components() {
        let versions = AboutText.parseVersions("# comentário\nyt-dlp\t2026.12.12\tabc\ndeno\t2.9.9\tdef\nffmpeg\t9.1\t123\n")
        #expect(versions == ["yt-dlp": "2026.12.12", "deno": "2.9.9", "ffmpeg": "9.1"])
        let components = AboutText.components(versions: versions)
        #expect(components.map(\.name) == ["yt-dlp", "ffmpeg e ffprobe", "deno", "Quicksand"])
        #expect(components.allSatisfy { !$0.license.isEmpty && !$0.origin.isEmpty && $0.version != nil })
        let shown = components.flatMap { [$0.name, $0.role, $0.license, $0.origin, $0.sourceNote ?? ""] + $0.licenses.map(\.title) }
            .joined(separator: " ")
        for forbidden in [".sh", "SHA", "sha256", "manifesto", "preparar", "assinar", "VERSOES"] {
            #expect(!shown.localizedCaseInsensitiveContains(forbidden), "\(forbidden)")
        }
        #expect(components[1].license == "GPL versão 3")
        #expect(components[1].sourceNote?.contains("ffmpeg.org/releases") == true)
    }

    @Test("Os textos completos das licenças estão dentro do app")
    func licenseTexts() throws {
        let components = AboutText.components(versions: AboutText.bundledVersions)
        let texts = components.flatMap(\.licenses).map { ($0.title, AboutText.text(of: $0)) }
        #expect(texts.count == 5)
        for (title, text) in texts {
            #expect(text.count > 500, "\(title)")
        }
        let byTitle = Dictionary(uniqueKeysWithValues: texts)
        #expect(byTitle["Licença do ffmpeg (GPLv3)"]?.contains("GNU GENERAL PUBLIC LICENSE") == true)
        #expect(byTitle["Licença do ffmpeg (GPLv3)"]?.contains("Version 3, 29 June 2007") == true)
        #expect(byTitle["Licença do deno"]?.contains("MIT License") == true)
        #expect(byTitle["Licença do deno"]?.contains("the Deno authors") == true)
        #expect(byTitle["Licença do yt-dlp"]?.contains("free and unencumbered software released into the public domain") == true)
        #expect(byTitle["Licença da fonte"]?.contains("SIL OPEN FONT LICENSE Version 1.1") == true)
        #expect(AboutText.bundledVersions["ffmpeg"] != nil)
    }
}
