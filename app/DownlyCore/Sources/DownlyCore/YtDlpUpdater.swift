import CryptoKit
import Foundation

/// Atualização própria do yt-dlp, fora do bundle.
///
/// Baixa a versão estável do GitHub oficial (`yt-dlp/yt-dlp`) para
/// `~/Library/Application Support/Downly/yt-dlp/versoes/<versão>/`, confere o `SHA2-256SUMS`
/// publicado, grava o manifesto com a soma de cada arquivo (`YtDlpManifest`), testa `--version`
/// e troca o link `atual` de forma atômica. A versão embutida no app nunca é alterada e continua
/// como reserva: o `ToolLocator` usa a mais nova que bater com o manifesto e funcionar.
///
/// A soma do zip vem do `SHA2-256SUMS` da mesma release; a assinatura dele
/// (`SHA2-256SUMS.sig`) ainda não é conferida (revisão 5B, defeito 10, fora desta versão).
public actor YtDlpUpdater {
    public enum Outcome: Sendable, Hashable {
        /// Já está na versão mais nova (a embutida ou a atualizada).
        case alreadyCurrent(version: String)
        case updated(from: String, to: String)
    }

    /// Etapa da atualização, para a interface mostrar o andamento.
    public enum Stage: Sendable, Hashable {
        /// Perguntando ao GitHub qual é a versão mais nova.
        case checking
        /// Baixando a versão nova.
        case downloading(version: String)
        /// Conferindo a soma SHA-256 e testando `--version`.
        case verifying(version: String)
        /// Trocando para a versão nova.
        case installing(version: String)
    }

    /// Busca de dados por HTTPS; trocável nos testes.
    public typealias Fetch = @Sendable (URL) async throws -> Data

    private let locator: ToolLocator
    private let fetch: Fetch
    private let repository = "yt-dlp/yt-dlp"
    private let asset = "yt-dlp_macos.zip"

    public init(locator: ToolLocator, fetch: Fetch? = nil) {
        self.locator = locator
        self.fetch = fetch ?? YtDlpUpdater.defaultFetch
    }

    /// A versão estável mais recente publicada.
    public func latestVersion() async throws(DownlyError) -> String {
        do {
            let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
            let data = try await fetch(url)
            struct Release: Decodable { let tag_name: String }
            let tag = try JSONDecoder().decode(Release.self, from: data).tag_name
            guard YtDlpVersion.isValid(tag) else { throw DownlyError.unknown(detail: "Versão inesperada: \(tag)") }
            return tag
        } catch {
            throw DownlyError.wrap(error)
        }
    }

    /// Atualiza se houver versão mais nova que a melhor disponível. `onStage` recebe cada etapa.
    public func update(onStage: @escaping @Sendable (Stage) -> Void = { _ in }) async throws(DownlyError) -> Outcome {
        do {
            onStage(.checking)
            let current = try await locator.resolve().ytDlpVersion
            let latest = try await latestVersion()
            guard YtDlpVersion(latest) > YtDlpVersion(current) else { return .alreadyCurrent(version: current) }
            try await install(version: latest, onStage: onStage)
            return .updated(from: current, to: latest)
        } catch {
            throw DownlyError.wrap(error)
        }
    }

    /// Baixa, confere, testa e ativa uma versão específica.
    func install(version: String, onStage: @escaping @Sendable (Stage) -> Void = { _ in }) async throws {
        guard YtDlpVersion.isValid(version) else { throw DownlyError.unknown(detail: "Versão inválida: \(version)") }
        let fm = FileManager.default
        let base = locator.updatesDirectory
        try fm.createDirectory(at: base.appending(path: "versoes"), withIntermediateDirectories: true)

        // Tudo que vem da internet fica numa pasta nova e vazia, apagada no fim.
        let staging = base.appending(path: ".baixando-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }

        onStage(.downloading(version: version))
        let release = URL(string: "https://github.com/\(repository)/releases/download/\(version)/")!
        let sums = String(decoding: try await fetch(release.appending(path: "SHA2-256SUMS")), as: UTF8.self)
        guard let expected = Self.checksum(for: asset, in: sums) else {
            throw DownlyError.unknown(detail: "SHA2-256SUMS sem \(asset)")
        }
        let zipData = try await fetch(release.appending(path: asset))
        onStage(.verifying(version: version))
        let actual = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else {
            throw DownlyError.unknown(detail: "SHA-256 do \(asset) não confere (\(actual) ≠ \(expected))")
        }
        let zip = staging.appending(path: asset)
        try zipData.write(to: zip)

        let extracted = staging.appending(path: "extraido", directoryHint: .isDirectory)
        try fm.createDirectory(at: extracted, withIntermediateDirectories: false)
        let unzip = try await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", zip.path, extracted.path],
            environment: ["PATH": "/usr/bin:/bin"]
        )
        guard unzip.exitCode == 0 else { throw DownlyError.unknown(detail: "ditto: \(unzip.stderr)") }
        guard let executable = Self.findExecutable(in: extracted) else {
            throw DownlyError.unknown(detail: "yt-dlp_macos não encontrado no zip")
        }
        let folder = executable.deletingLastPathComponent()

        // Soma de tudo o que saiu do zip conferido, antes de executar qualquer coisa.
        let manifest: YtDlpManifest
        do {
            manifest = try YtDlpManifest.make(version: version, folder: folder)
        } catch {
            throw DownlyError.unknown(detail: "yt-dlp baixado recusado: \(error.explanation)")
        }

        // Teste antes de ativar.
        let environment = try locator.makeEnvironment()
        VersionProbe.clearCache()
        guard let reported = await VersionProbe.ytDlpVersion(at: executable, environment: environment),
              reported == version
        else {
            throw DownlyError.unknown(detail: "O yt-dlp \(version) baixado não respondeu a --version")
        }

        onStage(.installing(version: version))
        let destination = locator.versionFolder(version)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: folder, to: destination)

        // O manifesto entra antes do link: nunca existe um "atual" sem manifesto. A conferência
        // no lugar final também pega algo que o teste de --version tenha escrito na pasta.
        let manifestURL = locator.manifestURL(for: version)
        try manifest.write(to: manifestURL)
        do {
            try ManifestCheck.verify(folder: destination, manifestURL: manifestURL, version: version)
        } catch {
            try? fm.removeItem(at: destination)
            try? fm.removeItem(at: manifestURL)
            throw DownlyError.unknown(detail: "yt-dlp \(version) mudou durante a instalação: \(error.explanation)")
        }

        // Troca atômica: cria um link novo e renomeia por cima de "atual".
        let link = base.appending(path: "atual")
        let temporaryLink = base.appending(path: ".atual-\(UUID().uuidString)")
        try fm.createSymbolicLink(atPath: temporaryLink.path, withDestinationPath: "versoes/\(version)")
        guard rename(temporaryLink.path, link.path) == 0 else {
            try? fm.removeItem(at: temporaryLink)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        VersionProbe.clearCache()
        prune(keeping: version)
    }

    /// Mantém a versão ativa e a anterior; apaga as demais.
    private func prune(keeping active: String) {
        let fm = FileManager.default
        let versions = locator.updatesDirectory.appending(path: "versoes")
        let names = ((try? fm.contentsOfDirectory(atPath: versions.path)) ?? [])
            .filter(YtDlpVersion.isValid)
            .sorted { YtDlpVersion($0) > YtDlpVersion($1) }
        var keep = Set([active])
        if let previous = names.first(where: { $0 != active }) { keep.insert(previous) }
        for name in names where !keep.contains(name) {
            try? fm.removeItem(at: versions.appending(path: name))
        }
        // Manifestos só das versões que ficaram.
        let manifests = locator.manifestsDirectory
        for name in (try? fm.contentsOfDirectory(atPath: manifests.path)) ?? [] where name.hasSuffix(".json") {
            let version = String(name.dropLast(".json".count))
            if YtDlpVersion.isValid(version), !keep.contains(version) {
                try? fm.removeItem(at: manifests.appending(path: name))
            }
        }
    }

    static func checksum(for file: String, in sums: String) -> String? {
        for line in sums.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2 else { continue }
            var name = String(parts[parts.count - 1])
            if name.hasPrefix("*") { name.removeFirst() }
            let sum = parts[0].lowercased()
            if name == file, sum.count == 64, sum.allSatisfy(\.isHexDigit) { return sum }
        }
        return nil
    }

    static func findExecutable(in folder: URL) -> URL? {
        let fm = FileManager.default
        let direct = folder.appending(path: "yt-dlp_macos")
        if fm.isExecutableFile(atPath: direct.path) { return direct }
        let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for child in children {
            let candidate = child.appending(path: "yt-dlp_macos")
            if fm.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    private static let defaultFetch: Fetch = { url in
        guard url.scheme == "https" else { throw DownlyError.unknown(detail: "Só HTTPS: \(url)") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.setValue("Downly", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw DownlyError.unknown(detail: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0) em \(url)")
        }
        return data
    }
}
