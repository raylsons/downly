import AppKit
import DownlyCore
import Foundation
import Observation

/// Estado da janela do Downly. As telas leem daqui e chamam os métodos; nada
/// de regra de fluxo dentro das views.
@Observable
@MainActor
final class AppModel {
    /// O que ocupa a área principal da janela. Os downloads seguem na fila
    /// qualquer que seja a tela; fora de `.downloads` eles aparecem numa faixa
    /// embaixo do conteúdo.
    enum Screen: Equatable {
        /// `1-colar-link`: à espera de um link.
        case start
        /// `7-link-com-problema` para o que dá para ver sem rede (texto que não
        /// é um link que serve).
        case linkProblem(LinkProblem)
        /// Lendo o link no site (estado novo, sem tela no protótipo).
        case loading(VideoLink)
        /// `2-baixar-video` e, com Música, `3-baixar-musica`.
        case preview(VideoPreview)
        /// `4-escolher-da-playlist`.
        case playlist(PlaylistPreview)
        /// O link não abriu: erros do núcleo no formato de `7-link-com-problema`,
        /// inclusive sem internet (estado novo).
        case linkFailed(LinkFailure)
        /// `5-baixando`, o estado pausado e o concluído.
        case downloads
        /// `6-baixados`: o que já foi baixado, guardado entre aberturas. Abre o app quando há
        /// itens e nada em andamento.
        case library
    }

    struct LinkProblem: Equatable {
        let reason: LinkInput.Problem
        let input: String
    }

    struct LinkFailure: Equatable {
        enum Reason: Equatable {
            case core(DownlyError)
            /// A playlist abriu, mas não tem nenhum item que dê para baixar.
            case emptyPlaylist
        }

        let link: VideoLink
        let reason: Reason
    }

    // MARK: - Estado da tela

    private(set) var screen: Screen {
        // O VoiceOver diz a tela nova (a prévia com o título, o erro com a dica).
        didSet { if oldValue != screen { announcer.post(Announcements.screen(screen)) } }
    }
    /// Texto do campo de link (o grande da tela inicial ou o da barra).
    var linkDraft: String = ""
    /// Um link está sendo arrastado sobre a janela.
    var isDropTargeted: Bool = false

    /// Qualidade marcada na prévia.
    var selectedQuality: VideoQuality?
    /// Mostra todas as qualidades, não só as três mais úteis.
    var showsAllQualities = false
    var mediaKind: MediaKind = .video
    /// Qualidade e formato marcados sozinhos ao abrir o link (pela preferência). Enquanto a pessoa
    /// não troca, mudar a preferência nos Ajustes troca a marcação na hora.
    @ObservationIgnored private var autoQuality: VideoQuality?
    @ObservationIgnored private var autoAudioFormat: AudioFormat?

    // MARK: - Música

    /// Título, artista e álbum da tela de música. Preenchidos com o melhor dado
    /// real ao abrir o link; o que a pessoa edita fica ao alternar Vídeo/Música.
    var musicTags = MusicMetadata(title: "")
    /// Formato marcado na música e na playlist em Música.
    var selectedAudioFormat: AudioFormat = .m4a

    // MARK: - Playlist

    /// Itens marcados (ids dos vídeos).
    var playlistSelection: Set<String> = []
    /// Qualidade de todos os vídeos da playlist (cada um baixa nela ou na maior abaixo).
    var playlistQuality: VideoQuality = .p1080
    /// Item no topo da lista rolável (também move a cópia da janela nas capturas).
    var playlistScrollID: String?
    /// Grupos abertos na fila.
    var expandedGroups: Set<UUID> = []

    // MARK: - Downloads

    /// Itens visíveis, na ordem da fila.
    private(set) var downloads: [DownloadItem] = []
    /// Item escolhido na lista para ficar em destaque.
    private(set) var pinnedDownloadID: UUID?
    /// Itens que vieram da abertura anterior (pausados quando o app fechou).
    private(set) var restoredIDs: Set<UUID> = []
    /// Itens pausados porque o site recusou a conexão (o aviso único da tela de downloads).
    private(set) var sitePausedIDs: Set<UUID> = []
    /// Pausas pedidas por causa do bloqueio que a fila ainda não confirmou.
    private(set) var sitePausePending: Set<UUID> = []

    // MARK: - Baixados

    /// O registro dos concluídos, na ordem em que terminaram.
    private(set) var libraryRecords: [DownloadRecord] = []
    /// Itens cujo arquivo não está mais no caminho gravado (movido ou apagado fora do app).
    private(set) var missingRecordIDs: Set<UUID> = []
    /// Parte do registro não pôde ser lida ao abrir; uma cópia ficou guardada.
    private(set) var libraryBackup: URL?
    /// Seções abertas em Baixados ("Mostrar todos").
    var expandedLibrarySections: Set<MediaKind> = []

    // MARK: - Navegação

    /// A prévia (ou a playlist) que ficou para trás ao ir para os downloads ou para Baixados.
    /// "Voltar à prévia" a traz de volta sem ler o link de novo.
    private(set) var parkedScreen: Screen?
    @ObservationIgnored private var parkedDraft = ""

    let thumbnails: ThumbnailStore
    let preferences: Preferences
    /// Estado das ferramentas e atualização do yt-dlp (Ajustes e tela de erro).
    let tools: ToolsModel

    // MARK: - Dependências

    @ObservationIgnored private let service: any MediaService
    @ObservationIgnored let queue: DownloadQueue
    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private let pasteboard: any PasteboardReading
    @ObservationIgnored private let pendingStore: PendingDownloadsStore
    @ObservationIgnored let library: DownloadLibrary
    @ObservationIgnored private let revealer: @MainActor ([URL]) -> Void
    @ObservationIgnored private let opener: @MainActor (URL) -> Bool
    @ObservationIgnored private let copier: @MainActor (String) -> Void
    @ObservationIgnored private let freeSpace: @Sendable (URL) -> Int64?
    /// Identifica o disco de uma pasta, para somar só os downloads que vão para o mesmo disco.
    @ObservationIgnored private let volumeOf: @Sendable (URL) -> String?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored let announcer: Announcer
    /// Último marco de progresso anunciado por item (25, 50, 75).
    @ObservationIgnored private var announcedMilestones: [UUID: Int] = [:]
    /// Último progresso de cada item: um pausado que voltou para a fila continua do parcial.
    @ObservationIgnored private var lastProgress: [UUID: DownloadProgress] = [:]
    @ObservationIgnored private var lastProgressAnnouncement = Date.distantPast
    @ObservationIgnored private var announcedGroups: Set<UUID> = []
    /// Pasta de destino de cada pedido (também dos que a fila ainda não confirmou).
    @ObservationIgnored private var destinations: [UUID: URL] = [:]

    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var previewToken: UUID?
    @ObservationIgnored private var metadata: [UUID: DownloadMetadata] = [:]
    @ObservationIgnored private var dismissed: Set<UUID> = []
    @ObservationIgnored private var recorded: Set<UUID> = []
    /// Falhas "o site está recusando pedidos" que já pausaram os downloads dele.
    @ObservationIgnored private var blockHandled: Set<UUID> = []
    @ObservationIgnored private var queueItems: [QueueItem] = []
    /// Pedidos já enviados à fila que ela ainda não confirmou.
    @ObservationIgnored private var requestedIDs: [UUID] = []
    @ObservationIgnored private var lastSavedSignature = ""
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private(set) var isStarted = false
    /// Tarefas de gravação no registro em andamento (os testes esperam por elas).
    @ObservationIgnored private(set) var pendingRecordTasks: [Task<Void, Never>] = []

