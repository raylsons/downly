import DownlyCore
import Foundation

/// Textos e números de um download para a tela, sem SwiftUI (testável).
struct DownloadPresentation: Equatable {
    enum Status: Equatable {
        case waiting, running, paused, completed, failed, cancelled
    }

    let status: Status
    /// De 0 a 1, nunca volta.
    let fraction: Double
    /// "64%".
    let percentText: String
    /// Linha de apoio: "243 de 379 MB · faltam 16 segundos", "Juntando vídeo e áudio…".
    let detail: String
    /// Rótulo curto para a lista: "Na fila", "Pausado", "Pronta" (no gênero do item).
    let shortStatus: String
    /// A fase pede atenção à espera (juntar, converter, finalizar).
    let phase: DownloadProgress.Phase?

    init(_ item: DownloadItem) {
        let kind = item.metadata.mediaKind
        switch item.state {
        case .waiting:
            status = .waiting
            fraction = 0
            detail = "Na fila"
            shortStatus = "Na fila"
            phase = nil
        case .running(let progress):
            status = .running
            fraction = progress.fraction
            detail = Self.runningDetail(progress, metadata: item.metadata)
            shortStatus = Formatting.percent(progress.fraction)
            phase = progress.phase
        case .paused(let progress):
            status = .paused
            fraction = progress?.fraction ?? 0
            let paused = Wording.capitalized(Wording.paused(kind))
            var parts = [item.isRestored ? "\(paused) quando o Downly fechou" : paused]
            // Menos de 0,1% baixado não vira "0 de 55 MB".
            if let progress, progress.downloadedBytes > 0,
               progress.totalBytes.map({ progress.downloadedBytes * 1000 >= $0 }) ?? true {
                parts.append(Formatting.progressBytes(
                    downloaded: progress.downloadedBytes, total: progress.totalBytes,
                    totalIsEstimate: progress.totalIsEstimate
                ))
            }
            detail = parts.joined(separator: " · ")
            shortStatus = paused
            phase = nil
        case .completed(let result):
            status = .completed
            fraction = 1
            let ready = Wording.capitalized(Wording.ready(kind))
            detail = "\(ready) · \(Formatting.bytes(result.byteCount)) · em \(item.metadata.folderName)"
            shortStatus = ready
            phase = nil
        case .failed(let error):
            status = .failed
            fraction = 0
            detail = ErrorMessage.forDownload(error, site: item.metadata.source).hint
            shortStatus = "Não baixou"
            phase = nil
        case .cancelled:
            status = .cancelled
            fraction = 0
            detail = Wording.capitalized(Wording.cancelled(kind))
            shortStatus = detail
            phase = nil
        }
        percentText = Formatting.percent(fraction)
    }

    static func runningDetail(_ progress: DownloadProgress, metadata: DownloadMetadata? = nil) -> String {
        let isMusic = metadata?.mediaKind == .music
        switch progress.phase {
        case .preparing:
            return "Preparando…"
        case .downloading:
            guard progress.downloadedBytes > 0 || progress.totalBytes != nil else { return "Começando…" }
            var parts = [Formatting.progressBytes(
                downloaded: progress.downloadedBytes, total: progress.totalBytes,
                totalIsEstimate: progress.totalIsEstimate
            )]
            if let remaining = Formatting.timeRemaining(progress.secondsRemaining) { parts.append(remaining) }
            return parts.joined(separator: " · ")
        case .merging:
            return "Juntando vídeo e áudio…"
        case .converting:
            // Música: MP3, WAV ou M4A sem AAC na fonte.
            let what = isMusic ? "Convertendo para \(metadata?.qualityLabel == "M4A" ? "AAC" : metadata?.qualityLabel ?? "o formato escolhido")"
                : "Convertendo para abrir no QuickTime"
            var parts = [what]
            if let remaining = Formatting.timeRemaining(progress.secondsRemaining) { parts.append(remaining) }
            return parts.joined(separator: " · ")
        case .finishing:
            return isMusic ? "Gravando título, artista e capa…" : "Finalizando…"
        }
    }
}
