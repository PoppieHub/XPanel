import Foundation
import SwiftUI

/// Доступность пунктов — только по выбранному серверу: состояние туннеля меню не наблюдает, проверка — в действии.
struct ServerCommands: Commands {
    @ObservedObject var ui: UIState
    @ObservedObject var store: ServerStore
    let tunnels: TunnelManager

    private var server: Server? { ui.route?.serverID.flatMap { id in store.servers.first { $0.id == id } } }
    private var panel: PanelSession? { server.flatMap { tunnels.tunnel(for: $0).panel } }
    private var ready: Bool { panel?.phase == .ready }

    var body: some Commands {
        CommandMenu(L("app.menu.server")) {
            ForEach(Array(PanelSession.Tab.allCases.enumerated()), id: \.element) { i, tab in
                Button(tab.title) { open(tab) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                    .disabled(server == nil)
            }
            Button(L("events.title")) { if let s = server { ui.route = .events(s.id) } }
                .keyboardShortcut("6")
                .disabled(server == nil)
            Button(L("sidebar.serverSettings")) { if let s = server { ui.route = .serverSettings(s.id) } }
                .keyboardShortcut("7")
                .disabled(server == nil)
            Divider()
            Button(L("app.menu.previousServer")) { step(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(store.servers.count < 2)
            Button(L("app.menu.nextServer")) { step(1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(store.servers.count < 2)
            Divider()
            Button(L("app.menu.find")) { DSFocus.shared.requestSearch() }
                .keyboardShortcut("f")
            Button(L("common.refresh")) { if let p = panel { Task { await p.refreshData(silent: false) } } }
                .keyboardShortcut("r")
                .disabled(server == nil)
            Divider()
            if let s = server {
                let t = tunnels.tunnel(for: s)
                Button(t.isActive ? L("sidebar.disconnect") : L("sidebar.connect")) {
                    if t.isActive { t.stop() } else { t.start() }
                }
                .keyboardShortcut("k")
            }
        }
    }

    private func open(_ tab: PanelSession.Tab) {
        guard let s = server, let p = panel, ready else { return }
        p.tab = tab
        ui.route = .panel(s.id)
    }

    private func step(_ d: Int) {
        let list = store.servers
        guard !list.isEmpty else { return }
        let i = server.flatMap { s in list.firstIndex { $0.id == s.id } } ?? (d > 0 ? -1 : 0)
        ui.route = .panel(list[(i + d + list.count) % list.count].id)
    }
}
