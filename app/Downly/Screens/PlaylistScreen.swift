import DownlyCore
import SwiftUI

extension EnvironmentValues {
    /// Altura útil para o conteúdo da janela (a tela menos a barra), para
    /// listas longas saberem até onde crescer.
    @Entry var availableContentHeight: CGFloat = 800
    /// A prévia não cabe na tela: o rodapé ("Salvar em" e o botão de baixar) fica fixo embaixo da
    /// rolagem, fora do conteúdo.
    @Entry var pinsPreviewFooter: Bool = false
}

/// `4-escolher-da-playlist`: nome e canal, Vídeo ou Música, "6 de 8
/// selecionados" com "Selecionar tudo", a lista com caixas de seleção,
/// duração e tamanho estimado, e o botão com a quantidade e o total.
///
/// A lista é preguiçosa e rola dentro de uma altura máxima: com 500 itens ou
/// mais, só as linhas à vista existem, as miniaturas vêm reduzidas de um
/// cache, e o cabeçalho e o botão ficam sempre à vista.
///
/// O formato (Música) ou a qualidade (Vídeo) de toda a playlist fica num menu
/// discreto ao lado da pasta, porque a imagem não mostra essa escolha.
struct PlaylistScreen: View {
    @Bindable var model: AppModel
    let playlist: PlaylistPreview

    @Environment(\.availableContentHeight) private var availableHeight
    @State private var confirmsSpace = false

    /// Linhas à vista sem rolar; a partir daí aparece meia linha, para
    /// mostrar que há mais.
    static let visibleRows: CGFloat = 8
    /// Título, apoio, seletor, cabeçalho da lista, botão e margens.
    static let chromeHeight: CGFloat = 270

    var body: some View {
        let available = playlist.items.filter(\.isAvailable)
        let selectedCount = model.selectedItems(of: playlist).count
        VStack(alignment: .leading, spacing: 0) {
            Text(playlist.title)
                .font(Typography.playlistTitle)
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(Typography.quicksand(14, .medium))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .padding(.top, 4)

            MediaKindPicker(selection: $model.mediaKind)
                .padding(.top, 20)

            HStack {
                Text(Wording.selected(selectedCount, of: available.count))
                    .font(Typography.quicksand(14, .bold))
                    .foregroundStyle(Palette.ink)
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(model.allSelected(playlist) ? "Desmarcar tudo" : "Selecionar tudo") {
                    model.toggleSelectAll(playlist)
                }
                .buttonStyle(TextActionStyle())
                .disabled(available.isEmpty)
            }
            .padding(.top, 16)
            .padding(.bottom, 6)

            list

            let warning = model.spaceWarning(for: playlist)
            if let warning {
                SpaceWarningView(warning: warning)
                    .padding(.top, 14)
            }

            HStack(spacing: 16) {
                FolderPicker(folderName: model.currentFolderName) {
                    Task {
                        if let url = await FolderPanel.chooseFolder(startingAt: model.currentFolder) {
                            model.chooseFolder(url)
                        }
                    }
                }
                .layoutPriority(0)
                PlaylistChoiceMenu(model: model)
                Spacer(minLength: 0)
                Button {
                    if warning != nil { confirmsSpace = true } else { model.startPlaylistDownload() }
                } label: {
                    IconLabel.primary(buttonTitle(selectedCount), systemImage: "arrow.down.to.line")
                        .lineLimit(1)
                }
                .buttonStyle(PrimaryButtonStyle())
                .focusEffectDisabled()
                .disabled(selectedCount == 0)
                .layoutPriority(1)
                .accessibilityLabel(Text(spokenButtonTitle(selectedCount)))
                .accessibilityHint(Text(warning.map { "\($0.title). Pede confirmação antes de baixar." } ?? ""))
                .spaceConfirmation(warning, isPresented: $confirmsSpace) { model.startPlaylistDownload() }
            }
            .padding(.top, 16)
        }
        .frame(width: Metrics.previewWidth)
    }

