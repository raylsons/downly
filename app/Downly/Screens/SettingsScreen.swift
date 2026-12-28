import AppKit
import DownlyCore
import SwiftUI

/// Ajustes (sem desenho; segue o DESIGN.md com os componentes que já existem): pastas de vídeos
/// e de músicas, qualidade e formato preferidos, downloads ao mesmo tempo e o estado das
/// ferramentas, com "Procurar atualização" para o yt-dlp. Tudo vale na hora.
struct SettingsScreen: View {
    @Bindable var model: AppModel

    @State private var isShowingAbout = false

    static let width: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Palette.separator.frame(height: 1)
                .padding(.horizontal, -Metrics.contentPadding)
                .padding(.top, -Metrics.contentPadding - 4)
                .padding(.bottom, Metrics.contentPadding + 4)
            SettingsSection(title: "Pastas") {
                FolderSetting(model: model, kind: .video)
                FolderSetting(model: model, kind: .music)
                    .padding(.top, 12)
            }
            divider
            SettingsSection(title: "Downloads") {
                DownloadPreferences(model: model)
            }
            divider
            SettingsSection(title: "Ferramentas") {
                ToolsSettings(tools: model.tools)
            }
            divider
            Button("Sobre e licenças") { isShowingAbout = true }
                .buttonStyle(TextActionStyle(size: 13))
                .accessibilityHint(Text("Versão do Downly e as licenças dos componentes"))
        }
        .padding(Metrics.contentPadding)
        .padding(.top, 4)
        .frame(width: Self.width, alignment: .leading)
        .background(Palette.window)
        // A barra de título da janela dos Ajustes no tom `barra`, como a da janela principal
        // (o padrão do sistema fica quase preto no escuro).
        .background(WindowConfigurator { window in
            window.titlebarAppearsTransparent = true
            window.backgroundColor = ColorToken.bar.nsColor
        })
        .task {
            model.preferences.recheckFolders()
            await model.tools.refreshStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.preferences.recheckFolders()
        }
        .sheet(isPresented: $isShowingAbout) {
            AboutScreen(versions: AboutText.versions(tools: model.tools)) { isShowingAbout = false }
        }
    }

    private var divider: some View {
        Palette.separator.frame(height: 1)
            .padding(.vertical, 20)
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Typography.title)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 14)
            content()
        }
    }
}

/// Rótulo à esquerda e o controle à direita.
private struct SettingRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(Typography.bodySemibold)
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 12)
            control()
        }
        .frame(minHeight: Metrics.secondaryButtonHeight)
    }
}

// MARK: - Pastas

/// "Vídeos · Filmes ⌄", com o aviso quando a pasta escolhida sumiu ou não deixa gravar.
private struct FolderSetting: View {
    let model: AppModel
    let kind: MediaKind

    /// A última escolha no seletor foi recusada.
    @State private var rejected: (url: URL, problem: Preferences.FolderProblem)?

