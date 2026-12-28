#if DEBUG
import DownlyCore
import Foundation

/// Núcleo que responde "sem internet" a toda leitura de link
/// (`-DownlySimulateOffline YES`), para ver e capturar o estado sem rede sem
/// desligar a rede do Mac.
struct OfflineMediaService: MediaService {
    let base: any MediaService

    func preview(_ link: VideoLink) async throws(DownlyError) -> DownlyCore.Preview {
        try? await Task.sleep(for: .milliseconds(400))
        throw .noInternet
    }

    func download(
        _ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadResult {
        throw DownlyError.noInternet
    }

    func discardPartials(for id: UUID) async {
        await base.discardPartials(for: id)
    }
}

/// Núcleo real em que o n-ésimo download falha na primeira tentativa com
/// "sem internet" (`-DownlyFailNth`). Serve para ver e capturar um item com
/// falha no meio de uma playlist real; "Tentar de novo" baixa de verdade.
final class FailingMediaService: MediaService, @unchecked Sendable {
    let base: any MediaService
    let failingOrdinal: Int
    private let lock = NSLock()
    private var seen: [UUID] = []
    private var failed: Set<UUID> = []

    init(base: any MediaService, failingOrdinal: Int) {
        self.base = base
        self.failingOrdinal = failingOrdinal
    }

    func preview(_ link: VideoLink) async throws(DownlyError) -> DownlyCore.Preview {
        try await base.preview(link)
    }

    func download(
        _ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadResult {
        let shouldFail = lock.withLock { () -> Bool in
            if !seen.contains(request.id) { seen.append(request.id) }
            guard seen.firstIndex(of: request.id) == failingOrdinal - 1, !failed.contains(request.id) else { return false }
            failed.insert(request.id)
            return true
        }
        if shouldFail {
            progress(DownloadProgress(phase: .preparing, fraction: 0))
            try? await Task.sleep(for: .milliseconds(600))
            throw DownlyError.noInternet
        }
        return try await base.download(request, progress: progress)
    }

    func discardPartials(for id: UUID) async {
        await base.discardPartials(for: id)
    }
}
#endif
