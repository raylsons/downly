import AppKit
import CoreTransferable
import UniformTypeIdentifiers

/// De onde o app lê um link: área de transferência (botão Colar e ⌘V) e
/// arraste sobre a janela.
@MainActor
protocol PasteboardReading {
    /// Texto do link copiado, se houver. URLs têm prioridade sobre texto.
    func linkText() -> String?
}

/// Lê a área de transferência geral do sistema.
struct SystemPasteboard: PasteboardReading {
    func linkText() -> String? {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
           let url = urls.first(where: { !$0.isFileURL }) {
            return url.absoluteString
        }
        return pasteboard.string(forType: .string)
    }
}

/// Item arrastado sobre a janela: uma URL (de um navegador, por exemplo) ou
/// texto puro com o link.
struct DroppedLink: Transferable, Sendable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in DroppedLink(text: url.absoluteString) })
        ProxyRepresentation(importing: { (text: String) in DroppedLink(text: text) })
    }
}
