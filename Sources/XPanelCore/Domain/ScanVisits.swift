import Foundation

/// Визит: попадания из одной сети одного источника, между которыми меньше пяти минут
struct ScanVisit: Identifiable, Hashable, Sendable {
    let id: String
    let source: ScanSource
    let network: String
    let label: String
    let hits: [ScanHit]

    var start: Date { hits.first?.time ?? .distantPast }
    var end: Date { hits.last?.time ?? .distantPast }
    var duration: TimeInterval { end.timeIntervalSince(start) }
    var ports: [Int] { Array(Set(hits.map(\.port).filter { $0 > 0 })).sorted() }
    var addresses: [String] {
        var seen = Set<String>()
        return hits.map(\.ip).filter { seen.insert($0).inserted }
    }
    /// Видел сайт — значит, режим сработал: сайт показан, остальное отброшено. Иначе отброшен, если хоть что-то отброшено
    var outcome: ScanAction {
        if hits.contains(where: { $0.action == .web }) { return .web }
        return hits.contains(where: { $0.action == .drop }) ? .drop : .pass
    }

    /// Цель для своих правил: единственный адрес или общая сеть /24 всех адресов визита
    var ruleTarget: String? {
        let a = addresses
        if a.count == 1 { return a[0] }
        let nets = Set(a.map(Self.slash24))
        if nets.count == 1, let n = nets.first, !n.isEmpty { return n }
        return nil
    }

    static func slash24(_ ip: String) -> String {
        let p = ip.split(separator: ".")
        guard p.count == 4, !ip.contains(":") else { return "" }
        return "\(p[0]).\(p[1]).\(p[2]).0/24"
    }

    /// Новые визиты сверху. Без сети из списка визит собирается по /24 (IPv4) или по самому адресу
    static func group(_ hits: [ScanHit], gap: TimeInterval = 300) -> [ScanVisit] {
        var open: [String: Int] = [:]
        var buckets: [(key: String, hits: [ScanHit])] = []
        for h in hits.sorted(by: { $0.time < $1.time }) {
            let net = h.network.isEmpty ? (slash24(h.ip).isEmpty ? h.ip : slash24(h.ip)) : h.network
            let key = h.source.rawValue + "|" + net
            if let i = open[key], let last = buckets[i].hits.last, h.time.timeIntervalSince(last.time) <= gap {
                buckets[i].hits.append(h)
            } else {
                open[key] = buckets.count
                buckets.append((key, [h]))
            }
        }
        return buckets.reversed().map { b in
            let first = b.hits[0]
            let net = String(b.key.split(separator: "|", maxSplits: 1).last ?? "")
            return ScanVisit(
                id: b.key + "|" + String(Int(first.time.timeIntervalSince1970)), source: first.source, network: net,
                label: b.hits.first { !$0.label.isEmpty }?.label ?? "", hits: b.hits)
        }
    }
}

enum ScanPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month
    var id: String { rawValue }
    var bucket: TimeInterval {
        switch self {
        case .day: 3600
        case .week: 6 * 3600
        case .month: 86400
        }
    }
    var buckets: Int {
        switch self {
        case .day: 24
        case .week: 28
        case .month: 30
        }
    }
    var length: TimeInterval { bucket * Double(buckets) }

    /// Окно шкалы кончается на ближайшем целом часе (сутки) или полуночи: подписи шкалы — круглые
    func window(now: Date, calendar: Calendar = .current) -> (from: Date, to: Date) {
        let to: Date
        if self == .day {
            let h = calendar.dateInterval(of: .hour, for: now) ?? DateInterval(start: now, duration: 0)
            to = h.start.addingTimeInterval(3600)
        } else {
            to = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        }
        return (to.addingTimeInterval(-length), to)
    }

    /// Сколько делений шкалы: каждые 6 часов, каждый день, каждые 6 дней
    var ticks: Int {
        switch self {
        case .day: 5
        case .week: 8
        case .month: 6
        }
    }
}

/// Журнал визитов для таблиц: одна строка — одна запись агента, время в ISO 8601 с часовым поясом
enum ScanExport {
    static let header = "time,source,address,port,protocol,result,network,owner"

    static func csv(_ hits: [ScanHit]) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = [.withInternetDateTime]
        let rows = hits.sorted { $0.time < $1.time }.map { h in
            [f.string(from: h.time), h.source.rawValue, h.ip, String(h.port), h.proto, h.action.rawValue, h.network, h.label].map(field)
                .joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    /// Кавычки — только когда нужны: запятая, кавычка или перенос в поле (владелец сети бывает «Org, Inc.»)
    private static func field(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
