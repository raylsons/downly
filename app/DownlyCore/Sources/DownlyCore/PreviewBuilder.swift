import Foundation

/// Monta os modelos públicos a partir do JSON do yt-dlp.
enum PreviewBuilder {
    /// Um post de Instagram, X ou Pinterest: um vídeo abre a prévia; vários abrem a lista.
    static func post(_ entries: [PostReader.Entry], link: VideoLink, capabilities: MediaCapabilities) -> Preview {
        if entries.count == 1 {
            let entry = entries[0]
            return .video(video(titled(entry), link: PostReader.link(for: entry, from: link), capabilities: capabilities))
        }
        let first = entries[0].info
        let items = entries.map { entry in
            let info = titled(entry)
            return PlaylistItem(
                id: info.id, link: PostReader.link(for: entry, from: link), unavailability: nil,
                title: info.title ?? "", channel: clean(info.channel), duration: info.duration,
                thumbnailURL: info.thumbnail.flatMap(httpsURL),
                suggestedMetadata: suggestedMetadata(title: info.title, channel: info.channel, track: nil, artists: nil,
                                                     artist: nil, album: nil)
            )
        }
        var whole = link
        if case .post(let site, let id, _) = PostReader.link(for: entries[0], from: link).kind {
            whole = VideoLink(kind: .post(site: site, id: id, item: nil))
        }
        return .playlist(PlaylistPreview(
            id: whole.videoID ?? first.id, link: whole, title: PostReader.title(first, item: nil),
            channel: clean(first.uploader) ?? clean(first.channel), itemCount: items.count, items: items
        ))
    }

    /// O post com o título montado e o nome de quem publicou no lugar do canal.
    static func titled(_ entry: PostReader.Entry) -> YTInfo {
        var info = entry.info
        guard info.extractorKey != "Youtube" else { return info }
        info.title = PostReader.title(info, item: entry.item)
        info.channel = clean(info.uploader) ?? clean(info.channel)
        return info
    }

    static func video(_ info: YTInfo, link: VideoLink, capabilities: MediaCapabilities) -> VideoPreview {
        let formats = info.formats ?? []
        let plans = FormatSelector.videoPlans(formats: formats, duration: info.duration, capabilities: capabilities)
        let options = plans.map {
            VideoOption(
                quality: $0.quality, width: $0.width, height: $0.height, fps: $0.fps,
                sourceCodec: $0.sourceCodec, outputCodec: $0.outputCodec,
                needsConversion: $0.needsConversion, size: $0.outputSize
            )
        }
        let music = AudioFormat.allCases.compactMap { format in
            FormatSelector.audioPlan(format, formats: formats, duration: info.duration)
                .map { MusicOption(format: format, size: $0.outputSize, keepsOriginalAudio: $0.copiesAudio) }
        }
        let videoID = info.id
        return VideoPreview(
            id: videoID,
            link: link.isPost ? link : VideoLink(kind: .video(id: videoID), isMusic: link.isMusic),
            playlist: link.playlistOnly,
            title: clean(info.title) ?? "Vídeo sem título",
            channel: clean(info.channel) ?? clean(info.uploader),
            uploadDate: date(info.uploadDate),
            duration: info.duration,
            thumbnailURL: info.thumbnail.flatMap(httpsURL),
            isLive: info.isLive == true || info.liveStatus == "is_live" || info.liveStatus == "is_upcoming",
            videoOptions: options,
            musicOptions: music,
            suggestedMetadata: suggestedMetadata(
                title: info.title, channel: info.channel ?? info.uploader,
                track: info.track, artists: info.artists, artist: info.artist ?? info.creator, album: info.album,
                categories: info.categories, fromMusicService: link.isMusic
            )
        )
    }

    static func playlist(_ info: YTInfo, link: VideoLink) -> PlaylistPreview {
        let entries = info.entries ?? []
        let items: [PlaylistItem] = entries.compactMap { entry in
            guard let id = entry.id, VideoLink.isVideoID(id) else { return nil }
            let title = clean(entry.title) ?? "Vídeo sem título"
            let unavailability = unavailability(of: entry, title: title)
            let channel = clean(entry.channel) ?? clean(entry.uploader)
            return PlaylistItem(
                id: id,
                link: unavailability == nil ? VideoLink(kind: .video(id: id), isMusic: link.isMusic) : nil,
                unavailability: unavailability,
                title: title,
                channel: channel,
                duration: entry.duration,
                thumbnailURL: entry.thumbnails?.last?.url.flatMap(httpsURL)
                    ?? URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"),
                suggestedMetadata: suggestedMetadata(
                    title: title, channel: channel, track: nil, artists: nil, artist: nil, album: clean(info.title),
                    fromMusicService: link.isMusic
                )
            )
        }
        return PlaylistPreview(
            id: info.id,
            link: link.playlistOnly ?? link,
            title: clean(info.title) ?? "Playlist",
            channel: clean(info.channel) ?? clean(info.uploader),
            itemCount: info.playlistCount ?? items.count,
            items: items
        )
    }

