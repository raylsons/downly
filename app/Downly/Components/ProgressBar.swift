import SwiftUI

/// Barra de progresso simples: trilho `campo` e preenchimento com o degradê,
/// pontas redondas. 8 de altura no item principal; 6 (e 140 de largura) na
/// fila. O efeito líquido foi recusado: não enfeite.
struct DownlyProgressBar: View {
    enum Style { case main, queue }

    /// Cor do preenchimento: degradê enquanto baixa; neutro quando pausado;
    /// `pronto` quando terminou; `erro` quando falhou.
    enum Tint { case active, paused, done, failed }

    /// De 0 a 1.
    let value: Double
    var style: Style = .main
    var tint: Tint = .active
    /// Nome lido pelo VoiceOver, por exemplo o título do vídeo.
    var accessibilityName: String = "Progresso do download"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { min(max(value, 0), 1) }
    private var height: CGFloat { style == .main ? Metrics.progressHeight : Metrics.queueProgressHeight }

    @ViewBuilder
    private var fill: some View {
        switch tint {
        case .active: Capsule().fill(Palette.accentGradient)
        case .paused: Capsule().fill(Palette.secondaryInk.opacity(0.55))
        case .done: Capsule().fill(Palette.done)
        case .failed: Capsule().fill(Palette.error)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.field)
                if clamped > 0 {
                    fill
                        .frame(width: max(height, proxy.size.width * clamped))
                }
            }
        }
        .frame(width: style == .queue ? Metrics.queueProgressWidth : nil, height: height)
        .animation(reduceMotion ? nil : Motion.standard, value: clamped)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityName))
        .accessibilityValue(Text(clamped.formatted(.percent.precision(.fractionLength(0)))))
    }
}
