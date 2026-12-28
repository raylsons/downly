import Foundation

// MARK: - Tamanho

/// Um tamanho em bytes que pode ser exato (informado pelo YouTube) ou estimado (calculado
/// pela duração e taxa média, ou depois de uma conversão). A interface mostra "≈" ou
/// "estimado" quando `isEstimate` for verdadeiro.
public struct SizeEstimate: Sendable, Hashable, Codable {
    public var bytes: Int64
    public var isEstimate: Bool

    public init(bytes: Int64, isEstimate: Bool) {
        self.bytes = bytes
        self.isEstimate = isEstimate
    }

    public static func + (a: SizeEstimate, b: SizeEstimate) -> SizeEstimate {
        SizeEstimate(bytes: a.bytes + b.bytes, isEstimate: a.isEstimate || b.isEstimate)
    }

    /// "379 MB", "1,7 GB", em português e base decimal, como o Finder.
    public var formatted: String {
        SizeEstimate.format(bytes)
    }

    public static func format(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "pt_BR")))
    }
}

// MARK: - Qualidade de vídeo

/// Degrau de qualidade, pelo maior entre o lado curto e o lado longo do quadro.
/// 3840×1608 (cinema) é 4K; 1080×1920 (Short em pé) é 1080p; 1440×1080 (4:3) é 1080p.
public enum VideoQuality: Int, Sendable, Hashable, Codable, CaseIterable, Comparable, Identifiable {
    case p144 = 144
    case p240 = 240
    case p360 = 360
    case p480 = 480
    case p720 = 720
    case p1080 = 1080
    case p1440 = 1440
    case p2160 = 2160
    case p4320 = 4320

    public var id: Int { rawValue }

    public static func < (a: VideoQuality, b: VideoQuality) -> Bool { a.rawValue < b.rawValue }

    /// "4K", "1080p".
    public var label: String {
        switch self {
        case .p4320: "8K"
        case .p2160: "4K"
        default: "\(rawValue)p"
        }
    }

    /// Texto de apoio sugerido para a opção (a interface pode trocar).
    public var subtitle: String {
        switch self {
        case .p4320: "Resolução máxima"
        case .p2160: "Para telas grandes"
        case .p1440: "Quad HD"
        case .p1080: "Full HD"
        case .p720: "Ocupa menos"
        case .p480, .p360: "Bem leve"
        case .p240, .p144: "Mínima"
        }
    }

    /// Acima de 1080p o YouTube só entrega VP9 ou AV1.
    public var isAbove1080p: Bool { self > .p1080 }

    public init(width: Int, height: Int) {
        let short = min(width, height)
        let long = max(width, height)
        let byShort = Self.allCases.last { Double(short) >= Double($0.rawValue) * 0.9 } ?? .p144
        let byLong = Self.allCases.last { Double(long) >= Double($0.standardWidth) * 0.9 } ?? .p144
        self = max(byShort, byLong)
    }

    var standardWidth: Int {
        switch self {
        case .p144: 256
        case .p240: 426
        case .p360: 640
        case .p480: 854
        case .p720: 1280
        case .p1080: 1920
        case .p1440: 2560
        case .p2160: 3840
        case .p4320: 7680
        }
    }
}

/// Codec de vídeo como o YouTube entrega.
public enum VideoCodec: String, Sendable, Hashable, Codable {
    case h264, hevc, vp9, av1, other

    init(ytDlp vcodec: String?) {
        let v = (vcodec ?? "").lowercased()
        if v.hasPrefix("avc1") || v.hasPrefix("avc3") || v == "h264" { self = .h264 }
        else if v.hasPrefix("hvc1") || v.hasPrefix("hev1") || v == "hevc" || v == "h265" { self = .hevc }
        else if v.hasPrefix("vp09") || v.hasPrefix("vp9") { self = .vp9 }
        else if v.hasPrefix("av01") || v == "av1" { self = .av1 }
        else { self = .other }
    }

    /// Nome para mostrar ("H.264", "AV1").
    public var label: String {
        switch self {
        case .h264: "H.264"
        case .hevc: "HEVC"
        case .vp9: "VP9"
        case .av1: "AV1"
        case .other: "outro"
        }
    }
}

// MARK: - Música