    /// Motivo de um item de playlist não poder ser baixado. O `--flat-playlist` marca privados e
    /// removidos pelo título entre colchetes ("[Private video]", "[Deleted video]").
    static func unavailability(of entry: YTEntry, title: String) -> PlaylistItem.Unavailability? {
        let lower = title.lowercased()
        let bracketed = lower.hasPrefix("[") && lower.hasSuffix("]")
        switch entry.availability {
        case "private": return .privateVideo
        case "needs_auth", "subscriber_only", "premium_only": return .membersOnly
        default: break
        }
        if bracketed {
            if lower.contains("private") || lower.contains("privado") { return .privateVideo }
            if lower.contains("deleted") || lower.contains("removed") || lower.contains("unavailable")
                || lower.contains("excluído") || lower.contains("removido") { return .removed }
        }
        if entry.liveStatus == "is_live" || entry.liveStatus == "is_upcoming" { return .live }
        if bracketed && entry.duration == nil { return .removed }
        return nil
    }

    // MARK: - Metadados de música

    /// Usa os campos de música do YouTube quando existem (faixa, artista). Sem eles, a regra
    /// "Artista - Título" só vale quando há sinal de que o vídeo é música: canal de música
    /// ("… - Topic", "…VEVO"), a parte da esquerda é o próprio canal ou o artista informado,
    /// categoria "Music" ou link do YouTube Music. Na dúvida, o título fica inteiro e o artista é
    /// o canal: assim "Sprite Fright - Blender Open Movie" do canal Blender Studio não vira o
    /// artista "Sprite Fright". Anotações como "(Official Video)" saem do título.
    static func suggestedMetadata(
        title rawTitle: String?, channel: String?, track: String?, artists: [String]?, artist: String?, album: String?,
        categories: [String]? = nil, fromMusicService: Bool = false
    ) -> MusicMetadata {
        let channelArtist = clean(channel.map(stripChannelSuffix))
        let artistField = artists.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") } ?? clean(artist)
        if let track = clean(track) {
            return MusicMetadata(title: track, artist: artistField ?? channelArtist ?? "", album: clean(album) ?? "")
        }
        let title = clean(rawTitle) ?? ""
        let musicChannel = channel.map(isMusicChannel) ?? false
        let musicCategory = categories?.contains { $0.caseInsensitiveCompare("Music") == .orderedSame } ?? false
        for separator in [" - ", " – ", " — ", " | "] {
            let parts = title.components(separatedBy: separator)
            guard parts.count >= 2, let left = clean(parts[0]),
                  let right = clean(parts.dropFirst().joined(separator: separator))
            else { continue }
            let leftIsKnownArtist = [channelArtist, artistField].contains { $0.map { sameName(left, $0) } ?? false }
            if musicChannel || musicCategory || fromMusicService || leftIsKnownArtist {
                return MusicMetadata(title: stripAnnotations(right), artist: left, album: clean(album) ?? "")
            }
            break
        }
        return MusicMetadata(title: stripAnnotations(title), artist: artistField ?? channelArtist ?? "", album: clean(album) ?? "")
    }

    /// Canal de música do YouTube: "Artista - Topic" (gerado pelo YouTube Music) ou "ArtistaVEVO".
    static func isMusicChannel(_ channel: String) -> Bool {
        stripChannelSuffix(channel) != channel.trimmingCharacters(in: .whitespaces)
    }

    /// Mesmo nome, sem diferença de maiúsculas, acentos, espaços e pontuação; vale também quando
    /// um contém o outro ("Lia Moreno" e "Lia Moreno Oficial").
    static func sameName(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
                .filter { $0.isLetter || $0.isNumber }
        }
        let ka = key(a), kb = key(b)
        guard ka.count >= 2, kb.count >= 2 else { return false }
        if ka == kb { return true }
        // "Contém" só com nomes de 4 letras ou mais, para "MC" não casar com tudo.
        return min(ka.count, kb.count) >= 4 && (ka.contains(kb) || kb.contains(ka))
    }

    private static let annotationWords = [
        "official", "oficial", "video", "vídeo", "clipe", "clip", "lyric", "lyrics", "letra", "audio", "áudio",
        "visualizer", "visualiser", "hd", "4k", "mv", "ao vivo", "live", "remaster",
    ]

    static func stripAnnotations(_ title: String) -> String {
        var result = title
        while let last = result.last, last == ")" || last == "]" {
            let open: Character = last == ")" ? "(" : "["
            guard let start = result.lastIndex(of: open) else { break }
            let inside = result[result.index(after: start)..<result.index(before: result.endIndex)].lowercased()
            guard annotationWords.contains(where: { inside.contains($0) }) else { break }
            result = String(result[..<start]).trimmingCharacters(in: .whitespaces)
        }
        return result.isEmpty ? title : result
    }

    static func stripChannelSuffix(_ channel: String) -> String {
        var c = channel
        for suffix in [" - Topic", " - Tópico", "VEVO"] where c.hasSuffix(suffix) && c.count > suffix.count {
            c = String(c.dropLast(suffix.count))
        }
        return c.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Utilidades

    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// "20141110" → 10/11/2014 ao meio-dia UTC (o mesmo dia em qualquer fuso do Brasil).
    static func date(_ ymd: String?) -> Date? {
        guard let ymd, ymd.count == 8, let n = Int(ymd) else { return nil }
        var c = DateComponents()
        c.year = n / 10000
        c.month = (n / 100) % 100
        c.day = n % 100
        c.hour = 12
        c.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: c)
    }

    static func httpsURL(_ s: String) -> URL? {
        guard let url = URL(string: s), url.scheme == "https" else { return nil }
        return url
    }
}
