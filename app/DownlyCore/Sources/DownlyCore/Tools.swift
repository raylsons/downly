import Darwin
import Foundation
import Synchronization

/// Caminhos absolutos das quatro ferramentas. Nada vem do PATH.
public struct ToolPaths: Sendable, Hashable, Codable {
    public var ytDlp: URL
    public var ffmpeg: URL
    public var ffprobe: URL
    public var deno: URL

    public init(ytDlp: URL, ffmpeg: URL, ffprobe: URL, deno: URL) {
        self.ytDlp = ytDlp
        self.ffmpeg = ffmpeg
        self.ffprobe = ffprobe
        self.deno = deno
    }

    /// Onde `Ferramentas/assinar.sh` deixa as ferramentas dentro do Downly.app.
    public static func embedded(in bundle: Bundle = .main) -> ToolPaths {
        let contents = bundle.bundleURL.appending(path: "Contents")
        let helpers = contents.appending(path: "Helpers")
        return ToolPaths(
            ytDlp: contents.appending(path: "Resources/yt-dlp/yt-dlp_macos"),
            ffmpeg: helpers.appending(path: "ffmpeg"),
            ffprobe: helpers.appending(path: "ffprobe"),
            deno: helpers.appending(path: "deno")
        )
    }

    /// O formato de `app/Ferramentas/bin/` (testes e desenvolvimento).
    public static func preparedFolder(_ bin: URL) -> ToolPaths {
        ToolPaths(
            ytDlp: bin.appending(path: "yt-dlp/yt-dlp_macos"),
            ffmpeg: bin.appending(path: "ffmpeg"),
            ffprobe: bin.appending(path: "ffprobe"),
            deno: bin.appending(path: "deno")
        )
    }

    /// Pastas onde estão os executáveis (para `ProcessCleanup.terminateOrphans`).
    public var folders: [URL] {
        Array(Set([ytDlp, ffmpeg, ffprobe, deno].map { $0.deletingLastPathComponent() }))
    }
}

/// De onde veio o yt-dlp em uso.
public enum ToolOrigin: String, Sendable, Hashable, Codable {
    /// O que vem dentro do app.
    case embedded
    /// Baixado pela atualização própria, em Application Support.
    case updated
}

/// Ferramentas conferidas e prontas para uso.
public struct ResolvedTools: Sendable, Hashable {
    /// `ytDlp` aponta para a versão escolhida (embutida ou atualizada).
    public let paths: ToolPaths
    public let ytDlpVersion: String
    public let ytDlpOrigin: ToolOrigin
    /// Ambiente mínimo passado a todos os processos.
    public let environment: [String: String]
    let cacheDirectory: URL

    /// Argumentos comuns a toda chamada do yt-dlp: sem configuração do usuário, sem plugins,
    /// deno e ffmpeg embutidos por caminho absoluto.
    var ytDlpBaseArguments: [String] {
        [
            "--ignore-config",
            "--no-plugin-dirs",
            "--no-js-runtimes",
            "--js-runtimes", "deno:\(paths.deno.path)",
            "--ffmpeg-location", paths.ffmpeg.deletingLastPathComponent().path,
            "--cache-dir", cacheDirectory.path,
            "--color", "no_color",
            "--no-update",
        ]
    }
}

/// Estado de uma ferramenta, para a tela de Ajustes.
public struct ToolStatus: Sendable, Hashable, Identifiable {
    /// Público para o app montar estados de teste e do modo de depuração.
    public init(name: String, path: URL, version: String?, origin: ToolOrigin) {
        self.name = name
        self.path = path
        self.version = version
        self.origin = origin
    }

    public var id: String { "\(name)-\(origin.rawValue)" }
    public let name: String
    public let path: URL
    public let version: String?
    public let origin: ToolOrigin
    public var isWorking: Bool { version != nil }
}

/// Acha as ferramentas por caminho absoluto e escolhe o yt-dlp.
///
/// O yt-dlp pode existir em dois lugares: o embutido no app e o atualizado em
/// `~/Library/Application Support/Downly/yt-dlp/atual`. Vale a versão mais nova que responder
/// a `--version`; se a atualizada quebrar, a embutida assume.
///
/// A atualizada só é considerada (e só é executada) se a pasta dela bater com o manifesto
/// gravado na instalação (`YtDlpManifest`): qualquer arquivo a mais, a menos ou diferente,
/// link para fora, `atual` que não seja o link criado pela atualização ou manifesto ausente
/// fazem a embutida assumir.
public struct ToolLocator: Sendable {
    public let embedded: ToolPaths
    public let supportDirectory: URL

