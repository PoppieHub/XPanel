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
                try await v2AddClient(
                    newClientFields(
                        email: d.email, flow: ib.supportsFlow ? d.flow : "", totalBytes: d.totalBytes,
                        expiry: d.expiryMs, limitIp: d.limitIp, comment: d.comment, enable: d.enable),
                    to: ib)
            }
        }
    }

    func encodePath(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~@"))) ?? s
    }

    func updateClient(_ c: PanelClient, _ d: ClientDraft) async -> Bool {
        await perform(L("service.client.updated \(c.email)")) {
            let fields: [String: Any] = [
                "enable": d.enable, "totalGB": d.totalBytes, "expiryTime": d.expiryMs, "limitIp": d.limitIp, "comment": d.comment,
            ]
            if isV3 {
                let flow = inbounds.contains { d.inboundIds.contains($0.id) && $0.supportsFlow }
                try await updateClientFields(c, flow ? fields.merging(["flow": d.flow]) { $1 } : fields)
                let old = Set(c.inboundIds)
                let add = d.inboundIds.subtracting(old), remove = old.subtracting(d.inboundIds)
                if !add.isEmpty {
                    try await api.call("POST", "panel/api/clients/\(encodePath(c.email))/attach", json: ["inboundIds": Array(add)])
                }
                if !remove.isEmpty {
                    try await api.call("POST", "panel/api/clients/\(encodePath(c.email))/detach", json: ["inboundIds": Array(remove)])
                }
            } else {
                try await v2UpdateClient(c) { obj, ib in
                    obj.merge(fields) { $1 }
                    if ib.supportsFlow { obj["flow"] = d.flow }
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
            try await v2UpdateClient(c) { obj, _ in obj.merge(fields) { $1 } }
        }
    }

    @discardableResult
    func setClient(_ c: PanelClient, enabled: Bool) async -> Bool {
        guard !isBusy(.client(c.email)) else { return false }
        patchClient(c.email) { $0.enable = enabled }
        busy.insert(.client(c.email))
        var d = ClientDraft(c)
        d.enable = enabled
        let ok = await updateClient(c, d)
        busy.remove(.client(c.email))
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
            try await v2ResetTraffic(c)
        }
    }

    @discardableResult
    func delete(_ c: PanelClient) async -> Bool {
        await perform(L("service.client.deleted \(c.email)")) {
            if isV3 {
                try await api.call("POST", "panel/api/clients/del/\(encodePath(c.email))")
            } else {
                try await v2Delete(c)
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
