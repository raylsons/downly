import AppKit
import DownlyCore
import Foundation

/// Avisos falados pelo VoiceOver: mudança de tela, erros, conclusão e o progresso em marcos.
/// Nos testes entra um que só anota.
struct Announcer: Sendable {
    let post: @MainActor @Sendable (String) -> Void

    /// O anúncio do sistema, com prioridade alta (não é cortado pelo foco seguinte).
    static let live = Announcer { text in
        guard !text.isEmpty else { return }
        let element: Any = NSApp.mainWindow ?? NSApp as Any
        NSAccessibility.post(
            element: element,
            notification: .announcementRequested,
            userInfo: [
                .announcement: text,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}

/// Textos dos anúncios, sem AppKit (testáveis).
enum Announcements {
    /// Marcos do progresso anunciados: 25, 50 e 75%. O resto o VoiceOver lê na barra quando a
    /// pessoa chega nela.
    static let milestones = [25, 50, 75]
    /// Intervalo mínimo entre dois anúncios de progresso.
    static let minimumProgressInterval: TimeInterval = 20

    @MainActor
    static func screen(_ screen: AppModel.Screen) -> String {
        switch screen {
        case .start:
            "Cole um link de vídeo"
        case .linkProblem(let problem):
            "\(PasteLinkScreen.headline(for: problem.reason)). \(PasteLinkScreen.hint(for: problem.reason))"
        case .loading:
            "Lendo o link"
        case .preview(let video):
            "Prévia: \(video.title)"
        case .playlist(let playlist):
            "Playlist: \(playlist.title), \(Wording.count(playlist.itemCount, .video))"
        case .linkFailed(let failure):
            {
                let message = ErrorMessage.forLink(failure.reason, site: failure.link.site)
                return "\(message.title). \(message.hint)"
            }()
        case .downloads:
            "Downloads"
        case .library:
            "Baixados"
        }
    }

    /// O site recusou a conexão e os downloads dele foram pausados (um anúncio só).
    static func sitePause(_ site: VideoSite) -> String { "\(SitePauseText.title([site])). \(SitePauseText.detail)" }

    static func completed(_ title: String, _ kind: MediaKind) -> String {
        "\(title): \(Wording.ready(kind))"
    }

    static func failed(_ title: String, _ error: DownlyError, site: VideoSite = .youtube) -> String {
        "\(title) não baixou. \(ErrorMessage.forDownload(error, site: site).hint)"
    }

    static func progress(_ title: String, percent: Int) -> String {
        "\(title): \(percent)%"
    }

    static func groupFinished(_ title: String, done: Int, total: Int, _ kind: MediaKind) -> String {
        "\(title): \(Wording.readyOf(done, total: total, kind))"
    }

    /// O marco atingido entre o último anunciado e a fração de agora, se houver.
    static func milestone(previous: Int, fraction: Double) -> Int? {
        let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
        return milestones.last { $0 > previous && $0 <= percent }
    }
}
