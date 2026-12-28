import SwiftUI

/// O que baixar do link.
enum MediaKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case video
    case music

    var id: String { rawValue }

    var title: String {
        switch self {
        case .video: "Vídeo"
        case .music: "Música"
        }
    }

    var systemImage: String {
        switch self {
        case .video: "film"
        case .music: "music.note"
        }
    }
}

/// Seletor Vídeo/Música: trilho `campo` de 36 com raio 10 e segmento ativo
/// `segmento` com raio 8. O seletor recebe o foco uma vez no Tab; ←/→ trocam a
/// opção e o anel fica em volta da marcada.
struct MediaKindPicker: View {
    @Binding var selection: MediaKind
    /// Opções que ainda não funcionam: aparecem apagadas e não podem ser
    /// escolhidas.
    var unavailable: Set<MediaKind> = []
    /// Explica por que a opção está apagada (dica e VoiceOver).
    var unavailableNote: String = "Ainda não está pronto"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @Namespace private var namespace

    private let kinds = MediaKind.allCases

    var body: some View {
        HStack(spacing: 0) {
            ForEach(kinds) { kind in
                SegmentButton(
                    kind: kind,
                    isSelected: selection == kind,
                    showsFocus: isFocused && selection == kind,
                    namespace: reduceMotion ? nil : namespace
                ) {
                    select(kind)
                }
                .disabled(unavailable.contains(kind))
                .optionalHelp(unavailable.contains(kind) ? unavailableNote : nil)
            }
        }
        .padding(Metrics.segmentInset)
        .frame(height: Metrics.segmentedHeight)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: Metrics.segmentedRadius, style: .circular))
        .radioGroupKeyboard(
            count: kinds.count, columns: kinds.count, selectedIndex: kinds.firstIndex(of: selection),
            enabled: { !unavailable.contains(kinds[$0]) }, isFocused: $isFocused
        ) { select(kinds[$0]) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tipo de download"))
    }

    private func select(_ kind: MediaKind) {
        guard !unavailable.contains(kind) else { return }
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
            selection = kind
        }
    }
}

private struct SegmentButton: View {
    let kind: MediaKind
    let isSelected: Bool
    let showsFocus: Bool
    /// Sem namespace (Reduzir movimento), o segmento esmaece no lugar em vez de deslizar.
    let namespace: Namespace.ID?
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.segmentRadius, style: .circular)
        Button(action: action) {
            IconLabel(title: kind.title, systemImage: kind.systemImage, iconSize: 12, spacing: 8)
                .font(isSelected ? Typography.bodySemibold : Typography.body)
                .foregroundStyle(isSelected ? Palette.ink : Palette.secondaryInk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if isSelected {
                        SelectedSegment(shape: shape, namespace: namespace, id: "selectedSegment",
                                        isDark: colorScheme == .dark, increasedContrast: contrast == .increased)
                    } else if isHovered && isEnabled {
                        shape.fill(Palette.ink.opacity(0.04))
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plainKey)
        .focusable(false)
        .focusEffectDisabled()
        .downlyFocusRing(shape, isActive: showsFocus)
        .onHover { isHovered = $0 }
        .accessibilityLabel(Text(kind.title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Fundo do segmento ativo (`segmento`, com sombra leve). Desliza entre as opções; com "Reduzir
/// movimento", troca no lugar. Com "Aumentar contraste", ganha contorno `tinta2`.
struct SelectedSegment: View {
    let shape: RoundedRectangle
    let namespace: Namespace.ID?
    let id: String
    let isDark: Bool
    var increasedContrast = false

    var body: some View {
        let base = shape
            .fill(Palette.segment)
            .shadow(color: .black.opacity(isDark ? 0.25 : 0.10), radius: 1.5, y: 1)
            .overlay {
                if increasedContrast { shape.strokeBorder(Palette.secondaryInk, lineWidth: 1) }
            }
        if let namespace {
            base.matchedGeometryEffect(id: id, in: namespace)
        } else {
            base
        }
    }
}
