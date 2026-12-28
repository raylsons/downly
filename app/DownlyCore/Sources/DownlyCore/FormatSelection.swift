import Foundation

/// O que este Mac abre no QuickTime/AVFoundation sem conversão.
///
/// Testado num Mac com M4 e macOS 27 (16/12/2026): H.264 e HEVC abrem; AV1 em MP4 abre porque o
/// chip decodifica AV1 em hardware (M3 ou mais novo); VP9 não abre, nem em MP4 nem em WebM.
/// Em M1 e M2 não há AV1 em hardware, então AV1 também precisa de conversão.
public struct MediaCapabilities: Sendable, Hashable, Codable {
    public var decodesAV1: Bool
    public var decodesVP9: Bool

    public init(decodesAV1: Bool, decodesVP9: Bool = false) {
        self.decodesAV1 = decodesAV1
        self.decodesVP9 = decodesVP9
    }

    /// Consulta o VideoToolbox deste Mac.
    public static var current: MediaCapabilities {
        MediaCapabilities(decodesAV1: MediaCheck.hardwareDecodesAV1, decodesVP9: false)
    }

    func plays(_ codec: VideoCodec) -> Bool {
        switch codec {
        case .h264, .hevc: true
        case .av1: decodesAV1
        case .vp9: decodesVP9
        case .other: false
        }
    }
}

/// Formatos escolhidos para um download de vídeo. Fica gravado na pasta de trabalho para que a
/// retomada use exatamente os mesmos formatos e aproveite os arquivos parciais.
struct VideoPlan: Sendable, Hashable, Codable {
    var quality: VideoQuality
    var videoFormatID: String
    var audioFormatID: String?
    /// O áudio não é AAC (raro): vira AAC junto com a finalização.
    var audioNeedsConversion: Bool
    var width: Int
    var height: Int
    var fps: Double?
    var sourceCodec: VideoCodec
    var needsConversion: Bool
    var downloadSize: SizeEstimate?
    var outputSize: SizeEstimate?

    var formatSelector: String {
        audioFormatID.map { "\(videoFormatID)+\($0)" } ?? videoFormatID
    }

    var outputCodec: VideoCodec { needsConversion ? .hevc : sourceCodec }
}

/// Formato escolhido para um download de música.
struct AudioPlan: Sendable, Hashable, Codable {
    var format: AudioFormat
    var audioFormatID: String
    /// A fonte é AAC e o M4A sai sem reconversão.
    var copiesAudio: Bool
    var downloadSize: SizeEstimate?
    var outputSize: SizeEstimate?
}

/// Regras de escolha de formato. Funções puras, testadas com amostras gravadas.
enum FormatSelector {
    /// Uma opção por degrau de qualidade que o vídeo tem, da maior para a menor.
    static func videoPlans(formats: [YTFormat], duration: Double?, capabilities: MediaCapabilities) -> [VideoPlan] {
        let audio = bestAudio(formats, requireAAC: true)
        let candidates = formats.filter { $0.hasVideo && $0.quality != nil && $0.videoCodec != .other }
        let byQuality = Dictionary(grouping: candidates) { $0.quality! }

        return byQuality.keys.sorted(by: >).compactMap { quality in
            var group = byQuality[quality]!
            if group.contains(where: \.isSDR) { group = group.filter(\.isSDR) }
            if group.contains(where: \.isHTTPS) { group = group.filter(\.isHTTPS) }
            guard let video = group.max(by: { rank($0, quality, capabilities).lexicographicallyPrecedes(rank($1, quality, capabilities)) })
            else { return nil }

            let needsConversion = !capabilities.plays(video.videoCodec)
            // Áudio AAC para caber no MP4. Sem AAC, o melhor que houver; vira AAC no fim.
            let chosenAudio = video.hasAudio ? nil : (audio ?? bestAudio(formats, requireAAC: false))
            let downloadSize = combine(video.size(duration: duration), chosenAudio?.size(duration: duration))
            let outputSize = needsConversion
                ? downloadSize.map { estimateConverted($0, from: video, audio: chosenAudio, duration: duration) }
                : downloadSize

            return VideoPlan(
                quality: quality,
                videoFormatID: video.formatID,
                audioFormatID: chosenAudio?.formatID,
                audioNeedsConversion: chosenAudio.map { !$0.isAAC } ?? false,
                width: video.width ?? 0,
                height: video.height ?? 0,
                fps: video.fps,
                sourceCodec: video.videoCodec,
                needsConversion: needsConversion,
                downloadSize: downloadSize,
                outputSize: outputSize
            )
        }
    }

    /// O plano da qualidade pedida ou o maior abaixo dela; se não houver, o menor disponível.
    static func plan(for wanted: VideoQuality, in plans: [VideoPlan]) -> VideoPlan? {
        plans.first { $0.quality <= wanted } ?? plans.last
    }

