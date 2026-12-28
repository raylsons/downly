import Foundation

/// De onde o vídeo vem.
public enum VideoSite: String, Sendable, Hashable, Codable, CaseIterable {
    case youtube, instagram, x, pinterest

    /// Nome para mostrar.
    public var name: String {
        switch self {
        case .youtube: "YouTube"
        case .instagram: "Instagram"
        case .x: "X"
        case .pinterest: "Pinterest"
        }
    }

    /// Os leitores do yt-dlp que podem responder por um post deste site (`--use-extractors`).
    /// O Pinterest inclui `generic` (segue o link curto `pin.it`) e o YouTube (pins que só
    /// incorporam um vídeo de lá). Quem respondeu é conferido de novo em `PostReader`.
    var extractors: String {
        switch self {
        case .youtube: "youtube"
        case .instagram: "instagram"
        case .x: "twitter"
        case .pinterest: "pinterest,youtube,generic"
        }
    }
}

/// Um link de vídeo já validado e normalizado: YouTube, Instagram, X ou Pinterest.
///
/// Posts: `instagram.com/reel/…` (`reels`, `p`, `tv`, com ou sem o nome da conta),
/// `x.com/conta/status/…` (e `twitter.com`), `pinterest.com/pin/…` (e os domínios de cada país) e
/// o link curto `pin.it/…`.
///
/// YouTube: aceita `watch`, `youtu.be`, `shorts`, `live`, `music.youtube.com`, `playlist` e `watch` com
/// `list`. Recusa todo o resto, inclusive hosts parecidos (`youtube.com.exemplo.com`,
/// `y0utube.com`), outros esquemas, usuário e senha na URL e portas explícitas.
///
/// ```swift
/// let link = try VideoLink("https://youtu.be/dQw4w9WgXcQ?si=abc")
/// link.url          // https://www.youtube.com/watch?v=dQw4w9WgXcQ
/// link.displayText  // youtube.com/watch?v=dQw4w9WgXcQ
/// ```
public struct VideoLink: Sendable, Hashable, Codable, CustomStringConvertible {
    public enum Kind: Sendable, Hashable, Codable {
        case video(id: String)
        case playlist(id: String)
        /// Um vídeo aberto dentro de uma playlist (`watch?v=…&list=…`).
        case videoInPlaylist(videoID: String, playlistID: String)
        /// Um post de outro site. `item` é a posição (a partir de 1) quando o post tem vários vídeos
        /// e este link é de um só.
        case post(site: VideoSite, id: String, item: Int?)
        /// `pin.it/…`: só se sabe qual é o pin depois de ler.
        case pinterestShort(code: String)
    }

    public let kind: Kind
    /// Veio de `music.youtube.com`: a prévia traz artista e álbum quando o YouTube Music tiver.
    public let isMusic: Bool

    /// Endereço canônico, o único que vai para o yt-dlp.
    public var url: URL {
        switch kind {
        case .video(let id): Self.watchURL(id, list: nil, music: isMusic)
        case .playlist(let id): Self.playlistURL(id, music: isMusic)
        case .videoInPlaylist(let v, let l): Self.watchURL(v, list: l, music: isMusic)
        case .post(let site, let id, _): URL(string: "https://\(site == .x ? "" : "www.")\(Self.postPath(site, id))")!
        case .pinterestShort(let code): URL(string: "https://pin.it/\(code)")!
        }
    }

    public var site: VideoSite {
        switch kind {
        case .video, .playlist, .videoInPlaylist: .youtube
        case .post(let site, _, _): site
        case .pinterestShort: .pinterest
        }
    }

    /// Post de Instagram, X ou Pinterest (e não um vídeo ou playlist do YouTube).
    public var isPost: Bool { site != .youtube }

    /// Os IDs já foram conferidos (letras, números, `-` e `_`), então cabem no endereço como estão.
    private static func postPath(_ site: VideoSite, _ id: String) -> String {
        switch site {
        case .youtube: "youtube.com/watch?v=\(id)"
        case .instagram: "instagram.com/p/\(id)/"
        case .x: "x.com/i/status/\(id)"
        case .pinterest: "pinterest.com/pin/\(id)/"
        }
    }

