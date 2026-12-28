import AppKit
import SwiftUI
import Testing
@testable import Downly
@testable import DownlyCore

/// Percorre a árvore de acessibilidade das telas de verdade, dentro do processo (sem a API
/// externa, que pediria permissão), e confere que todo controle tem rótulo em português.
@MainActor
enum AccessibilityAudit {
    struct Node: CustomStringConvertible {
        let role: String
        let label: String
        let value: String
        let help: String
        let depth: Int

        var description: String {
            "\(String(repeating: "  ", count: depth))\(role) “\(label)”"
                + (value.isEmpty ? "" : " valor “\(value)”") + (help.isEmpty ? "" : " dica “\(help)”")
        }
    }

    /// Papéis de controle: cada um precisa de rótulo.
    static let controlRoles: Set<NSAccessibility.Role> = [
        .button, .checkBox, .radioButton, .popUpButton, .menuButton, .textField, .slider, .link,
        .comboBox, .disclosureTriangle, .incrementor, .textArea,
    ]

    /// O SwiftUI só monta os nós de acessibilidade quando um leitor de tela pede. Dentro do
    /// processo, o mesmo pedido que o VoiceOver faz (`AXEnhancedUserInterface` no app) liga a
    /// árvore, sem a API externa e sem permissão do sistema.
    static func enableTree() {
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        guard NSApp.responds(to: selector) else { return }
        _ = NSApp.perform(selector, with: NSNumber(value: true), with: "AXEnhancedUserInterface")
    }

    /// Lê um atributo pelo nome da propriedade do protocolo `NSAccessibility` (os nós do SwiftUI
    /// não se apresentam ao Swift como `NSAccessibilityProtocol`).
    private static func attribute(_ element: NSObject, _ key: String) -> Any? {
        guard element.responds(to: NSSelectorFromString(key)) else { return nil }
        return element.value(forKey: key)
    }

    /// Desenha a view numa janela invisível e lê a árvore.
    static func nodes<V: View>(of view: V, size: CGSize) async -> [Node] {
        enableTree()
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try? await Task.sleep(for: .milliseconds(400))
        host.layoutSubtreeIfNeeded()
        var result: [Node] = []
        func walk(_ element: Any, depth: Int) {
            guard depth < 80, let element = element as? NSObject else { return }
            let role = attribute(element, "accessibilityRole") as? String
            // As setas da barra de rolagem são do sistema.
            if role == NSAccessibility.Role.scrollBar.rawValue { return }
            let label = attribute(element, "accessibilityLabel") as? String ?? ""
            let title = attribute(element, "accessibilityTitle") as? String ?? ""
            let value = attribute(element, "accessibilityValue").map { "\($0)" } ?? ""
            let help = attribute(element, "accessibilityHelp") as? String ?? ""
            let isElement = attribute(element, "accessibilityElement") as? Bool ?? true
            if let role, isElement {
                result.append(Node(role: role, label: label.isEmpty ? title : label, value: value, help: help, depth: depth))
            }
            for child in attribute(element, "accessibilityChildren") as? [Any] ?? [] { walk(child, depth: depth + 1) }
        }
        walk(host, depth: 0)
        return result
    }

