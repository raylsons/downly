import DownlyCore
import Foundation
import Observation

/// Onde as preferências ficam. No app, `UserDefaults.standard`; nos testes e no modo de depuração
/// com pasta de suporte própria, `MemoryPreferences`: nada vai para `~/Library/Preferences`.
protocol PreferencesStorage: AnyObject {
    func string(forKey defaultName: String) -> String?
    func integer(forKey defaultName: String) -> Int
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
}

extension UserDefaults: PreferencesStorage {}

/// Preferências só na memória, apagadas quando o objeto some (testes e modo de depuração). O
/// `UserDefaults(suiteName:)` sempre acaba num `.plist` gravado pelo cfprefsd, mesmo apagando o
/// domínio no fim.
final class MemoryPreferences: PreferencesStorage {
    private var values: [String: Any] = [:]

    init() {}

    func string(forKey defaultName: String) -> String? { values[defaultName] as? String }
    func integer(forKey defaultName: String) -> Int { (values[defaultName] as? NSNumber)?.intValue ?? 0 }
    func object(forKey defaultName: String) -> Any? { values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
}

/// Preferências guardadas entre aberturas (tela de Ajustes). Observável: o que muda aqui vale na
/// hora para a janela principal e para os Ajustes.
@Observable
@MainActor
final class Preferences {
    /// Por que a pasta escolhida não serve mais.
    enum FolderProblem: Equatable, Sendable {
        /// A pasta foi apagada, renomeada ou está num disco desconectado.
        case missing
        /// O Downly não consegue gravar nela.
        case notWritable
    }

    @ObservationIgnored private let defaults: any PreferencesStorage
    /// Pastas forçadas (modo de depuração e testes); não são gravadas.
    @ObservationIgnored private let override: URL?
    @ObservationIgnored private let musicOverride: URL?

    static let videoFolderKey = "pastaDeVideos"
    static let musicFolderKey = "pastaDeMusicas"
    static let videoQualityKey = "qualidadePreferida"
    static let audioFormatKey = "formatoPreferido"
    static let concurrentKey = "downloadsAoMesmoTempo"

    /// Downloads ao mesmo tempo: de 1 a 4.
    static let concurrencyRange = 1...4
    static let defaultConcurrency = 2
    /// Qualidades oferecidas nos Ajustes (da maior para a menor).
    static let videoQualities: [VideoQuality] = [.p2160, .p1440, .p1080, .p720, .p480, .p360]

    /// Caminho gravado (pode não existir mais).
    private var storedVideoPath: String?
    private var storedMusicPath: String?
    /// Muda quando a pasta pode ter deixado de existir (ao voltar para o app), para quem observa reler.
    private var folderCheck = 0

    private(set) var preferredVideoQuality: VideoQuality
    private(set) var preferredAudioFormat: AudioFormat
    private(set) var maxConcurrentDownloads: Int

    init(defaults: any PreferencesStorage = UserDefaults.standard, overrideVideoFolder: URL? = nil, overrideMusicFolder: URL? = nil) {
        self.defaults = defaults
        self.override = overrideVideoFolder
        self.musicOverride = overrideMusicFolder ?? overrideVideoFolder
        storedVideoPath = defaults.string(forKey: Self.videoFolderKey)
        storedMusicPath = defaults.string(forKey: Self.musicFolderKey)
        let quality = VideoQuality(rawValue: defaults.integer(forKey: Self.videoQualityKey))
        preferredVideoQuality = quality.flatMap { Self.videoQualities.contains($0) ? $0 : nil } ?? .p1080
        preferredAudioFormat = defaults.string(forKey: Self.audioFormatKey).flatMap(AudioFormat.init(rawValue:)) ?? .m4a
        let concurrent = defaults.object(forKey: Self.concurrentKey) == nil
            ? Self.defaultConcurrency : defaults.integer(forKey: Self.concurrentKey)
        maxConcurrentDownloads = min(max(concurrent, Self.concurrencyRange.lowerBound), Self.concurrencyRange.upperBound)
    }

