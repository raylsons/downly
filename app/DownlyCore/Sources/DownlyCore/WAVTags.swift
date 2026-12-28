import Foundation

/// Título, artista, álbum e capa no WAV, num bloco `id3 ` (ID3v2.3), o mesmo que o app Música
/// grava ao editar um WAV.
///
/// O ffmpeg só escreve o bloco `LIST/INFO`, que o macOS lê mal: conferido em 16/12/2026 com o
/// AVFoundation e com o importador de áudio do Spotlight, o título com acento vira "MarÃ©" e o
/// álbum some. Com o bloco `id3 ` os três aparecem certos, com acentos, e a capa também.
enum WAVTags {
    enum Failure: Error, Equatable {
        case notWAV
    }

    enum Outcome: Equatable {
        /// O bloco `id3 ` foi gravado.
        case tagged
        /// O arquivo não comporta o bloco: ficou como o ffmpeg entregou, válido, só com o
        /// `LIST/INFO` do ffmpeg. Acontece com WAV acima de 4 GB (cerca de 6 h 45 min em
        /// 16 bits estéreo a 44,1 kHz), que o ffmpeg grava como RF64.
        case skippedTooLarge
    }

    /// Maior tamanho que o campo de 32 bits do cabeçalho RIFF guarda.
    static let riffLimit = UInt64(UInt32.max)

    /// Acrescenta o bloco `id3 ` no fim do WAV e corrige o tamanho no cabeçalho RIFF.
    ///
    /// Confere o tamanho antes de escrever qualquer byte: se o arquivo com o bloco passar do
    /// limite do RIFF, ou se já for RF64, não mexe nele. `limit` só muda nos testes.
    @discardableResult
    static func append(to url: URL, metadata: MusicMetadata, coverJPEG: Data?,
                       limit: UInt64 = riffLimit) throws -> Outcome {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: 0)
        let header = try handle.read(upToCount: 12) ?? Data()
        guard header.count == 12, header.suffix(4) == Data("WAVE".utf8) else { throw Failure.notWAV }
        // RF64 (ou BW64): o ffmpeg passou para 64 bits porque o arquivo passou de 4 GB.
        if [Data("RF64".utf8), Data("BW64".utf8)].contains(header.prefix(4)) { return .skippedTooLarge }
        guard header.prefix(4) == Data("RIFF".utf8) else { throw Failure.notWAV }

        let length = try handle.seekToEnd()
        // Blocos RIFF começam em posição par.
        let padding: UInt64 = length % 2
        let tag = ID3v23.tag(metadata: metadata, coverJPEG: coverJPEG)
        var chunk = Data("id3 ".utf8)
        chunk.append(littleEndian: UInt32(clamping: tag.count))
        chunk.append(tag)
        if tag.count % 2 == 1 { chunk.append(0) }
        let riffSize = length + padding + UInt64(chunk.count) - 8
        guard riffSize <= min(limit, riffLimit) else { return .skippedTooLarge }

        if padding == 1 { try handle.write(contentsOf: Data([0])) }
        try handle.write(contentsOf: chunk)
        try handle.seek(toOffset: 4)
        var size = Data()
        size.append(littleEndian: UInt32(riffSize))
        try handle.write(contentsOf: size)
        return .tagged
    }
}

/// Monta uma etiqueta ID3v2.3 com texto em UTF-16 (acentos certos) e capa JPEG.
enum ID3v23 {
    static func tag(metadata: MusicMetadata, coverJPEG: Data?) -> Data {
        var frames = Data()
        for (id, value) in [("TIT2", metadata.title), ("TPE1", metadata.artist), ("TALB", metadata.album)] where !value.isEmpty {
            var body = Data([0x01]) // UTF-16 com BOM
            body.append(contentsOf: [0xFF, 0xFE])
            for unit in value.utf16 { body.append(littleEndian: unit) }
            frames.append(frame(id, body))
        }
        if let coverJPEG, !coverJPEG.isEmpty {
            var body = Data([0x00]) // descrição em ISO-8859-1
            body.append(Data("image/jpeg".utf8))
            body.append(0)
            body.append(0x03) // capa (frente)
            body.append(0) // descrição vazia
            body.append(coverJPEG)
            frames.append(frame("APIC", body))
        }
        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [0x03, 0x00, 0x00])
        tag.append(syncsafe(UInt32(frames.count)))
        tag.append(frames)
        return tag
    }

    private static func frame(_ id: String, _ body: Data) -> Data {
        var frame = Data(id.utf8)
        frame.append(bigEndian: UInt32(body.count))
        frame.append(contentsOf: [0x00, 0x00])
        frame.append(body)
        return frame
    }

    /// Tamanho do cabeçalho: 4 bytes de 7 bits.
    static func syncsafe(_ value: UInt32) -> Data {
        Data([21, 14, 7, 0].map { UInt8((value >> UInt32($0)) & 0x7F) })
    }
}

private extension Data {
    mutating func append(littleEndian value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append(littleEndian value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append(bigEndian value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
