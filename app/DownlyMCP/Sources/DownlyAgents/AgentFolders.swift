import Foundation

/// Regras para a pasta que o agente escolhe: só pastas que já existem, dentro da pasta do usuário
/// ou num disco em /Volumes, sem itens ocultos e fora da Biblioteca (menos iCloud Drive e
/// serviços de nuvem). O agente não cria pastas pelo Downly.
public enum AgentFolders {
    /// Confere o caminho pedido e devolve a pasta resolvida (sem atalhos nem `..`).
    public static func validate(
        _ text: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) throws(AgentFailure) -> URL {
        var path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { throw AgentFailure("A pasta veio vazia. Mande o caminho completo ou deixe sem pasta para usar a dos Ajustes.") }
        if path == "~" {
            path = home.path
        } else if path.hasPrefix("~/") {
            path = home.path + String(path.dropFirst())
        }
        guard path.hasPrefix("/") else {
            throw AgentFailure("Use o caminho completo da pasta, como \(home.path)/Movies/Clientes.")
        }
        let folder = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let resolved = folder.path
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: resolved, isDirectory: &isDirectory) else {
            throw AgentFailure("A pasta \(resolved) não existe. Crie a pasta antes ou escolha outra.")
        }
        guard isDirectory.boolValue else {
            throw AgentFailure("\(resolved) é um arquivo, não uma pasta.")
        }

        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        let inside: [String]
        if resolved == homePath {
            inside = []
        } else if resolved.hasPrefix(homePath + "/") {
            inside = resolved.dropFirst(homePath.count + 1).split(separator: "/").map(String.init)
            if inside.first == "Library", !(inside.count >= 2 && cloudFolders.contains(inside[1])) {
                throw AgentFailure("O Downly não salva dentro da Biblioteca do Mac (\(homePath)/Library). Escolha outra pasta.")
            }
        } else if resolved.hasPrefix("/Volumes/") {
            inside = resolved.dropFirst("/Volumes/".count).split(separator: "/").map(String.init)
        } else {
            throw AgentFailure("O Downly só salva dentro de \(homePath) ou num disco em /Volumes.")
        }
        if inside.contains(where: { $0.hasPrefix(".") }) {
            throw AgentFailure("O Downly não salva em pastas ocultas. Escolha outra pasta.")
        }
        guard fileManager.isWritableFile(atPath: resolved) else {
            throw AgentFailure("O Downly não tem permissão para gravar em \(resolved).")
        }
        return folder
    }

    /// Pastas da Biblioteca onde ficam iCloud Drive e serviços de nuvem (Google Drive, Dropbox).
    static let cloudFolders: Set<String> = ["Mobile Documents", "CloudStorage"]

    /// Espaço livre para arquivos importantes no disco da pasta.
    public static func freeSpace(_ folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}
