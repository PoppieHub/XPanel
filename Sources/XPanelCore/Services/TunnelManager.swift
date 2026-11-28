import Combine
import Foundation

@MainActor
final class TunnelManager: ObservableObject {
    private var tunnels: [UUID: Tunnel] = [:]
    var onPanelUserSaved: ((UUID, String) -> Void)?
    var onPanelPathDetected: ((UUID, String) -> Void)?

    func tunnel(for server: Server) -> Tunnel {
        if let t = tunnels[server.id] {
            // Название, иконка и цвет на туннель не влияют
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
        tunnels[server.id] = t
        return t
    }

    func remove(_ id: UUID) {
        tunnels[id]?.stop()
        tunnels[id] = nil
    }

    func stopAll() { tunnels.values.forEach { $0.stop() } }

    func appActivityChanged(_ active: Bool) {
        PanelSession.appIsActive = active
        tunnels.values.forEach { $0.panel?.restartPollingIfRunning() }
    }

    var connectedCount: Int { tunnels.values.filter { $0.state == .connected }.count }
}