/// Formatos de música da tela `3-baixar-musica`.
public enum AudioFormat: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// AAC do próprio YouTube, sem reconverter.
    case m4a
    /// MP3 a 256 kbit/s.
    case mp3
    /// PCM 16 bits, na taxa original. Capa e dados num bloco `id3 `, como o app Música grava.
    case wav

    public var id: String { rawValue }
    public var label: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }

    public var subtitle: String {
        switch self {
        case .m4a: "Som original"
        case .mp3: "Toca em tudo"
        case .wav: "Para edição"
        }
    }

    /// Os três formatos levam capa: M4A e MP3 pelo ffmpeg, WAV no bloco `id3 `.
    public var supportsCoverArt: Bool { true }
}

/// Dados gravados no arquivo de música. Aparecem assim no app Música.
public struct MusicMetadata: Sendable, Hashable, Codable {
    public var title: String
    public var artist: String
    public var album: String

    public init(title: String, artist: String = "", album: String = "") {
        self.title = title
        self.artist = artist
        self.album = album
    }
}

// MARK: - Prévia

/// Resultado da leitura de um link.
public enum Preview: Sendable, Hashable {
    case video(VideoPreview)
    case playlist(PlaylistPreview)
}

/// Prévia de um vídeo (`2-baixar-video` e `3-baixar-musica`).
public struct VideoPreview: Sendable, Hashable, Identifiable {
    /// Público para o modo de depuração do app (núcleo simulado) e os testes.
    public init(
        id: String, link: VideoLink, playlist: VideoLink?, title: String, channel: String?,
        uploadDate: Date?, duration: TimeInterval?, thumbnailURL: URL?, isLive: Bool,
        videoOptions: [VideoOption], musicOptions: [MusicOption], suggestedMetadata: MusicMetadata
    ) {
        self.id = id
        self.link = link
        self.playlist = playlist
        self.title = title
        self.channel = channel
        self.uploadDate = uploadDate
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.isLive = isLive
        self.videoOptions = videoOptions
        self.musicOptions = musicOptions
        self.suggestedMetadata = suggestedMetadata
    }

    public let id: String
    /// Link só do vídeo, pronto para `DownloadRequest`.
    public let link: VideoLink
    /// Se o link colado também tinha uma playlist, ela fica aqui para a interface oferecer.
    public let playlist: VideoLink?
    public let title: String
    public let channel: String?
    /// Data de publicação (meio-dia UTC do dia informado pelo YouTube).
    public let uploadDate: Date?
    public let duration: TimeInterval?
    public let thumbnailURL: URL?
    public let isLive: Bool
    /// Qualidades que o vídeo realmente tem, da maior para a menor.
    public let videoOptions: [VideoOption]
    /// M4A, MP3 e WAV, com tamanho exato ou estimado.
    public let musicOptions: [MusicOption]
    /// Título, artista e álbum sugeridos; a interface deixa editar.
    public let suggestedMetadata: MusicMetadata

    /// A opção marcada ao abrir: 1080p se houver, senão a maior abaixo, senão a menor.
    public var defaultVideoOption: VideoOption? {
        videoOptions.first { $0.quality <= .p1080 } ?? videoOptions.last
    }
}

/// Uma qualidade de vídeo oferecida.
public struct VideoOption: Sendable, Hashable, Identifiable {
    /// Público para o modo de depuração do app (núcleo simulado) e os testes.
    public init(
        quality: VideoQuality, width: Int, height: Int, fps: Double?, sourceCodec: VideoCodec,
        outputCodec: VideoCodec, needsConversion: Bool, size: SizeEstimate?
    ) {
        self.quality = quality
        self.width = width
        self.height = height
        self.fps = fps
        self.sourceCodec = sourceCodec
        self.outputCodec = outputCodec
        self.needsConversion = needsConversion
        self.size = size
    }

    public var id: Int { quality.rawValue }
    public let quality: VideoQuality
    public let width: Int
    public let height: Int
    public let fps: Double?
    /// Codec que vem do YouTube.
    public let sourceCodec: VideoCodec
    /// Codec do arquivo final (H.264, AV1 ou HEVC depois da conversão).
    public let outputCodec: VideoCodec
    /// O arquivo vai ser convertido para HEVC (VideoToolbox) para abrir no QuickTime.
    /// A interface deve avisar: leva mais tempo e usa o processador.
    public let needsConversion: Bool
    /// Vídeo + áudio. Estimado quando o YouTube não informou ou quando haverá conversão.
    public let size: SizeEstimate?

