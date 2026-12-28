import AppKit
import DownlyCore
import SwiftUI

/// `5-baixando`: o item em destaque (miniatura, barra de 8, porcentagem,
/// tamanho e tempo restante, pausar e cancelar) e, embaixo, os outros
/// downloads avulsos e cada playlist num grupo ("1 de 6 músicas prontas",
/// três linhas e "Mais 3 músicas na fila"). Também mostra o estado pausado e o
/// concluído (estados novos).
struct DownloadsScreen: View {
    @Bindable var model: AppModel

    var body: some View {
        if let item = model.focusedDownload {
            VStack(alignment: .leading, spacing: 0) {
                if model.isPausedBySite {
                    SitePauseNotice(model: model)
                        .padding(.bottom, 20)
                }
                VideoThumbnail(image: model.thumbnails.image(for: item.metadata.thumbnailURL))
                    .frame(width: Metrics.previewWidth, height: Metrics.previewHeight)
                    .onAppear { model.thumbnails.load(item.metadata.thumbnailURL) }
                    .id(item.id)
                FocusedDownload(model: model, item: item)
                    .padding(.top, 16)
                if !model.otherDownloads.isEmpty {
                    DownloadList(model: model, items: model.otherDownloads, total: model.standaloneDownloads)
                        .padding(.top, 20)
                }
                ForEach(model.downloadGroups) { group in
                    GroupSection(model: model, group: group)
                        .padding(.top, 20)
                }
            }
            .frame(width: Metrics.previewWidth)
        }
    }
}

/// O item em destaque.
private struct FocusedDownload: View {
    let model: AppModel
    let item: DownloadItem

    var body: some View {
        let info = DownloadPresentation(item)
        VStack(alignment: .leading, spacing: 0) {
            DownlyProgressBar(value: info.fraction, tint: tint(info.status), accessibilityName: item.metadata.title)
                .padding(.bottom, 13)
            HStack(alignment: .center, spacing: 0) {
                leading(info)
                    .frame(minWidth: 77, alignment: .leading)
                    .fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.metadata.title)
                        .font(Typography.format)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(info.detail)
                        .font(Typography.quicksand(13.5, .medium))
                        .foregroundStyle(info.status == .failed ? Palette.error : Palette.secondaryInk)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                controls(info)
            }
            .frame(minHeight: Metrics.roundButtonSize)
            if DownloadActions(item).choosesFolder {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Button { model.chooseFolderAndRetry(item.id) } label: {
                        IconLabel.secondary(DownloadActions.chooseFolderTitle, systemImage: "folder")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .focusEffectDisabled()
                    .accessibilityHint(Text(DownloadActions.chooseFolderHint))
                }
                .padding(.top, 20)
            }
            if info.status == .completed {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Button { model.revealInFinder(item.id) } label: {
                        IconLabel.secondary("Mostrar no Finder", systemImage: "folder")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .focusEffectDisabled()
                    Button { model.downloadAnother() } label: {
                        IconLabel.primary("Baixar outro", systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .focusEffectDisabled()
                }
                .padding(.top, 20)
            }
        }
    }

    private func tint(_ status: DownloadPresentation.Status) -> DownlyProgressBar.Tint {
        switch status {
        case .paused, .waiting: .paused
        case .completed: .done
        case .failed: .failed
        default: .active
        }
    }

    @ViewBuilder
    private func leading(_ info: DownloadPresentation) -> some View {
        switch info.status {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Palette.done)
                .accessibilityLabel(Text("Pronto"))
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Palette.error)
                .accessibilityLabel(Text("Não baixou"))
        default:
            TabularText(info.percentText, size: 32, weight: .bold)
                .padding(.trailing, 16)
                .foregroundStyle(info.status == .paused || info.status == .waiting ? Palette.secondaryInk : Palette.ink)
        }
    }

    @ViewBuilder
    private func controls(_ info: DownloadPresentation) -> some View {
        HStack(spacing: 16) {
            switch info.status {
            case .running, .waiting:
                RoundIconButton(systemImage: "pause.fill", accessibilityLabel: "Pausar",
                                hint: DownloadActionText.pauseHint) { model.pause(item.id) }
                RoundIconButton(systemImage: "xmark", accessibilityLabel: "Cancelar download",
                                hint: DownloadActionText.cancelHint) { model.cancel(item.id) }
            case .paused:
                RoundIconButton(systemImage: "play.fill", accessibilityLabel: "Continuar",
                                hint: DownloadActionText.resumeHint) { model.resume(item.id) }
                RoundIconButton(systemImage: "xmark", accessibilityLabel: "Cancelar download",
                                hint: DownloadActionText.cancelHint) { model.cancel(item.id) }
            case .failed:
                RoundIconButton(systemImage: "arrow.clockwise", accessibilityLabel: "Tentar de novo",
                                hint: DownloadActionText.retryHint) { model.resume(item.id) }
                RoundIconButton(systemImage: "xmark", accessibilityLabel: "Tirar da lista",
                                hint: DownloadActionText.removeHint) { model.remove(item.id) }
            case .completed, .cancelled:
                EmptyView()
            }
        }
    }
}

