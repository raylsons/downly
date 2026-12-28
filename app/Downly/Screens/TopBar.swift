import SwiftUI

/// Barra superior de 52: os botões do sistema ficam à esquerda (o sistema os
/// desenha), no meio vai o nome do app ou o campo de link, e a engrenagem à
/// direita. Arrastar o fundo da barra move a janela.
struct TopBar<Center: View>: View {
    /// Onde o conteúdo do meio começa: logo depois dos botões do sistema.
    var leading: CGFloat = Metrics.topBarFieldLeading
    /// Botão de Baixados ao lado da engrenagem (some na própria tela de Baixados).
    var onLibrary: (() -> Void)?
    let onSettings: () -> Void
    @ViewBuilder let center: () -> Center

    var body: some View {
        ZStack {
            // Fundo arrastável, atrás de tudo.
            Palette.bar
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)

            HStack(spacing: 0) {
                Color.clear
                    .frame(width: leading, height: 1)
                    .allowsHitTesting(false)
                center()
                    .frame(maxWidth: .infinity)
                if let onLibrary {
                    PlainIconButton(
                        systemImage: "arrow.down.circle",
                        accessibilityLabel: "Baixados",
                        size: Metrics.topBarGearSize,
                        iconSize: 14,
                        hint: "Mostra o que você já baixou",
                        tooltip: "Baixados (⌘3)",
                        action: onLibrary
                    )
                    .padding(.leading, 9)
                }
                PlainIconButton(
                    systemImage: "gearshape",
                    accessibilityLabel: "Ajustes",
                    size: Metrics.topBarGearSize,
                    iconSize: 13.5,
                    hint: "Pastas, qualidade, downloads ao mesmo tempo e ferramentas",
                    tooltip: "Ajustes (⌘,)",
                    action: onSettings
                )
                .padding(.leading, onLibrary == nil ? 9 : 2)
                .padding(.trailing, Metrics.topBarGearTrailing)
            }
        }
        .frame(height: Metrics.topBarHeight)
        .overlay(alignment: .bottom) {
            Palette.separator.frame(height: 1)
        }
    }
}

/// Nome do app centralizado na janela inteira, como em `1-colar-link`.
struct WindowTitle: View {
    var body: some View {
        Text("Downly")
            .font(Typography.windowTitle)
            .foregroundStyle(Palette.ink)
            // Centro óptico: a Quicksand tem descendente fundo, então o texto
            // sobe um pouco para alinhar com os botões do sistema.
            .offset(y: -1.5)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isHeader)
    }
}
