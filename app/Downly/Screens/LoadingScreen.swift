import DownlyCore
import SwiftUI

/// Lendo o link no YouTube (estado novo, sem tela no protótipo). Ocupa a mesma
/// área da tela inicial, para a janela não saltar, e pode ser cancelado aqui
/// ou pelo × da barra.
struct LoadingScreen: View {
    let link: VideoLink
    let onCancel: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.dropAreaRadius, style: .circular)
        VStack(spacing: 0) {
            ProgressView()
                .controlSize(.small)
                .tint(Palette.secondaryInk)
                .frame(height: 34)
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            Text("Lendo o link…")
                .font(Typography.title)
                .foregroundStyle(Palette.ink)
                .padding(.bottom, 6)
            Text(link.displayText)
                .font(Typography.body)
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.bottom, 20)
            Button("Cancelar", action: onCancel)
                .buttonStyle(SecondaryButtonStyle())
                .focusEffectDisabled()
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .frame(height: Metrics.dropAreaHeight)
        .background(Palette.bar, in: shape)
        .overlay {
            shape.strokeBorder(
                Palette.dashedBorder,
                style: StrokeStyle(lineWidth: Metrics.dropAreaBorderWidth, dash: Metrics.dropAreaDash)
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Lendo o link"))
    }
}
