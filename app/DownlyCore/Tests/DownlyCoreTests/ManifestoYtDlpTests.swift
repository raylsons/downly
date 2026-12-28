import Darwin
import Foundation
import Testing
@testable import DownlyCore

/// Defeito 4 da revisão 5B: qualquer executável em `Application Support/Downly/yt-dlp/atual`
/// que dissesse ter versão maior virava o yt-dlp em uso.
///
/// Fica em `ComProcessos` porque `resolve()` executa o yt-dlp para perguntar a versão.
extension ComProcessos {
@Suite("yt-dlp atualizado só com manifesto (revisão 5B, defeito 4)", .enabled(if: FerramentasPreparadas.disponiveis))
struct ManifestoYtDlpTests {
    let pasta = PastaTemporaria("downly-manifesto")
    var suporte: URL { pasta.url.appending(path: "Suporte", directoryHint: .isDirectory) }
    var locator: ToolLocator { ToolLocator(embedded: .preparedFolder(FerramentasPreparadas.bin), supportDirectory: suporte) }
    var pastaDaVersao: URL { locator.versionFolder(Self.versao) }

    static let versao = "2099.01.01"

    /// Monta uma versão como a atualização deixa: pasta, manifesto e link `atual`.
    func instalar(manifesto: Bool = true) throws {
        let fm = FileManager.default
        let interna = pastaDaVersao.appending(path: "_internal", directoryHint: .isDirectory)
        try fm.createDirectory(at: interna.appending(path: "Versions/1.0"), withIntermediateDirectories: true)
        try escrever("#!/bin/sh\necho \(Self.versao)\n", em: pastaDaVersao.appending(path: "yt-dlp_macos"), executavel: true)
        try escrever("biblioteca", em: interna.appending(path: "Versions/1.0/lib.txt"))
        try fm.createSymbolicLink(atPath: interna.appending(path: "Versions/Current").path, withDestinationPath: "1.0")
        try fm.createSymbolicLink(atPath: interna.appending(path: "lib.txt").path, withDestinationPath: "Versions/Current/lib.txt")
        if manifesto {
            try YtDlpManifest.make(version: Self.versao, folder: pastaDaVersao).write(to: locator.manifestURL(for: Self.versao))
        }
        try fm.createSymbolicLink(atPath: suporte.appending(path: "yt-dlp/atual").path,
                                  withDestinationPath: "versoes/\(Self.versao)")
    }

    func escrever(_ texto: String, em url: URL, executavel: Bool = false) throws {
        try Data(texto.utf8).write(to: url)
        if executavel { chmod(url.path, 0o755) }
    }

    func origem() async throws -> ToolOrigin {
        try await locator.resolve().ytDlpOrigin
    }

    @Test("Instalada e conferida: a versão atualizada é a escolhida, pelo caminho da versão")
    func conferida() async throws {
        try instalar()
        let tools = try await locator.resolve()
        #expect(tools.ytDlpOrigin == .updated)
        #expect(tools.ytDlpVersion == Self.versao)
        #expect(tools.paths.ytDlp.path.hasSuffix("versoes/\(Self.versao)/yt-dlp_macos"))
    }

    @Test("Script plantado em atual/ (reprodução R2) não é escolhido nem executado")
    func plantado() async throws {
        let atual = suporte.appending(path: "yt-dlp/atual", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: atual, withIntermediateDirectories: true)
        let marca = pasta.url.appending(path: "executou")
        try escrever("#!/bin/sh\ntouch '\(marca.path)'\necho \(Self.versao)\n", em: atual.appending(path: "yt-dlp_macos"), executavel: true)
        #expect(try await origem() == .embedded)
        let status = await locator.status()
        #expect(status.first { $0.origin == .updated }?.isWorking == false)
        #expect(!FileManager.default.fileExists(atPath: marca.path), "o script plantado foi executado")
    }

    @Test("Versão sem manifesto: a embutida assume")
    func semManifesto() async throws {
        try instalar(manifesto: false)
        #expect(try await origem() == .embedded)
    }

    @Test("Executável trocado com o mesmo tamanho e a mesma data: a embutida assume")
    func trocado() async throws {
        try instalar()
        #expect(try await origem() == .updated)
        let exe = pastaDaVersao.appending(path: "yt-dlp_macos")
        let data = try FileManager.default.attributesOfItem(atPath: exe.path)[.modificationDate] as! Date
        // Outro programa, mesmo tamanho; ainda responde à --version.
        let novo = "#!/bin/sh\necho \(Self.versao);"
        #expect(novo.utf8.count == FileManager.default.contents(atPath: exe.path)?.count)
        try escrever(novo, em: exe, executavel: true)
        try FileManager.default.setAttributes([.modificationDate: data], ofItemAtPath: exe.path)
        #expect(try await origem() == .embedded)
    }

