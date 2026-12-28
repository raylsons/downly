import AppKit
import SwiftUI

/// Acesso à NSWindow por trás da cena SwiftUI, para o que o SwiftUI não
/// alcança: barra de título transparente com 52 de altura (os botões do
/// sistema ficam centralizados nela) e sem tela cheia.
struct WindowConfigurator: NSViewRepresentable {
    /// Chamado sempre que a janela muda de tela ou é configurada.
    var onWindow: @MainActor (NSWindow) -> Void = { _ in }

    func makeNSView(context: Context) -> ConfiguratorView {
        let view = ConfiguratorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ConfiguratorView, context: Context) {
        nsView.onWindow = onWindow
    }

    final class ConfiguratorView: NSView {
        var onWindow: @MainActor (NSWindow) -> Void = { _ in }
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DownlyWindowStyle.apply(to: window)
            if !(window is ScaledCaptureWindowMarker) { WindowCloseGuard.install(on: window) }
            onWindow(window)
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeScreenNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return }
                    self.onWindow(window)
                }
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if let observer {
                NotificationCenter.default.removeObserver(observer)
                self.observer = nil
            }
        }
    }
}

@MainActor
enum DownlyWindowStyle {
    static let toolbarIdentifier = NSToolbar.Identifier("com.downly.app.toolbar")

    static func apply(to window: NSWindow) {
        // Nos testes e nos roteiros de depuração, a janela não grava a posição ("NSWindow Frame
        // main") nas preferências reais.
        if AppEnvironment.isIsolated, !window.frameAutosaveName.isEmpty {
            window.setFrameAutosaveName("")
        }
        window.title = "Downly"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.styleMask.remove(.resizable)
        // Uma barra de ferramentas vazia no estilo unificado dá à barra de
        // título os 52 pontos do desenho, com os botões do sistema centrados.
        if window.toolbar?.identifier != toolbarIdentifier {
            let toolbar = NSToolbar(identifier: toolbarIdentifier)
            toolbar.allowsUserCustomization = false
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
        }
        window.toolbarStyle = .unified
        window.collectionBehavior.insert(.fullScreenNone)
        window.collectionBehavior.remove(.fullScreenPrimary)
        window.isMovableByWindowBackground = false
        window.backgroundColor = ColorToken.window.nsColor
        window.standardWindowButton(.zoomButton)?.isEnabled = false
    }

    /// Início do conteúdo da barra: 14 depois do último botão do sistema, como
    /// no desenho (no mínimo 80). Os botões mudam de tamanho entre versões do
    /// macOS, por isso a medida é feita na janela real.
    static func barContentLeading(in window: NSWindow) -> CGFloat {
        guard let zoom = window.standardWindowButton(.zoomButton) else { return Metrics.topBarFieldLeading }
        let maxX = zoom.convert(zoom.bounds, to: nil).maxX
        return max(Metrics.topBarFieldLeading, (maxX + 14).rounded())
    }
}

/// Janelas que só existem para capturas (modo de depuração) não recebem a
/// guarda de fechamento.
protocol ScaledCaptureWindowMarker {}
