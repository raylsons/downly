import Foundation
import Testing
@testable import DownlyCore

/// Defeitos 1 e 9 da revisão 5B no núcleo (os testes falhavam antes da correção).
@Suite("Revisão final: núcleo")
struct RevisaoFinalNucleoTests {
    /// Locator sem nenhuma ferramenta: se o download chamar yt-dlp ou ffmpeg, falha.
    func semFerramentas(_ base: URL) -> ToolLocator {
        let nowhere = base.appending(path: "sem-ferramentas")
        return ToolLocator(
            embedded: ToolPaths(ytDlp: nowhere.appending(path: "yt-dlp"), ffmpeg: nowhere.appending(path: "ffmpeg"),
                                ffprobe: nowhere.appending(path: "ffprobe"), deno: nowhere.appending(path: "deno")),
            supportDirectory: base.appending(path: "Suporte")
        )
    }

    /// Pasta de trabalho de um item com o arquivo final pronto, como fica quando só a cópia falhou.
    func itemPronto(_ base: URL, destination: URL, mayCreate: Bool = false) throws -> (DownloadRequest, URL) {
        let request = DownloadRequest(link: try VideoLink("https://youtu.be/aqz-KE-bpKQ"), choice: .video(.p1080),
                                      destination: destination, mayCreateDestination: mayCreate)
        let work = base.appending(path: "Parciais")
        let area = WorkArea(root: work)
        let folder = try area.prepare(request.id)
        try Data("pronto".utf8).write(to: folder.appending(path: "convertido.mp4"))
        area.markReady(.init(fileName: "convertido.mp4", baseName: "Big Buck Bunny", fileExtension: "mp4",
                             title: "Big Buck Bunny", duration: 60, quality: .p2160, videoCodec: .hevc,
                             audioFormat: nil, convertedToHEVC: true),
                       videoID: "aqz-KE-bpKQ", choice: request.choice, for: request.id)
        return (request, work)
    }

