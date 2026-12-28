import AppKit
import SwiftUI

/// Miniatura do vídeo, recortada para preencher o quadro (16:9 na prévia,
/// quadrada na lista). Enquanto a imagem não chega, mostra o fundo `barra`
/// com um ícone discreto.
struct VideoThumbnail: View {
    let image: NSImage?
    var cornerRadius: CGFloat = Metrics.previewRadius
    var placeholderIconSize: CGFloat = 28
    var placeholderSymbol: String = "film"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
        // A imagem vai por cima do fundo, sem entrar na medida: quem decide o
        // tamanho é o quadro (16:9 ou quadrado), mesmo com miniatura quadrada
        // (YouTube Music) ou em pé (Shorts).
        shape.fill(Palette.bar)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                } else {
                    Image(systemName: placeholderSymbol)
                        .font(.system(size: placeholderIconSize, weight: .regular))
                        .foregroundStyle(Palette.secondaryInk.opacity(0.6))
                }
            }
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// Duração no canto da miniatura ("12:38"): fundo escuro translúcido e texto
/// claro, como no YouTube e em `2-baixar-video`.
struct DurationBadge: View {
    let text: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        TabularText(text, size: 12.5, weight: .bold, alignment: .center)
            .foregroundStyle(Color.white)
            .padding(.horizontal, 8)
            .frame(height: 23)
            .background(Color.black.opacity(reduceTransparency ? 1 : 0.72), in: RoundedRectangle(cornerRadius: 6, style: .circular))
            .accessibilityLabel(Text("Duração \(text)"))
            .accessibilityAddTraits(.isStaticText)
    }
}