    /// - Parameters:
    ///   - embedded: caminhos das ferramentas que acompanham o app. Padrão: dentro do bundle.
    ///   - supportDirectory: pasta do Downly em Application Support (atualizações, cache, parciais).
    public init(embedded: ToolPaths = .embedded(), supportDirectory: URL = ToolLocator.defaultSupportDirectory) {
        self.embedded = embedded
        self.supportDirectory = supportDirectory
    }

    /// `~/Library/Application Support/Downly`.
    public static var defaultSupportDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Downly", directoryHint: .isDirectory)
    }

    /// Todas as pastas de onde o Downly roda ferramentas: as embutidas e a do yt-dlp atualizado.
    /// Passe para `ProcessCleanup.terminateOrphans(inside:)` ao abrir o app.
    public var toolFolders: [URL] { embedded.folders + [updatesDirectory] }

    var updatesDirectory: URL { supportDirectory.appending(path: "yt-dlp", directoryHint: .isDirectory) }
    var updatedYtDlp: URL { updatesDirectory.appending(path: "atual/yt-dlp_macos") }
    var manifestsDirectory: URL { updatesDirectory.appending(path: "manifestos", directoryHint: .isDirectory) }
    func versionFolder(_ version: String) -> URL {
        updatesDirectory.appending(path: "versoes/\(version)", directoryHint: .isDirectory)
    }
    func manifestURL(for version: String) -> URL {
        manifestsDirectory.appending(path: "\(version).json")
    }

    /// O yt-dlp atualizado, só se a pasta da versão ativa bater com o manifesto. Nada é
    /// executado antes disso. Devolve o caminho dentro de `versoes/<versão>`, não pelo link.
    func verifiedUpdate() -> (executable: URL, version: String)? {
        let link = updatesDirectory.appending(path: "atual")
        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return nil }
        let parts = destination.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[0] == "versoes", YtDlpVersion.isValid(parts[1]) else { return nil }
        let version = parts[1]
        for folder in [updatesDirectory, updatesDirectory.appending(path: "versoes"), manifestsDirectory] {
            var info = stat()
            guard lstat(folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
        }
        let folder = versionFolder(version)
        do {
            try ManifestCheck.verify(folder: folder, manifestURL: manifestURL(for: version), version: version)
        } catch {
            return nil
        }
        let executable = folder.appending(path: "yt-dlp_macos")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return (executable, version)
    }
    var environmentDirectory: URL { supportDirectory.appending(path: "Ambiente", directoryHint: .isDirectory) }

    /// Confere as ferramentas e escolhe o yt-dlp. Lança `.toolMissing` com o nome da que faltar.
    public func resolve() async throws(DownlyError) -> ResolvedTools {
        let fm = FileManager.default
        for (name, url) in [("ffmpeg", embedded.ffmpeg), ("ffprobe", embedded.ffprobe), ("deno", embedded.deno)] {
            guard fm.isExecutableFile(atPath: url.path) else { throw .toolMissing(tool: name) }
        }
        let environment = try makeEnvironment()

        // A embutida (assinada com a identidade do app) vence empates; a atualizada só se for
        // mais nova, se bater com o manifesto e se responder com a versão do manifesto.
        var best: (url: URL, version: String, origin: ToolOrigin)?
        var candidates: [(URL, ToolOrigin, String?)] = [(embedded.ytDlp, .embedded, nil)]
        if let update = verifiedUpdate() { candidates.append((update.executable, .updated, update.version)) }
        for (url, origin, expected) in candidates {
            guard fm.isExecutableFile(atPath: url.path),
                  let version = await VersionProbe.ytDlpVersion(at: url, environment: environment),
                  expected == nil || expected == version
            else { continue }
            if best == nil || YtDlpVersion(version) > YtDlpVersion(best!.version) {
                best = (url, version, origin)
            }
        }
        guard let best else { throw .toolMissing(tool: "yt-dlp") }

        var paths = embedded
        paths.ytDlp = best.url
        return ResolvedTools(
            paths: paths, ytDlpVersion: best.version, ytDlpOrigin: best.origin,
            environment: environment,
            cacheDirectory: supportDirectory.appending(path: "Cache/yt-dlp", directoryHint: .isDirectory)
        )
    }

    /// Versões e estado de cada ferramenta, para a tela de Ajustes.
    public func status() async -> [ToolStatus] {
        let environment = (try? makeEnvironment()) ?? [:]
        var result: [ToolStatus] = []
        let embeddedVersion = await VersionProbe.ytDlpVersion(at: embedded.ytDlp, environment: environment)
        result.append(ToolStatus(name: "yt-dlp", path: embedded.ytDlp, version: embeddedVersion, origin: .embedded))
        // A atualizada aparece se existir; sem bater com o manifesto, fica "sem funcionar" e não é executada.
        var linkInfo = stat()
        if lstat(updatesDirectory.appending(path: "atual").path, &linkInfo) == 0 {
            var version: String?
            var path = updatedYtDlp
            if let update = verifiedUpdate() {
                path = update.executable
                let reported = await VersionProbe.ytDlpVersion(at: update.executable, environment: environment)
                version = reported == update.version ? reported : nil
            }
            result.append(ToolStatus(name: "yt-dlp", path: path, version: version, origin: .updated))
        }
        for (name, url, args) in [
            ("ffmpeg", embedded.ffmpeg, ["-hide_banner", "-version"]),
            ("ffprobe", embedded.ffprobe, ["-hide_banner", "-version"]),
            ("deno", embedded.deno, ["--version"]),
        ] {
            let version = await VersionProbe.firstLineVersion(at: url, arguments: args, environment: environment)
            result.append(ToolStatus(name: name, path: url, version: version, origin: .embedded))
        }
        return result
    }

    /// Ambiente mínimo: PATH só do sistema, HOME e TMPDIR próprios do Downly (nenhuma
    /// configuração do usuário é lida), certificados do sistema para o OpenSSL estático do ffmpeg.
    func makeEnvironment() throws(DownlyError) -> [String: String] {
        let home = environmentDirectory
        let tmp = home.appending(path: "tmp", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        } catch {
            throw DownlyError.wrap(error)
        }
        return [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": home.path,
            "TMPDIR": tmp.path + "/",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "SSL_CERT_FILE": "/etc/ssl/cert.pem",
            "NO_COLOR": "1",
            "PYTHONDONTWRITEBYTECODE": "1",
            "PYTHONNOUSERSITE": "1",
            "PYTHONIOENCODING": "utf-8",
            "DENO_DIR": home.appending(path: "deno").path,
            "DENO_NO_UPDATE_CHECK": "1",
            "XDG_CONFIG_HOME": home.appending(path: "config").path,
            "XDG_CACHE_HOME": home.appending(path: "cache").path,
        ]
    }
}