    /// Segura as atualizações da fila (modo de depuração, para capturar uma fase curta).
    @ObservationIgnored var holdsQueueUpdates = false {
        didSet { if !holdsQueueUpdates, let held = heldItems { heldItems = nil; apply(held) } }
    }
    @ObservationIgnored private var heldItems: [QueueItem]?
    /// Chamado a cada atualização da fila, depois de a tela mudar (modo de depuração).
    @ObservationIgnored var onQueueUpdate: (@MainActor ([QueueItem]) -> Void)?

    init(
        service: any MediaService,
        paths: AppPaths = .standard,
        preferences: Preferences = Preferences(),
        pasteboard: any PasteboardReading = SystemPasteboard(),
        thumbnails: ThumbnailStore = ThumbnailStore(),
        tools: ToolsModel? = nil,
        revealer: @escaping @MainActor ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
        opener: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) },
        copier: @escaping @MainActor (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        },
        freeSpace: @escaping @Sendable (URL) -> Int64? = AppModel.systemFreeSpace,
        volumeOf: @escaping @Sendable (URL) -> String? = AppModel.systemVolume,
        now: @escaping @Sendable () -> Date = { Date() },
        announcer: Announcer = .live
    ) {
        self.service = service
        self.queue = DownloadQueue(engine: service, maxConcurrent: preferences.maxConcurrentDownloads)
        self.paths = paths
        self.preferences = preferences
        self.pasteboard = pasteboard
        self.thumbnails = thumbnails
        self.tools = tools ?? .unavailable()
        self.pendingStore = PendingDownloadsStore(url: paths.pendingDownloads)
        self.library = DownloadLibrary(url: paths.library)
        self.revealer = revealer
        self.opener = opener
        self.copier = copier
        self.freeSpace = freeSpace
        self.volumeOf = volumeOf
        self.now = now
        self.announcer = announcer
        self.screen = .start
    }

    /// Começa a acompanhar a fila e traz de volta o que ficou da abertura
    /// anterior: downloads pausados voltam oferecendo continuar; parciais sem
    /// dono são apagados. Chame uma vez, ao abrir.
    func start() async {
        guard !isStarted else { return }
        isStarted = true
        let report = pendingStore.loadReport()
        var restored: [QueueItem] = []
        for entry in report.items {
            var item = entry.item
            switch item.state {
            case .running(let progress): item.state = .paused(progress)
            case .waiting: item.state = .paused(nil)
            case .paused: break
            case .failed:
                // Volta como falha, com "Tentar de novo"; os parciais (ou o arquivo pronto) ficam.
                blockHandled.insert(item.id)
            default: continue
            }
            metadata[item.id] = entry.metadata
            destinations[item.id] = item.request.destination
            restoredIDs.insert(item.id)
            restored.append(item)
        }
        // Parciais sem dono só saem quando a fila foi lida por inteiro; o que não pôde ser lido fica
        // numa cópia, e os parciais citados nela ficam enquanto ela existir (regra em
        // `PendingDownloadsStore`).
        if report.hasUnreadable { pendingStore.backUpUnreadable(now: now()) }
        pendingStore.pruneBackups(now: now())
        if !report.hasUnreadable {
            let keep = Set(restored.map(\.id)).union(pendingStore.idsInBackups())
            _ = PendingDownloadsStore.removeOrphanPartials(in: paths.partials, keeping: keep)
        }
        await loadLibrary()
        let queue = queue
        observation = Task { [weak self] in
            for await items in queue.updates() {
                self?.receive(items)
            }
        }
        if !restored.isEmpty {
            // Aparecem na hora; a fila confirma logo depois.
            queueItems = restored
            rebuildDownloads()
            screen = .downloads
            await queue.restore(restored)
        } else if !libraryRecords.isEmpty, screen == .start, linkDraft.isEmpty {
            screen = .library
        }
    }

    // MARK: - Link

    /// Enter no campo, Colar ou link soltado sobre a janela.
    func submit(_ input: String) {
        discardParked()
        switch LinkInput.parse(input) {
        case .success(let link):
            linkDraft = link.displayText
            load(link)
        case .failure(let reason):
            cancelPreviewLoad()
            linkDraft = input.trimmingCharacters(in: .whitespacesAndNewlines)
            screen = .linkProblem(LinkProblem(reason: reason, input: linkDraft))
        }
    }

    func submitDraft() {
        submit(linkDraft)
    }

    /// Botão Colar e ⌘V: lê a área de transferência e segue com o link.
    func pasteFromClipboard() {
        submit(pasteboard.linkText() ?? "")
    }

    /// Link solto sobre a janela.
    func receiveDrop(_ items: [DroppedLink]) -> Bool {
        isDropTargeted = false
        guard let first = items.first else { return false }
        submit(first.text)
        return true
    }

    /// Lê o link. Um pedido novo cancela o anterior; a resposta atrasada de
    /// um link antigo é ignorada.
    func load(_ link: VideoLink) {
        cancelPreviewLoad()
        let token = UUID()
        previewToken = token
        screen = .loading(link)
        let service = service
        previewTask = Task { [weak self] in
            let result: Result<DownlyCore.Preview, DownlyError>
            do {
                result = .success(try await service.preview(link))
            } catch {
                result = .failure(DownlyError.wrap(error))
            }
            self?.finishLoading(token: token, link: link, result: result)
        }
    }

    private func finishLoading(token: UUID, link: VideoLink, result: Result<DownlyCore.Preview, DownlyError>) {
        guard previewToken == token, case .loading(let current) = screen, current == link else { return }
        previewToken = nil
        previewTask = nil
        switch result {
        case .success(.video(let video)):
            if video.isLive {
                screen = .linkFailed(LinkFailure(link: link, reason: .core(.liveNotSupported)))
            } else if video.videoOptions.isEmpty {
                let detail = "A prévia de \(video.id) veio sem nenhuma qualidade de vídeo utilizável."
                screen = .linkFailed(LinkFailure(link: link, reason: .core(.siteChanged(detail: detail))))
            } else {
                selectedQuality = QualityChoice.preferred(video.videoOptions, preferred: preferences.preferredVideoQuality)?.quality
                autoQuality = selectedQuality
                showsAllQualities = false
                // Link do YouTube Music abre em Música.
                mediaKind = video.link.isMusic && !video.musicOptions.isEmpty ? .music : .video
                musicTags = video.suggestedMetadata
                if musicTags.title.isEmpty { musicTags.title = video.title }
                let formats = video.musicOptions.map(\.format)
                selectedAudioFormat = formats.contains(preferences.preferredAudioFormat)
                    ? preferences.preferredAudioFormat : (formats.first ?? .m4a)
                autoAudioFormat = selectedAudioFormat
                thumbnails.load(video.thumbnailURL)
                screen = .preview(video)
            }
        case .success(.playlist(let playlist)):
            let available = playlist.items.filter(\.isAvailable)
            guard !available.isEmpty else {
                screen = .linkFailed(LinkFailure(link: link, reason: .emptyPlaylist))
                return
            }
            playlistSelection = Set(available.map(\.id))
            playlistScrollID = nil
            playlistQuality = preferences.preferredVideoQuality
            selectedAudioFormat = preferences.preferredAudioFormat
            autoAudioFormat = selectedAudioFormat
            mediaKind = playlist.link.isMusic ? .music : .video
            screen = .playlist(playlist)
        case .failure(.cancelled):
            break
        case .failure(let error):
            screen = .linkFailed(LinkFailure(link: link, reason: .core(error)))
        }
    }

    private func cancelPreviewLoad() {
        previewTask?.cancel()
        previewTask = nil
        previewToken = nil
    }

    /// O × do campo na barra: limpa o link, cancela a leitura e volta. Com
    /// downloads na lista, volta para eles; senão para Baixados, se houver; senão, para o início.
    func clearLink() {
        cancelPreviewLoad()
        discardParked()
        linkDraft = ""
        screen = homeScreen
    }

    /// Onde a janela descansa: os downloads, se houver; senão Baixados; senão colar um link.
    var homeScreen: Screen {
        if !downloads.isEmpty { return .downloads }
        if !libraryRecords.isEmpty { return .library }
        return .start
    }

    /// "Tentar de novo" num link que não abriu.
    func retryLink() {
        guard case .linkFailed(let failure) = screen else { return }
        linkDraft = failure.link.displayText
        load(failure.link)
    }

    /// Ao editar o campo depois de um erro, a chamada volta ao normal.
    func draftDidChange() {
        switch screen {
        case .linkProblem(let problem) where problem.input != linkDraft:
            screen = .start
        case .linkFailed(let failure) where failure.link.displayText != linkDraft:
            screen = .start
        default:
            break
        }
    }

    // MARK: - Prévia

    /// Qualidades mostradas: as três mais úteis ou todas.
    func visibleQualities(of video: VideoPreview) -> [VideoOption] {
        if showsAllQualities { return video.videoOptions }
        let base = QualityChoice.preferred(video.videoOptions, preferred: preferences.preferredVideoQuality)?.quality
        let featured = QualityChoice.featured(video.videoOptions, default: base)
        guard let selectedQuality, !featured.contains(where: { $0.quality == selectedQuality }) else { return featured }
        return video.videoOptions.filter { option in
            option.quality == selectedQuality || featured.contains { $0.quality == option.quality }
        }
    }

    /// Escolhe a pasta do tipo marcado (vídeos ou músicas).
    @discardableResult
    func chooseFolder(_ url: URL) -> Preferences.FolderProblem? {
        chooseFolder(url, for: mediaKind)
    }

    /// Escolhe a pasta de um tipo. Pasta que não existe ou sem permissão não é aceita: o
    /// problema volta para a tela dizer.
    @discardableResult
    func chooseFolder(_ url: URL, for kind: MediaKind) -> Preferences.FolderProblem? {
        if let problem = Preferences.problem(with: url) { return problem }
        switch kind {
        case .video: preferences.videoFolder = url
        case .music: preferences.musicFolder = url
        }
        return nil
    }

    /// Pasta de destino dos vídeos (Ajustes; lembrada entre aberturas).
    var videoFolder: URL { preferences.videoFolder }
    /// Pasta de destino das músicas (lembrada à parte da de vídeos).
    var musicFolder: URL { preferences.musicFolder }

    // MARK: - Preferências

    /// Qualidade preferida: vale para o próximo link e, se a pessoa ainda não trocou a marcação,
    /// para a prévia aberta agora.
    func setPreferredVideoQuality(_ quality: VideoQuality) {
        preferences.setPreferredVideoQuality(quality)
        if case .preview(let video) = screen, selectedQuality == autoQuality {
            selectedQuality = QualityChoice.preferred(video.videoOptions, preferred: quality)?.quality
            autoQuality = selectedQuality
        }
        if case .playlist = screen { playlistQuality = quality }
    }

    func setPreferredAudioFormat(_ format: AudioFormat) {
        preferences.setPreferredAudioFormat(format)
        guard selectedAudioFormat == autoAudioFormat else { return }
        switch screen {
        case .preview(let video) where video.musicOptions.contains(where: { $0.format == format }):
            selectedAudioFormat = format
        case .playlist:
            selectedAudioFormat = format
        default:
            return
        }
        autoAudioFormat = selectedAudioFormat
    }

    /// Downloads ao mesmo tempo (1 a 4): a fila abre ou fecha vagas na hora.
    func setMaxConcurrentDownloads(_ value: Int) {
        preferences.setMaxConcurrentDownloads(value)
        let queue = queue
        let limit = preferences.maxConcurrentDownloads
        Task { await queue.setMaxConcurrent(limit) }
    }

    // MARK: - Espaço em disco

    /// Aviso de que o download pode não caber no disco da pasta de destino. O espaço livre conta
    /// com o que ainda falta baixar dos downloads em andamento (ou pausados) no mesmo disco.
    struct SpaceWarning: Equatable {
        let needed: Int64
        let available: Int64
        /// O que os downloads em andamento no mesmo disco ainda vão gravar.
        var reserved: Int64 = 0
        /// O tamanho é estimado (ou só uma parte é conhecida).
        let isEstimate: Bool
        /// Só parte dos itens tem tamanho: o total real é maior que `needed`.
        let isLowerBound: Bool
        let folderName: String

        /// Exato e sem downloads em andamento no disco: com certeza não cabe. O que os outros
        /// ainda vão gravar é uma previsão, então com reserva o título é "pode não caber".
        var title: String { isEstimate || isLowerBound || reserved > 0 ? "Pode não caber no disco" : "Não cabe no disco" }

        var detail: String {
            let need = (isLowerBound ? "pelo menos " : (isEstimate ? "cerca de " : "")) + Formatting.bytes(needed)
            var text = "Precisa de \(need) e o disco de \(folderName) tem \(Formatting.bytes(available)) livres"
            if reserved > 0 {
                text += ", dos quais cerca de \(Formatting.bytes(reserved)) vão para os downloads em andamento"
            }
            return text + ". Libere espaço ou escolha outra pasta."
        }
    }

    /// Espaço livre do disco que contém a pasta (para arquivos importantes, como o Finder conta).
    nonisolated static func systemFreeSpace(_ folder: URL) -> Int64? {
        let url = existingAncestor(of: folder)
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// O disco (pelo ponto de montagem) da pasta.
    nonisolated static func systemVolume(_ folder: URL) -> String? {
        (try? existingAncestor(of: folder).resourceValues(forKeys: [.volumeURLKey]))?.volume?.standardizedFileURL.path
    }

    private nonisolated static func existingAncestor(of folder: URL) -> URL {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        return url
    }

    /// Na prévia: compara o tamanho da opção marcada com o espaço livre. Sem tamanho, nada.
    func spaceWarning(for video: VideoPreview) -> SpaceWarning? {
        let size: SizeEstimate? = mediaKind == .music
            ? video.musicOptions.first { $0.format == selectedAudioFormat }?.size
            : video.videoOptions.first { $0.quality == selectedQuality }?.size
        guard let size else { return nil }
        return spaceWarning(needed: size.bytes, isEstimate: size.isEstimate, isLowerBound: false)
    }

    /// Na playlist: soma dos marcados que têm base para estimar. Se faltar base para algum, a
    /// soma conhecida ainda vale como mínimo; o que não se sabe não é inventado.
    func spaceWarning(for playlist: PlaylistPreview) -> SpaceWarning? {
        let chosen = selectedItems(of: playlist)
        let choice = playlistChoice
        let sizes = chosen.map { $0.estimatedSize(for: choice) }
        let known = sizes.compactMap { $0 }.reduce(Int64(0)) { $0 + $1.bytes }
        guard known > 0 else { return nil }
        return spaceWarning(needed: known, isEstimate: true, isLowerBound: sizes.contains(nil))
    }

    /// O que ainda falta gravar dos downloads não terminados que vão para o disco da pasta.
    /// Sem tamanho conhecido, o item não entra (não se inventa número).
    func reservedBytes(onDiskOf folder: URL) -> Int64 {
        guard let volume = volumeOf(folder) else { return 0 }
        var total: Int64 = 0
        for item in downloads where !item.state.isFinished {
            guard let destination = destinations[item.id] ?? queueItems.first(where: { $0.id == item.id })?.request.destination,
                  volumeOf(destination) == volume
            else { continue }
            let current: DownloadProgress? = switch item.state {
            case .running(let p): p
            case .paused(let p): p
            default: nil
            }
            // Recomeçando ("preparando", sem total), vale o último progresso com tamanho.
            let progress = current?.totalBytes != nil ? current : (lastProgress[item.id] ?? current)
            let expected = progress?.totalBytes ?? item.metadata.expectedSize?.bytes
            guard let expected else { continue }
            total += max(0, expected - (progress?.downloadedBytes ?? 0))
        }
        return total
    }

    private func spaceWarning(needed: Int64, isEstimate: Bool, isLowerBound: Bool) -> SpaceWarning? {
        guard let available = freeSpace(currentFolder) else { return nil }
        let reserved = reservedBytes(onDiskOf: currentFolder)
        guard needed > available - reserved else { return nil }
        return SpaceWarning(needed: needed, available: available, reserved: reserved,
                            isEstimate: isEstimate, isLowerBound: isLowerBound,
                            folderName: currentFolderName)
    }

    var videoFolderName: String { Preferences.displayName(of: videoFolder) }
    var musicFolderName: String { Preferences.displayName(of: musicFolder) }
    /// Pasta do tipo marcado.
    var currentFolder: URL { mediaKind == .music ? musicFolder : videoFolder }
    var currentFolderName: String { mediaKind == .music ? musicFolderName : videoFolderName }

    /// "Faz parte de uma playlist": abre a playlist do link de vídeo.
    func openPlaylist(of video: VideoPreview) {
        guard let playlist = video.playlist else { return }
        linkDraft = playlist.displayText
        load(playlist)
    }

    /// "Baixar vídeo" ou "Baixar música": põe na fila do núcleo e mostra o andamento.
    @discardableResult
    func startDownload() -> UUID? {
        guard case .preview(let video) = screen else { return nil }
        if mediaKind == .music { return startMusicDownload(video) }
        guard let quality = selectedQuality,
              let option = video.videoOptions.first(where: { $0.quality == quality })
        else { return nil }
        let request = DownloadRequest(
            link: video.link, choice: .video(quality), destination: videoFolder,
            title: video.title, thumbnailURL: video.thumbnailURL,
            mayCreateDestination: Preferences.isDefaultFolder(videoFolder, for: .video)
        )
        metadata[request.id] = DownloadMetadata(
            videoID: video.id, title: video.title, channel: video.channel, duration: video.duration,
            thumbnailURL: video.thumbnailURL, qualityLabel: option.label, expectedSize: option.size,
            folderName: videoFolderName, willConvert: option.needsConversion, kind: .video,
            site: video.link.site
        )
        submitRequests([request])
        return request.id
    }

    /// Título, artista e álbum como vão para o arquivo: sem espaços nas
    /// pontas; título vazio volta para o sugerido.
    func musicTagsForDownload(_ video: VideoPreview) -> MusicMetadata {
        func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var tags = MusicMetadata(title: trim(musicTags.title), artist: trim(musicTags.artist), album: trim(musicTags.album))
        if tags.title.isEmpty { tags.title = video.suggestedMetadata.title.isEmpty ? video.title : video.suggestedMetadata.title }
        return tags
    }

    private func startMusicDownload(_ video: VideoPreview) -> UUID? {
        let format = selectedAudioFormat
        guard let option = video.musicOptions.first(where: { $0.format == format }) else { return nil }
        let tags = musicTagsForDownload(video)
        let request = DownloadRequest(
            link: video.link, choice: .music(format, tags), destination: musicFolder,
            title: tags.title, thumbnailURL: video.thumbnailURL,
            mayCreateDestination: Preferences.isDefaultFolder(musicFolder, for: .music)
        )
        metadata[request.id] = DownloadMetadata(
            videoID: video.id, title: tags.title, channel: video.channel, duration: video.duration,
            thumbnailURL: video.thumbnailURL, qualityLabel: format.label, expectedSize: option.size,
            folderName: musicFolderName, willConvert: !option.keepsOriginalAudio, kind: .music,
            artist: tags.artist.isEmpty ? nil : tags.artist, album: tags.album.isEmpty ? nil : tags.album,
            site: video.link.site
        )
        submitRequests([request])
        return request.id
    }

    /// Mostra os pedidos na hora (antes de a fila responder) e põe na fila.
    private func submitRequests(_ requests: [DownloadRequest]) {
        discardParked()
        for request in requests { destinations[request.id] = request.destination }
        requestedIDs.append(contentsOf: requests.map(\.id))
        rebuildDownloads()
        pinnedDownloadID = nil
        linkDraft = ""
        screen = .downloads
        let queue = queue
        Task { await queue.enqueue(requests) }
    }

    // MARK: - Agentes de IA (MCP)

    /// Pedidos de um agente de IA (`AgentBridge`): entram na fila como os da janela. Da tela
    /// inicial ou de Baixados, a janela passa para Downloads; numa prévia ou playlist aberta, nada
    /// muda e o download aparece na faixa de baixo.
    func enqueueFromAgent(_ entries: [(request: DownloadRequest, metadata: DownloadMetadata)]) {
        guard !entries.isEmpty else { return }
        for entry in entries {
            metadata[entry.request.id] = entry.metadata
            destinations[entry.request.id] = entry.request.destination
        }
        requestedIDs.append(contentsOf: entries.map(\.request.id))
        rebuildDownloads()
        if screen == .start || screen == .library, linkDraft.isEmpty {
            pinnedDownloadID = nil
            screen = .downloads
        }
        let queue = queue
        let requests = entries.map(\.request)
        Task { await queue.enqueue(requests) }
    }

    // MARK: - Playlist

    /// O que cada item da playlist vai baixar: a qualidade escolhida ou o
    /// formato de música. Em música, o núcleo lê título, artista e álbum reais
    /// de cada vídeo na hora de baixar.
    var playlistChoice: DownloadChoice {
        mediaKind == .music ? .music(selectedAudioFormat, nil) : .video(playlistQuality)
    }

    func isSelected(_ item: PlaylistItem) -> Bool {
        item.isAvailable && playlistSelection.contains(item.id)
    }

    func setSelected(_ item: PlaylistItem, _ selected: Bool) {
        guard item.isAvailable else { return }
        if selected { playlistSelection.insert(item.id) } else { playlistSelection.remove(item.id) }
    }

    /// Marcados que dá para baixar, na ordem da playlist.
    func selectedItems(of playlist: PlaylistPreview) -> [PlaylistItem] {
        playlist.items.filter(isSelected)
    }

    func allSelected(_ playlist: PlaylistPreview) -> Bool {
        playlist.items.allSatisfy { !$0.isAvailable || playlistSelection.contains($0.id) }
    }

    /// "Selecionar tudo" ou, com tudo marcado, "Desmarcar tudo".
    func toggleSelectAll(_ playlist: PlaylistPreview) {
        if allSelected(playlist) {
            playlistSelection.removeAll()
        } else {
            playlistSelection = Set(playlist.items.filter(\.isAvailable).map(\.id))
        }
    }

    /// Soma estimada dos marcados. Só aparece se todos tiverem base para a
    /// estimativa (duração); com um sem base, o total ficaria menor que o real.
    func playlistTotal(_ playlist: PlaylistPreview) -> SizeEstimate? {
        let chosen = selectedItems(of: playlist)
        guard !chosen.isEmpty else { return nil }
        let choice = playlistChoice
        var total = SizeEstimate(bytes: 0, isEstimate: true)
        for item in chosen {
            guard let size = item.estimatedSize(for: choice) else { return nil }
            total = total + size
        }
        return total
    }

    /// "Baixar 6 músicas": põe os marcados na fila, num grupo com o nome da playlist.
    @discardableResult
    func startPlaylistDownload() -> [UUID] {
        guard case .playlist(let playlist) = screen else { return [] }
        let chosen = selectedItems(of: playlist)
        guard !chosen.isEmpty else { return [] }
        let kind = mediaKind
        let choice = playlistChoice
        let folder = currentFolder
        let folderName = currentFolderName
        let group = DownloadGroupInfo(id: UUID(), title: playlist.title)
        let label = kind == .music ? selectedAudioFormat.label : playlistQuality.label
        var requests: [DownloadRequest] = []
        for item in chosen {
            guard let link = item.link else { continue }
            let title = kind == .music && !item.suggestedMetadata.title.isEmpty ? item.suggestedMetadata.title : item.title
            let request = DownloadRequest(link: link, choice: choice, destination: folder, title: title,
                                          thumbnailURL: item.thumbnailURL,
                                          mayCreateDestination: Preferences.isDefaultFolder(folder, for: kind))
            metadata[request.id] = DownloadMetadata(
                videoID: item.id, title: title, channel: item.channel, duration: item.duration,
                thumbnailURL: item.thumbnailURL, qualityLabel: label, expectedSize: item.estimatedSize(for: choice),
                folderName: folderName, willConvert: false, kind: kind,
                artist: kind == .music && !item.suggestedMetadata.artist.isEmpty ? item.suggestedMetadata.artist : nil,
                group: group, site: link.site
            )
            requests.append(request)
        }
        submitRequests(requests)
        return requests.map(\.id)
    }

    // MARK: - Andamento

    /// O item em destaque: o escolhido na lista; senão um download avulso
    /// (baixando, pausado ou na fila); senão o item da playlist que está
    /// andando, pausado ou na fila; senão o último que terminou.
    ///
    /// Com só uma playlist na fila, o destaque é a música ou o vídeo que está
    /// baixando agora, e o grupo embaixo mostra a playlist inteira (o item em
    /// destaque também aparece nela, na sua posição).
    var focusedDownload: DownloadItem? {
        if let pinnedDownloadID, let item = downloads.first(where: { $0.id == pinnedDownloadID }) { return item }
        func first(_ items: [DownloadItem], _ match: (QueueItem.State) -> Bool) -> DownloadItem? {
            items.first { match($0.state) }
        }
        let isRunning: (QueueItem.State) -> Bool = { if case .running = $0 { true } else { false } }
        let isPaused: (QueueItem.State) -> Bool = { if case .paused = $0 { true } else { false } }
        let isWaiting: (QueueItem.State) -> Bool = { if case .waiting = $0 { true } else { false } }
        let standalone = standaloneDownloads
        return first(standalone, isRunning) ?? first(standalone, isPaused) ?? first(standalone, isWaiting)
            ?? first(downloads, isRunning) ?? first(downloads, isPaused) ?? first(downloads, isWaiting)
            ?? downloads.last
    }

    /// Downloads que não vieram de playlist.
    var standaloneDownloads: [DownloadItem] {
        downloads.filter { $0.metadata.group == nil }
    }

    /// Os outros downloads avulsos, para a lista embaixo do destaque.
    var otherDownloads: [DownloadItem] {
        let focused = focusedDownload?.id
        return standaloneDownloads.filter { $0.id != focused }
    }

    /// As playlists na fila, cada uma num grupo.
    var downloadGroups: [DownloadGroup] {
        DownloadGroup.groups(in: downloads)
    }

    func toggleExpanded(_ groupID: UUID) {
        if expandedGroups.contains(groupID) { expandedGroups.remove(groupID) } else { expandedGroups.insert(groupID) }
    }

    private func items(of groupID: UUID) -> [DownloadItem] {
        downloads.filter { $0.metadata.group?.id == groupID }
    }

    /// Pausa o grupo inteiro de uma vez no núcleo: primeiro os que esperam
    /// (para a fila não começar o próximo), depois os que estão baixando.
    func pauseGroup(_ groupID: UUID) {
        let ids = items(of: groupID).filter { !$0.state.isFinished }.map(\.id)
        let queue = queue
        Task { await queue.pause(ids) }
    }

    /// Continua os pausados do grupo, na ordem da playlist.
    func resumeGroup(_ groupID: UUID) {
        let ids = items(of: groupID).filter { if case .paused = $0.state { true } else { false } }.map(\.id)
        let queue = queue
        Task { for id in ids { await queue.resume(id) } }
    }

    /// Tenta de novo os que falharam no grupo.
    func retryFailed(_ groupID: UUID) {
        let ids = items(of: groupID).filter { if case .failed = $0.state { true } else { false } }.map(\.id)
        let queue = queue
        Task { for id in ids { await queue.resume(id) } }
    }

    /// Cancela o que falta do grupo (os prontos ficam). Os que esperam saem
    /// antes dos que estão baixando, para nenhum começar no meio.
    func cancelGroup(_ groupID: UUID) {
        let group = items(of: groupID).filter {
            switch $0.state {
            case .completed, .cancelled: false
            default: true
            }
        }
        let running = group.filter { if case .running = $0.state { true } else { false } }.map(\.id)
        let others = group.map(\.id).filter { !running.contains($0) }
        let queue = queue
        Task {
            for id in others { await queue.cancel(id) }
            for id in running { await queue.cancel(id) }
        }
    }

    /// Tira da lista um grupo que terminou.
    func removeGroup(_ groupID: UUID) {
        for item in items(of: groupID) where item.state.isFinished {
            remove(item.id)
        }
        expandedGroups.remove(groupID)
    }

    /// Há download baixando ou esperando vaga.
    var hasActiveDownloads: Bool {
        downloads.contains { $0.state.isActive }
    }

    /// O item da faixa no topo de Baixados: só quando há algo baixando, na fila, pausado ou com
    /// falha. Um item pronto já aparece na lista logo abaixo, então não repete na faixa.
    var libraryStripDownload: DownloadItem? {
        let unfinished = downloads.filter { !$0.state.isCompleted && $0.state != .cancelled }
        guard !unfinished.isEmpty else { return nil }
        if let focused = focusedDownload, unfinished.contains(where: { $0.id == focused.id }) { return focused }
        return unfinished.first
    }

    /// Volta à escolha automática do item em destaque.
    func clearFocus() {
        pinnedDownloadID = nil
    }

    func focus(_ id: UUID) {
        pinnedDownloadID = id
        if screen != .downloads { showDownloads() }
    }

    /// Volta à lista de downloads (da faixa embaixo das outras telas, ⌘2). A prévia aberta fica
    /// guardada para voltar.
    func showDownloads() {
        guard !downloads.isEmpty else { return }
        leaveCurrentScreen()
        screen = .downloads
    }

    /// Vai para Baixados (botão da barra, ⌘3). A prévia aberta fica guardada para voltar.
    func showLibrary() {
        guard !libraryRecords.isEmpty, screen != .library else { return }
        leaveCurrentScreen()
        screen = .library
        refreshLibraryAvailability()
    }

    /// "Voltar à prévia" (⌘1): a prévia ou a playlist que ficou para trás, sem ler o link de novo.
    func returnToPreview() {
        guard let parked = parkedScreen else { return }
        parkedScreen = nil
        linkDraft = parkedDraft
        parkedDraft = ""
        screen = parked
    }

    /// Título da prévia guardada, para o botão de voltar.
    var parkedTitle: String? {
        switch parkedScreen {
        case .preview(let video): video.title
        case .playlist(let playlist): playlist.title
        default: nil
        }
    }

    var parkedThumbnailURL: URL? {
        switch parkedScreen {
        case .preview(let video): video.thumbnailURL
        case .playlist(let playlist): playlist.items.first?.thumbnailURL
        default: nil
        }
    }

    /// Sai da tela atual: prévia e playlist ficam guardadas; uma leitura em andamento é cancelada.
    private func leaveCurrentScreen() {
        cancelPreviewLoad()
        switch screen {
        case .preview, .playlist:
            parkedScreen = screen
            parkedDraft = linkDraft
        default:
            break
        }
        linkDraft = ""
    }

    private func discardParked() {
        parkedScreen = nil
        parkedDraft = ""
    }

    func pause(_ id: UUID) {
        let queue = queue
        Task { await queue.pause(id) }
    }

    func resume(_ id: UUID) {
        let queue = queue
        Task { await queue.resume(id) }
    }

    /// "Escolher outra pasta": tenta de novo salvando na pasta escolhida (que já existe). Se o
    /// arquivo já estava pronto, o núcleo só o move.
    func retry(_ id: UUID, in folder: URL) {
        destinations[id] = folder
        metadata[id]?.folderName = Preferences.displayName(of: folder)
        rebuildDownloads()
        let queue = queue
        Task { await queue.resume(id, destination: folder) }
    }

    /// Pasta para começar o seletor de "Escolher outra pasta": a do tipo do item.
    func folderForChoosing(_ id: UUID) -> URL {
        let kind = downloads.first { $0.id == id }?.metadata.mediaKind ?? .video
        return kind == .music ? musicFolder : videoFolder
    }

    // MARK: - Bloqueio de um site

    /// Um site recusou a conexão e os downloads dele foram pausados: a tela de downloads mostra um
    /// aviso só, com "Continuar tudo".
    var isPausedBySite: Bool { !sitePausedIDs.isEmpty || !sitePausePending.isEmpty }

    /// Os sites que pediram pausa, para o texto do aviso.
    var pausedSites: Set<VideoSite> {
        let ids = sitePausedIDs.union(sitePausePending)
        return Set(downloads.filter { ids.contains($0.id) }.map(\.metadata.source))
    }

    /// Pausa tudo o que está baixando ou esperando do mesmo site, e o item que recebeu o bloqueio:
    /// insistir prolonga o bloqueio. Os outros sites continuam.
    private func pauseBlockedSites(blocked: Set<UUID>) {
        let sites = Set(downloads.filter { blocked.contains($0.id) }.map(\.metadata.source))
        let already = pausedSites
        let ids = downloads.filter { item in
            blocked.contains(item.id) || (item.state.isActive && sites.contains(item.metadata.source))
        }.map(\.id)
        for site in VideoSite.allCases where sites.contains(site) && !already.contains(site) {
            announcer.post(Announcements.sitePause(site))
        }
        sitePausePending.formUnion(ids)
        let queue = queue
        Task { await queue.pause(ids) }
    }

    /// "Continuar tudo": continua, na ordem da fila, o que o bloqueio pausou.
    func resumeAfterSitePause() {
        let paused = sitePausedIDs.union(sitePausePending)
        sitePausedIDs = []
        sitePausePending = []
        let ids = downloads.filter { item in
            guard paused.contains(item.id) else { return false }
            switch item.state {
            case .paused, .failed: return true
            default: return false
            }
        }.map(\.id)
        let queue = queue
        Task { for id in ids { await queue.resume(id) } }
    }

    /// Acompanha as pausas do bloqueio: confirmadas viram "pausado pelo site"; o que a pessoa
    /// continuou, cancelou ou tirou da lista sai do aviso.
    private func trackSitePause(_ items: [QueueItem]) {
        let states = Dictionary(items.map { ($0.id, $0.state) }, uniquingKeysWith: { _, last in last })
        for id in sitePausePending {
            switch states[id] {
            case .paused?:
                sitePausePending.remove(id)
                sitePausedIDs.insert(id)
            case .running?, .waiting?, .failed(.blockedBySite)?:
                break
            default:
                sitePausePending.remove(id)
            }
        }
        for id in sitePausedIDs {
            if case .paused? = states[id], !dismissed.contains(id) { continue }
            sitePausedIDs.remove(id)
        }
    }

    /// Cancela e apaga os parciais deste item. Ele sai da lista.
    func cancel(_ id: UUID) {
        let queue = queue
        Task { await queue.cancel(id) }
    }

    /// Tira da lista um item terminado (pronto ou com erro). Os parciais de um item com erro são
    /// apagados pela fila.
    func remove(_ id: UUID) {
        dismissed.insert(id)
        if pinnedDownloadID == id { pinnedDownloadID = nil }
        let queue = queue
        Task { await queue.remove(id) }
        rebuildDownloads()
    }

    func revealInFinder(_ id: UUID) {
        guard let item = downloads.first(where: { $0.id == id }), case .completed(let result) = item.state else { return }
        revealer([result.fileURL])
    }

    /// "Baixar outro": tira da lista o que ficou pronto e volta para o início. O que falhou fica,
    /// com "Tentar de novo" (e os parciais).
    func downloadAnother() {
        for item in downloads where item.state.isCompleted || item.state == .cancelled {
            dismissed.insert(item.id)
            let queue = queue
            Task { await queue.remove(item.id) }
        }
        pinnedDownloadID = nil
        rebuildDownloads()
        linkDraft = ""
        screen = .start
    }

    // MARK: - Fila

    private func receive(_ items: [QueueItem]) {
        if holdsQueueUpdates {
            heldItems = items
            return
        }
        apply(items)
        onQueueUpdate?(items)
    }

    private func apply(_ items: [QueueItem]) {
        var blocked: Set<UUID> = []
        let previous = Dictionary(queueItems.map { ($0.id, $0.state) }, uniquingKeysWith: { _, last in last })
        queueItems = items
        let known = Set(items.map(\.id))
        requestedIDs.removeAll { known.contains($0) }
        for item in items {
            switch item.state {
            case .running(let progress) where progress.totalBytes != nil, .paused(let progress?) where progress.totalBytes != nil:
                lastProgress[item.id] = progress
            default:
                break
            }
            // Continuou nesta abertura: se pausar de novo, é só "Pausado".
            if case .running = item.state, restoredIDs.contains(item.id) { restoredIDs.remove(item.id) }
            switch item.state {
            case .completed(let result) where !recorded.contains(item.id):
                recorded.insert(item.id)
                // Na playlist em Música, o núcleo lê o título real na hora de baixar.
                if metadata[item.id]?.mediaKind == .music, !result.title.isEmpty {
                    metadata[item.id]?.title = result.title
                }
                record(result, id: item.id)
            case .cancelled:
                dismissed.insert(item.id)
                let queue = queue
                Task { await queue.remove(item.id) }
            case .failed(.blockedBySite) where !blockHandled.contains(item.id):
                // O site recusou esta conexão: insistir só prolonga o bloqueio. Pausa os downloads dele
                // inteira (avulsos e playlists, e o próprio item); a pessoa continua tudo quando quiser.
                blockHandled.insert(item.id)
                blocked.insert(item.id)
            case .failed:
                break
            default:
                blockHandled.remove(item.id)
            }
        }
        lastProgress = lastProgress.filter { known.contains($0.key) }
        rebuildDownloads()
        announceChanges(since: previous)
        trackSitePause(items)
        if !blocked.isEmpty { pauseBlockedSites(blocked: blocked) }
        savePendingIfChanged()
    }

    /// Anuncia o que mudou: download pronto ou com falha, uma playlist que terminou e o progresso
    /// do item em destaque em 25, 50 e 75% (no máximo um a cada 20 s).
    private func announceChanges(since previous: [UUID: QueueItem.State]) {
        let focusedID = focusedDownload?.id
        for item in downloads {
            let before = previous[item.id]
            switch item.state {
            case .completed where before.map({ if case .completed = $0 { false } else { true } }) ?? false:
                // Itens de playlist: um anúncio só, quando o grupo termina.
                if item.metadata.group == nil {
                    announcer.post(Announcements.completed(item.metadata.title, item.metadata.mediaKind))
                }
            case .failed(let error) where before.map({ if case .failed = $0 { false } else { true } }) ?? false:
                // O bloqueio tem um anúncio só, para todos os downloads do site.
                if error != .blockedBySite {
                    announcer.post(Announcements.failed(item.metadata.title, error, site: item.metadata.source))
                }
            case .running(let progress) where item.id == focusedID:
                let last = announcedMilestones[item.id] ?? 0
                guard let milestone = Announcements.milestone(previous: last, fraction: progress.fraction) else { break }
                announcedMilestones[item.id] = milestone
                let current = now()
                guard current.timeIntervalSince(lastProgressAnnouncement) >= Announcements.minimumProgressInterval else { break }
                lastProgressAnnouncement = current
                announcer.post(Announcements.progress(item.metadata.title, percent: milestone))
            default:
                break
            }
        }
        for group in downloadGroups where !announcedGroups.contains(group.id) {
            let finished = group.items.allSatisfy { $0.state.isFinished }
            let changed = group.items.contains { item in
                previous[item.id].map { !$0.isFinished } ?? false
            }
            guard finished, changed else { continue }
            announcedGroups.insert(group.id)
            let done = group.items.filter { if case .completed = $0.state { true } else { false } }.count
            announcer.post(Announcements.groupFinished(group.title, done: done, total: group.items.count, group.kind))
        }
    }

    private func rebuildDownloads() {
        var items: [DownloadItem] = queueItems.compactMap { item in
            guard !dismissed.contains(item.id), let metadata = metadata[item.id] else { return nil }
            return DownloadItem(id: item.id, metadata: metadata, state: item.state,
                                isRestored: restoredIDs.contains(item.id))
        }
        // Itens recém-pedidos que a fila ainda não confirmou aparecem na espera.
        for id in requestedIDs where !dismissed.contains(id) {
            if let metadata = metadata[id] {
                items.append(DownloadItem(id: id, metadata: metadata, state: .waiting, isRestored: false))
            }
        }
        downloads = items
        if let pinnedDownloadID, !downloads.contains(where: { $0.id == pinnedDownloadID }) {
            self.pinnedDownloadID = nil
        }
        if screen == .downloads, downloads.isEmpty {
            linkDraft = ""
            screen = homeScreen
        }
    }

    /// Grava `fila.json` só quando muda a lista, o tipo de estado ou a pasta (não a cada
    /// porcentagem). Os que falharam também vão, com o erro: voltam como falha com "Tentar de
    /// novo", e os parciais deles não são apagados na abertura seguinte.
    private func savePendingIfChanged(force: Bool = false) {
        let pending = queueItems.filter { item in
            guard !dismissed.contains(item.id) else { return false }
            if case .failed = item.state { return true }
            return !item.state.isFinished
        }
        let signature = pending.map { "\($0.id):\($0.state.kindName):\($0.request.destination.path)" }.joined(separator: ",")
        guard force || signature != lastSavedSignature else { return }
        lastSavedSignature = signature
        pendingStore.save(pending.compactMap { item in
            metadata[item.id].map { PendingDownload(item: item, metadata: $0) }
        })
    }

    private func record(_ result: DownloadResult, id: UUID) {
        guard let meta = metadata[id] else { return }
        let sourceLink = queueItems.first { $0.id == id }?.request.link.url.absoluteString
        let recordID = UUID()
        let completedAt = now()
        let thumbnails = thumbnails
        let folder = paths.thumbnails
        let library = library
        let task = Task {
            // Baixa, reduz e grava fora do ator principal (a tela não trava a cada concluído).
            let thumbnailPath = await thumbnails.saveLibraryThumbnail(
                meta.thumbnailURL, to: folder.appending(path: "\(recordID.uuidString).jpg")
            )
            let isMusic = meta.mediaKind == .music
            let record = DownloadRecord(
                id: recordID, kind: isMusic ? .music : .video, title: result.title, channel: meta.channel,
                duration: result.duration ?? meta.duration, byteCount: result.byteCount,
                filePath: result.fileURL.path, completedAt: completedAt, thumbnailPath: thumbnailPath,
                videoID: meta.videoID,
                formatLabel: result.audioFormat?.label ?? result.quality?.label ?? meta.qualityLabel,
                artist: isMusic ? meta.artist : nil, album: isMusic ? meta.album : nil,
                sourceURL: sourceLink
            )
            await library.append(record)
            self.libraryRecords.append(record)
        }
        pendingRecordTasks.append(task)
    }

    // MARK: - Baixados

    /// Lê o registro (migra o das fases 2 e 3; guarda cópia do que estiver ilegível).
    func loadLibrary() async {
        let report = await library.loadReport()
        libraryRecords = report.records
        libraryBackup = report.backup
        refreshLibraryAvailability()
    }

    /// Confere se cada arquivo continua onde foi salvo (ao abrir Baixados e ao voltar para o app).
    func refreshLibraryAvailability() {
        preferences.recheckFolders()
        let records = libraryRecords
        guard !records.isEmpty else {
            missingRecordIDs = []
            return
        }
        Task { [weak self] in
            let missing = await Task.detached(priority: .userInitiated) {
                Set(records.filter { !FileManager.default.fileExists(atPath: $0.filePath) }.map(\.id))
            }.value
            self?.missingRecordIDs = missing
        }
    }

    func isMissing(_ record: DownloadRecord) -> Bool { missingRecordIDs.contains(record.id) }

    var libraryPresentation: LibraryPresentation {
        LibraryPresentation(records: libraryRecords, missing: missingRecordIDs)
    }

    func toggleLibrarySection(_ kind: MediaKind) {
        if expandedLibrarySections.contains(kind) { expandedLibrarySections.remove(kind) } else { expandedLibrarySections.insert(kind) }
    }

    /// Duplo clique ou Enter: abre o arquivo no app padrão. Se ele sumiu, marca como ausente.
    @discardableResult
    func openRecord(_ id: UUID) -> Bool {
        guard let record = libraryRecords.first(where: { $0.id == id }) else { return false }
        guard FileManager.default.fileExists(atPath: record.filePath) else {
            missingRecordIDs.insert(id)
            return false
        }
        return opener(record.fileURL)
    }

    func revealRecord(_ id: UUID) {
        guard let record = libraryRecords.first(where: { $0.id == id }) else { return }
        guard FileManager.default.fileExists(atPath: record.filePath) else {
            missingRecordIDs.insert(id)
            return
        }
        revealer([record.fileURL])
    }

    /// "Copiar link original".
    func copyOriginalLink(_ id: UUID) {
        guard let link = libraryRecords.first(where: { $0.id == id })?.originalLink else { return }
        copier(link.absoluteString)
    }

    /// Tira da lista de Baixados. Só o registro: o arquivo baixado fica onde está.
    func removeRecords(_ ids: Set<UUID>) {
        // As miniaturas são do próprio Downly (Baixados/Miniaturas): saem junto com o registro.
        let thumbnailFolder = paths.thumbnails.standardizedFileURL.path + "/"
        let ownThumbnails = libraryRecords.filter { ids.contains($0.id) }.compactMap(\.thumbnailPath)
            .filter { URL(fileURLWithPath: $0).standardizedFileURL.path.hasPrefix(thumbnailFolder) }
        libraryRecords.removeAll { ids.contains($0.id) }
        missingRecordIDs.subtract(ids)
        let library = library
        pendingRecordTasks.append(Task.detached {
            await library.remove(ids)
            for path in ownThumbnails { try? FileManager.default.removeItem(atPath: path) }
        })
        if screen == .library, libraryRecords.isEmpty { screen = homeScreen }
    }

    #if DEBUG
    var debugPaths: AppPaths { paths }

    /// Linha de Baixados mostrada como se o mouse estivesse em cima (capturas).
    var debugHoveredRecordID: UUID?

    func debugSetLibrary(_ records: [DownloadRecord]) async {
        await library.invalidate()
        libraryRecords = records
        refreshLibraryAvailability()
    }
    #endif

    // MARK: - Fechar o app

    /// Antes de sair: pausa tudo (os processos são encerrados e os parciais
    /// ficam), espera a fila confirmar e grava o que falta terminar.
    func prepareForQuit(timeout: Duration = .seconds(4)) async {
        cancelPreviewLoad()
        await queue.pauseAll()
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var snapshot = await queue.snapshot
        while snapshot.contains(where: { if case .running = $0.state { true } else { false } }), clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
            snapshot = await queue.snapshot
        }
        queueItems = snapshot
        savePendingIfChanged(force: true)
        for task in pendingRecordTasks { await task.value }
    }
}

