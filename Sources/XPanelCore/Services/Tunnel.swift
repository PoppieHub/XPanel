import Foundation
import Observation

@MainActor
@Observable
final class Tunnel {
    enum State: Equatable {
        case idle
        case verifying
        case needsTrust(ResolvedHost, fingerprints: [String], lines: String)
        case connecting
        case connected
        /// Соединение пропало само (сон, смена сети): ждём следующей попытки
        case reconnecting
        case failed(String)
    }

    private(set) var state: State = .idle {
        didSet { if state != oldValue { onStateChange?() } }
    }
    private(set) var panel: PanelSession?
    var panelExposed = false
    let server: Server
    @ObservationIgnored var onPanelUserSaved: ((String) -> Void)?
    @ObservationIgnored var onPanelPathDetected: ((String) -> Void)?
    @ObservationIgnored var onStateChange: (() -> Void)?

    /// Пользователь хочет держать туннель открытым (нажал «Подключить» и не нажимал «Отключить»)
    @ObservationIgnored private(set) var wanted = false
    /// Повторять имеет смысл, только если с этими настройками уже удавалось подключиться
    @ObservationIgnored private var everConnected = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// Номер попытки переподключения; пока он больше нуля, проверка ключа и запуск ssh — части переподключения
    private(set) var retryAttempt = 0

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var stderrLog = ""
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var resolved: ResolvedHost?

    init(server: Server) { self.server = server }

    private func log(_ level: LogEvent.Level, _ text: String) { EventLog.shared.add(server.id, level, text) }

    var isActive: Bool {
        switch state {
        case .verifying, .connecting, .connected, .needsTrust, .reconnecting: return true
        default: return false
        }
    }

    func start() {
        guard !isActive else { return }
        wanted = true
        begin()
    }

    /// Сбой ssh-keyscan считается временным: сразу после сна сети ещё нет
    private func begin() {
        if let err = server.validationError { fail(err, transient: false); return }
        stopProcess()
        state = .verifying
        Task {
            if Secrets.needsUnlock, !(await Secrets.unlock()) {
                fail(L("ssh.unlockCanceled"), transient: false)
                return
            }
            guard wanted, state == .verifying else { return }
            switch await HostKeys.check(server) {
            case .known(let rh):
                guard wanted, state == .verifying else { return }
                resolved = rh
                launch()
            case .unknown(let rh, let fps, let lines):
                log(.warning, L("ssh.log.unknownHost"))
                state = .needsTrust(rh, fingerprints: fps, lines: lines)
            case .failed(let msg):
                log(.error, msg)
                fail(msg, transient: true)
            }
        }
    }

    /// Ошибка подключения: если туннель уже работал и причина временная — повторить позже, иначе показать ошибку
    private func fail(_ message: String, transient: Bool) {
        guard wanted, everConnected, transient else {
            wanted = false
            everConnected = false
            retryAttempt = 0
            state = .failed(message)
            return
        }
        scheduleRetry()
    }