/// Versão do yt-dlp no formato AAAA.MM.DD[.N], comparável.
struct YtDlpVersion: Comparable, Sendable {
    let parts: [Int]

    init(_ string: String) {
        parts = string.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func < (a: YtDlpVersion, b: YtDlpVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count)
        let pa = a.parts + Array(repeating: 0, count: n - a.parts.count)
        let pb = b.parts + Array(repeating: 0, count: n - b.parts.count)
        return pa.lexicographicallyPrecedes(pb)
    }

    static func isValid(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (3...4).contains(parts.count), parts[0].count == 4 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }
}

/// Pergunta a versão das ferramentas, com tempo limite e cache por arquivo.
enum VersionProbe {
    private struct Key: Hashable {
        let path: String
        let modified: Date?
        let size: Int?
    }

    private static let cache = Mutex<[Key: String]>([:])

    static func ytDlpVersion(at url: URL, environment: [String: String]) async -> String? {
        let key = key(for: url)
        if let cached = cache.withLock({ $0[key] }) { return cached }
        guard let output = await runWithTimeout(url, ["--ignore-config", "--no-plugin-dirs", "--version"], environment, seconds: 60)
        else { return nil }
        let version = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard YtDlpVersion.isValid(version) else { return nil }
        cache.withLock { $0[key] = version }
        return version
    }

    static func firstLineVersion(at url: URL, arguments: [String], environment: [String: String]) async -> String? {
        guard let output = await runWithTimeout(url, arguments, environment, seconds: 30),
              let first = output.split(separator: "\n").first
        else { return nil }
        // "ffmpeg version 9.1-https://…" → "9.1"; "deno 2.9.9 (stable…)" → "2.9.9"
        let words = first.split(separator: " ")
        if let i = words.firstIndex(of: "version"), i + 1 < words.count {
            return String(words[i + 1].split(separator: "-").first ?? words[i + 1])
        }
        return words.count > 1 ? String(words[1]) : nil
    }

    static func clearCache() {
        cache.withLock { $0.removeAll() }
    }

    private static func key(for url: URL) -> Key {
        let resolved = url.resolvingSymlinksInPath()
        let values = try? resolved.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return Key(path: resolved.path, modified: values?.contentModificationDate, size: values?.fileSize)
    }

    private static func runWithTimeout(_ url: URL, _ args: [String], _ env: [String: String], seconds: Double) async -> String? {
        guard FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                guard let r = try? await ProcessRunner.run(url, arguments: args, environment: env, collectStdout: true),
                      r.exitCode == 0
                else { return nil }
                return String(decoding: r.stdout, as: UTF8.self)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
