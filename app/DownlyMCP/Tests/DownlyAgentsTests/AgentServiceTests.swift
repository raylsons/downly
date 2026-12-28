import Foundation
import Testing
@testable import DownlyAgents

@MainActor
@Suite("Funções dos agentes")
struct AgentServiceTests {
    let host = FakeHost()

    func service(freeSpace: @escaping (URL) -> Int64? = { _ in nil }, home: URL = URL(fileURLWithPath: "/Users/teste")) -> AgentService {
        AgentService(host: host, freeSpace: freeSpace, home: home, pollInterval: .milliseconds(20))
    }

    func call(_ service: AgentService, _ tool: String, _ arguments: [String: Any]) async -> (ok: Bool, result: [String: Any], error: String?) {
        let request = try! JSONSerialization.data(withJSONObject: ["tool": tool, "arguments": arguments])
        let reply = try! JSONSerialization.jsonObject(with: await service.handle(request)) as! [String: Any]
        return (reply["ok"] as? Bool == true, reply["result"] as? [String: Any] ?? [:], reply["error"] as? String)
    }

    init() {
        host.previews[Samples.videoLink] = .video(Samples.video)
        host.previews[Samples.playlistLink] = .playlist(Samples.playlist)
    }

    // MARK: - ler_link

    @Test func lerLinkDeVideo() async {
        let answer = await call(service(), "ler_link", ["link": Samples.videoLink])
        #expect(answer.ok)
        let r = answer.result
        #expect(r["tipo"] as? String == "video")
        #expect(r["titulo"] as? String == "Pôr do sol em Chapada")
        #expect(r["duracao"] as? String == "3:45")
        #expect(r["qualidade_padrao"] as? String == "1080p")
        #expect(r["formato_padrao"] as? String == "m4a")
        let qualities = r["qualidades"] as! [[String: Any]]
        #expect(qualities.map { $0["qualidade"] as? String } == ["4K", "1080p", "720p"])
        #expect(qualities[0]["converte_para_hevc"] as? Bool == true)
        #expect(qualities[1]["converte_para_hevc"] == nil)
        let size = qualities[1]["tamanho"] as! [String: Any]
        #expect(size["texto"] as? String == "120 MB")
        #expect((qualities[0]["tamanho"] as! [String: Any])["texto"] as? String == "≈ 900 MB")
        #expect((r["musica_sugerida"] as! [String: Any])["artista"] as? String == "Banda Teste")
        #expect((r["pastas_padrao"] as! [String: String])["musica"] == "/Users/teste/Music")
    }

    @Test func lerLinkDePlaylist() async {
        let r = await call(service(), "ler_link", ["link": Samples.playlistLink]).result
        #expect(r["tipo"] as? String == "playlist")
        #expect(r["baixaveis"] as? Int == 2)
        let items = r["itens"] as! [[String: Any]]
        #expect(items.map { $0["posicao"] as? Int } == [1, 2, 3])
        #expect(items[1]["disponivel"] as? Bool == false)
        #expect(items[1]["motivo"] as? String == "vídeo privado")
    }

    @Test func erroDoLinkVemComAFraseDoApp() async {
        host.previewError = AgentFailure("Este vídeo é privado. Quem publicou restringiu o acesso.")
        let answer = await call(service(), "ler_link", ["link": Samples.videoLink])
        #expect(!answer.ok)
        #expect(answer.error == "Este vídeo é privado. Quem publicou restringiu o acesso.")
    }

    @Test func linkSemHttpsERecusado() async {
        let answer = await call(service(), "ler_link", ["link": "youtube.com/watch?v=abc"])
        #expect(!answer.ok)
        #expect(answer.error?.contains("https://") == true)
        #expect(await call(service(), "ler_link", [:]).error == "Mande o link.")
        #expect(await call(service(), "nada", [:]).error == "Função desconhecida: nada.")
    }

    @Test func pedidoEstragado() async {
        let reply = try! JSONSerialization.jsonObject(with: await service().handle(Data("{".utf8))) as! [String: Any]
        #expect(reply["ok"] as? Bool == false)
    }

    // MARK: - baixar vídeo e música

    @Test func baixarVideoComOsAjustes() async {
        let answer = await call(service(), "baixar", ["link": Samples.videoLink])
        #expect(answer.ok)
        let order = host.enqueued.first!
        #expect(host.enqueued.count == 1)
        #expect(order.choice == .video(level: 1080))
        #expect(order.label == "1080p")
        #expect(order.folder.path == "/Users/teste/Movies")
        #expect(order.expectedSize == Samples.size(120))
        #expect(order.group == nil)
        #expect(answer.result["download_ids"] as? [String] == [order.id.uuidString])
        #expect(answer.result["pasta"] as? String == "/Users/teste/Movies")
        #expect(answer.result["avisos"] == nil)
    }

