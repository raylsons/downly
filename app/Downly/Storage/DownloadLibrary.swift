import DownlyCore
import Foundation

/// Registro de um item concluído: a base da tela `6-baixados`.
struct DownloadRecord: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case video
        case music
    }

    let id: UUID
    var kind: Kind
    var title: String
    var channel: String?
    var duration: TimeInterval?
    /// Tamanho real do arquivo em disco.
    var byteCount: Int64
    /// Caminho do arquivo final.
    var filePath: String
    var completedAt: Date
    /// Miniatura guardada em `Baixados/Miniaturas`, se deu para baixar.
    var thumbnailPath: String?
    /// ID do vídeo no site de origem.
    var videoID: String?
    /// "1080p", "M4A".
    var formatLabel: String?
    /// Artista gravado no arquivo (música).
    var artist: String? = nil
    /// Álbum gravado no arquivo (música).
    var album: String? = nil
    /// Link que foi baixado (fase 4). Os registros das fases 2 e 3 não têm: o link sai do `videoID`.
    var sourceURL: String? = nil

    var fileURL: URL { URL(fileURLWithPath: filePath) }

    /// O link original, para "Copiar link original". Só endereços que o Downly reconhece.
    var originalLink: URL? {
        if let sourceURL { return VideoLink.parse(sourceURL)?.url }
        guard let videoID, YouTubeIDs.isVideoID(videoID) else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=\(videoID)")
    }
}

/// O que a leitura do registro encontrou.
struct LibraryLoadReport: Sendable, Equatable {
    var records: [DownloadRecord]
    /// O arquivo estava no formato das fases 2 e 3 (lista solta, sem versão).
    var migratedFromVersion1 = false
    /// Parte (ou tudo) não pôde ser lida: o arquivo original foi copiado para cá antes de seguir.
    var backup: URL?
    /// Itens descartados por estarem ilegíveis.
    var unreadableCount = 0
}

/// Lista dos concluídos em `Baixados/registro.json`.
///
/// Formato atual (versão 2): `{"versao": 2, "itens": [...]}`. As fases 2 e 3 gravavam a lista
/// solta; ela é lida igual e regravada no formato novo na próxima mudança. Um arquivo que não dá
/// para ler inteiro nunca derruba o app nem é apagado: ele é copiado para
/// `registro-ilegivel-<data>.json` ao lado, os itens que dá para ler ficam e o app segue.
actor DownloadLibrary {
    static let currentVersion = 2

    let url: URL
    private var cache: [DownloadRecord]?

    init(url: URL) {
        self.url = url
    }

    func load() -> [DownloadRecord] {
        loadReport().records
    }

    /// Lê o registro (uma vez; depois vem da memória), migra e guarda cópia do que estiver ilegível.
    func loadReport() -> LibraryLoadReport {
        if let cache { return LibraryLoadReport(records: cache) }
        let report = Self.read(url)
        cache = report.records
        if report.backup != nil {
            // O original já tem cópia: grava o que deu para ler, para não copiar de novo a cada abertura.
            write(report.records)
        }
        return report
    }

    func append(_ record: DownloadRecord) {
        var records = loadReport().records
        records.removeAll { $0.id == record.id }
        records.append(record)
        cache = records
        write(records)
    }

    /// Tira registros da lista. Os arquivos baixados não são tocados.
    func remove(_ ids: Set<UUID>) {
        var records = loadReport().records
        let before = records.count
        records.removeAll { ids.contains($0.id) }
        guard records.count != before else { return }
        cache = records
        write(records)
    }

    /// Esquece a cópia na memória (o arquivo pode ter mudado por fora).
    func invalidate() {
        cache = nil
    }

    // MARK: - Leitura

    private struct Envelope: Codable {
        var versao: Int
        var itens: [DownloadRecord]
    }

    /// Um item que pode estar estragado sem estragar a lista inteira.
    private struct Lenient: Decodable {
        let record: DownloadRecord?
        init(from decoder: any Decoder) throws {
            record = try? DownloadRecord(from: decoder)
        }
    }

    private struct LenientEnvelope: Decodable {
        var itens: [Lenient]
    }

    static func read(_ url: URL) -> LibraryLoadReport {
        guard let data = try? Data(contentsOf: url) else { return LibraryLoadReport(records: []) }
        if let envelope = try? decoder.decode(Envelope.self, from: data) {
            return LibraryLoadReport(records: envelope.itens)
        }
        if let list = try? decoder.decode([DownloadRecord].self, from: data) {
            return LibraryLoadReport(records: list, migratedFromVersion1: true)
        }
        // Daqui em diante algo se perde: primeiro a cópia, depois o que dá para salvar.
        let backup = makeBackup(of: url)
        var salvaged: [Lenient] = []
        var migrated = false
        if let envelope = try? decoder.decode(LenientEnvelope.self, from: data) {
            salvaged = envelope.itens
        } else if let list = try? decoder.decode([Lenient].self, from: data) {
            salvaged = list
            migrated = true
        }
        let records = salvaged.compactMap(\.record)
        NSLog("Downly: registro de baixados ilegível; cópia em \(backup?.path ?? "(falhou)"), \(records.count) itens lidos")
        return LibraryLoadReport(
            records: records, migratedFromVersion1: migrated, backup: backup,
            unreadableCount: salvaged.isEmpty ? 0 : salvaged.count - records.count
        )
    }

    private static func makeBackup(of url: URL) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let stamp = formatter.string(from: Date())
        let folder = url.deletingLastPathComponent()
        var candidate = folder.appending(path: "registro-ilegivel-\(stamp).json")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: "registro-ilegivel-\(stamp)-\(n).json")
            n += 1
        }
        do {
            try FileManager.default.copyItem(at: url, to: candidate)
            return candidate
        } catch {
            NSLog("Downly: não foi possível copiar o registro ilegível: \(error)")
            return nil
        }
    }

    // MARK: - Escrita

    private func write(_ records: [DownloadRecord]) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try Self.encoder.encode(Envelope(versao: Self.currentVersion, itens: records))
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("Downly: não foi possível gravar o registro de baixados: \(error)")
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Conferência de ID de vídeo sem depender do núcleo (11 caracteres de base64 de URL).
enum YouTubeIDs {
    static func isVideoID(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}
