import Foundation

/// O que as funções dos agentes precisam do app. O app implementa com o `AppModel` e o núcleo
/// (veja `ParaOApp/AgentBridge.swift`); os testes usam um app falso.
///
/// Tudo aqui é do ator principal, como o `AppModel`.
@MainActor
public protocol AgentHost: AnyObject {
    /// Lê o link (vídeo, música, post ou playlist), como a tela de prévia. Erros vêm como
    /// `AgentFailure`, com o texto que a pessoa veria.
    func preview(link: String) async throws -> AgentPreview
    /// Põe os pedidos na fila do Downly, como "Baixar vídeo" ou "Baixar música" na janela. Não
    /// muda a tela que a pessoa está vendo.
    func enqueue(_ orders: [AgentOrder])
    /// Os downloads que estão na lista do Downly agora (inclusive os pedidos pela janela).
    func downloads() -> [AgentDownload]
    func pause(_ ids: [UUID])
    /// Continua um pausado ou tenta de novo um que falhou.
    func resume(_ ids: [UUID])
    /// Cancela e apaga os parciais. O arquivo pronto nunca é apagado.
    func cancel(_ ids: [UUID])
    /// O registro de Baixados, na ordem em que foram concluídos.
    func library() -> [AgentRecord]
    /// Pastas e escolhas dos Ajustes.
    func settings() -> AgentSettings
}

/// Erro com a frase que vai para o agente.
public struct AgentFailure: Error, Sendable, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

public enum AgentKind: String, Sendable, Hashable, Codable {
    case video
    case music
}

/// Tamanho exato (informado pelo site) ou estimado.
public struct AgentSize: Sendable, Hashable {
    public var bytes: Int64
    public var isEstimate: Bool
    public init(bytes: Int64, isEstimate: Bool) {
        self.bytes = bytes
        self.isEstimate = isEstimate
    }
}

// MARK: - Prévia

public enum AgentPreview: Sendable, Hashable {
    case video(AgentVideo)
    case playlist(AgentPlaylist)
}

public struct AgentVideo: Sendable, Hashable {
    public var id: String
    /// Link só do vídeo, como vai para o pedido.
    public var link: String
    /// O link colado também tinha uma playlist.
    public var playlistLink: String?
    public var title: String
    public var channel: String?
    public var uploadDate: Date?
    public var duration: TimeInterval?
    public var thumbnailURL: URL?
    public var isLive: Bool
    /// Qualidades que o vídeo realmente tem, da maior para a menor.
    public var qualities: [AgentQuality]
    public var musicFormats: [AgentMusicFormat]
    public var suggestedTags: AgentTags

    public init(
        id: String, link: String, playlistLink: String? = nil, title: String, channel: String? = nil,
        uploadDate: Date? = nil, duration: TimeInterval? = nil, thumbnailURL: URL? = nil, isLive: Bool = false,
        qualities: [AgentQuality], musicFormats: [AgentMusicFormat], suggestedTags: AgentTags
    ) {
        self.id = id
        self.link = link
        self.playlistLink = playlistLink
        self.title = title
        self.channel = channel
        self.uploadDate = uploadDate
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.isLive = isLive
        self.qualities = qualities
        self.musicFormats = musicFormats
        self.suggestedTags = suggestedTags
    }
}

public struct AgentQuality: Sendable, Hashable {
    /// Degrau de qualidade pela altura: 2160 é 4K.
    public var level: Int
    /// "4K", "1080p".
    public var label: String
    public var width: Int
    public var height: Int
    public var fps: Double?
    /// Codec do arquivo final ("H.264", "HEVC", "AV1").
    public var codec: String
    /// Vai ser convertido para HEVC para abrir no QuickTime (demora mais).
    public var converts: Bool
    public var size: AgentSize?

    public init(level: Int, label: String, width: Int, height: Int, fps: Double? = nil, codec: String,
                converts: Bool = false, size: AgentSize?) {
        self.level = level
        self.label = label
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
        self.converts = converts
        self.size = size
    }
}

