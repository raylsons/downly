import DownlyCore
import SwiftUI

/// Conteúdo da janela única: barra superior de 52 e, embaixo, a tela atual.
/// A largura é fixa em 560; a altura acompanha o conteúdo e, se ele passar da
/// altura útil da tela, o conteúdo rola.
struct RootView: View {
    @Bindable var model: AppModel

    @State private var contentHeight: CGFloat = Metrics.dropAreaHeight + Metrics.contentPadding * 2
    @State private var screenHeight: CGFloat = NSScreen.main?.visibleFrame.height ?? 800
    @State private var barLeading: CGFloat = Metrics.topBarFieldLeading
    /// A prévia não cabe nem com a miniatura (ou a capa) no mínimo: "Salvar em" e o botão de
    /// baixar ficam fixos embaixo, com o conteúdo rolando atrás (a prévia decide).
    @State private var pinsFooter = false
    @State private var footerHeight: CGFloat = 0
    @FocusState private var isBarFieldFocused: Bool
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    #if DEBUG
    /// Capturas de tela baixa: altura útil fingida, trocável no meio do roteiro.
    @MainActor static var debugScreenHeight: CGFloat?
    #endif

    private var maxContentHeight: CGFloat {
        #if DEBUG
        if let height = Self.debugScreenHeight ?? DebugLaunchOptions.current.screenHeight {
            return height - Metrics.topBarHeight
        }
        #endif
        return max(200, screenHeight - Metrics.topBarHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Reserva o espaço da barra; ela mesma vai por cima (overlay), para
            // receber os cliques antes da rolagem, que se estende sob a barra
            // de título.
            Color.clear.frame(height: Metrics.topBarHeight)
            ScrollView(.vertical) {
                screenContent
                    .padding(Metrics.contentPadding)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                    .onPreferenceChange(PinnedPreviewFooterKey.self) { pinsFooter = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(naturalHeight > maxContentHeight ? .automatic : .never)
            .environment(\.availableContentHeight, maxContentHeight - Metrics.contentPadding * 2)
            .environment(\.pinsPreviewFooter, pinsFooter && pinnedPreview != nil)
            .safeAreaInset(edge: .bottom, spacing: 0) { pinnedFooter }
            .hidingTopScrollEdgeEffect()
            .frame(height: min(naturalHeight, maxContentHeight))
        }
        .overlay(alignment: .top) { topBar }
        .frame(width: Metrics.windowWidth)
        .background(Palette.window)
        // A barra superior ocupa a área da barra de título (52, com os botões
        // do sistema). O SwiftUI soma essa área à altura da janela, então o
        // conteúdo sobe 52 para a janela ter exatamente a altura do desenho.
        .padding(.top, -Metrics.topBarHeight)
        .background(WindowConfigurator { window in
            if let height = window.screen?.visibleFrame.height { screenHeight = height }
            barLeading = DownlyWindowStyle.barContentLeading(in: window)
        })
        .dropDestination(for: DroppedLink.self) { items, _ in
            model.receiveDrop(items)
        } isTargeted: { isTargeted in
            model.isDropTargeted = isTargeted
        }
        .animation(Motion.animation(Motion.standard, reduceMotion: reduceMotion), value: model.screen)
        .task(id: screenKind) {
            // O AppKit dá o foco ao primeiro campo da janela. Na prévia e nos
            // downloads o campo da barra fica sem foco até o usuário clicar,
            // como no desenho.
            // Nos erros do link lido, também: assim o link aparece com
            // reticências, não cortado no meio de uma letra.
            guard ["loading", "preview", "playlist", "downloads", "library", "linkFailed", "linkProblem"].contains(screenKind) else { return }
            try? await Task.sleep(for: .milliseconds(30))
            isBarFieldFocused = false
            // A janela pode não ser a principal (aberta por trás de outra):
            // tira a edição de qualquer janela do app que esteja num campo.
            for window in NSApp.windows where window.firstResponder is NSText {
                window.makeFirstResponder(nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Ao voltar para o app, um arquivo pode ter sido movido ou apagado.
            model.refreshLibraryAvailability()
        }
        .onExitCommand {
            switch model.screen {
            case .loading, .preview, .playlist, .linkFailed, .linkProblem: model.clearLink()
            default: break
            }
        }
    }

    @ViewBuilder
    private var topBar: some View {
        let onLibrary: (() -> Void)? = model.screen != .library && !model.libraryRecords.isEmpty
            ? { model.showLibrary() } : nil
        switch model.screen {
        case .start, .linkProblem, .linkFailed:
            TopBar(leading: barLeading, onLibrary: onLibrary, onSettings: { openSettings() }) { Color.clear.frame(height: 1) }
                .overlay { WindowTitle() }
        case .loading, .preview, .playlist, .downloads, .library:
            TopBar(leading: barLeading, onLibrary: onLibrary, onSettings: { openSettings() }) {
                BarLinkField(
                    text: $model.linkDraft,
                    placeholder: "Cole outro link",
                    focus: $isBarFieldFocused,
                    onSubmit: model.submitDraft,
                    onClear: model.screen == .downloads || model.screen == .library ? { model.linkDraft = "" } : model.clearLink
                )
            }
        }
    }

    @ViewBuilder
    private var screenContent: some View {
        VStack(spacing: 0) {
            switch model.screen {
            case .start:
                PasteLinkScreen(model: model, message: nil)
            case .linkProblem(let problem):
                PasteLinkScreen(model: model, message: .init(problem: problem.reason))
            case .linkFailed(let failure):
                PasteLinkScreen(model: model, message: .init(ErrorMessage.forLink(failure.reason, site: failure.link.site)))
            case .loading(let link):
                LoadingScreen(link: link, onCancel: model.clearLink)
            case .preview(let video):
                PreviewScreen(model: model, video: video)
            case .playlist(let playlist):
                PlaylistScreen(model: model, playlist: playlist)
            case .downloads:
                ParkedPreviewRow(model: model)
                DownloadsScreen(model: model)
            case .library:
                ParkedPreviewRow(model: model)
                LibraryScreen(model: model)
            }
            if model.screen != .downloads, model.screen != .library, !model.downloads.isEmpty {
                DownloadStrip(model: model)
                    .padding(.top, 20)
            }
        }
        .overlay {
            // Arrastando um link sobre telas que não têm a área tracejada.
            if model.isDropTargeted, showsDropOverlay {
                let shape = RoundedRectangle(cornerRadius: Metrics.dropAreaRadius, style: .circular)
                ZStack {
                    // Com "Reduzir transparência", o fundo fica opaco.
                    shape.fill(Palette.accentSoft.opacity(reduceTransparency ? 1 : 0.94))
                    shape.strokeBorder(Palette.accentStroke, lineWidth: 2)
                    Text("Solte para usar este link")
                        .font(Typography.headline)
                        .foregroundStyle(Palette.ink)
                }
                .allowsHitTesting(false)
            }
        }
    }

    /// A prévia aberta, para o rodapé fixo.
    private var pinnedPreview: VideoPreview? {
        if case .preview(let video) = model.screen { video } else { nil }
    }

    private var pinnedFooterHeight: CGFloat { pinsFooter && pinnedPreview != nil ? footerHeight : 0 }

    /// Altura que o conteúdo quer, com o rodapé fixo quando há.
    private var naturalHeight: CGFloat { contentHeight + pinnedFooterHeight }

    @ViewBuilder
    private var pinnedFooter: some View {
        if pinsFooter, let video = pinnedPreview {
            PreviewFooter(model: model, video: video, warning: model.spaceWarning(for: video))
                .padding(.horizontal, Metrics.contentPadding)
                .padding(.top, 16)
                .padding(.bottom, Metrics.contentPadding)
                .frame(width: Metrics.windowWidth)
                .background(Palette.window)
                .overlay(alignment: .top) { Palette.separator.frame(height: 1) }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { footerHeight = $0 }
        }
    }

    private var screenKind: String {
        switch model.screen {
        case .start: "start"
        case .linkProblem: "linkProblem"
        case .loading: "loading"
        case .preview: "preview"
        case .playlist: "playlist"
        case .linkFailed: "linkFailed"
        case .downloads: "downloads"
        case .library: "library"
        }
    }

    private var showsDropOverlay: Bool {
        switch model.screen {
        case .start, .linkProblem, .linkFailed: false
        default: true
        }
    }
}

private extension View {
    /// Sem o desfoque de borda de rolagem do macOS 26+ sob a barra: a barra
    /// tem fundo próprio.
    @ViewBuilder
    func hidingTopScrollEdgeEffect() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }
}