/// Dicas do VoiceOver das ações de um download (as mesmas em todo lugar).
enum DownloadActionText {
    static let pauseHint = "Para agora e guarda o que já baixou, para continuar depois"
    static let resumeHint = "Continua de onde parou"
    static let cancelHint = "Para e apaga o que já foi baixado"
    static let retryHint = "Tenta baixar de novo"
    static let removeHint = "Tira da lista e apaga o que já foi baixado"
}

/// "O Instagram pediu uma pausa": um aviso só para os downloads do site, no topo da tela, com
/// "Continuar tudo".
private struct SitePauseNotice: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SitePauseText.title(model.pausedSites))
                        .font(Typography.quicksand(14, .bold))
                        .foregroundStyle(Palette.ink)
                    Text(SitePauseText.detail)
                        .font(Typography.body)
                        .foregroundStyle(Palette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                Button { model.resumeAfterSitePause() } label: {
                    IconLabel.secondary(SitePauseText.resumeAll, systemImage: "play.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
                .focusEffectDisabled()
                .accessibilityHint(Text(SitePauseText.resumeHint))
            }
            Palette.separator.frame(height: 1)
                .padding(.top, 20)
        }
    }
}

extension AppModel {
    /// "Escolher outra pasta": abre o seletor e, com uma pasta que serve, tenta de novo nela.
    func chooseFolderAndRetry(_ id: UUID) {
        Task { @MainActor in
            guard let url = await FolderPanel.chooseFolder(startingAt: folderForChoosing(id)),
                  Preferences.problem(with: url) == nil
            else { return }
            retry(id, in: url)
        }
    }
}

/// Os outros downloads, embaixo do destaque.
private struct DownloadList: View {
    let model: AppModel
    let items: [DownloadItem]
    let total: [DownloadItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Palette.separator.frame(height: 1)
                .padding(.bottom, 16)
            HStack {
                Text("Outros downloads")
                    .font(Typography.quicksand(14, .bold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(readyText)
                    .font(Typography.quicksand(14, .medium))
                    .foregroundStyle(Palette.secondaryInk)
            }
            .padding(.bottom, 6)
            ForEach(items) { item in
                DownloadRow(model: model, item: item) { model.focus(item.id) }
            }
        }
    }

    private var readyText: String {
        let done = total.filter { if case .completed = $0.state { true } else { false } }.count
        return Wording.readyOfAny(done, total: total.count)
    }
}

/// Uma playlist na fila: nome, "1 de 6 músicas prontas", ações do grupo
/// (menu ⋯ e menu de contexto), as linhas e "Mais 3 músicas na fila", que
/// abre a lista inteira.
private struct GroupSection: View {
    let model: AppModel
    let group: DownloadGroup

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Aberto e longo: a lista rola dentro desta altura.
    private static let expandedMaxRows = 10

    var body: some View {
        let info = GroupPresentation(group, isExpanded: model.expandedGroups.contains(group.id))
        VStack(alignment: .leading, spacing: 0) {
            Palette.separator.frame(height: 1)
                .padding(.bottom, 16)
            HStack(spacing: 8) {
                Text(group.title)
                    .font(Typography.quicksand(14, .bold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Text(info.readyText)
                    .font(Typography.quicksand(14, .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .monospacedDigit()
                    .lineLimit(1)
                GroupActionsMenu(model: model, group: group, info: info)
            }
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .contextMenu { GroupActions(model: model, group: group, info: info) }

            if info.visibleItems.count > Self.expandedMaxRows {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) { rows(info.visibleItems) }
                }
                .frame(height: (CGFloat(Self.expandedMaxRows) + 0.5) * Metrics.listRowHeight)
            } else {
                VStack(spacing: 0) { rows(info.visibleItems) }
            }

            if let toggle = info.toggleText {
                Button(toggle) {
                    withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
                        model.toggleExpanded(group.id)
                    }
                }
                .buttonStyle(TextActionStyle())
                .padding(.top, 10)
                .accessibilityHint(Text(model.expandedGroups.contains(group.id) ? "Mostra só as linhas em andamento" : "Mostra a lista inteira"))
            }
        }
    }

    @ViewBuilder
    private func rows(_ items: [DownloadItem]) -> some View {
        ForEach(items) { item in
            DownloadRow(model: model, item: item) { model.focus(item.id) }
        }
    }
}

/// Botão ⋯ do grupo, com as mesmas ações do menu de contexto.
private struct GroupActionsMenu: View {
    let model: AppModel
    let group: DownloadGroup
    let info: GroupPresentation

