import Foundation

/// O que o Downly lê da saída `--dump-single-json` do yt-dlp. Campos ausentes viram `nil`.
struct YTInfo: Decodable, Sendable {
    var type: String?
    var id: String
    var title: String?
    var channel: String?
    var uploader: String?
    var uploadDate: String?
    var duration: Double?
    var thumbnail: String?
    var thumbnails: [YTThumbnail]?
    var liveStatus: String?
    var isLive: Bool?
    var artist: String?
    var artists: [String]?
    var track: String?
    var album: String?
    var creator: String?
    /// "Music" indica vídeo musical (só na leitura completa, não na playlist rápida).
    var categories: [String]?
    var formats: [YTFormat]?
    var entries: [YTEntry]?
    var playlistCount: Int?
    /// Texto do post (Instagram e X não têm título).
    var description: String?
    /// Quem leu o link: "Youtube", "Instagram", "Twitter", "Pinterest".
    var extractorKey: String?

    enum CodingKeys: String, CodingKey {
        case type = "_type"
        case id, title, channel, uploader
        case uploadDate = "upload_date"
        case duration, thumbnail, thumbnails
        case liveStatus = "live_status"
        case isLive = "is_live"
        case artist, artists, track, album, creator, categories, formats, entries
        case playlistCount = "playlist_count"
        case description
        case extractorKey = "extractor_key"
    }

    static func decode(_ data: Data) throws(DownlyError) -> YTInfo {
        do {
            return try JSONDecoder().decode(YTInfo.self, from: data)
        } catch {
            throw .siteChanged(detail: "JSON do yt-dlp inesperado: \(error)")
        }
    }
}

struct YTThumbnail: Decodable, Sendable {
    var url: String?
    var width: Int?
    var height: Int?
}

struct YTEntry: Decodable, Sendable {
    var id: String?
    var title: String?
    var duration: Double?
    var channel: String?
    var uploader: String?
    var thumbnails: [YTThumbnail]?
    var liveStatus: String?
    var availability: String?

    enum CodingKeys: String, CodingKey {
        case id, title, duration, channel, uploader, thumbnails
        case liveStatus = "live_status"
        case availability
    }
}

struct YTFormat: Decodable, Sendable, Hashable {
    var formatID: String
    var formatNote: String?
    var ext: String?
    var proto: String?
    var vcodec: String?
    var acodec: String?
    var width: Int?
    var height: Int?
    var fps: Double?
    var tbr: Double?
    var abr: Double?
    var asr: Double?
    var filesize: Int64?
    var filesizeApprox: Int64?
    var dynamicRange: String?
    var languagePreference: Int?
    var audioChannels: Int?

    enum CodingKeys: String, CodingKey {
        case formatID = "format_id"
        case formatNote = "format_note"
        case ext
        case proto = "protocol"
        case vcodec, acodec, width, height, fps, tbr, abr, asr
        case filesize
        case filesizeApprox = "filesize_approx"
        case dynamicRange = "dynamic_range"
        case languagePreference = "language_preference"
        case audioChannels = "audio_channels"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatID = try c.decode(String.self, forKey: .formatID)
        formatNote = try c.decodeIfPresent(String.self, forKey: .formatNote)
        ext = try c.decodeIfPresent(String.self, forKey: .ext)
        proto = try c.decodeIfPresent(String.self, forKey: .proto)
        vcodec = try c.decodeIfPresent(String.self, forKey: .vcodec)
        acodec = try c.decodeIfPresent(String.self, forKey: .acodec)
        width = try c.decodeIfPresent(Int.self, forKey: .width)
        height = try c.decodeIfPresent(Int.self, forKey: .height)
        fps = try c.decodeIfPresent(Double.self, forKey: .fps)
        tbr = try c.decodeIfPresent(Double.self, forKey: .tbr)
        abr = try c.decodeIfPresent(Double.self, forKey: .abr)
        asr = try c.decodeIfPresent(Double.self, forKey: .asr)
        // Tamanhos às vezes vêm como número com casas decimais.
        filesize = (try c.decodeIfPresent(Double.self, forKey: .filesize)).map { Int64($0) }
        filesizeApprox = (try c.decodeIfPresent(Double.self, forKey: .filesizeApprox)).map { Int64($0) }
        dynamicRange = try c.decodeIfPresent(String.self, forKey: .dynamicRange)
        languagePreference = try c.decodeIfPresent(Int.self, forKey: .languagePreference)
        audioChannels = try c.decodeIfPresent(Int.self, forKey: .audioChannels)
    }

    var hasVideo: Bool {
        guard let v = vcodec, v != "none" else { return false }
        return formatNote != "storyboard" && ext != "mhtml"
    }

    var hasAudio: Bool {
        guard let a = acodec, a != "none" else { return false }
        return true
    }

    var isAudioOnly: Bool { hasAudio && !hasVideo && vcodec == "none" }
    var isVideoOnly: Bool { hasVideo && !hasAudio }
    var isHTTPS: Bool { proto == "https" || proto == "http" }
    var isDRC: Bool { formatID.hasSuffix("-drc") || (formatNote ?? "").lowercased().contains("drc") }
    var isSDR: Bool { dynamicRange == nil || dynamicRange == "SDR" }
    var isAAC: Bool { (acodec ?? "").lowercased().hasPrefix("mp4a") }
    var videoCodec: VideoCodec { VideoCodec(ytDlp: vcodec) }

    var quality: VideoQuality? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return VideoQuality(width: width, height: height)
    }

    /// Tamanho informado (exato) ou aproximado, ou calculado pela taxa média.
    func size(duration: Double?) -> SizeEstimate? {
        if let filesize, filesize > 0 { return SizeEstimate(bytes: filesize, isEstimate: false) }
        if let filesizeApprox, filesizeApprox > 0 { return SizeEstimate(bytes: filesizeApprox, isEstimate: true) }
        if let tbr, tbr > 0, let duration, duration > 0 {
            return SizeEstimate(bytes: Int64(tbr * 1000 / 8 * duration), isEstimate: true)
        }
        return nil
    }
}
