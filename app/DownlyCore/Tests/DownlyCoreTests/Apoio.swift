import Foundation
@testable import DownlyCore

/// Amostras gravadas da saída real do yt-dlp 2026.12.12 (16/12/2026), reduzidas aos campos usados.
enum Amostra {
    static func url(_ name: String) -> URL {
        Bundle.module.url(forResource: "Amostras/\(name)", withExtension: nil)!
    }

    static func data(_ name: String) -> Data {
        try! Data(contentsOf: url(name))
    }

    static func text(_ name: String) -> String {
        String(decoding: data(name), as: UTF8.self)
    }

    static func info(_ name: String) throws -> YTInfo {
        try YTInfo.decode(data(name))
    }
}

/// Pasta temporária própria, apagada no fim.
final class PastaTemporaria: @unchecked Sendable {
    let url: URL

    init(_ prefix: String = "downly-teste") {
        url = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// `app/Ferramentas/bin`, preparado por `preparar.sh`.
enum FerramentasPreparadas {
    static var bin: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DownlyCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DownlyCore
            .deletingLastPathComponent() // app
            .appending(path: "Ferramentas/bin", directoryHint: .isDirectory)
    }

    static var disponiveis: Bool {
        FileManager.default.isExecutableFile(atPath: ToolPaths.preparedFolder(bin).ytDlp.path)
    }
}