    var body: some View {
        let current = kind == .video ? model.videoFolder : model.musicFolder
        let label = kind == .video ? "Vídeos" : "Músicas"
        VStack(alignment: .leading, spacing: 6) {
            SettingRow(label: label) {
                FolderPicker(folderName: Preferences.displayName(of: current), showsPrefix: false,
                             accessibilityName: "Pasta de \(label.lowercased()): \(Preferences.displayName(of: current))") {
                    Task { await choose(startingAt: current) }
                }
                .fixedSize()
            }
            if let message {
                Label {
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                }
                .font(Typography.caption)
                .foregroundStyle(Palette.error)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var message: String? {
        if let rejected { return SettingsText.rejected(rejected.url, rejected.problem) }
        guard let problem = model.preferences.folderProblem(for: kind),
              let chosen = model.preferences.chosenFolder(for: kind)
        else { return nil }
        return SettingsText.problem(chosen, problem, kind: kind)
    }

    private func choose(startingAt folder: URL) async {
        let message = kind == .video ? "Escolha a pasta dos vídeos" : "Escolha a pasta das músicas"
        guard let url = await FolderPanel.chooseFolder(startingAt: folder, message: message) else { return }
        if let problem = model.chooseFolder(url, for: kind) {
            rejected = (url, problem)
        } else {
            rejected = nil
        }
    }
}

/// Textos dos Ajustes, sem SwiftUI (testáveis).
enum SettingsText {
    static func problem(_ folder: URL, _ problem: Preferences.FolderProblem, kind: MediaKind) -> String {
        let name = folder.lastPathComponent
        let fallback = kind == .video
            ? "Os vídeos vão para \(Preferences.displayName(of: Preferences.defaultVideoFolder))"
            : "As músicas vão para \(Preferences.displayName(of: Preferences.defaultMusicFolder))"
        switch problem {
        case .missing:
            return "A pasta “\(name)” não existe mais. \(fallback) até você escolher outra."
        case .notWritable:
            return "O Downly não tem permissão para gravar em “\(name)”. \(fallback) até você escolher outra."
        }
    }

    static func rejected(_ folder: URL, _ problem: Preferences.FolderProblem) -> String {
        switch problem {
        case .missing: "A pasta “\(folder.lastPathComponent)” não existe. Escolha outra."
        case .notWritable: "O Downly não tem permissão para gravar em “\(folder.lastPathComponent)”. Escolha outra pasta."
        }
    }

    static func qualityLabel(_ quality: VideoQuality) -> String {
        "\(quality.label) · \(quality.subtitle)"
    }
}

// MARK: - Downloads

private struct DownloadPreferences: View {
    let model: AppModel

    var body: some View {
        let preferences = model.preferences
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(label: "Qualidade de vídeo") {
                    MenuChip(value: preferences.preferredVideoQuality.label, accessibilityName: "Qualidade de vídeo preferida") {
                        Picker("Qualidade de vídeo preferida", selection: Binding(
                            get: { preferences.preferredVideoQuality },
                            set: { model.setPreferredVideoQuality($0) }
                        )) {
                            ForEach(Preferences.videoQualities) { quality in
                                Text(SettingsText.qualityLabel(quality)).tag(quality)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                }
                Text("Se o vídeo não tiver essa qualidade, o Downly marca a mais próxima abaixo.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingRow(label: "Formato de música") {
                MenuChip(value: preferences.preferredAudioFormat.label, accessibilityName: "Formato de música preferido") {
                    Picker("Formato de música preferido", selection: Binding(
                        get: { preferences.preferredAudioFormat },
                        set: { model.setPreferredAudioFormat($0) }
                    )) {
                        ForEach(AudioFormat.allCases) { format in
                            Text("\(format.label) · \(format.subtitle)").tag(format)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            SettingRow(label: "Downloads ao mesmo tempo") {
                SegmentedChoice(
                    options: Preferences.concurrencyRange.map { (value: $0, title: "\($0)") },
                    selection: Binding(
                        get: { preferences.maxConcurrentDownloads },
                        set: { model.setMaxConcurrentDownloads($0) }
                    ),
                    accessibilityName: "Downloads ao mesmo tempo",
                    segmentWidth: 40
                )
                .fixedSize()
            }
        }
    }
}

// MARK: - Ferramentas

struct ToolsSettings: View {
    let tools: ToolsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if tools.rows.isEmpty {
                HStack(spacing: 8) {
                    if !tools.hasCheckedStatus || tools.isCheckingStatus {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(Text("Conferindo"))
                    }
                    Text(tools.hasCheckedStatus ? "Não foi possível conferir as ferramentas." : "Conferindo as ferramentas…")
                        .font(Typography.body)
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
            ForEach(tools.rows) { row in
                ToolRow(row: row)
            }
            // A atualização fica embaixo da lista (só o yt-dlp se atualiza), para as três linhas
            // terem o mesmo ritmo.
            VStack(alignment: .leading, spacing: 10) {
                Text("Os sites mudam com frequência. Se um vídeo parar de abrir, atualize o yt-dlp.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                ToolUpdateControl(tools: tools)
            }
            .padding(.top, 12)
        }
    }
}

/// "yt-dlp  2026.12.12 · Veio com o app      ✓ Funciona".
private struct ToolRow: View {
    let row: ToolsModel.Row

    var body: some View {
        HStack(spacing: 10) {
            Text(row.name)
                .font(Typography.listTitle)
                .foregroundStyle(Palette.ink)
                .frame(width: 64, alignment: .leading)
            Text([row.version, row.detail].compactMap { $0 }.joined(separator: " · "))
                .font(Typography.body)
                .foregroundStyle(Palette.secondaryInk)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Label(row.isWorking ? "Funciona" : "Não funciona",
                  systemImage: row.isWorking ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(Typography.bodySemibold)
                .foregroundStyle(row.isWorking ? Palette.done : Palette.error)
                .labelStyle(TightLabelStyle())
        }
        .frame(minHeight: 30)
        .accessibilityElement(children: .combine)
    }
}

/// Ícone e texto com 5 de espaço.
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 12, weight: .semibold))
            configuration.title
        }
    }
}

/// "Procurar atualização" e o andamento: etapa com indicador, resultado ou falha em linguagem
/// comum. Usado nos Ajustes e na tela de erro "O YouTube mudou".
struct ToolUpdateControl: View {
    let tools: ToolsModel
    var buttonTitle = "Procurar atualização"
    var alignment: HorizontalAlignment = .leading

    @State private var copied = false

    var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            if !tools.update.isRunning {
                Button { tools.checkForUpdate() } label: {
                    IconLabel.secondary(buttonTitle, systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(SecondaryButtonStyle())
                .focusEffectDisabled()
                .accessibilityHint(Text("Procura uma versão mais nova do yt-dlp, a parte que lê os sites"))
            }
            status
        }
        .animation(Motion.fast, value: tools.update)
    }

    @ViewBuilder
    private var status: some View {
        switch tools.update {
        case .idle:
            EmptyView()
        case .running(let text):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(text)
                    .font(Typography.bodySemibold)
                    .foregroundStyle(Palette.ink)
            }
            .frame(minHeight: Metrics.secondaryButtonHeight)
            .accessibilityElement(children: .combine)
        case .finished(let text):
            Label(text, systemImage: "checkmark.circle.fill")
                .font(Typography.body)
                .foregroundStyle(Palette.done)
                .labelStyle(TightLabelStyle())
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let title, let hint, let detail):
            VStack(alignment: alignment, spacing: 3) {
                Label(title, systemImage: "exclamationmark.circle")
                    .font(Typography.bodyBold)
                    .foregroundStyle(Palette.error)
                    .labelStyle(TightLabelStyle())
                Text(hint)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Button(copied ? "Detalhes copiados" : "Copiar detalhes técnicos") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(detail, forType: .string)
                        copied = true
                    }
                    .buttonStyle(TextActionStyle(size: 12))
                    .help(detail)
                }
            }
        }
    }
}

// MARK: - Sobre e licenças

/// Um componente de terceiros dentro do app: nome, versão, licença, origem e os textos.
struct AboutComponent: Identifiable, Equatable {
    struct License: Identifiable, Equatable {
        var id: String { title }
        let title: String
        /// Arquivo no bundle com o texto completo.
        let resource: URL?
    }

    var id: String { name }
    let name: String
    let role: String
    let version: String?
    let license: String
    let origin: String
    /// Onde obter o código-fonte, quando a licença pede.
    var sourceNote: String?
    let licenses: [License]
}

/// Versão, uso pessoal e os componentes que vão dentro do app, com o texto completo de cada
/// licença numa segunda página da mesma folha.
struct AboutScreen: View {
    var versions: [String: String]
    let onClose: () -> Void

    @State private var shownLicense: AboutComponent.License?

    /// `license`: abre direto no texto de uma licença (capturas).
    init(versions: [String: String] = AboutText.bundledVersions, license: AboutComponent.License? = nil,
         onClose: @escaping () -> Void) {
        self.versions = versions
        self.onClose = onClose
        _shownLicense = State(initialValue: license)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let shownLicense {
                LicensePage(license: shownLicense) { self.shownLicense = nil }
            } else {
                overview
            }
            HStack {
                Spacer()
                Button("Fechar", action: onClose)
                    .buttonStyle(SecondaryButtonStyle())
                    .focusEffectDisabled()
                    .keyboardShortcut(shownLicense == nil ? .cancelAction : nil)
            }
            .padding(.top, 16)
        }
        .padding(Metrics.contentPadding)
        .frame(width: 520, height: 580)
        .background(Palette.window)
        .onExitCommand { if shownLicense != nil { shownLicense = nil } else { onClose() } }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(.simbolo)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Downly")
                        .font(Typography.title)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(AboutText.version)
                        .font(Typography.caption)
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
            Text("Para uso pessoal, com conteúdo que você pode baixar. Os termos do YouTube e dos outros sites restringem downloads.")
                .font(Typography.body)
                .foregroundStyle(Palette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            Text("Componentes")
                .font(Typography.format)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 20)
                .padding(.bottom, 4)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(AboutText.components(versions: versions).enumerated()), id: \.element.id) { index, component in
                        if index > 0 { Palette.separator.frame(height: 1) }
                        ComponentRow(component: component) { shownLicense = $0 }
                    }
                }
            }
            .scrollIndicators(.automatic)
        }
    }
}