    @Test func qualidadeQueOVideoNaoTemVaiNaMaiorAbaixo() async {
        let answer = await call(service(), "baixar", ["link": Samples.videoLink, "qualidade": "1440p"])
        #expect(host.enqueued.first?.choice == .video(level: 1080))
        let notes = answer.result["avisos"] as? [String] ?? []
        #expect(notes.first?.contains("não tem 1440p; vai em 1080p") == true)
    }

    @Test func quatroKAvisaDaConversao() async {
        let answer = await call(service(), "baixar", ["link": Samples.videoLink, "qualidade": "4k"])
        #expect(host.enqueued.first?.choice == .video(level: 2160))
        #expect(host.enqueued.first?.willConvert == true)
        #expect((answer.result["avisos"] as? [String])?.first?.contains("HEVC") == true)
        _ = await call(service(), "baixar", ["link": Samples.videoLink, "qualidade": "melhor"])
        #expect(host.enqueued.last?.choice == .video(level: 2160))
        _ = await call(service(), "baixar", ["link": Samples.videoLink, "qualidade": 720])
        #expect(host.enqueued.last?.choice == .video(level: 720))
    }

    @Test func qualidadeIncompreensivel() async {
        let answer = await call(service(), "baixar", ["link": Samples.videoLink, "qualidade": "super"])
        #expect(!answer.ok)
        #expect(host.enqueued.isEmpty)
    }

    @Test func baixarMusicaComDadosEditados() async {
        let answer = await call(service(), "baixar", [
            "link": Samples.videoLink, "tipo": "música", "formato": "MP3", "titulo": "  Pôr do sol (ao vivo) ", "album": "Turnê",
        ])
        #expect(answer.ok)
        let order = host.enqueued.first!
        #expect(order.kind == .music)
        #expect(order.choice == .music(format: "mp3", tags: AgentTags(title: "Pôr do sol (ao vivo)", artist: "Banda Teste", album: "Turnê")))
        #expect(order.title == "Pôr do sol (ao vivo)")
        #expect(order.folder.path == "/Users/teste/Music")
        #expect(order.willConvert)
        #expect((answer.result["itens"] as? [[String: Any]])?.first?["formato"] as? String == "MP3")
    }

    @Test func musicaComTituloVazioVoltaParaOSugerido() async {
        _ = await call(service(), "baixar", ["link": Samples.videoLink, "tipo": "musica", "titulo": "   "])
        #expect(host.enqueued.first?.choice == .music(format: "m4a", tags: AgentTags(title: "Pôr do sol", artist: "Banda Teste")))
        #expect(host.enqueued.first?.willConvert == false)
    }

    @Test func formatoInvalido() async {
        let answer = await call(service(), "baixar", ["link": Samples.videoLink, "tipo": "musica", "formato": "flac"])
        #expect(answer.error?.contains("m4a, mp3 ou wav") == true)
    }

    @Test func itensNumLinkDeVideo() async {
        let answer = await call(service(), "baixar", ["link": Samples.videoLink, "todos": true])
        #expect(!answer.ok)
        #expect(host.enqueued.isEmpty)
    }

    // MARK: - baixar playlist

    @Test func playlistPedeQuaisItens() async {
        let answer = await call(service(), "baixar", ["link": Samples.playlistLink])
        #expect(answer.error?.contains("todos: true") == true)
    }

    @Test func playlistPorPosicaoEId() async {
        let answer = await call(service(), "baixar", ["link": Samples.playlistLink, "itens": [1, "ccccccccccc", "1"], "qualidade": "720p"])
        #expect(answer.ok)
        #expect(host.enqueued.map(\.videoID) == ["aaaaaaaaaaa", "ccccccccccc"])
        #expect(Set(host.enqueued.map(\.group)).count == 1)
        #expect(host.enqueued.first?.group?.title == "Viagem")
        #expect(host.enqueued.allSatisfy { $0.choice == .video(level: 720) })
        // Um sem duração: sem total, para não mostrar um total menor que o real.
        #expect(host.enqueued.first?.expectedSize?.isEstimate == true)
        #expect(answer.result["tamanho_previsto"] == nil)
    }

