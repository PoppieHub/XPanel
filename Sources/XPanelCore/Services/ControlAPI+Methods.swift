import Foundation

extension ControlAPI {
    func addServer(_ p: JSON) throws -> Any {
        var s = Server()
        s.name = p["name"].str.trimmingCharacters(in: .whitespaces)
        s.host = p["host"].str
        if let u = p["user"].string { s.user = u }
        for key in ["ssh_port", "panel_port"] where !p[key].isNull && !(1...65_535).contains(p[key].int) {
            throw Failure("invalid", "\(key): use a port from 1 to 65535")
        }
        if !p["ssh_port"].isNull { s.sshPort = p["ssh_port"].int }
        s.keyPath = p["key_path"].str
        s.authMethod = p["auth"].str == "password" ? .password : .key
        if !p["panel_port"].isNull { s.panelPort = p["panel_port"].int }
        if let path = p["panel_path"].string { s.panelPath = path }
        s.useHTTPS = p["https"].bool
        if let issue = s.validationIssue {
            throw Failure("invalid", Self.englishIssue(issue.field))
        }
        try checkName(s)
        try checkKeyPath(s.keyPath)
        store.upsert(s)
        note(s, "add_server")
        var info = serverInfo(s)
        if s.authMethod == .password { info["next"] = "Ask the user to enter the SSH password in XPanel server settings" }
        return info
    }

    static func englishIssue(_ f: Server.InputField) -> String {
        switch f {
        case .host: return "host: use letters, digits, dots, hyphens and colons, not starting with a hyphen"
        case .user: return "user: use letters, digits, dots, hyphens and underscores, not starting with a hyphen"
        case .sshPort: return "ssh_port: use a port from 1 to 65535"
        case .panelPort: return "panel_port: use a port from 1 to 65535"
        case .localPort: return "local_port: use a port from 1024 to 65535"
        case .panelPath: return "panel_path: use letters, digits and / _ . ~ -"
        case .keyPath: return "key_path: invalid path"
        }
    }