/// "ffmpeg e ffprobe · 9.1 · GPL versão 3", a origem e os botões das licenças.
private struct ComponentRow: View {
    let component: AboutComponent
    let show: (AboutComponent.License) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(component.name)
                    .font(Typography.listTitle)
                    .foregroundStyle(Palette.ink)
                if let version = component.version {
                    Text(version)
                        .font(Typography.body)
                        .foregroundStyle(Palette.secondaryInk)
                }
                Spacer(minLength: 8)
                Text(component.license)
                    .font(Typography.bodySemibold)
                    .foregroundStyle(Palette.ink)
            }
            .accessibilityElement(children: .combine)
            Text(component.role)
                .font(Typography.caption)
                .foregroundStyle(Palette.secondaryInk)
            Text("Origem: \(component.origin)")
                .font(Typography.caption)
                .foregroundStyle(Palette.secondaryInk)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let note = component.sourceNote {
                Text(note)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryInk)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 16) {
                ForEach(component.licenses) { license in
                    Button(license.title) { show(license) }
                        .buttonStyle(TextActionStyle(size: 13))
                        .disabled(license.resource == nil)
                        .accessibilityHint(Text("Mostra o texto completo"))
                }
            }
            .padding(.top, 5)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// O texto completo de uma licença, com "Voltar".
