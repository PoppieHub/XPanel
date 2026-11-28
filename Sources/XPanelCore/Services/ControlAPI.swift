import Foundation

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

    func call(_ method: String, _ p: JSON) async throws -> Any {
        switch method {
        case "list_servers": return store.servers.map(serverInfo)
        case "add_server": return try addServer(p)
        case "connect_server": return try await connect(p)
        case "disconnect_server":
            let s = try server(p)
            note(s, method)
            tunnels.tunnel(for: s).stop()
            return serverInfo(s)
        case "server_status": return try status(p)
        case "list_inbounds": return try listInbounds(p)
        case "list_clients": return try listClients(p)
        case "list_tariffs": return try listTariffs(p)
        case "issue_access": return try await issue(p)
        case "renew_client": return try await renew(p)
        case "set_client_enabled": return try await setEnabled(p)
        case "delete_client": return try await deleteClient(p)
        case "restart_xray": return try await xray(p, stop: false)
        case "stop_xray": return try await xray(p, stop: true)
        default: throw Failure("unknown_method", "Unknown method \(method)")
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
        case .failed: return "failed"
        }
    }

    func note(_ s: Server, _ method: String) {
        EventLog.shared.add(s.id, .info, L("control.log.command \(method)"))
    }

    /// Действия сессии сообщают об ошибке тостом: новый тост-ошибка после действия — это отказ
    func failIfErrorToast(_ p: PanelSession, since before: UUID?) throws {
        if let t = p.toast, t.id != before, t.isError { throw Failure("failed", t.text) }
    }

    private func encode(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    }
}
