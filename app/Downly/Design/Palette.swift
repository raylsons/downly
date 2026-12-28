import AppKit
import SwiftUI

/// Papéis de cor do Downly. Os valores vêm da tabela "Cores" do DESIGN.md;
/// o nome do token no `.pen` aparece no comentário de cada caso.
enum ColorToken: String, CaseIterable, Sendable {
    /// `janela`: fundo da janela.
    case window
    /// `barra`: barra superior e área de soltar.
    case bar
    /// `campo`: campos, trilho da barra, botão secundário.
    case field
    /// `tinta`: texto principal.
    case ink
    /// `tinta2`: texto de apoio e ícones.
    case secondaryInk
    /// `linha`: divisórias.
    case separator
    /// `destaque`: coral, seleção, foco, início do degradê.
    case accent
    /// Coral dos contornos que indicam estado (anel de foco, opção marcada, caixa marcada). Não
    /// está na tabela do DESIGN.md: o `destaque` claro (#FF6464) tem 2,89:1 sobre o branco, abaixo
    /// dos 3:1 pedidos para contornos essenciais; este coral um pouco mais fundo tem 3,56:1 sobre
    /// `janela`, 3,33:1 sobre `barra` e 3,25:1 sobre `destaqueSuave`. No escuro é o próprio
    /// `destaque` (6,58:1 sobre `janela`).
    case accentStroke
    /// `destaque2`: âmbar, fim do degradê.
    case accentEnd
    /// `sobreDestaque`: texto sobre coral ou âmbar.
    case onAccent
    /// `destaqueSuave`: fundo da opção selecionada.
    case accentSoft
    /// `segmento`: segmento ativo.
    case segment
    /// `pronto`: concluído.
    case done
    /// `erro`: erro.
    case error
    /// Contorno tracejado da área de soltar. Não está na tabela do DESIGN.md:
    /// o claro foi medido em `1-colar-link.png`; o escuro foi derivado na
    /// mesma proporção entre `linha` e `tinta2`.
    case dashedBorder

    /// Valor no modo claro, em 0xRRGGBB.
    var lightHex: UInt32 {
        switch self {
        case .window: 0xFFFFFF
        case .bar: 0xF7F7FB
        case .field: 0xECECF3
        case .ink: 0x25253D
        case .secondaryInk: 0x5F5F78
        case .separator: 0xE4E4ED
        case .accent: 0xFF6464
        case .accentStroke: 0xEE5050
        case .accentEnd: 0xFFB347
        case .onAccent: 0x25253D
        case .accentSoft: 0xFFF2ED
        case .segment: 0xFFFFFF
        case .done: 0x0C7D70
        case .error: 0xB01640
        case .dashedBorder: 0xC9C9D8
        }
    }

    /// Valor no modo escuro, em 0xRRGGBB.
    var darkHex: UInt32 {
        switch self {
        case .window: 0x1C1C2E
        case .bar: 0x252539
        case .field: 0x36364E
        case .ink: 0xF5F5FA
        case .secondaryInk: 0xABABC2
        case .separator: 0x36364C
        case .accent: 0xFF7A6E
        case .accentStroke: 0xFF7A6E
        case .accentEnd: 0xFFB347
        case .onAccent: 0x25253D
        case .accentSoft: 0x3B2A38
        case .segment: 0x5A5A76
        case .done: 0x3DD6C0
        case .error: 0xFF8FA3
        case .dashedBorder: 0x4D4D64
        }
    }

    /// Valor no modo claro com "Aumentar contraste": texto de apoio mais escuro e divisórias e
    /// contornos com pelo menos 3:1. O resto fica igual.
    var highContrastLightHex: UInt32 {
        switch self {
        case .secondaryInk: 0x45455E
        case .separator, .dashedBorder: 0x85859C
        case .accentStroke: 0xD94040
        default: lightHex
        }
    }

    /// Valor no modo escuro com "Aumentar contraste".
    var highContrastDarkHex: UInt32 {
        switch self {
        case .secondaryInk: 0xCACADC
        case .separator, .dashedBorder: 0x75758F
        case .accentStroke: 0xFF8F84
        default: darkHex
        }
    }

    /// Cor dinâmica que segue o modo claro ou escuro da janela e o "Aumentar contraste". É
    /// resolvida a cada desenho: trocar a aparência com o app aberto não deixa cor antiga.
    var nsColor: NSColor {
        let light = Self.makeColor(lightHex)
        let dark = Self.makeColor(darkHex)
        let lightHigh = Self.makeColor(highContrastLightHex)
        let darkHigh = Self.makeColor(highContrastDarkHex)
        return NSColor(name: NSColor.Name("downly.\(rawValue)")) { appearance in
            #if DEBUG
            // Capturas: o macOS só entrega a aparência de alto contraste com o ajuste ligado.
            if ColorToken.debugIncreasedContrast {
                return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkHigh : lightHigh
            }
            #endif
            return switch appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
            ]) {
            case .darkAqua?: dark
            case .accessibilityHighContrastDarkAqua?: darkHigh
            case .accessibilityHighContrastAqua?: lightHigh
            default: light
            }
        }
    }

    #if DEBUG
    nonisolated(unsafe) static var debugIncreasedContrast = false
    #endif

    static func makeColor(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Atalhos de SwiftUI para os tokens. Use sempre estes, nunca cores soltas.
enum Palette {
    static let window = Color(nsColor: ColorToken.window.nsColor)
    static let bar = Color(nsColor: ColorToken.bar.nsColor)
    static let field = Color(nsColor: ColorToken.field.nsColor)
    static let ink = Color(nsColor: ColorToken.ink.nsColor)
    static let secondaryInk = Color(nsColor: ColorToken.secondaryInk.nsColor)
    static let separator = Color(nsColor: ColorToken.separator.nsColor)
    static let accent = Color(nsColor: ColorToken.accent.nsColor)
    static let accentStroke = Color(nsColor: ColorToken.accentStroke.nsColor)
    static let accentEnd = Color(nsColor: ColorToken.accentEnd.nsColor)
    static let onAccent = Color(nsColor: ColorToken.onAccent.nsColor)
    static let accentSoft = Color(nsColor: ColorToken.accentSoft.nsColor)
    static let segment = Color(nsColor: ColorToken.segment.nsColor)
    static let done = Color(nsColor: ColorToken.done.nsColor)
    static let error = Color(nsColor: ColorToken.error.nsColor)
    static let dashedBorder = Color(nsColor: ColorToken.dashedBorder.nsColor)

    /// Degradê coral → âmbar, da esquerda para a direita. Só no botão
    /// principal e na barra de progresso.
    static let accentGradient = LinearGradient(
        colors: [accent, accentEnd],
        startPoint: .leading,
        endPoint: .trailing
    )
}
