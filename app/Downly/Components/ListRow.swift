import SwiftUI

/// Linha de lista (playlist, fila, baixados): capa 40×40 com raio 6, título
/// 14/600, apoio 12/500 e o que vier à direita. 52 de altura; use 12 de
/// espaço entre as linhas.
struct ListRow<Leading: View, Trailing: View>: View {
    let title: String
    let subtitle: String?
    let cover: Image?
    /// `erro` quando a linha avisa um problema (arquivo que sumiu).
    var subtitleColor: Color = Palette.secondaryInk
    var coverOpacity: Double = 1
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        cover: Image? = nil,
        subtitleColor: Color = Palette.secondaryInk,
        coverOpacity: Double = 1,
        @ViewBuilder leading: @escaping () -> Leading = { EmptyView() },
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.cover = cover
        self.subtitleColor = subtitleColor
        self.coverOpacity = coverOpacity
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            leading()
            ZStack {
                RoundedRectangle(cornerRadius: Metrics.listCoverRadius, style: .circular)
                    .fill(Palette.field)
                if let cover {
                    cover
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            .frame(width: Metrics.listCoverSize, height: Metrics.listCoverSize)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.listCoverRadius, style: .circular))
            .opacity(coverOpacity)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Typography.listTitle)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(Typography.caption)
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            trailing()
        }
        .frame(height: Metrics.listRowHeight)
        .accessibilityElement(children: .contain)
    }
}
