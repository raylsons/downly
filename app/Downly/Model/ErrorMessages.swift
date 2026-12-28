import DownlyCore
import Foundation

/// Texto de cada erro, no formato de `7-link-com-problema`: o que houve (no
/// lugar da chamada) e o que fazer (embaixo do campo), sem jargão.
struct ErrorMessage: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        /// "Colar outro": o link não serve.
        case pasteAnother
        /// "Tentar de novo": o mesmo link pode dar certo depois.
        case retry
    }

    var symbol: String
    var title: String
    var hint: String
    /// Mostra em vermelho (`erro`). Sem internet e limitações do app não são
    /// erros do link e ficam na cor normal.
    var isError: Bool
    var action: Action
    var technicalDetail: String?
    /// O erro costuma sumir com um yt-dlp mais novo: a tela oferece a atualização ali mesmo.
    var offersToolUpdate = false

    /// Mensagem da prévia (link que não abriu).
    static func forLink(_ reason: AppModel.LinkFailure.Reason, site: VideoSite = .youtube) -> ErrorMessage {
        switch reason {
        case .emptyPlaylist:
            return ErrorMessage(
                symbol: "list.bullet", title: "Nada desta playlist pode ser baixado",
                hint: "Ela está vazia ou só tem vídeos privados ou removidos. Cole outro link.",
                isError: false, action: .pasteAnother
            )
        case .core(let error):
            return forError(error, site: site)
        }
    }

    static func forError(_ error: DownlyError, site: VideoSite = .youtube) -> ErrorMessage {
        let name = site.name
        func message(_ title: String, _ hint: String, _ action: Action = .pasteAnother) -> ErrorMessage {
            ErrorMessage(symbol: "exclamationmark.circle", title: title, hint: hint, isError: true,
                         action: action, technicalDetail: error.technicalDetail)
        }
        switch error {
        case .invalidLink:
            return message("O Downly não baixa deste endereço", "Cole o link de um vídeo do YouTube, Instagram, X ou Pinterest.")
        case .videoUnavailable:
            return message("Este vídeo não está disponível", "Ele pode ter sido removido. Confira o link ou cole outro.")
        case .privateVideo:
            return message("Este vídeo é privado", "Quem publicou restringiu o acesso. Confira o link ou cole outro.")
        case .ageRestricted:
            return message("Este vídeo tem restrição de idade",
                           "O \(name) só mostra este vídeo para quem entra numa conta, e o Downly não usa contas.")
        case .loginRequired:
            if site != .youtube {
                return message("O \(name) não mostrou este post",
                               "Ele pode ter sido apagado ou só abrir com login, e o Downly não usa contas. Confira o link.")
            }
            return message("Este vídeo pede uma conta",
                           "Ele é só para membros ou pede login, e o Downly não usa contas. Cole outro link.")
        case .regionBlocked:
            return message("Este vídeo não está liberado no seu país",
                           "Quem publicou limitou o vídeo a outros países. Cole outro link.")
        case .liveNotSupported:
            return message("Este vídeo está ao vivo",
                           "Transmissões e estreias só podem ser baixadas depois que terminam. Tente mais tarde.", .retry)
        case .blockedBySite:
            return message("O \(name) pediu uma pausa",
                           "O \(name) está recusando pedidos desta conexão por enquanto. Espere um pouco e tente de novo.", .retry)
        case .noVideo:
            return message("Este post não tem vídeo", "Ele só tem foto ou texto. Cole o link de outro post.")
        case .noAudio:
            return message("Este vídeo não tem som", "Não dá para tirar música dele. Baixe como vídeo.")
        case .noInternet:
            return ErrorMessage(symbol: "wifi.slash", title: "Sem conexão com a internet",
                                hint: "Confira o Wi-Fi ou o cabo de rede e tente de novo.",
                                isError: false, action: .retry)
        case .noDiskSpace:
            return message("Falta espaço no disco", "Libere espaço ou escolha outra pasta e tente de novo.", .retry)
        case .destinationMissing:
            return message("A pasta de destino sumiu", "O arquivo está pronto. Escolha outra pasta para salvá-lo.", .retry)
        case .toolMissing:
            return message("O Downly está incompleto",
                           "Falta uma parte do app que lê os vídeos. Baixe o Downly de novo e troque o atual.")
        case .siteChanged:
            var changed = message("O \(name) mudou o jeito de entregar este vídeo",
                                  "Atualizar a parte do Downly que lê o \(name) costuma resolver.", .retry)
            changed.offersToolUpdate = true
            return changed
        case .cancelled:
            return ErrorMessage(symbol: "xmark.circle", title: "Leitura cancelada", hint: "Cole o link de novo.",
                                isError: false, action: .pasteAnother)
        case .unknown:
            return message("Algo deu errado com este link",
                           "Tente de novo. Se continuar, copie os detalhes técnicos e mande para quem cuida do app.", .retry)
        }
    }

    /// Versão curta para a linha de um download que falhou.
    static func forDownload(_ error: DownlyError, site: VideoSite = .youtube) -> ErrorMessage {
        var message = forError(error, site: site)
        switch error {
        case .noInternet: message.hint = "Sem internet. Confira a conexão e tente de novo."
        case .noDiskSpace: message.hint = "Falta espaço no disco. Libere espaço e tente de novo."
        case .siteChanged: message.hint = "O \(site.name) mudou algo. Tente de novo daqui a pouco."
        case .blockedBySite: message.hint = "O \(site.name) está recusando pedidos por enquanto. Espere um pouco."
        case .destinationMissing(let path):
            message.hint = "A pasta “\(URL(fileURLWithPath: path).lastPathComponent)” sumiu. Escolha outra pasta."
        case .unknown: message.hint = "Algo deu errado. Tente de novo."
        default: message.hint = message.title
        }
        return message
    }
}

/// O aviso único quando um site recusa a conexão e os downloads dele são pausados.
enum SitePauseText {
    static func title(_ sites: Set<VideoSite>) -> String {
        guard sites.count > 1 else { return "O \((sites.first ?? .youtube).name) pediu uma pausa" }
        let names = VideoSite.allCases.filter(sites.contains).map(\.name)
        return "\(names.dropLast().joined(separator: ", ")) e \(names.last!) pediram uma pausa"
    }
    static let detail = "Os downloads foram pausados. Espere alguns minutos e continue."
    static let resumeAll = "Continuar tudo"
    static let resumeHint = "Continua todos os downloads que o site pausou"
}

/// O que dá para fazer com um download, além do que o estado já diz (testável, sem SwiftUI).
struct DownloadActions: Equatable {
    /// "Escolher outra pasta": a pasta de destino sumiu e o arquivo está guardado no item.
    let choosesFolder: Bool

    init(_ item: DownloadItem) {
        if case .failed(.destinationMissing) = item.state { choosesFolder = true } else { choosesFolder = false }
    }

    static let chooseFolderTitle = "Escolher outra pasta"
    static let chooseFolderHint = "Salva o arquivo pronto em outra pasta"
}
