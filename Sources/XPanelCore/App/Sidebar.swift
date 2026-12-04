import Foundation
import SwiftUI

struct Sidebar: View {
    @Environment(ServerStore.self) var store
    @Environment(TunnelManager.self) var tunnels
    @Environment(ThemeStore.self) var theme
    @Environment(UIState.self) var ui
    var compact = false
    var updateAvailable = false

    var body: some View {
        VStack(spacing: 0) {
            DSScroll {
                VStack(spacing: 10) {
                    if store.servers.isEmpty && !compact {
                        Text("sidebar.empty")
                            .font(Typo.body).foregroundStyle(theme.current.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.top, 6)
                    }
                    ForEach(store.servers) { s in
                        ServerGroup(server: s, tunnel: tunnels.tunnel(for: s), compact: compact)
                    }
                }
                .padding(.horizontal, compact ? 8 : 12)
                .padding(.top, 14)
            }

            VStack(spacing: 1) {
                FooterRow(title: L("common.addServer"), icon: "plus", selected: ui.route == .newServer, compact: compact)
                    .pressable(L("common.addServer"), id: "nav:newServer", selected: ui.route == .newServer) { ui.route = .newServer }
                FooterRow(
                    title: L("app.about"), icon: "info.circle", selected: ui.route == .about, compact: compact, badge: updateAvailable
                )
                .pressable(L("app.about"), id: "nav:about", selected: ui.route == .about) { ui.route = .about }
                .accessibilityHint(updateAvailable ? L("updates.available") : "")
                FooterRow(title: L("common.settings"), icon: "gearshape", selected: ui.route == .appSettings, compact: compact)
                    .pressable(L("common.settings"), id: "nav:appSettings", selected: ui.route == .appSettings) {
                        ui.route = .appSettings
                    }
            }
            .padding(.horizontal, compact ? 8 : 12).padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(theme.current.line).frame(height: 1) }
        }
        .padding(.top, 14)
        .background(theme.current.sidebar.overlay { WindowDragArea() }.ignoresSafeArea())
    }
}