    @Test("Arquivo a mais na pasta da versão: a embutida assume")
    func arquivoAMais() async throws {
        try instalar()
        try escrever("import os", em: pastaDaVersao.appending(path: "_internal/sitecustomize.py"))
        #expect(try await origem() == .embedded)
    }

    @Test("Arquivo que falta: a embutida assume")
    func arquivoQueFalta() async throws {
        try instalar()
        try FileManager.default.removeItem(at: pastaDaVersao.appending(path: "_internal/Versions/1.0/lib.txt"))
        #expect(try await origem() == .embedded)
    }

    @Test("Link para fora da pasta, mesmo com o manifesto reescrito para incluí-lo: a embutida assume")
    func linkParaFora() async throws {
        try instalar()
        let fora = pastaDaVersao.appending(path: "_internal/fora")
        try FileManager.default.createSymbolicLink(atPath: fora.path, withDestinationPath: "../../../../../../../../tmp")
        #expect(try await origem() == .embedded)
        // Manifesto refeito à mão com o link: continua recusado.
        var manifesto = try YtDlpManifest.read(locator.manifestURL(for: Self.versao))
        manifesto.links["_internal/fora"] = "../../../../../../../../tmp"
        try manifesto.write(to: locator.manifestURL(for: Self.versao))
        #expect(try await origem() == .embedded)
        #expect(throws: YtDlpManifest.Problem.linkOutside("_internal/fora")) {
            try YtDlpManifest.make(version: Self.versao, folder: pastaDaVersao)
        }
    }

    @Test("atual que não é o link da atualização ou manifesto de outra versão: a embutida assume")
    func atualEstranho() async throws {
        try instalar()
        let atual = suporte.appending(path: "yt-dlp/atual")
        try FileManager.default.removeItem(at: atual)
        try FileManager.default.createSymbolicLink(atPath: atual.path, withDestinationPath: pastaDaVersao.path) // absoluto
        #expect(try await origem() == .embedded)
        try FileManager.default.removeItem(at: atual)
        try FileManager.default.createSymbolicLink(atPath: atual.path, withDestinationPath: "versoes/\(Self.versao)")
        #expect(try await origem() == .updated)
        var manifesto = try YtDlpManifest.read(locator.manifestURL(for: Self.versao))
        manifesto.version = "2099.01.02"
        try manifesto.write(to: locator.manifestURL(for: Self.versao))
        #expect(try await origem() == .embedded)
    }

    @Test("A soma completa só é refeita quando algo muda")
    func semRecalcular() async throws {
        try instalar()
        let prefixo = pastaDaVersao.resolvingSymlinksInPath().path
        func somas() -> Int {
            YtDlpManifest.hashCount.withLock { contagem in
                contagem.filter { $0.key.hasPrefix(prefixo) || $0.key.hasPrefix(pastaDaVersao.path) }.values.reduce(0, +)
            }
        }
        let antes = somas()
        #expect(try await origem() == .updated)
        let primeira = somas()
        #expect(primeira > antes)
        for _ in 0..<5 { #expect(try await origem() == .updated) }
        #expect(somas() == primeira, "somou de novo sem nada mudar")
        // Uma mudança qualquer (aqui, a permissão) faz conferir tudo de novo.
        chmod(pastaDaVersao.appending(path: "_internal/Versions/1.0/lib.txt").path, 0o600)
        #expect(try await origem() == .updated)
        #expect(somas() > primeira)
    }

    @Test("yt-dlp real: o manifesto bate depois de executá-lo (nada é escrito na pasta)")
    func ytDlpReal() async throws {
        let embutido = FerramentasPreparadas.bin.appending(path: "yt-dlp", directoryHint: .isDirectory)
        let copia = pasta.url.appending(path: "copia", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: embutido, to: copia)
        let manifesto = try YtDlpManifest.make(version: "2026.12.12", folder: copia)
        #expect(manifesto.files.count > 100)
        #expect(!manifesto.links.isEmpty)
        let versao = await VersionProbe.ytDlpVersion(at: copia.appending(path: "yt-dlp_macos"),
                                                     environment: try locator.makeEnvironment())
        #expect(versao != nil)
        try manifesto.verify(folder: copia)
    }
}
}
