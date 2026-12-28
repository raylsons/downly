import AppKit
import DownlyCore
import SwiftUI

@main
struct DownlyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        if case .failure(let error) = FontRegistry.registerBundledFonts() {
            // Sem a fonte o app segue com a do sistema; o erro fica no log.
            NSLog("Downly: não foi possível registrar a Quicksand: \(String(describing: error))")
        }
        _model = State(initialValue: AppBootstrap.makeModel())
    }

    var body: some Scene {
        Window("Downly", id: "main") {
            mainContent
        }
        // Nos testes e nos roteiros de depuração, nada da janela vai para as preferências reais.
        .restorationBehavior(AppEnvironment.isIsolated ? .disabled : .automatic)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commands {
            CommandGroup(replacing: .newItem) {}
            LibraryCommands(model: model)
            GoCommands(model: model)
        }

        Settings {
            SettingsScreen(model: model)
        }
        .windowResizability(.contentSize)
    }

    @ViewBuilder
    private var mainContent: some View {
        #if DEBUG
        DebugRoot(model: model, options: .current)
        #else
        RootView(model: model)
        #endif
    }
}

/// Monta o núcleo e o modelo uma vez só, para a cena e o delegate.
@MainActor
enum AppBootstrap {
    private(set) static var model: AppModel?
    private(set) static var locator: ToolLocator?
    /// O núcleo que o modelo usa, também para os agentes lerem links.
    private(set) static var media: (any MediaService)?
    private(set) static var paths: AppPaths?
    /// Agentes de IA (MCP): atende o `downly-mcp` no socket `agentes.sock` da pasta de suporte.
    private(set) static var agents: AgentBridge?

    /// Começa a atender os agentes de IA, depois de a fila da abertura anterior voltar. Com pasta
    /// de suporte própria (modo de depuração), o socket fica nela e não disputa com o app instalado.
    static func startAgents() {
        guard agents == nil, let model, let media, let paths else { return }
        let bridge = AgentBridge(model: model, media: media)
        bridge.start(support: paths.support)
        agents = bridge
    }

    static func makeModel() -> AppModel {
        if let model { return model }
        var paths = AppPaths.standard
        var videoFolder: URL?
        var musicFolder: URL?
        #if DEBUG
        let options = DebugLaunchOptions.current
        if let support = options.supportDirectory { paths = AppPaths(support: support) }
        videoFolder = options.destination
        musicFolder = options.musicDestination
        #endif
        let locator = ToolLocator(supportDirectory: paths.support)
        var service: any MediaService = Downloader(locator: locator, workDirectory: paths.partials)
        var thumbnails = ThumbnailStore()
        var defaults: any PreferencesStorage = UserDefaults.standard
        var freeSpace: @Sendable (URL) -> Int64? = AppModel.systemFreeSpace
        #if DEBUG
        // Com uma pasta de suporte própria, as preferências também são próprias, vazias e só na
        // memória: os roteiros não leem nem gravam os Ajustes de quem usa o app (nem criam um
        // `.plist` à parte em ~/Library/Preferences).
        if options.supportDirectory != nil {
            defaults = MemoryPreferences()
        }
        if let bytes = options.freeSpace { freeSpace = { _ in bytes } }
        if options.simulateOffline { service = OfflineMediaService(base: service) }
        if let nth = options.failNthDownload { service = FailingMediaService(base: service, failingOrdinal: nth) }
        if let images = options.simulatedImages {
            service = SimulatedMediaService()
            thumbnails = ThumbnailStore(fetcher: SimulatedMediaService.fetcher(images: images))
        }
        #endif
        let model = AppModel(
            service: service, paths: paths,
            preferences: Preferences(defaults: defaults, overrideVideoFolder: videoFolder, overrideMusicFolder: musicFolder),
            thumbnails: thumbnails,
            tools: .live(locator: locator),
            freeSpace: freeSpace
        )
        self.model = model
        self.locator = locator
        self.media = service
        self.paths = paths
        return model
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// O usuário já confirmou sair com download em andamento.
    private var quitConfirmed = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        DebugLaunchOptions.current.applyAppearance()
        #endif
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // O anel de foco só aparece depois de uma tecla, como em `:focus-visible`.
        KeyboardFocus.shared.install()
        // Nos testes o app só hospeda o pacote de testes: a janela fica
        // transparente e não recebe cliques, e nada da fila real é tocado.
        if AppEnvironment.isRunningTests {
            for window in NSApp.windows {
                window.alphaValue = 0
                window.ignoresMouseEvents = true
                window.setFrameAutosaveName("")
            }
            return
        }
        guard let model = AppBootstrap.model, let locator = AppBootstrap.locator else { return }
        // Ferramentas que ficaram órfãs de uma execução que caiu.
        ProcessCleanup.terminateOrphans(inside: locator.toolFolders)
        Task {
            await model.start()
            AppBootstrap.startAgents()
            #if DEBUG
            await DebugScript.runIfRequested(model: model)
            #endif
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppEnvironment.isRunningTests
    }

    /// Sair (⌘Q, menu ou fechar a janela) com download em andamento pede
    /// confirmação. Em qualquer caso a fila é pausada, os processos são
    /// encerrados e os parciais ficam para continuar na próxima abertura.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !AppEnvironment.isRunningTests, let model = AppBootstrap.model, model.isStarted else {
            return .terminateNow
        }
        if model.hasActiveDownloads, !quitConfirmed {
            guard QuitConfirmation.ask() else { return .terminateCancel }
            quitConfirmed = true
        }
        Task { @MainActor in
            await model.prepareForQuit()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Garantia final: nenhum yt-dlp, ffmpeg ou deno fica rodando.
        ProcessCleanup.terminateAllRunning()
        MainActor.assumeIsolated { AppBootstrap.agents?.stop() }
    }
}