private struct LicensePage: View {
    let license: AboutComponent.License
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button(action: onBack) {
                    IconLabel(title: "Voltar", systemImage: "chevron.left", iconSize: 11, spacing: 4)
                }
                .buttonStyle(TextActionStyle(size: 13))
                .keyboardShortcut(.cancelAction)
                Spacer()
            }
            Text(license.title)
                .font(Typography.format)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            LicenseTextView(text: AboutText.text(of: license))
                .background(Palette.bar, in: RoundedRectangle(cornerRadius: Metrics.secondaryButtonRadius, style: .circular))
                .clipShape(RoundedRectangle(cornerRadius: Metrics.secondaryButtonRadius, style: .circular))
                .accessibilityLabel(Text(license.title))
        }
    }
}

/// Texto longo, rolável e selecionável (o THIRD_PARTY_LICENSES do yt-dlp tem 245 KB). Um
/// `NSTextView` desenha isso sem travar; as cores seguem os tokens e a aparência na hora.
struct LicenseTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textColor = ColorToken.ink.nsColor
        textView.setAccessibilityLabel("Texto da licença")
        textView.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
    }
}

enum AboutText {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Versão \(short) (\(build))"
    }

    /// Versões das ferramentas que vieram no app (`ferramentas-versoes.tsv`, gravado no build).
    static var bundledVersions: [String: String] {
        guard let url = Bundle.main.url(forResource: "ferramentas-versoes", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [:] }
        return parseVersions(text)
    }

    /// "nome<TAB>versão<TAB>…" por linha; linhas com "#" são comentário.
    static func parseVersions(_ text: String) -> [String: String] {
        var versions: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            if fields.count >= 2 { versions[String(fields[0])] = String(fields[1]) }
        }
        return versions
    }

    /// As versões do app e, para o yt-dlp, a que está em uso (pode ter sido atualizada).
    @MainActor
    static func versions(tools: ToolsModel) -> [String: String] {
        var versions = bundledVersions
        if let current = tools.rows.first(where: { $0.name == "yt-dlp" })?.version { versions["yt-dlp"] = current }
        return versions
    }

    /// Versão da Quicksand embutida ("3.006").
    static var fontVersion: String? {
        let font = Typography.nsFont(13, .medium)
        guard let name = CTFontCopyName(font, kCTFontVersionNameKey) as String? else { return nil }
        return name.replacingOccurrences(of: "Version ", with: "")
    }

    static func resource(_ name: String, _ ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
    }

    /// yt-dlp traz no próprio pacote as licenças de tudo o que vai dentro dele.
    static var ytDlpThirdPartyLicenses: URL? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/Resources/yt-dlp/_internal/THIRD_PARTY_LICENSES.txt")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func components(versions: [String: String]) -> [AboutComponent] {
        [
            AboutComponent(
                name: "yt-dlp", role: "Lê os links e baixa os vídeos.", version: versions["yt-dlp"],
                license: "Unlicense", origin: "github.com/yt-dlp/yt-dlp",
                sourceNote: "Leva componentes de terceiros, cada um com a sua licença.",
                licenses: [
                    .init(title: "Licença do yt-dlp", resource: resource("yt-dlp-Unlicense", "txt")),
                    .init(title: "Componentes do yt-dlp", resource: ytDlpThirdPartyLicenses),
                ]
            ),
            AboutComponent(
                name: "ffmpeg e ffprobe", role: "Juntam vídeo e áudio e convertem os arquivos.",
                version: versions["ffmpeg"], license: "GPL versão 3",
                origin: "ffmpeg.org, compilado para Mac por Martin Riedl (ffmpeg.martin-riedl.de)",
                sourceNote: "Código-fonte: no mesmo lugar em que o Downly foi baixado. Originais em ffmpeg.org/releases e git.martin-riedl.de/ffmpeg/build-script.",
                licenses: [.init(title: "Licença do ffmpeg (GPLv3)", resource: resource("ffmpeg-GPLv3", "txt"))]
            ),
            AboutComponent(
                name: "deno", role: "Roda o JavaScript que o yt-dlp usa no YouTube.", version: versions["deno"],
                license: "MIT", origin: "github.com/denoland/deno",
                licenses: [.init(title: "Licença do deno", resource: resource("deno-MIT", "txt"))]
            ),
            AboutComponent(
                name: "Quicksand", role: "A fonte do app.", version: fontVersion,
                license: "SIL Open Font License 1.1", origin: "github.com/andrew-paglinawan/QuicksandFamily",
                licenses: [.init(title: "Licença da fonte", resource: resource("OFL", "txt"))]
            ),
        ]
    }

    /// O texto de uma licença, lido do bundle.
    static func text(of license: AboutComponent.License) -> String {
        guard let url = license.resource,
              let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
        else { return "O texto desta licença não está no app." }
        return text
    }
}
