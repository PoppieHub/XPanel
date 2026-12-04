import Foundation
import SwiftUI

/// Маршрут окна (сервер, настройки, добавление сервера) и открытая боковая панель
@MainActor
@Observable
final class UIState {
    enum Route: Equatable {
        case panel(UUID)
        case serverSettings(UUID)
        case events(UUID)
        case newServer
        case about
        case appSettings

        var serverID: UUID? {
            switch self {
            case .panel(let id), .serverSettings(let id), .events(let id): return id
            default: return nil
            }
        }
    }

    var route: Route? {
        didSet {
            if let id = route?.serverID {
                lastServer = id
                UserDefaults.standard.set(id.uuidString, forKey: "selection")
            }
        }
    }
    @ObservationIgnored private(set) var lastServer: UUID?

    init() {
        lastServer = UserDefaults.standard.string(forKey: "selection").flatMap(UUID.init)
    }

    func back(_ store: ServerStore) {
        if let id = lastServer, store.servers.contains(where: { $0.id == id }) {
            route = .panel(id)
        } else {
            route = store.servers.first.map { .panel($0.id) }
        }
    }
}

struct RootView: View {
    let updates: AppUpdates
    @Environment(ServerStore.self) var store
    @Environment(TunnelManager.self) var tunnels
    @Environment(ThemeStore.self) var theme
    @Environment(UIState.self) var ui
    @State private var layout = false

    /// Левая панель сворачивается без анимации: это происходит во время перетаскивания края окна, анимация даёт рывки.
    /// Контент заходит под полосу заголовка окна: кнопки окна стоят над боковой панелью, справа полоса пустая.
    var body: some View {
        let compact = layout
        HStack(spacing: 0) {
            Sidebar(compact: compact, updateAvailable: updates.updateAvailable)
                .frame(width: compact ? 72 : 252)
            Rectangle().fill(theme.current.line).frame(width: 1).ignoresSafeArea()
            ZStack {
                theme.current.canvas.overlay { WindowDragArea() }.ignoresSafeArea()
                detail.ignoresSafeArea(.container, edges: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 940
        } action: {
            if layout != $0 { layout = $0 }
        }
        .onAppear {
            if ui.route == nil { ui.back(store) }
            SelfShot.run(ui: ui, store: store, tunnels: tunnels)
            tunnels.onPanelPathDetected = { id, path in
                if var s = store.servers.first(where: { $0.id == id }) {
                    s.panelPath = path
                    store.upsert(s)
                    _ = tunnels.tunnel(for: s)
                }
            }
            tunnels.onPanelUserSaved = { id, user in
                if var s = store.servers.first(where: { $0.id == id }), s.panelUser != user {
                    s.panelUser = user
                    store.upsert(s)
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch ui.route {
        case .panel(let id):
            if let s = store.servers.first(where: { $0.id == id }) {
                ServerScreen(server: s, tunnel: tunnels.tunnel(for: s), onEdit: { ui.route = .serverSettings(id) })
                    .id(s.id)
            } else {
                Welcome(onAdd: { ui.route = .newServer })
            }
        case .serverSettings(let id):
            if let s = store.servers.first(where: { $0.id == id }) {
                ServerSettingsPage(
                    server: s, isNew: false,
                    onSave: {
                        store.upsert($0); ui.route = .panel($0.id)
                    },
                    onCancel: { ui.route = .panel(id) },
                    onDelete: { deleteServer(s) }
                )
                .id("settings-\(s.id)")
            }
        case .events(let id):
            if let s = store.servers.first(where: { $0.id == id }) {
                EventsPage(server: s).id("events-\(s.id)")
            }
        case .newServer:
            ServerSettingsPage(
                server: Server(), isNew: true,
                onSave: {
                    store.upsert($0); ui.route = .panel($0.id)
                },
                onCancel: { ui.back(store) },
                onDelete: {}
            )
            .id("new")
        case .about:
            AboutPage(updates: updates)
        case .appSettings:
            AppSettingsPage(onRelaunch: Relaunch.now)
        case nil:
            Welcome(onAdd: { ui.route = .newServer })
        }
    }

    private func deleteServer(_ s: Server) {
        Dialog.confirm(
            L("app.deleteServer.title \(s.displayName)"),
            L("app.deleteServer.message"),
            action: L("common.delete")
        ) { reallyDelete(s) }
    }

    private func reallyDelete(_ s: Server) {
        tunnels.remove(s.id)
        EventLog.shared.remove(s.id)
        TariffStore.remove(s.id)
        store.delete(s)
        ui.route = store.servers.first.map { .panel($0.id) }
    }
}

struct Welcome: View {
    @Environment(ThemeStore.self) var theme
    var onAdd: () -> Void
    var body: some View {
        ViewThatFits {
            HStack(spacing: 48) {
                rings; text
            }
            VStack(alignment: .leading, spacing: 28) {
                rings.frame(width: 160, height: 160); text
            }
        }
        .padding(40)
    }

    private var rings: some View {
        TunnelRings(animated: false, count: 7).frame(width: 220, height: 220)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("welcome.title")
                .font(Typo.hero)
                .foregroundStyle(theme.current.ink)
            Text("welcome.text")
                .font(Typo.lead)
                .foregroundStyle(theme.current.muted)
                .frame(maxWidth: 360, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onAdd) {
                Text("common.addServer").padding(.horizontal, 6)
            }
            .controlSize(.large)
            .buttonStyle(.ds(.primary))
            .keyboardShortcut("n")
            .padding(.top, 6)
        }
    }
}
