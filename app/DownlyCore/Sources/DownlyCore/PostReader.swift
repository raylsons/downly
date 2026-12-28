import Foundation

/// Lê a resposta do yt-dlp para posts de Instagram, X e Pinterest.
///
/// Um post pode ter vários vídeos (e fotos no meio), não tem título de verdade e os formatos vêm
/// com lacunas que o YouTube não tem.
enum PostReader {
    struct Entry {
        /// Posição no post, a partir de 1. `nil` quando ele só tem um vídeo.
        var item: Int?
        var info: YTInfo
        /// O JSON só deste vídeo, para o `--load-info-json`.
        var data: Data
    }

    /// Argumentos da leitura. `--ignore-no-formats-error` deixa as fotos de um post misto virem sem
    /// formatos, em vez de derrubar a leitura dos vídeos.
    static func arguments(for site: VideoSite) -> [String] {
        ["--yes-playlist", "--ignore-no-formats-error", "--use-extractors", site.extractors]
    }

    /// Os vídeos do post, na ordem. Lança `.noVideo` se não houver nenhum.
    static func entries(_ data: Data) throws(DownlyError) -> [Entry] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw .siteChanged(detail: "JSON do yt-dlp inesperado")
        }
        let isList = root["_type"] as? String == "playlist"
        let objects = isList ? (root["entries"] as? [Any] ?? []) : [root]
        var result: [Entry] = []
        for (position, object) in objects.enumerated() {
            guard let object = object as? [String: Any],
                  let formats = object["formats"] as? [Any], !formats.isEmpty,
                  let entryData = try? JSONSerialization.data(withJSONObject: object)
            else { continue }
            var info = try YTInfo.decode(entryData)
            // O link curto ou um pin podem levar a outro site: só vale o que o Downly conhece.
            guard ["Youtube", "Instagram", "Twitter", "Pinterest"].contains(info.extractorKey ?? "") else { continue }
            if info.extractorKey != "Youtube" { info.formats = completed(info.formats ?? []) }
            result.append(Entry(item: object["playlist_index"] as? Int ?? position + 1, info: info, data: entryData))
        }
        guard !result.isEmpty else { throw .noVideo }
        // Um vídeo no meio de fotos continua precisando da posição; um post simples, não.
        if !isList { result[0].item = nil }
        return result
    }

    /// Preenche o que o yt-dlp não soube dizer. Nos três sites, um MP4 sem codec informado é
    /// H.264 com AAC (conferido com o ffprobe em 17/12/2026), e `acodec: none` é dito quando o
    /// vídeo é mudo. Se um dia não for, a conferência do arquivo final no AVFoundation converte.
    static func completed(_ formats: [YTFormat]) -> [YTFormat] {
        var all = formats.map { format in
            var f = format
            guard f.ext == "mp4" || f.ext == "m4a" else { return f }
            if f.vcodec == nil { f.vcodec = "avc1" }
            if f.acodec == nil { f.acodec = "mp4a" }
            return f
        }
        // O arquivo pronto do Instagram vem sem medidas. Normalmente há faixas melhores, com
        // medidas, e ele nem é usado. Mas se elas forem mudas e só ele tiver som, ele é o certo.
        let hasAudioTrack = all.contains(where: \.isAudioOnly)
        let measured = all.filter { $0.hasVideo && $0.quality != nil }
        let onlyUnmeasuredHasSound = !hasAudioTrack && !measured.contains(where: \.hasAudio)
            && all.contains { $0.hasVideo && $0.hasAudio }
        guard measured.isEmpty || onlyUnmeasuredHasSound else { return all }
        let smallest = measured.min { ($0.height ?? 0) < ($1.height ?? 0) }
        if onlyUnmeasuredHasSound { all.removeAll(where: \.isVideoOnly) }
        return all.map { format in
            var f = format
            if f.hasVideo, f.quality == nil {
                f.width = smallest?.width ?? 480
                f.height = smallest?.height ?? 854
            }
            return f
        }
    }

    /// O link de um vídeo do post. O curto vira o pin de verdade, e um pin que só incorpora um
    /// vídeo do YouTube vira esse vídeo.
    static func link(for entry: Entry, from link: VideoLink) -> VideoLink {
        if entry.info.extractorKey == "Youtube", VideoLink.isVideoID(entry.info.id) {
            return VideoLink(kind: .video(id: entry.info.id))
        }
        switch link.kind {
        case .pinterestShort where VideoLink.isNumber(entry.info.id):
            return VideoLink(kind: .post(site: .pinterest, id: entry.info.id, item: entry.item))
        case .post(let site, let id, _):
            return VideoLink(kind: .post(site: site, id: id, item: entry.item))
        default:
            return link
        }
    }

    // MARK: - Título

    /// Título para a prévia e para o nome do arquivo: a primeira linha do texto do post, sem links
    /// nem hashtags no fim. Sem texto, "Vídeo de Fulano".
    static func title(_ info: YTInfo, item: Int?) -> String {
        let author = PreviewBuilder.clean(info.uploader) ?? PreviewBuilder.clean(info.channel)
        let fallback = author.map { "Vídeo de \($0)" } ?? "Vídeo sem título"
        let base: String
        switch info.extractorKey {
        case "Instagram", "Twitter": base = firstLine(info.description) ?? fallback
        default: base = firstLine(info.title) ?? firstLine(info.description) ?? fallback
        }
        guard let item else { return base }
        // O número vem antes porque nas listas o fim do título é cortado.
        if base == fallback { return author.map { "Vídeo \(item) de \($0)" } ?? "Vídeo \(item)" }
        return "Vídeo \(item) – \(base)"
    }

    static let titleLimit = 90

    private static func firstLine(_ text: String?) -> String? {
        for line in (text ?? "").split(whereSeparator: \.isNewline) {
            var words = line.split(whereSeparator: \.isWhitespace).map(String.init)
                .filter { !$0.hasPrefix("https://") && !$0.hasPrefix("http://") }
            while let last = words.last, last.hasPrefix("#") { words.removeLast() }
            guard words.joined().contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            var result = ""
            for word in words {
                let next = result.isEmpty ? word : result + " " + word
                if next.count > titleLimit { return (result.isEmpty ? String(word.prefix(titleLimit)) : result) + "…" }
                result = next
            }
            return result
        }
        return nil
    }
}
