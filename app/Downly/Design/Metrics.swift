import CoreGraphics

/// Medidas do DESIGN.md e das imagens de `design/telas/`, em pontos.
enum Metrics {
    // Janela
    static let windowWidth: CGFloat = 560
    static let contentPadding: CGFloat = 20

    // Barra superior
    static let topBarHeight: CGFloat = 52
    /// Início do campo de link na barra, depois dos botões do sistema.
    static let topBarFieldLeading: CGFloat = 80
    static let topBarGearSize: CGFloat = 28
    static let topBarGearTrailing: CGFloat = 8
    static let linkFieldHeight: CGFloat = 32
    static let linkFieldRadius: CGFloat = 9

    // Tela inicial (área de soltar e campo grande)
    static let dropAreaHeight: CGFloat = 292
    static let dropAreaRadius: CGFloat = 12
    static let dropAreaBorderWidth: CGFloat = 1.25
    static let dropAreaDash: [CGFloat] = [6, 5]
    static let symbolHeight: CGFloat = 88
    static let largeFieldWidth: CGFloat = 400
    static let largeFieldHeight: CGFloat = 44
    static let largeFieldRadius: CGFloat = 11
    static let largeFieldBorder: CGFloat = 2
    static let pasteButtonHeight: CGFloat = 34
    static let pasteButtonInset: CGFloat = 5

    // Prévia e capa
    static let previewWidth: CGFloat = 520
    static let previewHeight: CGFloat = 292
    static let previewRadius: CGFloat = 12
    static let coverSize: CGFloat = 292

    // Botões
    static let primaryButtonHeight: CGFloat = 40
    static let primaryButtonRadius: CGFloat = 10
    static let secondaryButtonHeight: CGFloat = 32
    static let secondaryButtonRadius: CGFloat = 8
    static let roundButtonSize: CGFloat = 34

    // Vídeo/Música
    static let segmentedHeight: CGFloat = 36
    static let segmentedRadius: CGFloat = 10
    static let segmentRadius: CGFloat = 8
    static let segmentInset: CGFloat = 2

    // Opção de qualidade
    static let qualityHeight: CGFloat = 62
    static let qualityRadius: CGFloat = 10
    static let qualitySpacing: CGFloat = 12
    static let qualityBorder: CGFloat = 1
    static let qualitySelectedBorder: CGFloat = 1.5

    // Linha de lista
    static let listRowHeight: CGFloat = 52
    static let listCoverSize: CGFloat = 40
    static let listCoverRadius: CGFloat = 6

    // Barra de progresso
    static let progressHeight: CGFloat = 8
    static let queueProgressHeight: CGFloat = 6
    static let queueProgressWidth: CGFloat = 140

    // Caixa de seleção
    static let checkboxSize: CGFloat = 18
    static let checkboxRadius: CGFloat = 5

    // Foco
    static let focusRingWidth: CGFloat = 2
    static let focusRingGap: CGFloat = 2
}