    @Test("Defeito 1: arquivo pronto que não chegou ao destino; tentar de novo só move")
    func tentarDeNovoSoMove() async throws {
        let pasta = PastaTemporaria()
        let destino = pasta.url.appending(path: "Escolhida", directoryHint: .isDirectory)
        let (request, work) = try itemPronto(pasta.url, destination: destino)
        let downloader = Downloader(locator: semFerramentas(pasta.url), workDirectory: work)

        // A pasta sumiu: erro próprio, nada recriado, o arquivo continua guardado.
        await #expect(throws: DownlyError.destinationMissing(path: destino.path)) {
            try await downloader.download(request) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: destino.path))
        #expect(FileManager.default.fileExists(atPath: work.appending(path: "\(request.id.uuidString)/convertido.mp4").path))

        // A pasta voltou (ou outra foi escolhida): só move, sem ferramentas.
        try FileManager.default.createDirectory(at: destino, withIntermediateDirectories: true)
        let result = try await downloader.download(request) { _ in }
        #expect(result.fileURL.lastPathComponent == "Big Buck Bunny.mp4")
        #expect(result.fileURL.deletingLastPathComponent().standardizedFileURL == destino.standardizedFileURL)
        #expect(try String(contentsOf: result.fileURL, encoding: .utf8) == "pronto")
        #expect(result.quality == .p2160 && result.videoCodec == .hevc && result.convertedToHEVC)
        #expect(!FileManager.default.fileExists(atPath: work.appending(path: request.id.uuidString).path))
    }

    @Test("Defeito 9: pasta escolhida que sumiu não é recriada; a padrão pode ser")
    func pastaSumida() throws {
        let pasta = PastaTemporaria()
        let origem = pasta.url.appending(path: "pronto.mp4")
        try Data("video".utf8).write(to: origem)
        let sumida = pasta.url.appending(path: "Escolhida", directoryHint: .isDirectory)
        #expect(throws: DownlyError.destinationMissing(path: sumida.path)) {
            try FileNaming.moveWithoutOverwriting(origem, to: sumida, baseName: "Vídeo", fileExtension: "mp4")
        }
        #expect(!FileManager.default.fileExists(atPath: sumida.path))
        #expect(FileManager.default.fileExists(atPath: origem.path))

        let padrao = pasta.url.appending(path: "Filmes", directoryHint: .isDirectory)
        let final = try FileNaming.moveWithoutOverwriting(origem, to: padrao, baseName: "Vídeo", fileExtension: "mp4",
                                                          createFolder: true)
        #expect(final.lastPathComponent == "Vídeo.mp4")
    }

    @Test("Defeito 9: com a pasta padrão, o pedido pode criar a pasta")
    func padraoCria() async throws {
        let pasta = PastaTemporaria()
        let destino = pasta.url.appending(path: "Filmes", directoryHint: .isDirectory)
        let (request, work) = try itemPronto(pasta.url, destination: destino, mayCreate: true)
        let result = try await Downloader(locator: semFerramentas(pasta.url), workDirectory: work).download(request) { _ in }
        #expect(FileManager.default.fileExists(atPath: result.fileURL.path))
    }

    @Test("Pedido gravado antes deste campo continua abrindo (e não cria pasta)")
    func pedidoAntigo() throws {
        let request = DownloadRequest(link: VideoLink(kind: .video(id: "aqz-KE-bpKQ")), choice: .video(.p720),
                                      destination: URL(fileURLWithPath: "/tmp"))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        json["createsDestination"] = nil
        let decoded = try JSONDecoder().decode(DownloadRequest.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.id == request.id)
        #expect(!decoded.mayCreateDestination)
    }

    @Test("Fila: tentar de novo noutra pasta troca o destino; tirar da lista um item com falha apaga os parciais")
    func filaOutraPasta() async throws {
        let motor = MotorFalso()
        let fila = DownloadQueue(engine: motor, maxConcurrent: 1)
        let pedido = pedidos(1)[0]
        await fila.enqueue([pedido])
        try await esperar("começar") { await motor.controle.iniciados.count == 1 }
        await motor.controle.falhar(pedido.id, .destinationMissing(path: "/tmp/sumiu"))
        await motor.controle.liberar(pedido.id)
        try await esperar("falhar") { if case .failed = await fila.estado(pedido.id) { true } else { false } }

        let outra = URL(fileURLWithPath: "/tmp/outra", isDirectory: true)
        await fila.resume(pedido.id, destination: outra)
        try await esperar("concluir") { if case .completed = await fila.estado(pedido.id) { true } else { false } }
        #expect(await fila.snapshot.first?.request.destination == outra)

        // Item com falha tirado da lista: os parciais vão junto.
        let segundo = pedidos(1)[0]
        await fila.enqueue([segundo])
        try await esperar("começar o segundo") { await motor.controle.iniciados.count == 3 }
        await motor.controle.falhar(segundo.id, .noInternet)
        await motor.controle.liberar(segundo.id)
        try await esperar("falhar o segundo") { if case .failed = await fila.estado(segundo.id) { true } else { false } }
        await fila.remove(segundo.id)
        try await esperar("descartar") { await motor.controle.descartados.contains(segundo.id) }
        // Pausar um item com falha (bloqueio do YouTube) deixa-o pausado, com os parciais.
        let terceiro = pedidos(1)[0]
        await fila.enqueue([terceiro])
        try await esperar("começar o terceiro") { await motor.controle.iniciados.count == 4 }
        await motor.controle.falhar(terceiro.id, .blockedBySite)
        await motor.controle.liberar(terceiro.id)
        try await esperar("falhar o terceiro") { if case .failed = await fila.estado(terceiro.id) { true } else { false } }
        await fila.pause(terceiro.id)
        // Pausado com o que já tinha baixado (30 de 100), não do zero.
        guard case .paused(let progresso?)? = await fila.estado(terceiro.id) else {
            Issue.record("o item com falha não ficou pausado com o progresso")
            return
        }
        #expect(progresso.downloadedBytes == 30)
        #expect(await !motor.controle.descartados.contains(terceiro.id))
    }
}
