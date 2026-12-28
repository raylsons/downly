import SwiftUI

/// Campo de link da barra superior: 32 de altura, raio 9, fundo `campo`,
/// ícone de link e × para limpar quando tem texto.
struct BarLinkField: View {
    @Binding var text: String
    var placeholder: String = "Cole um link de vídeo"
    var focus: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onClear: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.linkFieldRadius, style: .circular)
        HStack(spacing: 8) {
            Image(systemName: "link")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField(text: $text, prompt: Text(placeholder).foregroundStyle(Palette.secondaryInk)) {
                Text("Link do vídeo")
            }
            .textFieldStyle(.plain)
            .font(Typography.body)
            .truncatedWhenIdle(text, isFocused: focus.wrappedValue, font: Typography.body)
            .focused(focus)
            .focusEffectDisabled()
            .onSubmit(onSubmit)
            // Esc no campo limpa o link (e, na prévia, volta).
            .onExitCommand {
                if text.isEmpty { focus.wrappedValue = false } else { onClear() }
            }
            .autocorrectionDisabled()
            .accessibilityLabel(Text("Link do vídeo"))
            .accessibilityHint(Text("Cole um link do YouTube, Instagram, X ou Pinterest e pressione Enter"))
            if !text.isEmpty {
                PlainIconButton(
                    systemImage: "xmark",
                    accessibilityLabel: "Limpar link",
                    size: 22,
                    iconSize: 12,
                    hint: "Apaga o link do campo",
                    action: onClear
                )
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, text.isEmpty ? 10 : 5)
        .frame(height: Metrics.linkFieldHeight)
        .background(Palette.field, in: shape)
        .overlay {
            shape.strokeBorder(Palette.accentStroke, lineWidth: 1.5)
                .opacity(focus.wrappedValue ? 1 : 0)
        }
    }
}

/// Campo grande da tela inicial: 400×44, fundo da janela, borda de 2 e o
/// botão Colar embutido. A borda é coral com o foco e vermelha (`erro`)
/// quando o link tem problema.
struct LargeLinkField: View {
    @Binding var text: String
    var placeholder: String = "youtube.com/watch?v=…"
    var buttonTitle: String = "Colar"
    var buttonSymbol: String = "clipboard"
    /// ⌘V aciona o botão (quando ele é Colar) se o campo não estiver em edição. Com o campo em
    /// edição, ⌘V cola no campo, como em qualquer texto.
    var pasteShortcut: Bool = true
    var buttonHint: String = "Lê o link da área de transferência"
    var isError: Bool = false
    var focus: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onPaste: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var borderColor: Color {
        if isError { return Palette.error }
        return focus.wrappedValue ? Palette.accentStroke : Palette.separator
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.largeFieldRadius, style: .circular)
        HStack(spacing: 9) {
            Image(systemName: "link")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField(text: $text, prompt: Text(placeholder).foregroundStyle(Palette.secondaryInk)) {
                Text("Link do vídeo")
            }
            .textFieldStyle(.plain)
            .font(Typography.largeField)
            .truncatedWhenIdle(text, isFocused: focus.wrappedValue, font: Typography.largeField)
            .focused(focus)
            .focusEffectDisabled()
            .onSubmit(onSubmit)
            .autocorrectionDisabled()
            .accessibilityLabel(Text("Link do vídeo"))
            .accessibilityHint(Text("Digite ou cole o link e pressione Enter"))

            Button(action: onPaste) {
                IconLabel(title: buttonTitle, systemImage: buttonSymbol, iconSize: 14, spacing: 9)
            }
            .buttonStyle(PrimaryButtonStyle(size: .compact))
            .focusEffectDisabled()
            .keyboardShortcut(pasteShortcut && !focus.wrappedValue ? KeyboardShortcut("v", modifiers: .command) : nil)
            .help(pasteShortcut ? "Colar o link copiado (⌘V)" : buttonTitle)
            .accessibilityHint(Text(buttonHint))
        }
        .padding(.leading, 13)
        .padding(.trailing, Metrics.pasteButtonInset)
        .frame(width: Metrics.largeFieldWidth, height: Metrics.largeFieldHeight)
        .background(Palette.window, in: shape)
        .overlay { shape.strokeBorder(borderColor, lineWidth: Metrics.largeFieldBorder) }
        .animation(Motion.animation(Motion.fast, reduceMotion: reduceMotion), value: borderColor)
    }
}

private extension View {
    /// Sem o foco, o campo de texto do AppKit corta o link no meio de uma
    /// letra. Aqui, fora da edição, o texto do campo fica transparente e por
    /// cima vai o mesmo texto terminado em reticências. Com o foco, volta o
    /// campo normal (que rola o texto enquanto se edita).
    func truncatedWhenIdle(_ text: String, isFocused: Bool, font: Font) -> some View {
        foregroundStyle(isFocused || text.isEmpty ? Palette.ink : Color.clear)
            .overlay(alignment: .leading) {
                if !isFocused, !text.isEmpty {
                    Text(text)
                        .font(font)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}
