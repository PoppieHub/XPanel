import Foundation
import Network
import Observation

/// Туннели всех серверов; переподключение при смене сети и пробуждении Mac
@MainActor
@Observable
final class TunnelManager {
    @ObservationIgnored private var tunnels: [UUID: Tunnel] = [:]
    @ObservationIgnored var onPanelUserSaved: ((UUID, String) -> Void)?
    @ObservationIgnored var onPanelPathDetected: ((UUID, String) -> Void)?
    /// Без этого macOS усыпляет (App Nap) XPanel, когда окно не на переднем плане: опрос и ответы MCP замирают
    @ObservationIgnored private var activity: NSObjectProtocol?
    private let pathMonitor = NWPathMonitor()

    init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.tunnels.values.forEach { $0.retryNow() } }
        }
        pathMonitor.start(queue: DispatchQueue(label: "xpanel.network"))
    }

    deinit { pathMonitor.cancel() }

    /// Туннель пересоздаётся только при смене параметров подключения: название, иконка и цвет на него не влияют
    func tunnel(for server: Server) -> Tunnel {
        if let t = tunnels[server.id] {
            if t.server.connectionKey == server.connectionKey { return t }
            let wasActive = t.isActive
            t.stop()
            let n = make(server)
            if wasActive { n.start() }
            return n
        }
        return make(server)
    }

    private func make(_ server: Server) -> Tunnel {
        let t = Tunnel(server: server)
        t.onPanelUserSaved = { [weak self] u in self?.onPanelUserSaved?(server.id, u) }
        t.onPanelPathDetected = { [weak self] p in self?.onPanelPathDetected?(server.id, p) }
        t.onStateChange = { [weak self] in self?.updateActivity() }
        tunnels[server.id] = t
        return t
    }

    func remove(_ id: UUID) {
        tunnels[id]?.stop()
        tunnels[id] = nil
        updateActivity()
    }

    func stopAll() { tunnels.values.forEach { $0.stop() } }

    func systemDidWake() { tunnels.values.forEach { $0.systemDidWake() } }

    private func updateActivity() {
        let needed = tunnels.values.contains { $0.isActive }
        if needed, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep], reason: "SSH tunnels to 3x-ui panels")
        } else if !needed, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    func windowVisibilityChanged(_ visible: Bool) {
        guard PanelSession.windowVisible != visible else { return }
        PanelSession.windowVisible = visible
        tunnels.values.forEach { $0.panel?.restartPollingIfRunning() }
    }
}
