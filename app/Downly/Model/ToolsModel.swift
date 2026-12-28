import DownlyCore
import Foundation
import Observation

/// Estado das ferramentas embutidas (Ajustes) e a atualização do yt-dlp, usada nos Ajustes e na
/// tela de erro "O YouTube mudou o jeito de entregar este vídeo". Uma só instância: as duas
/// telas mostram o mesmo andamento.
@Observable
@MainActor
final class ToolsModel {
    typealias StatusProvider = @Sendable () async -> [ToolStatus]
    typealias Updater = @Sendable (
        _ onStage: @escaping @Sendable (YtDlpUpdater.Stage) -> Void
    ) async throws(DownlyError) -> YtDlpUpdater.Outcome

    /// Uma linha dos Ajustes: yt-dlp, ffmpeg (com o ffprobe) e deno.
    struct Row: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let version: String?
        /// "Veio com o app", "Atualizado pelo Downly", "Não responde".
        let detail: String
        let isWorking: Bool
    }

    enum UpdateState: Equatable {
        case idle
        /// Em andamento, com o texto da etapa.
        case running(String)
        /// Terminou bem: já estava na mais nova ou atualizou.
        case finished(String)
        case failed(title: String, hint: String, technicalDetail: String?)

        var isRunning: Bool { if case .running = self { true } else { false } }
    }

    private(set) var statuses: [ToolStatus] = []
    private(set) var isCheckingStatus = false
    private(set) var hasCheckedStatus = false
    private(set) var update: UpdateState = .idle
    /// A última atualização trocou a versão (a tela de erro oferece tentar de novo).
    private(set) var didInstallUpdate = false

    @ObservationIgnored private let statusProvider: StatusProvider
    @ObservationIgnored private let updater: Updater
    @ObservationIgnored private(set) var updateTask: Task<Void, Never>?
    @ObservationIgnored private var updateToken = UUID()

    init(statusProvider: @escaping StatusProvider, updater: @escaping Updater) {
        self.statusProvider = statusProvider
        self.updater = updater
    }

    /// As ferramentas de verdade.
    static func live(locator: ToolLocator) -> ToolsModel {
        let updater = YtDlpUpdater(locator: locator)
        return ToolsModel(
            statusProvider: { await locator.status() },
            updater: { onStage throws(DownlyError) in try await updater.update(onStage: onStage) }
        )
    }

    /// Para testes e telas sem ferramentas: nenhuma responde, atualizar falha.
    static func unavailable() -> ToolsModel {
        ToolsModel(statusProvider: { [] }, updater: { _ throws(DownlyError) in throw .toolMissing(tool: "yt-dlp") })
    }

    // MARK: - Estado

    /// Pergunta a versão de cada ferramenta (roda cada uma com `--version`).
    func refreshStatus() async {
        guard !isCheckingStatus else { return }
        isCheckingStatus = true
        let provider = statusProvider
        let result = await Task.detached { await provider() }.value
        statuses = result
        isCheckingStatus = false
        hasCheckedStatus = true
    }

    var rows: [Row] { Self.rows(from: statuses) }

    /// O yt-dlp em uso é o mais novo que funciona (a mesma regra do núcleo); ffmpeg só funciona
    /// com o ffprobe junto.
    static func rows(from statuses: [ToolStatus]) -> [Row] {
        guard !statuses.isEmpty else { return [] }
        var rows: [Row] = []
        let ytDlp = statuses.filter { $0.name == "yt-dlp" }
        let working = ytDlp.filter(\.isWorking).sorted { a, b in
            versionParts(a.version ?? "").lexicographicallyPrecedes(versionParts(b.version ?? ""))
        }
        if let active = working.last {
            rows.append(Row(name: "yt-dlp", version: active.version,
                            detail: active.origin == .updated ? "Atualizado pelo Downly" : "Veio com o app",
                            isWorking: true))
        } else {
            rows.append(Row(name: "yt-dlp", version: nil, detail: "Não responde", isWorking: false))
        }
        let ffmpeg = statuses.first { $0.name == "ffmpeg" }
        let ffprobe = statuses.first { $0.name == "ffprobe" }
        let ffmpegWorks = ffmpeg?.isWorking == true && ffprobe?.isWorking == true
        let ffmpegDetail: String = if ffmpegWorks {
            "Veio com o app"
        } else if ffmpeg?.isWorking == true {
            "O ffprobe, que vem junto, não responde"
        } else {
            "Não responde"
        }
        rows.append(Row(name: "ffmpeg", version: ffmpeg?.version, detail: ffmpegDetail, isWorking: ffmpegWorks))
        let deno = statuses.first { $0.name == "deno" }
        rows.append(Row(name: "deno", version: deno?.version, detail: deno?.isWorking == true ? "Veio com o app" : "Não responde",
                        isWorking: deno?.isWorking == true))
        return rows
    }

    private static func versionParts(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0) ?? 0 }
    }

    // MARK: - Atualizar o yt-dlp

    /// "Procurar atualização". Ignora um segundo pedido enquanto o primeiro anda.
    func checkForUpdate() {
        guard !update.isRunning else { return }
        let token = UUID()
        updateToken = token
        update = .running(Self.text(for: .checking))
        let updater = updater
        let onStage: @Sendable (YtDlpUpdater.Stage) -> Void = { [weak self] stage in
            Task { @MainActor in self?.stageChanged(stage, token: token) }
        }
        updateTask = Task { [weak self] in
            let result: Result<YtDlpUpdater.Outcome, DownlyError>
            do {
                result = .success(try await updater(onStage))
            } catch {
                result = .failure(DownlyError.wrap(error))
            }
            self?.finishUpdate(result, token: token)
        }
    }

    private func stageChanged(_ stage: YtDlpUpdater.Stage, token: UUID) {
        guard token == updateToken, update.isRunning else { return }
        update = .running(Self.text(for: stage))
    }

    private func finishUpdate(_ result: Result<YtDlpUpdater.Outcome, DownlyError>, token: UUID) {
        guard token == updateToken else { return }
        updateTask = nil
        switch result {
        case .success(let outcome):
            update = .finished(Self.text(for: outcome))
            if case .updated = outcome { didInstallUpdate = true }
            Task { await refreshStatus() }
        case .failure(let error):
            let message = Self.failure(error)
            update = .failed(title: message.title, hint: message.hint, technicalDetail: error.technicalDetail)
        }
    }

    #if DEBUG
    /// Só para o roteiro de capturas: mostra um estado da atualização sem rodar nada.
    func debugShow(_ state: UpdateState) {
        updateTask?.cancel()
        updateTask = nil
        updateToken = UUID()
        update = state
    }
    #endif

    // MARK: - Textos

    static func text(for stage: YtDlpUpdater.Stage) -> String {
        switch stage {
        case .checking: "Procurando a versão mais nova…"
        case .downloading(let version): "Baixando a versão \(version)…"
        case .verifying: "Conferindo o arquivo baixado…"
        case .installing: "Instalando…"
        }
    }

    static func text(for outcome: YtDlpUpdater.Outcome) -> String {
        switch outcome {
        case .alreadyCurrent(let version): "Você já tem a versão mais nova (\(version))."
        case .updated(_, let to): "Atualizado para a versão \(to). Vale a partir do próximo link."
        }
    }

    static func failure(_ error: DownlyError) -> (title: String, hint: String) {
        switch error {
        case .noInternet:
            ("Sem conexão com a internet", "Confira o Wi-Fi ou o cabo de rede e tente de novo.")
        case .noDiskSpace:
            ("Falta espaço no disco", "Libere um pouco de espaço e tente de novo.")
        case .toolMissing:
            ("O Downly está incompleto", "Falta uma parte do app. Baixe o Downly de novo e troque o atual.")
        default:
            ("Não deu para atualizar agora", "Tente de novo mais tarde. A versão atual continua funcionando.")
        }
    }
}
