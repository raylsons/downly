import AppKit
import SwiftUI
import Synchronization

/// Texto com números que não tremem enquanto mudam, mas com o espaçamento
/// natural da fonte.
///
/// A Quicksand não tem o recurso `tnum` (algarismos tabulares): cada dígito
/// tem uma largura. Na fase 2 cada dígito ocupava uma célula da largura do
/// mais largo, o que afastava demais "21%" e "14%" (o "1" é estreito). Agora o
/// texto é desenhado como a fonte o compõe e o que fica fixo é a largura do
/// bloco inteiro: a de um texto do mesmo formato com o dígito mais largo em
/// cada posição ("21%" reserva a largura de "00%"). O número não empurra o
/// que está ao lado enquanto muda; só a sobra no fim varia.
struct TabularText: View {
    let text: String
    let size: CGFloat
    let weight: QuicksandWeight
    /// Onde o texto fica dentro da largura reservada.
    var alignment: Alignment = .leading

    init(_ text: String, size: CGFloat, weight: QuicksandWeight, alignment: Alignment = .leading) {
        self.text = text
        self.size = size
        self.weight = weight
        self.alignment = alignment
    }

    var body: some View {
        Text(text)
            .font(Typography.quicksand(size, weight))
            .lineLimit(1)
            .fixedSize()
            .frame(width: Self.reservedWidth(for: text, size: size, weight: weight), alignment: alignment)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
    }

    /// Troca cada dígito ASCII pelo dígito mais largo da fonte.
    static func widestPattern(of text: String, size: CGFloat, weight: QuicksandWeight) -> String {
        let widest = widestDigit(size: size, weight: weight)
        return String(text.map { $0.isASCII && $0.isNumber ? widest : $0 })
    }

    /// Largura reservada: a do formato com o dígito mais largo, arredondada
    /// para cima em meio ponto.
    static func reservedWidth(for text: String, size: CGFloat, weight: QuicksandWeight) -> CGFloat {
        let pattern = widestPattern(of: text, size: size, weight: weight)
        return ceil(width(of: pattern, size: size, weight: weight) * 2) / 2
    }

    static func width(of text: String, size: CGFloat, weight: QuicksandWeight) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: Typography.nsFont(size, weight)]).size().width
    }

    private static let widestCache = Mutex<[String: Character]>([:])

    /// O dígito mais largo da Quicksand no tamanho e peso pedidos.
    static func widestDigit(size: CGFloat, weight: QuicksandWeight) -> Character {
        let key = "\(size)-\(weight.rawValue)"
        if let cached = widestCache.withLock({ $0[key] }) { return cached }
        let digits: [Character] = Array("0123456789")
        let widest = digits.max { width(of: String($0), size: size, weight: weight) < width(of: String($1), size: size, weight: weight) } ?? "0"
        widestCache.withLock { $0[key] = widest }
        return widest
    }
}
