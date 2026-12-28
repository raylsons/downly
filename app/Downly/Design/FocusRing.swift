import AppKit
import Observation
import SwiftUI

/// Se o anel de foco aparece: só quando a pessoa está usando o teclado (Tab, setas, Espaço,
/// Enter), como o `:focus-visible` da web. Um clique esconde o anel de novo; a próxima tecla de
/// navegação o traz de volta.
@Observable
@MainActor
final class KeyboardFocus {
    static let shared = KeyboardFocus()

    /// A última interação foi pelo teclado.
    private(set) var isKeyboardActive = false
    #if DEBUG
    /// Capturas e testes: o anel aparece mesmo sem tecla.
    var forcesVisible = false
    #endif

    @ObservationIgnored private var monitor: Any?

    var showsRing: Bool {
        #if DEBUG
        if forcesVisible { return true }
        #endif
        return isKeyboardActive
    }

    /// Começa a observar teclado e mouse da janela do app (só eventos do próprio app).
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { event in
            MainActor.assumeIsolated { KeyboardFocus.shared.observe(event) }
            return event
        }
    }

    func observe(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            // Atalhos com ⌘ não mexem no foco.
            if !event.modifierFlags.contains(.command) { setKeyboardActive(true) }
        default:
            setKeyboardActive(false)
        }
    }

    func setKeyboardActive(_ value: Bool) {
        if isKeyboardActive != value { isKeyboardActive = value }
    }
}

/// Anel de foco coral (token `accentStroke`, com 3:1 sobre o fundo) para os componentes
/// próprios, só no uso pelo teclado. O anel do sistema fica desligado para não aparecerem dois.
struct FocusRing<S: InsettableShape>: ViewModifier {
    let shape: S
    /// Mostra o anel por outro motivo que não o foco do próprio botão (opção marcada de um grupo
    /// com o foco). `nil` usa o foco do ancestral focável mais próximo.
    var isActive: Bool?
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        let visible = (isActive ?? isFocused) && KeyboardFocus.shared.showsRing
        content
            .overlay {
                shape
                    .inset(by: -(Metrics.focusRingGap + Metrics.focusRingWidth / 2))
                    .stroke(Palette.accentStroke, lineWidth: Metrics.focusRingWidth)
                    .opacity(visible ? 1 : 0)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func downlyFocusRing<S: InsettableShape>(_ shape: S, isActive: Bool? = nil) -> some View {
        modifier(FocusRing(shape: shape, isActive: isActive))
    }
}
