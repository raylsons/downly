import SwiftUI

/// Transições curtas, de 150 a 250 ms, que respeitam "Reduzir movimento".
enum Motion {
    static let fast = Animation.easeOut(duration: 0.15)
    static let standard = Animation.easeInOut(duration: 0.2)

    /// Com "Reduzir movimento" ligado, troca deslocamentos e escalas por um
    /// esmaecimento curto (150 ms, o mínimo do DESIGN.md).
    static let reduced = Animation.linear(duration: 0.15)

    static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }

    /// Todas as durações usadas, para o teste conferir a faixa de 150 a 250 ms.
    static let durations: [Double] = [0.15, 0.2]
}

extension View {
    /// Escala de "pressionado" que some com "Reduzir movimento".
    func pressScale(_ isPressed: Bool, reduceMotion: Bool, amount: CGFloat = 0.98) -> some View {
        scaleEffect(isPressed && !reduceMotion ? amount : 1)
    }
}
