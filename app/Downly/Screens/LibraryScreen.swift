import DownlyCore
import SwiftUI

/// `6-baixados`: vídeos em grade de dois e músicas em lista, cada seção com a quantidade e o
/// tamanho. "Mostrar no Finder" aparece ao passar o mouse e também com o foco do teclado, no
/// lugar da duração e do tamanho (a linha não se mexe); nos vídeos, num botão pequeno no canto
/// da miniatura. Duplo clique ou Enter abre o arquivo; o menu de contexto tem abrir, mostrar no
/// Finder, copiar o link e tirar da lista (o arquivo fica).
///
/// Com as duas seções, cada uma começa com poucas linhas e "Mostrar todos" abre o resto; as
/// listas são preguiçosas, para centenas de itens.
struct LibraryScreen: View {
    @Bindable var model: AppModel

    var body: some View {
        let info = model.libraryPresentation
        VStack(alignment: .leading, spacing: 0) {
            // Só com algo baixando, na fila, pausado ou com falha: um item pronto já está na lista.
            if let item = model.libraryStripDownload {
                DownloadStrip(model: model, item: item, separatorEdge: .bottom)
                    .padding(.bottom, 20)
            }
            if let videos = info.videos {
                VideoSection(model: model, info: info, section: videos)
            }
            if let music = info.music {
                MusicSection(model: model, info: info, section: music)
                    .padding(.top, info.videos == nil ? 0 : 23)
            }
            if model.libraryBackup != nil {
                Text("Parte da lista de baixados não pôde ser lida. Uma cópia do arquivo ficou guardada.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
            }
        }
        .frame(width: Metrics.previewWidth, alignment: .leading)
        .onAppear { model.refreshLibraryAvailability() }
    }
}

/// "Vídeos" e "2 vídeos · 1,01 GB".
private struct SectionHeader: View {
    let section: LibrarySection

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(section.title)
                .font(Typography.title)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            Text(section.summary)
                .font(Typography.quicksand(14, .medium))
                .foregroundStyle(Palette.secondaryInk)
                .monospacedDigit()
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Mostrar todos os 12 vídeos" / "Mostrar menos".
private struct SectionToggle: View {
    let model: AppModel
    let info: LibraryPresentation
    let section: LibrarySection

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let expanded = model.expandedLibrarySections.contains(section.kind)
        if let text = info.toggleText(section, expanded: expanded) {
            Button(text) {
                withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
                    model.toggleLibrarySection(section.kind)
                }
            }
            .buttonStyle(TextActionStyle())
            .padding(.top, 12)
        }
    }
}

// MARK: - Vídeos

private struct VideoSection: View {
    let model: AppModel
    let info: LibraryPresentation
    let section: LibrarySection

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 2)

    var body: some View {
        let records = info.visible(section, expanded: model.expandedLibrarySections.contains(.video))
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(section: section)
                .padding(.bottom, 12)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 20) {
                ForEach(records) { record in
                    VideoCard(model: model, record: record, isMissing: model.isMissing(record))
                }
            }
            SectionToggle(model: model, info: info, section: section)
        }
    }
}

/// Um vídeo: miniatura 16:9, título e "12:38 · 379 MB".
private struct VideoCard: View {
    let model: AppModel
    let record: DownloadRecord
    let isMissing: Bool

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    /// Largura da miniatura em pixels (252 pt em 2x, com folga).
    static let thumbnailPixels = 560

    /// O mouse em cima ou o foco do teclado (um clique também dá o foco, mas aí o mouse já está
    /// em cima; ao sair, o botão some).
    private var showsActions: Bool {
        isHovered || (isFocused && KeyboardFocus.shared.showsRing) || model.debugHovered(record.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VideoThumbnail(image: model.thumbnails.localImage(record.thumbnailPath, maxPixel: Self.thumbnailPixels))
                .aspectRatio(16 / 9, contentMode: .fit)
                .opacity(isMissing ? 0.45 : 1)
                .overlay {
                    if isMissing {
                        Image(systemName: "questionmark.folder")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(Palette.secondaryInk)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if showsActions, !isMissing {
                        Button { model.revealRecord(record.id) } label: {
                            IconLabel(title: "Mostrar no Finder", systemImage: "folder", iconSize: 11.5, spacing: 5)
                        }
                        .buttonStyle(ThumbnailChipStyle())
                        .focusEffectDisabled()
                        .help("Mostrar no Finder")
                        .padding(8)
                        .transition(.opacity)
                    }
                }
                .onAppear { model.thumbnails.loadLocal(record.thumbnailPath, maxPixel: Self.thumbnailPixels) }
            Text(record.title)
                .font(Typography.listTitle)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 10)
            if isMissing {
                MissingLine(model: model, record: record)
                    .padding(.top, 4)
            } else {
                Text(LibraryPresentation.videoDetail(record))
                    .font(Typography.body)
                    .foregroundStyle(Palette.secondaryInk)
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.top, 3)
            }
        }
        .libraryItem(model: model, record: record, isMissing: isMissing, isHovered: $isHovered, isFocused: $isFocused,
                     ringShape: RoundedRectangle(cornerRadius: Metrics.previewRadius + 2, style: .circular))
    }
}

