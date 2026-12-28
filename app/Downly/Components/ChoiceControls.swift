import SwiftUI

/// Menu discreto com o valor escolhido e uma seta ("1080p ⌄"), como o da playlist. O conteúdo
/// do menu vem de fora (em geral um `Picker` em linha).
struct MenuChip<Content: View>: View {
    let value: String
    var systemImage: String?
    let accessibilityName: String
    @ViewBuilder let content: () -> Content

    @State private var isHovered = false

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(Typography.quicksand(14, .semibold))
                    .foregroundStyle(Palette.ink)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .background(Palette.ink.opacity(isHovered ? 0.05 : 0),
                        in: RoundedRectangle(cornerRadius: Metrics.secondaryButtonRadius, style: .circular))
            .padding(.horizontal, -6)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovered = $0 }
        .help(accessibilityName)
        // O menu do SwiftUI não leva o rótulo para o VoiceOver: a representação é um menu
        // comum com o nome e o valor escolhido.
        .accessibilityRepresentation {
            Menu(accessibilityName) { content() }
                .accessibilityValue(Text(value))
        }
    }
}

/// Seletor segmentado no estilo do Vídeo/Música (trilho `campo`, segmento ativo `segmento`),
/// para escolhas curtas como "1 2 3 4". Setas ←/→ trocam a opção quando ele tem o foco.
struct SegmentedChoice<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    let accessibilityName: String
    var segmentWidth: CGFloat = 44

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var isFocused: Bool
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                segment(options[index].value, options[index].title)
            }
        }
        .padding(Metrics.segmentInset)
        .frame(height: Metrics.segmentedHeight)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: Metrics.segmentedRadius, style: .circular))
        .radioGroupKeyboard(
            count: options.count, columns: options.count,
            selectedIndex: options.firstIndex { $0.value == selection }, isFocused: $isFocused
        ) { select(options[$0].value) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(accessibilityName))
    }

    private func select(_ value: Value) {
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { selection = value }
    }

    private func segment(_ value: Value, _ title: String) -> some View {
        let isSelected = selection == value
        let shape = RoundedRectangle(cornerRadius: Metrics.segmentRadius, style: .circular)
        return Button {
            select(value)
        } label: {
            Text(title)
                .font(isSelected ? Typography.bodyBold : Typography.body)
                .foregroundStyle(isSelected ? Palette.ink : Palette.secondaryInk)
                .frame(width: segmentWidth)
                .frame(maxHeight: .infinity)
                .background {
                    if isSelected {
                        SelectedSegment(shape: shape, namespace: reduceMotion ? nil : namespace, id: "selected",
                                        isDark: colorScheme == .dark, increasedContrast: contrast == .increased)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plainKey)
        .focusable(false)
        .focusEffectDisabled()
        .downlyFocusRing(shape, isActive: isFocused && isSelected)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
