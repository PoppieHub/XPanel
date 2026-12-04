import Foundation

extension PanelSession {

    /// Поля нового клиента без секретов протокола: в 3.x их генерирует панель, в 2.x добавляются `v2Secrets`
    func newClientFields(
        email: String, flow: String, totalBytes: Int64, expiry: Int64, limitIp: Int, comment: String,
        enable: Bool = true, subId: String = randomToken(16)
    ) -> [String: Any] {
        var c: [String: Any] = [
            "email": email, "enable": enable, "totalGB": totalBytes, "expiryTime": expiry,
            "limitIp": limitIp, "comment": comment, "subId": subId, "reset": 0, "tgId": isV3 ? 0 : "",
        ]
        if isV3 { c["limitHwid"] = 0 }
        if !flow.isEmpty { c["flow"] = flow }
        return c
    }

    /// 2.x: клиент живёт внутри инбаунда, секреты протокола задаём сами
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

    func addClient(_ d: ClientDraft) async -> Bool {
        let targets = inbounds.filter { d.inboundIds.contains($0.id) }
        guard !targets.isEmpty else { show(L("service.client.noInbound"), error: true); return false }
        return await perform(L("service.client.added \(d.email)")) {
            if isV3 {
                let c = newClientFields(
                    email: d.email, flow: targets.contains { $0.supportsFlow } ? d.flow : "", totalBytes: d.totalBytes,
                    expiry: d.expiryMs, limitIp: d.limitIp, comment: d.comment, enable: d.enable)
                try await api.call(
                    "POST", "panel/api/clients/add",
                    json: ["client": c, "inboundIds": targets.map(\.id)])
            } else {
                let ib = targets[0]
                let c = newClientFields(
                    email: d.email, flow: ib.supportsFlow ? d.flow : "", totalBytes: d.totalBytes,
                    expiry: d.expiryMs, limitIp: d.limitIp, comment: d.comment, enable: d.enable
                ).merging(Self.v2Secrets(for: ib)) { $1 }
                try await api.call(
                    "POST", "panel/api/inbounds/addClient",
                    json: ["id": ib.id, "settings": jsonString(["clients": [c]])])
            }
        }
    }

    func v2ClientKey(_ c: PanelClient, _ ib: Inbound) -> String {
        switch ib.proto {
        case "trojan": return c.password
        case "shadowsocks": return c.email
        default: return c.uuid
        }
    }

    func encodePath(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~@"))) ?? s
    }

    func updateClient(_ c: PanelClient, _ d: ClientDraft) async -> Bool {
        await perform(L("service.client.updated \(c.email)")) {
            if isV3 {
                var fields: [String: Any] = [
                    "enable": d.enable, "totalGB": d.totalBytes, "expiryTime": d.expiryMs, "limitIp": d.limitIp, "comment": d.comment,
                ]
                if inbounds.contains(where: { d.inboundIds.contains($0.id) && $0.supportsFlow }) { fields["flow"] = d.flow }
                try await api.call("POST", "panel/api/clients/update/\(encodePath(c.email))", json: v3UpdateBody(c, fields))
                let old = Set(c.inboundIds)
                let add = d.inboundIds.subtracting(old), remove = old.subtracting(d.inboundIds)
                if !add.isEmpty {
                    try await api.call("POST", "panel/api/clients/\(encodePath(c.email))/attach", json: ["inboundIds": Array(add)])
                }
                if !remove.isEmpty {
                    try await api.call("POST", "panel/api/clients/\(encodePath(c.email))/detach", json: ["inboundIds": Array(remove)])
                }
            } else {
                for ib in inbounds where c.inboundIds.contains(ib.id) {
                    var obj = (c.raw.any as? [String: Any]) ?? [:]
                    obj["enable"] = d.enable
                    obj["totalGB"] = d.totalBytes
                    obj["expiryTime"] = d.expiryMs
                    obj["limitIp"] = d.limitIp
                    obj["comment"] = d.comment
                    if ib.supportsFlow { obj["flow"] = d.flow }
                    try await api.call(
                        "POST", "panel/api/inbounds/updateClient/\(encodePath(v2ClientKey(c, ib)))",
                        json: ["id": ib.id, "settings": jsonString(["clients": [obj]])])
                }
            }
        }
    }

    /// Поля клиента 3.x, которые clients/update принимает. Ключи протоколов (uuid, password, auth) не передаём:
    /// без них панель оставляет прежние.
    static let v3ClientFields = [
        "email", "subId", "flow", "security", "limitIp", "limitHwid", "totalGB", "expiryTime", "enable", "tgId", "group",
        "comment", "reset", "resetDay", "resetWeekday", "resetMax", "trafficReset", "trafficResetDay", "forwardedPorts", "adTag",
    ]

