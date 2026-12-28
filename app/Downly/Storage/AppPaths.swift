import DownlyCore
import Foundation

/// Onde o Downly guarda os próprios dados, todos dentro de uma pasta só
/// (`~/Library/Application Support/Downly` no uso normal; uma pasta temporária
/// nos testes e no modo de depuração).
struct AppPaths: Sendable, Hashable {
    let support: URL

    static let standard = AppPaths(support: ToolLocator.defaultSupportDirectory)

    /// Arquivos parciais de cada download, numa pasta por item (o núcleo cuida).
    var partials: URL { support.appending(path: "Parciais", directoryHint: .isDirectory) }
    /// Downloads não terminados, para continuar depois de reabrir o app.
    var pendingDownloads: URL { support.appending(path: "fila.json") }
    /// Registro dos itens concluídos (a tela `6-baixados` da fase 4 lê daqui).
    var libraryFolder: URL { support.appending(path: "Baixados", directoryHint: .isDirectory) }
    var library: URL { libraryFolder.appending(path: "registro.json") }
    var thumbnails: URL { libraryFolder.appending(path: "Miniaturas", directoryHint: .isDirectory) }
}
