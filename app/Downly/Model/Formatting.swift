import DownlyCore
import Foundation

/// Textos com números, em português do Brasil: duração, data, tamanho e tempo
/// restante.
enum Formatting {
    static let locale = Locale(identifier: "pt_BR")

    /// "12:38", "1:02:03". Nunca negativo.
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// "publicado em 4 de dezembro" no ano corrente; "publicado em 22 de
    /// novembro de 2013" nos outros. A data do núcleo é meio-dia UTC do dia
    /// informado pelo YouTube, então o dia é lido em UTC.
    static func published(_ date: Date, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = sameYear ? "d 'de' MMMM" : "d 'de' MMMM 'de' y"
        return "publicado em " + formatter.string(from: date)
    }

    // MARK: - Tamanho

    private static let units = ["bytes", "KB", "MB", "GB", "TB"]

    /// Unidade decimal (como o Finder) adequada ao valor. Conta o arredondamento: 999,96 MB
    /// sai como "1,00 GB", não "1000 MB".
    static func unitIndex(for bytes: Int64) -> Int {
        var index = 0
        var value = Double(max(bytes, 0))
        while index < units.count - 1 {
            // De 100 para cima o número sai sem casa: 999,6 já mostraria "1000".
            guard value.rounded() >= 1000 else { break }
            value /= 1000
            index += 1
        }
        return index
    }

    /// Quantas casas decimais um valor leva na unidade dada. Regra única para todo tamanho do
    /// app (opções, linhas, totais, progresso), tirada das imagens 3, 4, 6 e 8:
    ///
    /// - bytes e KB: sem casa ("512 KB");
    /// - abaixo de 10: uma casa em MB ("4,0 MB", "8,1 MB") e até duas em GB ou mais ("1,7 GB",
    ///   "1,01 GB"), sem zero sobrando na segunda;
    /// - de 10 a 100: uma casa, sem ",0" ("17,6 MB", "44,5 MB", "23 MB");
    /// - de 100 para cima: sem casa ("379 MB", "632 MB").
    static func number(_ bytes: Int64, unit: Int) -> String {
        let value = Double(max(bytes, 0)) / pow(1000, Double(unit))
        var text: String
        if unit <= 1 {
            text = format(value, decimals: 0)
        } else if (value * 100).rounded() / 100 < 10 {
            text = format(value, decimals: unit >= 3 ? 2 : 1)
            // A segunda casa só fica se não for zero: "1,70" vira "1,7"; a primeira fica sempre.
            if unit >= 3, text.hasSuffix("0") { text.removeLast() }
            // 9,96 MB arredonda para "10,0": cai na faixa de cima.
            if text.hasPrefix("10,") { text = format(value, decimals: 1).replacingOccurrences(of: ",0", with: "") }
        } else if (value * 10).rounded() / 10 < 100 {
            text = format(value, decimals: 1)
            if text.hasSuffix(",0") { text.removeLast(2) }
        } else {
            text = format(value, decimals: 0)
        }
        return text
    }

    private static func format(_ value: Double, decimals: Int) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(decimals)).grouping(.never))
    }

    /// "379 MB", "4,0 MB", "1,7 GB": tamanho de um arquivo ou de uma soma (mesma regra).
    static func bytes(_ bytes: Int64) -> String {
        let unit = unitIndex(for: bytes)
        return "\(number(bytes, unit: unit)) \(units[unit])"
    }

    /// Tamanho de uma opção: "379 MB" ou, se for estimado, "≈ 379 MB".
    static func size(_ size: SizeEstimate) -> String {
        (size.isEstimate ? "≈ " : "") + bytes(size.bytes)
    }

    /// Para o VoiceOver: "cerca de 379 MB".
    static func spokenSize(_ size: SizeEstimate) -> String {
        (size.isEstimate ? "cerca de " : "") + bytes(size.bytes)
    }

    /// "243 de 379 MB", na unidade do total. Sem total: "243 MB".
    static func progressBytes(downloaded: Int64, total: Int64?, totalIsEstimate: Bool) -> String {
        guard let total, total > 0 else { return bytes(downloaded) }
        let unit = unitIndex(for: total)
        let approx = totalIsEstimate ? "≈ " : ""
        return "\(number(min(downloaded, total), unit: unit)) de \(approx)\(number(total, unit: unit)) \(units[unit])"
    }

    // MARK: - Tempo restante

    /// "faltam 16 segundos", "falta 1 minuto", "faltam 2 horas e 5 minutos".
    /// `nil` quando não dá para saber.
    static func timeRemaining(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded(.up))
        if total < 60 {
            let n = max(1, total)
            return n == 1 ? "falta 1 segundo" : "faltam \(n) segundos"
        }
        let minutes = Int((Double(total) / 60).rounded())
        if minutes < 60 {
            return minutes == 1 ? "falta 1 minuto" : "faltam \(minutes) minutos"
        }
        let hours = minutes / 60
        let rest = minutes % 60
        let hoursText = hours == 1 ? "1 hora" : "\(hours) horas"
        if rest == 0 {
            return hours == 1 ? "falta 1 hora" : "faltam \(hoursText)"
        }
        let restText = rest == 1 ? "1 minuto" : "\(rest) minutos"
        return "faltam \(hoursText) e \(restText)"
    }

    /// Inteiro com separador de milhar: "1.597".
    static func integer(_ n: Int) -> String {
        n.formatted(.number.locale(locale).grouping(.automatic))
    }

    /// "64%".
    static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded(.down)))%"
    }
}
