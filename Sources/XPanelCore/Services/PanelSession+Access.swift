import Foundation

extension PanelSession {
    /// flow, который уже используют клиенты выбранных инбаундов (наследуем, а не вычисляем по протоколу)
    func inheritedFlow(for inboundIds: Set<Int>) -> String {
        for ib in inbounds where inboundIds.contains(ib.id) {
            if let f = clients.first(where: { $0.inboundIds.contains(ib.id) && !$0.flow.isEmpty })?.flow { return f }
            if let f = ib.settings["clients"].array.first(where: { !$0["flow"].str.isEmpty })?["flow"].str { return f }
        }
        return ""
    }

    /// 2.x: клиент живёт внутри одного инбаунда, секреты протокола задаём сами
    func issue(_ r: IssueRequest) async -> [IssuedConnection] {
        let targets = inbounds.filter { r.inboundIds.contains($0.id) }
        guard !targets.isEmpty else { show(L("service.issue.noInbound"), error: true); return [] }
        let allNames = r.names
        guard !allNames.isEmpty else { show(L("service.issue.noNames"), error: true); return [] }
        if let p = r.problems().sorted(by: { $0.key < $1.key }).first {
            show("\(r.people[p.key].trimmingCharacters(in: .whitespaces)): \(p.value)", error: true)
            return []
        }
        let renewing = Set(r.renewals(existing: Set(clients.map(\.email))))
        let names = allNames.filter { !renewing.contains($0) }
        let flow = inheritedFlow(for: r.inboundIds)
        var subIds: [String: String] = [:]
        var failed: [String: String] = [:]

        func base(_ email: String) -> [String: Any] {
            let sub = randomToken(16)
            subIds[email] = sub
            var c: [String: Any] = [
                "email": email, "enable": true, "totalGB": r.totalBytes, "expiryTime": r.expiryTime(),
                "limitIp": r.limitIp, "comment": r.comment, "subId": sub, "reset": 0,
                "tgId": isV3 ? 0 : "",
            ]
            if isV3 { c["limitHwid"] = 0 }
            if !flow.isEmpty { c["flow"] = flow }
            return c
        }

        for n in allNames where renewing.contains(n) {
            guard let c = clients.first(where: { $0.email == n }) else { continue }
            do {
                try await updateClientFields(c, r.renewalFields(usedBytes: c.used))
                if isV3 {
                    let missing = targets.map(\.id).filter { !c.inboundIds.contains($0) }
                    if !missing.isEmpty {
                        try await api.call("POST", "panel/api/clients/\(encodePath(c.email))/attach", json: ["inboundIds": missing])
                    }
                }
                try await resetTrafficRequest(c)
                log(.success, L("service.issue.renewedByTariff \(n)"))
            } catch {
                failed[n] = error.localizedDescription
            }
        }

        do {
            if isV3, !names.isEmpty {
                let items = names.map { ["client": base($0), "inboundIds": targets.map(\.id)] as [String: Any] }
                do {
                    try await api.call("POST", "panel/api/clients/bulkCreate", json: items)
                } catch PanelAPI.Failure.notFound {
                    for (i, n) in names.enumerated() {
                        do { try await api.call("POST", "panel/api/clients/add", json: items[i]) } catch {
                            failed[n] = error.localizedDescription
                        }
                    }
                }
            } else if !isV3 {
                let ib = targets[0]
                for n in names {
                    var c = base(n)
                    switch ib.proto {
                    case "trojan": c["password"] = randomToken(16)
                    case "shadowsocks":
                        let m = ib.settings["method"].str
                        c["password"] = m.contains("128") ? randomBase64(16) : randomBase64(32)
                    default: c["id"] = UUID().uuidString.lowercased()
                    }
                    do {
                        try await api.call(
                            "POST", "panel/api/inbounds/addClient",
                            json: ["id": ib.id, "settings": jsonString(["clients": [c]])])
                    } catch { failed[n] = error.localizedDescription }
                }
            }
        } catch {
            show(error)
            EventLog.shared.add(server.id, .error, L("service.issue.failed \(error.localizedDescription)"))
            return names.map { IssuedConnection(email: $0, links: [], error: error.localizedDescription) }
        }

        await refreshData(silent: true)
        var result: [IssuedConnection] = []
        for n in allNames {
            if let e = failed[n] { result.append(IssuedConnection(email: n, links: [], error: e)); continue }
            if let c = clients.first(where: { $0.email == n }) {
                result.append(
                    IssuedConnection(
                        email: n, links: await links(for: c), error: nil,
                        subId: c.subId.isEmpty ? (subIds[n] ?? "") : c.subId))
            } else {
                result.append(IssuedConnection(email: n, links: [], error: L("service.issue.clientMissing")))
            }
        }
        let okNames = Set(result.filter { $0.error == nil }.map(\.email))
        let created = names.filter { okNames.contains($0) }.count
        let renewed = renewing.filter { okNames.contains($0) }.count
        if !names.isEmpty {
            let list = names.count <= 3 ? names.joined(separator: ", ") : "\(names.first!) … \(names.last!)"
            EventLog.shared.add(
                server.id, created == names.count ? .success : .warning,
                L("service.issue.log \(created) \(names.count) \(list)"))
        }
        var parts: [String] = []
        if created > 0 { parts.append(L("service.issue.created \(created)")) }
        if renewed > 0 { parts.append(L("service.issue.renewed \(renewed)")) }
        let allOK = okNames.count == allNames.count
        let summary = parts.joined(separator: ", "), okCount = okNames.count, total = allNames.count
        show(allOK ? L("service.issue.done \(summary)") : L("service.issue.partial \(okCount) \(total)"), error: !allOK)
        return result
    }
}