/// Aviso antes de sair com download em andamento.
@MainActor
enum QuitConfirmation {
    static func ask() -> Bool {
        #if DEBUG
        if DebugLaunchOptions.current.autoConfirmQuit { return true }
        #endif
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Sair com um download em andamento?"
        alert.informativeText = "O download fica pausado. O que já foi baixado continua guardado, e ele segue de onde parou quando você abrir o Downly de novo."
        alert.addButton(withTitle: "Continuar baixando")
        alert.addButton(withTitle: "Pausar e sair")
        return alert.runModal() == .alertSecondButtonReturn
    }
}

enum AppEnvironment {
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// O app não deve gravar nada nas preferências de quem o usa: hospedando os testes ou, no modo
    /// de depuração, com pasta de suporte própria (roteiros). A posição da janela não é guardada.
    @MainActor static var isIsolated: Bool {
        #if DEBUG
        if DebugLaunchOptions.current.supportDirectory != nil { return true }
        #endif
        return isRunningTests
    }
}

/// Menu Ir: o caminho entre a prévia, os downloads e Baixados, com atalhos.
struct GoCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Ir") {
            Button("Voltar à prévia") { model.returnToPreview() }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(model.parkedScreen == nil)
            Button("Downloads") { model.showDownloads() }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(model.downloads.isEmpty || model.screen == .downloads)
            Button("Baixados") { model.showLibrary() }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(model.libraryRecords.isEmpty || model.screen == .library)
        }
    }
}

/// Menu Arquivo: as ações do item de Baixados que tem o foco do teclado.
struct LibraryCommands: Commands {
    let model: AppModel
    @FocusedValue(\.libraryRecordID) private var recordID

    var body: some Commands {
        CommandGroup(after: .newItem) {
            let record = recordID.flatMap { id in model.libraryRecords.first { $0.id == id } }
            let missing = record.map(model.isMissing) ?? true
            Button("Abrir") { if let recordID { model.openRecord(recordID) } }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(record == nil || missing)
            Button("Mostrar no Finder") { if let recordID { model.revealRecord(recordID) } }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(record == nil || missing)
            Button("Copiar link original") { if let recordID { model.copyOriginalLink(recordID) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(record?.originalLink == nil)
            Button(LibraryPresentation.removeTitle) { if let recordID { model.removeRecords([recordID]) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(record == nil)
        }
    }
}
