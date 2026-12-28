import SwiftUI

/// Ícone (SF Symbol) e texto lado a lado, com o ícone em tamanho fixo.
struct IconLabel: View {
    let title: String
    let systemImage: String
    var iconSize: CGFloat = 14
    var spacing: CGFloat = 10

    var body: some View {
        HStack(spacing: spacing) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .accessibilityHidden(true)
            Text(title)
        }
    }

    /// Ícone e espaço do botão principal (Baixar vídeo), medidos em `componentes.png`.
    static func primary(_ title: String, systemImage: String) -> IconLabel {
        IconLabel(title: title, systemImage: systemImage, iconSize: 13, spacing: 9)
    }

    /// Ícone e espaço do botão secundário (Mostrar no Finder).
    static func secondary(_ title: String, systemImage: String) -> IconLabel {
        IconLabel(title: title, systemImage: systemImage, iconSize: 12.5, spacing: 5)
    }
}

// MARK: - Teclado

/// Enter também aciona o botão com o foco do teclado (o Espaço o sistema já trata). Os estilos
/// do Downly passam por aqui: o desenho fica num `ButtonStyle` e o botão continua nativo para
/// o foco e o VoiceOver.
struct KeyActivatedStyle<Look: ButtonStyle>: PrimitiveButtonStyle {
    let look: Look

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(look)
            .onKeyPress(.return) {
                configuration.trigger()
                return .handled
            }
    }
}

/// O `.plain` do sistema com Enter, para botões que desenham tudo no rótulo (opções, linhas).
struct PlainKeyButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(.plain)
            .onKeyPress(.return) {
                configuration.trigger()
                return .handled
            }
    }
}

extension PrimitiveButtonStyle where Self == PlainKeyButtonStyle {
    /// `.plain` com Enter.
    static var plainKey: PlainKeyButtonStyle { PlainKeyButtonStyle() }
}

// MARK: - Botão principal

/// Botão principal com o degradê coral → âmbar e texto azul-marinho.
/// `.regular` tem 40 de altura (Baixar vídeo); `.compact` tem 34 e vai dentro
/// do campo grande da tela inicial (Colar).
struct PrimaryButtonStyle: PrimitiveButtonStyle {
    enum Size { case regular, compact }
    var size: Size = .regular

    func makeBody(configuration: Configuration) -> some View {
        KeyActivatedStyle(look: PrimaryButtonLook(size: size)).makeBody(configuration: configuration)
    }
}

private struct PrimaryButtonLook: ButtonStyle {
    let size: PrimaryButtonStyle.Size

    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration, size: size)
    }
}

private struct PrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: PrimaryButtonStyle.Size

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var shape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: size == .regular ? Metrics.primaryButtonRadius : Metrics.secondaryButtonRadius,
            style: .circular
        )
    }

    var body: some View {
        configuration.label
            .font(size == .regular ? Typography.primaryButton : Typography.bodyBold)
            .foregroundStyle(Palette.onAccent)
            .padding(.leading, size == .regular ? 20 : 16)
            .padding(.trailing, size == .regular ? 18 : 14)
            .frame(height: size == .regular ? Metrics.primaryButtonHeight : Metrics.pasteButtonHeight)
            .background(Palette.accentGradient, in: shape)
            .overlay {
                // Clareia no hover e escurece ao pressionar, sem trocar a cor do degradê.
                shape.fill(configuration.isPressed ? Color.black.opacity(0.08)
                    : Color.white.opacity(isHovered && isEnabled ? 0.12 : 0))
            }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(shape)
            .pressScale(configuration.isPressed, reduceMotion: reduceMotion)
            .animation(Motion.fast, value: isHovered)
            .animation(Motion.fast, value: configuration.isPressed)
            .onHover { isHovered = $0 }
            .downlyFocusRing(shape)
    }
}

// MARK: - Botão secundário

/// Botão secundário: fundo `campo`, 32 de altura, raio 8.
struct SecondaryButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        KeyActivatedStyle(look: SecondaryButtonLook()).makeBody(configuration: configuration)
    }
}

private struct SecondaryButtonLook: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SecondaryButtonBody(configuration: configuration)
    }
}

private struct SecondaryButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private let shape = RoundedRectangle(cornerRadius: Metrics.secondaryButtonRadius, style: .circular)

    var body: some View {
        configuration.label
            .font(Typography.bodySemibold)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: Metrics.secondaryButtonHeight)
            .background(Palette.field, in: shape)
            .overlay {
                shape.fill(Palette.ink.opacity(configuration.isPressed ? 0.10 : (isHovered && isEnabled ? 0.05 : 0)))
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
            .pressScale(configuration.isPressed, reduceMotion: reduceMotion)
            .animation(Motion.fast, value: isHovered)
            .animation(Motion.fast, value: configuration.isPressed)
            .onHover { isHovered = $0 }
            .downlyFocusRing(shape)
    }
}

// MARK: - Botões de ícone

/// Botão redondo de ícone (pausar, cancelar): 34 de diâmetro, fundo `campo`.
struct RoundIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    /// Dica do VoiceOver; sem ela, a dica do mouse (que repete o nome) não é lida.
    var hint: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
        }
        .buttonStyle(IconButtonStyle(shape: .round))
        .focusEffectDisabled()
        .help(accessibilityLabel)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityHint(Text(hint))
    }
}

/// Botão de ícone sem fundo (engrenagem, ×), com fundo sutil no hover.
struct PlainIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var size: CGFloat = Metrics.topBarGearSize
    var iconSize: CGFloat = 15
    /// Dica do VoiceOver; sem ela, a dica do mouse (que repete o nome) não é lida.
    var hint: String = ""
    /// Dica do mouse, quando diz mais que o nome ("Ajustes (⌘,)").
    var tooltip: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .frame(width: size, height: size)
        }
        .buttonStyle(IconButtonStyle(shape: .plain))
        .focusEffectDisabled()
        .help(tooltip ?? accessibilityLabel)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityHint(Text(hint))
    }
}

struct IconButtonStyle: PrimitiveButtonStyle {
    enum Kind { case round, plain }
    let shape: Kind

    func makeBody(configuration: Configuration) -> some View {
        KeyActivatedStyle(look: IconButtonLook(kind: shape)).makeBody(configuration: configuration)
    }
}

private struct IconButtonLook: ButtonStyle {
    let kind: IconButtonStyle.Kind

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, kind: kind)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: IconButtonStyle.Kind

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = Circle()
        let base: Color = kind == .round ? Palette.field : .clear
        let overlayOpacity: Double = configuration.isPressed ? 0.12 : (isHovered && isEnabled ? 0.06 : 0)
        configuration.label
            .foregroundStyle(kind == .round ? Palette.ink : Palette.secondaryInk)
            .frame(
                width: kind == .round ? Metrics.roundButtonSize : nil,
                height: kind == .round ? Metrics.roundButtonSize : nil
            )
            .background(base, in: shape)
            .overlay { shape.fill(Palette.ink.opacity(overlayOpacity)) }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(shape)
            .pressScale(configuration.isPressed, reduceMotion: reduceMotion, amount: 0.94)
            .animation(Motion.fast, value: isHovered)
            .animation(Motion.fast, value: configuration.isPressed)
            .onHover { isHovered = $0 }
            .downlyFocusRing(shape)
    }
}