    @State private var isHovered = false

    var body: some View {
        Menu {
            GroupActions(model: model, group: group, info: info)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 24, height: 24)
                .background(Palette.ink.opacity(isHovered ? 0.06 : 0), in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovered = $0 }
        .help("Ações da playlist")
        .accessibilityRepresentation {
            Menu("Ações de \(group.title)") { GroupActions(model: model, group: group, info: info) }
        }
    }
}

/// Pausar, continuar, tentar de novo, cancelar e tirar da lista o grupo.
private struct GroupActions: View {
    let model: AppModel
    let group: DownloadGroup
    let info: GroupPresentation

    var body: some View {
        let all = group.kind == .music ? "todas as músicas" : "todos os vídeos"
        let failed = group.kind == .music ? "as que falharam" : "os que falharam"
        let remaining = group.kind == .music ? "as que faltam" : "os que faltam"
        if info.canPause {
            Button("Pausar \(all)") { model.pauseGroup(group.id) }
        }
        if info.canResume {
            Button("Continuar \(all)") { model.resumeGroup(group.id) }
        }
        if info.canRetry {
            Button("Tentar de novo \(failed)") { model.retryFailed(group.id) }
        }
        if info.canCancel {
            Button("Cancelar \(remaining)", role: .destructive) { model.cancelGroup(group.id) }
        }
        if info.isFinished {
            Button("Tirar da lista") { model.removeGroup(group.id) }
        }
    }
}

/// Linha de um download (lista e faixa das outras telas). Clicar leva ao item.
struct DownloadRow: View {
    let model: AppModel
    let item: DownloadItem
    var showsChevron = false
    let action: () -> Void

    var body: some View {
        let info = DownloadPresentation(item)
        HStack(spacing: 8) {
            rowButton(info)
            if info.status == .failed, !showsChevron {
                if DownloadActions(item).choosesFolder {
                    PlainIconButton(systemImage: "folder", accessibilityLabel: DownloadActions.chooseFolderTitle,
                                    size: 26, iconSize: 12.5, hint: DownloadActions.chooseFolderHint) {
                        model.chooseFolderAndRetry(item.id)
                    }
                } else {
                    PlainIconButton(systemImage: "arrow.clockwise", accessibilityLabel: "Tentar de novo",
                                    size: 26, iconSize: 12.5, hint: DownloadActionText.retryHint) { model.resume(item.id) }
                }
            }
        }
    }

    private var subtitle: String {
        item.metadata.artist ?? item.metadata.channel ?? item.metadata.qualityLabel
    }

