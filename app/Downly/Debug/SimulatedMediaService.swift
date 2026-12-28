#if DEBUG
import DownlyCore
import Foundation

/// Núcleo simulado (`-DownlySimulated <pasta de design/exemplos>`): prévias e
/// downloads com os dados fictícios do protótipo, sem rede e sem ferramentas.
/// Serve só para ver e capturar as telas quando o YouTube não responde; as
/// capturas feitas com ele saem com `-simulado` no nome.
///
/// As miniaturas são endereços https num domínio `.invalid` que o
/// `fetcher(images:)` troca pelas imagens locais.
struct SimulatedMediaService: MediaService {
    struct Track: Sendable {
        let id: String
        let title: String
        let artist: String
        let duration: TimeInterval
        let image: String
    }

    static let imageHost = "exemplos.downly.invalid"
    static let playlistID = "PLvarandaSessions"
    static let musicVideoID = "mR9vAranda2"
    static let bikeVideoID = "sErRaCanas1"
    /// Responde "o YouTube mudou o jeito de entregar este vídeo" (tela de erro com atualização).
    static let changedVideoID = "yTmUdOu0001"
    /// Responde "sem internet".
    static let offlineVideoID = "sEmInTeRn01"
    /// Textos longos (fase 5): título enorme sem canal e com horas, título sem espaços, emoji e árabe.
    static let longTitleVideoID = "tItUlOlOnG1"
    static let noSpacesVideoID = "sEmEsPaCo01"
    static let emojiArabicVideoID = "eMoJiArAb01"

    static let longTitle = "Documentário completo: a história das ferrovias brasileiras contada por quem trabalhou nelas durante mais de quarenta anos, com entrevistas inéditas, mapas da época e a restauração da última locomotiva a vapor de Minas Gerais"
    static let noSpacesTitle = "Gravação_da_oficina_de_marcenaria_parte_2_versão_final_definitiva_revisada_e_aprovada_2026"
    static let emojiArabicTitle = "🎶🌅 Pôr do sol no deserto 🏜️ غروب الشمس في الصحراء الكبرى ✨"

    /// Como na imagem 4.
    static let tracks: [Track] = [
        Track(id: "mareMansa01", title: "Maré Mansa", artist: "Lia Moreno", duration: 252, image: "mare-mansa"),
        Track(id: "quintal0002", title: "Quintal", artist: "Trio Cajueiro", duration: 218, image: "quintal"),
        Track(id: "ceuDeBarro3", title: "Céu de Barro", artist: "Dito Amaral", duration: 306, image: "ceu-de-barro"),
        Track(id: "linhaDoTre4", title: "Linha do Trem", artist: "Os Vizinhos do 12", duration: 201, image: "linha-do-trem"),
        Track(id: "cafeDasSei5", title: "Café das Seis", artist: "Bia Fontes", duration: 174, image: "cafe-das-seis"),
        Track(id: "ventoSul006", title: "Vento Sul", artist: "Duo Restinga", duration: 287, image: "vento-sul"),
        Track(id: "entrevista7", title: "Como gravamos na varanda", artist: "Entrevista", duration: 1100, image: "entrevista"),
        Track(id: "bastidores8", title: "Bastidores da temporada", artist: "Estúdio Varanda", duration: 545, image: "bastidores"),
    ]

    static func image(_ name: String) -> URL? { URL(string: "https://\(imageHost)/\(name).png") }

    /// Lê as imagens locais no lugar da rede.
    static func fetcher(images: URL) -> ThumbnailStore.Fetcher {
        { url in
            guard url.host == imageHost else { throw URLError(.unsupportedURL) }
            return try Data(contentsOf: images.appending(path: url.lastPathComponent))
        }
    }

    let control = SimulationControl.shared

