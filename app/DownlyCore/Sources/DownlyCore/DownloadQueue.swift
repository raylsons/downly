import Foundation

/// Um item da fila.
public struct QueueItem: Sendable, Hashable, Identifiable, Codable {
    public enum State: Sendable, Hashable, Codable {
        /// Na fila, esperando vaga.
        case waiting
        /// Em andamento.
        case running(DownloadProgress)
        /// Pausado; os parciais ficam guardados.
        case paused(DownloadProgress?)
        case completed(DownloadResult)
        case failed(DownlyError)
        /// Cancelado; os parciais deste item foram apagados.
        case cancelled

        public var isActive: Bool {
            switch self {
            case .waiting, .running: true
            default: false
            }
        }

        public var isFinished: Bool {
            switch self {
            case .completed, .failed, .cancelled: true
            default: false
            }
        }
    }

    public var id: UUID { request.id }
    /// O pedido. Só a pasta de destino muda depois de criado ("Escolher outra pasta").
    public internal(set) var request: DownloadRequest
    public var state: State
}

/// Fila de downloads com limite de simultâneos, ordem estável (a de chegada) e pausa,
/// retomada e cancelamento por item.
///
/// ```swift
/// let queue = DownloadQueue(engine: Downloader(), maxConcurrent: 2)
/// Task { for await items in queue.updates() { modelo.itens = items } }
/// await queue.enqueue([pedido])
/// await queue.pause(pedido.id)
/// ```
public actor DownloadQueue {
    private let engine: any DownloadEngine
    public private(set) var maxConcurrent: Int
    private var items: [QueueItem] = []
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var stopReasons: [UUID: StopReason] = [:]
    /// Último progresso de cada item que falhou: pausado depois (bloqueio do YouTube), ele mostra
    /// quanto já tinha baixado.
    private var failedProgress: [UUID: DownloadProgress] = [:]
    private var observers: [UUID: AsyncStream<[QueueItem]>.Continuation] = [:]

    private enum StopReason { case pause, cancel }

    public init(engine: any DownloadEngine, maxConcurrent: Int = 2) {
        self.engine = engine
        self.maxConcurrent = max(1, maxConcurrent)
    }

    /// Itens na ordem de chegada.
    public var snapshot: [QueueItem] { items }

    /// Fluxo com a lista inteira a cada mudança (começa com o estado atual).
    public nonisolated func updates() -> AsyncStream<[QueueItem]> {
        let (stream, continuation) = AsyncStream<[QueueItem]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        Task { await self.addObserver(id, continuation) }
        continuation.onTermination = { _ in Task { await self.removeObserver(id) } }
        return stream
    }

    /// Coloca pedidos no fim da fila. Pedidos com `id` repetido são ignorados.
    public func enqueue(_ requests: [DownloadRequest]) {
        for request in requests where !items.contains(where: { $0.id == request.id }) {
            items.append(QueueItem(request: request, state: .waiting))
        }
        schedule()
    }

    /// Restaura itens (por exemplo, guardados entre aberturas do app). Itens que estavam
    /// rodando voltam como pausados; a retomada usa os parciais.
    public func restore(_ saved: [QueueItem]) {
        for var item in saved where !items.contains(where: { $0.id == item.id }) {
            if case .running(let p) = item.state { item.state = .paused(p) }
            items.append(item)
        }
        schedule()
    }

    public func setMaxConcurrent(_ value: Int) {
        maxConcurrent = max(1, value)
        schedule()
    }

    /// Pausa: encerra os processos e guarda os parciais. Item na espera também pode ser pausado, e
    /// um que falhou também (o bloqueio do YouTube pausa a fila inteira, inclusive quem o recebeu).
    public func pause(_ id: UUID) {
        guard let i = index(id) else { return }
        switch items[i].state {
        case .waiting:
            items[i].state = .paused(nil)
            publish()
        case .failed:
            items[i].state = .paused(failedProgress.removeValue(forKey: id))
            publish()
        case .running:
            stopReasons[id] = .pause
            tasks[id]?.cancel()
        default:
            break
        }
    }

    /// Pausa vários de uma vez (um grupo): primeiro os que esperam, depois
    /// os que baixam, sem dar vaga no meio para a fila começar o próximo.
    public func pause(_ ids: [UUID]) {
        let waiting = ids.filter { id in index(id).map { if case .waiting = items[$0].state { true } else { false } } ?? false }
        for id in waiting { pause(id) }
        for id in ids where !waiting.contains(id) { pause(id) }
    }

    /// Retoma um item pausado ou tenta de novo um que falhou. Volta para a espera na mesma
    /// posição da fila e começa assim que houver vaga.
    public func resume(_ id: UUID) {
        guard let i = index(id) else { return }
        switch items[i].state {
        case .paused, .failed:
            failedProgress[id] = nil
            items[i].state = .waiting
            schedule()
        default:
            break
        }
    }

    /// Tenta de novo um item que falhou (ou continua um pausado) salvando noutra pasta, já
    /// existente, escolhida pela pessoa. Se o arquivo já estava pronto, ele só é movido.
    public func resume(_ id: UUID, destination: URL) {
        guard let i = index(id) else { return }
        switch items[i].state {
        case .paused, .failed:
            items[i].request.destination = destination
            items[i].request.createsDestination = false
            items[i].state = .waiting
            schedule()
        default:
            break
        }
    }

    /// Cancela e apaga só os parciais deste item.
    public func cancel(_ id: UUID) {
        guard let i = index(id) else { return }
        switch items[i].state {
        case .running:
            stopReasons[id] = .cancel
            tasks[id]?.cancel()
        case .waiting, .paused, .failed:
            items[i].state = .cancelled
            let engine = engine
            Task { await engine.discardPartials(for: id) }
            publish()
            schedule()
        default:
            break
        }
    }

    /// Tira da lista um item terminado (pronto, com erro ou cancelado). Os parciais de um item
    /// com erro são apagados junto: sem ele na lista, ninguém mais os usaria.
    public func remove(_ id: UUID) {
        guard let i = index(id), items[i].state.isFinished else { return }
        let failed = if case .failed = items[i].state { true } else { false }
        items.remove(at: i)
        failedProgress[id] = nil
        if failed {
            let engine = engine
            Task { await engine.discardPartials(for: id) }
        }
        publish()
    }

    /// Pausa tudo (por exemplo, antes de o app fechar).
    public func pauseAll() {
        for item in items where item.state.isActive { pause(item.id) }
    }

    // MARK: - Execução

    private func schedule() {
        var running = items.filter { if case .running = $0.state { true } else { false } }.count
        for i in items.indices where running < maxConcurrent {
            guard case .waiting = items[i].state else { continue }
            let request = items[i].request
            items[i].state = .running(DownloadProgress(phase: .preparing, fraction: 0))
            running += 1
            let engine = engine
            tasks[request.id] = Task { [weak self] in
                await self?.run(request, engine: engine)
            }
        }
        publish()
    }

    private func run(_ request: DownloadRequest, engine: any DownloadEngine) async {
        // Progresso entra em ordem por um único consumidor, sem saltos para trás.
        let (stream, continuation) = AsyncStream<DownloadProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let consumer = Task { [weak self] in
            for await p in stream { await self?.apply(p, to: request.id) }
        }
        let outcome: Result<DownloadResult, DownlyError>
        do {
            outcome = .success(try await engine.download(request) { continuation.yield($0) })
        } catch {
            outcome = .failure(DownlyError.wrap(error))
        }
        continuation.finish()
        await consumer.value
        await finish(request.id, outcome)
    }

    private func apply(_ progress: DownloadProgress, to id: UUID) {
        guard let i = index(id), case .running = items[i].state, stopReasons[id] == nil else { return }
        items[i].state = .running(progress)
        publish()
    }

    private func finish(_ id: UUID, _ outcome: Result<DownloadResult, DownlyError>) async {
        tasks[id] = nil
        let reason = stopReasons.removeValue(forKey: id)
        guard let i = index(id) else { return }
        let last: DownloadProgress? = if case .running(let p) = items[i].state { p } else { nil }
        switch (outcome, reason) {
        case (.success(let result), _):
            items[i].state = .completed(result)
        case (.failure, .pause?):
            items[i].state = .paused(last)
        case (.failure, .cancel?):
            items[i].state = .cancelled
            await engine.discardPartials(for: id)
        case (.failure(.cancelled), nil):
            items[i].state = .paused(last)
        case (.failure(let error), nil):
            items[i].state = .failed(error)
            if let last, last.downloadedBytes > 0 { failedProgress[id] = last }
        }
        schedule()
    }

    private func index(_ id: UUID) -> Int? {
        items.firstIndex { $0.id == id }
    }

    private func publish() {
        for continuation in observers.values { continuation.yield(items) }
    }

    private func addObserver(_ id: UUID, _ continuation: AsyncStream<[QueueItem]>.Continuation) {
        observers[id] = continuation
        continuation.yield(items)
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }
}
