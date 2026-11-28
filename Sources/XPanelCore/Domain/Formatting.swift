import Foundation

enum Fmt {
    private static let units = [L("fmt.unit.b"), L("fmt.unit.kb"), L("fmt.unit.mb"), L("fmt.unit.gb"), L("fmt.unit.tb"), L("fmt.unit.pb")]

    static func bytes(_ v: Double) -> String {
        var x = max(0, v), i = 0
        while x >= 1024, i < units.count - 1 { x /= 1024; i += 1 }
        let s = i == 0 ? String(Int(x)) : (x >= 100 ? String(format: "%.0f", x) : String(format: "%.1f", x))
        return "\(localDecimal(s)) \(units[i])"
    }
    static func bytes(_ v: Int64) -> String { bytes(Double(v)) }
    static func speed(_ v: Double) -> String { let b = bytes(v); return L("fmt.speed \(b)") }

    /// Полный перечень на 40 инбаундов занимает полэкрана: показываем начало и сколько ещё
    static func list(_ items: [String], limit: Int = 3) -> String {
        guard items.count > limit else { return items.joined(separator: ", ") }
        return L("list.andMore \(items.prefix(limit).joined(separator: ", ")) \(items.count - limit)")
    }

    static func pair(_ a: Double, _ b: Double) -> String {
        let x = bytes(a), y = bytes(b)
        let ux = x.split(separator: " ").last, uy = y.split(separator: " ").last
        if ux == uy, let n = x.split(separator: " ").first { return "\(n) / \(y)" }
        return "\(x) / \(y)"
    }

    static func uptime(_ s: Double) -> String {
        let t = Int(s)
        let d = t / 86400, h = (t % 86400) / 3600, m = (t % 3600) / 60
        if d > 0 { return L("fmt.uptime.days \(d) \(h)") }
        if h > 0 { return L("fmt.uptime.hours \(h) \(m)") }
        return L("fmt.uptime.minutes \(m)")
    }

    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = L10n.locale
        // Порядок дня и месяца у языков разный: шаблон из каталога, а не по региону системы
        f.dateFormat = L("fmt.dateFormat")
        return f
    }()

    static func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.locale
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }

    /// Срок в середине строки («online, no expiry»): с маленькой буквы
    static func expiryInline(_ c: PanelClient) -> String {
        let s = expiry(c)
        return s.prefix(1).lowercased() + s.dropFirst()
    }

    static func expiry(_ c: PanelClient) -> String {
        if let days = c.delayedDays { return L("fmt.expiry.afterFirstUse \(days)") }
        guard let d = c.expiryDate else { return L("fmt.expiry.never") }
        let day = date.string(from: d)
        if d < Date() { return L("fmt.expiry.expired \(day)") }
        let left = Int(d.timeIntervalSinceNow / 86400)
        return left < 1 ? L("fmt.expiry.today") : L("fmt.expiry.daysLeft \(day) \(left)")
    }
}

extension Fmt {
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); return f
    }()
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let logOut: DateFormatter = {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = "dd.MM.yyyy HH:mm:ss"
        return f
    }()

    /// 3.x отдаёт время журнала в UTC (ISO 8601), показываем в местном; другое — как пришло
    static func logTime(_ s: String) -> String {
        guard let d = isoPlain.date(from: s) ?? isoFrac.date(from: s) else { return s }
        return logOut.string(from: d)
    }

    static func number(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : localDecimal(String(format: "%.1f", v))
    }

    /// String(format:) всегда пишет точку; разделитель — по языку интерфейса
    static func localDecimal(_ s: String) -> String { s.replacingOccurrences(of: ".", with: decimalSeparator) }
    private static let decimalSeparator = L10n.locale.decimalSeparator ?? "."
}
