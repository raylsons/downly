import DownlyAgents
import DownlyCore
import Foundation
import OSLog

/// Liga as funções dos agentes de IA (MCP) ao Downly. O `downly-mcp` entrega os pedidos no socket
/// `agentes.sock`; o `AgentService` decide o que fazer e chama este adaptador, que fala com o
/// `AppModel` e o núcleo. Os downloads entram na mesma fila da janela.
///
@MainActor
final class AgentBridge: AgentHost {
    private let model: AppModel
    private let media: any MediaService
    private var server: AgentServer?
    /// Links lidos pela prévia, pelo texto que foi para o agente: um post com vários itens não
    /// perde qual item era ao voltar como texto em `baixar`.
    private var links: [String: VideoLink] = [:]
    private static let log = Logger(subsystem: "com.downly.app", category: "agentes")

    init(model: AppModel, media: any MediaService) {
        self.model = model
        self.media = media
    }

    /// Começa a atender os agentes. Se outro Downly já atende, este fica sem (e registra o motivo).
    func start(support: URL) {
        let service = AgentService(host: self)
        let server = AgentServer(socket: AgentServer.socketURL(support: support)) { request in
            await service.handle(request)
        }
        do {
            try server.start()
            self.server = server
        } catch {
            Self.log.error("Agentes desligados: \(error.message, privacy: .public)")
        }
    }

    func stop() {
        server?.stop()
        server = nil
    }

    // MARK: - AgentHost

    func preview(link text: String) async throws -> AgentPreview {
        let link: VideoLink
        switch LinkInput.parse(text) {
        case .success(let parsed): link = parsed
        case .failure(let problem): throw AgentFailure(Self.message(for: problem))
        }
        let preview: DownlyCore.Preview
        do {
            preview = try await media.preview(link)
        } catch {
            let message = ErrorMessage.forError(DownlyError.wrap(error), site: link.site)
            throw AgentFailure("\(message.title). \(message.hint)")
        }
        switch preview {
        case .video(let video):
            return .video(AgentVideo(
                id: video.id, link: remember(video.link), playlistLink: video.playlist.map(remember),
                title: video.title, channel: video.channel, uploadDate: video.uploadDate, duration: video.duration,
                thumbnailURL: video.thumbnailURL, isLive: video.isLive,
                qualities: video.videoOptions.map { option in
                    AgentQuality(level: option.quality.rawValue, label: option.label, width: option.width,
                                 height: option.height, fps: option.fps, codec: option.outputCodec.label,
                                 converts: option.needsConversion, size: option.size.map(Self.size))
                },
                musicFormats: video.musicOptions.map { option in
                    AgentMusicFormat(format: option.format.rawValue, label: option.label,
                                     size: option.size.map(Self.size), keepsOriginalAudio: option.keepsOriginalAudio)
                },
                suggestedTags: Self.tags(video.suggestedMetadata)
            ))
        case .playlist(let playlist):
            return .playlist(AgentPlaylist(
                id: playlist.id, link: remember(playlist.link), title: playlist.title, channel: playlist.channel,
                itemCount: playlist.itemCount,
                items: playlist.items.map { item in
                    AgentPlaylistItem(
                        id: item.id, link: item.link.map(remember), unavailableReason: item.unavailability.map(Self.reason),
                        title: item.title, channel: item.channel, duration: item.duration,
                        thumbnailURL: item.thumbnailURL, suggestedTags: Self.tags(item.suggestedMetadata)
                    )
                }
            ))
        }
    }

    func enqueue(_ orders: [AgentOrder]) {
        let entries: [(request: DownloadRequest, metadata: DownloadMetadata)] = orders.compactMap { order in
            guard let link = links[order.link] ?? VideoLink.parse(order.link) else { return nil }
            let kind: MediaKind = order.kind == .music ? .music : .video
            let choice: DownloadChoice
            var tags: AgentTags?
            switch order.choice {
            case .video(let level):
                choice = .video(VideoQuality(rawValue: level) ?? .p1080)
            case .music(let format, let chosen):
                tags = chosen
                choice = .music(AudioFormat(rawValue: format) ?? .m4a,
                                chosen.map { MusicMetadata(title: $0.title, artist: $0.artist, album: $0.album) })
            }
            let request = DownloadRequest(
                id: order.id, link: link, choice: choice, destination: order.folder, title: order.title,
                thumbnailURL: order.thumbnailURL,
                mayCreateDestination: Preferences.isDefaultFolder(order.folder, for: kind)
            )
            let metadata = DownloadMetadata(
                videoID: order.videoID, title: order.title, channel: order.channel, duration: order.duration,
                thumbnailURL: order.thumbnailURL, qualityLabel: order.label,
                expectedSize: order.expectedSize.map { SizeEstimate(bytes: $0.bytes, isEstimate: $0.isEstimate) },
                folderName: Preferences.displayName(of: order.folder), willConvert: order.willConvert, kind: kind,
                artist: tags.flatMap { $0.artist.isEmpty ? nil : $0.artist },
                album: tags.flatMap { $0.album.isEmpty ? nil : $0.album },
                group: order.group.map { DownloadGroupInfo(id: $0.id, title: $0.title) },
                site: link.site
            )
            return (request, metadata)
        }
        model.enqueueFromAgent(entries)
    }

