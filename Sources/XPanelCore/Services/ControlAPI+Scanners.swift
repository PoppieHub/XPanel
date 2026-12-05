import Foundation

/// Сканеры для ИИ: состояние агента и визиты, установка, режим, удаление (удаление — после подтверждения человеком)
extension ControlAPI {
    func scannerStatus(_ p: JSON) async throws -> Any {
        let m = try session(try server(p)).scanners
        await m.settle()
        return Self.scannerInfo(m)
    }

    func scannerInstall(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        note(s, .scannerInstall)
        let before = ses.toast?.id
        await ses.scanners.install()
        try failIfErrorToast(ses, since: before)
        return Self.scannerInfo(ses.scanners)
    }

    func scannerSet(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        let m = ses.scanners
        await m.settle()
        guard m.phase == .ready else { throw Failure("not_installed", "The scanner agent is not installed. Call scanner_install first") }
        var mode: ScanMode?
        if let raw = p["mode"].string {
            guard let v = ScanMode(rawValue: raw) else { throw Failure("invalid", "mode: use record, protect or strict") }
            mode = v
        }
        note(s, .scannerSet)
        let before = ses.toast?.id
        if !p["enabled"].isNull { await m.set(.enabled, p["enabled"].bool) }
        if let mode { await m.setMode(mode) }
        try failIfErrorToast(ses, since: before)
        return Self.scannerInfo(m)
    }

    func scannerUninstall(_ p: JSON) async throws -> Any {
        let s = try server(p)
        let ses = try session(s)
        let asked = await confirm(
            L("scanners.uninstall.title"), L("scanners.uninstall.message") + "\n\n" + L("control.confirm.source"),
            L("scanners.uninstall.action"))
        guard asked else { throw Failure("declined", "The user declined in the XPanel window") }
        note(s, .scannerUninstall)
        let before = ses.toast?.id
        await ses.scanners.uninstall()
        try failIfErrorToast(ses, since: before)
        return Self.scannerInfo(ses.scanners)
    }

    static func scannerInfo(_ m: ScannerMonitor) -> [String: Any] {
        let st = m.status
        var info: [String: Any] = ["installed": st.installed]
        if case .failed(let message) = m.phase { info["error"] = message }
        guard st.installed else { return info }
        let day = Date().addingTimeInterval(-86400)
        let recent = m.visits.filter { $0.end >= day }
        info["version"] = st.version
        info["enabled"] = st.enabled
        info["mode"] = st.mode.rawValue
        info["active"] = st.active
        info["sources"] = Dictionary(
            uniqueKeysWithValues: st.sources.map { ($0.key.rawValue, ["on": $0.value.on, "networks": $0.value.count]) })
        info["visits_24h"] = Dictionary(grouping: recent, by: \.source.rawValue).mapValues(\.count)
        info["last_rkn"] = m.lastRKN.map { $0.end.formatted(.iso8601) } as Any
        info["recent"] = m.visits.prefix(20).map { v in
            [
                "source": v.source.rawValue, "start": v.start.formatted(.iso8601), "addresses": v.addresses, "ports": v.ports,
                "outcome": v.outcome.rawValue, "owner": v.label,
            ] as [String: Any]
        }
        info["ntfy"] = st.ntfy != nil
        return info
    }
}