    /// Texto curto para a barra superior, sem `https://www.`.
    public var displayText: String {
        let host = isMusic ? "music.youtube.com" : "youtube.com"
        switch kind {
        case .video(let id): return "\(host)/watch?v=\(id)"
        case .playlist(let id): return "\(host)/playlist?list=\(id)"
        case .videoInPlaylist(let v, let l): return "\(host)/watch?v=\(v)&list=\(l)"
        case .post(let site, let id, _):
            let path = Self.postPath(site, id)
            return path.hasSuffix("/") ? String(path.dropLast()) : path
        case .pinterestShort(let code): return "pin.it/\(code)"
        }
    }

    public var description: String { url.absoluteString }

    /// O ID do vídeo, quando o link aponta para um.
    public var videoID: String? {
        switch kind {
        case .video(let id), .videoInPlaylist(let id, _), .post(_, let id, _): id
        case .playlist, .pinterestShort: nil
        }
    }

    /// O ID da playlist, quando o link tem uma.
    public var playlistID: String? {
        switch kind {
        case .playlist(let id), .videoInPlaylist(_, let id): id
        case .video, .post, .pinterestShort: nil
        }
    }

    /// Só o vídeo, sem a playlist.
    public var videoOnly: VideoLink? {
        isPost ? self : videoID.map { VideoLink(kind: .video(id: $0), isMusic: isMusic) }
    }

    /// Só a playlist, sem o vídeo.
    public var playlistOnly: VideoLink? {
        playlistID.map { VideoLink(kind: .playlist(id: $0), isMusic: isMusic) }
    }

    public init(kind: Kind, isMusic: Bool = false) {
        self.kind = kind
        self.isMusic = isMusic
    }

    /// Valida e normaliza o texto colado ou arrastado pelo usuário.
    public init(_ text: String) throws(DownlyError) {
        guard let parsed = Self.parse(text) else { throw .invalidLink }
        self = parsed
    }

