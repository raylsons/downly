import CryptoKit
import Darwin
import Foundation
import Synchronization

/// Manifesto de uma versão do yt-dlp instalada pela atualização própria: a soma SHA-256 de cada
/// arquivo, os links simbólicos internos e as pastas, gravado na instalação, logo depois de a
/// soma do zip ter sido conferida com o `SHA2-256SUMS` oficial.
///
/// O `ToolLocator` só aceita a versão atualizada se a pasta bater exatamente com o manifesto:
/// nenhum arquivo a mais, a menos ou diferente, e nenhum link que saia da pasta. Para não somar
/// 47 MB a cada link, a conferência completa fica guardada junto com uma "impressão" barata da
/// pasta (inode, tamanho, data de modificação e de alteração de cada item, lidos com `lstat`);
/// qualquer mudança na impressão refaz a soma de tudo.
///
/// Limite: isto pega arquivo corrompido e troca simples. Um programa com as mesmas permissões
/// do usuário pode reescrever a pasta e o manifesto juntos; veja o README do núcleo.
struct YtDlpManifest: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        var sha256: String
        var size: Int64
        var executable: Bool
    }

    enum Problem: Error, Equatable, Sendable {
        case unreadable(String)
        case versionMismatch
        case missing(String)
        case extra(String)
        case changed(String)
        case linkOutside(String)
        case unsupported(String)

        var explanation: String {
            switch self {
            case .unreadable(let path): "não deu para ler \(path)"
            case .versionMismatch: "o manifesto é de outra versão"
            case .missing(let path): "falta \(path)"
            case .extra(let path): "\(path) não estava na versão instalada"
            case .changed(let path): "\(path) foi alterado"
            case .linkOutside(let path): "o link \(path) aponta para fora da pasta"
            case .unsupported(let path): "\(path) não é arquivo, pasta nem link"
            }
        }
    }

    static let currentFormat = 1

    var format: Int
    var version: String
    /// Caminho relativo → soma, tamanho e se é executável.
    var files: [String: File]
    /// Caminho relativo → destino do link (relativo e dentro da pasta).
    var links: [String: String]
    /// Pastas, relativas (a raiz não entra).
    var directories: [String]

    // MARK: - Montar e conferir

    /// Lê a pasta inteira e soma cada arquivo.
    static func make(version: String, folder: URL) throws(Problem) -> YtDlpManifest {
        var manifest = YtDlpManifest(format: currentFormat, version: version, files: [:], links: [:], directories: [])
        for item in try FolderWalk.items(in: folder) {
            switch item.kind {
            case .directory:
                manifest.directories.append(item.path)
            case .link(let target):
                guard FolderWalk.staysInside(folder: folder, link: item.path, target: target) else { throw .linkOutside(item.path) }
                manifest.links[item.path] = target
            case .file:
                let url = folder.appending(path: item.path)
                manifest.files[item.path] = File(sha256: try sha256(of: url), size: item.size, executable: item.isExecutable)
            case .other:
                throw .unsupported(item.path)
            }
        }
        manifest.directories.sort()
        return manifest
    }

    /// Confere a pasta contra o manifesto, somando todos os arquivos.
    func verify(folder: URL) throws(Problem) {
        let items = try FolderWalk.items(in: folder)
        var seenFiles = Set<String>(), seenLinks = Set<String>(), seenDirectories = Set<String>()
        let expectedDirectories = Set(directories)
        for item in items {
            switch item.kind {
            case .directory:
                guard expectedDirectories.contains(item.path) else { throw .extra(item.path) }
                seenDirectories.insert(item.path)
            case .link(let target):
                guard let expected = links[item.path] else { throw .extra(item.path) }
                guard FolderWalk.staysInside(folder: folder, link: item.path, target: target) else { throw .linkOutside(item.path) }
                guard expected == target else { throw .changed(item.path) }
                seenLinks.insert(item.path)
            case .file:
                guard let expected = files[item.path] else { throw .extra(item.path) }
                guard expected.size == item.size, expected.executable == item.isExecutable,
                      try Self.sha256(of: folder.appending(path: item.path)) == expected.sha256
                else { throw .changed(item.path) }
                seenFiles.insert(item.path)
            case .other:
                throw .unsupported(item.path)
            }
        }
        if let missing = Set(files.keys).subtracting(seenFiles).sorted().first { throw .missing(missing) }
        if let missing = Set(links.keys).subtracting(seenLinks).sorted().first { throw .missing(missing) }
        if let missing = expectedDirectories.subtracting(seenDirectories).sorted().first { throw .missing(missing) }
    }

    // MARK: - Arquivo do manifesto

    static func read(_ url: URL) throws(Problem) -> YtDlpManifest {
        // O manifesto tem de ser um arquivo comum, não um link para outro lugar.
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw .unreadable(url.lastPathComponent) }
        do {
            let manifest = try JSONDecoder().decode(YtDlpManifest.self, from: Data(contentsOf: url))
            guard manifest.format == currentFormat else { throw Problem.unreadable(url.lastPathComponent) }
            return manifest
        } catch {
            throw .unreadable(url.lastPathComponent)
        }
    }

    func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    // MARK: - Soma

    /// Quantas vezes cada arquivo foi somado (para os testes conferirem que o cache funciona).
    static let hashCount = Mutex<[String: Int]>([:])

    static func sha256(of url: URL) throws(Problem) -> String {
        hashCount.withLock { $0[url.path, default: 0] += 1 }
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw .unreadable(url.lastPathComponent) }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } catch {
            throw .unreadable(url.lastPathComponent)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Conferência com cache: a soma completa só é refeita quando a impressão da pasta ou do
/// manifesto muda.
enum ManifestCheck {
    private static let verified = Mutex<[String: [FolderWalk.Stamp]]>([:])

    /// Confere `folder` contra o manifesto em `manifestURL`, que tem de ser da versão `version`.
    static func verify(folder: URL, manifestURL: URL, version: String) throws(YtDlpManifest.Problem) {
        let key = folder.path
        let stamp = try FolderWalk.stamps(in: folder) + [FolderWalk.stamp(of: manifestURL)]
        if verified.withLock({ $0[key] }) == stamp { return }
        verified.withLock { $0[key] = nil }
        let manifest = try YtDlpManifest.read(manifestURL)
        guard manifest.version == version else { throw .versionMismatch }
        try manifest.verify(folder: folder)
        // Relê depois de somar: se algo mudou no meio, a próxima chamada confere de novo.
        let after = try FolderWalk.stamps(in: folder) + [FolderWalk.stamp(of: manifestURL)]
        if after == stamp { verified.withLock { $0[key] = stamp } }
    }

    static func forget() {
        verified.withLock { $0.removeAll() }
    }
}

/// Percorre uma pasta com `lstat`, sem seguir links simbólicos.
enum FolderWalk {
    enum Kind: Equatable {
        case file, directory, link(String), other
    }

    struct Item {
        var path: String
        var kind: Kind
        var size: Int64
        var isExecutable: Bool
        var stamp: Stamp
    }

    /// O que muda quando um item é trocado, escrito, renomeado por cima ou tem as permissões
    /// alteradas. O `ctime` não pode ser ajustado por programa nenhum.
    struct Stamp: Hashable, Sendable {
        var path: String
        var device: Int64
        var inode: UInt64
        var mode: UInt16
        var size: Int64
        var modified: Int64
        var changed: Int64
    }

    static func items(in folder: URL) throws(YtDlpManifest.Problem) -> [Item] {
        var info = stat()
        guard lstat(folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
            throw .unreadable(folder.lastPathComponent)
        }
        var result: [Item] = []
        var pending = [""]
        while let relative = pending.popLast() {
            let absolute = relative.isEmpty ? folder.path : folder.path + "/" + relative
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: absolute) else {
                throw .unreadable(relative)
            }
            for name in names.sorted() {
                let path = relative.isEmpty ? name : relative + "/" + name
                var info = stat()
                guard lstat(folder.path + "/" + path, &info) == 0 else { throw .unreadable(path) }
                let kind: Kind
                switch info.st_mode & S_IFMT {
                case S_IFREG: kind = .file
                case S_IFDIR: kind = .directory; pending.append(path)
                case S_IFLNK:
                    guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: folder.path + "/" + path) else {
                        throw .unreadable(path)
                    }
                    kind = .link(target)
                default: kind = .other
                }
                result.append(Item(path: path, kind: kind, size: Int64(info.st_size),
                                   isExecutable: info.st_mode & 0o111 != 0, stamp: stamp(path, info)))
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    static func stamps(in folder: URL) throws(YtDlpManifest.Problem) -> [Stamp] {
        var info = stat()
        guard lstat(folder.path, &info) == 0 else { throw .unreadable(folder.lastPathComponent) }
        return [stamp("", info)] + (try items(in: folder)).map(\.stamp)
    }

    static func stamp(of url: URL) throws(YtDlpManifest.Problem) -> Stamp {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw .unreadable(url.lastPathComponent) }
        return stamp(url.lastPathComponent, info)
    }

    private static func stamp(_ path: String, _ info: stat) -> Stamp {
        Stamp(path: path, device: Int64(info.st_dev), inode: UInt64(info.st_ino), mode: UInt16(info.st_mode),
              size: Int64(info.st_size),
              modified: Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec),
              changed: Int64(info.st_ctimespec.tv_sec) * 1_000_000_000 + Int64(info.st_ctimespec.tv_nsec))
    }

    /// O link aponta para dentro da pasta? O destino tem de ser relativo e existir, e o caminho
    /// real (com todos os links resolvidos pelo sistema) tem de ficar dentro da pasta.
    static func staysInside(folder: URL, link path: String, target: String) -> Bool {
        guard !target.isEmpty, !target.hasPrefix("/"),
              let root = realPath(folder.path),
              let resolved = realPath(folder.path + "/" + path)
        else { return false }
        return resolved.hasPrefix(root + "/")
    }

    private static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}