    @Test func playlistComItemPrivadoEInexistente() async {
        let privado = await call(service(), "baixar", ["link": Samples.playlistLink, "itens": [1, 2]])
        #expect(host.enqueued.count == 1)
        #expect((privado.result["avisos"] as? [String])?.contains { $0.contains("[Private video]") } == true)
        let inexistente = await call(service(), "baixar", ["link": Samples.playlistLink, "itens": [9]])
        #expect(inexistente.error?.contains("Não achei na playlist: 9") == true)
        let soPrivado = await call(service(), "baixar", ["link": Samples.playlistLink, "itens": ["bbbbbbbbbbb"]])
        #expect(soPrivado.error == "Nenhum dos itens escolhidos pode ser baixado.")
    }

    @Test func playlistInteiraDeMusica() async {
        let answer = await call(service(), "baixar", ["link": Samples.playlistLink, "todos": true, "tipo": "musica", "formato": "wav"])
        #expect(answer.ok)
        #expect(host.enqueued.count == 2)
        #expect(host.enqueued.allSatisfy { $0.choice == .music(format: "wav", tags: nil) })
        #expect(host.enqueued.map(\.title) == ["Um (música)", "Três"])
        #expect((answer.result["avisos"] as? [String])?.first?.contains("1 item ficou de fora") == true)
    }

    // MARK: - pasta e espaço

