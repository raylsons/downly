import Foundation
import Synchronization

/// Progresso de um download, já somando vídeo e áudio.
public struct DownloadProgress: Sendable, Hashable, Codable {
    public enum Phase: String, Sendable, Hashable, Codable {
        /// Lendo o link e escolhendo formatos.
        case preparing
        /// Baixando vídeo e áudio.
        case downloading
        /// Juntando vídeo e áudio num MP4.
        case merging
        /// Convertendo (vídeo para HEVC; música para MP3/WAV/AAC).
        case converting
        /// Gravando dados, conferindo no AVFoundation e movendo para a pasta.
        case finishing

        /// Texto curto para a interface.
        public var label: String {
            switch self {
            case .preparing: "Preparando"
            case .downloading: "Baixando"
            case .merging: "Juntando vídeo e áudio"
            case .converting: "Convertendo"
            case .finishing: "Finalizando"
            }
        }
    }

    public var phase: Phase
    /// Progresso geral de 0 a 1, somando as fases. Nunca diminui.
    public var fraction: Double
    /// Progresso dentro da fase atual, quando a fase mede (download e conversão).
    public var phaseFraction: Double?
    /// Bytes já baixados (vídeo + áudio). Nunca diminui.
    public var downloadedBytes: Int64
    /// Total a baixar (vídeo + áudio), quando conhecido.
    public var totalBytes: Int64?
    /// O total ainda é estimativa do YouTube.
    public var totalIsEstimate: Bool
    public var bytesPerSecond: Double?
    /// Segundos restantes da fase atual, quando dá para calcular.
    public var secondsRemaining: Double?
    /// Haverá conversão (a interface avisa que demora mais).
    public var willConvert: Bool

    public init(
        phase: Phase, fraction: Double, phaseFraction: Double? = nil, downloadedBytes: Int64 = 0,
        totalBytes: Int64? = nil, totalIsEstimate: Bool = false, bytesPerSecond: Double? = nil,
        secondsRemaining: Double? = nil, willConvert: Bool = false
    ) {
        self.phase = phase
        self.fraction = fraction
        self.phaseFraction = phaseFraction
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.totalIsEstimate = totalIsEstimate
        self.bytesPerSecond = bytesPerSecond
        self.secondsRemaining = secondsRemaining
        self.willConvert = willConvert
    }

    /// Porcentagem inteira, para "64%".
    public var percent: Int { Int((fraction * 100).rounded(.down)) }
}

// MARK: - Linhas do yt-dlp

/// Formatos próprios passados ao yt-dlp. Nada da saída feita para humanos é interpretado.
enum ProgressTemplate {
    static let download = "download:DOWNLY-DL|%(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.format_id)s|%(info.vcodec)s"
    static let postprocess = "postprocess:DOWNLY-PP|%(progress.status)s|%(progress.postprocessor)s"
    static let file = "after_move:DOWNLY-FILE|%(filepath)s"
}

/// Uma amostra de progresso de um dos formatos (vídeo ou áudio).
struct DownloadSample: Sendable, Hashable {
    var status: String
    var downloaded: Int64?
    var total: Int64?
    var totalEstimate: Int64?
    var speed: Double?
    var eta: Double?
    var formatID: String
}

enum YtDlpLine: Sendable, Hashable {
    case download(DownloadSample)
    case postprocess(status: String, name: String)
    case file(String)
    case other(String)

    static func parse(_ line: String) -> YtDlpLine {
        if line.hasPrefix("DOWNLY-DL|") {
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 9 else { return .other(line) }
            func int(_ s: String) -> Int64? { Double(s).map { Int64($0) } }
            return .download(DownloadSample(
                status: f[1], downloaded: int(f[2]), total: int(f[3]), totalEstimate: int(f[4]),
                speed: Double(f[5]), eta: Double(f[6]), formatID: f[7]
            ))
        }
        if line.hasPrefix("DOWNLY-PP|") {
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 3 else { return .other(line) }
            return .postprocess(status: f[1], name: f[2])
        }
        if line.hasPrefix("DOWNLY-FILE|") {
            return .file(String(line.dropFirst("DOWNLY-FILE|".count)))
        }
        return .other(line)
    }
}

/// Soma o progresso das partes (vídeo e áudio) para que a porcentagem não volte atrás
/// quando o yt-dlp termina o vídeo e começa o áudio.
struct ProgressAggregator: Sendable {
    struct Part: Sendable {
        var expected: Int64?
        var downloaded: Int64 = 0
        var total: Int64?
        var finished = false
        var size: Int64? { total ?? expected }
    }

    private(set) var order: [String]
    private(set) var parts: [String: Part]
    private var lastFraction = 0.0
    private var lastBytes: Int64 = 0

    init(planned: [(formatID: String, expected: Int64?)]) {
        order = planned.map(\.formatID)
        parts = Dictionary(planned.map { ($0.formatID, Part(expected: $0.expected)) }, uniquingKeysWith: { a, _ in a })
    }

    struct Snapshot: Sendable, Hashable {
        var downloaded: Int64
        var total: Int64?
        var totalIsEstimate: Bool
        var fraction: Double
        var speed: Double?
        var eta: Double?
    }

