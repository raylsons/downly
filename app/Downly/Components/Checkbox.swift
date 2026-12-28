import SwiftUI

/// Caixa de seleção 18×18, raio 5. Marcada: coral com o visto azul-marinho.
/// Use como `Toggle(…).toggleStyle(CheckboxToggleStyle())`; o rótulo do
/// Toggle vira o nome no VoiceOver e pode ficar oculto com `.labelsHidden()`.
struct CheckboxToggleStyle: ToggleStyle {
    /// Espaço entre a caixa e o rótulo (12 na linha da playlist).
    var spacing: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        CheckboxBody(configuration: configuration, spacing: spacing)
    }
}

private struct CheckboxBody: View {
    let configuration: ToggleStyleConfiguration
    let spacing: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.labelsVisibility) private var labelsVisibility
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.checkboxRadius, style: .circular)
        Button {
            withAnimation(Motion.animation(Motion.fast, reduceMotion: reduceMotion)) {
                configuration.isOn.toggle()
            }
        } label: {
            HStack(spacing: spacing) {
                ZStack {
                    if configuration.isOn {
                        shape.fill(Palette.accent)
                        shape.strokeBorder(Palette.accentStroke, lineWidth: 1)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Palette.onAccent)
                    } else {
                        shape.fill(isHovered && isEnabled ? Palette.bar : Palette.window)
                        shape.strokeBorder(Palette.secondaryInk, lineWidth: 1.5)
                    }
                }
                .frame(width: Metrics.checkboxSize, height: Metrics.checkboxSize)
                .downlyFocusRing(shape)
                if labelsVisibility != .hidden {
                    configuration.label
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainKey)
        .focusEffectDisabled()
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { isHovered = $0 }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}
