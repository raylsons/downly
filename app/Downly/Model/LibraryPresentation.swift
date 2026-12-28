import Foundation

/// Uma seção de `6-baixados` ("Vídeos" ou "Músicas"), sem SwiftUI (testável).
struct LibrarySection: Equatable {
    let kind: MediaKind
    /// Do mais novo para o mais antigo.
    let records: [DownloadRecord]
    /// "2 vídeos", "1.597 músicas" (inclui os que sumiram do disco).
    let countText: String
    /// Soma dos arquivos que ainda estão no disco: "1,01 GB".
    let sizeText: String
    /// "2 vídeos · 1,01 GB".
    var summary: String { "\(countText) · \(sizeText)" }

    var title: String { kind == .video ? "Vídeos" : "Músicas" }
}

/// O que a tela de Baixados mostra.
struct LibraryPresentation: Equatable {
    /// Com as duas seções, cada uma começa com estas linhas, para uma não empurrar a outra para
    /// longe; "Mostrar todos" abre o resto.
    static let collapsedVideos = 4
    static let collapsedMusic = 6

    let videos: LibrarySection?
    let music: LibrarySection?

    init(records: [DownloadRecord], missing: Set<UUID>) {
        let sorted = records.sorted { $0.completedAt > $1.completedAt }
        func section(_ kind: MediaKind) -> LibrarySection? {
            let items = sorted.filter { $0.mediaKind == kind }
            guard !items.isEmpty else { return nil }
            let bytes = items.filter { !missing.contains($0.id) }.reduce(Int64(0)) { $0 + max(0, $1.byteCount) }
            return LibrarySection(kind: kind, records: items, countText: Wording.count(items.count, kind),
                                  sizeText: Formatting.bytes(bytes))
        }
        videos = section(.video)
        music = section(.music)
    }

    var isEmpty: Bool { videos == nil && music == nil }
    /// As duas seções existem: cada uma começa recolhida.
    var collapsesSections: Bool { videos != nil && music != nil }

    /// Itens à vista de uma seção.
    func visible(_ section: LibrarySection, expanded: Bool) -> [DownloadRecord] {
        guard collapsesSections, !expanded else { return section.records }
        let limit = section.kind == .video ? Self.collapsedVideos : Self.collapsedMusic
        return Array(section.records.prefix(limit))
    }

    /// "Mostrar todos os 12 vídeos", "Mostrar todas as 1.597 músicas", "Mostrar menos" ou nada.
    func toggleText(_ section: LibrarySection, expanded: Bool) -> String? {
        guard collapsesSections else { return nil }
        let limit = section.kind == .video ? Self.collapsedVideos : Self.collapsedMusic
        guard section.records.count > limit else { return nil }
        if expanded { return "Mostrar menos" }
        let all = section.kind == .video ? "todos os" : "todas as"
        return "Mostrar \(all) \(Wording.count(section.records.count, section.kind))"
    }

    // MARK: - Textos de um item

    /// Vídeo: "12:38 · 379 MB". Sem duração: só o tamanho.
    static func videoDetail(_ record: DownloadRecord) -> String {
        [record.duration.flatMap { $0 > 0 ? Formatting.duration($0) : nil }, Formatting.bytes(record.byteCount)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Música: o artista gravado; sem ele, o canal.
    static func musicSubtitle(_ record: DownloadRecord) -> String? {
        if let artist = record.artist, !artist.isEmpty { return artist }
        return record.channel
    }

    static let missingTitle = "Arquivo não encontrado"
    /// Linha de apoio de um item cujo arquivo sumiu.
    static func missingDetail(_ record: DownloadRecord) -> String {
        let folder = Preferences.displayName(of: record.fileURL.deletingLastPathComponent())
        return "Não está mais em \(folder): foi movido ou apagado"
    }

    /// Para o VoiceOver.
    static func spoken(_ record: DownloadRecord, isMissing: Bool) -> String {
        var parts = [record.title]
        if record.mediaKind == .music, let subtitle = musicSubtitle(record) { parts.append(subtitle) }
        if isMissing {
            parts.append(missingTitle)
        } else {
            if let duration = record.duration, duration > 0 { parts.append(Formatting.duration(duration)) }
            parts.append(Formatting.bytes(record.byteCount))
        }
        return parts.joined(separator: ", ")
    }

    /// Texto do item do menu que tira da lista, claro sobre o arquivo ficar.
    static let removeTitle = "Tirar da lista (o arquivo fica no Mac)"
}

extension DownloadRecord {
    var mediaKind: MediaKind { kind == .music ? .music : .video }
}
