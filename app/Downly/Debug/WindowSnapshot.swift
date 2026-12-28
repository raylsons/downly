#if DEBUG
import AppKit
import SwiftUI

/// Salva a janela do Downly em PNG 2x sem pedir permissão de gravação de tela:
/// o app desenha a própria hierarquia de views num bitmap. Junto do PNG vai
/// um `.json` com o diagnóstico (fonte, posição dos botões do sistema e quem
/// recebe o clique na engrenagem).
@MainActor
enum WindowSnapshot {
    /// Captura a janela real do app (para conferir os diagnósticos) ou, se a
    /// tela for 1x, uma cópia dela numa janela fora da tela que desenha em 2x.
    static func capture(
        content: AnyView, size hint: NSSize, to url: URL, includeChrome: Bool,
        appearance: NSAppearance? = nil, fast: Bool = false, writesDiagnostics: Bool = true,
        windowTitle: String? = nil, prepare: (@MainActor (NSWindow) async -> Void)? = nil
    ) async {
        let window = ScaledCaptureWindow(
            contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: hint),
            styleMask: includeChrome ? [.titled, .closable, .miniaturizable, .fullSizeContentView] : [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        // Invisível e fora da tela: o usuário não vê nada piscar.
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        if let appearance { window.appearance = appearance }
        let host = NSHostingView(rootView: content)
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        window.contentView = host
        if let windowTitle {
            // Janela comum do sistema (Ajustes), com título.
            window.title = windowTitle
        } else if includeChrome {
            DownlyWindowStyle.apply(to: window)
        }
        window.orderFrontRegardless()
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        // Dá tempo para o SwiftUI medir o conteúdo e ajustar a janela.
        try? await Task.sleep(for: .milliseconds(fast ? 120 : 300))
        let fitting = host.fittingSize
        if fitting.width > 0, fitting.height > 0 {
            window.setContentSize(fitting)
        }
        if let prepare { await prepare(window) }
        try? await Task.sleep(for: .milliseconds(fast ? 180 : 500))
        window.displayIfNeeded()
        defer { window.close() }
        guard let view = includeChrome ? (window.contentView?.superview ?? window.contentView) : window.contentView,
              let data = pngData(of: view, scale: 2)
        else {
            NSLog("Downly: falha ao renderizar a janela")
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            guard writesDiagnostics else { return }
            var report = diagnostics(for: window)
            if let real = NSApp.windows.first(where: { $0 !== window && $0.contentView != nil }) {
                report["realWindow"] = diagnostics(for: real)
            }
            let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try json.write(to: url.deletingPathExtension().appendingPathExtension("json"))
        } catch {
            NSLog("Downly: falha ao salvar a captura: \(error)")
        }
    }

    static func pngData(of view: NSView, scale: CGFloat) -> Data? {
        let bounds = view.bounds
        guard let blank = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(bounds.width * scale),
            pixelsHigh: Int(bounds.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
            // Marca o bitmap como sRGB antes de desenhar, para as cores saírem
            // iguais aos tokens e comparáveis com `design/telas/`.
            let rep = blank.retagging(with: .sRGB)
        else { return nil }
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func diagnostics(for window: NSWindow) -> [String: Any] {
        var report: [String: Any] = [
            "windowContentSize": [window.contentLayoutRect.width, window.frame.height],
            "windowFrame": NSStringFromRect(window.frame),
            "appearance": window.effectiveAppearance.name.rawValue,
            "quicksandAvailable": FontRegistry.isQuicksandAvailable,
            "backingScale": window.backingScaleFactor,
        ]
        var fonts: [String: Any] = [:]
        for weight in QuicksandWeight.allCases {
            let font = Typography.nsFont(13, weight)
            let variation = (CTFontCopyVariation(font) as? [NSNumber: NSNumber])?.values.first?.doubleValue
            fonts[weight.postScriptName] = [
                "family": font.familyName ?? "?",
                "wght": variation ?? -1,
                "widthOfDownloads": NSAttributedString(string: "Downloads 0123", attributes: [.font: font]).size().width,
            ]
        }
        report["fonts"] = fonts
        if let frameView = window.contentView?.superview {
            var buttons: [String: String] = [:]
            for (name, type) in [("fechar", NSWindow.ButtonType.closeButton), ("minimizar", .miniaturizeButton), ("zoom", .zoomButton)] {
                if let button = window.standardWindowButton(type) {
                    let rect = button.convert(button.bounds, to: nil)
                    // Em coordenadas a partir do topo da janela.
                    let fromTop = NSRect(x: rect.minX, y: frameView.bounds.height - rect.maxY, width: rect.width, height: rect.height)
                    buttons[name] = NSStringFromRect(fromTop)
                }
            }
            report["windowButtonsFromTop"] = buttons
            // Quem recebe o clique na engrenagem (centro em x = 538, y = 26 a partir do topo).
            // hitTest recebe o ponto no sistema do pai da view.
            func hit(_ xFromLeft: CGFloat, _ yFromTop: CGFloat) -> String {
                let inWindow = NSPoint(x: xFromLeft, y: window.frame.height - yFromTop)
                let inSuperview = frameView.superview?.convert(inWindow, from: nil) ?? inWindow
                return frameView.hitTest(inSuperview).map { String(describing: type(of: $0)) } ?? "nil"
            }
            report["hitTestAtGear"] = hit(538, 26)
            report["hitTestAtBarCenter"] = hit(300, 26)
            report["hitTestAtContent"] = hit(280, 200)
            var lines: [String] = []
            func walk(_ view: NSView, _ depth: Int) {
                guard depth < 7 else { return }
                let rect = view.convert(view.bounds, to: nil)
                lines.append(String(repeating: "  ", count: depth) + "\(type(of: view)) \(NSStringFromRect(rect))")
                view.subviews.forEach { walk($0, depth + 1) }
            }
            walk(frameView, 0)
            report["viewTree"] = lines
        }
        return report
    }
}
/// Janela que desenha em 2x mesmo numa tela 1x, só para as capturas.
final class ScaledCaptureWindow: NSWindow, ScaledCaptureWindowMarker {
    override var backingScaleFactor: CGFloat { 2 }
}
#endif
