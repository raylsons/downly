import Foundation

/// Conversões feitas pelo próprio Downly com o ffmpeg embutido, com progresso por
/// `-progress pipe:1` (formato de máquina, não a linha de status para humanos).
enum FFmpegJobs {
    /// Recodifica para o QuickTime: vídeo VP9/AV1 vira HEVC (`hevc_videotoolbox`, tag `hvc1`)
    /// e áudio que não for AAC vira AAC (`aac_at`). O que já for compatível é copiado.
    static func makeQuickTimeCompatible(
        input: URL, output: URL, convertVideo: Bool, convertAudio: Bool,
        duration: Double?, tools: ResolvedTools, onFraction: @escaping @Sendable (Double, Double?) -> Void
    ) async throws {
        var args = ["-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", input.path,
                    "-map", "0:v:0", "-map", "0:a:0?"]
        if convertVideo {
            // -q:v 65: medido neste Mac, 4K VP9 de 6,5 Mbit/s → HEVC de 3,4 Mbit/s, ~100 quadros/s no M4.
            args += ["-c:v", "hevc_videotoolbox", "-q:v", "65", "-tag:v", "hvc1"]
        } else {
            args += ["-c:v", "copy"]
        }
        args += convertAudio ? ["-c:a", "aac_at", "-b:a", "192k"] : ["-c:a", "copy"]
        args += ["-map_metadata", "0", "-movflags", "+faststart",
                 "-progress", "pipe:1", "-nostats", output.path]
        try await run(args, duration: duration, tools: tools, onFraction: onFraction)
    }

    /// Corte central quadrado da capa, até 1200 px.
    static let squareCoverFilter = "crop='min(iw,ih)':'min(iw,ih)',scale='min(iw,1200)':-2,format=yuvj420p"

    /// Música final: formato pedido, título/artista/álbum e capa quadrada (corte central).
    /// No WAV o ffmpeg não grava capa nem tags que o macOS leia certo: a capa vira um JPEG
    /// quadrado e tudo vai num bloco `id3 ` acrescentado no fim (`WAVTags`).
    static func finishMusic(
        audio: URL, cover: URL?, output: URL, format: AudioFormat, metadata: MusicMetadata,
        copyAudio: Bool, duration: Double?, tools: ResolvedTools,
        onFraction: @escaping @Sendable (Double, Double?) -> Void
    ) async throws {
        let useCover = format == .wav ? nil : cover
        var args = ["-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", audio.path]
        if let useCover { args += ["-i", useCover.path] }
        args += ["-map", "0:a:0"]
        if useCover != nil {
            args += ["-map", "1:v:0", "-c:v", "mjpeg",
                     "-filter:v", squareCoverFilter,
                     "-disposition:v:0", "attached_pic"]
        }
        switch format {
        case .m4a:
            args += copyAudio ? ["-c:a", "copy"] : ["-c:a", "aac_at", "-b:a", "256k"]
            args += ["-movflags", "+faststart"]
        case .mp3:
            args += ["-c:a", "libmp3lame", "-b:a", "256k", "-id3v2_version", "3"]
        case .wav:
            // Acima de 4 GB o ffmpeg, por padrão, deixa o RIFF com 0xFFFFFFFF e avisa que o
            // arquivo "vai sair quebrado": o AVFoundation lê só os primeiros 4 GB (conferido em
            // 16/12/2026 com 23.000 s de áudio: 22.369 s lidos). Com `-rf64 auto` o arquivo
            // passa a RF64 só quando precisa, e o AVFoundation lê a duração inteira; abaixo
            // disso continua RIFF comum, com um bloco JUNK reservado no cabeçalho.
            args += ["-c:a", "pcm_s16le", "-rf64", "auto"]
        }
        args += ["-map_metadata", "-1"]
        for (key, value) in [("title", metadata.title), ("artist", metadata.artist), ("album", metadata.album)]
        where !value.isEmpty {
            args += ["-metadata", "\(key)=\(value)"]
        }
        args += ["-progress", "pipe:1", "-nostats", output.path]
        try await run(args, duration: duration, tools: tools, onFraction: onFraction)

        if format == .wav {
            var jpeg: Data?
            if let cover {
                let square = output.deletingLastPathComponent().appending(path: "capa-quadrada.jpg")
                try await run(["-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", cover.path,
                               "-frames:v", "1", "-filter:v", squareCoverFilter, "-q:v", "3", square.path],
                              duration: nil, tools: tools, onFraction: { _, _ in })
                jpeg = try? Data(contentsOf: square)
            }
            // Acima de 4 GB o WAV vai sem o bloco id3 (só com o INFO do ffmpeg), mas vai.
            try WAVTags.append(to: output, metadata: metadata, coverJPEG: jpeg)
        }
    }

    private static func run(
        _ args: [String], duration: Double?, tools: ResolvedTools,
        onFraction: @escaping @Sendable (Double, Double?) -> Void
    ) async throws {
        let started = Date()
        let result = try await ProcessRunner.run(
            tools.paths.ffmpeg, arguments: args, environment: tools.environment
        ) { channel, line in
            guard channel == .stdout, let duration, duration > 0 else { return }
            if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst("out_time_us=".count)), us > 0 {
                let fraction = min(1, us / 1_000_000 / duration)
                let elapsed = Date().timeIntervalSince(started)
                let remaining = fraction > 0.02 ? elapsed / fraction * (1 - fraction) : nil
                onFraction(fraction, remaining)
            }
        }
        guard result.exitCode == 0 else {
            throw ErrorClassifier.classify(stderr: "ffmpeg: " + result.stderr, exitCode: result.exitCode)
        }
        onFraction(1, 0)
    }
}
