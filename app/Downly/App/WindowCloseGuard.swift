import AppKit

/// O Downly tem uma janela só: fechá-la é sair. Este delegate fica na frente do
/// delegate do SwiftUI e troca o fechamento por um pedido de saída, que passa
/// pelo aviso de download em andamento; se o usuário desistir, a janela fica
/// aberta. Todo o resto é repassado ao delegate original.
final class WindowCloseGuard: NSObject, NSWindowDelegate {
    private weak var original: (any NSWindowDelegate)?

    private init(original: (any NSWindowDelegate)?) {
        self.original = original
    }

    /// Guardas instaladas, por janela (o `delegate` da janela é fraco).
    @MainActor private static var guards: [ObjectIdentifier: WindowCloseGuard] = [:]

    @MainActor
    static func install(on window: NSWindow) {
        if window.delegate is WindowCloseGuard { return }
        let guardDelegate = WindowCloseGuard(original: window.delegate)
        guards[ObjectIdentifier(window)] = guardDelegate
        window.delegate = guardDelegate
    }

    @MainActor
    static func isInstalled(on window: NSWindow) -> Bool {
        window.delegate is WindowCloseGuard
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original, original.responds(to: aSelector) { return original }
        return super.forwardingTarget(for: aSelector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if AppEnvironment.isRunningTests {
            return original?.windowShouldClose?(sender) ?? true
        }
        AppTermination.request()
        return false
    }
}

/// Pedido de saída agendado no run loop, fora de qualquer bloco da fila
/// principal. Com `.terminateLater`, o AppKit roda um laço aninhado esperando a
/// resposta; se o pedido viesse de dentro de uma tarefa da fila principal, a
/// pausa da fila (que também roda nela) nunca andaria.
@MainActor
enum AppTermination {
    static func request() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }
}