    private func rowButton(_ info: DownloadPresentation) -> some View {
        Button(action: action) {
            ListRow(
                title: item.metadata.title,
                subtitle: showsChevron || info.status == .failed ? info.detail : subtitle,
                cover: model.thumbnails.smallImage(for: item.metadata.thumbnailURL).map { Image(nsImage: $0) }
            ) {
                EmptyView()
            } trailing: {
                HStack(spacing: 14) {
                    trailing(info)
                    if showsChevron {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainKey)
        .onAppear { model.thumbnails.loadSmall(item.metadata.thumbnailURL) }
        .contextMenu { menu(info) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(item.metadata.title), \(info.status == .running ? info.percentText : info.shortStatus)"))
        .accessibilityHint(Text(showsChevron ? "Mostra os downloads" : "Mostra este download em destaque"))
        .accessibilityAddTraits(.isButton)
        .accessibilityActions { accessibilityActions(info) }
    }

    @ViewBuilder
    private func accessibilityActions(_ info: DownloadPresentation) -> some View {
        switch info.status {
        case .running, .waiting:
            Button("Pausar") { model.pause(item.id) }
            Button("Cancelar download") { model.cancel(item.id) }
        case .paused:
            Button("Continuar") { model.resume(item.id) }
            Button("Cancelar download") { model.cancel(item.id) }
        case .failed:
            if DownloadActions(item).choosesFolder {
                Button(DownloadActions.chooseFolderTitle) { model.chooseFolderAndRetry(item.id) }
            }
            Button("Tentar de novo") { model.resume(item.id) }
            Button("Tirar da lista") { model.remove(item.id) }
        case .completed:
            Button("Mostrar no Finder") { model.revealInFinder(item.id) }
        case .cancelled:
            EmptyView()
        }
    }

    @ViewBuilder
    private func trailing(_ info: DownloadPresentation) -> some View {
        switch info.status {
        case .running:
            HStack(spacing: 20) {
                DownlyProgressBar(value: info.fraction, style: .queue, accessibilityName: item.metadata.title)
                TabularText(info.percentText, size: 14, weight: .bold, alignment: .trailing)
                    .foregroundStyle(Palette.ink)
                    .frame(minWidth: 40, alignment: .trailing)
            }
        case .paused where showsChevron, .waiting where showsChevron:
            // Na faixa, a linha de apoio já diz "Pausado" ou "Na fila".
            EmptyView()
        case .completed:
            Text(info.shortStatus)
                .font(Typography.quicksand(14, .bold))
                .foregroundStyle(Palette.done)
        case .failed:
            Text(info.shortStatus)
                .font(Typography.quicksand(14, .bold))
                .foregroundStyle(Palette.error)
        default:
            Text(info.shortStatus)
                .font(Typography.quicksand(14, .medium))
                .foregroundStyle(Palette.secondaryInk)
        }
    }

    @ViewBuilder
    private func menu(_ info: DownloadPresentation) -> some View {
        switch info.status {
        case .running, .waiting:
            Button("Pausar") { model.pause(item.id) }
            Button("Cancelar download") { model.cancel(item.id) }
        case .paused:
            Button("Continuar") { model.resume(item.id) }
            Button("Cancelar download") { model.cancel(item.id) }
        case .completed:
            Button("Mostrar no Finder") { model.revealInFinder(item.id) }
            Button("Tirar da lista") { model.remove(item.id) }
        case .failed:
            if DownloadActions(item).choosesFolder {
                Button(DownloadActions.chooseFolderTitle) { model.chooseFolderAndRetry(item.id) }
            }
            Button("Tentar de novo") { model.resume(item.id) }
            Button("Tirar da lista") { model.remove(item.id) }
        case .cancelled:
            EmptyView()
        }
    }
}

/// Faixa embaixo das outras telas enquanto há downloads: o download continua
/// visível e um clique volta para ele.
struct DownloadStrip: View {
    let model: AppModel
    /// O item mostrado; sem ele, o item em destaque.
    var item: DownloadItem? = nil
    /// Embaixo das telas a linha vem por cima; no topo de Baixados, por baixo.
    var separatorEdge: VerticalEdge = .top

    var body: some View {
        if let item = item ?? model.focusedDownload {
            VStack(alignment: .leading, spacing: 0) {
                if separatorEdge == .top {
                    Palette.separator.frame(height: 1)
                        .padding(.bottom, 8)
                }
                DownloadRow(model: model, item: item, showsChevron: true) { model.showDownloads() }
                if model.downloads.count > 1 {
                    Text(Wording.moreDownloads(model.downloads.count - 1))
                        .font(Typography.bodySemibold)
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.top, 2)
                }
                if separatorEdge == .bottom {
                    Palette.separator.frame(height: 1)
                        .padding(.top, 8)
                }
            }
            .frame(width: Metrics.previewWidth)
        }
    }
}

/// "Voltar à prévia": a prévia ou a playlist que ficou para trás ao ir para os downloads ou para
/// Baixados. Volta sem ler o link de novo (também por ⌘1).
struct ParkedPreviewRow: View {
    let model: AppModel

    var body: some View {
        if let title = model.parkedTitle {
            VStack(alignment: .leading, spacing: 0) {
                Button { model.returnToPreview() } label: {
                    ListRow(
                        title: title,
                        subtitle: "Voltar à prévia",
                        cover: model.thumbnails.smallImage(for: model.parkedThumbnailURL).map { Image(nsImage: $0) }
                    ) {
                        EmptyView()
                    } trailing: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plainKey)
                .help("Voltar à prévia (⌘1)")
                .onAppear { model.thumbnails.loadSmall(model.parkedThumbnailURL) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Voltar à prévia de \(title)"))
                .accessibilityAddTraits(.isButton)
                Palette.separator.frame(height: 1)
                    .padding(.top, 8)
            }
            .frame(width: Metrics.previewWidth)
            .padding(.bottom, 20)
        }
    }
}