/// O botão pequeno sobre a miniatura: fundo da janela quase opaco (opaco com "Reduzir
/// transparência"), 26 de altura.
private struct ThumbnailChipStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        KeyActivatedStyle(look: ThumbnailChipLook()).makeBody(configuration: configuration)
    }
}

private struct ThumbnailChipLook: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ThumbnailChipBody(configuration: configuration)
    }
}

private struct ThumbnailChipBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .circular)
        configuration.label
            .font(Typography.quicksand(12, .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Palette.window.opacity(reduceTransparency ? 1 : (configuration.isPressed ? 0.8 : 0.94)), in: shape)
            .overlay { if configuration.isPressed { shape.fill(Palette.ink.opacity(0.08)) } }
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            .contentShape(shape)
            .downlyFocusRing(shape)
    }
}

// MARK: - Músicas

private struct MusicSection: View {
    let model: AppModel
    let info: LibraryPresentation
    let section: LibrarySection

    var body: some View {
        let records = info.visible(section, expanded: model.expandedLibrarySections.contains(.music))
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(section: section)
                .padding(.bottom, 8)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(records) { record in
                    MusicRow(model: model, record: record, isMissing: model.isMissing(record))
                }
            }
            SectionToggle(model: model, info: info, section: section)
        }
    }
}

/// Uma música: capa 40×40, título e artista, duração e tamanho; no hover ou com o foco, o
/// botão "Mostrar no Finder" ocupa o lugar da duração e do tamanho.
private struct MusicRow: View {
    let model: AppModel
    let record: DownloadRecord
    let isMissing: Bool

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    /// O mouse em cima ou o foco do teclado (um clique também dá o foco, mas aí o mouse já está
    /// em cima; ao sair, o botão some).
    private var showsActions: Bool {
        isHovered || (isFocused && KeyboardFocus.shared.showsRing) || model.debugHovered(record.id)
    }

    var body: some View {
        ListRow(
            title: record.title,
            subtitle: isMissing ? LibraryPresentation.missingTitle : LibraryPresentation.musicSubtitle(record),
            cover: model.thumbnails.localImage(record.thumbnailPath, maxPixel: ThumbnailStore.smallPixelSize)
                .map { Image(nsImage: $0) },
            subtitleColor: isMissing ? Palette.error : Palette.secondaryInk,
            coverOpacity: isMissing ? 0.45 : 1
        ) {
            EmptyView()
        } trailing: {
            trailing
        }
        .help(isMissing ? LibraryPresentation.missingDetail(record) : "")
        .onAppear { model.thumbnails.loadLocal(record.thumbnailPath, maxPixel: ThumbnailStore.smallPixelSize) }
        .libraryItem(model: model, record: record, isMissing: isMissing, isHovered: $isHovered, isFocused: $isFocused,
                     ringShape: RoundedRectangle(cornerRadius: 8, style: .circular))
    }

    @ViewBuilder
    private var trailing: some View {
        if isMissing {
            Button("Tirar da lista") { model.removeRecords([record.id]) }
                .buttonStyle(TextActionStyle())
                .help("Tira o item de Baixados")
        } else {
            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    if let duration = record.duration, duration > 0 {
                        TabularText(Formatting.duration(duration), size: 13, weight: .medium, alignment: .trailing)
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    Text(Formatting.bytes(record.byteCount))
                        .font(Typography.body)
                        .foregroundStyle(Palette.secondaryInk)
                        .monospacedDigit()
                        .frame(width: 76, alignment: .trailing)
                }
                .opacity(showsActions ? 0 : 1)
                if showsActions {
                    Button { model.revealRecord(record.id) } label: {
                        IconLabel.secondary("Mostrar no Finder", systemImage: "folder")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .focusEffectDisabled()
                    .transition(.opacity)
                }
            }
        }
    }
}