    // MARK: - Pastas

    /// Pasta padrão: Filmes.
    nonisolated static var defaultVideoFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL.homeDirectory.appending(path: "Movies", directoryHint: .isDirectory)
    }

    /// Pasta padrão das músicas: Música.
    nonisolated static var defaultMusicFolder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? URL.homeDirectory.appending(path: "Music", directoryHint: .isDirectory)
    }

    /// Pasta dos vídeos em uso: a escolhida, se ainda servir; senão Filmes.
    var videoFolder: URL {
        get {
            _ = folderCheck
            if let override { return override }
            return usable(storedVideoPath) ?? Self.defaultVideoFolder
        }
        set {
            guard override == nil else { return }
            storedVideoPath = newValue.standardizedFileURL.path
            defaults.set(storedVideoPath, forKey: Self.videoFolderKey)
        }
    }

    /// A pasta é a padrão do tipo (Filmes ou Música). Só ela pode ser criada se sumir.
    nonisolated static func isDefaultFolder(_ folder: URL, for kind: MediaKind) -> Bool {
        let standard = kind == .video ? defaultVideoFolder : defaultMusicFolder
        return folder.standardizedFileURL.path == standard.standardizedFileURL.path
    }

    /// Pasta das músicas em uso: a escolhida, se ainda servir; senão Música.
    var musicFolder: URL {
        get {
            _ = folderCheck
            if let musicOverride { return musicOverride }
            return usable(storedMusicPath) ?? Self.defaultMusicFolder
        }
        set {
            guard musicOverride == nil else { return }
            storedMusicPath = newValue.standardizedFileURL.path
            defaults.set(storedMusicPath, forKey: Self.musicFolderKey)
        }
    }

    /// A pasta escolhida para o tipo, mesmo que não sirva mais (para os Ajustes dizerem qual era).
    func chosenFolder(for kind: MediaKind) -> URL? {
        _ = folderCheck
        if kind == .video, let override { return override }
        if kind == .music, let musicOverride { return musicOverride }
        let path = kind == .video ? storedVideoPath : storedMusicPath
        return path.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// O problema da pasta escolhida para o tipo, se houver. Sem escolha, a padrão vale e não há problema.
    func folderProblem(for kind: MediaKind) -> FolderProblem? {
        guard let folder = chosenFolder(for: kind) else { return nil }
        return Self.problem(with: folder)
    }

    /// Confere uma pasta antes de aceitar (seletor) e ao mostrar os Ajustes.
    nonisolated static func problem(with folder: URL) -> FolderProblem? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .missing
        }
        return FileManager.default.isWritableFile(atPath: folder.path) ? nil : .notWritable
    }

    /// Releia as pastas (por exemplo, ao voltar para o app: uma pasta pode ter sumido).
    func recheckFolders() {
        folderCheck &+= 1
    }

    private func usable(_ path: String?) -> URL? {
        guard let path else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return Self.problem(with: url) == nil ? url : nil
    }

    /// Nome da pasta como o Finder mostra ("Filmes").
    nonisolated static func displayName(of folder: URL) -> String {
        FileManager.default.displayName(atPath: folder.path)
    }

    // MARK: - Qualidade, formato e downloads ao mesmo tempo

    func setPreferredVideoQuality(_ quality: VideoQuality) {
        preferredVideoQuality = quality
        defaults.set(quality.rawValue, forKey: Self.videoQualityKey)
    }

    func setPreferredAudioFormat(_ format: AudioFormat) {
        preferredAudioFormat = format
        defaults.set(format.rawValue, forKey: Self.audioFormatKey)
    }

    func setMaxConcurrentDownloads(_ value: Int) {
        let clamped = min(max(value, Self.concurrencyRange.lowerBound), Self.concurrencyRange.upperBound)
        maxConcurrentDownloads = clamped
        defaults.set(clamped, forKey: Self.concurrentKey)
    }
}
