import AVFoundation
import Foundation
import VideoToolbox

/// Confere com o AVFoundation (o mesmo motor do QuickTime) se um arquivo abre de verdade.
/// Não basta o ffprobe dizer que o arquivo é válido: VP9 em MP4 é válido e o QuickTime não abre.
public enum MediaCheck {
    /// O chip decodifica AV1 em hardware (M3 ou mais novo).
    public static var hardwareDecodesAV1: Bool {
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
    }

    /// Resultado da conferência.
    public struct Report: Sendable, Hashable {
        public var isPlayable: Bool
        public var hasVideo: Bool
        public var hasAudio: Bool
        /// Um quadro de vídeo foi decodificado (só para arquivos com vídeo).
        public var decodedVideoFrame: Bool
        /// Código de quatro letras do vídeo ("avc1", "hvc1", "av01").
        public var videoCodecTag: String?
        public var duration: TimeInterval?

        /// Abre no QuickTime: tocável e, se tiver vídeo, com quadro decodificado.
        public var opensInQuickTime: Bool {
            isPlayable && (!hasVideo || decodedVideoFrame)
        }
    }

    /// Abre o arquivo pelo AVFoundation e tenta decodificar um quadro.
    public static func inspect(_ url: URL) async -> Report {
        let asset = AVURLAsset(url: url)
        var report = Report(isPlayable: false, hasVideo: false, hasAudio: false, decodedVideoFrame: false)
        guard let playable = try? await asset.load(.isPlayable) else { return report }
        report.isPlayable = playable
        if let duration = try? await asset.load(.duration), duration.isNumeric {
            report.duration = duration.seconds
        }
        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        report.hasAudio = !audioTracks.isEmpty
        report.hasVideo = !videoTracks.isEmpty
        if let track = videoTracks.first,
           let description = try? await track.load(.formatDescriptions).first {
            report.videoCodecTag = fourCC(CMFormatDescriptionGetMediaSubType(description))
        }
        if report.hasVideo && playable {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = .positiveInfinity
            generator.requestedTimeToleranceAfter = .positiveInfinity
            let time = CMTime(seconds: min(1, (report.duration ?? 0) / 2), preferredTimescale: 600)
            report.decodedVideoFrame = (try? await generator.image(at: time)) != nil
        }
        return report
    }

    /// Lê título, artista e álbum gravados no arquivo e se há capa.
    public static func readMetadata(_ url: URL) async -> (metadata: MusicMetadata, hasArtwork: Bool) {
        let asset = AVURLAsset(url: url)
        let items = (try? await asset.load(.commonMetadata)) ?? []
        func string(_ id: AVMetadataIdentifier) async -> String {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first else { return "" }
            return (try? await item.load(.stringValue)) ?? ""
        }
        let title = await string(.commonIdentifierTitle)
        let artist = await string(.commonIdentifierArtist)
        let album = await string(.commonIdentifierAlbumName)
        let artwork = !AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).isEmpty
        return (MusicMetadata(title: title, artist: artist, album: album), artwork)
    }

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }
}
