import Foundation
import SwiftUI

struct IdleView: View {
    let server: Server
    var onConnect: () -> Void
    var onEdit: () -> Void
    var body: some View {
        StateScreen(title: server.displayName, message: server.sshTarget) {
            ServerBadge(server: server, size: 72)
        } actions: {
            Button("common.settings", action: onEdit).buttonStyle(.ds(.secondary, .large))
            Button("connect.action", action: onConnect)
                .buttonStyle(.ds(.primary, .large))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct ConnectingView: View {
    let title: String
    let detail: String
    var body: some View {
        StateScreen(title: title, message: detail) {
            TunnelRings().frame(width: 220, height: 220)
        }
    }
}

struct TrustView: View {
    @Environment(ThemeStore.self) var theme
    let host: ResolvedHost
    let fingerprints: [String]
    var onTrust: () -> Void
    var onCancel: () -> Void
    var body: some View {
        StateScreen(title: L("connect.trust.title \(host.hostname)"), message: L("connect.trust.message"), width: 560) {
            StateIcon(systemName: "key.viewfinder", tone: theme.current.accent)
        } detail: {
            VStack(alignment: .leading, spacing: 12) {
                MonoBlock(text: fingerprints.joined(separator: "\n"))
                VStack(alignment: .leading, spacing: 6) {
                    Text("connect.trust.checkCommand").font(Typo.caption).foregroundStyle(theme.current.muted)
                    CopyField(text: "for f in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf $f; done")
                }
            }
        } actions: {
            Button("common.cancel", action: onCancel).buttonStyle(.ds(.secondary, .large))
            Button("connect.trust.confirm", action: onTrust)
                .buttonStyle(.ds(.primary, .large))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct FailureView: View {
    let message: String
    var onRetry: () -> Void
    var onEdit: () -> Void

    /// Сырой ответ ssh показываем, только если в нём есть что-то сверх объяснения
    /// Ошибку не распознали (заголовок как у пустого лога) или в ответе несколько строк
    private var showRaw: Bool {
        let e = SSHError.explain(message)
        return (!message.isEmpty && e.title == SSHError.explain("").title) || message.contains("\n")
    }
    var body: some View {
        let e = SSHError.explain(message)
        StateScreen(title: e.title, message: e.hint, width: 560) {
            StateIcon(systemName: "bolt.horizontal.fill", tone: Tone.danger)
        } detail: {
            if showRaw { MonoBlock(text: message) }
        } actions: {
            Button("server.settings.title", action: onEdit).buttonStyle(.ds(.secondary, .large))
            Button("common.retry", action: onRetry)
                .buttonStyle(.ds(.primary, .large))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct PanelFailure: View {
    var title = L("panel.failure.title")
    let message: String
    var icon = "exclamationmark.triangle.fill"
    var onRetry: () -> Void
    var onEdit: () -> Void
    var body: some View {
        StateScreen(title: title, message: message) {
            StateIcon(systemName: icon, tone: Tone.danger)
        } actions: {
            Button("server.settings.title", action: onEdit).buttonStyle(.ds(.secondary, .large))
            Button("common.retry", action: onRetry).buttonStyle(.ds(.primary, .large)).keyboardShortcut(.defaultAction)
        }
    }
}
