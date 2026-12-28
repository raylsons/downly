import Foundation
import Testing
@testable import DownlyCore

@Suite("Erros tipados")
struct ErroTests {
    // Mensagens como o yt-dlp 2026.12.12 repassa (do YouTube, do Python e do ffmpeg).
    @Test("Cada mensagem vira o erro certo", arguments: [
        ("ERROR: [youtube] pR1vad0xxxx: Private video. Sign in if you've been granted access to this video. Use --cookies-from-browser or --cookies for the authentication.", DownlyError.privateVideo),
        ("ERROR: [youtube] abcdefghijk: Sign in to confirm your age. This video may be inappropriate for some users. Use --cookies-from-browser or --cookies for the authentication.", .ageRestricted),
        ("ERROR: [youtube] abcdefghijk: Join this channel to get access to members-only content like this video, and other exclusive perks.", .loginRequired),
        ("ERROR: [youtube] abcdefghijk: This video is available to this channel's members on level: Apoio (or any higher level). Join this channel to get access", .loginRequired),
        ("ERROR: [youtube] abcdefghijk: The uploader has not made this video available in your country. This video is available in US.", .regionBlocked),
        ("ERROR: [youtube] abcdefghijk: Video unavailable. This video is not available", .videoUnavailable),
        ("ERROR: [youtube] abcdefghijk: Video unavailable. This video has been removed by the uploader", .videoUnavailable),
        ("ERROR: [youtube] abcdefghijk: This live event will begin in 3 hours.", .liveNotSupported),
        ("ERROR: [youtube] abcdefghijk: Sign in to confirm you’re not a bot. Use --cookies-from-browser or --cookies for the authentication.", .blockedBySite),
        ("ERROR: [youtube] abcdefghijk: Unable to download API page: HTTP Error 429: Too Many Requests", .blockedBySite),
        ("ERROR: [youtube] abcdefghijk: Unable to download webpage: <urlopen error [Errno 8] nodename nor servname provided, or not known> (caused by TransportError('<urlopen error [Errno 8] nodename nor servname provided, or not known>'))", .noInternet),
        ("ERROR: unable to download video data: <urlopen error [Errno 51] Network is unreachable>", .noInternet),
        ("ERROR: unable to write data: [Errno 28] No space left on device", .noDiskSpace),
        ("ffmpeg: Error writing trailer of out.mp4: No space left on device", .noDiskSpace),
    ])
    func classifica(mensagem: String, esperado: DownlyError) {
        #expect(ErrorClassifier.classify(stderr: "WARNING: algo\n" + mensagem, exitCode: 1) == esperado)
    }

    @Test("YouTube mudou: sugere atualizar o yt-dlp e guarda o detalhe", arguments: [
        "ERROR: [youtube] abcdefghijk: Requested format is not available. Use --list-formats for a list of available formats",
        "ERROR: [youtube] abcdefghijk: n challenge solving failed: Some formats may be missing.",
        "ERROR: unable to download video data: HTTP Error 403: Forbidden",
        "ERROR: [youtube] abcdefghijk: Unable to extract yt initial data; please report this issue on https://github.com/yt-dlp/yt-dlp/issues",
    ])
    func youtubeMudou(mensagem: String) {
        let erro = ErrorClassifier.classify(stderr: mensagem, exitCode: 1)
        guard case .siteChanged(let detalhe) = erro else { Issue.record("veio \(erro)"); return }
        #expect(erro.suggestsUpdatingYtDlp)
        #expect(detalhe.contains("ERROR:"))
    }

    @Test("Amostra real: vídeo indisponível")
    func amostraReal() {
        #expect(ErrorClassifier.classify(stderr: Amostra.text("erro-indisponivel.txt"), exitCode: 1) == .videoUnavailable)
    }

    @Test("Desconhecido leva o detalhe técnico")
    func desconhecido() {
        let erro = ErrorClassifier.classify(stderr: "ERROR: algo inédito aconteceu", exitCode: 2)
        #expect(erro == .unknown(detail: "ERROR: algo inédito aconteceu (código 2)"))
        #expect(erro.technicalDetail?.contains("inédito") == true)
    }

    @Test("Textos para a interface em português")
    func textos() {
        #expect(DownlyError.privateVideo.title == "Este vídeo é privado")
        #expect(DownlyError.privateVideo.suggestion == "Quem publicou restringiu o acesso. Confira o link ou cole outro.")
        #expect(DownlyError.invalidLink.title == "O Downly não baixa deste endereço")
        #expect(DownlyError.siteChanged(detail: "x").suggestsUpdatingYtDlp)
    }

    @Test("Erros do sistema viram casos conhecidos")
    func embrulho() {
        #expect(DownlyError.wrap(CancellationError()) == .cancelled)
        #expect(DownlyError.wrap(URLError(.notConnectedToInternet)) == .noInternet)
        #expect(DownlyError.wrap(POSIXError(.ENOSPC)) == .noDiskSpace)
        #expect(DownlyError.wrap(DownlyError.privateVideo) == .privateVideo)
    }
}
