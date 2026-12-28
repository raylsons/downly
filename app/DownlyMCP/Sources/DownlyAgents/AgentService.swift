import Foundation

/// As funções que o agente chama: ler link, baixar, acompanhar, pausar, continuar, cancelar e ver
/// Baixados. Recebe o pedido como chega do `downly-mcp` (`{"tool": ..., "arguments": {...}}`) e
/// devolve `{"ok": true, "result": ...}` ou `{"ok": false, "error": "frase para o agente"}`.
///
/// Os downloads pedidos aqui entram na mesma fila da janela: aparecem com barra, pausa e
/// cancelamento, seguem os Ajustes (downloads ao mesmo tempo) e vão para Baixados.
@MainActor
public final class AgentService {
    private let host: any AgentHost
    private let freeSpace: (URL) -> Int64?
    private let home: URL
    private let pollInterval: Duration

    /// Último estado visto de cada download, para responder sobre um item que já saiu da lista
    /// (a pessoa clicou em "Baixar outro", por exemplo).
    private var lastSeen: [UUID: AgentDownload] = [:]
    /// Cancelados por aqui: depois de cancelados, eles saem da lista do Downly.
    private var cancelled: [UUID: AgentDownload] = [:]

    public init(
        host: any AgentHost,
        freeSpace: @escaping (URL) -> Int64? = AgentFolders.freeSpace,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        pollInterval: Duration = .milliseconds(500)
    ) {
        self.host = host
        self.freeSpace = freeSpace
        self.home = home
        self.pollInterval = pollInterval
    }

    /// Limite de espera de `ver_downloads` (o `downly-mcp` espera a resposta por mais tempo).
    public static let maximumWait = 45.0
    /// Itens de playlist listados por `ler_link`. Os outros continuam baixáveis com `todos`.
    static let maximumListedItems = 300

    // MARK: - Pedido