/// Formato de música: "m4a", "mp3" ou "wav".
public struct AgentMusicFormat: Sendable, Hashable {
    public var format: String
    public var label: String
    public var size: AgentSize?
    /// O áudio sai como o site entrega, sem reconverter.
    public var keepsOriginalAudio: Bool

    public init(format: String, label: String, size: AgentSize?, keepsOriginalAudio: Bool) {
        self.format = format
        self.label = label
        self.size = size
        self.keepsOriginalAudio = keepsOriginalAudio
    }
}

/// Título, artista e álbum gravados no arquivo de música.
public struct AgentTags: Sendable, Hashable {
    public var title: String
    public var artist: String
    public var album: String
    public init(title: String, artist: String = "", album: String = "") {
        self.title = title
        self.artist = artist
        self.album = album
    }
}

public struct AgentPlaylist: Sendable, Hashable {
    public var id: String
    public var link: String
    public var title: String
    public var channel: String?
    /// Quantidade informada pelo site (pode ser maior que `items.count`).
    public var itemCount: Int
    public var items: [AgentPlaylistItem]

    public init(id: String, link: String, title: String, channel: String? = nil, itemCount: Int, items: [AgentPlaylistItem]) {
        self.id = id
        self.link = link
        self.title = title
        self.channel = channel
        self.itemCount = itemCount
        self.items = items
    }
}

public struct AgentPlaylistItem: Sendable, Hashable {
    public var id: String
    /// `nil` quando o item não pode ser baixado.
    public var link: String?
    /// Por que não dá para baixar, em português ("vídeo privado").
    public var unavailableReason: String?
    public var title: String
    public var channel: String?
    public var duration: TimeInterval?
    public var thumbnailURL: URL?
    public var suggestedTags: AgentTags

    public init(id: String, link: String?, unavailableReason: String? = nil, title: String, channel: String? = nil,
                duration: TimeInterval? = nil, thumbnailURL: URL? = nil, suggestedTags: AgentTags) {
        self.id = id
        self.link = link
        self.unavailableReason = unavailableReason
        self.title = title
        self.channel = channel
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.suggestedTags = suggestedTags
    }
}

// MARK: - Pedido

/// Um item para a fila, já decidido pelo `AgentService`. O app monta o `DownloadRequest` e os
/// dados da tela a partir daqui.
public struct AgentOrder: Sendable, Hashable {
    public enum Choice: Sendable, Hashable {
        /// Qualidade pela altura (2160, 1080…). O núcleo baixa essa ou a maior abaixo.
        case video(level: Int)
        /// Formato "m4a", "mp3" ou "wav". Sem dados, o núcleo usa os do próprio vídeo.
        case music(format: String, tags: AgentTags?)
    }

    public var id: UUID
    /// Link de um vídeo (não de playlist).
    public var link: String
    public var videoID: String
    public var title: String
    public var channel: String?
    public var duration: TimeInterval?
    public var thumbnailURL: URL?
    public var choice: Choice
    /// "1080p", "MP3".
    public var label: String
    public var expectedSize: AgentSize?
    public var willConvert: Bool
    /// Pasta de destino, que já existe (ou é a padrão dos Ajustes).
    public var folder: URL
    /// A playlist de onde veio, para a fila agrupada.
    public var group: Group?

    public struct Group: Sendable, Hashable {
        public var id: UUID
        public var title: String
        public init(id: UUID, title: String) {
            self.id = id
            self.title = title
        }
    }

    public var kind: AgentKind {
        if case .music = choice { return .music }
        return .video
    }

    public init(id: UUID = UUID(), link: String, videoID: String, title: String, channel: String? = nil,
                duration: TimeInterval? = nil, thumbnailURL: URL? = nil, choice: Choice, label: String,
                expectedSize: AgentSize? = nil, willConvert: Bool = false, folder: URL, group: Group? = nil) {
        self.id = id
        self.link = link
        self.videoID = videoID
        self.title = title
        self.channel = channel
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.choice = choice
        self.label = label
        self.expectedSize = expectedSize
        self.willConvert = willConvert
        self.folder = folder
        self.group = group
    }
}

// MARK: - Andamento

