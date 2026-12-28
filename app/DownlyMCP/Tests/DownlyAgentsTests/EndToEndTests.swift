import Foundation
import Testing
@testable import DownlyAgents

/// O `downly-mcp` de verdade conversando, pelo socket, com o `AgentServer` e um Downly falso.
@Suite("downly-mcp até o app", .serialized)
struct EndToEndTests {
    static var helper: URL {
        Bundle(for: FakeHost.self).bundleURL.deletingLastPathComponent().appending(path: "downly-mcp")
    }

    /// Um processo `downly-mcp` com entrada e saída ligadas ao teste.
    final class Helper: @unchecked Sendable {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        private var buffer = Data()

        init(socket: String?) throws {
            process.executableURL = EndToEndTests.helper
            var environment = ProcessInfo.processInfo.environment
            environment["DOWNLY_SOCKET"] = socket
            process.environment = environment
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
        }

        func send(_ message: [String: Any]) throws {
            input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: message) + Data([0x0A]))
        }

        /// Lê respostas até achar a do id pedido (as de tools/call podem chegar fora de ordem).
        func reply(id: Int) async throws -> [String: Any] {
            let line = try await Task.detached { [self] in try nextLine(id: id) }.value
            return try JSONSerialization.jsonObject(with: line) as! [String: Any]
        }

        private func nextLine(id: Int) throws -> Data {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    let message = try JSONSerialization.jsonObject(with: line) as? [String: Any]
                    if message?["id"] as? Int == id { return line }
                    continue
                }
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else { throw CocoaError(.fileReadUnknown) }
                buffer.append(chunk)
            }
        }

        func finish() {
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
        }
    }

    static func toolText(_ message: [String: Any]) -> (text: String, isError: Bool) {
        let result = message["result"] as! [String: Any]
        let content = (result["content"] as! [[String: Any]])[0]
        return (content["text"] as! String, result["isError"] as? Bool ?? false)
    }

    @Test func conversaCompleta() async throws {
        try #require(FileManager.default.isExecutableFile(atPath: Self.helper.path), "Compile antes: swift build")
        let socket = URL(fileURLWithPath: "/tmp/downly-teste-\(UInt32.random(in: 0...UInt32.max)).sock")
        let host = await MainActor.run {
            let host = FakeHost()
            host.previews[Samples.videoLink] = .video(Samples.video)
            return host
        }
        let service = await MainActor.run { AgentService(host: host, freeSpace: { _ in nil }, pollInterval: .milliseconds(20)) }
        let server = AgentServer(socket: socket) { data in await service.handle(data) }
        try server.start()
        defer { server.stop() }

        // O arquivo do socket é só do usuário.
        let attributes = try FileManager.default.attributesOfItem(atPath: socket.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        // Um segundo Downly não toma o lugar do primeiro.
        #expect(throws: AgentFailure.self) { try AgentServer(socket: socket) { $0 }.start() }

        let helper = try Helper(socket: socket.path)
        defer { helper.finish() }

        try helper.send(["jsonrpc": "2.0", "id": 1, "method": "initialize",
                         "params": ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "teste", "version": "1"]]])
        let initialize = try await helper.reply(id: 1)["result"] as! [String: Any]
        #expect(initialize["protocolVersion"] as? String == "2025-06-18")
        #expect((initialize["serverInfo"] as? [String: Any])?["name"] as? String == "downly")
        #expect((initialize["instructions"] as? String)?.contains("ver_downloads") == true)
        try helper.send(["jsonrpc": "2.0", "method": "notifications/initialized"])

        try helper.send(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        let tools = (try await helper.reply(id: 2)["result"] as! [String: Any])["tools"] as! [[String: Any]]
        #expect(tools.map { $0["name"] as? String } == ["ler_link", "baixar", "ver_downloads", "pausar", "continuar", "cancelar", "ver_baixados"])

        try helper.send(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "ler_link", "arguments": ["link": Samples.videoLink]]])
        let preview = Self.toolText(try await helper.reply(id: 3))
        #expect(!preview.isError)
        #expect(preview.text.contains("\"titulo\" : \"Pôr do sol em Chapada\""))

        try helper.send(["jsonrpc": "2.0", "id": 4, "method": "tools/call",
                         "params": ["name": "baixar", "arguments": ["link": Samples.videoLink, "tipo": "musica", "formato": "mp3"]]])
        let download = Self.toolText(try await helper.reply(id: 4))
        #expect(!download.isError)
        let ids = (try JSONSerialization.jsonObject(with: Data(download.text.utf8)) as! [String: Any])["download_ids"] as! [String]
        let enqueued = await MainActor.run { host.enqueued }
        #expect(enqueued.map(\.id.uuidString) == ids)

        // Um pedido que espera não trava os outros.
        try helper.send(["jsonrpc": "2.0", "id": 5, "method": "tools/call",
                         "params": ["name": "ver_downloads", "arguments": ["download_ids": ids, "esperar_segundos": 2]]])
        try helper.send(["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": ["name": "ver_baixados", "arguments": [:]]])
        let start = ContinuousClock.now
        _ = try await helper.reply(id: 6)
        #expect(ContinuousClock.now - start < .seconds(1.5))
        let waited = Self.toolText(try await helper.reply(id: 5))
        #expect(waited.text.contains("\"estado\" : \"na_fila\""))

        try helper.send(["jsonrpc": "2.0", "id": 7, "method": "tools/call",
                         "params": ["name": "baixar", "arguments": ["link": "https://www.youtube.com/watch?v=naoexiste00"]]])
        let failure = Self.toolText(try await helper.reply(id: 7))
        #expect(failure.isError)
        #expect(failure.text == "Este link não abriu.")

        try helper.send(["jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "apagar_tudo", "arguments": [:]]])
        let unknown = try await helper.reply(id: 8)
        #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32602)
    }

    @Test func downlyFechadoNosTestes() async throws {
        try #require(FileManager.default.isExecutableFile(atPath: Self.helper.path), "Compile antes: swift build")
        // Com DOWNLY_SOCKET, nenhum app é aberto: a resposta é o erro claro.
        let helper = try Helper(socket: "/tmp/downly-teste-ninguem.sock")
        defer { helper.finish() }
        try helper.send(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "ver_downloads", "arguments": [:]]])
        let answer = Self.toolText(try await helper.reply(id: 1))
        #expect(answer.isError)
        #expect(answer.text.hasPrefix("O Downly não respondeu."))
    }
}
