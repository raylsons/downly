import DownlyCore
import Foundation

/// Confere o texto colado, digitado ou arrastado. O link aceito é sempre o
/// `VideoLink` do DownlyCore; aqui só se descobre, quando ele recusa, qual
/// foi o problema, para a tela dizer o que houve sem precisar de rede.
enum LinkInput {
    /// Por que a entrada não virou um link.
    enum Problem: Error, Equatable, Hashable, Sendable {
        /// Nada para ler (campo ou área de transferência vazios).
        case empty
        /// O texto não é uma URL.
        case notALink
        /// É uma URL, mas não de um site que o Downly conhece, ou não é http(s).
        case unsupportedSite
        /// O site serve, mas o endereço não é de um vídeo, playlist ou post.
        case unsupportedPage
    }

    static let maximumInputLength = 2_048

    static func parse(_ input: String) -> Result<VideoLink, Problem> {
        if let link = VideoLink.parse(input) { return .success(link) }
        return .failure(problem(with: input))
    }

    /// Um texto que entrou de uma vez no campo vazio (colado) e já é um link que serve: a tela
    /// inicial lê na hora, como o botão Colar. Digitado letra a letra, nunca chega inteiro assim.
    static func looksPasted(_ text: String) -> Bool {
        text.count > 1 && VideoLink.parse(text) != nil
    }

    /// O motivo da recusa. Só é chamado quando o núcleo já recusou.
    static func problem(with input: String) -> Problem {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard trimmed.count <= maximumInputLength,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline })
        else { return .notALink }

        let hasScheme = trimmed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil
        let candidate = hasScheme ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased()
        else { return .notALink }

        let rawHost = components.host ?? ""
        // Outro esquema (ftp, file…) é um link, só que não serve.
        guard scheme == "http" || scheme == "https" else {
            return !rawHost.isEmpty || scheme == "file" ? .unsupportedSite : .notALink
        }
        guard rawHost.contains(".") else { return .notALink }
        guard VideoLink.isKnownHost(rawHost),
              components.user == nil, components.password == nil, components.port == nil
        else { return .unsupportedSite }
        return .unsupportedPage
    }
}
