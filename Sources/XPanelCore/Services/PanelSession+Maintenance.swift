import Foundation

enum ServiceState: Equatable {
    case running, restarting, updating, stopped
}

enum RemoteCommand: Equatable {
    case startPanel, stopPanel
    /// Файл подписки: см. `downloadConfig`
    case fetch(RemoteURL)
    case scanner(ScannerCommand)

    /// В удалённый шелл попадают только фиксированные строки и адрес, уже проверенный `RemoteURL`
    var line: String {
        switch self {
        case .startPanel: "x-ui start"
        case .stopPanel: "x-ui stop"
        case .fetch(let url): "curl -fsS --max-time 20 --max-filesize 10000000 --proto =http,https -- '\(url.value)'"
        case .scanner(let c): c.line
        }
    }

    /// Файл и JSON агента идут в stdout отдельно от сообщений ssh, curl и sudo
    var separatesErrors: Bool {
        switch self {
        case .fetch, .scanner: true
        default: false
        }
    }

    var timeout: TimeInterval {
        if case .scanner(let c) = self { return c.timeout }
        return 60
    }

    var input: Data? {
        if case .scanner(let c) = self { return c.input }
        return nil
    }
}

/// Адрес для удалённой команды: только http(s) и символы, которые шелл не толкует внутри одинарных кавычек
struct RemoteURL: Equatable {
    let value: String

    init?(_ url: URL) {
        let s = url.absoluteString
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
            s.range(of: "^[A-Za-z0-9:/._~%?=&+\\[\\]-]+$", options: .regularExpression) != nil
        else { return nil }
        value = s
    }
}

struct PanelUpdateInfo: Equatable {
    var current: String
    var latest: String
    var available: Bool
}

extension PanelSession {
    static var serviceWaitInterval: Duration = .seconds(2)
    static var serviceWaitAttempts = 45
    /// Обновление ставит пакеты и качает релиз — до 6 минут
    static var updateWaitAttempts = 180

    func xrayVersions() async throws -> [String] {
        try await api.call(.get, "panel/api/server/getXrayVersion").array.compactMap(\.string)
    }

    func installXray(_ version: String) async {
        guard version.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return }
        let ok = await perform(L("service.xray.installed \(version)"), key: .xray, reload: false) {
            try await api.call(.post, "panel/api/server/installXray/\(version)")
        }
        if ok { await refreshStatus() }
    }

    /// nil — GitHub недоступен с сервера
    func panelUpdateInfo() async -> PanelUpdateInfo? {
        if let previewUpdate { return previewUpdate }
        guard let j = try? await api.call(.get, "panel/api/server/getPanelUpdateInfo") else { return nil }
        return PanelUpdateInfo(current: j["currentVersion"].str, latest: j["latestVersion"].str, available: j["updateAvailable"].bool)
    }

    func updatePanel() async {
        guard begin(.panel) else { return }
        defer { busy.remove(.panel) }
        let runId: String
        do {
            runId = try await api.call(.post, "panel/api/server/updatePanel")["runId"].str
        } catch {
            fail(L("service.panel.updateNotStarted \(error.localizedDescription)"))
            return
        }
        log(.info, L("service.panel.updateStarted"))
        stopPolling()
        service = .updating
        for _ in 0..<Self.updateWaitAttempts {
            try? await Task.sleep(for: Self.serviceWaitInterval)
            guard let j = try? await api.call(.get, "panel/api/server/getUpdateStatus"), j["runId"].str == runId else { continue }
            switch j["state"].str {
            case "success":
                await resume()
                done(L("service.panel.updated"))
                return
            case "failed":
                await resume()
                let exit = j["exitCode"].int
                fail(L("service.panel.updateFailed \(exit)"))
                return
            default: continue
            }
        }
        await resume()
        fail(L("service.panel.updateTimeout"))
    }

    /// Панель уходит на перезапуск через 3 с после ответа
    func restartPanel() async {
        guard begin(.panel) else { return }
        defer { busy.remove(.panel) }
        do {
            try await api.call(.post, "panel/api/setting/restartPanel")
        } catch {
            fail(L("service.panel.restartFailed \(error.localizedDescription)"))
            return
        }
        stopPolling()
        service = .restarting
        try? await Task.sleep(for: Self.serviceWaitInterval * 2)
        if await waitForPanel() {
            await resume()
            done(L("service.panel.restarted"))
        } else {
            await resume()
            fail(L("service.panel.noResponseAfterRestart"))
        }
    }

    func stopService() async {
        guard let remote, begin(.panel) else { return }
        defer { busy.remove(.panel) }
        let r = await remote(.stopPanel)
        guard r.code == 0 else { fail(Self.remoteError(r)); return }
        stopPolling()
        service = .stopped
        restoreXrayState(.stopped)
        show(L("service.panel.stopped"))
        log(.warning, L("service.panel.stoppedLog"))
    }

    func startService() async {
        guard let remote, begin(.panel) else { return }
        defer { busy.remove(.panel) }
        let r = await remote(.startPanel)
        guard r.code == 0 else { fail(Self.remoteError(r)); return }
        service = .restarting
        if await waitForPanel() {
            await resume()
            done(L("service.panel.started"))
        } else {
            service = .stopped
            fail(L("service.panel.noResponseAfterStart"))
        }
    }

    static func remoteError(_ r: ProcResult) -> String {
        let out = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = out.lowercased()
        if low.contains("command not found") || low.contains("not found") && low.contains("x-ui") {
            return L("errors.remote.noXui")
        }
        if low.contains("root privilege") || low.contains("must be root") || low.contains("permission denied") && !low.contains("publickey")
        {
            return L("errors.remote.needsRoot")
        }
        let code = Int(r.code), tail = String(out.suffix(300))
        if out.isEmpty { return L("errors.remote.exitCode \(code)") }
        return L("errors.remote.failed \(tail)")
    }

    private func begin(_ key: BusyKey) -> Bool {
        guard !busy.contains(key) else { return false }
        busy.insert(key)
        return true
    }

    private func done(_ text: String) {
        show(text)
        log(.success, text)
    }

    private func fail(_ text: String) {
        show(text, error: true)
        log(.error, text)
    }

    private func resume() async {
        service = .running
        await refreshAll()
        startPolling()
    }

    private func waitForPanel() async -> Bool {
        for _ in 0..<Self.serviceWaitAttempts {
            if (try? await api.call(.get, "panel/api/server/status")) != nil { return true }
            try? await Task.sleep(for: Self.serviceWaitInterval)
        }
        return false
    }
}
