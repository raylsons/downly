import AppKit
import Foundation
@testable import Downly
@testable import DownlyCore

/// Núcleo falso: prévias com atraso controlado e downloads em passos curtos
/// que respeitam o cancelamento (é assim que a fila pausa e cancela).
actor FakeCore: MediaService {
    struct PreviewReply {
        var result: Result<DownlyCore.Preview, DownlyError>
        /// Espera que ignora o cancelamento: simula uma resposta atrasada.
        var delay: Duration = .zero
    }

    private var replies: [String: PreviewReply] = [:]
    private(set) var previewCalls: [String] = []
    private(set) var discarded: [UUID] = []
    private(set) var starts: [UUID: Int] = [:]
    private var reached: [UUID: Int] = [:]
    /// Com `true`, os downloads seguem rodando, mas sem avançar.
    private(set) var holding = false
    private var failures: [UUID: DownlyError] = [:]
    let steps = 10
    let totalBytes: Int64 = 50_000_000
    let destination: URL

    init(destination: URL) {
        self.destination = destination
    }

    func setReply(_ videoID: String, _ reply: PreviewReply) { replies[videoID] = reply }
    func setHolding(_ value: Bool) { holding = value }
    func failNext(_ id: UUID, with error: DownlyError) { failures[id] = error }
    func reachedStep(_ id: UUID) -> Int { reached[id] ?? 0 }

    func preview(_ link: VideoLink) async throws(DownlyError) -> DownlyCore.Preview {
        previewCalls.append(link.displayText)
        let key = link.videoID ?? link.playlistID ?? ""
        guard let reply = replies[key] else { throw .videoUnavailable }
        if reply.delay > .zero {
            let nanoseconds = UInt64(reply.delay.components.seconds) * 1_000_000_000
                + UInt64(reply.delay.components.attoseconds / 1_000_000_000)
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(Int(nanoseconds))) {
                    continuation.resume()
                }
            }
        }
        return try reply.result.get()
    }

    nonisolated func download(
        _ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadResult {
        var step = await begin(request.id)
        progress(DownloadProgress(phase: .preparing, fraction: 0))
        while step < steps {
            do {
                try await Task.sleep(for: .milliseconds(15))
            } catch {
                throw DownlyError.cancelled
            }
            if let error = await takeFailure(request.id) { throw error }
            if await holding { continue }
            step += 1
            await record(request.id, step)
            let bytes = totalBytes * Int64(step) / Int64(steps)
            progress(DownloadProgress(
                phase: step == steps ? .merging : .downloading, fraction: Double(step) / Double(steps) * 0.96,
                downloadedBytes: bytes, totalBytes: totalBytes, secondsRemaining: Double(steps - step)
            ))
        }
        if case .music(let format, let tags) = request.choice {
            let title = tags?.title ?? "Título real de \(request.link.videoID ?? "?")"
            let file = request.destination.appending(path: "\(title).\(format.fileExtension)")
            try Data("musica".utf8).write(to: file)
            return DownloadResult(
                fileURL: file, byteCount: totalBytes / 10, title: title, duration: 60,
                quality: nil, videoCodec: nil, audioFormat: format, convertedToHEVC: false
            )
        }
        let file = destination.appending(path: "\(request.title ?? "Vídeo").mp4")
        try Data("video".utf8).write(to: file)
        return DownloadResult(
            fileURL: file, byteCount: totalBytes, title: request.title ?? "Vídeo", duration: 60,
            quality: .p1080, videoCodec: .h264, audioFormat: nil, convertedToHEVC: false
        )
    }

    func discardPartials(for id: UUID) async {
        discarded.append(id)
        reached[id] = 0
    }

    /// Continua do passo em que parou (como o arquivo parcial).
    private func begin(_ id: UUID) -> Int {
        starts[id, default: 0] += 1
        return reached[id] ?? 0
    }

    private func record(_ id: UUID, _ step: Int) { reached[id] = step }

    private func takeFailure(_ id: UUID) -> DownlyError? {
        failures.removeValue(forKey: id)
    }

    // MARK: - Prévias de exemplo

    static func post(_ link: VideoLink, title: String) -> DownlyCore.Preview {
        .video(VideoPreview(
            id: link.videoID ?? "post", link: link, playlist: nil, title: title, channel: "Conta", uploadDate: nil,
            duration: nil, thumbnailURL: nil, isLive: false,
            videoOptions: [VideoOption(quality: .p720, width: 720, height: 1280, fps: nil, sourceCodec: .h264,
                                       outputCodec: .h264, needsConversion: false, size: nil)],
            musicOptions: [], suggestedMetadata: MusicMetadata(title: title)
        ))
    }

    static func video(
        _ id: String, title: String = "Vídeo de teste", qualities: [VideoQuality] = [.p2160, .p1080, .p720, .p480, .p360],
        playlist: String? = nil, music: Bool = false,
        suggested: MusicMetadata? = nil
    ) -> DownlyCore.Preview {
        let options = qualities.map { quality in
            VideoOption(
                quality: quality, width: quality.standardWidth, height: quality.rawValue, fps: 30,
                sourceCodec: quality > .p1080 ? .vp9 : .h264, outputCodec: quality > .p1080 ? .hevc : .h264,
                needsConversion: quality > .p1080,
                size: quality == .p360 ? nil : SizeEstimate(bytes: Int64(quality.rawValue) * 100_000, isEstimate: quality > .p1080)
            )
        }
        let musicOptions = [
            MusicOption(format: .m4a, size: SizeEstimate(bytes: 2_025_774, isEstimate: false), keepsOriginalAudio: true),
            MusicOption(format: .mp3, size: SizeEstimate(bytes: 4_000_000, isEstimate: true), keepsOriginalAudio: false),
            MusicOption(format: .wav, size: SizeEstimate(bytes: 24_000_000, isEstimate: true), keepsOriginalAudio: false),
        ]
        return .video(VideoPreview(
            id: id, link: VideoLink(kind: .video(id: id), isMusic: music),
            playlist: playlist.map { VideoLink(kind: .playlist(id: $0), isMusic: music) },
            title: title, channel: "Canal",
            uploadDate: Date(timeIntervalSince1970: 1_796_000_000), duration: 125,
            thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"), isLive: false,
            videoOptions: options, musicOptions: musicOptions,
            suggestedMetadata: suggested ?? MusicMetadata(title: title)
        ))
    }

    /// Playlist com `count` itens; `unavailable` dá o motivo dos que não dá
    /// para baixar e `withoutDuration` os que vêm sem duração.
    static func playlist(
        _ id: String, title: String = "Varanda Sessions", count: Int,
        unavailable: [Int: PlaylistItem.Unavailability] = [:], withoutDuration: Set<Int> = [], music: Bool = false
    ) -> DownlyCore.Preview {
        let items = (0..<count).map { index -> PlaylistItem in
            let videoID = itemID(index)
            let reason = unavailable[index]
            return PlaylistItem(
                id: videoID,
                link: reason == nil ? VideoLink(kind: .video(id: videoID), isMusic: music) : nil,
                unavailability: reason,
                title: "Artista \(index) - Faixa \(index)",
                channel: "Canal \(index)",
                duration: withoutDuration.contains(index) ? nil : 200,
                thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"),
                suggestedMetadata: MusicMetadata(title: "Faixa \(index)", artist: "Artista \(index)", album: title)
            )
        }
        return .playlist(PlaylistPreview(
            id: id, link: VideoLink(kind: .playlist(id: id), isMusic: music), title: title, channel: "Estúdio Varanda",
            itemCount: count, items: items
        ))
    }

    /// Id de vídeo válido (11 caracteres) para o item `index`.
    static func itemID(_ index: Int) -> String {
        let digits = String(index)
        return "it" + String(repeating: "x", count: 9 - digits.count) + digits
    }
}

/// Área de transferência falsa.
@MainActor
struct FakePasteboard: PasteboardReading {
    let text: String?
    func linkText() -> String? { text }
}

/// Pasta temporária apagada no fim do teste.
final class TemporaryFolder: Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appending(path: "downly-testes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Preferências próprias do teste, só na memória: nada vai para ~/Library/Preferences (antes, o
/// `UserDefaults(suiteName:)` deixava um `downly-testes-<uuid>.plist` vazio a cada teste).
final class TemporaryDefaults {
    let name = "downly-testes-\(UUID().uuidString)"
    let defaults = MemoryPreferences()
}

/// Espera uma condição do modelo (as atualizações da fila chegam por tarefas).
@MainActor
func eventually(
    _ description: String = "condição", timeout: Duration = .seconds(5), _ condition: @MainActor () async -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}
