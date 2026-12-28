import AppKit
import CoreText
import Testing
@testable import Downly

@Suite("Sistema visual")
@MainActor
struct DesignSystemTests {
    @Test("Tokens de cor batem com a tabela do DESIGN.md")
    func colorTokens() {
        let expected: [ColorToken: (UInt32, UInt32)] = [
            .window: (0xFFFFFF, 0x1C1C2E), .bar: (0xF7F7FB, 0x252539), .field: (0xECECF3, 0x36364E),
            .ink: (0x25253D, 0xF5F5FA), .secondaryInk: (0x5F5F78, 0xABABC2), .separator: (0xE4E4ED, 0x36364C),
            .accent: (0xFF6464, 0xFF7A6E), .accentEnd: (0xFFB347, 0xFFB347), .onAccent: (0x25253D, 0x25253D),
            .accentSoft: (0xFFF2ED, 0x3B2A38), .segment: (0xFFFFFF, 0x5A5A76), .done: (0x0C7D70, 0x3DD6C0),
            .error: (0xB01640, 0xFF8FA3),
        ]
        for (token, values) in expected {
            #expect(token.lightHex == values.0, "\(token) claro")
            #expect(token.darkHex == values.1, "\(token) escuro")
        }
    }

    @Test("A cor dinâmica muda com a aparência")
    func dynamicColor() throws {
        func hex(_ token: ColorToken, _ name: NSAppearance.Name) throws -> UInt32 {
            var result: UInt32 = 0
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                let color = token.nsColor.usingColorSpace(.sRGB)!
                result = UInt32((color.redComponent * 255).rounded()) << 16
                    | UInt32((color.greenComponent * 255).rounded()) << 8
                    | UInt32((color.blueComponent * 255).rounded())
            }
            return result
        }
        #expect(try hex(.window, .aqua) == 0xFFFFFF)
        #expect(try hex(.window, .darkAqua) == 0x1C1C2E)
        #expect(try hex(.accent, .darkAqua) == 0xFF7A6E)
    }

    @Test("A Quicksand embutida carrega e os pesos 500, 600 e 700 são diferentes")
    func fontLoadsWithDistinctWeights() throws {
        let registration = FontRegistry.registerBundledFonts()
        #expect((try? registration.get()) != nil)
        #expect(FontRegistry.isQuicksandAvailable)

        var widths: [Int: CGFloat] = [:]
        for weight in QuicksandWeight.allCases {
            let font = try #require(NSFont(name: weight.postScriptName, size: 20))
            #expect(font.familyName == "Quicksand")
            let variation = CTFontCopyVariation(font) as? [NSNumber: NSNumber]
            #expect(variation?.values.first?.intValue == weight.rawValue, "\(weight.postScriptName)")
            widths[weight.rawValue] = NSAttributedString(string: "Baixar vídeo 1080p", attributes: [.font: font]).size().width
        }
        let w500 = try #require(widths[500]), w600 = try #require(widths[600]), w700 = try #require(widths[700])
        #expect(w500 < w600 && w600 < w700)
    }

    @Test("Números sem tremer, com espaçamento natural: a largura do bloco é fixa, não a de cada dígito")
    func tabularDigits() {
        let font = Typography.nsFont(32, .bold)
        let one = NSAttributedString(string: "1", attributes: [.font: font]).size().width
        let zero = NSAttributedString(string: "0", attributes: [.font: font]).size().width
        // A Quicksand não tem algarismos tabulares: "1" é mais estreito que "0".
        #expect(one < zero)
        // "21%" e "88%" reservam a mesma largura.
        let a = TabularText.reservedWidth(for: "21%", size: 32, weight: .bold)
        let b = TabularText.reservedWidth(for: "88%", size: 32, weight: .bold)
        #expect(a == b)
        // O texto fica com o espaçamento da fonte: "21%" desenhado é mais
        // estreito que a reserva (na fase 2, cada "1" ganhava a largura do "0").
        let natural = TabularText.width(of: "21%", size: 32, weight: .bold)
        #expect(natural < a)
        let widest = TabularText.width(of: String(TabularText.widestDigit(size: 32, weight: .bold)), size: 32, weight: .bold)
        #expect(widest >= zero)
        #expect(TabularText.widestPattern(of: "4,0 MB", size: 13, weight: .medium).hasSuffix(" MB"))
    }
}