    public var label: String { quality.label }
    public var subtitle: String { quality.subtitle }
}

/// Um formato de música oferecido.
public struct MusicOption: Sendable, Hashable, Identifiable {
    /// Público para o modo de depuração do app (núcleo simulado) e os testes.
    public init(format: AudioFormat, size: SizeEstimate?, keepsOriginalAudio: Bool) {
        self.format = format
        self.size = size
        self.keepsOriginalAudio = keepsOriginalAudio
    }

    public var id: String { format.rawValue }
    public let format: AudioFormat
    public let size: SizeEstimate?
    /// O áudio sai como o YouTube entrega, sem reconverter (M4A quando há AAC na fonte).
    /// Só nesse caso vale dizer "Som original".
    public let keepsOriginalAudio: Bool

    public var label: String { format.label }
    /// "Som original" só quando não há reconversão.
    public var subtitle: String {
        format == .m4a && !keepsOriginalAudio ? "Convertido para AAC" : format.subtitle
    }
}

/// Prévia de playlist (`4-escolher-da-playlist`). Lida com `--flat-playlist`: rápida, mas sem
/// formatos; os tamanhos dos itens são estimados pela duração.
public struct PlaylistPreview: Sendable, Hashable, Identifiable {
    /// Público para o modo de depuração do app (núcleo simulado) e os testes.
    public init(id: String, link: VideoLink, title: String, channel: String?, itemCount: Int, items: [PlaylistItem]) {
        self.id = id
        self.link = link
        self.title = title
        self.channel = channel
        self.itemCount = itemCount
        self.items = items
    }

    public let id: String
    public let link: VideoLink
    public let title: String
    public let channel: String?
    /// Quantidade informada pelo YouTube (pode ser maior que `items.count` se houver itens ocultos).
    public let itemCount: Int
    public let items: [PlaylistItem]

    /// Soma estimada dos itens escolhidos, para o botão "Baixar 6 músicas · 23 MB".
    public func estimatedSize(of ids: Set<String>, choice: DownloadChoice) -> SizeEstimate? {
        let sizes = items.filter { ids.contains($0.id) }.compactMap { $0.estimatedSize(for: choice) }
        guard !sizes.isEmpty else { return nil }
        return sizes.reduce(SizeEstimate(bytes: 0, isEstimate: true), +)
    }
}

/// Um item de playlist.
public struct PlaylistItem: Sendable, Hashable, Identifiable {
    /// Público para o modo de depuração do app (núcleo simulado) e os testes.
    public init(
        id: String, link: VideoLink?, unavailability: Unavailability?, title: String, channel: String?,
        duration: TimeInterval?, thumbnailURL: URL?, suggestedMetadata: MusicMetadata
    ) {
        self.id = id
        self.link = link
        self.unavailability = unavailability
        self.title = title
        self.channel = channel
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.suggestedMetadata = suggestedMetadata
    }

    /// Por que um item não pode ser baixado.
    public enum Unavailability: String, Sendable, Hashable, Codable {
        /// "[Private video]" ou `availability == "private"`.
        case privateVideo
        /// "[Deleted video]" ou removido pelo YouTube.
        case removed
        /// Só para membros, assinantes ou com login.
        case membersOnly
        /// Ao vivo ou estreia que ainda não começou.
        case live
    }

    public let id: String
    /// `nil` quando o item não pode ser baixado (veja `unavailability`).
    public let link: VideoLink?
    /// O motivo, quando `link` é `nil`.
    public let unavailability: Unavailability?
    public let title: String
    public let channel: String?
    public let duration: TimeInterval?
    public let thumbnailURL: URL?
    /// Título e artista sugeridos para música.
    public let suggestedMetadata: MusicMetadata

    /// Itens privados ou removidos aparecem, mas não podem ser marcados.
    public var isAvailable: Bool { link != nil }

