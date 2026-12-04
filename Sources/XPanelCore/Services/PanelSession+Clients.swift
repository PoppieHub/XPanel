import Foundation

extension PanelSession {

    /// Поля нового клиента без секретов протокола: их генерирует панель
    func newClientFields(
        email: String, flow: String, totalBytes: Int64, expiry: Int64, limitIp: Int, comment: String,
        enable: Bool = true, subId: String = randomToken(16)
    ) -> [String: Any] {
        var c: [String: Any] = [
            "email": email, "enable": enable, "totalGB": totalBytes, "expiryTime": expiry,
            "limitIp": limitIp, "comment": comment, "subId": subId, "reset": 0, "tgId": 0, "limitHwid": 0,
        ]
        if !flow.isEmpty { c["flow"] = flow }
        return c
    }

    func addClient(_ d: ClientDraft) async -> Bool {
        let targets = inbounds.filter { d.inboundIds.contains($0.id) }
        guard !targets.isEmpty else { show(L("service.client.noInbound"), error: true); return false }
        return await perform(L("service.client.added \(d.email)")) {
            let c = newClientFields(
                email: d.email, flow: targets.contains { $0.supportsFlow } ? d.flow : "", totalBytes: d.totalBytes,
                expiry: d.expiryMs, limitIp: d.limitIp, comment: d.comment, enable: d.enable)
            try await api.call(.post, "panel/api/clients/add", json: ["client": c, "inboundIds": targets.map(\.id)])
        }
    }

    func encodePath(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~@"))) ?? s
    }

    func updateClient(_ c: PanelClient, _ d: ClientDraft) async -> Bool {
        await perform(L("service.client.updated \(c.email)")) {
            var fields: [String: Any] = [
                "enable": d.enable, "totalGB": d.totalBytes, "expiryTime": d.expiryMs, "limitIp": d.limitIp, "comment": d.comment,
            ]
            if inbounds.contains(where: { d.inboundIds.contains($0.id) && $0.supportsFlow }) { fields["flow"] = d.flow }
            try await updateClientFields(c, fields)
            let old = Set(c.inboundIds)
            let add = d.inboundIds.subtracting(old), remove = old.subtracting(d.inboundIds)
            if !add.isEmpty {
                try await api.call(.post, "panel/api/clients/\(encodePath(c.email))/attach", json: ["inboundIds": Array(add)])
            }
            if !remove.isEmpty {
                try await api.call(.post, "panel/api/clients/\(encodePath(c.email))/detach", json: ["inboundIds": Array(remove)])
            }
        }
    }

    /// Поля клиента, которые clients/update принимает. Ключи протоколов (uuid, password, auth) не передаём:
    /// без них панель оставляет прежние.
    static let updatableClientFields = [
        "email", "subId", "flow", "security", "limitIp", "limitHwid", "totalGB", "expiryTime", "enable", "tgId", "group",
        "comment", "reset", "resetDay", "resetWeekday", "resetMax", "trafficReset", "trafficResetDay", "forwardedPorts", "adTag",
    ]

    /// clients/update заменяет клиента целиком: непереданное поле обнуляется (лимиты, срок, «включён»,
    /// автопродление). Поэтому основа — клиент, как его отдала панель, а поверх — только изменения.
    func clientUpdateBody(_ c: PanelClient, _ fields: [String: Any]) -> [String: Any] {
        let raw = c.raw.object
        var body: [String: Any] = [
            "email": c.email, "enable": c.enable, "totalGB": c.totalBytes, "expiryTime": c.expiryTime,
            "limitIp": c.limitIp, "comment": c.comment,
        ]
        if !c.subId.isEmpty { body["subId"] = c.subId }
        if !c.flow.isEmpty { body["flow"] = c.flow }
        for k in Self.updatableClientFields { if let v = raw[k], !v.isNull { body[k] = v.any } }
        for (k, v) in fields { body[k] = v }
        body["email"] = c.email
        return body
    }

    func updateClientFields(_ c: PanelClient, _ fields: [String: Any]) async throws {
        try await api.call(.post, "panel/api/clients/update/\(encodePath(c.email))", json: clientUpdateBody(c, fields))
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
        try await api.call(.post, "panel/api/clients/resetTraffic/\(encodePath(c.email))")
    }

    @discardableResult
    func delete(_ c: PanelClient) async -> Bool {
        await perform(L("service.client.deleted \(c.email)")) {
            try await api.call(.post, "panel/api/clients/del/\(encodePath(c.email))")
        }
    }

    /// Ссылки собирает панель. Адрес в них она берёт из запроса, а он пришёл через туннель на 127.0.0.1 —
    /// поэтому передаём домен подписки и заменяем localhost адресом сервера.
    func links(for c: PanelClient) async -> [String] {
        if let previewLinks { return previewLinks[c.email] ?? [] }
        guard !c.subId.isEmpty,
            let j = try? await api.call(
                .get, "panel/api/clients/subLinks/\(encodePath(c.subId))", headers: ["X-Forwarded-Host": await publicLinkHost()])
        else { return [] }
        let all = j.array.map(\.str).filter { !$0.isEmpty }.map {
            ShareLink.replacingLoopbackHost($0, with: linkHostCache ?? shareHost)
        }
        let mine = all.filter { $0.removingPercentEncoding?.contains(c.email) ?? false }
        return mine.isEmpty ? all : mine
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