    func preview(_ link: VideoLink) async throws(DownlyError) -> DownlyCore.Preview {
        try? await Task.sleep(for: .milliseconds(300))
        while await control.holdsPreviews { try? await Task.sleep(for: .milliseconds(50)) }
        if link.videoID == nil { return .playlist(Self.playlist(link)) }
        switch link.videoID {
        case Self.musicVideoID: return .video(Self.musicVideo(link))
        case Self.bikeVideoID: return .video(Self.bikeVideo(link))
        case Self.changedVideoID: throw .siteChanged(detail: "nsig extraction failed (simulado)")
        case Self.offlineVideoID: throw .noInternet
        case Self.longTitleVideoID:
            return .video(Self.textVideo(Self.longTitleVideoID, title: Self.longTitle, channel: nil, duration: 13_327, image: "entrevista"))
        case Self.noSpacesVideoID:
            return .video(Self.textVideo(Self.noSpacesVideoID, title: Self.noSpacesTitle, channel: "Oficina", duration: 600, image: "bastidores"))
        case Self.emojiArabicVideoID:
            return .video(Self.textVideo(Self.emojiArabicVideoID, title: Self.emojiArabicTitle, channel: "قناة الصحراء",
                                         duration: 300, image: "vento-sul"))
        default: throw .videoUnavailable
        }
    }

