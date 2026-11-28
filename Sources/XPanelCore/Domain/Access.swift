import Foundation

struct IssueRequest: Equatable {
    var inboundIds: Set<Int> = []
    var people: [String] = []
    var limitGB: Double = 0
    var limitDays = true
    var days = 30
    var startOnFirstUse = true
    var limitIp = 0
    var comment = ""

    var names: [String] { people.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    func problems() -> [Int: String] {
        var out: [Int: String] = [:]
        var seen: [String: Int] = [:]
        for (i, raw) in people.enumerated() {
            let n = raw.trimmingCharacters(in: .whitespaces)
            if n.isEmpty { continue }
            if seen[n] != nil { out[i] = L("errors.access.duplicate"); continue }
            if Self.hasForbiddenChar(n) { out[i] = L("errors.access.badChar"); continue }
            seen[n] = i
        }
        return out
    }

    /// Как в 3x-ui (hasForbiddenClientChar): такое имя панель не примет
    static func hasForbiddenChar(_ name: String) -> Bool {
        name.unicodeScalars.contains {
            $0 == "/" || $0 == "\\" || $0.value < 0x20 || $0.value == 0x7f || $0.properties.isWhitespace
        }
    }

    /// Имена, которые уже есть в панели: для них — продление по тарифу, а не новый клиент
    func renewals(existing: Set<String>) -> [String] { names.filter { existing.contains($0) } }

    /// Поля клиента при продлении: новый срок и лимиты. «С первого подключения» сохраняется,
    /// только если клиент ещё ни разу не подключался — иначе срок идёт от сегодня.
    func renewalFields(usedBytes: Int64, now: Date = Date()) -> [String: Any] {
        var expiry: Int64 = 0
        if limitDays, days > 0 {
            expiry =
                startOnFirstUse && usedBytes == 0
                ? -Int64(days) * 86_400_000
                : Int64((now.timeIntervalSince1970 + Double(days) * 86_400) * 1000)
        }
        return ["enable": true, "totalGB": totalBytes, "expiryTime": expiry, "limitIp": limitIp]
    }

    static func freeNames(_ count: Int, existing: Set<String>, prefix: String = "user") -> [String] {
        var out: [String] = []
        var n = 1
        while out.count < count, n < 1_000_000 {
            let name = "\(prefix)-\(n)"
            if !existing.contains(name) { out.append(name) }
            n += 1
        }
        return out
    }

    /// expiryTime для 3x-ui: отрицательное — «дней с первого подключения»
    func expiryTime(now: Date = Date()) -> Int64 {
        guard limitDays, days > 0 else { return 0 }
        if startOnFirstUse { return -Int64(days) * 86_400_000 }
        return Int64((now.timeIntervalSince1970 + Double(days) * 86_400) * 1000)
    }

    var totalBytes: Int64 { Int64(max(0, limitGB) * 1_073_741_824) }
}

struct IssuedConnection: Identifiable, Equatable {
    var id: String { email }
    let email: String
    var links: [String]
    var error: String?
    var subId: String = ""
}
