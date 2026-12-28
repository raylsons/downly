import AppKit
import Foundation
import Testing
@testable import Downly
@testable import DownlyCore

/// Relógio fingido que avança 30 s a cada leitura.
private final class SteppingClock: @unchecked Sendable {
    var current = Date(timeIntervalSince1970: 1_797_000_000)
    func next() -> Date {
        current += 30
        return current
    }
}

@Suite("Fase 5: espaço, anúncios, teclado e contraste")
@MainActor
struct FaseCincoTests {
    // MARK: - Espaço com downloads em andamento

    @Test("Não cabe no disco: desconta o que os downloads em andamento no mesmo disco ainda vão gravar")
    func spaceReservedByRunningDownloads() async throws {
        // Tudo no mesmo disco, menos o que está em /Volumes/Externo.
        let h = await Harness(freeSpace: 200_000_000, volumeOf: { url in
            url.path.hasPrefix("/Volumes/Externo") ? "externo" : "disco"
        })
        _ = try await h.openPreview()
        // 1080p tem 108 MB no núcleo falso: cabe em 200 MB livres.
        #expect(h.model.spaceWarning(for: video(h)) == nil)

        await h.core.setHolding(true)
        let first = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: first)?.isRunning ?? false })
        #expect(h.model.reservedBytes(onDiskOf: h.destination) == 108_000_000)

        // O segundo também tem 108 MB: sobram 92 MB depois do primeiro.
        _ = try await h.openPreview("bbbbbbbbbbb")
        let warning = try #require(h.model.spaceWarning(for: video(h)))
        #expect(warning.reserved == 108_000_000)
        #expect(warning.title == "Pode não caber no disco")
        #expect(warning.detail == "Precisa de 108 MB e o disco de Destino tem 200 MB livres, dos quais cerca de 108 MB vão para os downloads em andamento. Libere espaço ou escolha outra pasta.")

        // Para uma pasta em outro disco, o download em andamento não conta.
        #expect(h.model.reservedBytes(onDiskOf: URL(filePath: "/Volumes/Externo/Filmes")) == 0)

        // Pausado ainda conta; cancelado deixa de contar.
        h.model.pause(first)
        #expect(await eventually { h.state(of: first)?.isPaused ?? false })
        #expect(h.model.reservedBytes(onDiskOf: h.destination) > 0)
        h.model.cancel(first)
        #expect(await eventually { h.model.reservedBytes(onDiskOf: h.destination) == 0 })
        await h.core.setHolding(false)
    }

    private func video(_ h: Harness) -> VideoPreview {
        guard case .preview(let video) = h.model.screen else { fatalError("sem prévia") }
        return video
    }

    // MARK: - Anúncios do VoiceOver

    @Test("Anuncia a mudança de tela, a conclusão e o progresso só nos marcos")
    func announcements() async throws {
        let clock = SteppingClock()
        let h = await Harness(now: { clock.next() })
        _ = try await h.openPreview()
        #expect(h.spoken.texts.contains("Lendo o link"))
        #expect(h.spoken.texts.contains("Prévia: Vídeo de teste"))

        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isCompleted ?? false })
        #expect(h.spoken.texts.contains("Downloads"))
        #expect(h.spoken.texts.contains("Vídeo de teste: \(Wording.ready(.video))"))
        // Progresso: só 25, 50 e 75%, em ordem e sem repetir (nada de "10%, 20%…").
        let progress = h.spoken.texts.filter { $0.hasSuffix("%") }
        #expect(!progress.isEmpty)
        let percents = progress.compactMap { Int($0.split(separator: " ").last!.dropLast()) }
        #expect(percents.allSatisfy { Announcements.milestones.contains($0) })
        #expect(percents == percents.sorted() && Set(percents).count == percents.count)
    }

    @Test("Progresso: no máximo um anúncio a cada 20 s")
    func progressThrottled() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        let id = try #require(h.model.startDownload())
        #expect(await eventually { h.state(of: id)?.isCompleted ?? false })
        #expect(h.spoken.texts.filter { $0.hasSuffix("%") }.count <= 1)
    }

    @Test("Falha anunciada com a dica; playlist anunciada uma vez, quando termina")
    func failureAndGroup() async throws {
        let h = await Harness()
        _ = try await h.openPreview()
        await h.core.setHolding(true)
        let id = try #require(h.model.startDownload())
        await h.core.failNext(id, with: .noInternet)
        await h.core.setHolding(false)
        #expect(await eventually { if case .failed = h.state(of: id) { true } else { false } })
        #expect(h.spoken.texts.contains { $0.hasPrefix("Vídeo de teste não baixou.") })

        let playlist = try await h.openPlaylist(count: 3)
        let before = h.spoken.texts.count
        let ids = h.model.startPlaylistDownload()
        #expect(ids.count == 3)
        #expect(await eventually(timeout: .seconds(10)) { ids.allSatisfy { h.state(of: $0)?.isCompleted ?? false } })
        #expect(await eventually { h.spoken.texts.count > before + 1 })
        let after = h.spoken.texts.dropFirst(before)
        let finished = after.filter { $0.hasPrefix("\(playlist.title):") && !$0.hasSuffix("%") }
        #expect(finished == ["\(playlist.title): \(Wording.readyOf(3, total: 3, .video))"])
        // Item de playlist não é anunciado um por um.
        #expect(!after.contains { $0.hasSuffix(Wording.ready(.video)) && !$0.hasPrefix(playlist.title) })
    }

    @Test("Marco de progresso: só o maior atingido desde o último")
    func milestone() {
        #expect(Announcements.milestone(previous: 0, fraction: 0.1) == nil)
        #expect(Announcements.milestone(previous: 0, fraction: 0.26) == 25)
        #expect(Announcements.milestone(previous: 25, fraction: 0.3) == nil)
        #expect(Announcements.milestone(previous: 25, fraction: 0.8) == 75)
        #expect(Announcements.milestone(previous: 75, fraction: 1) == nil)
    }

    // MARK: - Teclado

    @Test("Setas no grupo de opções: pulam as indisponíveis e param nas pontas")
    func radioNavigation() {
        // Qualidades: 2 colunas, a 3ª indisponível.
        let enabled: (Int) -> Bool = { $0 != 2 }
        #expect(RadioNavigation.next(from: 0, count: 6, columns: 2, enabled: enabled, direction: .right) == 1)
        #expect(RadioNavigation.next(from: 1, count: 6, columns: 2, enabled: enabled, direction: .right) == 3)
        #expect(RadioNavigation.next(from: 0, count: 6, columns: 2, enabled: enabled, direction: .down) == 4)
        #expect(RadioNavigation.next(from: 3, count: 6, columns: 2, enabled: enabled, direction: .up) == 1)
        #expect(RadioNavigation.next(from: 0, count: 6, columns: 2, enabled: enabled, direction: .left) == nil)
        #expect(RadioNavigation.next(from: 5, count: 6, columns: 2, enabled: enabled, direction: .right) == nil)
        #expect(RadioNavigation.next(from: 3, count: 6, columns: 2, enabled: enabled, direction: .home) == 0)
        #expect(RadioNavigation.next(from: 3, count: 6, columns: 2, enabled: enabled, direction: .end) == 5)
        #expect(RadioNavigation.next(from: nil, count: 6, columns: 2, enabled: enabled, direction: .right) == 0)
        #expect(RadioNavigation.next(from: 0, count: 0, columns: 2, direction: .right) == nil)
        #expect(RadioNavigation.direction(.leftArrow) == .left)
        #expect(RadioNavigation.direction(.space) == nil)
    }

    @Test("Anel de foco só depois de uma tecla; clique esconde; atalho com ⌘ não mexe")
    func keyboardFocus() throws {
        let focus = KeyboardFocus()
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: 0, context: nil, characters: characters,
                                          charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 48))
        }
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(!focus.showsRing)
        focus.observe(try key("\t"))
        #expect(focus.showsRing)
        focus.observe(click)
        #expect(!focus.showsRing)
        focus.observe(try key("v", .command))
        #expect(!focus.showsRing)
    }

    @Test("Colar no campo vazio lê o link na hora; digitar não")
    func pastedLink() {
        #expect(LinkInput.looksPasted("https://youtu.be/aqz-KE-bpKQ"))
        #expect(!LinkInput.looksPasted("h"))
        #expect(!LinkInput.looksPasted("https://vimeo.com/1"))
        #expect(!LinkInput.looksPasted("olá"))
    }

    // MARK: - Contraste e movimento

    /// Contraste WCAG entre duas cores sRGB.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            func channel(_ shift: UInt32) -> Double {
                let c = Double((hex >> shift) & 0xFF) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// Fundos onde há texto e contornos.
    static let backgrounds: [ColorToken] = [.window, .bar, .field, .accentSoft]

    @Test("Texto: 4,5:1 nos dois modos e com Aumentar contraste")
    func textContrast() {
        let modes: [(String, (ColorToken) -> UInt32)] = [
            ("claro", \.lightHex), ("escuro", \.darkHex),
            ("claro, contraste", \.highContrastLightHex), ("escuro, contraste", \.highContrastDarkHex),
        ]
        for (mode, hex) in modes {
            for text in [ColorToken.ink, .secondaryInk, .error] {
                for background in Self.backgrounds {
                    let ratio = Self.contrast(hex(text), hex(background))
                    #expect(ratio >= 4.5, "\(text) sobre \(background) (\(mode)): \(ratio)")
                }
            }
            // Texto do botão principal sobre o coral e "pronto" sobre a janela.
            #expect(Self.contrast(hex(.onAccent), hex(.accent)) >= 4.5, "\(mode)")
            #expect(Self.contrast(hex(.done), hex(.window)) >= 4.5, "\(mode)")
            // Anel de foco, opção marcada e caixa marcada: 3:1.
            for background in Self.backgrounds {
                let ratio = Self.contrast(hex(.accentStroke), hex(background))
                #expect(ratio >= 3, "anel sobre \(background) (\(mode)): \(ratio)")
            }
            // Com Aumentar contraste, divisórias e borda tracejada também chegam a 3:1.
            if mode.contains("contraste") {
                for line in [ColorToken.separator, .dashedBorder] {
                    #expect(Self.contrast(hex(line), hex(.window)) >= 3, "\(line) (\(mode))")
                }
            }
        }
    }

    @Test("Transições entre 150 e 250 ms")
    func motion() {
        #expect(Motion.durations.allSatisfy { (0.15...0.25).contains($0) })
    }
}
