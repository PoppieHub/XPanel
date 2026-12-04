import Foundation
import Observation

/// Список серверов в UserDefaults
@MainActor
@Observable
final class ServerStore {
    private(set) var servers: [Server] = []
    private let key = "servers.v1"

    @ObservationIgnored private var demo = false
    private let defaults: UserDefaults

    /// При первом запуске переносит пароли из старой связки ключей — до первых подключений
    init(load: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if load, let data = defaults.data(forKey: key),
            let list = try? JSONDecoder().decode([Server].self, from: data)
        {
            servers = list
            if defaults === UserDefaults.standard {
                Secrets.migrateLegacy(accounts: list.flatMap { [$0.sshSecretAccount, $0.panelPasswordAccount, $0.panelTokenAccount] })
            }
        }
    }

    /// Демо и снимки: заданный список, ничего не сохраняется
    static func preview(_ list: [Server]) -> ServerStore {
        let s = ServerStore(load: false)
        s.servers = list
        s.demo = true
        return s
    }

    private func save() {
        if demo { return }
        if let data = try? JSONEncoder().encode(servers) {
            defaults.set(data, forKey: key)
        }
    }

    func nextLocalPort(excluding id: UUID? = nil) -> Int {
        let used = Set(servers.filter { $0.id != id }.map(\.localPort))
        var p = 28100
        while used.contains(p) { p += 1 }
        return p
    }

    func upsert(_ server: Server) {
        var s = server
        if s.localPort == 0 || servers.contains(where: { $0.id != s.id && $0.localPort == s.localPort }) {
            s.localPort = nextLocalPort(excluding: s.id)
        }
        if let i = servers.firstIndex(where: { $0.id == s.id }) {
            servers[i] = s
        } else {
            servers.append(s)
        }
        save()
    }

    func delete(_ server: Server) {
        servers.removeAll { $0.id == server.id }
        Secrets.delete(account: server.sshSecretAccount)
        Secrets.delete(account: server.panelPasswordAccount)
        Secrets.delete(account: server.panelTokenAccount)
        save()
    }

    func move(_ server: Server, by delta: Int) {
        guard let i = servers.firstIndex(of: server) else { return }
        let j = i + delta
        guard servers.indices.contains(j) else { return }
        servers.swapAt(i, j)
        save()
    }
}
