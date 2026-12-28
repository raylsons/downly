import DownlyCore
import Foundation

/// O que a tela mostra de um download, além do que a fila do núcleo guarda.
struct DownloadMetadata: Codable, Hashable, Sendable {
    var videoID: String
    var title: String
    var channel: String?
    var duration: TimeInterval?
    var thumbnailURL: URL?
    /// "1080p".
    var qualityLabel: String
    /// Tamanho mostrado na prévia (pode ser estimado ou faltar).
    var expectedSize: SizeEstimate?
    /// Nome da pasta de destino como o Finder mostra.
    var folderName: String
    var willConvert: Bool
    /// Vídeo ou música. `nil` nas filas gravadas pela fase 2, que só baixava vídeo.
    var kind: MediaKind? = nil
    /// Artista (música), para a linha de apoio.
    var artist: String? = nil
    /// Álbum (música avulsa), para o registro.
    var album: String? = nil
    /// A playlist de onde o item veio, para a fila agrupada.
    var group: DownloadGroupInfo? = nil
    /// De onde veio. `nil` nas filas da versão 1.0, que só baixava do YouTube.
    var site: VideoSite? = nil

    var mediaKind: MediaKind { kind ?? .video }
    var source: VideoSite { site ?? .youtube }
}

/// Grupo de downloads de uma mesma playlist.
struct DownloadGroupInfo: Codable, Hashable, Sendable {
    var id: UUID
    /// Nome da playlist.
    var title: String
}

/// Um download não terminado, gravado para continuar depois de reabrir.
struct PendingDownload: Codable, Hashable, Sendable {
    var item: QueueItem
    var metadata: DownloadMetadata
}

/// Grava e lê `fila.json`. Arquivo pequeno, escrito de forma atômica.
///
/// Leitura item a item: um item que esta versão não entende (de uma versão mais nova ou mais
/// velha do app, ou arquivo estragado) não derruba os outros. Regra para o que não pôde ser lido:
///
/// - O arquivo inteiro vai para `fila-ilegivel-<data>.json`, ao lado, antes de a fila ser
///   regravada só com o que deu para ler.
/// - Na abertura em que algo não pôde ser lido, nenhum parcial é apagado.
/// - Parciais cujo id aparece numa cópia ilegível ficam enquanto a cópia existir.
/// - Cada cópia dura 30 dias, e ficam no máximo as 5 mais novas. Depois disso a cópia é apagada e
///   os parciais dela, sem dono, saem na próxima abertura em que a fila for lida por inteiro.
struct PendingDownloadsStore: Sendable {
    let url: URL

    /// Quanto tempo uma cópia de `fila.json` ilegível fica guardada.
    static let backupLifetime: TimeInterval = 30 * 24 * 60 * 60
    /// Quantas cópias ilegíveis ficam, no máximo (as mais novas).
    static let maximumBackups = 5
    static let backupPrefix = "fila-ilegivel-"

    struct LoadReport: Sendable {
        var items: [PendingDownload]
        /// O arquivo existe, mas não deu para ler tudo (um item, vários ou o arquivo inteiro).
        var hasUnreadable: Bool
    }

    /// Um item da lista, ou `nil` se esta versão não consegue lê-lo.
    private struct LossyItem: Decodable {
        let value: PendingDownload?
        init(from decoder: any Decoder) throws {
            value = try? PendingDownload(from: decoder)
        }
    }

    func load() -> [PendingDownload] {
        loadReport().items
    }

    /// Lê item a item; diz se algo ficou de fora.
    func loadReport() -> LoadReport {
        guard FileManager.default.fileExists(atPath: url.path) else { return LoadReport(items: [], hasUnreadable: false) }
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([LossyItem].self, from: data)
        else { return LoadReport(items: [], hasUnreadable: true) }
        let items = list.compactMap(\.value)
        return LoadReport(items: items, hasUnreadable: items.count != list.count)
    }

    /// Guarda uma cópia de `fila.json` como está, antes de a fila ser regravada.
    @discardableResult
    func backUpUnreadable(now: Date = Date()) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let folder = url.deletingLastPathComponent()
        var target = folder.appending(path: "\(Self.backupPrefix)\(formatter.string(from: now)).json")
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appending(path: "\(Self.backupPrefix)\(formatter.string(from: now))-\(n).json")
            n += 1
        }
        do {
            try FileManager.default.copyItem(at: url, to: target)
            return target
        } catch {
            NSLog("Downly: não foi possível guardar a cópia da fila ilegível: \(error)")
            return nil
        }
    }

    /// Cópias ilegíveis guardadas, da mais nova para a mais velha.
    func backups() -> [URL] {
        let folder = url.deletingLastPathComponent()
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        func created(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        }
        return entries
            .filter { $0.lastPathComponent.hasPrefix(Self.backupPrefix) && $0.pathExtension == "json" }
            .map { (url: $0, date: created($0)) }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.lastPathComponent > $1.url.lastPathComponent }
            .map(\.url)
    }

    /// Apaga as cópias com mais de 30 dias e as que passam das 5 mais novas.
    func pruneBackups(now: Date = Date()) {
        for (index, backup) in backups().enumerated() {
            let created = (try? backup.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
            if index >= Self.maximumBackups || now.timeIntervalSince(created) > Self.backupLifetime {
                try? FileManager.default.removeItem(at: backup)
            }
        }
    }

    /// Ids de itens citados nas cópias ilegíveis (qualquer texto com formato de UUID, mesmo que o
    /// JSON esteja estragado): os parciais deles ficam enquanto a cópia existir.
    func idsInBackups() -> Set<UUID> {
        var ids: Set<UUID> = []
        let pattern = /[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/
        for backup in backups() {
            guard let data = try? Data(contentsOf: backup) else { continue }
            let text = String(decoding: data, as: UTF8.self)
            for match in text.matches(of: pattern) {
                if let id = UUID(uuidString: String(match.output)) { ids.insert(id) }
            }
        }
        return ids
    }

    func save(_ items: [PendingDownload]) {
        do {
            if items.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                return
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(items).write(to: url, options: .atomic)
        } catch {
            NSLog("Downly: não foi possível gravar a fila: \(error)")
        }
    }

    /// Apaga as pastas de parciais que não pertencem a nenhum item guardado.
    /// Só toca em pastas cujo nome é um UUID (as que o núcleo cria).
    static func removeOrphanPartials(in folder: URL, keeping ids: Set<UUID>) -> [UUID] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        var removed: [UUID] = []
        for entry in entries {
            guard let id = UUID(uuidString: entry.lastPathComponent), !ids.contains(id),
                  (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { continue }
            if (try? fm.removeItem(at: entry)) != nil { removed.append(id) }
        }
        return removed
    }
}
