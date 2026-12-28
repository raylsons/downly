import Foundation
import Testing
@testable import DownlyAgents

@Suite("Pasta escolhida pelo agente")
struct AgentFoldersTests {
    func refusal(_ path: String, home: URL) -> String? {
        do {
            _ = try AgentFolders.validate(path, home: home)
            return nil
        } catch {
            return error.message
        }
    }

    @Test func aceitaPastaQueExisteNaPastaDoUsuario() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let folder = try home.folder("Movies/Clientes")
        #expect(try AgentFolders.validate(folder.path, home: home.url).path == folder.path)
        #expect(try AgentFolders.validate("~/Movies/Clientes", home: home.url).path == folder.path)
        #expect(try AgentFolders.validate(folder.path + "/../Clientes/", home: home.url).path == folder.path)
        #expect(try AgentFolders.validate("~", home: home.url).path == home.url.path)
    }

    @Test func aceitaICloudENuvem() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let icloud = try home.folder("Library/Mobile Documents/com~apple~CloudDocs/Vídeos")
        let drive = try home.folder("Library/CloudStorage/GoogleDrive-x/Meu Drive")
        #expect(throws: Never.self) { try AgentFolders.validate(icloud.path, home: home.url) }
        #expect(throws: Never.self) { try AgentFolders.validate(drive.path, home: home.url) }
    }

    @Test func recusa() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let library = try home.folder("Library/Preferences")
        let hidden = try home.folder(".ssh")
        let file = home.url.appending(path: "nota.txt")
        try Data().write(to: file)
        let link = home.url.appending(path: "atalho")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/usr/bin"))

        #expect(refusal(library.path, home: home.url)?.contains("Biblioteca") == true)
        #expect(refusal(hidden.path, home: home.url)?.contains("ocultas") == true)
        #expect(refusal(file.path, home: home.url)?.contains("não uma pasta") == true)
        #expect(refusal(home.url.path + "/Nada", home: home.url)?.contains("não existe") == true)
        #expect(refusal("Movies", home: home.url)?.contains("caminho completo") == true)
        #expect(refusal("", home: home.url)?.contains("vazia") == true)
        #expect(refusal("/usr/bin", home: home.url)?.contains("só salva dentro") == true)
        // Um atalho dentro da pasta do usuário que leva para fora também não passa.
        #expect(refusal(link.path, home: home.url)?.contains("só salva dentro") == true)
    }

    @Test func leQualidade() {
        #expect(AgentText.quality("4K") == .level(2160))
        #expect(AgentText.quality("1080p") == .level(1080))
        #expect(AgentText.quality(720) == .level(720))
        #expect(AgentText.quality("Máxima") == .best)
        #expect(AgentText.quality("Full HD") == .level(1080))
        #expect(AgentText.quality("1000p") == nil)
        #expect(AgentText.quality(true) == nil)
    }

    @Test func textos() {
        #expect(AgentText.duration(225) == "3:45")
        #expect(AgentText.duration(3723) == "1:02:03")
        #expect(AgentService.remaining(40) == "40 s")
        #expect(AgentService.remaining(3900) == "1 h 5 min")
        #expect(AgentText.bytes(1_700_000_000) == "1,7 GB")
    }
}
