import SwiftUI

/// Opção de qualidade: 62 de altura, raio 10, três por linha. Selecionada,
/// ganha fundo `destaqueSuave` e borda coral de 1,5.
///
/// `sizeText` pode faltar: o tamanho vem do yt-dlp e às vezes não existe.
/// Nesse caso a opção mostra só o formato; nunca invente um número.
struct QualityOption: View {
    let title: String
    let subtitle: String
    let sizeText: String?
    let isSelected: Bool
    /// Como o VoiceOver lê o tamanho ("cerca de 379 MB").
    var spokenSize: String?
    /// Explicação mais longa (dica do mouse e VoiceOver).
    var note: String?
    /// O grupo de opções tem o foco do teclado e esta é a marcada: leva o anel.
    var showsFocus = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.qualityRadius, style: .circular)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(Typography.format)
                        .foregroundStyle(Palette.ink)
                    Spacer(minLength: 6)
                    if let sizeText {
                        Text(sizeText)
                            .font(isSelected ? Typography.bodyBold : Typography.body)
                            .foregroundStyle(isSelected ? Palette.ink : Palette.secondaryInk)
                    }
                }
                Text(subtitle)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: Metrics.qualityHeight, maxHeight: Metrics.qualityHeight, alignment: .leading)
            .background(isSelected ? Palette.accentSoft : (isHovered && isEnabled ? Palette.bar : Palette.window), in: shape)
            .overlay {
                shape.strokeBorder(
                    isSelected ? Palette.accentStroke : Palette.separator,
                    lineWidth: isSelected ? Metrics.qualitySelectedBorder : Metrics.qualityBorder
                )
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
            .animation(Motion.animation(Motion.fast, reduceMotion: reduceMotion), value: isSelected)
            .animation(Motion.fast, value: isHovered)
        }
        .buttonStyle(.plainKey)
        // O foco do teclado fica no grupo (setas trocam a opção), não em cada opção.
        .focusable(false)
        .focusEffectDisabled()
        .downlyFocusRing(shape, isActive: showsFocus)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text([title, subtitle, spokenSize ?? sizeText].compactMap { $0 }.joined(separator: ", ")))
        .optionalHelp(note)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }
}