    /// Versão que devolve `nil` em vez de lançar erro.
    public static func parse(_ text: String) -> VideoLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 2048,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }

        var candidate = trimmed
        if let schemeEnd = candidate.range(of: "://") {
            let scheme = candidate[..<schemeEnd.lowerBound].lowercased()
            guard scheme == "http" || scheme == "https" else { return nil }
        } else {
            // "youtube.com/watch?v=…" colado sem esquema vira https. Dois-pontos antes do caminho
            // é outro esquema ("javascript:", "mailto:") ou porta: recusa.
            let head = candidate.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
            guard !head.contains(":") else { return nil }
            candidate = "https://" + candidate
        }

        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil, components.port == nil,
              var host = components.host?.lowercased()
        else { return nil }
        if host.hasSuffix(".") { host.removeLast() }

        let query = components.queryItems ?? []
        func value(_ name: String) -> String? { query.last(where: { $0.name == name })?.value }
        let pathParts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)

        let list = value("list").flatMap { isPlaylistID($0) ? $0 : nil }

        switch host {
        case "youtu.be":
            guard pathParts.count == 1, isVideoID(pathParts[0]) else { return nil }
            return make(video: pathParts[0], list: list, music: false)

        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
            let music = host == "music.youtube.com"
            guard let first = pathParts.first else { return nil }
            switch first {
            case "watch" where pathParts.count == 1:
                guard let v = value("v"), isVideoID(v) else { return nil }
                return make(video: v, list: list, music: music)
            case "playlist" where pathParts.count == 1:
                guard let list else { return nil }
                return VideoLink(kind: .playlist(id: list), isMusic: music)
            case "shorts", "live":
                guard pathParts.count == 2, isVideoID(pathParts[1]), !music else { return nil }
                return VideoLink(kind: .video(id: pathParts[1]), isMusic: false)
            default:
                return nil
            }

        default:
            return parsePost(host: host, path: pathParts)
        }
    }

    /// O endereço é de um dos quatro sites (mesmo que a página não seja de um vídeo).
    public static func isKnownHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        return youTubeHosts.contains(host) || instagramHosts.contains(host) || xHosts.contains(host)
            || host == "pin.it" || isPinterestHost(host)
    }

    private static let youTubeHosts: Set<String> = [
        "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be", "www.youtu.be",
    ]
    private static let instagramHosts: Set<String> = ["instagram.com", "www.instagram.com", "m.instagram.com"]
    private static let xHosts: Set<String> = [
        "x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com", "m.twitter.com",
    ]

    private static func parsePost(host: String, path: [String]) -> VideoLink? {
        func post(_ site: VideoSite, _ id: String, _ valid: Bool) -> VideoLink? {
            valid ? VideoLink(kind: .post(site: site, id: id, item: nil)) : nil
        }
        switch host {
        case _ where instagramHosts.contains(host):
            // /reel/ID, /p/ID ou /conta/reel/ID. "share" é um link curto que o yt-dlp não lê, e
            // /reels/audio/ID é a página de uma música.
            let kinds: Set = ["reel", "reels", "p", "tv"]
            let start = path.first.map(kinds.contains) == true ? 0 : 1
            guard path.count >= start + 2, kinds.contains(path[start]), path[0] != "share", path[start + 1] != "audio"
            else { return nil }
            return post(.instagram, path[start + 1], isShortcode(path[start + 1]))

        case _ where xHosts.contains(host):
            // /conta/status/ID ou /i/web/status/ID. O que vier depois (/video/2, /photo/1) não
            // importa: um post com vários vídeos mostra todos para escolher.
            let start = path.count >= 4 && path[0] == "i" && path[1] == "web" ? 2 : 1
            guard path.count >= start + 2, path[start] == "status" || path[start] == "statuses" else { return nil }
            return post(.x, path[start + 1], isNumber(path[start + 1]))

        case "pin.it":
            guard path.count == 1, (4...32).contains(path[0].utf8.count), path[0].utf8.allSatisfy(isIDByte) else { return nil }
            return VideoLink(kind: .pinterestShort(code: path[0]))

        default:
            // /pin/123 ou /pin/um-titulo--123.
            guard isPinterestHost(host), path.count >= 2, path[0] == "pin" else { return nil }
            let id = path[1].components(separatedBy: "--").last ?? ""
            return post(.pinterest, id, isNumber(id))
        }
    }

    /// `pinterest.com`, `br.pinterest.com`, `www.pinterest.co.uk`… O final precisa ser um dos
    /// domínios que o yt-dlp reconhece, para `pinterest.exemplo.com` não passar.
    static func isPinterestHost(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let at = parts.firstIndex(of: "pinterest"), at <= 1 else { return false }
        return pinterestEndings.contains(parts[(at + 1)...].joined(separator: "."))
    }

    private static let pinterestEndings: Set<String> = [
        "com", "fr", "de", "ch", "jp", "cl", "ca", "it", "co.uk", "nz", "ru", "com.au", "at", "pt", "co.kr", "es",
        "com.mx", "dk", "ph", "th", "com.uy", "co", "nl", "info", "kr", "ie", "vn", "com.vn", "ec", "mx", "in", "pe",
        "co.at", "hu", "co.in", "co.nz", "id", "com.ec", "com.py", "tw", "be", "uk", "com.bo", "com.pe",
    ]

    private static func isShortcode(_ s: String) -> Bool {
        (5...64).contains(s.utf8.count) && s.utf8.allSatisfy(isIDByte)
    }

    static func isNumber(_ s: String) -> Bool {
        (1...25).contains(s.utf8.count) && s.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }

    private static func make(video: String, list: String?, music: Bool) -> VideoLink {
        if let list {
            return VideoLink(kind: .videoInPlaylist(videoID: video, playlistID: list), isMusic: music)
        }
        return VideoLink(kind: .video(id: video), isMusic: music)
    }

    static func isVideoID(_ s: String) -> Bool {
        s.utf8.count == 11 && s.utf8.allSatisfy(isIDByte)
    }

    static func isPlaylistID(_ s: String) -> Bool {
        (2...80).contains(s.utf8.count) && s.utf8.allSatisfy(isIDByte)
    }

    private static func isIDByte(_ b: UInt8) -> Bool {
        switch b {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"):
            true
        default:
            false
        }
    }

    private static func watchURL(_ id: String, list: String?, music: Bool) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = music ? "music.youtube.com" : "www.youtube.com"
        c.path = "/watch"
        c.queryItems = [URLQueryItem(name: "v", value: id)] + (list.map { [URLQueryItem(name: "list", value: $0)] } ?? [])
        return c.url!
    }

    private static func playlistURL(_ id: String, music: Bool) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = music ? "music.youtube.com" : "www.youtube.com"
        c.path = "/playlist"
        c.queryItems = [URLQueryItem(name: "list", value: id)]
        return c.url!
    }
}
