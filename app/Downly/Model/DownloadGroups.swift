import DownlyCore
import Foundation

/// Os downloads de uma playlist, juntos na fila (`5-baixando`).
struct DownloadGroup: Identifiable, Equatable {
    let id: UUID
    let title: String
    let kind: MediaKind
    var items: [DownloadItem]

    /// Agrupa mantendo a ordem em que cada grupo aparece pela primeira vez.
    static func groups(in downloads: [DownloadItem]) -> [DownloadGroup] {
        var order: [UUID] = []
        var byID: [UUID: DownloadGroup] = [:]
        for item in downloads {
            guard let info = item.metadata.group else { continue }
            if byID[info.id] == nil {
                order.append(info.id)
                byID[info.id] = DownloadGroup(id: info.id, title: info.title, kind: item.metadata.mediaKind, items: [])
            }
            byID[info.id]?.items.append(item)
        }
        return order.compactMap { byID[$0] }
    }
}

/// Textos e ações do grupo, sem SwiftUI (testável).
struct GroupPresentation: Equatable {
    /// Linhas à vista com o grupo fechado.
    static let collapsedRows = 3

    let readyCount: Int
    let total: Int
    /// "1 de 6 músicas prontas".
    let readyText: String
    /// Itens mostrados: todos, com o grupo aberto; senão uma janela de três em
    /// volta do que está andando (o último pronto, o atual e o próximo).
    let visibleItems: [DownloadItem]
    let hiddenCount: Int
    /// "Mais 3 músicas na fila", "Mostrar mais 3 músicas" ou "Mostrar menos".
    let toggleText: String?

    let canPause: Bool
    let canResume: Bool
    let canRetry: Bool
    let canCancel: Bool
    /// Nada mais vai andar: pode sair da lista.
    let isFinished: Bool

    init(_ group: DownloadGroup, isExpanded: Bool) {
        let items = group.items
        let kind = group.kind
        total = items.count
        readyCount = items.filter { if case .completed = $0.state { true } else { false } }.count
        readyText = Wording.readyOf(readyCount, total: total, kind)

        if isExpanded || items.count <= Self.collapsedRows {
            visibleItems = items
            hiddenCount = 0
            toggleText = items.count > Self.collapsedRows ? "Mostrar menos" : nil
        } else {
            let firstPending = items.firstIndex { if case .completed = $0.state { false } else { true } }
            var start = max(0, (firstPending ?? items.count) - 1)
            start = min(start, items.count - Self.collapsedRows)
            let window = Array(items[start..<(start + Self.collapsedRows)])
            visibleItems = window
            hiddenCount = items.count - window.count
            let hidden = items[..<start] + items[(start + Self.collapsedRows)...]
            let allWaiting = hidden.allSatisfy { if case .waiting = $0.state { true } else { false } }
            toggleText = allWaiting
                ? "Mais \(Wording.count(hiddenCount, kind)) na fila"
                : "Mostrar mais \(Wording.count(hiddenCount, kind))"
        }

        canPause = items.contains { $0.state.isActive }
        canResume = items.contains { if case .paused = $0.state { true } else { false } }
        canRetry = items.contains { if case .failed = $0.state { true } else { false } }
        canCancel = items.contains {
            switch $0.state {
            case .completed, .cancelled: false
            default: true
            }
        }
        isFinished = items.allSatisfy(\.state.isFinished)
    }
}