    public func handle(_ request: Data) async -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: request) as? [String: Any],
              let tool = object["tool"] as? String else {
            return Self.encode(["ok": false, "error": "Pedido inválido."])
        }
        let arguments = object["arguments"] as? [String: Any] ?? [:]
        do {
            let result = try await call(tool, arguments)
            return Self.encode(["ok": true, "result": result])
        } catch let failure as AgentFailure {
            return Self.encode(["ok": false, "error": failure.message])
        } catch {
            return Self.encode(["ok": false, "error": "O Downly não conseguiu atender o pedido."])
        }
    }

    public func call(_ tool: String, _ arguments: [String: Any]) async throws -> [String: Any] {
        switch tool {
        case "ler_link": try await readLink(arguments)
        case "baixar": try await download(arguments)
        case "ver_downloads": try await showDownloads(arguments)
        case "pausar": try await control(arguments, action: .pause)
        case "continuar": try await control(arguments, action: .resume)
        case "cancelar": try await control(arguments, action: .cancel)
        case "ver_baixados": try showLibrary(arguments)
        default: throw AgentFailure("Função desconhecida: \(tool).")
        }
    }

    static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]))
            ?? Data(#"{"ok":false,"error":"O Downly não conseguiu montar a resposta."}"#.utf8)
    }

    // MARK: - ler_link

    private func readLink(_ arguments: [String: Any]) async throws -> [String: Any] {
        let preview = try await host.preview(link: try link(arguments))
        let settings = host.settings()
        var result: [String: Any]
        switch preview {
        case .video(let video):
            let preferred = Self.preferredOption(video.qualities, level: settings.preferredQuality)
            result = AgentText.compact([
                "tipo": "video",
                "id": video.id,
                "titulo": video.title,
                "canal": video.channel,
                "duracao": AgentText.duration(video.duration),
                "duracao_segundos": video.duration.map { Int($0.rounded()) },
                "publicado_em": AgentText.day(video.uploadDate),
                "ao_vivo": video.isLive ? true : nil,
                "link": video.link,
                "playlist_link": video.playlistLink,
                "qualidades": video.qualities.map(Self.describe),
                "qualidade_padrao": preferred?.label,
                "formatos_musica": video.musicFormats.map { format in
                    AgentText.compact([
                        "formato": format.format,
                        "tamanho": AgentText.size(format.size),
                        "som_original": format.keepsOriginalAudio,
                    ])
                },
                "formato_padrao": settings.preferredFormat,
                "musica_sugerida": Self.describe(video.suggestedTags),
            ])
            if video.playlistLink != nil {
                result["observacao"] = "O link também tem uma playlist. baixar com este link baixa só o vídeo; para a playlist, use ler_link e baixar com o playlist_link."
            }
        case .playlist(let playlist):
            let listed = playlist.items.prefix(Self.maximumListedItems)
            result = AgentText.compact([
                "tipo": "playlist",
                "id": playlist.id,
                "titulo": playlist.title,
                "canal": playlist.channel,
                "link": playlist.link,
                "total": playlist.itemCount,
                "baixaveis": playlist.items.filter { $0.link != nil }.count,
                "itens": listed.enumerated().map { index, item in
                    AgentText.compact([
                        "posicao": index + 1,
                        "id": item.id,
                        "titulo": item.title,
                        "canal": item.channel,
                        "duracao": AgentText.duration(item.duration),
                        "disponivel": item.link != nil,
                        "motivo": item.unavailableReason,
                    ])
                },
                "itens_fora_da_lista": playlist.items.count > listed.count ? playlist.items.count - listed.count : nil,
            ])
            result["como_baixar"] = "Use baixar com este link e itens (ids ou posições) ou todos: true. Tamanhos de playlist só aparecem como estimativa ao baixar."
        }
        result["pastas_padrao"] = ["video": settings.videoFolder.path, "musica": settings.musicFolder.path]
        return result
    }

    private static func describe(_ quality: AgentQuality) -> [String: Any] {
        AgentText.compact([
            "qualidade": quality.label,
            "largura": quality.width,
            "altura": quality.height,
            "fps": quality.fps.map { ($0 * 100).rounded() / 100 },
            "codec": quality.codec,
            "converte_para_hevc": quality.converts ? true : nil,
            "tamanho": AgentText.size(quality.size),
        ])
    }

    private static func describe(_ tags: AgentTags) -> [String: Any] {
        AgentText.compact([
            "titulo": tags.title,
            "artista": tags.artist.isEmpty ? nil : tags.artist,
            "album": tags.album.isEmpty ? nil : tags.album,
        ])
    }

    /// A qualidade marcada ao abrir, como na janela: a preferida; senão a mais próxima abaixo;
    /// senão a menor. `options` vem da maior para a menor.
    nonisolated static func preferredOption(_ options: [AgentQuality], level: Int) -> AgentQuality? {
        options.first { $0.level <= level } ?? options.last
    }

    // MARK: - baixar

    private func download(_ arguments: [String: Any]) async throws -> [String: Any] {
        let text = try link(arguments)
        let kind = try kind(arguments["tipo"])
        let settings = host.settings()
        let folder: URL
        if let path = arguments["pasta"] {
            guard let path = path as? String else { throw AgentFailure("pasta precisa ser o caminho da pasta, em texto.") }
            folder = try AgentFolders.validate(path, home: home)
        } else {
            folder = kind == .music ? settings.musicFolder : settings.videoFolder
        }
        let quality = try arguments["qualidade"].map { value in
            guard let quality = AgentText.quality(value) else {
                throw AgentFailure("Não entendi a qualidade \"\(value)\". Use 4K, 1440p, 1080p, 720p, 480p, 360p ou melhor.")
            }
            return quality
        }
        let format = try (arguments["formato"]).map { value in
            guard let format = (value as? String)?.lowercased().trimmingCharacters(in: .whitespaces),
                  ["m4a", "mp3", "wav"].contains(format) else {
                throw AgentFailure("Não entendi o formato \"\(value)\". Use m4a, mp3 ou wav.")
            }
            return format
        } ?? settings.preferredFormat
        let wantsItems = arguments["itens"] != nil || arguments["todos"] as? Bool == true

        var notes: [String] = []
        var orders: [AgentOrder] = []
        switch try await host.preview(link: text) {
        case .video(let video):
            if wantsItems {
                let hint = video.playlistLink.map { " Para baixar itens da playlist, use o playlist_link: \($0)" } ?? ""
                throw AgentFailure("Este link abre um vídeo, não uma playlist; itens e todos não valem aqui.\(hint)")
            }
            let order: AgentOrder
            if kind == .music {
                order = try musicOrder(video, format: format, arguments: arguments, folder: folder)
            } else {
                order = try videoOrder(video, quality: quality, preferred: settings.preferredQuality, folder: folder, notes: &notes)
            }
            orders = [order]
        case .playlist(let playlist):
            orders = try playlistOrders(playlist, kind: kind, quality: quality, preferred: settings.preferredQuality,
                                        format: format, arguments: arguments, folder: folder, notes: &notes)
        }

        try checkSpace(orders, folder: folder)
        host.enqueue(orders)
        let listed = orders.prefix(50)
        return AgentText.compact([
            "download_ids": orders.map(\.id.uuidString),
            "itens": listed.map { order in
                [
                    "download_id": order.id.uuidString,
                    "titulo": order.title,
                    (order.kind == .music ? "formato" : "qualidade"): order.label,
                ]
            },
            "itens_fora_da_lista": orders.count > listed.count ? orders.count - listed.count : nil,
            "pasta": folder.path,
            "tamanho_previsto": AgentText.size(Self.total(orders)),
            "avisos": notes.isEmpty ? nil : notes,
            "proximo_passo": "Está na fila do Downly. Acompanhe com ver_downloads (com esperar_segundos) até ficar pronto; o caminho do arquivo vem lá.",
        ])
    }

    private func videoOrder(_ video: AgentVideo, quality: AgentText.QualityRequest?, preferred: Int,
                            folder: URL, notes: inout [String]) throws -> AgentOrder {
        guard !video.qualities.isEmpty else {
            throw AgentFailure("O Downly não achou nenhuma qualidade de vídeo para baixar neste link. Tente tipo musica, se for só o som.")
        }
        let option: AgentQuality
        switch quality {
        case .best?:
            option = video.qualities[0]
        case .level(let level)?:
            option = Self.preferredOption(video.qualities, level: level)!
            if option.level != level {
                notes.append("Este vídeo não tem \(AgentText.qualityLabel(level)); vai em \(option.label). Qualidades que ele tem: \(video.qualities.map(\.label).joined(separator: ", ")).")
            }
        case nil:
            option = Self.preferredOption(video.qualities, level: preferred)!
        }
        if option.converts {
            notes.append("O \(option.label) deste vídeo vem num formato que o QuickTime não abre e vai ser convertido para HEVC no fim. Demora mais e usa o processador.")
        }
        return AgentOrder(
            link: video.link, videoID: video.id, title: video.title, channel: video.channel, duration: video.duration,
            thumbnailURL: video.thumbnailURL, choice: .video(level: option.level), label: option.label,
            expectedSize: option.size, willConvert: option.converts, folder: folder
        )
    }

    private func musicOrder(_ video: AgentVideo, format: String, arguments: [String: Any], folder: URL) throws -> AgentOrder {
        guard let option = video.musicFormats.first(where: { $0.format == format }) else {
            let offered = video.musicFormats.map(\.format).joined(separator: ", ")
            throw AgentFailure(offered.isEmpty
                ? "Este link não tem áudio para baixar como música."
                : "Este link não tem \(format.uppercased()). Formatos possíveis: \(offered).")
        }
        func text(_ key: String) throws -> String? {
            guard let value = arguments[key] else { return nil }
            guard let string = value as? String else { throw AgentFailure("\(key) precisa ser texto.") }
            return string.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var tags = video.suggestedTags
        if let title = try text("titulo") { tags.title = title }
        if let artist = try text("artista") { tags.artist = artist }
        if let album = try text("album") { tags.album = album }
        tags.title = tags.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Título vazio volta para o sugerido, como na janela.
        if tags.title.isEmpty { tags.title = video.suggestedTags.title.isEmpty ? video.title : video.suggestedTags.title }
        return AgentOrder(
            link: video.link, videoID: video.id, title: tags.title, channel: video.channel, duration: video.duration,
            thumbnailURL: video.thumbnailURL, choice: .music(format: format, tags: tags), label: option.label,
            expectedSize: option.size, willConvert: !option.keepsOriginalAudio, folder: folder
        )
    }

    private func playlistOrders(_ playlist: AgentPlaylist, kind: AgentKind, quality: AgentText.QualityRequest?,
                                preferred: Int, format: String, arguments: [String: Any], folder: URL,
                                notes: inout [String]) throws -> [AgentOrder] {
        let chosen: [AgentPlaylistItem]
        if arguments["todos"] as? Bool == true {
            chosen = playlist.items.filter { $0.link != nil }
            let skipped = playlist.items.count - chosen.count
            if skipped > 0 { notes.append("\(skipped) \(skipped == 1 ? "item ficou" : "itens ficaram") de fora por não estar disponível (privado, removido ou ao vivo).") }
        } else if let wanted = arguments["itens"] as? [Any], !wanted.isEmpty {
            var picked: [AgentPlaylistItem] = []
            var missing: [String] = []
            var unavailable: [String] = []
            for value in wanted {
                let item: AgentPlaylistItem?
                if let position = value as? NSNumber, !(value is String) {
                    let index = position.intValue - 1
                    item = playlist.items.indices.contains(index) ? playlist.items[index] : nil
                } else if let id = value as? String {
                    item = playlist.items.first { $0.id == id }
                        ?? Int(id).flatMap { playlist.items.indices.contains($0 - 1) ? playlist.items[$0 - 1] : nil }
                } else {
                    item = nil
                }
                guard let item else {
                    missing.append("\(value)")
                    continue
                }
                guard item.link != nil else {
                    unavailable.append(item.title)
                    continue
                }
                if !picked.contains(item) { picked.append(item) }
            }
            if !missing.isEmpty {
                throw AgentFailure("Não achei na playlist: \(missing.joined(separator: ", ")). Use os ids ou as posições que ler_link mostrou.")
            }
            if !unavailable.isEmpty { notes.append("Ficaram de fora por não estarem disponíveis: \(unavailable.joined(separator: "; ")).") }
            chosen = picked
        } else {
            throw AgentFailure("É uma playlist com \(playlist.itemCount) itens. Diga quais baixar em itens (ids ou posições de ler_link) ou use todos: true.")
        }
        guard !chosen.isEmpty else { throw AgentFailure("Nenhum dos itens escolhidos pode ser baixado.") }

        let choice: AgentOrder.Choice
        let label: String
        if kind == .music {
            // O núcleo lê título, artista e álbum de cada vídeo na hora de baixar.
            choice = .music(format: format, tags: nil)
            label = format.uppercased()
        } else {
            let level = switch quality {
            case .best?: AgentText.levels.last!
            case .level(let level)?: level
            case nil: preferred
            }
            choice = .video(level: level)
            label = quality == .best ? "Melhor" : AgentText.qualityLabel(level)
            notes.append("Em playlist, cada vídeo vai em \(label) ou na maior qualidade abaixo que ele tiver.")
        }
        let group = AgentOrder.Group(id: UUID(), title: playlist.title)
        return chosen.map { item in
            let title = kind == .music && !item.suggestedTags.title.isEmpty ? item.suggestedTags.title : item.title
            return AgentOrder(
                link: item.link!, videoID: item.id, title: title, channel: item.channel, duration: item.duration,
                thumbnailURL: item.thumbnailURL, choice: choice, label: label,
                expectedSize: Self.estimate(duration: item.duration, choice: choice), folder: folder, group: group
            )
        }
    }

    /// Estimativa pela duração, com as mesmas taxas médias do núcleo
    /// (`DownloadChoice.typicalBitsPerSecond`).
    nonisolated static func estimate(duration: TimeInterval?, choice: AgentOrder.Choice) -> AgentSize? {
        guard let duration, duration > 0 else { return nil }
        let audio = 130_000.0
        let bitsPerSecond: Double = switch choice {
        case .music(let format, _):
            switch format {
            case "mp3": 256_000
            case "wav": 48_000 * 16 * 2
            default: audio
            }
        case .video(let level):
            audio + videoBitsPerSecond(level)
        }
        return AgentSize(bytes: Int64(duration * bitsPerSecond / 8), isEstimate: true)
    }

    nonisolated private static func videoBitsPerSecond(_ level: Int) -> Double {
        switch level {
        case 4320...: 30_000_000
        case 2160...: 12_000_000
        case 1440...: 6_000_000
        case 1080...: 3_000_000
        case 720...: 1_500_000
        case 480...: 700_000
        case 360...: 400_000
        default: 200_000
        }
    }

    /// Soma dos tamanhos; `nil` se algum faltar (o total ficaria menor que o real).
    nonisolated static func total(_ orders: [AgentOrder]) -> AgentSize? {
        var total = AgentSize(bytes: 0, isEstimate: false)
        for order in orders {
            guard let size = order.expectedSize else { return nil }
            total.bytes += size.bytes
            total.isEstimate = total.isEstimate || size.isEstimate
        }
        return orders.isEmpty ? nil : total
    }

    /// Recusa o que claramente não cabe no disco da pasta, somando o que já está na fila para o
    /// mesmo disco não entra (a fila pode ter itens de outros discos).
    private func checkSpace(_ orders: [AgentOrder], folder: URL) throws {
        guard let needed = Self.total(orders), let free = freeSpace(folder), needed.bytes > free else { return }
        throw AgentFailure(
            "Pode não caber: precisa de \(needed.isEstimate ? "cerca de " : "")\(AgentText.bytes(needed.bytes)) e há \(AgentText.bytes(free)) livres no disco de \(folder.path). Libere espaço, escolha outra pasta ou uma qualidade menor."
        )
    }

    // MARK: - ver_downloads

    private func showDownloads(_ arguments: [String: Any]) async throws -> [String: Any] {
        let ids = try arguments["download_ids"].map { try Self.ids($0) }
        var wait = 0.0
        if let value = arguments["esperar_segundos"] {
            guard let number = value as? NSNumber else { throw AgentFailure("esperar_segundos precisa ser um número.") }
            wait = min(max(number.doubleValue, 0), Self.maximumWait)
        }
        let deadline = ContinuousClock.now + .milliseconds(Int(wait * 1000))
        var items = snapshot(ids)
        while items.contains(where: { $0.state.isActive }), ContinuousClock.now < deadline {
            try await Task.sleep(for: pollInterval)
            items = snapshot(ids)
        }
        let stillActive = items.contains { $0.state.isActive }
        var result: [String: Any] = [
            "downloads": items.map(describe),
            "resumo": Self.summary(items),
            "terminou": !stillActive,
        ]
        if ids == nil, items.isEmpty { result["resumo"] = "Nada na lista de downloads do Downly agora." }
        if stillActive, wait > 0 { result["proximo_passo"] = "Ainda em andamento. Chame ver_downloads de novo para continuar esperando." }
        return result
    }

    /// Os downloads pedidos (ou todos), com o último estado conhecido dos que saíram da lista.
    private func snapshot(_ ids: [UUID]?) -> [AgentDownload] {
        let current = host.downloads()
        for item in current { lastSeen[item.id] = item }
        guard let ids else { return current }
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return ids.map { id in
            if let item = byID[id] { return item }
            if var item = cancelled[id] ?? lastSeen[id] {
                if cancelled[id] != nil { item.state = .cancelled }
                // Saiu da lista: pronto e tirado da lista, ou cancelado.
                if item.state.isActive || isPaused(item.state) { item.state = .cancelled }
                return item
            }
            return AgentDownload(id: id, title: "", kind: .video, label: "", folderName: "",
                                 state: .failed(Self.notFound))
        }
    }

    /// Um download_id que o Downly não conhece.
    static let notFound = AgentProblem(
        title: "Não encontrado",
        suggestion: "Este download_id não está na lista do Downly. Veja ver_downloads sem ids ou ver_baixados."
    )

    private func isPaused(_ state: AgentDownload.State) -> Bool {
        if case .paused = state { return true }
        return false
    }

    private func describe(_ item: AgentDownload) -> [String: Any] {
        var values: [String: Any?] = [
            "download_id": item.id.uuidString,
            "titulo": item.title.isEmpty ? nil : item.title,
            "tipo": item.title.isEmpty ? nil : (item.kind == .music ? "musica" : "video"),
            (item.kind == .music ? "formato" : "qualidade"): item.label.isEmpty ? nil : item.label,
            "playlist": item.playlist,
            "pasta": item.folderName.isEmpty ? nil : item.folderName,
        ]
        switch item.state {
        case .waiting:
            values["estado"] = "na_fila"
        case .running(let progress):
            values["estado"] = "baixando"
            values.merge(Self.describe(progress), uniquingKeysWith: { $1 })
        case .paused(let progress):
            values["estado"] = "pausado"
            if let progress {
                values["porcentagem"] = Self.percent(progress.fraction)
                values["baixado"] = AgentText.bytes(progress.downloadedBytes)
            }
        case .completed(let result):
            values["estado"] = "pronto"
            values["arquivo"] = result.fileURL.path
            values["tamanho"] = AgentText.bytes(result.byteCount)
            if let label = result.label { values[item.kind == .music ? "formato" : "qualidade"] = label }
            if result.convertedToHEVC { values["convertido_para_hevc"] = true }
        case .failed(let problem) where problem == Self.notFound && item.title.isEmpty:
            values["estado"] = "nao_encontrado"
            values["erro"] = ["titulo": problem.title, "o_que_fazer": problem.suggestion]
        case .failed(let problem):
            values["estado"] = "falhou"
            values["erro"] = ["titulo": problem.title, "o_que_fazer": problem.suggestion]
        case .cancelled:
            values["estado"] = "cancelado"
        }
        return AgentText.compact(values)
    }

    private static func describe(_ progress: AgentProgress) -> [String: Any?] {
        let phase: String = switch progress.phase {
        case .preparing: "preparando"
        case .downloading: "baixando"
        case .merging: "juntando vídeo e áudio"
        case .converting: "convertendo"
        case .finishing: "finalizando"
        }
        return [
            "etapa": phase,
            "porcentagem": percent(progress.fraction),
            "baixado": progress.downloadedBytes > 0 ? AgentText.bytes(progress.downloadedBytes) : nil,
            "total": progress.totalBytes.map { (progress.totalIsEstimate ? "≈ " : "") + AgentText.bytes($0) },
            "velocidade": progress.bytesPerSecond.flatMap { $0.isFinite && $0 > 0 ? AgentText.bytes(Int64($0)) + "/s" : nil },
            "faltam": progress.secondsRemaining.flatMap(remaining),
        ]
    }

    private static func percent(_ fraction: Double) -> Int {
        guard fraction.isFinite else { return 0 }
        return Int((min(max(fraction, 0), 1) * 100).rounded(.down))
    }

    /// "1 min 20 s", "40 s", "1 h 5 min".
    nonisolated static func remaining(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) s" }
        if total < 3600 { return total % 60 == 0 ? "\(total / 60) min" : "\(total / 60) min \(total % 60) s" }
        return "\(total / 3600) h \((total % 3600) / 60) min"
    }

    nonisolated static func summary(_ items: [AgentDownload]) -> String {
        var counts: [(String, Int)] = []
        func add(_ name: String, _ match: (AgentDownload.State) -> Bool) {
            let count = items.filter { match($0.state) }.count
            if count > 0 { counts.append((name, count)) }
        }
        add("baixando") { if case .running = $0 { true } else { false } }
        add("na fila") { $0 == .waiting }
        add("pausado") { if case .paused = $0 { true } else { false } }
        add("pronto") { if case .completed = $0 { true } else { false } }
        add("falhou") { if case .failed = $0 { true } else { false } }
        add("cancelado") { $0 == .cancelled }
        return counts.map { "\($0.1) \($0.0)" }.joined(separator: ", ")
    }

    // MARK: - pausar, continuar, cancelar

    private enum Action { case pause, resume, cancel }

    private func control(_ arguments: [String: Any], action: Action) async throws -> [String: Any] {
        guard let value = arguments["download_ids"] else { throw AgentFailure("Mande os download_ids (de baixar ou ver_downloads).") }
        let ids = try Self.ids(value)
        guard !ids.isEmpty else { throw AgentFailure("Mande pelo menos um download_id.") }
        let current = Dictionary(host.downloads().map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var accepted: [UUID] = []
        var ignored: [[String: Any]] = []
        for id in ids {
            guard let item = current[id] else {
                ignored.append(["download_id": id.uuidString, "motivo": "não está na lista do Downly"])
                continue
            }
            let fits: Bool
            let reason: String
            switch (action, item.state) {
            case (.pause, .waiting), (.pause, .running): (fits, reason) = (true, "")
            case (.pause, _): (fits, reason) = (false, "só dá para pausar o que está baixando ou na fila")
            case (.resume, .paused), (.resume, .failed): (fits, reason) = (true, "")
            case (.resume, _): (fits, reason) = (false, "só dá para continuar o que está pausado ou falhou")
            case (.cancel, .completed): (fits, reason) = (false, "já está pronto; o arquivo não é apagado por aqui")
            case (.cancel, .cancelled): (fits, reason) = (false, "já foi cancelado")
            case (.cancel, _): (fits, reason) = (true, "")
            }
            if fits {
                accepted.append(id)
            } else {
                ignored.append(["download_id": id.uuidString, "titulo": item.title, "motivo": reason])
            }
        }
        switch action {
        case .pause: host.pause(accepted)
        case .resume: host.resume(accepted)
        case .cancel:
            for id in accepted { cancelled[id] = current[id] }
            host.cancel(accepted)
        }
        // Espera um pouco a fila confirmar, para a resposta já trazer o estado novo.
        let before = accepted.compactMap { current[$0].map { ($0.id, $0.state) } }
        let deadline = ContinuousClock.now + .seconds(3)
        var items = snapshot(accepted)
        while ContinuousClock.now < deadline, !before.isEmpty,
              zip(before, items).contains(where: { Self.sameKind($0.1, $1.state) }) {
            try await Task.sleep(for: pollInterval)
            items = snapshot(accepted)
        }
        return AgentText.compact([
            "downloads": items.map(describe),
            "ignorados": ignored.isEmpty ? nil : ignored,
        ])
    }

    private static func sameKind(_ a: AgentDownload.State, _ b: AgentDownload.State) -> Bool {
        switch (a, b) {
        case (.waiting, .waiting), (.running, .running), (.paused, .paused), (.completed, .completed),
             (.failed, .failed), (.cancelled, .cancelled): true
        default: false
        }
    }

    // MARK: - ver_baixados

    private func showLibrary(_ arguments: [String: Any]) throws -> [String: Any] {
        var records = host.library().sorted { $0.completedAt > $1.completedAt }
        if let value = arguments["tipo"] {
            let kind = try kind(value)
            records = records.filter { $0.kind == kind }
        }
        if let value = arguments["busca"] {
            guard let query = value as? String else { throw AgentFailure("busca precisa ser texto.") }
            let words = Self.fold(query).split(separator: " ").map(String.init)
            records = records.filter { record in
                let haystack = Self.fold([record.title, record.channel, record.artist, record.album]
                    .compactMap { $0 }.joined(separator: " "))
                return words.allSatisfy(haystack.contains)
            }
        }
        var limit = 30
        if let value = arguments["limite"] {
            guard let number = value as? NSNumber else { throw AgentFailure("limite precisa ser um número.") }
            limit = min(max(number.intValue, 1), 200)
        }
        let shown = records.prefix(limit)
        return AgentText.compact([
            "total": records.count,
            "itens": shown.map { record in
                AgentText.compact([
                    "id": record.id.uuidString,
                    "tipo": record.kind == .music ? "musica" : "video",
                    "titulo": record.title,
                    "canal": record.channel,
                    "artista": record.artist,
                    "album": record.album,
                    "duracao": AgentText.duration(record.duration),
                    (record.kind == .music ? "formato" : "qualidade"): record.label,
                    "tamanho": AgentText.bytes(record.byteCount),
                    "arquivo": record.filePath,
                    "arquivo_existe": FileManager.default.fileExists(atPath: record.filePath),
                    "baixado_em": AgentText.moment(record.completedAt),
                    "link": record.sourceURL,
                ])
            },
            "observacao": records.count > shown.count ? "Mostrando os \(shown.count) mais recentes. Use busca, tipo ou limite (até 200)." : nil,
        ])
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }

    // MARK: - Argumentos

    private func link(_ arguments: [String: Any]) throws -> String {
        guard let text = (arguments["link"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AgentFailure("Mande o link.")
        }
        guard text.count <= 2048, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AgentFailure("Mande o link completo, começando com https://.")
        }
        return text
    }

    private func kind(_ value: Any?) throws -> AgentKind {
        guard let value else { return .video }
        guard let text = value as? String else { throw AgentFailure("tipo precisa ser video ou musica.") }
        switch Self.fold(text.trimmingCharacters(in: .whitespaces)) {
        case "video", "videos": return .video
        case "musica", "musicas", "audio", "music": return .music
        default: throw AgentFailure("tipo precisa ser video ou musica.")
        }
    }

    private static func ids(_ value: Any) throws -> [UUID] {
        let list: [Any] = (value as? [Any]) ?? [value]
        return try list.map { item in
            guard let text = item as? String, let id = UUID(uuidString: text.trimmingCharacters(in: .whitespaces)) else {
                throw AgentFailure("download_id inválido: \(item). Use os ids que baixar ou ver_downloads devolveram.")
            }
            return id
        }
    }
}
