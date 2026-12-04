import Foundation

/// 3x-ui 2.x: клиенты живут внутри `settings` инбаунда, секреты протоколов задаёт приложение,
/// клиента находят по ключу протокола. Всё, что отличается от 3.x, — здесь; удаление поддержки 2.x — удаление этого файла.
extension PanelSession {
    /// Секреты протокола для нового клиента: в 2.x панель их не генерирует
    static func v2Secrets(for ib: Inbound) -> [String: Any] {
        switch ib.proto {
        case "trojan":
            return ["password": randomToken(16, alphabet: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")]
        case "shadowsocks":
            let m = ib.settings["method"].str
            var s: [String: Any] = ["password": m.contains("128") ? randomBase64(16) : randomBase64(32)]
            if !m.isEmpty { s["method"] = m.hasPrefix("2022") ? "" : m }
            return s
        case "vmess":
            return ["id": UUID().uuidString.lowercased(), "security": "auto"]
        default:
            return ["id": UUID().uuidString.lowercased()]
        }
    }

    /// Ключ клиента в путях 2.x: по нему панель находит клиента внутри инбаунда
    func v2ClientKey(_ c: PanelClient, _ ib: Inbound) -> String {
        switch ib.proto {
        case "trojan": return c.password
        case "shadowsocks": return c.email
        default: return c.uuid
        }
    }

    func v2AddClient(_ fields: [String: Any], to ib: Inbound) async throws {
        let c = fields.merging(Self.v2Secrets(for: ib)) { $1 }
        try await api.call("POST", "panel/api/inbounds/addClient", json: ["id": ib.id, "settings": jsonString(["clients": [c]])])
    }

    /// updateClient в 2.x перезаписывает клиента: основа — его объект из инбаунда, поверх — изменения
    func v2UpdateClient(_ c: PanelClient, _ change: (inout [String: Any], Inbound) -> Void) async throws {
        for ib in inbounds where c.inboundIds.contains(ib.id) {
            var obj = (c.raw.any as? [String: Any]) ?? [:]
            change(&obj, ib)
            try await api.call(
                "POST", "panel/api/inbounds/updateClient/\(encodePath(v2ClientKey(c, ib)))",
                json: ["id": ib.id, "settings": jsonString(["clients": [obj]])])
        }
    }

    func v2ResetTraffic(_ c: PanelClient) async throws {
        for id in c.inboundIds {
            try await api.call("POST", "panel/api/inbounds/\(id)/resetClientTraffic/\(encodePath(c.email))")
        }
    }

    func v2Delete(_ c: PanelClient) async throws {
        for ib in inbounds where c.inboundIds.contains(ib.id) {
            try await api.call("POST", "panel/api/inbounds/\(ib.id)/delClient/\(encodePath(v2ClientKey(c, ib)))")
        }
    }
}
