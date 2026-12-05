import Foundation
import Observation

/// Вход в одну панель 3x-ui и всё, что с ней делается: опрос, данные, действия через `perform`. Живёт, пока открыт туннель
@MainActor
@Observable
final class PanelSession {
    enum Phase: Equatable {
        case signingIn
        case needsCredentials(String?)
        case needsOTP(String?)
        case ready
        case failed(String)
        /// На сервере 3x-ui 2.x: вход остановлен, нужно обновить панель
        case outdated
    }
    enum Tab: String, CaseIterable, Identifiable {
        case overview, inbounds, clients, scanners, logs, web
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return L("service.tab.overview")
            case .inbounds: return L("service.tab.inbounds")
            case .clients: return L("service.tab.clients")
            case .scanners: return L("service.tab.scanners")
            case .logs: return L("service.tab.logs")
            case .web: return L("service.tab.web")
            }
        }
        var icon: String {
            switch self {
            case .overview: return "gauge.with.dots.needle.67percent"
            case .inbounds: return "point.3.connected.trianglepath.dotted"
            case .clients: return "person.2"
            case .scanners: return "dot.radiowaves.left.and.right"
            case .logs: return "text.alignleft"
            case .web: return "globe"
            }
        }
    }

    var phase: Phase = .signingIn
    var tab: Tab = .overview
    fileprivate(set) var status: ServerStatus?
    private(set) var history: [NetSample] = []
    private(set) var inbounds: [Inbound] = []
    private(set) var clients: [PanelClient] = []
    private(set) var onlines: Set<String> = []
    private(set) var lastOnline: [String: Date] = [:]
    private(set) var loadedData = false
    var toast: Toast?
    var service: ServiceState = .running
    /// Команда на сервере по SSH (задаёт туннель)
    @ObservationIgnored var remote: ((RemoteCommand) async -> ProcResult)?
    @ObservationIgnored var previewUpdate: PanelUpdateInfo?
    /// Демо: ссылки, которые отдала бы панель
    @ObservationIgnored var previewLinks: [String: [String]]?
    /// Демо: журнал подключений как на свежей 3x-ui (access-лог выключен)
    @ObservationIgnored var previewAccessLogOff = false
    /// Действие, которое сейчас идёт: пока оно в наборе, его кнопка заблокирована, повтор игнорируется
    enum BusyKey: Hashable, Sendable {
        case xray, panel
        case client(String)
        case inbound(Int)
    }

    var busy: Set<BusyKey> = []
    var clientsFilter: Int?
    @ObservationIgnored private(set) var xrayExpectation: Bool?
    /// Какое действие с Xray сейчас идёт: от него зависит статус («перезапускается…»), а не от ожидаемого состояния
    var xrayChange: XrayChange?

    struct Toast: Equatable, Identifiable {
        let id = UUID()
        let text: String
        let isError: Bool
    }

    let server: Server
    let host: ResolvedHost
    let api: PanelAPI
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var sampleId = 0
    @ObservationIgnored var otpRequired = false
    @ObservationIgnored var linkHostCache: String?

    /// Объекты интерфейса с временем жизни сессии (веб-панель); сервис не знает их типов.
    @ObservationIgnored var attachments: [String: SessionAttachment] = [:]
    @ObservationIgnored let scanners = ScannerMonitor()

    func log(_ level: LogEvent.Level, _ text: String) { EventLog.shared.add(server.id, level, text) }

    init(server: Server, host: ResolvedHost, api: PanelAPI? = nil) {
        self.server = server
        self.host = host
        self.api = api ?? PanelAPI(base: server.panelURL)
        scanners.session = self
    }

    deinit { pollTask?.cancel() }

    /// Логин и пароль, пока ждём код 2FA
    @ObservationIgnored var pendingUser = ""
    @ObservationIgnored var pendingPassword = ""
    @ObservationIgnored var pendingRemember = true
    @ObservationIgnored var onCredentialsSaved: ((String) -> Void)?
    @ObservationIgnored var onPathDetected: ((String) -> Void)?
    @ObservationIgnored var triedDetect = false

    /// Экран этой сессии открыт и окно видно: статус раз в 2 с. Иначе — раз в 30 с (хватает, чтобы заметить падение Xray).
    /// Смотрим на видимость окна, а не на фокус: окно часто держат рядом с другим приложением и следят за графиком.
    var isForeground = false {
        didSet { if isForeground != oldValue { restartPollingIfRunning() } }
    }
    static var windowVisible = true

    static func pollInterval(screenOpen: Bool, windowVisible: Bool) -> Int { screenOpen && windowVisible ? 2 : 30 }

    /// Сильная ссылка только на время опроса, не во время сна
    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let pause = await self?.pollOnce(tick: tick) else { return }
                tick += 1
                try? await Task.sleep(for: pause)
            }
        }
    }

    private func pollOnce(tick: Int) async -> Duration {
        let seconds = Self.pollInterval(screenOpen: isForeground, windowVisible: Self.windowVisible)
        await refreshStatus()
        if seconds == 2 ? tick % 5 == 4 : tick % 2 == 1 { await refreshData(silent: true) }
        return .seconds(seconds)
    }

    func restartPollingIfRunning() {
        if pollTask != nil { startPolling() }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func shutdown() {
        stopPolling()
        scanners.stop()
        api.invalidate()
        attachments.removeAll()
    }

    func applySnapshot(
        status: ServerStatus?, history: [NetSample], inbounds: [Inbound], clients: [PanelClient],
        onlines: Set<String>, lastOnline: [String: Date]
    ) {
        self.status = status
        self.history = history
        self.inbounds = inbounds
        self.clients = clients
        self.onlines = onlines
        self.lastOnline = lastOnline
        loadedData = true
        phase = .ready
    }

    func refreshAll() async {
        await refreshStatus()
        await refreshData(silent: false)
    }

    func refreshStatus() async {
        do {
            let j = try await api.call(.get, "panel/api/server/status")
            var s = ServerStatus(j)
            if let want = xrayExpectation {
                if s.xrayRunning == want { xrayExpectation = nil } else { s.xrayState = want ? .running : .stopped }
            }
            if xrayExpectation == nil, let old = status, old.xrayState != .unknown, old.xrayRunning != s.xrayRunning {
                let why = s.xrayError
                log(
                    s.xrayRunning ? .success : .error,
                    s.xrayRunning
                        ? L("service.xray.backUp") : (why.isEmpty ? L("service.xray.wentDown") : L("service.xray.wentDownWithError \(why)"))
                )
            }
            status = s
            sampleId += 1
            history.append(NetSample(id: sampleId, up: s.netUp, down: s.netDown))
            if history.count > 90 { history.removeFirst(history.count - 90) }
        } catch PanelAPI.Failure.unauthorized {
            handleExpired()
        } catch {}
    }

    func refreshData(silent: Bool) async {
        do {
            let list = try await api.call(.get, "panel/api/inbounds/list").array.map(Inbound.init)
            inbounds = list
            clients = try await api.call(.get, "panel/api/clients/list").array.map(PanelClient.init)
            if let o = try? await api.call(.post, "panel/api/clients/onlines") { onlines = Set(o.array.map(\.str)) }
            if let lo = try? await api.call(.post, "panel/api/clients/lastOnline") { lastOnline = Self.parseLastOnline(lo) }
            loadedData = true
        } catch PanelAPI.Failure.unauthorized {
            handleExpired()
        } catch {
            if !silent { show(error) }
        }
    }

    private static func parseLastOnline(_ j: JSON) -> [String: Date] {
        var out: [String: Date] = [:]
        for (k, v) in j.object {
            let t = v.double
            guard t > 0 else { continue }
            out[k] = Date(timeIntervalSince1970: t > 1e11 ? t / 1000 : t)
        }
        return out
    }

    private func handleExpired() {
        guard phase == .ready else { return }
        log(.warning, L("service.signIn.expired"))
        stopPolling()
        Task { await signIn() }
    }

    func show(_ text: String, error: Bool = false) {
        let t = Toast(text: text, isError: error)
        toast = t
        Task {
            try? await Task.sleep(for: .milliseconds(2600))
            if toast == t { toast = nil }
        }
    }

    func show(_ error: Error) { show(error.localizedDescription, error: true) }

    @discardableResult
    func perform(_ done: String, key: BusyKey? = nil, reload: Bool = true, _ op: () async throws -> Void) async -> Bool {
        if let key {
            guard !busy.contains(key) else { return false }
            busy.insert(key)
        }
        defer { if let key { busy.remove(key) } }
        do {
            try await op()
            show(done)
            log(.success, done)
            if reload { await refreshData(silent: true) }
            return true
        } catch {
            show(error)
            log(.error, L("service.actionFailed \(error.localizedDescription)"))
            return false
        }
    }

    func isBusy(_ key: BusyKey) -> Bool { busy.contains(key) }

    func restoreXrayState(_ state: XrayState?) {
        if let state { status?.xrayState = state }
    }

    func patchInbound(_ id: Int, _ change: (inout Inbound) -> Void) {
        if let i = inbounds.firstIndex(where: { $0.id == id }) { change(&inbounds[i]) }
    }

    func patchClient(_ email: String, _ change: (inout PanelClient) -> Void) {
        if let i = clients.firstIndex(where: { $0.email == email }) { change(&clients[i]) }
    }

    /// Пока сервер не подтвердил новое состояние Xray, кэш статуса 3x-ui (обновляется раз в 2 с) его не перезаписывает
    func expectXray(running: Bool?) {
        xrayExpectation = running
        if let running, status != nil { status?.xrayState = running ? .running : .stopped }
    }

}

@MainActor
protocol SessionAttachment: AnyObject {
    func sessionDidSignIn(_ session: PanelSession) async
}