    private func checkName(_ s: Server) throws {
        if s.name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            throw Failure("invalid", "name: must not contain line breaks or control characters")
        }
        if s.name.count > 64 { throw Failure("invalid", "name: use at most 64 characters") }
        if store.servers.contains(where: { $0.displayName.caseInsensitiveCompare(s.displayName) == .orderedSame }) {
            throw Failure("invalid", "name: a server named \(s.displayName) already exists, choose another name")
        }
    }

    private func checkKeyPath(_ path: String) throws {
        guard !path.isEmpty else { return }
        let full = (path as NSString).expandingTildeInPath
        guard full.hasPrefix("/") else { throw Failure("invalid", "key_path: use an absolute path or ~/…") }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: full, isDirectory: &dir), !dir.boolValue else {
            throw Failure("invalid", "key_path: no key file at \(path)")
        }
    }

    func connect(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let t = tunnels.tunnel(for: s)
        note(s, "connect_server")
        t.start()
        let deadline = Date().addingTimeInterval(connectTimeout)
        while Date() < deadline {
            switch t.state {
            case .failed, .needsTrust, .idle: return serverInfo(s)
            case .connected:
                switch t.panel?.phase {
                case .ready, .needsCredentials, .needsOTP, .failed: return serverInfo(s)
                default: break
                }
            default: break
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        return serverInfo(s)
    }

    func status(_ p: JSON) throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        guard let st = ses.status else { throw Failure("not_ready", "Status is not loaded yet, try again in a few seconds") }
        return [
            "cpu_percent": st.cpu, "cpu_cores": st.cpuCores,
            "memory": ["used": st.memCur, "total": st.memTotal], "disk": ["used": st.diskCur, "total": st.diskTotal],
            "uptime_seconds": st.uptime, "connections": ["tcp": st.tcp, "udp": st.udp],
            "xray": ["running": st.xrayRunning, "version": st.xrayVersion, "error": st.xrayError],
            "panel_version": st.panelVersion, "ipv4": st.ipv4,
        ] as [String: Any]
    }

    func listInbounds(_ p: JSON) throws -> Any {
        let ses = try session(try server(p))
        return ses.inbounds.map { ib in
            [
                "id": ib.id, "remark": ib.remark, "protocol": ib.proto, "port": ib.port, "listen": ib.listen,
                "network": ib.network, "security": ib.security, "enabled": ib.enable,
                "clients": ses.clients.filter { $0.inboundIds.contains(ib.id) }.count,
            ] as [String: Any]
        }
    }

    func listClients(_ p: JSON) throws -> Any {
        let ses = try session(try server(p))
        return ses.clients.map { c in
            var d: [String: Any] = [
                "email": c.email, "enabled": c.enable, "inbound_ids": c.inboundIds, "used_bytes": c.used,
                "total_bytes": c.totalBytes, "limit_ip": c.limitIp, "comment": c.comment, "online": ses.onlines.contains(c.email),
            ]
            if let days = c.delayedDays {
                d["expires"] = ["days_after_first_use": days]
            } else if let date = c.expiryDate {
                d["expires"] = ISO8601DateFormatter().string(from: date)
            }
            return d
        }
    }

    func listTariffs(_ p: JSON) throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        return TariffStore.tariffs(s.id, inbounds: ses.inbounds).map { t in
            [
                "id": t.id.uuidString, "name": t.title, "inbound_ids": t.inboundIds, "limit_gb": t.limitGB, "days": t.days,
                "start_on_first_use": t.startOnFirstUse, "limit_ip": t.limitIp,
            ] as [String: Any]
        }
    }

    func issue(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        let t = try tariff(s, ses, p)
        let people = p["people"].array.compactMap(\.string).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !people.isEmpty, !people.contains(where: \.isEmpty) else {
            throw Failure("bad_request", "params.people must be a non-empty array of non-empty names")
        }
        var seen = Set<String>()
        for n in people {
            if IssueRequest.hasForbiddenChar(n) {
                throw Failure("invalid", "\(n): names cannot contain spaces, /, \\ or line breaks")
            }
            if !seen.insert(n).inserted { throw Failure("invalid", "\(n): listed twice") }
        }
        note(s, "issue_access")
        let before = ses.toast?.id
        let out = await ses.issue(t.request(people: people))
        if out.isEmpty { try failIfErrorToast(ses, since: before) }
        let sub = await ses.loadSubscription()
        return out.map { c in
            var d: [String: Any] = ["name": c.email, "links": c.links]
            if let u = sub?.url(subId: c.subId, host: ses.shareHost) { d["subscription"] = u }
            if let e = c.error { d["error"] = e }
            return d
        }
    }

    func tariff(_ s: Server, _ ses: PanelSession, _ p: JSON) throws -> Tariff {
        let key = p["tariff"].str.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { throw Failure("bad_request", "params.tariff is required (id or name)") }
        guard
            let t = TariffStore.tariffs(s.id, inbounds: ses.inbounds).first(where: {
                $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame || $0.title.caseInsensitiveCompare(key) == .orderedSame
            })
        else { throw Failure("not_found", "No tariff \(key). Call list_tariffs") }
        return t
    }

    func errorText(_ ses: PanelSession, since before: UUID?, _ fallback: String) -> String {
        if let t = ses.toast, t.id != before, t.isError { return t.text }
        return fallback
    }

    func client(_ ses: PanelSession, _ p: JSON) throws -> PanelClient {
        let email = p["email"].str
        guard !email.isEmpty else { throw Failure("bad_request", "params.email is required") }
        guard let c = ses.clients.first(where: { $0.email == email }) else {
            throw Failure("not_found", "No client \(email). Call list_clients")
        }
        return c
    }

    func renew(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        let c = try client(ses, p)
        let ok: Bool
        let before = ses.toast?.id
        if !p["tariff"].isNull {
            let t = try tariff(s, ses, p)
            note(s, "renew_client")
            ok = await ses.applyTariff(t, to: c)
        } else {
            let days = p["days"].int, gb = p["add_gb"].double, unlimited = p["unlimited"].bool, reset = p["reset_traffic"].bool
            if days < 0 || days > Renewal.maxDays { throw Failure("invalid", "days: use 1 to \(Renewal.maxDays)") }
            if gb < 0 || gb > Renewal.maxGB { throw Failure("invalid", "add_gb: use up to \(Int(Renewal.maxGB))") }
            if unlimited && gb > 0 { throw Failure("bad_request", "Use either unlimited or add_gb") }
            guard days > 0 || gb > 0 || unlimited || reset else {
                throw Failure("bad_request", "Nothing to change: pass tariff, days, add_gb, unlimited or reset_traffic")
            }
            note(s, "renew_client")
            ok = await ses.renew(c, days: days, addGB: gb, unlimited: unlimited, resetTraffic: reset)
        }
        guard ok else { throw Failure("failed", errorText(ses, since: before, "Renewal failed")) }
        return ["ok": true]
    }

    func setEnabled(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        let c = try client(ses, p)
        let on = p["enabled"].bool
        guard !ses.isBusy("client:\(c.email)") else {
            throw Failure("busy", "Another change to this client is in progress. Try again in a moment")
        }
        note(s, "set_client_enabled")
        let before = ses.toast?.id
        guard await ses.setClient(c, enabled: on) else {
            throw Failure("failed", errorText(ses, since: before, "The panel did not apply the change"))
        }
        return ["ok": true]
    }

    func deleteClient(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        let c = try client(ses, p)
        let asked = await confirm(
            L("clients.delete.confirmTitle \(c.email)"),
            L("clients.delete.confirmMessage") + "\n\n" + L("control.confirm.source"), L("common.delete"))
        guard asked else { throw Failure("declined", "The user declined in the XPanel window") }
        note(s, "delete_client")
        let before = ses.toast?.id
        guard await ses.delete(c) else { throw Failure("failed", errorText(ses, since: before, "The panel did not delete the client")) }
        // Панель может ответить «успешно», но оставить клиента: проверяем по свежему списку
        if ses.clients.contains(where: { $0.email == c.email }) {
            throw Failure("failed", "The panel reported success, but \(c.email) is still listed. Call delete_client again")
        }
        return ["ok": true]
    }

    func xray(_ p: JSON, stop: Bool) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        if stop {
            let asked = await confirm(
                L("xray.stop.confirmTitle"), L("xray.stop.confirmMessage") + "\n\n" + L("control.confirm.source"), L("common.stop"))
            guard asked else { throw Failure("declined", "The user declined in the XPanel window") }
        }
        note(s, stop ? "stop_xray" : "restart_xray")
        let before = ses.toast?.id
        if stop { await ses.stopXray() } else { await ses.restartXray() }
        try failIfErrorToast(ses, since: before)
        return ["running": ses.status?.xrayRunning ?? false]
    }
}
