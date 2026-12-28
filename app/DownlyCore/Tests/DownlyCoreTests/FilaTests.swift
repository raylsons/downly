import Foundation
import Testing
@testable import DownlyCore

/// Controle do motor falso: cada download espera ser liberado pelo teste.
actor ControleFalso {
    var iniciados: [UUID] = []
    var simultaneos = 0
    var maximoSimultaneos = 0
    var descartados: [UUID] = []
    var liberados: Set<UUID> = []
    var falhas: [UUID: DownlyError] = [:]

    func comecar(_ id: UUID) {
        iniciados.append(id)
        simultaneos += 1
        maximoSimultaneos = max(maximoSimultaneos, simultaneos)
    }

    func terminar() { simultaneos -= 1 }
    func liberar(_ id: UUID) { liberados.insert(id) }
    func estaLiberado(_ id: UUID) -> Bool { liberados.contains(id) }
    func descartar(_ id: UUID) { descartados.append(id) }
    func falhar(_ id: UUID, _ erro: DownlyError) { falhas[id] = erro }
    func falha(_ id: UUID) -> DownlyError? { falhas.removeValue(forKey: id) }
}

struct MotorFalso: DownloadEngine {
    let controle = ControleFalso()

    func download(_ request: DownloadRequest, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> DownloadResult {
        await controle.comecar(request.id)
        progress(DownloadProgress(phase: .downloading, fraction: 0.3, downloadedBytes: 30, totalBytes: 100))
        do {
            while !(await controle.estaLiberado(request.id)) {
                try await Task.sleep(for: .milliseconds(5))
            }
        } catch {
            await controle.terminar()
            throw DownlyError.cancelled
        }
        await controle.terminar()
        if let erro = await controle.falha(request.id) { throw erro }
        return DownloadResult(fileURL: request.destination.appending(path: "x.mp4"), byteCount: 100, title: "x",
                              duration: 1, quality: .p1080, videoCodec: .h264, audioFormat: nil, convertedToHEVC: false)
    }

    func discardPartials(for id: UUID) async {
        await controle.descartar(id)
    }
}

func esperar(_ descricao: String, ate condicao: @Sendable () async -> Bool) async throws {
    let limite = Date().addingTimeInterval(5)
    while !(await condicao()) {
        guard Date() < limite else {
            Issue.record("tempo esgotado esperando: \(descricao)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

func pedidos(_ n: Int) -> [DownloadRequest] {
    (0..<n).map { i in
        DownloadRequest(link: VideoLink(kind: .video(id: "aqz-KE-bpK\(i)")), choice: .video(.p1080),
                        destination: URL(fileURLWithPath: "/tmp"), title: "Item \(i)")
    }
}

extension DownloadQueue {
    func estado(_ id: UUID) -> QueueItem.State? { snapshot.first { $0.id == id }?.state }
}

@Suite("Fila de downloads")
struct FilaTests {
    @Test("Respeita o limite de simultâneos e a ordem de chegada")
    func limiteEOrdem() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 2)
        let lista = pedidos(5)
        await fila.enqueue(lista)
        try await esperar("dois começarem") { await motor.controle.iniciados.count == 2 }
        // Os dois primeiros ganham as vagas (a ordem entre eles no motor é concorrente).
        #expect(Set(await motor.controle.iniciados) == Set(lista.prefix(2).map(\.id)))
        if case .waiting = await fila.estado(lista[2].id) {} else { Issue.record("o terceiro deveria esperar") }

        // A cada vaga liberada, entra o próximo da fila, na ordem de chegada.
        for (i, pedido) in lista.enumerated() {
            await motor.controle.liberar(pedido.id)
            let proximo = i + 2
            guard proximo < lista.count else { continue }
            try await esperar("começar o item \(proximo)") { await motor.controle.iniciados.count == proximo + 1 }
            #expect(await motor.controle.iniciados.last == lista[proximo].id)
        }
        try await esperar("todos prontos") {
            await fila.snapshot.allSatisfy { if case .completed = $0.state { true } else { false } }
        }
        #expect(await motor.controle.maximoSimultaneos == 2)
        #expect(await fila.snapshot.map(\.id) == lista.map(\.id))
    }

    @Test("Pausa guarda os parciais e a retomada continua")
    func pausaERetomada() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 1)
        let pedido = pedidos(1)[0]
        await fila.enqueue([pedido])
        try await esperar("começar") { await motor.controle.iniciados.count == 1 }
        try await esperar("progresso chegar") {
            if case .running(let p) = await fila.estado(pedido.id) { p.fraction == 0.3 } else { false }
        }
        await fila.pause(pedido.id)
        try await esperar("pausar") { if case .paused = await fila.estado(pedido.id) { true } else { false } }
        if case .paused(let p) = await fila.estado(pedido.id) { #expect(p?.fraction == 0.3) }
        #expect(await motor.controle.descartados.isEmpty)

        await fila.resume(pedido.id)
        try await esperar("recomeçar") { await motor.controle.iniciados.count == 2 }
        await motor.controle.liberar(pedido.id)
        try await esperar("terminar") { if case .completed = await fila.estado(pedido.id) { true } else { false } }
    }

    @Test("Cancelar apaga só os parciais daquele item")
    func cancelar() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 1)
        let lista = pedidos(3)
        await fila.enqueue(lista)
        try await esperar("primeiro começar") { await motor.controle.iniciados.count == 1 }

        await fila.cancel(lista[0].id)  // rodando
        await fila.cancel(lista[2].id)  // na espera
        try await esperar("cancelar") { if case .cancelled = await fila.estado(lista[0].id) { true } else { false } }
        try await esperar("descartar os dois") { await motor.controle.descartados.count == 2 }
        #expect(Set(await motor.controle.descartados) == [lista[0].id, lista[2].id])
        #expect(await fila.estado(lista[2].id) == .cancelled)

        // O segundo assume a vaga e não foi mexido.
        try await esperar("segundo começar") { await motor.controle.iniciados.contains(lista[1].id) }
        await motor.controle.liberar(lista[1].id)
        try await esperar("segundo terminar") { if case .completed = await fila.estado(lista[1].id) { true } else { false } }

        await fila.remove(lista[0].id)
        #expect(await fila.snapshot.map(\.id) == [lista[1].id, lista[2].id])
    }

