import DownlyCore
import Foundation

/// O que o app usa do núcleo: ler um link e baixar pela fila. O `Downloader`
/// real cumpre o protocolo; os testes usam um núcleo falso.
protocol MediaService: DownloadEngine {
    /// Lê o link. Cancelável; os erros são sempre `DownlyError`.
    func preview(_ link: VideoLink) async throws(DownlyError) -> DownlyCore.Preview
}

extension Downloader: MediaService {}