    @Test func pastaEscolhidaPeloAgente() async throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let cliente = try home.folder("Documents/Clientes/Amí")
        let s = service(home: home.url)
        let ok = await call(s, "baixar", ["link": Samples.videoLink, "pasta": cliente.path])
        #expect(ok.ok)
        #expect(host.enqueued.first?.folder.path == cliente.path)
        let til = await call(s, "baixar", ["link": Samples.videoLink, "pasta": "~/Documents/Clientes/Amí/"])
        #expect(til.ok)
        #expect(host.enqueued.last?.folder.path == cliente.path)
        let faltando = await call(s, "baixar", ["link": Samples.videoLink, "pasta": cliente.path + "/Nova"])
        #expect(faltando.error?.contains("não existe") == true)
        #expect(host.enqueued.count == 2)
    }

    @Test func faltaEspaco() async {
        let s = service(freeSpace: { _ in 50_000_000 })
        let answer = await call(s, "baixar", ["link": Samples.videoLink])
        #expect(answer.error?.contains("Pode não caber") == true)
        #expect(host.enqueued.isEmpty)
        // 720p (60 MB) também não cabe; música M4A (4 MB) cabe.
        #expect(await call(s, "baixar", ["link": Samples.videoLink, "tipo": "musica"]).ok)
    }

    // MARK: - ver_downloads e controles

    @Test func acompanharAteFicarPronto() async {
        let s = service()
        let id = UUID(uuidString: (await call(s, "baixar", ["link": Samples.videoLink])).result["download_ids"].flatMap { ($0 as? [String])?.first } ?? "")!
        host.set([id], .running(AgentProgress(phase: .downloading, fraction: 0.4, downloadedBytes: 48_000_000,
                                              totalBytes: 120_000_000, bytesPerSecond: 2_300_000, secondsRemaining: 80)))
        let running = await call(s, "ver_downloads", ["download_ids": [id.uuidString]]).result
        let item = (running["downloads"] as! [[String: Any]])[0]
        #expect(item["estado"] as? String == "baixando")
        #expect(item["porcentagem"] as? Int == 40)
        #expect(item["velocidade"] as? String == "2,3 MB/s")
        #expect(item["faltam"] as? String == "1 min 20 s")
        #expect(running["terminou"] as? Bool == false)

        let host = host
        _ = Task {
            try await Task.sleep(for: .milliseconds(100))
            host.set([id], .completed(AgentResult(fileURL: URL(fileURLWithPath: "/Users/teste/Movies/Pôr do sol.mp4"),
                                                  byteCount: 118_000_000, label: "1080p")))
        }
        let done = await call(s, "ver_downloads", ["download_ids": [id.uuidString], "esperar_segundos": 5]).result
        let ready = (done["downloads"] as! [[String: Any]])[0]
        #expect(done["terminou"] as? Bool == true)
        #expect(ready["estado"] as? String == "pronto")
        #expect(ready["arquivo"] as? String == "/Users/teste/Movies/Pôr do sol.mp4")
        #expect(done["resumo"] as? String == "1 pronto")
    }

    @Test func esperaTemLimite() async {
        let s = service()
        _ = await call(s, "baixar", ["link": Samples.videoLink])
        let start = ContinuousClock.now
        let answer = await call(s, "ver_downloads", ["esperar_segundos": 0.2]).result
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(answer["terminou"] as? Bool == false)
        #expect(answer["proximo_passo"] != nil)
    }

    @Test func idDesconhecido() async {
        let answer = await call(service(), "ver_downloads", ["download_ids": [UUID().uuidString]]).result
        #expect((answer["downloads"] as! [[String: Any]])[0]["estado"] as? String == "nao_encontrado")
        let invalid = await call(service(), "ver_downloads", ["download_ids": ["abc"]])
        #expect(invalid.error?.contains("download_id inválido") == true)
    }

    @Test func pausarContinuarCancelar() async {
        let s = service()
        let ids = (await call(s, "baixar", ["link": Samples.playlistLink, "todos": true])).result["download_ids"] as! [String]
        let first = UUID(uuidString: ids[0])!, second = UUID(uuidString: ids[1])!
        host.set([second], .completed(AgentResult(fileURL: URL(fileURLWithPath: "/tmp/x.mp4"), byteCount: 1, label: "1080p")))

        let paused = await call(s, "pausar", ["download_ids": ids]).result
        #expect(host.paused == [first])
        #expect((paused["ignorados"] as? [[String: Any]])?.first?["download_id"] as? String == ids[1])
        #expect((paused["downloads"] as? [[String: Any]])?.first?["estado"] as? String == "pausado")

        host.set([first], .failed(AgentProblem(title: "Sem conexão com a internet", suggestion: "Confira a conexão.")))
        let failed = await call(s, "ver_downloads", ["download_ids": [ids[0]]]).result
        let error = (failed["downloads"] as! [[String: Any]])[0]["erro"] as? [String: String]
        #expect(error?["o_que_fazer"] == "Confira a conexão.")
        _ = await call(s, "continuar", ["download_ids": [ids[0]]])
        #expect(host.resumed == [first])

        let cancel = await call(s, "cancelar", ["download_ids": ids]).result
        #expect(host.cancelled == [first])
        #expect((cancel["ignorados"] as? [[String: Any]])?.first?["motivo"] as? String == "já está pronto; o arquivo não é apagado por aqui")
        let after = await call(s, "ver_downloads", ["download_ids": [ids[0]]]).result
        #expect((after["downloads"] as! [[String: Any]])[0]["estado"] as? String == "cancelado")
    }

    @Test func prontoQueSaiuDaListaContinuaPronto() async {
        let s = service()
        let id = UUID(uuidString: ((await call(s, "baixar", ["link": Samples.videoLink])).result["download_ids"] as! [String])[0])!
        host.set([id], .completed(AgentResult(fileURL: URL(fileURLWithPath: "/tmp/a.mp4"), byteCount: 10, label: "1080p")))
        _ = await call(s, "ver_downloads", [:])
        host.items.removeAll()  // "Baixar outro" na janela
        let answer = await call(s, "ver_downloads", ["download_ids": [id.uuidString]]).result
        #expect((answer["downloads"] as! [[String: Any]])[0]["arquivo"] as? String == "/tmp/a.mp4")
    }

    // MARK: - ver_baixados

    @Test func baixados() async throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let existing = home.url.appending(path: "musica.m4a")
        try Data("x".utf8).write(to: existing)
        host.records = [
            AgentRecord(id: UUID(), kind: .music, title: "Canção do Mar", channel: "Dulce", byteCount: 4_000_000,
                        filePath: existing.path, completedAt: Date(timeIntervalSince1970: 1_000), label: "M4A", artist: "Dulce Pontes"),
            AgentRecord(id: UUID(), kind: .video, title: "Aula de violão", byteCount: 300_000_000,
                        filePath: "/nao/existe.mp4", completedAt: Date(timeIntervalSince1970: 2_000), label: "1080p",
                        sourceURL: "https://www.youtube.com/watch?v=xyz"),
        ]
        let all = await call(service(), "ver_baixados", [:]).result
        let items = all["itens"] as! [[String: Any]]
        #expect(items.map { $0["titulo"] as? String } == ["Aula de violão", "Canção do Mar"])
        #expect(items[0]["arquivo_existe"] as? Bool == false)
        #expect(items[1]["arquivo_existe"] as? Bool == true)
        #expect(items[1]["formato"] as? String == "M4A")
        #expect(items[0]["qualidade"] as? String == "1080p")

        let search = await call(service(), "ver_baixados", ["busca": "cancao DULCE"]).result
        #expect((search["itens"] as! [[String: Any]]).count == 1)
        let videos = await call(service(), "ver_baixados", ["tipo": "video"]).result
        #expect(videos["total"] as? Int == 1)
        let one = await call(service(), "ver_baixados", ["limite": 1]).result
        #expect((one["itens"] as! [[String: Any]]).count == 1)
        #expect(one["observacao"] != nil)
    }
}
