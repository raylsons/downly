import DownlyCore
import Foundation
import Testing
@testable import Downly

@Suite("Textos com números")
struct FormattingTests {
    static let remainingCases: [(Double, String)] = [
        (0.2, "falta 1 segundo"),
        (1.0, "falta 1 segundo"),
        (1.4, "faltam 2 segundos"),
        (16.0, "faltam 16 segundos"),
        (59.0, "faltam 59 segundos"),
        (60.0, "falta 1 minuto"),
        (89.0, "falta 1 minuto"),
        (95.0, "faltam 2 minutos"),
        (2700.0, "faltam 45 minutos"),
        (3599.0, "falta 1 hora"),
        (3600.0, "falta 1 hora"),
        (3660.0, "faltam 1 hora e 1 minuto"),
        (7200.0, "faltam 2 horas"),
        (7500.0, "faltam 2 horas e 5 minutos"),
    ]

    @Test("Tempo restante no singular e no plural", arguments: remainingCases)
    func timeRemaining(_ seconds: Double, _ expected: String) {
        #expect(Formatting.timeRemaining(seconds) == expected)
    }

    @Test("Sem tempo conhecido, nada")
    func noTime() {
        #expect(Formatting.timeRemaining(nil) == nil)
        #expect(Formatting.timeRemaining(.infinity) == nil)
        #expect(Formatting.timeRemaining(-1) == nil)
    }

    @Test("Tamanho baixado na unidade do total")
    func progressBytes() {
        #expect(Formatting.progressBytes(downloaded: 243_000_000, total: 379_000_000, totalIsEstimate: false) == "243 de 379 MB")
        #expect(Formatting.progressBytes(downloaded: 5_270_000, total: 52_740_000, totalIsEstimate: false) == "5,3 de 52,7 MB")
        #expect(Formatting.progressBytes(downloaded: 800_000_000, total: 1_700_000_000, totalIsEstimate: true) == "0,8 de ≈ 1,7 GB")
        #expect(Formatting.progressBytes(downloaded: 12_000_000, total: nil, totalIsEstimate: false) == "12 MB")
    }

    /// A regra única dos tamanhos, com os números das imagens 3, 4, 6 e 8.
    static let sizeCases: [(Int64, String)] = [
        (0, "0 bytes"),
        (512, "512 bytes"),
        (512_000, "512 KB"),
        (4_000_000, "4,0 MB"),          // imagens 3, 4 e 6
        (3_500_000, "3,5 MB"),
        (8_100_000, "8,1 MB"),          // imagem 3
        (9_960_000, "10 MB"),           // arredonda para a faixa de cima
        (17_600_000, "17,6 MB"),        // imagem 4
        (44_500_000, "44,5 MB"),        // imagem 3
        (23_000_000, "23 MB"),          // total das imagens 4 e 6
        (52_740_000, "52,7 MB"),
        (99_960_000, "100 MB"),
        (190_000_000, "190 MB"),        // imagem 8
        (379_000_000, "379 MB"),        // imagens 6, 8 e 9
        (632_000_000, "632 MB"),        // imagem 6
        (999_600_000, "1,0 GB"),        // não vira "1000 MB"
        (1_011_000_000, "1,01 GB"),     // imagem 6
        (1_700_000_000, "1,7 GB"),      // imagem 8
        (1_730_000_000, "1,73 GB"),
        (12_400_000_000, "12,4 GB"),
        (150_000_000_000, "150 GB"),
        (2_500_000_000_000, "2,5 TB"),
    ]

    @Test("Tamanho: uma regra para opções, linhas, totais e progresso", arguments: sizeCases)
    func sizeRule(_ bytes: Int64, _ expected: String) {
        #expect(Formatting.bytes(bytes) == expected)
    }

    @Test("Tamanhos e estimativas")
    func sizes() {
        #expect(Formatting.size(SizeEstimate(bytes: 379_000_000, isEstimate: false)) == "379 MB")
        #expect(Formatting.size(SizeEstimate(bytes: 4_000_000, isEstimate: true)) == "≈ 4,0 MB")
        #expect(Formatting.size(SizeEstimate(bytes: 1_700_000_000, isEstimate: true)) == "≈ 1,7 GB")
        #expect(Formatting.spokenSize(SizeEstimate(bytes: 1_700_000_000, isEstimate: true)) == "cerca de 1,7 GB")
    }

    @Test("Duração")
    func duration() {
        #expect(Formatting.duration(758) == "12:38")
        #expect(Formatting.duration(59.6) == "1:00")
        #expect(Formatting.duration(3723) == "1:02:03")
    }

    @Test("Data de publicação em português")
    func published() {
        let now = Date(timeIntervalSince1970: 1_797_000_000) // dezembro de 2026
        var components = DateComponents(year: 2026, month: 12, day: 4, hour: 12)
        components.timeZone = TimeZone(identifier: "UTC")
        let thisYear = Calendar(identifier: .gregorian).date(from: components)!
        #expect(Formatting.published(thisYear, now: now) == "publicado em 4 de dezembro")
        components.year = 2013
        components.month = 11
        components.day = 22
        let old = Calendar(identifier: .gregorian).date(from: components)!
        #expect(Formatting.published(old, now: now) == "publicado em 22 de novembro de 2013")
    }

    @Test("Porcentagem nunca arredonda para cima")
    func percent() {
        #expect(Formatting.percent(0.649) == "64%")
        #expect(Formatting.percent(1) == "100%")
        #expect(Formatting.percent(-0.1) == "0%")
    }
}
