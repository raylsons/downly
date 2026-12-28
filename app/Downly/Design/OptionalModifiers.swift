import SwiftUI

extension View {
    /// Dica do mouse e do VoiceOver só quando há texto.
    @ViewBuilder
    func optionalHelp(_ text: String?) -> some View {
        if let text, !text.isEmpty {
            help(text).accessibilityHint(Text(text))
        } else {
            self
        }
    }
}
