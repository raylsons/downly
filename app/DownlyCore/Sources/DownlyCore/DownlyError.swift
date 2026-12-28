import Foundation

/// Tudo o que pode dar errado no núcleo, em casos distintos para a interface tratar.
///
/// `title` e `suggestion` já vêm em português, no tom das telas (veja `7-link-com-problema`).
/// O detalhe técnico, quando existe, serve para registro e para o botão "Copiar detalhes".
public enum DownlyError: Error, Sendable, Hashable, Codable {
    /// O texto não é um link que o Downly aceita (YouTube, Instagram, X ou Pinterest).
    case invalidLink
    /// O vídeo não existe mais, foi removido ou nunca existiu.
    case videoUnavailable
    /// Quem publicou deixou o vídeo privado.
    case privateVideo
    /// O site pede confirmação de idade (só com login).
    case ageRestricted
    /// Conteúdo de membros, ou outro que exige entrar numa conta.
    case loginRequired
    /// O vídeo não está disponível no país de quem baixa.
    case regionBlocked
    /// Transmissão ao vivo em andamento ou estreia que ainda não começou.
    case liveNotSupported
    /// O site recusou por excesso de pedidos ou pediu verificação ("não sou um robô").
    case blockedBySite
    /// O post existe, mas é só foto ou texto.
    case noVideo
    /// Pediram a música de um vídeo sem som.
    case noAudio
    /// Sem conexão com a internet (ou o site não respondeu).
    case noInternet
    /// Falta espaço no disco de destino ou na pasta de trabalho.
    case noDiskSpace
    /// A pasta de destino escolhida pela pessoa sumiu (apagada, renomeada ou num disco
    /// desconectado). O arquivo pronto fica guardado; tentar de novo noutra pasta só o move.
    case destinationMissing(path: String)
    /// Uma das ferramentas embutidas não foi encontrada ou não abre.
    case toolMissing(tool: String)
    /// O jeito de ler o site mudou; atualizar o yt-dlp costuma resolver.
    case siteChanged(detail: String)
    /// O download foi cancelado.
    case cancelled
    /// Qualquer outra falha, com o detalhe técnico para registro.
    case unknown(detail: String)

    /// Os nomes gravados na fila são os da versão 1.0, que só conhecia o YouTube.
    private enum CodingKeys: String, CodingKey {
        case invalidLink, videoUnavailable, privateVideo, ageRestricted, loginRequired, regionBlocked, liveNotSupported
        case blockedBySite = "blockedByYouTube"
        case noVideo, noAudio, noInternet, noDiskSpace, destinationMissing, toolMissing
        case siteChanged = "youtubeChanged"
        case cancelled, unknown
    }

    /// Título curto, no lugar da chamada inicial.
    public var title: String {
        switch self {
        case .invalidLink: "O Downly não baixa deste endereço"
        case .videoUnavailable: "Este vídeo não está disponível"
        case .privateVideo: "Este vídeo é privado"
        case .ageRestricted: "Este vídeo tem restrição de idade"
        case .loginRequired: "Este vídeo pede uma conta"
        case .regionBlocked: "Este vídeo não está liberado no seu país"
        case .liveNotSupported: "Este vídeo ainda está ao vivo"
        case .blockedBySite: "O site pediu uma pausa"
        case .noVideo: "Este post não tem vídeo"
        case .noAudio: "Este vídeo não tem som"
        case .noInternet: "Sem conexão com a internet"
        case .noDiskSpace: "Falta espaço no disco"
        case .destinationMissing: "A pasta de destino sumiu"
        case .toolMissing: "Uma ferramenta do Downly está faltando"
        case .siteChanged: "O site mudou"
        case .cancelled: "Download cancelado"
        case .unknown: "Algo deu errado"
        }
    }

    /// O que fazer, em uma frase.
    public var suggestion: String {
        switch self {
        case .invalidLink:
            "Cole um link de vídeo do YouTube, Instagram, X ou Pinterest."
        case .videoUnavailable:
            "Ele pode ter sido removido. Confira o link ou cole outro."
        case .privateVideo:
            "Quem publicou restringiu o acesso. Confira o link ou cole outro."
        case .ageRestricted:
            "O site só libera este vídeo para contas com idade confirmada."
        case .loginRequired:
            "Ele é exclusivo para membros ou pede login. Cole outro link."
        case .regionBlocked:
            "Quem publicou limitou o vídeo a outros países."
        case .liveNotSupported:
            "Espere a transmissão terminar e tente de novo."
        case .blockedBySite:
            "O site está recusando pedidos desta conexão por enquanto. Espere um pouco e tente de novo."
        case .noVideo:
            "Ele só tem foto ou texto. Cole o link de outro post."
        case .noAudio:
            "Não dá para tirar música dele. Baixe como vídeo."
        case .noInternet:
            "Confira a conexão e tente de novo."
        case .noDiskSpace:
            "Libere espaço ou escolha outra pasta e tente de novo."
        case .destinationMissing:
            "O arquivo está pronto. Escolha outra pasta para salvá-lo."
        case .toolMissing(let tool):
            "Não encontrei o \(tool). Reinstale o Downly."
        case .siteChanged:
            "Atualize o yt-dlp nos Ajustes e tente de novo."
        case .cancelled:
            "Os arquivos parciais foram apagados."
        case .unknown:
            "Tente de novo. Se continuar, copie os detalhes e mande para quem cuida do app."
        }
    }

    /// Detalhe técnico, quando houver.
    public var technicalDetail: String? {
        switch self {
        case .siteChanged(let detail), .unknown(let detail): detail
        case .destinationMissing(let path): path
        case .toolMissing(let tool): tool
        default: nil
        }
    }

    /// Se vale sugerir a atualização do yt-dlp.
    public var suggestsUpdatingYtDlp: Bool {
        if case .siteChanged = self { return true }
        return false
    }

    /// Se tentar de novo mais tarde pode dar certo.
    public var isRetryable: Bool {
        switch self {
        case .noInternet, .noDiskSpace, .blockedBySite, .siteChanged, .unknown, .liveNotSupported,
             .destinationMissing:
            true
        default:
            false
        }
    }

    /// Converte qualquer erro em `DownlyError`. Cancelamento vira `.cancelled`.
    public static func wrap(_ error: any Error) -> DownlyError {
        if let error = error as? DownlyError { return error }
        if error is CancellationError { return .cancelled }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) { return .noDiskSpace }
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError { return .noDiskSpace }
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                 NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorTimedOut,
                 NSURLErrorDNSLookupFailed, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
                return .noInternet
            case NSURLErrorCancelled:
                return .cancelled
            default:
                break
            }
        }
        return .unknown(detail: "\(ns.domain) \(ns.code): \(ns.localizedDescription)")
    }
}
