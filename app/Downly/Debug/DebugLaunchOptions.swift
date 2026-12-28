#if DEBUG
import AppKit
import SwiftUI

/// Modo de depuração (só DEBUG): abre o app numa tela escolhida, em claro ou
/// escuro, e pode salvar um PNG 2x da janela para comparar com
/// `design/telas/`. Os valores vêm dos argumentos de abertura, por exemplo:
///
///     open -g -n Downly.app --args -DownlyScreen colar-link \
///         -DownlyAppearance escuro -DownlyDragging YES \
///         -DownlyCapture /tmp/tela.png
///
/// Veja `app/README.md`.
struct DebugLaunchOptions: Sendable {
    enum Screen: String, CaseIterable, Sendable {
        case start = "colar-link"
        case linkProblem = "link-com-problema"
        /// Lê o link de `-DownlyInput` como se tivesse sido colado.
        case link = "link"
        case components = "componentes"
    }

    enum Appearance: String, Sendable {
        case system = "sistema"
        case light = "claro"
        case dark = "escuro"
    }

    var screen: Screen = .start
    var appearance: Appearance = .system
    /// Mostra o estado de link arrastado sobre a janela.
    var isDragging = false
    /// Texto usado nas telas de problema e de link recebido.
    var input: String?
    /// Caminho do PNG. Com ele, o app captura a janela e fecha sozinho.
    var capturePath: String?
    /// Espera antes da captura, em segundos.
    var captureDelay: Double = 1.0
    /// Finge uma tela com esta altura útil, para conferir a rolagem.
    var screenHeight: CGFloat?
    /// Pasta no lugar de `Application Support/Downly` (fila, parciais, registro).
    var supportDirectory: URL?
    /// Pasta de destino dos vídeos, sem gravar nas preferências (e das
    /// músicas, se `-DownlyMusicDestination` não vier).
    var destination: URL?
    /// Pasta de destino das músicas, sem gravar nas preferências.
    var musicDestination: URL?
    /// Vídeo ou música marcado depois que a prévia abre (`video`, `musica`).
    var mediaKind: MediaKind?
    /// O n-ésimo download (1, 2…) falha na primeira tentativa, para ver e
    /// capturar um item com falha numa playlist real.
    var failNthDownload: Int?
    /// O núcleo responde "sem internet" a toda leitura de link.
    var simulateOffline = false
    /// Núcleo simulado com os dados do protótipo; a pasta tem as imagens de
    /// `design/exemplos/` (`SimulatedMediaService`).
    var simulatedImages: URL?
    /// Roteiro automático (`DebugScript`): `ponta-a-ponta`, `reabrir`, `capturar`.
    var script: String?
    /// Pasta onde o roteiro salva as capturas.
    var captureDirectory: URL?
    /// Relatório JSON do roteiro.
    var reportPath: URL?
    /// Confirma sozinho a saída com download em andamento.
    var autoConfirmQuit = false
    /// Espaço livre fingido no disco de destino, em bytes (aviso de espaço insuficiente).
    var freeSpace: Int64?

    static let current = DebugLaunchOptions(defaults: .standard)

    init(defaults: UserDefaults) {
        if let raw = defaults.string(forKey: "DownlyScreen"), let screen = Screen(rawValue: raw) {
            self.screen = screen
        }
        if let raw = defaults.string(forKey: "DownlyAppearance"), let appearance = Appearance(rawValue: raw) {
            self.appearance = appearance
        }
        isDragging = defaults.bool(forKey: "DownlyDragging")
        input = defaults.string(forKey: "DownlyInput")
        capturePath = defaults.string(forKey: "DownlyCapture")
        if defaults.object(forKey: "DownlyScreenHeight") != nil {
            screenHeight = max(120, defaults.double(forKey: "DownlyScreenHeight"))
        }
        supportDirectory = defaults.string(forKey: "DownlySupportDirectory").map { URL(fileURLWithPath: $0, isDirectory: true) }
        destination = defaults.string(forKey: "DownlyDestination").map { URL(fileURLWithPath: $0, isDirectory: true) }
        musicDestination = defaults.string(forKey: "DownlyMusicDestination").map { URL(fileURLWithPath: $0, isDirectory: true) }
        switch defaults.string(forKey: "DownlyMediaKind") {
        case "musica": mediaKind = .music
        case "video": mediaKind = .video
        default: break
        }
        if defaults.integer(forKey: "DownlyFailNth") > 0 { failNthDownload = defaults.integer(forKey: "DownlyFailNth") }
        simulateOffline = defaults.bool(forKey: "DownlySimulateOffline")
        simulatedImages = defaults.string(forKey: "DownlySimulated").map { URL(fileURLWithPath: $0, isDirectory: true) }
        script = defaults.string(forKey: "DownlyScript")
        captureDirectory = defaults.string(forKey: "DownlyCaptureDir").map { URL(fileURLWithPath: $0, isDirectory: true) }
        reportPath = defaults.string(forKey: "DownlyReport").map { URL(fileURLWithPath: $0) }
        autoConfirmQuit = defaults.bool(forKey: "DownlyAutoConfirmQuit")
        if let raw = defaults.string(forKey: "DownlyFreeSpace"), let bytes = Int64(raw) { freeSpace = bytes }
        if defaults.object(forKey: "DownlyCaptureDelay") != nil {
            captureDelay = max(0.2, defaults.double(forKey: "DownlyCaptureDelay"))
        }
    }

    init() {}

    /// Prepara a tela pedida, depois que o modelo começou.
    @MainActor
    func applyScreen(to model: AppModel) {
        switch screen {
        case .start, .components:
            break
        case .linkProblem:
            model.submit(input ?? "vimeo.com/76979871")
        case .link:
            model.submit(input ?? "https://www.youtube.com/watch?v=Z4C82eyhwgU")
        }
        model.isDropTargeted = isDragging
    }

    @MainActor
    func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Raiz usada em DEBUG: a janela normal ou a galeria de componentes, e a
/// captura quando pedida.
struct DebugRoot: View {
    let model: AppModel
    let options: DebugLaunchOptions

    var body: some View {
        Group {
            if options.screen == .components {
                ComponentGallery()
            } else {
                RootView(model: model)
            }
        }
        .task {
            if options.script == nil { options.applyScreen(to: model) }
            guard let path = options.capturePath, options.script == nil else { return }
            // A janela real não aparece durante a captura.
            NSApp.windows.forEach { $0.alphaValue = 0 }
            try? await Task.sleep(for: .seconds(options.captureDelay))
            let content: AnyView
            let size: NSSize
            if options.screen == .components {
                content = AnyView(ComponentGallery())
                size = NSSize(width: 1240, height: 314)
            } else {
                content = AnyView(RootView(model: model))
                size = NSSize(width: Metrics.windowWidth, height: 384)
            }
            await WindowSnapshot.capture(
                content: content,
                size: size,
                to: URL(fileURLWithPath: path),
                includeChrome: options.screen != .components
            )
            AppTermination.request()
        }
    }
}
#endif
