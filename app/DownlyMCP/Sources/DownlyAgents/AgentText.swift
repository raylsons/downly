import Foundation

/// Textos e números como o agente recebe: tamanhos em português ("379 MB"), duração ("3:45") e a
/// leitura da qualidade pedida ("4K", "1080p", 720, "melhor").
enum AgentText {
    static let levels = [144, 240, 360, 480, 720, 1080, 1440, 2160, 4320]

    /// "4K", "1080p".
    static func qualityLabel(_ level: Int) -> String {
        switch level {
        case 4320: "8K"
        case 2160: "4K"
        default: "\(level)p"
        }
    }

    enum QualityRequest: Equatable {
        case level(Int)
        /// A maior que o vídeo tiver.
        case best
    }

    /// Lê a qualidade pedida. `nil` quando não dá para entender.
    static func quality(_ value: Any) -> QualityRequest? {
        if let number = value as? NSNumber {
            let level = number.intValue
            return levels.contains(level) ? .level(level) : nil
        }
        guard let text = value as? String else { return nil }
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
        switch key {
        case "melhor", "maior", "maxima", "max", "best": return .best
        case "8k": return .level(4320)
        case "4k", "uhd": return .level(2160)
        case "2k", "qhd": return .level(1440)
        case "full hd", "fullhd", "fhd": return .level(1080)
        case "hd": return .level(720)
        default:
            let digits = key.hasSuffix("p") ? String(key.dropLast()) : key
            guard let level = Int(digits), levels.contains(level) else { return nil }
            return .level(level)
        }
    }

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file).locale(Locale(identifier: "pt_BR")))
    }

    /// `{"bytes": 397000000, "texto": "≈ 397 MB", "estimado": true}`.
    static func size(_ size: AgentSize?) -> [String: Any]? {
        guard let size else { return nil }
        return [
            "bytes": size.bytes,
            "texto": (size.isEstimate ? "≈ " : "") + bytes(size.bytes),
            "estimado": size.isEstimate,
        ]
    }

    /// "3:45", "1:02:03".
    static func duration(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "2026-12-17".
    static func day(_ date: Date?) -> String? {
        guard let date else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Data e hora local em ISO 8601 ("2026-12-17T11:52:03-04:00").
    static func moment(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current))
    }

    /// Tira vazios do dicionário (o JSON fica curto e sem `null`).
    static func compact(_ values: [String: Any?]) -> [String: Any] {
        values.compactMapValues { $0 }
    }
}
