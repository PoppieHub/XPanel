import Foundation

extension PanelSession {

    static var xrayConfirmAttempts = 10
    static var xrayConfirmInterval: UInt64 = 1_000_000_000

    enum XrayChange { case starting, stopping, restarting }

    func restartXray() async {
        let stopped = status?.xrayRunning == false
        await changeXray(
            running: true, change: stopped ? .starting : .restarting,
            done: stopped ? L("service.xray.started") : L("service.xray.restarted"))
    }
    func startXray() async { await changeXray(running: true, change: .starting, done: L("service.xray.started")) }
    func stopXray() async { await changeXray(running: false, change: .stopping, done: L("service.xray.stopped")) }

    var xrayStateText: String {
        switch xrayChange {
        case .starting: return L("xray.state.starting")
        case .stopping: return L("xray.state.stopping")
        case .restarting: return L("xray.state.restarting")
        case nil:
            if status?.xrayRunning == true { return L("xray.state.running") }
            return (status?.xrayState ?? "").isEmpty ? L("xray.state.noData") : L("xray.state.stopped")
        }
    }

    /// restartXrayService запускает и остановленный Xray
    private func changeXray(running: Bool, change: XrayChange, done: String) async {
        let previous = status?.xrayState
        var started = false
        let ok = await perform(done, key: "xray", reload: false) {
            started = true
            xrayChange = change
            try await api.call("POST", serverPrefix + (running ? "restartXrayService" : "stopXrayService"))
            expectXray(running: running)
        }
        // Отказ из-за уже идущего действия не должен сбрасывать его статус
        guard ok else {
            if started { xrayChange = nil }
            return
        }
        busy.insert("xray")
        defer {
            busy.remove("xray")
            xrayChange = nil
        }
        for _ in 0..<Self.xrayConfirmAttempts {
            try? await Task.sleep(nanoseconds: Self.xrayConfirmInterval)
            await refreshStatus()
            if xrayExpectation == nil { return }
        }
        expectXray(running: nil)
        restoreXrayState(previous)
        await refreshStatus()
        let msg = running ? L("service.xray.startFailed") : L("service.xray.stopFailed")
        show(msg, error: true)
        log(.error, msg)
    }

    struct Unsupported: LocalizedError {
        let errorDescription: String?
    }

    func xrayLogs(count: Int = 300) async throws -> [XrayLogEntry] {
        if previewAccessLogOff { return [] }
        let j: JSON
        do {
            j = try await api.call(
                "POST", "panel/api/server/xraylogs/\(count)",
                form: ["filter": "", "showDirect": "true", "showBlocked": "true", "showProxy": "true"])
        } catch PanelAPI.Failure.notFound {
            throw Unsupported(errorDescription: L("errors.xrayLogsUnsupported"))
        }
        return j.array.enumerated().map { i, e in
            XrayLogEntry(
                id: i, time: e["DateTime"].str, email: e["Email"].str, from: e["FromAddress"].str,
                to: e["ToAddress"].str, inbound: e["Inbound"].str, outbound: e["Outbound"].str,
                blocked: e["Event"].int == 1)
        }.reversed()
    }

    /// Журнал подключений строится из access-лога Xray; в 3x-ui он по умолчанию выключен («none»).
    /// nil — конфигурацию прочитать не удалось.
    func xrayAccessLogEnabled() async -> Bool? {
        if previewAccessLogOff { return false }
        guard let j = try? await api.call(serverPrefix == "server/" ? "POST" : "GET", serverPrefix + "getConfigJson") else { return nil }
        let access = j.unwrapped["log"]["access"].str.trimmingCharacters(in: .whitespaces)
        return !(access.isEmpty || access.lowercased() == "none")
    }

    func panelLogs(count: Int = 300) async throws -> [String] {
        let j = try await api.call("POST", serverPrefix + "logs/\(count)", form: ["level": "info", "syslog": "false"])
        return j.array.map { $0.string ?? $0["message"].str }.reversed()
    }

}