    private func scheduleRetry() {
        retryAttempt += 1
        let attempt = retryAttempt
        if attempt == 1 { log(.warning, L("ssh.log.reconnecting")) }
        state = .reconnecting
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Reconnect.delay(attempt: attempt) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.wanted, case .reconnecting = self.state else { return }
            self.begin()
        }
    }

    /// Сеть снова доступна или Mac проснулся: не ждать паузы между попытками
    func retryNow() {
        guard wanted, case .reconnecting = state else { return }
        retryTask?.cancel()
        begin()
    }

    /// После сна ssh ещё жив, но соединение уже мёртвое: ServerAlive заметит это только через минуту
    func systemDidWake() {
        guard wanted else { return }
        switch state {
        case .connected:
            log(.info, L("ssh.log.wake"))
            teardown()
            begin()
        case .reconnecting:
            retryNow()
        default:
            break
        }
    }

    func trustAndConnect() {
        guard case .needsTrust(let rh, _, let lines) = state else { return }
        do {
            try HostKeys.trust(rh, lines: lines)
            log(.info, L("ssh.log.hostTrusted"))
            resolved = rh
            launch()
        } catch {
            state = .failed(L("ssh.trustFailed \(error.localizedDescription)"))
        }
    }

    /// Занятый локальный порт — временная ошибка: только что закрытый ssh мог ещё не отпустить его
    private func launch() {
        stderrLog = ""
        stopping = false
        if isLocalPortOpen(server.localPort) {
            fail(L("ssh.localPortBusy.message \(server.localPort)"), transient: true)
            return
        }
        state = .connecting

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        let args = Self.sshArguments(for: server)
        var env = ProcessInfo.processInfo.environment
        for k in ["SSH_ASKPASS", "SSH_ASKPASS_REQUIRE", "XPANEL_ASKPASS_ID", "XPANEL_ASKPASS_FIFO"] { env.removeValue(forKey: k) }

        switch server.authMethod {
        case .key:
            break
        case .password:
            guard let pass = Secrets.get(account: server.sshSecretAccount), !pass.isEmpty,
                let exe = Bundle.main.executablePath, let fifo = AskpassChannel.make(secret: pass)
            else {
                fail(L("ssh.noPassword"), transient: false)
                return
            }
            env["SSH_ASKPASS"] = exe
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["XPANEL_ASKPASS_FIFO"] = fifo
            env["DISPLAY"] = env["DISPLAY"] ?? ":0"
        }

        p.arguments = args
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        p.standardError = errPipe
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
            Task { @MainActor in self?.stderrLog += s }
        }
        p.terminationHandler = { [weak self] proc in
            errPipe.fileHandleForReading.readabilityHandler = nil
            let code = proc.terminationStatus
            Task { @MainActor in self?.processEnded(proc, code: code) }
        }

        do {
            try p.run()
        } catch {
            fail(L("ssh.launchFailed \(error.localizedDescription)"), transient: false)
            return
        }
        process = p
        TunnelRegistry.add(pid: p.processIdentifier, port: server.localPort)
        waitForPort(p)
    }

    /// Без шелла; цель после «--», чтобы хост не мог стать опцией ssh.
    static func sshArguments(for server: Server) -> [String] {
        ["-N", "-T", "-L", "127.0.0.1:\(server.localPort):127.0.0.1:\(server.panelPort)", "-o", "ExitOnForwardFailure=yes"]
            + commonOptions(server) + ["--", server.sshTarget]
    }

    /// Одна фиксированная команда на сервере (остановка/запуск 3x-ui): без проброса портов
    static func execArguments(for server: Server, command: RemoteCommand) -> [String] {
        ["-T"] + commonOptions(server) + ["--", server.sshTarget, command.line]
    }

    private static func commonOptions(_ server: Server) -> [String] {
        var args =
            [
                "-o", "ServerAliveInterval=20",
                "-o", "ServerAliveCountMax=3",
                "-o", "ConnectTimeout=15",
                "-o", "StrictHostKeyChecking=yes",
                "-o", "ControlMaster=no",
                "-o", "ControlPath=none",
                "-o", "ForwardAgent=no",
                "-o", "ForwardX11=no",
                "-o", "PermitLocalCommand=no",
                "-o", "GatewayPorts=no",
            ] + HostKeys.baseArgs(server)
        switch server.authMethod {
        case .key:
            args += ["-o", "BatchMode=yes"]
            let key = server.keyPath.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                args += ["-i", (key as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"]
            }
        case .password:
            args += [
                "-o", "PreferredAuthentications=password,keyboard-interactive",
                "-o", "PubkeyAuthentication=no",
                "-o", "NumberOfPasswordPrompts=1",
            ]
        }
        return args
    }

    func runRemote(_ command: RemoteCommand) async -> ProcResult {
        var env: [String: String] = [:]
        if server.authMethod == .password {
            guard let pass = Secrets.get(account: server.sshSecretAccount), !pass.isEmpty,
                let exe = Bundle.main.executablePath, let fifo = AskpassChannel.make(secret: pass)
            else {
                return ProcResult(code: -1, out: L("ssh.noPassword"))
            }
            env = [
                "SSH_ASKPASS": exe, "SSH_ASKPASS_REQUIRE": "force", "XPANEL_ASKPASS_FIFO": fifo,
                "DISPLAY": ProcessInfo.processInfo.environment["DISPLAY"] ?? ":0",
            ]
        }
        return await runTool(
            "/usr/bin/ssh", Self.execArguments(for: server, command: command), timeout: 60, env: env,
            separateErrors: command.separatesErrors)
    }

    private func waitForPort(_ p: Process) {
        let port = server.localPort
        Task { @MainActor in
            for _ in 0..<200 {
                guard self.process === p, p.isRunning, self.state == .connecting else { return }
                let open = await Task.detached { isLocalPortOpen(port) }.value
                if open {
                    self.log(.success, L("ssh.log.tunnelOpened"))
                    self.everConnected = true
                    self.retryTask = nil
                    self.retryAttempt = 0
                    self.state = .connected
                    self.openPanel()
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if self.state == .connecting, self.process === p {
                let out = self.cleanLog()
                self.teardown()
                self.log(.error, L("ssh.timeout"))
                self.fail(L("ssh.timeout.details \(out)"), transient: true)
            }
        }
    }

    private func openPanel() {
        guard let rh = resolved else { return }
        let s = PanelSession(server: server, host: rh)
        s.onCredentialsSaved = { [weak self] u in self?.onPanelUserSaved?(u) }
        s.onPathDetected = { [weak self] p in self?.onPanelPathDetected?(p) }
        s.remote = { [weak self] c in
            await self?.runRemote(c) ?? ProcResult(code: -1, out: L("ssh.notConnected"))
        }
        panel = s
        Task { await s.signIn() }
        Task {
            let exposed = await HostKeys.panelIsPublic(rh, port: server.panelPort)
            if self.panel === s {
                self.panelExposed = exposed
                if exposed { self.log(.warning, L("ssh.log.panelExposed \(self.server.panelPort)")) }
            }
        }
    }

    private func processEnded(_ p: Process, code: Int32) {
        TunnelRegistry.remove(pid: p.processIdentifier)
        guard process === p else { return }
        process = nil
        panel?.shutdown()
        panel = nil
        if stopping { state = .idle; return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            let out = self.cleanLog()
            let e = SSHError.explain(out)
            let firstLine = out.split(separator: "\n").last.map(String.init) ?? ""
            let exit = Int(code)
            let lost = L("ssh.connectionLost \(exit)")
            self.log(.error, out.isEmpty ? lost : "\(e.title): \(firstLine)")
            guard self.process == nil, !self.stopping else { return }
            self.fail(out.isEmpty ? lost : out, transient: SSHError.isTransient(out))
        }
    }

    func cleanLog() -> String {
        stderrLog
            .split(separator: "\n")
            .filter { !$0.contains("Warning: Permanently added") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func stop() {
        if state == .connected { log(.info, L("ssh.log.tunnelClosed")) }
        wanted = false
        everConnected = false
        retryAttempt = 0
        teardown()
        state = .idle
    }

    /// Закрыть ssh и панель, не меняя намерения пользователя
    private func teardown() {
        retryTask?.cancel()
        retryTask = nil
        stopping = true
        panel?.shutdown()
        panel = nil
        panelExposed = false
        stopProcess()
    }

    private func stopProcess() {
        if let p = process, p.isRunning { p.terminate() }
        process = nil
    }

    /// Только для самопроверки интерфейса
    func previewState(_ s: State) { state = s }

    func attachPreview(_ p: PanelSession) {
        panel = p
        state = .connected
    }

    func reconnect() {
        stop()
        start()
    }
}
