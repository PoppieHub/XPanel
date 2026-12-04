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

    func issue(_ r: IssueRequest) async -> [IssuedConnection] {
        guard let targets = validatedTargets(r) else { return [] }
        let renewing = Set(r.renewals(existing: Set(clients.map(\.email))))
        let names = r.names.filter { !renewing.contains($0) }
        var failed = await renewByTariff(r.names.filter(renewing.contains), r, targets: targets)
        let subIds: [String: String]
        do {
            let created = try await createClients(names, r, targets: targets)
            subIds = created.subIds
            failed.merge(created.failed) { $1 }
        } catch {
            show(error)
            EventLog.shared.add(server.id, .error, L("service.issue.failed \(error.localizedDescription)"))
            return names.map { IssuedConnection(email: $0, links: [], error: error.localizedDescription) }
        }
        await refreshData(silent: true)
        let result = await connections(for: r.names, failed: failed, subIds: subIds)
        reportIssue(result, created: names, renewed: renewing)
        return result
    }

    /// Инбаунды тарифа; nil — выдавать нечего или имена с ошибками (причина уже показана)
    private func validatedTargets(_ r: IssueRequest) -> [Inbound]? {
        let targets = inbounds.filter { r.inboundIds.contains($0.id) }
        guard !targets.isEmpty else {
            show(L("service.issue.noInbound"), error: true)
            return nil
        }
        guard !r.names.isEmpty else {
            show(L("service.issue.noNames"), error: true)
            return nil
        }
        if let p = r.problems().sorted(by: { $0.key < $1.key }).first {
            show("\(r.people[p.key].trimmingCharacters(in: .whitespaces)): \(p.value)", error: true)
            return nil
        }
        return targets
    }

    /// Существующий клиент продлевается по тарифу: срок и лимиты, сброс трафика, в 3.x — недостающие инбаунды.
    /// Возвращает ошибки по именам.
    private func renewByTariff(_ names: [String], _ r: IssueRequest, targets: [Inbound]) async -> [String: String] {
        var failed: [String: String] = [:]
        for n in names {
            guard let c = clients.first(where: { $0.email == n }) else { continue }
            do {
                try await updateClientFields(c, r.renewalFields(usedBytes: c.used))
                let missing = targets.map(\.id).filter { !c.inboundIds.contains($0) }
                if isV3, !missing.isEmpty {
                    try await api.call("POST", "panel/api/clients/\(encodePath(c.email))/attach", json: ["inboundIds": missing])
                }
                try await resetTrafficRequest(c)
                log(.success, L("service.issue.renewedByTariff \(n)"))
            } catch {
                failed[n] = error.localizedDescription
            }
        }
        return failed
    }

    /// 3.x — одной пачкой (bulkCreate), без неё — по одному; 2.x — по одному в первый инбаунд тарифа.
    /// Бросает, только если пачка не создалась целиком; ошибки отдельных клиентов — в failed.
    private func createClients(
        _ names: [String], _ r: IssueRequest, targets: [Inbound]
    ) async throws -> (subIds: [String: String], failed: [String: String]) {
        let flow = inheritedFlow(for: r.inboundIds)
        var subIds: [String: String] = [:], failed: [String: String] = [:]
        let fields = names.map { name in
            let sub = randomToken(16)
            subIds[name] = sub
            return newClientFields(
                email: name, flow: flow, totalBytes: r.totalBytes, expiry: r.expiryTime(), limitIp: r.limitIp,
                comment: r.comment, subId: sub)
        }
        guard !names.isEmpty else { return (subIds, failed) }
        if isV3 {
            let items = fields.map { ["client": $0, "inboundIds": targets.map(\.id)] as [String: Any] }
            do {
                try await api.call("POST", "panel/api/clients/bulkCreate", json: items)
            } catch PanelAPI.Failure.notFound {
                for (n, item) in zip(names, items) {
                    do { try await api.call("POST", "panel/api/clients/add", json: item) } catch { failed[n] = error.localizedDescription }
                }
            }
        } else {
            let ib = targets[0]
            for (n, f) in zip(names, fields) {
                let c = f.merging(Self.v2Secrets(for: ib)) { $1 }
                do {
                    try await api.call(
                        "POST", "panel/api/inbounds/addClient", json: ["id": ib.id, "settings": jsonString(["clients": [c]])])
                } catch {
                    failed[n] = error.localizedDescription
                }
            }
        }
        return (subIds, failed)
    }

    /// Ссылки и подписка по каждому имени из свежего списка клиентов
    private func connections(for names: [String], failed: [String: String], subIds: [String: String]) async -> [IssuedConnection] {
        var result: [IssuedConnection] = []
        for n in names {
            if let e = failed[n] {
                result.append(IssuedConnection(email: n, links: [], error: e))
            } else if let c = clients.first(where: { $0.email == n }) {
                let subId = c.subId.isEmpty ? (subIds[n] ?? "") : c.subId
                result.append(IssuedConnection(email: n, links: await links(for: c), error: nil, subId: subId))
            } else {
                result.append(IssuedConnection(email: n, links: [], error: L("service.issue.clientMissing")))
            }
        }
        return result
    }

    /// Итог — в журнал событий (созданные) и тостом (созданные и продлённые)
    private func reportIssue(_ result: [IssuedConnection], created names: [String], renewed renewing: Set<String>) {
        let okNames = Set(result.filter { $0.error == nil }.map(\.email))
        let created = names.filter(okNames.contains).count
        let renewed = renewing.filter(okNames.contains).count
        if let first = names.first, let last = names.last {
            let list = names.count <= 3 ? names.joined(separator: ", ") : "\(first) … \(last)"
            EventLog.shared.add(
                server.id, created == names.count ? .success : .warning, L("service.issue.log \(created) \(names.count) \(list)"))
        }
        var parts: [String] = []
        if created > 0 { parts.append(L("service.issue.created \(created)")) }
        if renewed > 0 { parts.append(L("service.issue.renewed \(renewed)")) }
        let okCount = okNames.count, total = result.count
        let allOK = okCount == total
        let summary = parts.joined(separator: ", ")
        show(allOK ? L("service.issue.done \(summary)") : L("service.issue.partial \(okCount) \(total)"), error: !allOK)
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
