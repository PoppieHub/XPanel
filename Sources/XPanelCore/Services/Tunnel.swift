import Combine
import Foundation

@MainActor
final class Tunnel: ObservableObject {
    enum State: Equatable {
        case idle
        case verifying
        case needsTrust(ResolvedHost, fingerprints: [String], lines: String)
        case connecting
        case connected
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var panel: PanelSession?
    @Published var panelExposed = false
    let server: Server
    var onPanelUserSaved: ((String) -> Void)?
    var onPanelPathDetected: ((String) -> Void)?

    private var process: Process?
    private var stderrLog = ""
    private var stopping = false
    private var resolved: ResolvedHost?

    init(server: Server) { self.server = server }

    private func log(_ level: LogEvent.Level, _ text: String) { EventLog.shared.add(server.id, level, text) }

    var isActive: Bool {
        switch state {
        case .verifying, .connecting, .connected, .needsTrust: return true
        default: return false
        }
    }

    func start() {
        guard !isActive else { return }
        if let err = server.validationError { state = .failed(err); return }
        stopProcess()
        state = .verifying
        Task {
            if Secrets.needsUnlock, !(await Secrets.unlock()) {
                state = .failed(L("ssh.unlockCanceled"))
                return
            }
            switch await HostKeys.check(server) {
            case .known(let rh):
                resolved = rh
                launch()
            case .unknown(let rh, let fps, let lines):
                log(.warning, L("ssh.log.unknownHost"))
                state = .needsTrust(rh, fingerprints: fps, lines: lines)
            case .failed(let msg):
                log(.error, msg)
                state = .failed(msg)
            }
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

    private func launch() {
        stderrLog = ""
        stopping = false
        if isLocalPortOpen(server.localPort) {
            state = .failed(L("ssh.localPortBusy.message \(server.localPort)"))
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
                state = .failed(L("ssh.noPassword"))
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
            state = .failed(L("ssh.launchFailed \(error.localizedDescription)"))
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
        return await runTool("/usr/bin/ssh", Self.execArguments(for: server, command: command), timeout: 60, env: env)
    }

    private func waitForPort(_ p: Process) {
        let port = server.localPort
        Task { @MainActor in
            for _ in 0..<200 {
                guard self.process === p, p.isRunning, self.state == .connecting else { return }
                let open = await Task.detached { isLocalPortOpen(port) }.value
                if open {
                    self.log(.success, L("ssh.log.tunnelOpened"))
                    self.state = .connected
                    self.openPanel()
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if self.state == .connecting {
                let out = self.cleanLog()
                self.stop()
                self.log(.error, L("ssh.timeout"))
                self.state = .failed(L("ssh.timeout.details \(out)"))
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
            self.state = .failed(out.isEmpty ? lost : out)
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
        stopping = true
        panel?.shutdown()
        panel = nil
        panelExposed = false
        stopProcess()
        state = .idle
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