    @Test("Falha vira erro tipado e pode tentar de novo")
    func falhaETentarDeNovo() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 1)
        let pedido = pedidos(1)[0]
        await motor.controle.falhar(pedido.id, .noInternet)
        await fila.enqueue([pedido])
        await motor.controle.liberar(pedido.id)
        try await esperar("falhar") { await fila.estado(pedido.id) == .failed(.noInternet) }
        await fila.resume(pedido.id)
        try await esperar("terminar") { if case .completed = await fila.estado(pedido.id) { true } else { false } }
    }

    @Test("Aumentar o limite começa mais itens; atualizações chegam pelo fluxo")
    func limiteDinamicoEFluxo() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 1)
        let fluxo = fila.updates()
        let lista = pedidos(3)
        await fila.enqueue(lista)
        try await esperar("um começar") { await motor.controle.iniciados.count == 1 }
        await fila.setMaxConcurrent(3)
        try await esperar("três começarem") { await motor.controle.iniciados.count == 3 }
        var iterador = fluxo.makeAsyncIterator()
        let recebido = await iterador.next()
        #expect(recebido?.count == 3)
        for p in lista { await motor.controle.liberar(p.id) }
        try await esperar("todos prontos") { await fila.snapshot.allSatisfy { $0.state.isFinished } }
    }

    @Test("Item pausado na espera não começa até ser retomado")
    func pausarNaEspera() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 1)
        let lista = pedidos(2)
        await fila.enqueue(lista)
        await fila.pause(lista[1].id)
        await motor.controle.liberar(lista[0].id)
        try await esperar("primeiro terminar") { if case .completed = await fila.estado(lista[0].id) { true } else { false } }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await motor.controle.iniciados == [lista[0].id])
        await fila.resume(lista[1].id)
        await motor.controle.liberar(lista[1].id)
        try await esperar("segundo terminar") { if case .completed = await fila.estado(lista[1].id) { true } else { false } }
    }
}
