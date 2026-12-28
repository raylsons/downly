import AppKit
import SwiftUI

/// "Salvar em Filmes ⌄": mostra a pasta de destino e abre o seletor do
/// sistema ao clicar.
struct FolderPicker: View {
    let folderName: String
    /// Mostra "Salvar em" antes do nome (nos Ajustes, o rótulo da linha já diz).
    var showsPrefix = true
    var accessibilityName: String?
    let onChoose: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.secondaryButtonRadius, style: .circular)
        Button(action: onChoose) {
            // Com pouco espaço (botão de baixar com texto longo), some o
            // "Salvar em" antes de cortar o nome da pasta.
            ViewThatFits(in: .horizontal) {
                label(showsPrefix: showsPrefix).fixedSize()
                label(showsPrefix: false)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .background(Palette.ink.opacity(isHovered && isEnabled ? 0.05 : 0), in: shape)
            .padding(.horizontal, -6)
            .contentShape(shape)
        }
        .buttonStyle(.plainKey)
        .focusEffectDisabled()
        .downlyFocusRing(shape)
        .onHover { isHovered = $0 }
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityName ?? "Salvar em \(folderName)"))
        .accessibilityHint(Text("Escolhe outra pasta"))
        .accessibilityAddTraits(.isButton)
    }

    private func label(showsPrefix: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
            if showsPrefix {
                Text("Salvar em")
                    .font(Typography.quicksand(14, .medium))
                    .foregroundStyle(Palette.secondaryInk)
            }
            Text(folderName)
                .font(Typography.quicksand(14, .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
        }
    }
}

/// Seletor de pasta do sistema.
@MainActor
enum FolderPanel {
    static func chooseFolder(startingAt directory: URL?, message: String = "Escolha onde salvar os downloads") async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Escolher"
        panel.message = message
        panel.directoryURL = directory
        let response = await panel.begin()
        return response == .OK ? panel.url : nil
    }
}