    private var list: some View {
        let rowHeight = Metrics.listRowHeight
        let full = CGFloat(playlist.items.count) * rowHeight
        let cap = playlist.items.count > Int(Self.visibleRows) ? (Self.visibleRows + 0.5) * rowHeight : full
        let fitsScreen = max(3.5 * rowHeight, availableHeight - Self.chromeHeight)
        let height = min(full, cap, fitsScreen)
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(playlist.items) { item in
                    PlaylistRow(model: model, item: item)
                        .id(item.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $model.playlistScrollID, anchor: .top)
        .scrollIndicators(full > height ? .automatic : .never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Itens da playlist"))
    }

    private var subtitle: String {
        [playlist.channel, Wording.playlistCount(playlist.itemCount, isPost: playlist.link.isPost)].compactMap { $0 }.joined(separator: " · ")
    }

    private func buttonTitle(_ count: Int) -> String {
        guard count > 0 else { return "Marque o que baixar" }
        var title = "Baixar \(Wording.count(count, model.mediaKind))"
        if let total = model.playlistTotal(playlist) { title += " · " + Formatting.size(total) }
        return title
    }

    private func spokenButtonTitle(_ count: Int) -> String {
        guard count > 0 else { return "Marque o que baixar" }
        var title = "Baixar \(Wording.count(count, model.mediaKind))"
        if let total = model.playlistTotal(playlist) { title += ", " + Formatting.spokenSize(total) }
        return title
    }
}

/// Uma linha da playlist: caixa, capa 40×40, título e artista (ou o motivo de
/// não dar para baixar), duração e tamanho estimado.
private struct PlaylistRow: View {
    let model: AppModel
    let item: PlaylistItem

    var body: some View {
        let isOn = Binding(get: { model.isSelected(item) }, set: { model.setSelected(item, $0) })
        let size = item.isAvailable ? item.estimatedSize(for: model.playlistChoice) : nil
        Toggle(isOn: isOn) {
            ListRow(
                title: title,
                subtitle: subtitle,
                cover: model.thumbnails.smallImage(for: item.thumbnailURL).map { Image(nsImage: $0) }
            ) {
                EmptyView()
            } trailing: {
                HStack(spacing: 0) {
                    if let duration = item.duration, duration > 0 {
                        TabularText(Formatting.duration(duration), size: 13, weight: .medium, alignment: .trailing)
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    Text(size.map(Formatting.size) ?? "")
                        .font(Typography.body)
                        .foregroundStyle(Palette.secondaryInk)
                        .monospacedDigit()
                        .frame(width: 76, alignment: .trailing)
                }
            }
        }
        .toggleStyle(CheckboxToggleStyle(spacing: 12))
        .disabled(!item.isAvailable)
        .onAppear { model.thumbnails.loadSmall(item.thumbnailURL) }
        .accessibilityLabel(Text(spoken(size)))
        .help(item.isAvailable ? "" : (subtitle ?? ""))
    }

    /// Em Música, o título e o artista como vão para o arquivo; em Vídeo, o nome e o canal.
    private var title: String { PlaylistText.title(item, kind: model.mediaKind) }

    private var subtitle: String? {
        if let reason = item.unavailability { return PlaylistText.reason(reason) }
        return PlaylistText.subtitle(item, kind: model.mediaKind)
    }

    private func spoken(_ size: SizeEstimate?) -> String {
        var parts = [title]
        if let subtitle { parts.append(subtitle) }
        if let duration = item.duration, duration > 0 { parts.append(Formatting.duration(duration)) }
        if let size { parts.append(Formatting.spokenSize(size)) }
        return parts.joined(separator: ", ")
    }
}

/// Textos da playlist.
enum PlaylistText {
    /// Motivo de um item não poder ser baixado.
    static func reason(_ reason: PlaylistItem.Unavailability) -> String {
        switch reason {
        case .privateVideo: "Vídeo privado · não dá para baixar"
        case .removed: "Removido do YouTube · não dá para baixar"
        case .membersOnly: "Só para membros · não dá para baixar"
        case .live: "Ao vivo ou estreia · baixe depois que terminar"
        }
    }

    /// Em Música, o título que vai para o arquivo; senão o nome do vídeo.
    static func title(_ item: PlaylistItem, kind: MediaKind) -> String {
        let tag = item.suggestedMetadata.title
        return kind == .music && !tag.isEmpty ? tag : item.title
    }

    /// Em Música, o artista que vai para o arquivo; senão (ou sem artista) o canal.
    static func subtitle(_ item: PlaylistItem, kind: MediaKind) -> String? {
        let artist = item.suggestedMetadata.artist
        return kind == .music && !artist.isEmpty ? artist : item.channel
    }

    /// Qualidades oferecidas para a playlist inteira (cada vídeo baixa na
    /// escolhida ou na maior abaixo dela que tiver).
    static let qualities: [VideoQuality] = [.p2160, .p1440, .p1080, .p720, .p480, .p360]
}

/// "M4A ⌄" ou "1080p ⌄", ao lado da pasta: a escolha da playlist inteira. A
/// dica e o VoiceOver dizem "Formato de todas as músicas" ou "Qualidade de
/// todos os vídeos".
private struct PlaylistChoiceMenu: View {
    @Bindable var model: AppModel

    var body: some View {
        if model.mediaKind == .music {
            MenuChip(value: model.selectedAudioFormat.label, systemImage: "slider.horizontal.3",
                     accessibilityName: "Formato de todas as músicas") {
                Picker("Formato de todas as músicas", selection: $model.selectedAudioFormat) {
                    ForEach(AudioFormat.allCases) { format in
                        Text("\(format.label) · \(format.subtitle)").tag(format)
                    }
                }
                .pickerStyle(.inline)
            }
        } else {
            MenuChip(value: model.playlistQuality.label, systemImage: "slider.horizontal.3",
                     accessibilityName: "Qualidade de todos os vídeos") {
                Picker("Qualidade de todos os vídeos", selection: $model.playlistQuality) {
                    ForEach(PlaylistText.qualities) { quality in
                        Text("\(quality.label) · \(quality.subtitle)").tag(quality)
                    }
                }
                .pickerStyle(.inline)
                Text("Vídeo sem essa qualidade baixa na maior que tiver abaixo dela.")
            }
        }
    }
}

/// Ação em texto ("Selecionar tudo"): `tinta` em negrito, como no DESIGN.md.
struct TextActionStyle: PrimitiveButtonStyle {
    var size: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        KeyActivatedStyle(look: TextActionLook(size: size)).makeBody(configuration: configuration)
    }
}

private struct TextActionLook: ButtonStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        TextActionBody(configuration: configuration, size: size)
    }
}

private struct TextActionBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(Typography.quicksand(size, .bold))
            .foregroundStyle(Palette.ink)
            .underline(isHovered && isEnabled)
            .opacity(configuration.isPressed ? 0.7 : (isEnabled ? 1 : 0.45))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .downlyFocusRing(RoundedRectangle(cornerRadius: 4, style: .circular))
    }
}