    static func audioPlan(_ format: AudioFormat, formats: [YTFormat], duration: Double?) -> AudioPlan? {
        switch format {
        case .m4a:
            if let aac = bestAudio(formats, requireAAC: true) {
                let size = aac.size(duration: duration)
                return AudioPlan(format: .m4a, audioFormatID: aac.formatID, copiesAudio: true,
                                 downloadSize: size, outputSize: size)
            }
            guard let any = bestAudio(formats, requireAAC: false) else { return muxedPlan(format, formats, duration) }
            return AudioPlan(format: .m4a, audioFormatID: any.formatID, copiesAudio: false,
                             downloadSize: any.size(duration: duration),
                             outputSize: estimate(bitsPerSecond: 256_000, duration: duration))
        case .mp3, .wav:
            guard let best = bestAudio(formats, requireAAC: false) else { return muxedPlan(format, formats, duration) }
            let output: SizeEstimate? = format == .mp3
                ? estimate(bitsPerSecond: 256_000, duration: duration)
                : estimate(bitsPerSecond: (best.asr ?? 48_000) * 16 * 2, duration: duration)
            return AudioPlan(format: format, audioFormatID: best.formatID, copiesAudio: false,
                             downloadSize: best.size(duration: duration), outputSize: output)
        }
    }

    /// Sem faixa só de áudio (Pinterest): baixa o arquivo com vídeo e aproveita o som dele.
    private static func muxedPlan(_ format: AudioFormat, _ formats: [YTFormat], _ duration: Double?) -> AudioPlan? {
        let muxed = formats.filter { $0.hasVideo && $0.hasAudio }
        func rank(_ f: YTFormat) -> [Double] {
            [f.isHTTPS ? 1 : 0, f.isAAC ? 1 : 0, Double(f.height ?? 0), f.tbr ?? 0]
        }
        guard let best = muxed.max(by: { rank($0).lexicographicallyPrecedes(rank($1)) }) else { return nil }
        let copies = format == .m4a && best.isAAC
        let rate: Double = switch format {
        case .m4a: copies ? 128_000 : 256_000
        case .mp3: 256_000
        case .wav: (best.asr ?? 48_000) * 16 * 2
        }
        return AudioPlan(format: format, audioFormatID: best.formatID, copiesAudio: copies,
                         downloadSize: best.size(duration: duration), outputSize: estimate(bitsPerSecond: rate, duration: duration))
    }

    // MARK: - Regras

    /// Maior é melhor. Até 1080p: H.264 primeiro. Acima: o que o Mac abre (AV1 com hardware);
    /// se precisar converter, AV1 (menor para baixar, o ffmpeg decodifica com dav1d) antes de VP9.
    private static func rank(_ f: YTFormat, _ quality: VideoQuality, _ caps: MediaCapabilities) -> [Double] {
        let codec = f.videoCodec
        let codecRank: Double
        if quality <= .p1080 {
            codecRank = switch codec {
            case .h264: 5
            case .hevc: 4
            case .av1: caps.decodesAV1 ? 3 : 2
            case .vp9: 1
            case .other: 0
            }
        } else {
            codecRank = switch codec {
            case .hevc: 5
            case .av1: caps.decodesAV1 ? 4 : 2
            case .h264: 3
            case .vp9: 1
            case .other: 0
            }
        }
        return [codecRank, f.isVideoOnly ? 1 : 0, (f.fps ?? 0).rounded(), f.tbr ?? 0]
    }

    /// Melhor áudio: faixa original (em vídeos dublados), sem compressão de volume (DRC),
    /// estéreo, por HTTPS e com a maior taxa.
    static func bestAudio(_ formats: [YTFormat], requireAAC: Bool) -> YTFormat? {
        formats
            .filter { $0.isAudioOnly && (!requireAAC || $0.isAAC) }
            .max { audioRank($0).lexicographicallyPrecedes(audioRank($1)) }
    }

    private static func audioRank(_ f: YTFormat) -> [Double] {
        [
            Double(f.languagePreference ?? 0),
            f.isDRC ? 0 : 1,
            (f.audioChannels ?? 2) <= 2 ? 1 : 0,
            f.isHTTPS ? 1 : 0,
            f.abr ?? f.tbr ?? 0,
        ]
    }

    private static func combine(_ a: SizeEstimate?, _ b: SizeEstimate?) -> SizeEstimate? {
        switch (a, b) {
        case let (a?, b?): a + b
        case let (a?, nil): a
        default: nil
        }
    }

    /// HEVC com `-q:v 65` no VideoToolbox: medido em 16/12/2026, um 4K VP9 de 6,5 Mbit/s virou
    /// 3,4 Mbit/s. AV1 é mais eficiente que HEVC, então o arquivo cresce um pouco.
    private static func estimateConverted(_ size: SizeEstimate, from video: YTFormat, audio: YTFormat?, duration: Double?) -> SizeEstimate {
        let audioBytes = audio?.size(duration: duration)?.bytes ?? 0
        let videoBytes = Double(size.bytes - audioBytes)
        let factor = video.videoCodec == .vp9 ? 0.55 : 1.3
        return SizeEstimate(bytes: Int64(videoBytes * factor) + audioBytes, isEstimate: true)
    }

    private static func estimate(bitsPerSecond: Double, duration: Double?) -> SizeEstimate? {
        guard let duration, duration > 0 else { return nil }
        return SizeEstimate(bytes: Int64(bitsPerSecond / 8 * duration), isEstimate: true)
    }
}