    mutating func apply(_ s: DownloadSample) -> Snapshot {
        if parts[s.formatID] == nil {
            order.append(s.formatID)
            parts[s.formatID] = Part()
        }
        var part = parts[s.formatID]!
        if let total = s.total ?? s.totalEstimate, total > 0 { part.total = total }
        if let d = s.downloaded { part.downloaded = max(part.downloaded, d) }
        if s.status == "finished" {
            part.finished = true
            if let total = part.total { part.downloaded = max(part.downloaded, total) } else { part.total = part.downloaded }
        }
        parts[s.formatID] = part

        let all = order.compactMap { parts[$0] }
        let downloaded = all.reduce(Int64(0)) { $0 + ($1.finished ? ($1.size ?? $1.downloaded) : $1.downloaded) }
        let sizes = all.map(\.size)
        let total: Int64? = sizes.contains(where: { $0 == nil }) ? nil : sizes.reduce(Int64(0)) { $0 + ($1 ?? 0) }
        let isEstimate = s.total == nil || all.contains { $0.total == nil }

        var fraction: Double
        if let total, total > 0 {
            fraction = min(1, Double(downloaded) / Double(total))
        } else {
            // Sem total: cada parte terminada vale a sua fatia.
            let done = Double(all.filter(\.finished).count)
            fraction = done / Double(max(all.count, 1))
        }
        fraction = max(lastFraction, fraction)
        lastFraction = fraction
        let bytes = max(lastBytes, downloaded)
        lastBytes = bytes

        var eta: Double?
        if let total, let speed = s.speed, speed > 0 {
            eta = Double(max(0, total - bytes)) / speed
        }
        return Snapshot(downloaded: bytes, total: total, totalIsEstimate: isEstimate,
                        fraction: fraction, speed: s.speed, eta: eta)
    }
}

// MARK: - Fases e relatório

/// Divide a barra entre as fases que vão acontecer.
struct PhaseWeights: Sendable {
    var ranges: [DownloadProgress.Phase: ClosedRange<Double>]

    static func video(converting: Bool) -> PhaseWeights {
        converting
            ? PhaseWeights(ranges: [.preparing: 0...0, .downloading: 0...0.6, .merging: 0.6...0.62,
                                    .converting: 0.62...0.97, .finishing: 0.97...1])
            : PhaseWeights(ranges: [.preparing: 0...0, .downloading: 0...0.96, .merging: 0.96...0.98,
                                    .converting: 0.98...0.98, .finishing: 0.98...1])
    }

    static func music(converting: Bool) -> PhaseWeights {
        converting
            ? PhaseWeights(ranges: [.preparing: 0...0, .downloading: 0...0.7, .merging: 0.7...0.7,
                                    .converting: 0.7...0.98, .finishing: 0.98...1])
            : PhaseWeights(ranges: [.preparing: 0...0, .downloading: 0...0.92, .merging: 0.92...0.92,
                                    .converting: 0.92...0.97, .finishing: 0.97...1])
    }

    func overall(_ phase: DownloadProgress.Phase, _ within: Double) -> Double {
        let r = ranges[phase] ?? 0...1
        return r.lowerBound + (r.upperBound - r.lowerBound) * min(max(within, 0), 1)
    }
}

/// Monta e envia `DownloadProgress`, garantindo que nada volte atrás.
final class ProgressReporter: Sendable {
    private struct State {
        var weights: PhaseWeights
        var current: DownloadProgress
    }

    private let state: Mutex<State>
    private let sink: @Sendable (DownloadProgress) -> Void

    init(weights: PhaseWeights, willConvert: Bool, sink: @escaping @Sendable (DownloadProgress) -> Void) {
        state = Mutex(State(weights: weights, current: DownloadProgress(phase: .preparing, fraction: 0, willConvert: willConvert)))
        self.sink = sink
    }

    func configure(weights: PhaseWeights, willConvert: Bool) {
        state.withLock {
            $0.weights = weights
            $0.current.willConvert = willConvert
        }
    }

    func phase(_ phase: DownloadProgress.Phase, within: Double? = nil, secondsRemaining: Double? = nil) {
        let p: DownloadProgress = state.withLock { s in
            s.current.phase = phase
            s.current.phaseFraction = within
            s.current.secondsRemaining = secondsRemaining
            if phase != .downloading { s.current.bytesPerSecond = nil }
            s.current.fraction = max(s.current.fraction, s.weights.overall(phase, within ?? 0))
            return s.current
        }
        sink(p)
    }

    func download(_ snap: ProgressAggregator.Snapshot) {
        let p: DownloadProgress = state.withLock { s in
            s.current.phase = .downloading
            s.current.phaseFraction = snap.fraction
            s.current.downloadedBytes = max(s.current.downloadedBytes, snap.downloaded)
            s.current.totalBytes = snap.total
            s.current.totalIsEstimate = snap.totalIsEstimate
            s.current.bytesPerSecond = snap.speed
            s.current.secondsRemaining = snap.eta
            s.current.fraction = max(s.current.fraction, s.weights.overall(.downloading, snap.fraction))
            return s.current
        }
        sink(p)
    }

    func finished() {
        let p: DownloadProgress = state.withLock { s in
            s.current.phase = .finishing
            s.current.phaseFraction = 1
            s.current.fraction = 1
            s.current.secondsRemaining = 0
            return s.current
        }
        sink(p)
    }
}