    func downloads() -> [AgentDownload] {
        model.downloads.map { item in
            AgentDownload(
                id: item.id, title: item.metadata.title, kind: item.metadata.mediaKind == .music ? .music : .video,
                label: item.metadata.qualityLabel, playlist: item.metadata.group?.title,
                folderName: item.metadata.folderName, state: Self.state(item.state, site: item.metadata.source)
            )
        }
    }

    func pause(_ ids: [UUID]) { for id in ids { model.pause(id) } }
    func resume(_ ids: [UUID]) { for id in ids { model.resume(id) } }
    func cancel(_ ids: [UUID]) { for id in ids { model.cancel(id) } }

    func library() -> [AgentRecord] {
        model.libraryRecords.map { record in
            AgentRecord(
                id: record.id, kind: record.kind == .music ? .music : .video, title: record.title,
                channel: record.channel, duration: record.duration, byteCount: record.byteCount,
                filePath: record.filePath, completedAt: record.completedAt, label: record.formatLabel,
                artist: record.artist, album: record.album, sourceURL: record.sourceURL
            )
        }
    }

    func settings() -> AgentSettings {
        AgentSettings(
            videoFolder: model.videoFolder, musicFolder: model.musicFolder,
            preferredQuality: model.preferences.preferredVideoQuality.rawValue,
            preferredFormat: model.preferences.preferredAudioFormat.rawValue
        )
    }

    // MARK: - Conversões

    private func remember(_ link: VideoLink) -> String {
        let text = link.url.absoluteString
        links[text] = link
        return text
    }

    private static func size(_ size: SizeEstimate) -> AgentSize {
        AgentSize(bytes: size.bytes, isEstimate: size.isEstimate)
    }

    private static func tags(_ metadata: MusicMetadata) -> AgentTags {
        AgentTags(title: metadata.title, artist: metadata.artist, album: metadata.album)
    }

    private static func reason(_ reason: PlaylistItem.Unavailability) -> String {
        switch reason {
        case .privateVideo: "vídeo privado"
        case .removed: "removido"
        case .membersOnly: "só para membros ou com login"
        case .live: "ao vivo ou estreia que ainda não começou"
        }
    }

    private static func message(for problem: LinkInput.Problem) -> String {
        switch problem {
        case .empty: "Mande o link."
        case .notALink: "Isto não é um link. Mande o endereço completo, com https://."
        case .unsupportedSite: "O Downly não baixa deste site. Ele aceita YouTube, Instagram, X e Pinterest."
        case .unsupportedPage: "Este endereço não é de um vídeo, playlist ou post que o Downly consiga baixar."
        }
    }

    private static func state(_ state: QueueItem.State, site: VideoSite) -> AgentDownload.State {
        switch state {
        case .waiting:
            return .waiting
        case .running(let progress):
            return .running(Self.progress(progress))
        case .paused(let progress):
            return .paused(progress.map(Self.progress))
        case .completed(let result):
            return .completed(AgentResult(
                fileURL: result.fileURL, byteCount: result.byteCount,
                label: result.audioFormat?.label ?? result.quality?.label, convertedToHEVC: result.convertedToHEVC
            ))
        case .failed(let error):
            let message = ErrorMessage.forError(error, site: site)
            return .failed(AgentProblem(title: message.title, suggestion: message.hint))
        case .cancelled:
            return .cancelled
        }
    }

    private static func progress(_ progress: DownloadProgress) -> AgentProgress {
        let phase: AgentProgress.Phase = switch progress.phase {
        case .preparing: .preparing
        case .downloading: .downloading
        case .merging: .merging
        case .converting: .converting
        case .finishing: .finishing
        }
        return AgentProgress(
            phase: phase, fraction: progress.fraction, downloadedBytes: progress.downloadedBytes,
            totalBytes: progress.totalBytes, totalIsEstimate: progress.totalIsEstimate,
            bytesPerSecond: progress.bytesPerSecond, secondsRemaining: progress.secondsRemaining
        )
    }
}
