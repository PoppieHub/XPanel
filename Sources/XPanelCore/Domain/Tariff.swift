import Foundation

/// Тариф выдачи: инбаунды, трафик, срок, устройства
struct Tariff: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var inboundIds: [Int]
    /// 0 — без лимита
    var limitGB: Double = 0
    /// 0 — бессрочно
    var days: Int = 0
    var startOnFirstUse = true
    /// 0 — без лимита
    var limitIp = 0
    /// Стартовый тариф: название берётся из перевода (следует за языком), пока пользователь его не переименовал
    var starter: Starter?

    enum Starter: String, Codable {
        case unlimited, trial
        var title: String {
            switch self {
            case .unlimited: return L("service.tariff.unlimited")
            case .trial: return L("service.tariff.trial")
            }
        }
    }

    var title: String { starter?.title ?? name }

    func forEditing() -> Tariff {
        var t = self
        t.name = title
        return t
    }

    /// После редактора: своё название отвязывает стартовый тариф от перевода
    mutating func finishEditing() {
        name = name.trimmingCharacters(in: .whitespaces)
        if let s = starter, name != s.title { starter = nil }
    }

    func request(people: [String]) -> IssueRequest {
        var r = IssueRequest()
        r.inboundIds = Set(inboundIds)
        r.people = people
        r.limitGB = limitGB
        r.limitDays = days > 0
        r.days = max(1, days)
        r.startOnFirstUse = startOnFirstUse
        r.limitIp = limitIp
        return r
    }

    var terms: String {
        var p: [String] = []
        let gb = Fmt.number(limitGB)
        p.append(limitGB > 0 ? L("fmt.gb \(gb)") : L("fmt.noTrafficLimit"))
        if days > 0 {
            p.append(startOnFirstUse ? L("fmt.daysFromFirstUse \(days)") : L("fmt.days \(days)"))
        } else {
            p.append(L("fmt.noExpiry"))
        }
        if limitIp > 0 { p.append(L("fmt.devices \(limitIp)")) }
        return p.joined(separator: ", ")
    }
}
