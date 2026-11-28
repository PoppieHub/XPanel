import Foundation

enum Presets {
    static let serverFlags = [
        "🇳🇱", "🇩🇪", "🇫🇮", "🇸🇪", "🇫🇷", "🇬🇧", "🇺🇸", "🇨🇦", "🇨🇭", "🇦🇹", "🇵🇱", "🇨🇿", "🇱🇻", "🇱🇹", "🇪🇪", "🇳🇴",
        "🇮🇹", "🇪🇸", "🇹🇷", "🇰🇿", "🇬🇪", "🇦🇲", "🇷🇺", "🇯🇵", "🇸🇬", "🇭🇰", "🇦🇪", "🇮🇳", "🇧🇷", "🇦🇺", "🇮🇪", "🇮🇸",
    ]
    static let serverSymbols = ["⚡️", "🚀", "🛡️", "🌍", "🏠", "💼", "🧪", "🔥", "⭐️", "🌙", "☁️", "🎮", "🧭", "🔒", "📡", "🐳"]

    static let traffic: [(Double, String)] = [0, 10, 50, 100, 300, 500, 1024].map { ($0, trafficText($0)) }
    static let days: [(Int, String)] = [
        (0, L("presets.days.noExpiry")), (7, L("presets.days.week")), (30, L("presets.days.month")),
        (90, L("presets.days.threeMonths")), (180, L("presets.days.halfYear")), (365, L("presets.days.year")),
    ]
    static let devices: [(Int, String)] = [0, 1, 2, 3, 5].map { ($0, devicesText($0)) }

    static let trafficStops: [(Double, String)] = [
        (10, "10"), (50, "50"), (100, "100"), (300, "300"),
        (500, "500"), (1024, L("presets.stop.oneTB")), (0, "∞"),
    ]
    static let dayStops: [(Double, String)] = [
        (7, L("presets.stop.days \(7)")), (30, L("presets.stop.months \(1)")), (90, L("presets.stop.months \(3)")),
        (180, L("presets.stop.months \(6)")), (365, L("presets.stop.oneYear")), (0, "∞"),
    ]
    static let deviceStops: [(Double, String)] = [(1, "1"), (2, "2"), (3, "3"), (5, "5"), (10, "10"), (0, "∞")]

    static func trafficText(_ gb: Double) -> String {
        if gb <= 0 { return L("presets.unlimited") }
        if gb >= 1024, gb.truncatingRemainder(dividingBy: 1024) == 0 { let tb = Int(gb / 1024); return L("presets.tb \(tb)") }
        let n = Fmt.number(gb)
        return L("presets.gb \(n)")
    }

    static func daysText(_ d: Int) -> String {
        days.first { $0.0 == d }?.1 ?? L("presets.days \(d)")
    }

    static func devicesText(_ n: Int) -> String {
        n <= 0 ? L("presets.unlimited") : L("presets.devices \(n)")
    }

    private static func number(_ s: String) -> Double? {
        let digits = s.replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).joined()
        return Double(digits)
    }

    private static func unit(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.letters.inverted).joined()
    }

    private static func isUnlimited(_ s: String) -> Bool {
        let t = s.lowercased()
        return InputWords.unlimited.contains { t.contains($0) }
    }

    static func parseTraffic(_ s: String) -> Double? {
        if isUnlimited(s) { return 0 }
        guard let n = number(s), n >= 0 else { return nil }
        let t = s.lowercased()
        return InputWords.terabytes.contains { t.contains($0) } ? n * 1024 : n
    }

    static func parseDays(_ s: String) -> Int? {
        if isUnlimited(s) { return 0 }
        guard let n = number(s), n >= 0 else { return nil }
        let t = s.lowercased(), u = unit(s)
        let years = InputWords.years.contains { t.contains($0) } || u.hasPrefix("y")
        let months = InputWords.months.contains { t.contains($0) } || u.hasPrefix("mo")
        let weeks = InputWords.weeks.contains { t.contains($0) } || u.hasPrefix("w")
        let mult: Double = years ? 365 : months ? 30 : weeks ? 7 : 1
        return Int((n * mult).rounded())
    }

    static func parseDevices(_ s: String) -> Int? {
        if isUnlimited(s) { return 0 }
        guard let n = number(s), n >= 0, n <= 100 else { return nil }
        return Int(n)
    }
}
