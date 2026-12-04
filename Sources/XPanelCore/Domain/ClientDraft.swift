import Foundation

/// Черновик клиента в редакторе
struct ClientDraft {
    var email = "user-" + randomToken(6)
    var inboundIds: Set<Int> = []
    var limitGB: Double = 0
    var expiryEnabled = false
    var expiry = Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()
    var limitIp = 0
    var comment = ""
    var enable = true
    var flow = ""
    /// «С первого подключения» (отрицательный expiryTime): в редакторе срока его нет, но сохранение не должно его терять
    var delayedExpiry: Int64 = 0
    private var loadedTotal: (gb: Double, bytes: Int64)?

    init() {}
    init(_ c: PanelClient) {
        email = c.email
        inboundIds = Set(c.inboundIds)
        limitGB = c.totalBytes > 0 ? (Double(c.totalBytes) / 1_073_741_824 * 100).rounded() / 100 : 0
        if let d = c.expiryDate { expiryEnabled = true; expiry = d }
        if c.expiryTime < 0 { delayedExpiry = c.expiryTime }
        loadedTotal = (limitGB, c.totalBytes)
        limitIp = c.limitIp
        comment = c.comment
        enable = c.enable
        flow = c.flow
    }

    /// Лимит не меняли — отдаём байты как были: limitGB округлён до сотых, иначе каждое сохранение сдвигало бы лимит
    var totalBytes: Int64 {
        if let t = loadedTotal, t.gb == limitGB { return t.bytes }
        return Int64(max(0, limitGB) * 1_073_741_824)
    }
    var expiryMs: Int64 { expiryEnabled ? Int64(expiry.timeIntervalSince1970 * 1000) : delayedExpiry }
}
