import AppKit
import ImageIO
import Observation

/// Miniaturas dos vídeos, baixadas uma vez e guardadas na memória. A imagem é
/// dado da internet: só https, no máximo 10 MB, e só vale se o AppKit a ler
/// como imagem.
///
/// As listas (playlist com centenas de itens, fila) usam `smallImage`: a
/// imagem é reduzida para o tamanho da capa da lista e o cache guarda só as
/// últimas `smallLimit`, para a memória não crescer com a rolagem. As grandes
/// (prévia e item em destaque) ficam no máximo `largeLimit`. A miniatura que vai
/// para Baixados é baixada, reduzida e gravada fora do ator principal, sem passar
/// por esses caches.
@Observable
@MainActor
final class ThumbnailStore {
    typealias Fetcher = @Sendable (URL) async throws -> Data

    private(set) var images: [URL: NSImage] = [:]
    private(set) var smallImages: [URL: NSImage] = [:]
    @ObservationIgnored private var imageOrder: [URL] = []
    @ObservationIgnored private var loading: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private var smallLoading: Set<URL> = []
    @ObservationIgnored private var smallOrder: [URL] = []
    @ObservationIgnored private let fetcher: Fetcher

    /// Miniaturas guardadas em `Baixados/Miniaturas`, reduzidas ao tamanho pedido.
    private(set) var localImages: [String: NSImage] = [:]
    @ObservationIgnored private var localLoading: Set<String> = []
    @ObservationIgnored private var localOrder: [String] = []
    /// Quantas miniaturas de Baixados ficam na memória.
    static let localLimit = 500

    nonisolated static let maximumBytes = 10 * 1024 * 1024
    /// Quantas miniaturas pequenas ficam na memória.
    static let smallLimit = 400
    /// Quantas miniaturas grandes (prévia, item em destaque) ficam na memória.
    static let largeLimit = 24
    /// Lado maior, em pixels, da miniatura guardada em Baixados (a grade usa até 560).
    nonisolated static let libraryPixelSize = 640
    /// Lado maior, em pixels, da miniatura pequena (capa de 40 pt em 2x, com folga).
    nonisolated static let smallPixelSize = 120

    init(fetcher: @escaping Fetcher = ThumbnailStore.networkFetcher) {
        self.fetcher = fetcher
    }

    /// Miniatura para a capa de 40×40 das listas.
    func smallImage(for url: URL?) -> NSImage? {
        guard let url else { return nil }
        return smallImages[url] ?? images[url]
    }

    /// Baixa e reduz a miniatura de uma linha de lista, se ainda não tem.
    func loadSmall(_ url: URL?) {
        guard let url, url.scheme == "https", smallImages[url] == nil, images[url] == nil,
              !smallLoading.contains(url) else { return }
        smallLoading.insert(url)
        let fetcher = fetcher
        Task.detached(priority: .utility) {
            let bytes = try? await fetcher(url)
            let reduced = bytes.flatMap { $0.count <= ThumbnailStore.maximumBytes ? ThumbnailStore.downscale($0) : nil }
            await self.finishSmall(url, reduced)
        }
    }

    private func finishSmall(_ url: URL, _ image: CGImage?) {
        smallLoading.remove(url)
        guard let image else { return }
        smallImages[url] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        smallOrder.append(url)
        if smallOrder.count > Self.smallLimit {
            let excess = smallOrder.prefix(smallOrder.count - Self.smallLimit)
            for old in excess { smallImages[old] = nil }
            smallOrder.removeFirst(excess.count)
        }
    }

    // MARK: - Miniaturas de Baixados (arquivo local)

    private static func localKey(_ path: String, _ maxPixel: Int) -> String { "\(maxPixel)|\(path)" }

    /// Miniatura de um item de Baixados, se já foi lida.
    func localImage(_ path: String?, maxPixel: Int) -> NSImage? {
        guard let path else { return nil }
        return localImages[Self.localKey(path, maxPixel)]
    }

    /// Lê e reduz a miniatura de um item de Baixados fora da linha principal.
    func loadLocal(_ path: String?, maxPixel: Int) {
        guard let path else { return }
        let key = Self.localKey(path, maxPixel)
        guard localImages[key] == nil, !localLoading.contains(key) else { return }
        localLoading.insert(key)
        Task.detached(priority: .utility) {
            let image = ThumbnailStore.downscale(file: URL(fileURLWithPath: path), maxPixel: maxPixel)
            await self.finishLocal(key, image)
        }
    }

    private func finishLocal(_ key: String, _ image: CGImage?) {
        localLoading.remove(key)
        guard let image else { return }
        localImages[key] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        localOrder.append(key)
        if localOrder.count > Self.localLimit {
            let excess = localOrder.prefix(localOrder.count - Self.localLimit)
            for old in excess { localImages[old] = nil }
            localOrder.removeFirst(excess.count)
        }
    }

    nonisolated static func downscale(file: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Reduz sem decodificar a imagem inteira (ImageIO).
    nonisolated static func downscale(_ bytes: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: smallPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func image(for url: URL?) -> NSImage? {
        url.flatMap { images[$0] }
    }

    /// Começa a baixar, se ainda não começou.
    func load(_ url: URL?) {
        guard let url, url.scheme == "https", images[url] == nil, loading[url] == nil else { return }
        loading[url] = Task { [fetcher] in
            let bytes = try? await fetcher(url)
            self.finish(url, bytes)
        }
    }

    private func finish(_ url: URL, _ bytes: Data?) {
        loading[url] = nil
        guard let bytes, bytes.count <= Self.maximumBytes, let image = NSImage(data: bytes), image.isValid else { return }
        images[url] = image
        imageOrder.removeAll { $0 == url }
        imageOrder.append(url)
        if imageOrder.count > Self.largeLimit {
            let excess = imageOrder.prefix(imageOrder.count - Self.largeLimit)
            for old in excess { images[old] = nil }
            imageOrder.removeFirst(excess.count)
        }
    }

    /// JPEG reduzido da miniatura para guardar em Baixados: baixa de novo (sessão sem cookies, só
    /// https, até 10 MB), reduz por ImageIO direto dos bytes e codifica, tudo fora do ator
    /// principal e sem guardar nada nos caches da tela.
    @concurrent
    nonisolated func libraryJPEG(for url: URL?) async -> Data? {
        guard let url, url.scheme == "https",
              let bytes = try? await fetcher(url), bytes.count <= Self.maximumBytes
        else { return nil }
        return Self.jpeg(from: bytes, maxPixel: Self.libraryPixelSize)
    }

    /// Reduz e codifica em JPEG sem decodificar a imagem inteira.
    nonisolated static func jpeg(from bytes: Data, maxPixel: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// Grava a miniatura de um concluído em `file` (fora do ator principal). Devolve o caminho.
    @concurrent
    nonisolated func saveLibraryThumbnail(_ url: URL?, to file: URL) async -> String? {
        guard let jpeg = await libraryJPEG(for: url) else { return nil }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jpeg.write(to: file, options: .atomic)
            return file.path
        } catch {
            NSLog("Downly: não foi possível guardar a miniatura: \(error)")
            return nil
        }
    }

    /// Sessão efêmera, sem cookies, com limite de tempo; uma só para todas as
    /// miniaturas (a playlist pede centenas).
    nonisolated private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// Download real: sessão efêmera, sem cookies, com limite de tempo e tamanho.
    nonisolated static let networkFetcher: Fetcher = { url in
        let (bytes, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, bytes.count <= maximumBytes,
              http.url?.scheme == "https"
        else { throw URLError(.badServerResponse) }
        return bytes
    }
}