    /// clients/update в 3.x заменяет клиента целиком: непереданное поле обнуляется (лимиты, срок, «включён»,
    /// автопродление). Поэтому основа — клиент, как его отдала панель, а поверх — только изменения.
    func v3UpdateBody(_ c: PanelClient, _ fields: [String: Any]) -> [String: Any] {
        let raw = c.raw.object
        var body: [String: Any] = [
            "email": c.email, "enable": c.enable, "totalGB": c.totalBytes, "expiryTime": c.expiryTime,
            "limitIp": c.limitIp, "comment": c.comment,
        ]
        if !c.subId.isEmpty { body["subId"] = c.subId }
        if !c.flow.isEmpty { body["flow"] = c.flow }
        for k in Self.v3ClientFields { if let v = raw[k], !v.isNull { body[k] = v.any } }
        for (k, v) in fields { body[k] = v }
        body["email"] = c.email
        return body
    }

    func updateClientFields(_ c: PanelClient, _ fields: [String: Any]) async throws {
        if isV3 {
            try await api.call("POST", "panel/api/clients/update/\(encodePath(c.email))", json: v3UpdateBody(c, fields))
        } else {
            for ib in inbounds where c.inboundIds.contains(ib.id) {
                var obj = (c.raw.any as? [String: Any]) ?? [:]
                for (k, v) in fields { obj[k] = v }
                try await api.call(
                    "POST", "panel/api/inbounds/updateClient/\(encodePath(v2ClientKey(c, ib)))",
                    json: ["id": ib.id, "settings": jsonString(["clients": [obj]])])
            }
        }
    }

    @discardableResult
    func setClient(_ c: PanelClient, enabled: Bool) async -> Bool {
        guard !isBusy("client:\(c.email)") else { return false }
        patchClient(c.email) { $0.enable = enabled }
        busy.insert("client:\(c.email)")
        var d = ClientDraft(c)
        d.enable = enabled
        let ok = await updateClient(c, d)
        busy.remove("client:\(c.email)")
        if !ok { patchClient(c.email) { $0.enable = c.enable } }
        return ok
    }

    func resetTraffic(_ c: PanelClient) async {
        await perform(L("service.client.trafficReset \(c.email)")) { try await resetTrafficRequest(c) }
    }

    func resetTrafficRequest(_ c: PanelClient) async throws {
        if isV3 {
            try await api.call("POST", "panel/api/clients/resetTraffic/\(encodePath(c.email))")
        } else {
            for id in c.inboundIds {
                try await api.call("POST", "panel/api/inbounds/\(id)/resetClientTraffic/\(encodePath(c.email))")
            }
        }
    }

    @discardableResult
    func delete(_ c: PanelClient) async -> Bool {
        await perform(L("service.client.deleted \(c.email)")) {
            if isV3 {
                try await api.call("POST", "panel/api/clients/del/\(encodePath(c.email))")
            } else {
                for ib in inbounds where c.inboundIds.contains(ib.id) {
                    try await api.call("POST", "panel/api/inbounds/\(ib.id)/delClient/\(encodePath(v2ClientKey(c, ib)))")
                }
            }
        }
    }

    /// Адрес в ссылке панель берёт из запроса, а он пришёл через туннель на 127.0.0.1
    func links(for c: PanelClient) async -> [String] {
        if isV3, !c.subId.isEmpty,
            let j = try? await api.call(
                "GET", "panel/api/clients/subLinks/\(encodePath(c.subId))", headers: ["X-Forwarded-Host": await publicLinkHost()])
        {
            let all = j.array.map(\.str).filter { !$0.isEmpty }.map {
                ShareLink.replacingLoopbackHost($0, with: linkHostCache ?? shareHost)
            }
            let mine = all.filter { $0.removingPercentEncoding?.contains(c.email) ?? false }
            if !mine.isEmpty { return mine }
            if !all.isEmpty { return all }
        }
        let host = shareHost
        return inbounds.filter { c.inboundIds.contains($0.id) }.compactMap {
            ShareLink.make(inbound: $0, client: c, host: $0.listen.isEmpty || ["0.0.0.0", "::"].contains($0.listen) ? host : $0.listen)
        }
    }

    var shareHost: String {
        if let ip = status?.ipv4, !ip.isEmpty, ip != "N/A" { return ip }
        return host.hostname
    }

    func inboundTitles(_ ids: [Int]) -> String {
        let t = inbounds.filter { ids.contains($0.id) }.map(\.title)
        return t.isEmpty ? L("service.client.noInbounds") : Fmt.list(t)
    }

}