    /// Controles sem rótulo.
    static func unlabeled(_ nodes: [Node]) -> [Node] {
        nodes.filter { controlRoles.contains(NSAccessibility.Role(rawValue: $0.role)) && $0.label.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Dica que só repete o rótulo (o VoiceOver leria o nome duas vezes).
    static func repeatedHints(_ nodes: [Node]) -> [Node] {
        nodes.filter { !$0.help.isEmpty && $0.help == $0.label }
    }

    /// Palavras em inglês que denunciam um rótulo que ficou com o nome do símbolo ou do sistema.
    static func untranslated(_ nodes: [Node]) -> [Node] {
        let suspicious = ["gearshape", "xmark", "chevron", "ellipsis", "arrow.", "pause.fill", "play.fill", "Close", "Cancel",
                          "folder", "link", "clipboard", "checkmark"]
        return nodes.filter { node in
            controlRoles.contains(NSAccessibility.Role(rawValue: node.role))
                && suspicious.contains { node.label == $0 || node.label.hasPrefix($0 + ".") || node.label.contains(".fill") }
        }
    }
}

@Suite("VoiceOver: árvore de acessibilidade, tela por tela", .serialized)
@MainActor
struct AccessibilityAuditTests {
    private func audit(_ name: String, _ nodes: [AccessibilityAudit.Node], minimumControls: Int = 1) {
        let controls = nodes.filter { AccessibilityAudit.controlRoles.contains(NSAccessibility.Role(rawValue: $0.role)) }
        let report = nodes.map(\.description).joined(separator: "\n")
        print("— Acessibilidade: \(name) (\(controls.count) controles)\n\(report)")
        #expect(controls.count >= minimumControls, "\(name): a árvore veio vazia\n\(report)")
        let missing = AccessibilityAudit.unlabeled(nodes)
        #expect(missing.isEmpty, "\(name): controles sem rótulo:\n\(missing.map(\.description).joined(separator: "\n"))")
        let repeated = AccessibilityAudit.repeatedHints(nodes)
        #expect(repeated.isEmpty, "\(name): dica que repete o rótulo:\n\(repeated.map(\.description).joined(separator: "\n"))")
        let english = AccessibilityAudit.untranslated(nodes)
        #expect(english.isEmpty, "\(name): rótulos que não estão em português:\n\(english.map(\.description).joined(separator: "\n"))")
    }

    private func root(_ h: Harness) async -> [AccessibilityAudit.Node] {
        await AccessibilityAudit.nodes(of: RootView(model: h.model), size: CGSize(width: Metrics.windowWidth, height: 760))
    }

    @Test("Colar link, link com problema, lendo e erro do link")
    func startScreens() async throws {
        let h = await Harness()
        audit("colar link", await root(h), minimumControls: 3)
        h.model.submit("vimeo.com/76979871")
        audit("link com problema", await root(h), minimumControls: 3)

        await h.core.setReply("aqz-KE-bpKQ", .init(result: .success(FakeCore.video("aqz-KE-bpKQ")), delay: .seconds(3)))
        h.model.submit("https://youtu.be/aqz-KE-bpKQ")
        audit("lendo o link", await root(h), minimumControls: 3)
        h.model.clearLink()

        h.model.submit("https://youtu.be/naoexiste01")
        #expect(await eventually { if case .linkFailed = h.model.screen { true } else { false } })
        audit("link não abriu", await root(h), minimumControls: 3)
    }

    @Test("Prévia de vídeo e de música, com aviso de espaço")
    func previews() async throws {
        let h = await Harness(freeSpace: 1_000)
        _ = try await h.openPreview()
        let video = await root(h)
        audit("prévia de vídeo", video, minimumControls: 8)
        #expect(video.contains { $0.label.hasPrefix("1080p") }, "a opção 1080p tem rótulo com o formato")
        h.model.mediaKind = .music
        let music = await root(h)
        audit("prévia de música", music, minimumControls: 8)
        #expect(music.contains { $0.role == NSAccessibility.Role.textField.rawValue && $0.label == "Título" })
    }

    @Test("Playlist")
    func playlist() async throws {
        let h = await Harness()
        await h.core.setReply("PLvaranda", .init(result: .success(FakeCore.playlist("PLvaranda", count: 6, unavailable: [5: .privateVideo]))))
        h.model.submit("https://www.youtube.com/playlist?list=PLvaranda")
        #expect(await eventually { if case .playlist = h.model.screen { true } else { false } })
        let nodes = await root(h)
        audit("playlist", nodes, minimumControls: 8)
        #expect(nodes.filter { $0.role == NSAccessibility.Role.checkBox.rawValue }.count >= 5)
    }

    @Test("Downloads: baixando, com grupo e com falha; faixa na prévia")
    func downloads() async throws {
        let h = await Harness()
        await h.core.setHolding(true)
        _ = try await h.openPreview()
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isRunning == true })
        await h.core.setReply("PLvaranda", .init(result: .success(FakeCore.playlist("PLvaranda", count: 4))))
        h.model.submit("https://www.youtube.com/playlist?list=PLvaranda")
        #expect(await eventually { if case .playlist = h.model.screen { true } else { false } })
        audit("playlist com faixa de downloads", await root(h), minimumControls: 8)
        h.model.startPlaylistDownload()
        #expect(await eventually { h.model.downloadGroups.count == 1 })
        h.model.showDownloads()
        audit("downloads com grupo", await root(h), minimumControls: 5)
        h.model.pause(id)
        #expect(await eventually { h.state(of: id)?.isPaused == true })
        audit("download pausado", await root(h), minimumControls: 5)
        for item in h.model.downloads { h.model.cancel(item.id) }
        await h.core.setHolding(false)
    }

    @Test("Baixados, com item ausente")
    func library() async throws {
        // O registro é gravado antes de o modelo abrir, como numa abertura do app.
        let h = await Harness(prepare: { paths in
            let destination = paths.support.deletingLastPathComponent().appending(path: "Destino", directoryHint: .isDirectory)
            let file = destination.appending(path: "Serra.mp4")
            let song = destination.appending(path: "Mare.m4a")
            for url in [file, song] { FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8)) }
            let records = [
                sampleRecord("Serra da Canastra de bicicleta", path: file.path),
                sampleRecord("Pão de fermentação natural", path: destination.appending(path: "sumiu.mp4").path),
                sampleRecord("Maré Mansa", kind: .music, bytes: 4_000_000, path: song.path, artist: "Lia Moreno"),
            ]
            try? FileManager.default.createDirectory(at: paths.libraryFolder, withIntermediateDirectories: true)
            try? writeLibrary(records, to: paths.library)
        })
        h.model.showLibrary()
        #expect(await eventually { h.model.missingRecordIDs.count == 1 })
        let nodes = await root(h)
        audit("baixados", nodes, minimumControls: 3)
        #expect(nodes.contains { $0.label.hasPrefix("Serra da Canastra de bicicleta, 12:38") })
    }

    @Test("Ajustes e Sobre e licenças")
    func settings() async throws {
        let h = await Harness()
        audit("ajustes", await AccessibilityAudit.nodes(of: SettingsScreen(model: h.model), size: CGSize(width: 480, height: 640)),
              minimumControls: 6)
        audit("sobre e licenças", await AccessibilityAudit.nodes(of: AboutScreen {}, size: CGSize(width: 520, height: 580)),
              minimumControls: 5)
    }
}
