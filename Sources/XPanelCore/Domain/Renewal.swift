import Foundation

/// Продление: новый срок, трафик, применение тарифа
enum Renewal {
    static let maxDays = 36_500
    static let maxGB = 100_000.0

    /// Новый срок: продлеваем от текущей даты окончания, а если она прошла — от сегодня.
    /// «С первого подключения» (ещё не начат) — прибавляем дни к отложенному сроку.
    static func extend(expiry: Int64, days: Int, now: Date = Date()) -> Int64 {
        guard days > 0 else { return expiry }
        if expiry < 0 { return expiry - Int64(days) * 86_400_000 }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let start = expiry > nowMs ? expiry : nowMs
        return start + Int64(days) * 86_400_000
    }

    /// 0 — без лимита, им и остаётся
    static func addTraffic(total: Int64, gb: Double) -> Int64 {
        guard total > 0 else { return 0 }
        return total + Int64(gb * 1_073_741_824)
    }

    /// Применить тариф к существующему клиенту: срок и лимиты заново от сегодня.
    /// «С первого подключения» остаётся отложенным, только пока клиент ни разу не подключался.
    static func apply(_ t: Tariff, to c: PanelClient, now: Date = Date()) -> ClientDraft {
        var d = ClientDraft(c)
        d.enable = true
        d.limitGB = t.limitGB
        d.limitIp = t.limitIp
        d.inboundIds = Set(t.inboundIds).isEmpty ? d.inboundIds : Set(t.inboundIds)
        d.expiryEnabled = false
        d.delayedExpiry = 0
        if t.days > 0 {
            if t.startOnFirstUse && c.used == 0 {
                d.delayedExpiry = -Int64(t.days) * 86_400_000
            } else {
                d.expiryEnabled = true
                d.expiry = now.addingTimeInterval(Double(t.days) * 86_400)
            }
        }
        return d
    }
}