    /// Estimativa pela duração e pela taxa média do YouTube para a escolha.
    public func estimatedSize(for choice: DownloadChoice) -> SizeEstimate? {
        // As taxas médias são do YouTube; nos outros sites o número sairia inventado.
        if link?.isPost == true { return nil }
        guard let duration, duration > 0 else { return nil }
        return SizeEstimate(bytes: Int64(duration * choice.typicalBitsPerSecond / 8), isEstimate: true)
    }
}

// MARK: - Pedido e resultado

/// O que baixar de um vídeo.
public enum DownloadChoice: Sendable, Hashable, Codable {
    /// Vídeo na qualidade pedida ou na maior abaixo dela que o vídeo tiver.
    case video(VideoQuality)
    /// Música no formato pedido. Sem metadados, usa os sugeridos pela prévia.
    case music(AudioFormat, MusicMetadata?)

    public var isMusic: Bool {
        if case .music = self { return true }
        return false
    }

    /// Taxas médias do YouTube, para estimar tamanho de item de playlist.
    var typicalBitsPerSecond: Double {
        let audio = 130_000.0
        switch self {
        case .music(.m4a, _): return audio
        case .music(.mp3, _): return 256_000
        case .music(.wav, _): return 48_000 * 16 * 2
        case .video(let q):
            let video: Double = switch q {
            case .p4320: 30_000_000
            case .p2160: 12_000_000
            case .p1440: 6_000_000
            case .p1080: 3_000_000
            case .p720: 1_500_000
            case .p480: 700_000
            case .p360: 400_000
            case .p240, .p144: 200_000
            }
            return video + audio
        }
    }
}

/// Um pedido de download, o que a fila guarda.
public struct DownloadRequest: Sendable, Hashable, Codable, Identifiable {
    /// Identifica o item na fila e a pasta de trabalho dos arquivos parciais.
    public let id: UUID
    /// Link de um vídeo (não de playlist).
    public var link: VideoLink
    public var choice: DownloadChoice
    /// Pasta onde o arquivo final é salvo.
    public var destination: URL
    /// Título para mostrar enquanto a prévia completa não chega (itens de playlist).
    public var title: String?
    public var thumbnailURL: URL?
    /// A pasta de destino pode ser criada se não existir (só a padrão, Filmes ou Música). Uma pasta
    /// escolhida pela pessoa que sumiu durante o download não é recriada: o item falha com
    /// `DownlyError.destinationMissing` e o arquivo pronto fica guardado. `nil` (filas antigas): não cria.
    public var createsDestination: Bool?

    public var mayCreateDestination: Bool { createsDestination ?? false }

    public init(
        id: UUID = UUID(),
        link: VideoLink,
        choice: DownloadChoice,
        destination: URL,
        title: String? = nil,
        thumbnailURL: URL? = nil,
        mayCreateDestination: Bool = false
    ) {
        self.id = id
        self.link = link.videoOnly ?? link
        self.choice = choice
        self.destination = destination
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.createsDestination = mayCreateDestination
    }
}

/// Arquivo pronto.
public struct DownloadResult: Sendable, Hashable, Codable {
    /// Público para o modo de depuração do app (núcleo simulado) e os testes.
    public init(
        fileURL: URL, byteCount: Int64, title: String, duration: TimeInterval?, quality: VideoQuality?,
        videoCodec: VideoCodec?, audioFormat: AudioFormat?, convertedToHEVC: Bool
    ) {
        self.fileURL = fileURL
        self.byteCount = byteCount
        self.title = title
        self.duration = duration
        self.quality = quality
        self.videoCodec = videoCodec
        self.audioFormat = audioFormat
        self.convertedToHEVC = convertedToHEVC
    }

    /// Caminho real do arquivo salvo.
    public let fileURL: URL
    /// Tamanho real em disco.
    public let byteCount: Int64
    /// Título usado no nome do arquivo.
    public let title: String
    public let duration: TimeInterval?
    /// Qualidade entregue (vídeo).
    public let quality: VideoQuality?
    /// Codec do arquivo final (vídeo).
    public let videoCodec: VideoCodec?
    /// Formato entregue (música).
    public let audioFormat: AudioFormat?
    /// Houve conversão para HEVC.
    public let convertedToHEVC: Bool
}