public struct AgentDownload: Sendable, Hashable {
    public enum State: Sendable, Hashable {
        case waiting
        case running(AgentProgress)
        case paused(AgentProgress?)
        case completed(AgentResult)
        case failed(AgentProblem)
        case cancelled

        public var isActive: Bool {
            switch self {
            case .waiting, .running: true
            default: false
            }
        }

        public var isFinished: Bool {
            switch self {
            case .completed, .failed, .cancelled: true
            default: false
            }
        }
    }

    public var id: UUID
    public var title: String
    public var kind: AgentKind
    /// "1080p", "MP3".
    public var label: String
    /// Nome da playlist, quando veio de uma.
    public var playlist: String?
    /// Nome da pasta de destino, como o Finder mostra.
    public var folderName: String
    public var state: State

    public init(id: UUID, title: String, kind: AgentKind, label: String, playlist: String? = nil,
                folderName: String, state: State) {
        self.id = id
        self.title = title
        self.kind = kind
        self.label = label
        self.playlist = playlist
        self.folderName = folderName
        self.state = state
    }
}

public struct AgentProgress: Sendable, Hashable {
    public enum Phase: String, Sendable, Hashable {
        case preparing, downloading, merging, converting, finishing
    }

    public var phase: Phase
    /// De 0 a 1, somando as fases.
    public var fraction: Double
    public var downloadedBytes: Int64
    public var totalBytes: Int64?
    public var totalIsEstimate: Bool
    public var bytesPerSecond: Double?
    public var secondsRemaining: Double?

    public init(phase: Phase, fraction: Double, downloadedBytes: Int64 = 0, totalBytes: Int64? = nil,
                totalIsEstimate: Bool = false, bytesPerSecond: Double? = nil, secondsRemaining: Double? = nil) {
        self.phase = phase
        self.fraction = fraction
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.totalIsEstimate = totalIsEstimate
        self.bytesPerSecond = bytesPerSecond
        self.secondsRemaining = secondsRemaining
    }
}

public struct AgentResult: Sendable, Hashable {
    public var fileURL: URL
    public var byteCount: Int64
    /// "1080p" entregue, ou "MP3".
    public var label: String?
    public var convertedToHEVC: Bool

    public init(fileURL: URL, byteCount: Int64, label: String?, convertedToHEVC: Bool = false) {
        self.fileURL = fileURL
        self.byteCount = byteCount
        self.label = label
        self.convertedToHEVC = convertedToHEVC
    }
}

/// O erro como a tela mostra: título e o que fazer.
public struct AgentProblem: Sendable, Hashable {
    public var title: String
    public var suggestion: String
    public init(title: String, suggestion: String) {
        self.title = title
        self.suggestion = suggestion
    }
}

// MARK: - Baixados e Ajustes

public struct AgentRecord: Sendable, Hashable {
    public var id: UUID
    public var kind: AgentKind
    public var title: String
    public var channel: String?
    public var duration: TimeInterval?
    public var byteCount: Int64
    public var filePath: String
    public var completedAt: Date
    /// "1080p", "M4A".
    public var label: String?
    public var artist: String?
    public var album: String?
    public var sourceURL: String?

    public init(id: UUID, kind: AgentKind, title: String, channel: String? = nil, duration: TimeInterval? = nil,
                byteCount: Int64, filePath: String, completedAt: Date, label: String? = nil, artist: String? = nil,
                album: String? = nil, sourceURL: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.channel = channel
        self.duration = duration
        self.byteCount = byteCount
        self.filePath = filePath
        self.completedAt = completedAt
        self.label = label
        self.artist = artist
        self.album = album
        self.sourceURL = sourceURL
    }
}

public struct AgentSettings: Sendable, Hashable {
    public var videoFolder: URL
    public var musicFolder: URL
    /// Altura preferida (1080).
    public var preferredQuality: Int
    /// "m4a".
    public var preferredFormat: String

    public init(videoFolder: URL, musicFolder: URL, preferredQuality: Int, preferredFormat: String) {
        self.videoFolder = videoFolder
        self.musicFolder = musicFolder
        self.preferredQuality = preferredQuality
        self.preferredFormat = preferredFormat
    }
}
