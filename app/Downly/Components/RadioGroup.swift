import SwiftUI

/// Navegação por setas num grupo de opções de escolha única (Vídeo/Música, qualidades,
/// "downloads ao mesmo tempo"): o grupo recebe o foco uma vez só no Tab, as setas trocam a
/// opção marcada e o anel fica em volta dela. Sem SwiftUI na conta, para testar.
enum RadioNavigation {
    enum Direction: Equatable { case left, right, up, down, home, end }

    /// Índice da próxima opção a partir da marcada. `enabled` diz quais podem ser marcadas;
    /// `columns` é quantas há por linha (setas ↑/↓ pulam uma linha). `nil`: fica onde está.
    static func next(from current: Int?, count: Int, columns: Int, enabled: (Int) -> Bool = { _ in true },
                     direction: Direction) -> Int? {
        guard count > 0 else { return nil }
        let candidates = (0..<count).filter(enabled)
        guard !candidates.isEmpty else { return nil }
        guard let current, (0..<count).contains(current) else { return candidates.first }
        let step: Int
        switch direction {
        case .home: return candidates.first == current ? nil : candidates.first
        case .end: return candidates.last == current ? nil : candidates.last
        case .left: step = -1
        case .right: step = 1
        case .up: step = -max(1, columns)
        case .down: step = max(1, columns)
        }
        var index = current + step
        while (0..<count).contains(index) {
            if enabled(index) { return index }
            index += step
        }
        return nil
    }

    static func direction(_ key: KeyEquivalent) -> Direction? {
        switch key {
        case .leftArrow: .left
        case .rightArrow: .right
        case .upArrow: .up
        case .downArrow: .down
        case .home: .home
        case .end: .end
        default: nil
        }
    }
}

/// Torna o grupo focável e liga as setas. As opções de dentro não recebem foco próprio.
struct RadioGroupKeyboard: ViewModifier {
    let count: Int
    let columns: Int
    let selectedIndex: Int?
    var enabled: (Int) -> Bool = { _ in true }
    var isFocused: FocusState<Bool>.Binding
    let select: (Int) -> Void

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused(isFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
                guard let direction = RadioNavigation.direction(press.key),
                      let next = RadioNavigation.next(from: selectedIndex, count: count, columns: columns,
                                                      enabled: enabled, direction: direction)
                else { return .ignored }
                select(next)
                return .handled
            }
    }
}

extension View {
    func radioGroupKeyboard(
        count: Int, columns: Int, selectedIndex: Int?, enabled: @escaping (Int) -> Bool = { _ in true },
        isFocused: FocusState<Bool>.Binding, select: @escaping (Int) -> Void
    ) -> some View {
        modifier(RadioGroupKeyboard(count: count, columns: columns, selectedIndex: selectedIndex, enabled: enabled,
                                    isFocused: isFocused, select: select))
    }
}
