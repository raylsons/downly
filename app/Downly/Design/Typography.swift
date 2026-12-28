import AppKit
import CoreText
import SwiftUI
import Synchronization

/// Pesos usados da Quicksand. A fonte é variável (eixo `wght` de 300 a 700)
/// e traz instâncias nomeadas; cada peso aponta para uma delas.
enum QuicksandWeight: Int, CaseIterable, Sendable {
    case medium = 500
    case semibold = 600
    case bold = 700

    /// Nome PostScript da instância nomeada correspondente.
    var postScriptName: String {
        switch self {
        case .medium: "Quicksand-Medium"
        case .semibold: "Quicksand-SemiBold"
        case .bold: "Quicksand-Bold"
        }
    }
}

/// Registra a Quicksand que vai dentro do app. Chame uma vez, antes da
/// primeira janela aparecer.
enum FontRegistry {
    enum RegistrationError: Error, Equatable {
        case fileMissing
        case failed(String)
    }

    private static let state = Mutex(Result<Void, RegistrationError>?.none)

    /// Registra a fonte no escopo do processo. Chamadas repetidas devolvem o
    /// resultado da primeira.
    @discardableResult
    static func registerBundledFonts(bundle: Bundle = .main) -> Result<Void, RegistrationError> {
        state.withLock { stored in
            if let stored { return stored }
            let result = register(bundle: bundle)
            stored = result
            return result
        }
    }

    private static func register(bundle: Bundle) -> Result<Void, RegistrationError> {
        guard let url = bundle.url(forResource: "Quicksand", withExtension: "ttf") else {
            return .failure(.fileMissing)
        }
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            return .success(())
        }
        let cfError = error?.takeRetainedValue()
        // Já registrada (por exemplo, pelos testes no mesmo processo) também serve.
        if let cfError, CFErrorGetCode(cfError) == CTFontManagerError.alreadyRegistered.rawValue {
            return .success(())
        }
        return .failure(.failed(cfError.map { String(describing: $0) } ?? "desconhecido"))
    }

    /// `true` quando a Quicksand Bold resolve para a fonte embutida, e não
    /// para uma substituta do sistema.
    static var isQuicksandAvailable: Bool {
        NSFont(name: QuicksandWeight.bold.postScriptName, size: 13)?.familyName == "Quicksand"
    }
}

/// Estilos de texto do DESIGN.md, em um lugar só.
enum Typography {
    static func quicksand(_ size: CGFloat, _ weight: QuicksandWeight) -> Font {
        Font.custom(weight.postScriptName, fixedSize: size)
    }

    static func nsFont(_ size: CGFloat, _ weight: QuicksandWeight) -> NSFont {
        NSFont(name: weight.postScriptName, size: size) ?? .systemFont(ofSize: size)
    }

    /// Porcentagem do download: 32/700.
    static let percent = quicksand(32, .bold)
    /// Chamada da tela inicial: 22/700.
    static let headline = quicksand(22, .bold)
    /// Nome da playlist: 20/700.
    static let playlistTitle = quicksand(20, .bold)
    /// Nome do app na barra superior: 18,5/700. Não está na tabela do
    /// DESIGN.md; foi medido em `1-colar-link.png`.
    static let windowTitle = quicksand(18.5, .bold)
    /// Título do vídeo e títulos de seção: 17/700.
    static let title = quicksand(17, .bold)
    /// Formato (1080p, M4A) e título em andamento: 15/700.
    static let format = quicksand(15, .bold)
    /// Botão principal: 14/700.
    static let primaryButton = quicksand(14, .bold)
    /// Título na lista: 14/600.
    static let listTitle = quicksand(14, .semibold)
    /// Texto do campo de link grande da tela inicial: 14/500.
    static let largeField = quicksand(14, .medium)
    /// Texto de interface: 13, de 500 a 700.
    static let body = quicksand(13, .medium)
    static let bodySemibold = quicksand(13, .semibold)
    static let bodyBold = quicksand(13, .bold)
    /// Apoio (artista, detalhe): 12/500.
    static let caption = quicksand(12, .medium)
}
