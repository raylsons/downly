import Foundation
import Synchronization
import Testing
@testable import DownlyCore

@Suite("Progresso em formato próprio")
struct ProgressoTests {
    let planejado: [(formatID: String, expected: Int64?)] = [("137", 52_740_343), ("140", 2_365_262)]

    @Test("Lê as linhas DOWNLY-* e ignora o resto")
    func linhas() {
        #expect(YtDlpLine.parse("DOWNLY-DL|downloading|1024|52740343|NA|NA|NA|137|avc1.640028")
            == .download(DownloadSample(status: "downloading", downloaded: 1024, total: 52_740_343,
                                        totalEstimate: nil, speed: nil, eta: nil, formatID: "137")))
        #expect(YtDlpLine.parse("DOWNLY-PP|started|Merger") == .postprocess(status: "started", name: "Merger"))
        #expect(YtDlpLine.parse("DOWNLY-FILE|/tmp/x|y/midia.mp4") == .file("/tmp/x|y/midia.mp4"))
        #expect(YtDlpLine.parse("[download]  12.3% of 50MiB") == .other("[download]  12.3% of 50MiB"))
        #expect(YtDlpLine.parse("DOWNLY-DL|quebrado") == .other("DOWNLY-DL|quebrado"))
    }

    @Test("Vídeo + áudio somados: a porcentagem nunca volta atrás")
    func somaSemVoltar() throws {
        var agg = ProgressAggregator(planned: planejado)
        var anterior = -1.0
        var bytesAnteriores: Int64 = -1
        let linhas = (Amostra.text("progresso-interrompido.txt") + Amostra.text("progresso-retomado.txt"))
            .split(separator: "\n").map(String.init)
        var ultimo: ProgressAggregator.Snapshot?
        for linha in linhas {
            guard case .download(let s) = YtDlpLine.parse(linha) else { continue }
            let snap = agg.apply(s)
            #expect(snap.fraction >= anterior)
            #expect(snap.downloaded >= bytesAnteriores)
            anterior = snap.fraction
            bytesAnteriores = snap.downloaded
            ultimo = snap
        }
        let fim = try #require(ultimo)
        #expect(fim.fraction == 1)
        #expect(fim.downloaded == Int64(55_105_605))
        #expect(fim.total == Int64(55_105_605))
    }

    @Test("Quando o vídeo termina e o áudio começa, a fração continua de onde estava")
    func transicaoVideoAudio() {
        var agg = ProgressAggregator(planned: planejado)
        let fimVideo = agg.apply(.init(status: "finished", downloaded: 52_740_343, total: 52_740_343, formatID: "137"))
        let inicioAudio = agg.apply(.init(status: "downloading", downloaded: 1024, total: 2_365_262, formatID: "140"))
        #expect(inicioAudio.fraction > fimVideo.fraction)
        #expect(fimVideo.fraction < 1)
        #expect(abs(fimVideo.fraction - 52_740_343.0 / 55_105_605.0) < 0.0001)
    }

    @Test("Retomada parte do tamanho do arquivo parcial")
    func retomada() throws {
        var agg = ProgressAggregator(planned: planejado)
        let primeira = try #require(Amostra.text("progresso-retomado.txt").split(separator: "\n").first)
        guard case .download(let s) = YtDlpLine.parse(String(primeira)) else { Issue.record("linha inesperada"); return }
        let snap = agg.apply(s)
        #expect(snap.downloaded == 21_001_273)
        #expect(snap.fraction > 0.38)
    }

    @Test("Pós-processamento do yt-dlp chega pelo stderr")
    func posProcessamento() {
        let fases = Amostra.text("progresso-retomado-stderr.txt").split(separator: "\n").compactMap { linha -> String? in
            if case .postprocess(let status, let nome) = YtDlpLine.parse(String(linha)), status == "started" { return nome }
            return nil
        }
        #expect(fases == ["Merger", "MoveFiles"])
    }

    @Test("Relatório: fases em ordem e fração geral monotônica")
    func relatorio() {
        let recebidos = Mutex<[DownloadProgress]>([])
        let r = ProgressReporter(weights: .video(converting: true), willConvert: true) { p in
            recebidos.withLock { $0.append(p) }
        }
        r.phase(.preparing)
        var agg = ProgressAggregator(planned: planejado)
        r.download(agg.apply(.init(status: "downloading", downloaded: 30_000_000, total: 52_740_343, formatID: "137")))
        r.download(agg.apply(.init(status: "finished", downloaded: 52_740_343, total: 52_740_343, formatID: "137")))
        r.download(agg.apply(.init(status: "finished", downloaded: 2_365_262, total: 2_365_262, formatID: "140")))
        r.phase(.merging)
        r.phase(.converting, within: 0.5, secondsRemaining: 10)
        r.phase(.converting, within: 0.2) // atrasado: não pode puxar para trás
        r.finished()
        let lista = recebidos.withLock { $0 }
        #expect(lista.map(\.phase) == [.preparing, .downloading, .downloading, .downloading, .merging, .converting, .converting, .finishing])
        for (a, b) in zip(lista, lista.dropFirst()) { #expect(b.fraction >= a.fraction) }
        #expect(lista.last?.fraction == 1)
        let todosConvertem = lista.allSatisfy(\.willConvert)
        #expect(todosConvertem)
        #expect(lista[3].downloadedBytes == 55_105_605)
        #expect(lista[3].fraction == 0.6)
    }
}

extension DownloadSample {
    init(status: String, downloaded: Int64?, total: Int64?, formatID: String) {
        self.init(status: status, downloaded: downloaded, total: total, totalEstimate: nil, speed: 4_000_000, eta: nil, formatID: formatID)
    }
}