/// "Arquivo não encontrado · Tirar da lista".
private struct MissingLine: View {
    let model: AppModel
    let record: DownloadRecord
    var showsRemove = true

    var body: some View {
        // Sem ícone aqui: a miniatura já mostra a pasta com interrogação.
        HStack(spacing: 10) {
            Text(LibraryPresentation.missingTitle)
                .font(Typography.quicksand(12.5, .semibold))
                .foregroundStyle(Palette.error)
                .lineLimit(1)
                .layoutPriority(1)
                .help(LibraryPresentation.missingDetail(record))
            if showsRemove {
                Button("Tirar da lista") { model.removeRecords([record.id]) }
                    .buttonStyle(TextActionStyle(size: 12.5))
                    .help("Tira o item de Baixados")
            }
        }
    }
}

// MARK: - Interação comum

private struct LibraryItemModifier<RingShape: InsettableShape>: ViewModifier {
    let model: AppModel
    let record: DownloadRecord
    let isMissing: Bool
    @Binding var isHovered: Bool
    var isFocused: FocusState<Bool>.Binding
    let ringShape: RingShape

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(Motion.animation(Motion.fast, reduceMotion: reduceMotion)) { isHovered = hovering }
            }
            .focusable()
            .focused(isFocused)
            .focusEffectDisabled()
            .downlyFocusRing(ringShape, isActive: isFocused.wrappedValue)
            .animation(Motion.animation(Motion.fast, reduceMotion: reduceMotion), value: isFocused.wrappedValue)
            .focusedValue(\.libraryRecordID, record.id)
            .onTapGesture(count: 2) { model.openRecord(record.id) }
            .onKeyPress(.return) {
                model.openRecord(record.id)
                return .handled
            }
            .contextMenu { LibraryItemMenu(model: model, record: record, isMissing: isMissing) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LibraryPresentation.spoken(record, isMissing: isMissing)))
            .accessibilityHint(Text(isMissing ? "O arquivo foi movido ou apagado" : "Abre o arquivo"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.openRecord(record.id) }
            .accessibilityActions {
                if !isMissing {
                    Button("Mostrar no Finder") { model.revealRecord(record.id) }
                }
                if record.originalLink != nil {
                    Button("Copiar link original") { model.copyOriginalLink(record.id) }
                }
                Button(LibraryPresentation.removeTitle) { model.removeRecords([record.id]) }
            }
    }
}

extension View {
    fileprivate func libraryItem<S: InsettableShape>(
        model: AppModel, record: DownloadRecord, isMissing: Bool, isHovered: Binding<Bool>,
        isFocused: FocusState<Bool>.Binding, ringShape: S
    ) -> some View {
        modifier(LibraryItemModifier(model: model, record: record, isMissing: isMissing, isHovered: isHovered,
                                     isFocused: isFocused, ringShape: ringShape))
    }
}

/// Menu de contexto de um item (o mesmo do menu Arquivo para o item com o foco).
struct LibraryItemMenu: View {
    let model: AppModel
    let record: DownloadRecord
    let isMissing: Bool

    var body: some View {
        Button("Abrir") { model.openRecord(record.id) }
            .disabled(isMissing)
        Button("Mostrar no Finder") { model.revealRecord(record.id) }
            .disabled(isMissing)
        Button("Copiar link original") { model.copyOriginalLink(record.id) }
            .disabled(record.originalLink == nil)
        Divider()
        Button(LibraryPresentation.removeTitle) { model.removeRecords([record.id]) }
    }
}

extension FocusedValues {
    /// O item de Baixados com o foco do teclado (para o menu Arquivo).
    @Entry var libraryRecordID: UUID?
}

extension AppModel {
    /// Nas capturas, uma linha pode aparecer como se o mouse estivesse em cima.
    func debugHovered(_ id: UUID) -> Bool {
        #if DEBUG
        debugHoveredRecordID == id
        #else
        false
        #endif
    }
}
