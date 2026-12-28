import Foundation

/// Concordância em português: "vídeo pronto", "música pronta", "1 de 6 músicas
/// prontas", "Mais 1 música na fila".
enum Wording {
    static func noun(_ kind: MediaKind, count: Int) -> String {
        switch kind {
        case .video: count == 1 ? "vídeo" : "vídeos"
        case .music: count == 1 ? "música" : "músicas"
        }
    }

    /// Adjetivo no gênero do tipo: `ready(.music, count: 2)` → "prontas".
    static func adjective(_ masculine: String, _ kind: MediaKind, count: Int = 1) -> String {
        var word = masculine
        if kind == .music, word.hasSuffix("o") { word = String(word.dropLast()) + "a" }
        return count == 1 ? word : word + "s"
    }

    static func ready(_ kind: MediaKind, count: Int = 1) -> String { adjective("pronto", kind, count: count) }
    static func paused(_ kind: MediaKind) -> String { adjective("pausado", kind) }
    static func cancelled(_ kind: MediaKind) -> String { adjective("cancelado", kind) }

    static func capitalized(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    /// "6 músicas", "1 vídeo".
    static func count(_ n: Int, _ kind: MediaKind) -> String {
        "\(Formatting.integer(n)) \(noun(kind, count: n))"
    }

    /// "1 de 6 músicas prontas", "0 de 1 vídeo pronto".
    static func readyOf(_ done: Int, total: Int, _ kind: MediaKind) -> String {
        "\(Formatting.integer(done)) de \(Formatting.integer(total)) \(noun(kind, count: total)) \(ready(kind, count: total))"
    }

    /// "6 de 8 selecionados", "1 de 8 selecionado".
    static func selected(_ n: Int, of total: Int) -> String {
        "\(Formatting.integer(n)) de \(Formatting.integer(total)) \(n == 1 ? "selecionado" : "selecionados")"
    }

    /// "Mais 1 download", "Mais 1.200 downloads".
    static func moreDownloads(_ n: Int) -> String {
        n == 1 ? "Mais 1 download" : "Mais \(Formatting.integer(n)) downloads"
    }

    /// "0 de 1 pronto", "3 de 1.200 prontos".
    static func readyOfAny(_ done: Int, total: Int) -> String {
        "\(Formatting.integer(done)) de \(Formatting.integer(total)) \(total == 1 ? "pronto" : "prontos")"
    }

    /// "playlist com 8 vídeos", ou "post com 2 vídeos" nos outros sites.
    static func playlistCount(_ n: Int, isPost: Bool = false) -> String {
        "\(isPost ? "post" : "playlist") com \(count(n, .video))"
    }
}
