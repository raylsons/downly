import Foundation

/// Traduz as mensagens do yt-dlp e do ffmpeg em `DownlyError`.
///
/// As frases vêm do próprio YouTube (repassadas pelo yt-dlp 2026.12.12) e do Python/ffmpeg.
/// A ordem importa: "Private video. Sign in if…" é privado, não "pede login".
enum ErrorClassifier {
    static func classify(stderr: String, exitCode: Int32, site: VideoSite = .youtube) -> DownlyError {
        let errorLines = stderr
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { $0.hasPrefix("ERROR:") || $0.contains("Error") || $0.contains("error") }
        let relevant = errorLines.isEmpty ? stderr : errorLines.joined(separator: "\n")
        let text = relevant.lowercased()
        let detail = summary(errorLines.last(where: { $0.hasPrefix("ERROR:") }) ?? errorLines.last ?? stderr, exitCode: exitCode)

        func has(_ needles: String...) -> Bool { needles.contains { text.contains($0) } }

        if has("no space left on device", "[errno 28]", "disk full", "not enough space") {
            return .noDiskSpace
        }
        if has("nodename nor servname", "failed to resolve", "name or service not known",
               "temporary failure in name resolution", "could not resolve host", "network is unreachable",
               "[errno 8]", "[errno 50]", "[errno 51]", "[errno 60]", "[errno 61]", "[errno 65]",
               "no route to host", "network is down", "internet connection appears to be offline",
               "connection reset by peer", "remote end closed connection", "read timed out", "timed out",
               "ssl: unexpected_eof", "connection aborted") {
            return .noInternet
        }
        if has("matches no streams") {
            return .noAudio
        }
        if site != .youtube, let error = postError(text) { return error }
        if has("private video", "this video is private", "video is private") {
            return .privateVideo
        }
        if has("confirm your age", "age-restricted", "age restricted", "inappropriate for some users",
               "age_verification_required", "age_check_required") {
            return .ageRestricted
        }
        if has("not a bot", "captcha", "http error 429", "too many requests", "rate-limited",
               "rate limited", "try again later") {
            return .blockedBySite
        }
        if has("not available in your country", "not made this video available in your country",
               "geo restriction", "geo-restricted", "not available from your location") {
            return .regionBlocked
        }
        if has("this live event will begin", "premieres in", "live event will begin",
               "is_upcoming", "begin in a few moments", "live stream recording is not available",
               "this live stream is offline") {
            return .liveNotSupported
        }
        if has("members-only", "join this channel", "available to this channel's members",
               "members on level", "requires payment", "purchase", "youtube premium", "music premium",
               "please sign in", "sign in to", "login required", "use --cookies") {
            return .loginRequired
        }
        if has("video unavailable", "this video is unavailable", "has been removed",
               "no longer available", "account associated with this video has been terminated",
               "does not exist", "http error 404", "this video is not available",
               "content isn't available", "incomplete youtube id", "this playlist does not exist",
               "the playlist does not exist") {
            return .videoUnavailable
        }
        if has("unable to extract", "signature", "nsig", "n challenge", "challenge solving",
               "requested format is not available", "only images are available",
               "http error 403", "unsupported url", "please report this issue",
               "jsondecodeerror", "unable to download api page", "failed to extract",
               "no video formats found", "this extractor is broken") {
            return .siteChanged(detail: detail)
        }
        return .unknown(detail: detail)
    }

    /// Frases do yt-dlp 2026.12.12 para Instagram, X e Pinterest. Vêm antes das do YouTube porque
    /// elas também trazem "use --cookies" e "please report this issue".
    private static func postError(_ text: String) -> DownlyError? {
        func has(_ needles: String...) -> Bool { needles.contains { text.contains($0) } }
        if has("no video could be found", "there is no video in this post", "no video formats found", "is not a video",
               "no suitable extractor") {
            return .noVideo
        }
        if has("protected tweet", "registered users who follow this account") { return .privateVideo }
        if has("nsfw tweet", "restricted video") { return .ageRestricted }
        // O Instagram manda para a página de login quando recusa pedidos sem conta.
        if has("rate-limit", "rate limit") { return .blockedBySite }
        if has("empty media response") { return .loginRequired }
        if has("tweet is unavailable", "is unavailable", "suspended", "unsupported url") { return .videoUnavailable }
        return nil
    }

    private static func summary(_ line: String, exitCode: Int32) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = trimmed.count > 600 ? String(trimmed.prefix(600)) + "…" : trimmed
        return short.isEmpty ? "código de saída \(exitCode)" : "\(short) (código \(exitCode))"
    }
}
