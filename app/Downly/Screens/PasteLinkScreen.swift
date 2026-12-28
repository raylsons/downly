import AppKit
import SwiftUI

/// `1-colar-link` e, com `message`, `7-link-com-problema`: a área tracejada
/// que aceita um link arrastado, a chamada, o campo grande com Colar e a dica.
///
/// A mesma estrutura mostra os erros do núcleo (o link não abriu) e o estado
/// sem internet, que troca Colar por "Tentar de novo".
///
/// Arrastando um link sobre a janela (estado sem tela no protótipo, criado
/// seguindo o DESIGN.md): o contorno fica coral e contínuo, o fundo passa a
/// `destaqueSuave` e a chamada vira "Solte para usar este link".
struct PasteLinkScreen: View {
    /// O que mostrar no lugar da chamada inicial.
    struct Message: Equatable {
        var symbol: String
        var headline: String
        var hint: String
        /// Vermelho (`erro`) no título, no ícone e na borda do campo.
        var isError: Bool
        /// O botão do campo tenta de novo em vez de colar.
        var retries: Bool
        var technicalDetail: String?
        /// Mostra "Procurar atualização" do yt-dlp embaixo da dica.
        var offersToolUpdate = false
        init(problem: LinkInput.Problem) {
            symbol = "exclamationmark.circle"
            headline = PasteLinkScreen.headline(for: problem)
            hint = PasteLinkScreen.hint(for: problem)
            isError = true
            retries = false
        }

        init(_ message: ErrorMessage) {
            symbol = message.symbol
            headline = message.title
            hint = message.hint
            isError = message.isError
            retries = message.action == .retry
            technicalDetail = message.technicalDetail
            offersToolUpdate = message.offersToolUpdate
        }
    }

    @Bindable var model: AppModel
    let message: Message?

    @FocusState private var isFieldFocused: Bool
    @State private var copiedDetail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDropTargeted: Bool { model.isDropTargeted }
    private var showsMessage: Bool { message != nil && !isDropTargeted }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.dropAreaRadius, style: .circular)
        VStack(spacing: 0) {
            header
                .padding(.bottom, 16)
            Text(headline)
                .font(Typography.headline)
                .foregroundStyle(showsMessage && message?.isError == true ? Palette.error : Palette.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 16)
            LargeLinkField(
                text: $model.linkDraft,
                buttonTitle: buttonTitle,
                buttonSymbol: retries ? "arrow.clockwise" : "clipboard",
                pasteShortcut: !retries,
                buttonHint: retries ? "Lê o mesmo link de novo" : "Lê o link da área de transferência",
                isError: showsMessage && message?.isError == true,
                focus: $isFieldFocused,
                onSubmit: model.submitDraft,
                onPaste: retries ? model.retryLink : model.pasteFromClipboard
            )
            .padding(.bottom, 16.5)
            Text(hint)
                .font(Typography.body)
                .foregroundStyle(Palette.secondaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if showsMessage, message?.offersToolUpdate == true {
                ToolUpdateControl(tools: model.tools, alignment: .center)
                    .multilineTextAlignment(.center)
                    .padding(.top, 14)
            }
            if showsMessage, let detail = message?.technicalDetail, !detail.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(detail, forType: .string)
                    copiedDetail = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedDetail = false
                    }
                } label: {
                    Text(copiedDetail ? "Detalhes copiados" : "Copiar detalhes técnicos")
                        .font(Typography.bodyBold)
                        .foregroundStyle(Palette.ink)
                }
                .buttonStyle(.plainKey)
                .help(detail)
                .accessibilityHint(Text("Copia a mensagem técnica do erro para mandar a quem cuida do app"))
                .padding(.top, 10)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .frame(minHeight: Metrics.dropAreaHeight)
        .background(isDropTargeted ? Palette.accentSoft : Palette.bar, in: shape)
        .overlay {
            if isDropTargeted {
                shape.strokeBorder(Palette.accentStroke, lineWidth: 2)
            } else {
                shape.strokeBorder(
                    Palette.dashedBorder,
                    style: StrokeStyle(lineWidth: Metrics.dropAreaBorderWidth, dash: Metrics.dropAreaDash)
                )
            }
        }
        .animation(Motion.animation(Motion.fast, reduceMotion: reduceMotion), value: isDropTargeted)
        .onChange(of: model.linkDraft) { old, new in
            model.draftDidChange()
            // Colar (⌘V) no campo vazio da chamada inicial já lê o link, como o botão Colar.
            if old.isEmpty, message == nil, isFieldFocused, LinkInput.looksPasted(new) { model.submitDraft() }
        }
        // Na chamada inicial o campo já vem com o foco. Com mensagem (erro,
        // link com problema, sem internet), não: o campo sai da edição para o
        // link aparecer até onde cabe, com reticências, e o botão (Colar outro
        // ou Tentar de novo) é a ação. Um clique no campo volta a editar.
        .onAppear { isFieldFocused = message == nil }
        .onChange(of: message) { if message != nil { isFieldFocused = false } }
        .accessibilityElement(children: .contain)
    }

    private var retries: Bool { showsMessage && message?.retries == true }

    private var buttonTitle: String {
        if retries { return "Tentar de novo" }
        return message == nil ? "Colar" : "Colar outro"
    }

    @ViewBuilder
    private var header: some View {
        if showsMessage, let message {
            Image(systemName: message.symbol)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(message.isError ? Palette.error : Palette.secondaryInk)
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
                .id(message.symbol)
        } else {
            Image(.simbolo)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(height: Metrics.symbolHeight)
                .scaleEffect(isDropTargeted && !reduceMotion ? 1.06 : 1)
                .accessibilityHidden(true)
        }
    }

    private var headline: String {
        if isDropTargeted { return "Solte para usar este link" }
        if let message { return message.headline }
        return "Cole um link de vídeo"
    }

    private var hint: String {
        if isDropTargeted { return "YouTube, Instagram, X ou Pinterest." }
        if let message { return message.hint }
        return "YouTube, Instagram, X ou Pinterest. Cole ou arraste o link até aqui."
    }

    nonisolated static func headline(for problem: LinkInput.Problem) -> String {
        switch problem {
        case .empty: "Nenhum link copiado"
        case .notALink: "Isso não parece um link"
        case .unsupportedSite: "O Downly não baixa deste site"
        case .unsupportedPage: "Este link não leva a um vídeo"
        }
    }

    nonisolated static func hint(for problem: LinkInput.Problem) -> String {
        switch problem {
        case .empty: "Copie o link de um vídeo e clique em Colar."
        case .notALink: "Confira o texto ou cole o link de um vídeo."
        case .unsupportedSite: "Cole um link do YouTube, Instagram, X ou Pinterest."
        case .unsupportedPage: "Abra o vídeo ou o post e copie o link dele."
        }
    }
}
