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

struct ServerGroup: View {
    @Environment(ThemeStore.self) var theme
    @Environment(UIState.self) var ui
    let server: Server
    let tunnel: Tunnel
    var compact = false

    private var selected: Bool { ui.route?.serverID == server.id }
    private func onSelect() { ui.route = .panel(server.id) }

    var body: some View {
        if compact { compactBody } else { fullBody }
    }

    private var compactBody: some View {
        VStack(spacing: 2) {
            ServerBadge(server: server, size: 34)
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(statusColor).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(theme.current.sidebar, lineWidth: 2))
                        .offset(x: 3, y: 3)
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .pressable(axLabel, id: "server:\(server.displayName)", selected: selected, action: onSelect)
                .help(Text(verbatim: "\(server.displayName): \(statusText)"))
                .rowContextMenu { serverMenu }
            if selected {
                if let p = tunnel.panel {
                    SectionList(session: p, serverID: server.id, compact: true)
                } else {
                    SectionListPlaceholder(compact: true)
                }
                ExtraRow(title: L("events.title"), icon: "list.bullet.rectangle", selected: ui.route == .events(server.id), compact: true)
                    .pressable(L("events.title"), id: "nav:events", selected: ui.route == .events(server.id)) {
                        ui.route = .events(server.id)
                    }
                    .padding(.horizontal, 4)
                SettingsSectionRow(selected: ui.route == .serverSettings(server.id), compact: true)
                    .pressable(L("sidebar.serverSettings"), id: "nav:serverSettings", selected: ui.route == .serverSettings(server.id)) {
                        ui.route = .serverSettings(server.id)
                    }
                    .padding(.horizontal, 4)
            }
        }
        .padding(.bottom, selected ? 6 : 0)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? theme.current.ink.opacity(theme.current.dark == false ? 0.04 : 0.05) : .clear))
    }

    private var serverMenu: [MenuEntry] {
        let actions: [MenuEntry]
        if tunnel.isActive {
            actions = [
                .action(L("sidebar.reconnect")) { tunnel.reconnect() },
                .action(L("sidebar.disconnect")) { tunnel.stop() },
            ]
        } else {
            actions = [.action(L("sidebar.connect")) { tunnel.start() }]
        }
        return actions + [.separator, .action(L("sidebar.serverSettings")) { ui.route = .serverSettings(server.id) }]
    }

    private var fullBody: some View {
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                ServerBadge(server: server, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.current.ink).lineLimit(1)
                    HStack(spacing: 5) {
                        StatusDot(color: statusColor).scaleEffect(0.75)
                        Text(statusText).font(.system(size: 11)).foregroundStyle(theme.current.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    Button {
                        if tunnel.isActive { tunnel.stop() } else { tunnel.start() }
                    } label: {
                        Image(systemName: tunnel.isActive ? "bolt.slash" : "bolt.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.current.muted)
                    }
                    .buttonStyle(.borderless)
                    .help(tunnel.isActive ? L("sidebar.disconnect") : L("sidebar.connect"))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 10)
            .pressable(axLabel, id: "server:\(server.displayName)", selected: selected, action: onSelect)
            .rowContextMenu { serverMenu }

            if selected {
                VStack(spacing: 1) {
                    if let p = tunnel.panel {
                        SectionList(session: p, serverID: server.id)
                    } else {
                        SectionListPlaceholder()
                    }
                    ExtraRow(title: L("events.title"), icon: "list.bullet.rectangle", selected: ui.route == .events(server.id))
                        .pressable(L("events.title"), id: "nav:events", selected: ui.route == .events(server.id)) {
                            ui.route = .events(server.id)
                        }
                        .padding(.horizontal, 6)
                    SettingsSectionRow(selected: ui.route == .serverSettings(server.id))
                        .pressable(L("sidebar.serverSettings"), id: "nav:serverSettings", selected: ui.route == .serverSettings(server.id))
                    {
                        ui.route = .serverSettings(server.id)
                    }
                        .padding(.horizontal, 6)
                }
            }
        }
        .padding(.bottom, selected ? 8 : 0)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? theme.current.ink.opacity(theme.current.dark == false ? 0.04 : 0.05) : .clear)
        )
        .animation(.easeOut(duration: 0.18), value: selected)
    }

    private var axLabel: String { "\(server.displayName), \(statusText)" }

    private var statusText: String {
        switch tunnel.state {
        case .connected:
            switch tunnel.panel?.phase {
            case .ready: return L("sidebar.status.connected")
            case .needsCredentials, .needsOTP: return L("sidebar.status.needsSignIn")
            case .failed: return L("sidebar.status.panelFailed")
            default: return L("sidebar.status.signingIn")
            }
        case .reconnecting: return L("sidebar.status.reconnecting")
        case .connecting, .verifying: return L(tunnel.retryAttempt > 0 ? "sidebar.status.reconnecting" : "sidebar.status.connecting")
        case .needsTrust: return L("sidebar.status.needsTrust")
        case .failed: return L("sidebar.status.failed")
        case .idle: return L("sidebar.status.idle")
        }
    }

    private var statusColor: Color {
        switch tunnel.state {
        case .idle: return theme.current.muted.opacity(0.5)
        case .connecting, .verifying, .needsTrust, .reconnecting: return Tone.warning
        case .connected: return Tone.success
        case .failed: return Tone.danger
        }
    }
}

