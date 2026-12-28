import Foundation
@testable import DownlyAgents

/// Um Downly de mentira: prévias prontas por link, fila na memória e Baixados fixos.
@MainActor
final class FakeHost: AgentHost {
    var previews: [String: AgentPreview] = [:]
    var previewError: AgentFailure?
    var items: [AgentDownload] = []
    var records: [AgentRecord] = []
    var current = AgentSettings(
        videoFolder: URL(fileURLWithPath: "/Users/teste/Movies"),
        musicFolder: URL(fileURLWithPath: "/Users/teste/Music"),
        preferredQuality: 1080, preferredFormat: "m4a"
    )
    private(set) var enqueued: [AgentOrder] = []
    private(set) var paused: [UUID] = []
    private(set) var resumed: [UUID] = []
    private(set) var cancelled: [UUID] = []

    func preview(link: String) async throws -> AgentPreview {
        if let previewError { throw previewError }
        guard let preview = previews[link] else { throw AgentFailure("Este link não abriu.") }
        return preview
    }

    func enqueue(_ orders: [AgentOrder]) {
        enqueued.append(contentsOf: orders)
        for order in orders {
            items.append(AgentDownload(id: order.id, title: order.title, kind: order.kind, label: order.label,
                                       playlist: order.group?.title, folderName: order.folder.lastPathComponent,
                                       state: .waiting))
        }
    }

    func downloads() -> [AgentDownload] { items }

    func pause(_ ids: [UUID]) {
        paused.append(contentsOf: ids)
        set(ids, .paused(nil))
    }

    func resume(_ ids: [UUID]) {
        resumed.append(contentsOf: ids)
        set(ids, .waiting)
    }

    func cancel(_ ids: [UUID]) {
        cancelled.append(contentsOf: ids)
        // Como no app: o cancelado sai da lista.
        items.removeAll { ids.contains($0.id) }
    }

    func library() -> [AgentRecord] { records }
    func settings() -> AgentSettings { current }

    func set(_ ids: [UUID], _ state: AgentDownload.State) {
        for i in items.indices where ids.contains(items[i].id) { items[i].state = state }
    }
}

enum Samples {
    static let videoLink = "https://www.youtube.com/watch?v=abcdefghijk"
    static let playlistLink = "https://www.youtube.com/playlist?list=PL123"

    static func size(_ mb: Int64, estimate: Bool = false) -> AgentSize {
        AgentSize(bytes: mb * 1_000_000, isEstimate: estimate)
    }

    static let video = AgentVideo(
        id: "abcdefghijk", link: videoLink, playlistLink: nil, title: "Pôr do sol em Chapada",
        channel: "Canal Teste", uploadDate: Date(timeIntervalSince1970: 1_765_000_000), duration: 225,
        thumbnailURL: URL(string: "https://i.ytimg.com/vi/abcdefghijk/hq.jpg"), isLive: false,
        qualities: [
            AgentQuality(level: 2160, label: "4K", width: 3840, height: 2160, fps: 30, codec: "HEVC", converts: true, size: size(900, estimate: true)),
            AgentQuality(level: 1080, label: "1080p", width: 1920, height: 1080, fps: 30, codec: "H.264", size: size(120)),
            AgentQuality(level: 720, label: "720p", width: 1280, height: 720, fps: 30, codec: "H.264", size: size(60)),
        ],
        musicFormats: [
            AgentMusicFormat(format: "m4a", label: "M4A", size: size(4), keepsOriginalAudio: true),
            AgentMusicFormat(format: "mp3", label: "MP3", size: size(7, estimate: true), keepsOriginalAudio: false),
            AgentMusicFormat(format: "wav", label: "WAV", size: size(40, estimate: true), keepsOriginalAudio: false),
        ],
        suggestedTags: AgentTags(title: "Pôr do sol", artist: "Banda Teste")
    )

    static let playlist = AgentPlaylist(
        id: "PL123", link: playlistLink, title: "Viagem", channel: "Canal Teste", itemCount: 3,
        items: [
            AgentPlaylistItem(id: "aaaaaaaaaaa", link: "https://www.youtube.com/watch?v=aaaaaaaaaaa", title: "Um",
                              duration: 60, suggestedTags: AgentTags(title: "Um (música)")),
            AgentPlaylistItem(id: "bbbbbbbbbbb", link: nil, unavailableReason: "vídeo privado", title: "[Private video]",
                              suggestedTags: AgentTags(title: "")),
            AgentPlaylistItem(id: "ccccccccccc", link: "https://www.youtube.com/watch?v=ccccccccccc", title: "Três",
                              duration: nil, suggestedTags: AgentTags(title: "")),
        ]
    )
}

/// Pasta temporária que faz o papel da pasta do usuário.
struct TemporaryHome {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "downly-agentes-\(UUID().uuidString)", directoryHint: .isDirectory)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func folder(_ relative: String) throws -> URL {
        let folder = url.appending(path: relative, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}