extension PanelSession {
    func loadSubscription() async -> SubscriptionSettings? {
        guard let j = try? await api.call("POST", "panel/api/setting/all") else { return nil }
        return SubscriptionSettings(j)
    }

    /// Адрес сервера для ссылок: тот же, что в подписке (домен подписки), иначе IP сервера
    func publicLinkHost() async -> String {
        if let h = linkHostCache { return h }
        let sub = await loadSubscription()
        let h = sub?.publicHost ?? shareHost
        if sub != nil { linkHostCache = h }
        return h
    }
}

extension PanelSession {
    func renew(_ c: PanelClient, days: Int = 0, addGB: Double = 0, unlimited: Bool = false, resetTraffic: Bool = false) async -> Bool {
        var parts: [String] = []
        let gb = Fmt.number(addGB)
        if days > 0 { parts.append("+" + L("fmt.days \(days)")) }
        if addGB > 0 { parts.append("+" + L("fmt.gb \(gb)")) }
        if unlimited { parts.append(L("fmt.noTrafficLimit")) }
        if resetTraffic { parts.append(L("service.renew.trafficReset")) }
        let changes = parts.joined(separator: ", ")
        let ok = await perform(L("service.renew.done \(c.email) \(changes)"), reload: !resetTraffic) {
            if days > 0 || addGB > 0 || unlimited {
                var body: [String: Any] = [:]
                if days > 0 { body["expiryTime"] = Renewal.extend(expiry: c.expiryTime, days: days) }
                if addGB > 0 { body["totalGB"] = Renewal.addTraffic(total: c.totalBytes, gb: addGB) }
                if unlimited { body["totalGB"] = 0 }
                try await updateClientFields(c, body)
            }
        }
        if ok, resetTraffic { await self.resetTraffic(c) }
        return ok
    }

    func applyTariff(_ t: Tariff, to c: PanelClient) async -> Bool {
        await updateClient(c, Renewal.apply(t, to: c))
    }
}

extension PanelSession {
    enum DownloadError: LocalizedError, Equatable {
        case badAddress, refused, unreachable, noCurl
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .badAddress: L("errors.download.badAddress")
            case .refused: L("errors.download.refused")
            case .unreachable: L("errors.download.unreachable")
            case .noCurl: L("errors.download.noCurl")
            case .failed(let details): L("errors.remote.failed \(details)")
            }
        }
    }

    /// Файл подписки (JSON/Clash) качает сервер со своего публичного адреса, на Mac он приходит по SSH.
    /// Напрямую с Mac нельзя: ATS не пускает http на внешний адрес, а порт подписки может быть закрыт снаружи.
    /// Коды выхода — curl: 6/7/28 — нет соединения, 22 — ответ 4xx/5xx; 127 — нет curl.
    func downloadConfig(_ url: URL) async throws -> Data {
        guard let target = RemoteURL(url), let remote else { throw DownloadError.badAddress }
        let r = await remote(.fetch(target))
        switch r.code {
        case 0 where !r.out.isEmpty: return Data(r.out.utf8)
        case 0, 22: throw DownloadError.refused
        case 6, 7, 28: throw DownloadError.unreachable
        case 127: throw DownloadError.noCurl
        default:
            let details = (r.err.isEmpty ? r.out : r.err).trimmingCharacters(in: .whitespacesAndNewlines)
            throw DownloadError.failed(String(details.suffix(300)))
        }
    }
}
