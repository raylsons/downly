#if DEBUG
import SwiftUI

/// Galeria dos componentes nas mesmas posições de `design/telas/componentes.png`
/// (1240×314 pontos), para comparar a captura com a referência.
struct ComponentGallery: View {
    @State private var videoKind: MediaKind = .video
    @State private var musicKind: MediaKind = .music
    @State private var checkedOn = true
    @State private var checkedOff = false
    @State private var rowChecked = true
    @State private var link = ""
    @State private var progress = 0.64
    @FocusState private var fieldFocus: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Palette.window

            Button {} label: { IconLabel.primary("Baixar vídeo", systemImage: "arrow.down.to.line") }
                .buttonStyle(PrimaryButtonStyle())
                .focusEffectDisabled()
                .offset(x: 32, y: 52)

            Button {} label: { IconLabel.secondary("Mostrar no Finder", systemImage: "folder") }
                .buttonStyle(SecondaryButtonStyle())
                .focusEffectDisabled()
                .offset(x: 204, y: 56)

            Toggle("Marcada", isOn: $checkedOn).toggleStyle(CheckboxToggleStyle()).labelsHidden()
                .offset(x: 389, y: 63)
            Toggle("Desmarcada", isOn: $checkedOff).toggleStyle(CheckboxToggleStyle()).labelsHidden()
                .offset(x: 415, y: 63)

            MediaKindPicker(selection: $videoKind).frame(width: 520).offset(x: 460.5, y: 32)
            MediaKindPicker(selection: $musicKind).frame(width: 520).offset(x: 460.5, y: 76)

            TopBar(onSettings: {}) {
                BarLinkField(text: $link, focus: $fieldFocus, onSubmit: {}, onClear: {})
            }
            .frame(width: 560)
            .background(Palette.bar)
            .offset(x: 32, y: 140)

            HStack(spacing: 12) {
                QualityOption(title: "1080p", subtitle: "Full HD", sizeText: "379 MB", isSelected: false) {}
                QualityOption(title: "1080p", subtitle: "Full HD", sizeText: "379 MB", isSelected: true) {}
            }
            .frame(width: 343.5)
            .offset(x: 32, y: 220)

            ListRow(title: "Maré Mansa", subtitle: "Lia Moreno") {
                Toggle("Maré Mansa", isOn: $rowChecked).toggleStyle(CheckboxToggleStyle()).labelsHidden()
            } trailing: {
                HStack(spacing: 32) {
                    TabularText("4:12", size: 13, weight: .medium).foregroundStyle(Palette.secondaryInk)
                    TabularText("4,0 MB", size: 13, weight: .medium).foregroundStyle(Palette.secondaryInk)
                }
                .padding(.trailing, 4)
            }
            .frame(width: 520)
            .offset(x: 404, y: 220)

            // Fora da folha de referência: barras de progresso e botões redondos.
            VStack(alignment: .leading, spacing: 10) {
                DownlyProgressBar(value: progress).frame(width: 300)
                HStack(spacing: 16) {
                    DownlyProgressBar(value: 0.4, style: .queue)
                    TabularText("40%", size: 15, weight: .bold).foregroundStyle(Palette.ink)
                    RoundIconButton(systemImage: "pause.fill", accessibilityLabel: "Pausar") {}
                    RoundIconButton(systemImage: "xmark", accessibilityLabel: "Cancelar") {}
                    FolderPicker(folderName: "Filmes") {}
                }
            }
            .offset(x: 620, y: 128)
        }
        .frame(width: 1240, height: 314)
    }
}
#endif