/// Um download como a tela mostra.
struct DownloadItem: Identifiable, Equatable {
    let id: UUID
    let metadata: DownloadMetadata
    var state: QueueItem.State
    /// Veio da abertura anterior do app.
    var isRestored: Bool
}

extension QueueItem.State {
    var isCompleted: Bool { if case .completed = self { true } else { false } }

    var kindName: String {
        switch self {
        case .waiting: "waiting"
        case .running: "running"
        case .paused: "paused"
        case .completed: "completed"
        case .failed: "failed"
        case .cancelled: "cancelled"
        }
    }
}

/// Escolha das qualidades em destaque.
enum QualityChoice {
    /// A qualidade marcada ao abrir: a preferida; se o vídeo não tem, a mais próxima abaixo;
    /// se não há nenhuma abaixo, a menor que ele tem. `options` vem da maior para a menor.
    static func preferred(_ options: [VideoOption], preferred: VideoQuality) -> VideoOption? {
        options.first { $0.quality <= preferred } ?? options.last
    }

    /// Até três opções: a padrão (1080p ou a maior abaixo), a melhor acima
    /// dela até 4K e a logo abaixo; faltando, as mais próximas da padrão.
    /// Mantém a ordem da maior para a menor.
    static func featured(_ options: [VideoOption], default preferred: VideoQuality?) -> [VideoOption] {
        guard options.count > 3 else { return options }
        let base = preferred ?? options[0].quality
        var chosen: [VideoQuality] = [base]
        let above = options.filter { $0.quality > base }
        if let best = above.first(where: { $0.quality <= .p2160 }) ?? above.last {
            chosen.append(best.quality)
        }
        if let below = options.first(where: { $0.quality < base }) {
            chosen.append(below.quality)
        }
        let byDistance = options.sorted {
            abs(log(Double($0.quality.rawValue) / Double(base.rawValue)))
                < abs(log(Double($1.quality.rawValue) / Double(base.rawValue)))
        }
        for option in byDistance where chosen.count < 3 && !chosen.contains(option.quality) {
            chosen.append(option.quality)
        }
        return options.filter { chosen.contains($0.quality) }
    }
}