struct SectionList: View {
    @Environment(ThemeStore.self) var theme
    @Environment(UIState.self) var ui
    let session: PanelSession
    let serverID: UUID
    var compact = false

    var body: some View {
        let ready = session.phase == .ready
        VStack(spacing: 1) {
            ForEach(PanelSession.Tab.allCases) { t in
                SectionRow(
                    tab: t, selected: ready && session.tab == t && ui.route == .panel(serverID),
                    count: count(t), enabled: ready, compact: compact
                )
                .pressable(t.title, id: "tab:\(t.rawValue)", selected: ready && session.tab == t && ui.route == .panel(serverID)) {
                    guard ready else { return }
                    session.tab = t
                    ui.route = .panel(serverID)
                }
            }
        }
        .padding(.horizontal, compact ? 4 : 6)
    }

    private func count(_ t: PanelSession.Tab) -> String? {
        guard session.loadedData else { return nil }
        switch t {
        case .inbounds: return "\(session.inbounds.count)"
        case .clients: return "\(session.clients.count)"
        default: return nil
        }
    }
}

struct SectionListPlaceholder: View {
    var compact = false
    var body: some View {
        VStack(spacing: 1) {
            ForEach(PanelSession.Tab.allCases) { t in
                SectionRow(tab: t, selected: false, count: nil, enabled: false, compact: compact)
            }
        }
        .padding(.horizontal, compact ? 4 : 6)
    }
}

struct SectionRow: View {
    @Environment(ThemeStore.self) var theme
    let tab: PanelSession.Tab
    let selected: Bool
    let count: String?
    let enabled: Bool
    var compact = false

    var body: some View {
        if compact {
            Image(systemName: tab.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
                )
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.4)
                .help(tab.title)
        } else {
            full
        }
    }

    private var full: some View {
        HStack(spacing: 9) {
            Image(systemName: tab.icon)
                .font(Typo.navIcon)
                .frame(width: 18)
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
            Text(tab.title)
                .font(Typo.navItem(selected: selected))
                .foregroundStyle(theme.current.ink)
            Spacer(minLength: 0)
            if let count {
                Text(count)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.current.muted)
                    .monospacedDigit()
            }
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
        )
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.4)
    }
}

struct ExtraRow: View {
    @Environment(ThemeStore.self) var theme
    let title: String
    let icon: String
    let selected: Bool
    var compact = false
    var body: some View {
        if compact {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
                )
                .contentShape(Rectangle())
                .help(title)
        } else {
            HStack(spacing: 9) {
                Image(systemName: icon).font(Typo.navIcon).frame(width: 18)
                    .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                Text(title).font(Typo.navItem(selected: selected))
                    .foregroundStyle(theme.current.ink)
                Spacer(minLength: 0)
            }
            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
            )
            .contentShape(Rectangle())
        }
    }
}

struct SettingsSectionRow: View {
    @Environment(ThemeStore.self) var theme
    let selected: Bool
    var compact = false
    var body: some View {
        if compact {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
                )
                .contentShape(Rectangle())
                .help("sidebar.serverSettings")
        } else {
            full
        }
    }

    private var full: some View {
        HStack(spacing: 9) {
            Image(systemName: "slider.horizontal.3")
                .font(Typo.navIcon).frame(width: 18)
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
            Text("sidebar.serverSettings")
                .font(Typo.navItem(selected: selected))
                .foregroundStyle(theme.current.ink)
            Spacer(minLength: 0)
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
        )
        .contentShape(Rectangle())
    }
}