    func download(
        _ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadResult {
        let videoID = request.link.videoID ?? "?"
        let track = Self.tracks.first { $0.id == videoID }
        let total: Int64 = switch request.choice {
        case .music: Int64(track?.duration ?? 252) * 16_000
        case .video: 379_000_000
        }
        var fraction = await control.reached(videoID)
        progress(DownloadProgress(phase: .preparing, fraction: fraction))
        while true {
            do { try await Task.sleep(for: .milliseconds(40)) } catch { throw DownlyError.cancelled }
            if let error = await control.takeFailure(videoID) { throw error }
            let hold = await control.hold(videoID)
            if fraction < (hold ?? 1) {
                fraction = min(hold ?? 1, fraction + 0.08)
                await control.setReached(videoID, fraction)
            } else if hold == nil {
                break
            }
            progress(DownloadProgress(
                phase: .downloading, fraction: fraction,
                downloadedBytes: Int64(Double(total) * fraction), totalBytes: total,
                secondsRemaining: max(1, (1 - fraction) * 44)
            ))
        }
        try FileManager.default.createDirectory(at: request.destination, withIntermediateDirectories: true)
        if case .music(let format, let tags) = request.choice {
            let title = tags?.title ?? track?.title ?? "Música"
            let artist = tags?.artist ?? track?.artist ?? ""
            let file = request.destination.appending(path: "\(artist) - \(title).\(format.fileExtension)")
            try Data("simulado".utf8).write(to: file)
            return DownloadResult(fileURL: file, byteCount: total, title: title, duration: track?.duration,
                                  quality: nil, videoCodec: nil, audioFormat: format, convertedToHEVC: false)
        }
        let title = request.title ?? "Vídeo"
        let file = request.destination.appending(path: "\(title).mp4")
        try Data("simulado".utf8).write(to: file)
        return DownloadResult(fileURL: file, byteCount: total, title: title, duration: 754,
                              quality: .p1080, videoCodec: .h264, audioFormat: nil, convertedToHEVC: false)
    }

    func discardPartials(for id: UUID) async {}

    // MARK: - Prévias

    private static func videoOptions(megabytesAt1080 base: Double) -> [VideoOption] {
        [VideoQuality.p2160, .p1440, .p1080, .p720, .p480].map { quality in
            let factor: Double = switch quality {
            case .p2160: 4.1
            case .p1440: 2.2
            case .p1080: 1
            case .p720: 0.55
            default: 0.3
            }
            return VideoOption(
                quality: quality, width: quality.rawValue * 16 / 9, height: quality.rawValue, fps: 30,
                sourceCodec: quality > .p1080 ? .vp9 : .h264, outputCodec: quality > .p1080 ? .hevc : .h264,
                needsConversion: quality > .p1080,
                size: SizeEstimate(bytes: Int64(base * factor * 1_000_000), isEstimate: quality != .p1080)
            )
        }
    }

    /// Imagem 3: "Lia Moreno - Maré Mansa (ao vivo na varanda)".
    private static func musicVideo(_ link: VideoLink) -> VideoPreview {
        VideoPreview(
            id: musicVideoID, link: VideoLink(kind: .video(id: musicVideoID), isMusic: link.isMusic),
            playlist: link.playlistID.map { VideoLink(kind: .playlist(id: $0), isMusic: link.isMusic) },
            title: "Lia Moreno - Maré Mansa (ao vivo na varanda)", channel: "Estúdio Varanda",
            uploadDate: Date(timeIntervalSince1970: 1_796_000_000), duration: 252,
            thumbnailURL: image("mare-mansa"), isLive: false,
            videoOptions: videoOptions(megabytesAt1080: 61),
            musicOptions: [
                MusicOption(format: .m4a, size: SizeEstimate(bytes: 4_000_000, isEstimate: false), keepsOriginalAudio: true),
                MusicOption(format: .mp3, size: SizeEstimate(bytes: 8_100_000, isEstimate: true), keepsOriginalAudio: false),
                MusicOption(format: .wav, size: SizeEstimate(bytes: 44_500_000, isEstimate: true), keepsOriginalAudio: false),
            ],
            suggestedMetadata: MusicMetadata(title: "Maré Mansa", artist: "Lia Moreno", album: "Varanda Sessions")
        )
    }

    /// Imagem 5: "Serra da Canastra de bicicleta", 379 MB em 1080p.
    private static func bikeVideo(_ link: VideoLink) -> VideoPreview {
        VideoPreview(
            id: bikeVideoID, link: VideoLink(kind: .video(id: bikeVideoID)), playlist: nil,
            title: "Serra da Canastra de bicicleta", channel: "Pedal Cerrado",
            uploadDate: Date(timeIntervalSince1970: 1_795_000_000), duration: 754,
            thumbnailURL: image("canastra"), isLive: false,
            videoOptions: videoOptions(megabytesAt1080: 379),
            musicOptions: [
                MusicOption(format: .m4a, size: SizeEstimate(bytes: 12_000_000, isEstimate: false), keepsOriginalAudio: true),
            ],
            suggestedMetadata: MusicMetadata(title: "Serra da Canastra de bicicleta")
        )
    }

    /// Vídeos dos textos longos.
    private static func textVideo(_ id: String, title: String, channel: String?, duration: TimeInterval,
                                  image name: String) -> VideoPreview {
        VideoPreview(
            id: id, link: VideoLink(kind: .video(id: id)), playlist: nil,
            title: title, channel: channel, uploadDate: Date(timeIntervalSince1970: 1_795_500_000), duration: duration,
            thumbnailURL: image(name), isLive: false,
            videoOptions: videoOptions(megabytesAt1080: duration > 3600 ? 1_900 : 120),
            musicOptions: [
                MusicOption(format: .m4a, size: SizeEstimate(bytes: Int64(duration * 16_000), isEstimate: false), keepsOriginalAudio: true),
            ],
            suggestedMetadata: MusicMetadata(title: title, artist: channel ?? "")
        )
    }

    private static func playlist(_ link: VideoLink) -> PlaylistPreview {
        let items = tracks.map { track in
            PlaylistItem(
                id: track.id, link: VideoLink(kind: .video(id: track.id), isMusic: link.isMusic), unavailability: nil,
                title: "\(track.artist) - \(track.title)", channel: "Estúdio Varanda", duration: track.duration,
                thumbnailURL: image(track.image),
                suggestedMetadata: MusicMetadata(title: track.title, artist: track.artist, album: "Varanda Sessions")
            )
        }
        return PlaylistPreview(id: playlistID, link: VideoLink(kind: .playlist(id: playlistID), isMusic: link.isMusic),
                               title: "Varanda Sessions", channel: "Estúdio Varanda", itemCount: items.count, items: items)
    }
}

/// O roteiro diz onde cada download simulado para e qual falha.
actor SimulationControl {
    static let shared = SimulationControl()

    private var holds: [String: Double] = [:]
    private var failures: [String: DownlyError] = [:]
    private var progress: [String: Double] = [:]
    /// Segura as prévias em "lendo o link" (captura do carregando).
    private(set) var holdsPreviews = false

    func setHoldsPreviews(_ value: Bool) { holdsPreviews = value }

    /// Para o download do vídeo `id` em `fraction` (nil: vai até o fim).
    func setHold(_ id: String, _ fraction: Double?) { holds[id] = fraction }
    func hold(_ id: String) -> Double? { holds[id] }
    /// A próxima tentativa do vídeo `id` falha com `error`.
    func fail(_ id: String, with error: DownlyError) { failures[id] = error }
    func takeFailure(_ id: String) -> DownlyError? { failures.removeValue(forKey: id) }
    func reached(_ id: String) -> Double { progress[id] ?? 0 }
    func setReached(_ id: String, _ value: Double) { progress[id] = value }
}
#endif
