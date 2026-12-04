import Foundation
import SwiftUI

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
            case .outdated: return L("sidebar.status.panelOutdated")
            default: return L("sidebar.status.signingIn")
            }
        case .reconnecting: return L("sidebar.status.reconnecting")
        case .connecting, .verifying: return L(tunnel.retryAttempt > 0 ? "sidebar.status.reconnecting" : "sidebar.status.connecting")
        case .needsTrust: return L("sidebar.status.needsTrust")
        case .failed: return L("sidebar.status.failed")
        case .idle: return L("sidebar.status.idle")
        }
    }

    enum StatusLevel { case idle, progress, ok, problem }

    /// Зелёный — только когда открыта и панель: туннель есть, а вход не выполнен — ещё не «подключено»
    static func level(tunnel: Tunnel.State, panel: PanelSession.Phase?) -> StatusLevel {
        switch tunnel {
        case .idle: return .idle
        case .connecting, .verifying, .needsTrust, .reconnecting: return .progress
        case .failed: return .problem
        case .connected:
            switch panel {
            case .ready: return .ok
            case .failed, .outdated: return .problem
            case .signingIn, .needsCredentials, .needsOTP, nil: return .progress
            }
        }
    }

    private var statusColor: Color {
        switch Self.level(tunnel: tunnel.state, panel: tunnel.panel?.phase) {
        case .idle: return theme.current.muted.opacity(0.5)
        case .progress: return Tone.warning
        case .ok: return Tone.success
        case .problem: return Tone.danger
        }
    }
}
