import Darwin
import Foundation

/// Nomes de arquivo legíveis e movimentação sem sobrescrever nada.
public enum FileNaming {
    /// Limpa um título para virar nome de arquivo: tira `/`, `:` e caracteres de controle,
    /// espaços e pontos nas pontas, e corta em 180 bytes (o APFS aceita 255).
    public static func sanitize(_ title: String, fallback: String) -> String {
        var s = title.precomposedStringWithCanonicalMapping
        s = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: " -")
        s = String(String.UnicodeScalarView(s.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) ? " " : $0
        }))
        s = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        while s.utf8.count > 180 { s.removeLast() }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return s.isEmpty ? fallback : s
    }

    /// Move `source` para `folder/baseName.ext`. Se já existir, usa "baseName (2).ext",
    /// "(3)" e assim por diante. Nunca sobrescreve: a troca usa `RENAME_EXCL`, que falha de
    /// forma atômica se o nome já estiver ocupado. Entre volumes diferentes, copia para um nome
    /// temporário oculto na pasta de destino e renomeia do mesmo jeito.
    ///
    /// A pasta só é criada com `createFolder` (a pasta padrão, Filmes ou Música). Uma pasta
    /// escolhida pela pessoa que não existe mais (apagada, renomeada, disco desconectado) não é
    /// recriada: lança `DownlyError.destinationMissing` e `source` fica onde está.
    public static func moveWithoutOverwriting(
        _ source: URL, to folder: URL, baseName: String, fileExtension: String, createFolder: Bool = false
    ) throws -> URL {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if !fm.fileExists(atPath: folder.path, isDirectory: &isDirectory) || !isDirectory.boolValue {
            guard createFolder else { throw DownlyError.destinationMissing(path: folder.path) }
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        var staged = source
        var isCopy = false
        var moved = false
        defer { if isCopy && !moved { try? fm.removeItem(at: staged) } }

        func fail(_ code: Int32) -> POSIXError { POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }

        var n = 1
        while n <= 10_000 {
            let name = n == 1 ? baseName : "\(baseName) (\(n))"
            let target = folder.appending(path: "\(name).\(fileExtension)", directoryHint: .notDirectory)
            if renamex_np(staged.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                moved = true
                if isCopy { try? fm.removeItem(at: source) }
                return target
            }
            let code = errno
            if code == EEXIST {
                n += 1
            } else if code == EXDEV && !isCopy {
                // Outro volume: copia para dentro da pasta de destino e tenta o mesmo nome de novo.
                let temp = folder.appending(path: ".downly-\(UUID().uuidString).\(fileExtension)")
                try fm.copyItem(at: source, to: temp)
                staged = temp
                isCopy = true
            } else {
                throw fail(code)
            }
        }
        throw fail(EEXIST)
    }

    /// Tamanho real em disco.
    static func size(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    /// Espaço livre no volume da pasta (ou da pasta-mãe mais próxima que exista).
    static func availableCapacity(at folder: URL) -> Int64? {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}

/// Pasta de trabalho de cada item: arquivos parciais, JSON da prévia e o plano escolhido.
/// Fica em `~/Library/Application Support/Downly/Parciais/<id do item>/`.
struct WorkArea: Sendable {
    let root: URL

    struct SavedState: Codable, Sendable {
        var videoID: String
        var choice: DownloadChoice
        var videoPlan: VideoPlan?
        var audioPlan: AudioPlan?
        /// O arquivo final já está pronto nesta pasta; faltou só levá-lo ao destino.
        var ready: ReadyFile? = nil
    }

    /// Arquivo pronto e conferido que não chegou à pasta de destino (pasta sumida, disco
    /// desconectado ou cheio). Tentar de novo só o move, sem baixar nem converter de novo.
    struct ReadyFile: Codable, Sendable, Hashable {
        /// Nome do arquivo dentro da pasta de trabalho ("midia.mp4", "convertido.mp4", "final.mp3").
        var fileName: String
        var baseName: String
        var fileExtension: String
        var title: String
        var duration: Double?
        var quality: VideoQuality?
        var videoCodec: VideoCodec?
        var audioFormat: AudioFormat?
        var convertedToHEVC: Bool
    }

    /// O arquivo pronto deste item, se ainda está na pasta de trabalho e o plano é o mesmo.
    func readyFile(_ id: UUID, choice: DownloadChoice) -> (ReadyFile, URL)? {
        guard let state = loadState(id), state.choice == choice, let ready = state.ready,
              !ready.fileName.isEmpty, !ready.fileName.contains("/"), ready.fileName != "..", ready.fileName != "."
        else { return nil }
        let file = folder(for: id).appending(path: ready.fileName, directoryHint: .notDirectory)
        return FileManager.default.fileExists(atPath: file.path) ? (ready, file) : nil
    }

    /// Anota que o arquivo final está pronto (antes de mover para o destino).
    func markReady(_ ready: ReadyFile, videoID: String, choice: DownloadChoice, for id: UUID) {
        var state = loadState(id) ?? SavedState(videoID: videoID, choice: choice)
        state.ready = ready
        do { try saveState(state, for: id) } catch { NSLog("Downly: não foi possível anotar o arquivo pronto: \(error)") }
    }

    func folder(for id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    func prepare(_ id: UUID) throws -> URL {
        let folder = folder(for: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func loadState(_ id: UUID) -> SavedState? {
        let url = folder(for: id).appending(path: "estado.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedState.self, from: data)
    }

    func saveState(_ state: SavedState, for id: UUID) throws {
        let url = folder(for: id).appending(path: "estado.json")
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    /// Apaga os arquivos de mídia parciais, mantendo a pasta (plano trocado).
    func clearMedia(_ id: UUID) {
        let folder = folder(for: id)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent != "info.json" && file.lastPathComponent != "estado.json" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Apaga só a pasta deste item.
    func discard(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    func hasPartials(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: id).path)
    }
}
