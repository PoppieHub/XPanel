import Foundation

/// Методы управления: одно имя и для сокета, и для инструмента MCP.
/// Маршрутизатор — исчерпывающий switch: новый метод без обработчика не скомпилируется.
enum ControlMethod: String, CaseIterable, Sendable {
    case listServers = "list_servers"
    case addServer = "add_server"
    case connectServer = "connect_server"
    case disconnectServer = "disconnect_server"
    case serverStatus = "server_status"
    case listInbounds = "list_inbounds"
    case listClients = "list_clients"
    case listTariffs = "list_tariffs"
    case issueAccess = "issue_access"
    case renewClient = "renew_client"
    case setClientEnabled = "set_client_enabled"
    case deleteClient = "delete_client"
    case restartXray = "restart_xray"
    case stopXray = "stop_xray"
    case scannerStatus = "scanner_status"
    case scannerInstall = "scanner_install"
    case scannerSet = "scanner_set"
    case scannerUninstall = "scanner_uninstall"
}

/// Управление для ИИ: запрос из сокета → действие с сессией панели (docs/CONTROL.md)
@MainActor
final class ControlAPI {
    struct Failure: Error {
        let code: String
        let message: String
        init(_ code: String, _ message: String) {
            self.code = code
            self.message = message
        }
    }

    let store: ServerStore
    let tunnels: TunnelManager
    var confirm: (_ title: String, _ message: String, _ action: String) async -> Bool
    var connectTimeout: Double = 30

    init(
        store: ServerStore, tunnels: TunnelManager,
        confirm: @escaping (_ title: String, _ message: String, _ action: String) async -> Bool
    ) {
        self.store = store
        self.tunnels = tunnels
        self.confirm = confirm
    }

    func respond(_ data: Data) async -> Data {
        guard let req = JSON.parse(data), !req["method"].str.isEmpty else {
            return encode(["id": NSNull(), "error": ["code": "bad_request", "message": "Expected {\"id\", \"method\", \"params\"}"]])
        }
        let id = req["id"].any
        do {
            let result = try await call(req["method"].str, req["params"])
            return encode(["id": id, "result": result])
        } catch let f as Failure {
            return encode(["id": id, "error": ["code": f.code, "message": f.message]])
        } catch {
            return encode(["id": id, "error": ["code": "failed", "message": error.localizedDescription]])
        }
    }

    func call(_ name: String, _ p: JSON) async throws -> Any {
        guard let method = ControlMethod(rawValue: name) else { throw Failure("unknown_method", "Unknown method \(name)") }
        switch method {
        case .listServers: return store.servers.map(serverInfo)
        case .addServer: return try addServer(p)
        case .connectServer: return try await connect(p)
        case .disconnectServer:
            let s = try server(p)
            note(s, method)
            tunnels.tunnel(for: s).stop()
            return serverInfo(s)
        case .serverStatus: return try status(p)
        case .listInbounds: return try listInbounds(p)
        case .listClients: return try listClients(p)
        case .listTariffs: return try listTariffs(p)
        case .issueAccess: return try await issue(p)
        case .renewClient: return try await renew(p)
        case .setClientEnabled: return try await setEnabled(p)
        case .deleteClient: return try await deleteClient(p)
        case .restartXray: return try await xray(p, stop: false)
        case .stopXray: return try await xray(p, stop: true)
        case .scannerStatus: return try await scannerStatus(p)
        case .scannerInstall: return try await scannerInstall(p)
        case .scannerSet: return try await scannerSet(p)
        case .scannerUninstall: return try await scannerUninstall(p)
        }
    }

    func server(_ p: JSON) throws -> Server {
        let key = p["server"].str.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { throw Failure("bad_request", "params.server is required (id or name)") }
        if let s = store.servers.first(where: { $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame }) { return s }
        let byName = store.servers.filter { $0.displayName.caseInsensitiveCompare(key) == .orderedSame }
        if byName.count == 1 { return byName[0] }
        if byName.count > 1 { throw Failure("ambiguous", "Several servers are named \(key): use id") }
        throw Failure("not_found", "No server \(key). Call list_servers")
    }

    func session(_ s: Server) throws -> PanelSession {
        guard let p = tunnels.tunnel(for: s).panel, p.phase == .ready else {
            throw Failure("not_connected", "Server \(s.displayName) is not connected. Call connect_server first")
        }
        return p
    }

    func serverInfo(_ s: Server) -> [String: Any] {
        let t = tunnels.tunnel(for: s)
        var d: [String: Any] = [
            "id": s.id.uuidString, "name": s.displayName, "host": s.host, "user": s.user,
            "state": Self.stateName(t.state),
        ]
        if case .failed(let msg) = t.state { d["error"] = msg }
        if let p = t.panel {
            d["panel"] = Self.phaseName(p.phase)
            if case .failed(let msg) = p.phase { d["panel_error"] = msg }
            if p.phase == .outdated { d["panel_error"] = "The server runs 3x-ui 2.x. XPanel works with 3x-ui 3.x" }
        }
        if let next = nextStep(t) { d["next"] = next }
        return d
    }

    private func nextStep(_ t: Tunnel) -> String? {
        if case .needsTrust = t.state { return "Ask the user to compare and confirm the server key fingerprint in the XPanel window" }
        if case .failed = t.state, t.server.authMethod == .password {
            return "Ask the user to check the SSH password in XPanel server settings"
        }
        switch t.panel?.phase {
        case .needsCredentials: return "Ask the user to sign in to the 3x-ui panel in the XPanel window"
        case .needsOTP: return "Ask the user to enter the two-factor code in the XPanel window"
        case .outdated: return "Ask the user to update 3x-ui on the server to 3.x, then call connect_server again"
        default: return nil
        }
    }

    static func stateName(_ s: Tunnel.State) -> String {
        switch s {
        case .idle: return "idle"
        case .verifying: return "verifying"
        case .needsTrust: return "needs_trust"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .reconnecting: return "reconnecting"
        case .failed: return "failed"
        }
    }

    static func phaseName(_ p: PanelSession.Phase) -> String {
        switch p {
        case .signingIn: return "signing_in"
        case .needsCredentials: return "needs_credentials"
        case .needsOTP: return "needs_otp"
        case .ready: return "ready"
        case .failed, .outdated: return "failed"
        }
    }

    func note(_ s: Server, _ method: ControlMethod) {
        EventLog.shared.add(s.id, .info, L("control.log.command \(method.rawValue)"))
    }

    /// Действия сессии сообщают об ошибке тостом: новый тост-ошибка после действия — это отказ
    func failIfErrorToast(_ p: PanelSession, since before: UUID?) throws {
        if let t = p.toast, t.id != before, t.isError { throw Failure("failed", t.text) }
    }

    private func encode(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    }
}
