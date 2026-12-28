import DownlyCore
import SwiftUI

/// `2-baixar-video` e `3-baixar-musica`: a mesma estrutura, trocada pelo
/// seletor Vídeo/Música. Em vídeo, a miniatura com a duração e as qualidades
/// que o vídeo tem; em música, a capa quadrada com título, artista e álbum
/// editáveis e os formatos M4A, MP3 e WAV. O que a pessoa edita fica no
/// modelo e não se perde ao alternar.
struct PreviewScreen: View {
    @Bindable var model: AppModel
    let video: VideoPreview

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.availableContentHeight) private var availableHeight
    @Environment(\.pinsPreviewFooter) private var pinsFooter
    @FocusState private var isQualityGroupFocused: Bool
    @State private var lowerHeight: CGFloat = 0
    /// Altura do rodapé no fim da prévia, com o espaço de cima (medida enquanto ele está lá).
    @State private var inlineFooterHeight: CGFloat = 60

    private static let columns = Array(
        repeating: GridItem(.flexible(), spacing: Metrics.qualitySpacing), count: 3
    )
    /// Menor altura da miniatura e da capa numa tela baixa: abaixo disso a tela rola.
    private static let minimumVideoHeight: CGFloat = 150
    private static let minimumCoverHeight: CGFloat = 226

    private var isMusic: Bool { model.mediaKind == .music }

    private var minimumHeaderHeight: CGFloat { isMusic ? Self.minimumCoverHeight : Self.minimumVideoHeight }

    /// Numa tela baixa, a miniatura (ou a capa) encolhe antes de o botão de baixar sair da vista.
    private var headerHeight: CGFloat {
        guard lowerHeight > 0 else { return Metrics.previewHeight }
        if pinsFooter { return minimumHeaderHeight }
        let fits = availableHeight - lowerHeight - 16
        return min(Metrics.previewHeight, max(minimumHeaderHeight, fits.rounded(.down)))
    }

    /// Nem com a miniatura (ou a capa) no mínimo a prévia cabe com o rodapé no fim: "Salvar em" e o
    /// botão de baixar ficam fixos embaixo (`RootView`), com o conteúdo rolando atrás. A margem de
    /// baixo pode sobrar fora da vista (como no vídeo em tela baixa); o rodapé, não. Conta sempre
    /// com o rodapé no lugar, então a resposta não muda ao fixá-lo.
    private var needsPinnedFooter: Bool {
        guard lowerHeight > 0 else { return false }
        let lowerWithFooter = pinsFooter ? lowerHeight + inlineFooterHeight : lowerHeight
        return minimumHeaderHeight + 16 + lowerWithFooter > availableHeight + Metrics.contentPadding + 0.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if isMusic {
                    MusicHeader(model: model, video: video, height: headerHeight)
                } else {
                    VideoThumbnail(image: model.thumbnails.image(for: video.thumbnailURL))
                        .frame(width: Metrics.previewWidth, height: headerHeight)
                        .overlay(alignment: .bottomTrailing) {
                            if let duration = video.duration, duration > 0 {
                                DurationBadge(text: Formatting.duration(duration))
                                    .padding(10)
                            }
                        }
                }
            }
            .padding(.bottom, 16)

            lower
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { lowerHeight = $0 }
        }
        .frame(width: Metrics.previewWidth)
        .preference(key: PinnedPreviewFooterKey.self, value: needsPinnedFooter)
        .onAppear { model.thumbnails.load(video.thumbnailURL) }
        #if DEBUG
        .task {
            // Captura do anel de foco: o grupo de qualidades recebe o foco como num Tab.
            guard Self.debugFocusesQualities else { return }
            try? await Task.sleep(for: .milliseconds(50))
            isQualityGroupFocused = true
        }
        #endif
    }

    #if DEBUG
    @MainActor static var debugFocusesQualities = false
    #endif

    /// Título, seletor, opções, aviso de espaço e o botão: tudo abaixo da miniatura.
    private var lower: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(video.title)
                .font(Typography.title)
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 4)
            if let byline {
                Text(byline)
                    .font(Typography.quicksand(14, .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
            }
            if video.playlist != nil {
                PlaylistOffer { model.openPlaylist(of: video) }
                    .padding(.top, 8)
            }

            MediaKindPicker(
                selection: $model.mediaKind,
                unavailable: video.musicOptions.isEmpty ? [.music] : [],
                unavailableNote: "Este vídeo não tem áudio para baixar como música"
            )
            .padding(.top, 20)
            .padding(.bottom, 12)

            if isMusic {
                formatOptions
            } else {
                qualityOptions
            }

            let warning = model.spaceWarning(for: video)
            if let warning {
                SpaceWarningView(warning: warning)
                    .padding(.top, 20)
            }

            if !pinsFooter {
                PreviewFooter(model: model, video: video, warning: warning)
                    .padding(.top, 20)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { inlineFooterHeight = $0 }
            }
        }
    }

    @ViewBuilder
    private var qualityOptions: some View {
        let options = model.visibleQualities(of: video)
        LazyVGrid(columns: Self.columns, spacing: Metrics.qualitySpacing) {
            ForEach(options) { option in
                QualityOption(
                    title: option.label,
                    subtitle: option.needsConversion ? "Converte no fim" : option.subtitle,
                    sizeText: option.size.map(Formatting.size),
                    isSelected: model.selectedQuality == option.quality,
                    spokenSize: option.size.map(Formatting.spokenSize),
                    note: option.needsConversion
                        ? "Este vídeo vem num formato que o QuickTime não abre. O Downly converte no fim, o que leva mais tempo."
                        : nil,
                    showsFocus: isQualityGroupFocused && model.selectedQuality == option.quality
                ) {
                    model.selectedQuality = option.quality
                }
            }
        }
        .radioGroupKeyboard(
            count: options.count, columns: 3,
            selectedIndex: options.firstIndex { $0.quality == model.selectedQuality },
            isFocused: $isQualityGroupFocused
        ) { model.selectedQuality = options[$0].quality }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Qualidade"))

        if hiddenCount > 0 || model.showsAllQualities {
            Button {
                withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
                    model.showsAllQualities.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Text(model.showsAllQualities ? "Menos qualidades" : "Outras qualidades (\(Formatting.integer(hiddenCount)))")
                    Image(systemName: model.showsAllQualities ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(TextActionStyle(size: 13))
            .accessibilityLabel(Text(model.showsAllQualities ? "Menos qualidades" : "Outras qualidades, \(Formatting.integer(hiddenCount))"))
            .padding(.top, 12)
        }
    }

    private var formatOptions: some View {
        let options = video.musicOptions
        return LazyVGrid(columns: Self.columns, spacing: Metrics.qualitySpacing) {
            ForEach(options) { option in
                QualityOption(
                    title: option.label,
                    subtitle: option.subtitle,
                    sizeText: option.size.map(Formatting.size),
                    isSelected: model.selectedAudioFormat == option.format,
                    spokenSize: option.size.map(Formatting.spokenSize),
                    note: MusicFormatText.note(option),
                    showsFocus: isQualityGroupFocused && model.selectedAudioFormat == option.format
                ) {
                    model.selectedAudioFormat = option.format
                }
            }
        }
        .radioGroupKeyboard(
            count: options.count, columns: 3,
            selectedIndex: options.firstIndex { $0.format == model.selectedAudioFormat },
            isFocused: $isQualityGroupFocused
        ) { model.selectedAudioFormat = options[$0].format }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Formato"))
    }

    private var hiddenCount: Int {
        video.videoOptions.count - model.visibleQualities(of: video).count
    }

    /// Vídeo: "Canal · publicado em 4 de dezembro". Música: "Canal · 4:12"
    /// (a capa quadrada não leva a duração).
    private var byline: String? {
        let second = isMusic
            ? video.duration.flatMap { $0 > 0 ? Formatting.duration($0) : nil }
            : video.uploadDate.map { Formatting.published($0) }
        let parts = [video.channel, second].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A prévia pede o rodapé fixo (`PreviewScreen.needsPinnedFooter`).
struct PinnedPreviewFooterKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// "Salvar em" e o botão de baixar. Fica no fim da prévia ou, numa tela baixa em que a prévia não
/// cabe, fixo embaixo da janela com o conteúdo rolando atrás (`RootView`).
struct PreviewFooter: View {
    @Bindable var model: AppModel
    let video: VideoPreview
    let warning: AppModel.SpaceWarning?

    @State private var confirmsSpace = false

    private var isMusic: Bool { model.mediaKind == .music }

    var body: some View {
        HStack(spacing: 12) {
            FolderPicker(folderName: model.currentFolderName) {
                Task {
                    if let url = await FolderPanel.chooseFolder(startingAt: model.currentFolder) {
                        model.chooseFolder(url)
                    }
                }
            }
            Spacer(minLength: 0)
            Button {
                if warning != nil { confirmsSpace = true } else { model.startDownload() }
            } label: {
                IconLabel.primary(isMusic ? "Baixar música" : "Baixar vídeo", systemImage: "arrow.down.to.line")
            }
            .buttonStyle(PrimaryButtonStyle())
            .focusEffectDisabled()
            .disabled(isMusic ? video.musicOptions.isEmpty : model.selectedQuality == nil)
            .accessibilityHint(Text(warning.map { "\($0.title). Pede confirmação antes de baixar." } ?? ""))
            .spaceConfirmation(warning, isPresented: $confirmsSpace) { model.startDownload() }
        }
    }
}

extension View {
    /// Pede confirmação antes de baixar algo que pode não caber no disco (prévia e playlist).
    func spaceConfirmation(_ warning: AppModel.SpaceWarning?, isPresented: Binding<Bool>,
                           download: @escaping () -> Void) -> some View {
        confirmationDialog(warning?.title ?? "", isPresented: isPresented, titleVisibility: .visible) {
            Button("Baixar mesmo assim", action: download)
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(warning?.detail ?? "")
        }
    }
}

/// Textos dos formatos de música.
enum MusicFormatText {
    static func note(_ option: MusicOption) -> String {
        switch option.format {
        case .m4a:
            option.keepsOriginalAudio
                ? "O áudio original, sem reconverter."
                : "Este vídeo não tem AAC; o áudio é convertido para AAC."
        case .mp3: "MP3 a 256 kbps, abre em qualquer aparelho."
        case .wav: "Sem compressão, para editar. Ocupa bem mais espaço."
        }
    }

    /// A frase embaixo dos campos. Os três formatos levam título, artista,
    /// álbum e capa de um jeito que o app Música lê (no WAV, num bloco ID3).
    static let tagsNote = "Aparecem assim no app Música."
}

/// Capa quadrada 292×292 com título, artista e álbum editáveis ao lado
/// (`3-baixar-musica`).
private struct MusicHeader: View {
    @Bindable var model: AppModel
    let video: VideoPreview
    /// 292 normalmente; menos numa tela baixa (a capa continua quadrada).
    var height: CGFloat = Metrics.coverSize

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VideoThumbnail(image: model.thumbnails.image(for: video.thumbnailURL), placeholderSymbol: "music.note")
                .frame(width: height, height: height)
            VStack(alignment: .leading, spacing: 13) {
                MetadataField(label: "Título", text: $model.musicTags.title)
                MetadataField(label: "Artista", text: $model.musicTags.artist)
                MetadataField(label: "Álbum", text: $model.musicTags.album)
                Text(MusicFormatText.tagsNote)
                    .font(Typography.body)
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: Metrics.previewWidth, height: height)
    }
}

/// Rótulo e campo de um dado da música: fundo `campo`, 34 de altura, raio 8,
/// borda coral com o foco.
struct MetadataField: View {
    let label: String
    @Binding var text: String

    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.secondaryButtonRadius, style: .circular)
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(Typography.body)
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField(text: $text, prompt: Text("Vazio").foregroundStyle(Palette.secondaryInk)) {
                Text(label)
            }
            .textFieldStyle(.plain)
            .font(Typography.quicksand(15, .medium))
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .focusEffectDisabled()
            .autocorrectionDisabled()
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Palette.field, in: shape)
            .overlay { shape.strokeBorder(Palette.accentStroke, lineWidth: 1.5).opacity(isFocused ? 1 : 0) }
            .accessibilityLabel(Text(label))
        }
    }
}

/// "Faz parte de uma playlist · Ver a playlist": a oferta discreta quando o
/// link de vídeo também traz uma playlist.
private struct PlaylistOffer: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                Text("Faz parte de uma playlist.")
                    .font(Typography.body)
                    .foregroundStyle(Palette.secondaryInk)
                Text("Ver a playlist")
                    .font(Typography.bodyBold)
                    .foregroundStyle(Palette.ink)
                    .underline(isHovered)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainKey)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Este vídeo faz parte de uma playlist. Ver a playlist"))
        .accessibilityAddTraits(.isButton)
    }
}

/// "Não cabe no disco": quanto precisa e quanto há livre no disco da pasta escolhida.
struct SpaceWarningView: View {
    let warning: AppModel.SpaceWarning

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.error)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(warning.title)
                    .font(Typography.bodyBold)
                    .foregroundStyle(Palette.error)
                Text(warning.detail)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
