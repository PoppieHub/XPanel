import Foundation
import Observation

@MainActor
@Observable
final class PanelSession {
    enum Phase: Equatable {
        case signingIn
        case needsCredentials(String?)
        case needsOTP(String?)
        case ready
        case failed(String)
    }
    enum Tab: String, CaseIterable, Identifiable {
        case overview, inbounds, clients, logs, web
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return L("service.tab.overview")
            case .inbounds: return L("service.tab.inbounds")
            case .clients: return L("service.tab.clients")
            case .logs: return L("service.tab.logs")
            case .web: return L("service.tab.web")
            }
        }
        var icon: String {
            switch self {
            case .overview: return "gauge.with.dots.needle.67percent"
            case .inbounds: return "point.3.connected.trianglepath.dotted"
            case .clients: return "person.2"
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
    @ObservationIgnored private(set) var isV3 = true
    @ObservationIgnored private(set) var serverPrefix = "panel/api/server/"
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var sampleId = 0
    @ObservationIgnored private var otpRequired = false
    @ObservationIgnored var linkHostCache: String?

    /// Объекты интерфейса с временем жизни сессии (веб-панель); сервис не знает их типов.
    @ObservationIgnored var attachments: [String: SessionAttachment] = [:]

    func log(_ level: LogEvent.Level, _ text: String) { EventLog.shared.add(server.id, level, text) }

    init(server: Server, host: ResolvedHost, api: PanelAPI? = nil) {
        self.server = server
        self.host = host
        self.api = api ?? PanelAPI(base: server.panelURL)
    }

    deinit { pollTask?.cancel() }

    func signIn(user: String? = nil, password: String? = nil, otp: String? = nil, remember: Bool = true) async {
        phase = .signingIn
        if !triedDetect, server.normalizedPath == "/", !(await panelAnswersAtRoot()) { return }
        if Secrets.needsUnlock { await Secrets.unlock() }
        do {
            guard try await authenticate(user: user, password: password, otp: otp, remember: remember) else { return }
            try await detectVersion()
            log(.success, L("service.signIn.done"))
            phase = .ready
            for a in attachments.values { await a.sessionDidSignIn(self) }
            await refreshAll()
            startPolling()
        } catch let e as PanelAPI.Failure where e == .notFound || (e == .unauthorized && server.panelAuth == .password) {
            if await pathDetectedOverSSH() { return }
            phase = .failed(L("errors.panelNotFound \(server.panelURL.absoluteString)"))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Панель не отвечает по «/» — ищем её путь по SSH. false — входить дальше не нужно:
    /// путь найден (туннель переподключится с ним) или ошибка уже показана.
    private func panelAnswersAtRoot() async -> Bool {
        switch await api.statusCode("") {
        case 404:
            triedDetect = true
            if let p = await PanelProbe.detectBasePath(server), p != "/" {
                log(.info, L("service.panel.pathDetected"))
                onPathDetected?(p)
                return false
            }
            log(.error, L("service.panel.pathNotDetected"))
            phase = .failed(L("errors.panelNotFoundNoPath \(server.panelURL.absoluteString)"))
            return false
        case 0:
            phase = .failed(PanelAPI.Failure.unreachable.localizedDescription)
            return false
        default:
            return true
        }
    }

    /// Панель ответила «нет такого» уже при входе: последняя попытка найти путь по SSH
    private func pathDetectedOverSSH() async -> Bool {
        guard !triedDetect, server.normalizedPath == "/" else { return false }
        triedDetect = true
        guard let p = await PanelProbe.detectBasePath(server), p != "/" else { return false }
        onPathDetected?(p)
        return true
    }

    /// true — вошли. false — нужен человек (логин и пароль, код 2FA) или нет токена: фаза уже выставлена.
    private func authenticate(user: String?, password: String?, otp: String?, remember: Bool) async throws -> Bool {
        switch server.panelAuth {
        case .token:
            guard let t = Secrets.get(account: server.panelTokenAccount), !t.isEmpty else {
                phase = .failed(L("errors.noToken"))
                return false
            }
            api.bearer = t
            return true
        case .password:
            let u = user ?? server.panelUser
            guard let p = password ?? Secrets.get(account: server.panelPasswordAccount), !u.isEmpty, !p.isEmpty else {
                phase = .needsCredentials(nil)
                return false
            }
            if otp == nil, await api.twoFactorEnabled() {
                otpRequired = true
                pendingUser = u; pendingPassword = p; pendingRemember = remember
                phase = .needsOTP(nil)
                return false
            }
            do {
                try await api.login(user: u, password: p, otp: otp)
            } catch PanelAPI.Failure.panel(let msg) {
                let reason = msg.isEmpty ? L("service.signIn.badCredentials") : msg
                log(.error, L("service.signIn.failed \(reason)"))
                if otpRequired {
                    phase = .needsOTP(msg.isEmpty ? L("errors.badOTP") : msg)
                } else {
                    phase = .needsCredentials(msg.isEmpty ? L("errors.badCredentials") : msg)
                }
                return false
            }
            if remember, password != nil {
                Secrets.set(p, account: server.panelPasswordAccount)
            }
            if user != nil { onCredentialsSaved?(u) }
            return true
        }
    }

    @ObservationIgnored private var pendingUser = ""
    @ObservationIgnored private var pendingPassword = ""
    @ObservationIgnored private var pendingRemember = true
    @ObservationIgnored var onCredentialsSaved: ((String) -> Void)?
    @ObservationIgnored var onPathDetected: ((String) -> Void)?
    @ObservationIgnored private var triedDetect = false

    func submitOTP(_ code: String) async {
        await signIn(user: pendingUser, password: pendingPassword, otp: code, remember: pendingRemember)
    }

    private func detectVersion() async throws {
        do {
            _ = try await api.call("GET", "panel/api/clients/list")
            isV3 = true
        } catch PanelAPI.Failure.notFound {
            isV3 = false
        }
        do {
            _ = try await api.call("GET", "panel/api/server/status")
            serverPrefix = "panel/api/server/"
        } catch PanelAPI.Failure.notFound {
            serverPrefix = "server/"
        }
    }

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
        let method = serverPrefix == "server/" ? "POST" : "GET"
        do {
            let j = try await api.call(method, serverPrefix + "status")
            var s = ServerStatus(j)
            if let want = xrayExpectation {
                if s.xrayRunning == want { xrayExpectation = nil } else { s.xrayState = want ? "running" : "stop" }
            }
            if xrayExpectation == nil, let old = status, !old.xrayState.isEmpty, old.xrayRunning != s.xrayRunning {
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
            let list = try await api.call("GET", "panel/api/inbounds/list").array.map(Inbound.init)
            inbounds = list
            if isV3 {
                clients = try await api.call("GET", "panel/api/clients/list").array.map(PanelClient.fromV3)
                if let o = try? await api.call("POST", "panel/api/clients/onlines") { onlines = Set(o.array.map(\.str)) }
                if let lo = try? await api.call("POST", "panel/api/clients/lastOnline") { lastOnline = Self.parseLastOnline(lo) }
            } else {
                clients = PanelClient.fromInbounds(list)
                if let o = try? await api.call("POST", "panel/api/inbounds/onlines") { onlines = Set(o.array.map(\.str)) }
                if let lo = try? await api.call("POST", "panel/api/inbounds/lastOnline") { lastOnline = Self.parseLastOnline(lo) }
            }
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

    /// key — действие, которое нельзя запустить повторно, пока оно идёт (кнопка блокируется по isBusy)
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

    func restoreXrayState(_ state: String?) {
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
        if let running, status != nil { status?.xrayState = running ? "running" : "stop" }
    }

}

@MainActor
protocol SessionAttachment: AnyObject {
    func sessionDidSignIn(_ session: PanelSession) async
}
