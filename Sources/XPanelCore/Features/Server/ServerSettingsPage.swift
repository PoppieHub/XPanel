import AppKit
import Foundation
import SwiftUI

@MainActor
@Observable
final class ServerSettingsModel {
    var server: Server
    var sshPassword: String
    var panelPassword: String
    var token: String
    var width: CGFloat = 900
    @ObservationIgnored var initialSSH: String
    @ObservationIgnored var initialPanel: String
    @ObservationIgnored var initialToken: String
    init(server: Server) {
        self.server = server
        initialSSH = Secrets.get(account: server.sshSecretAccount) ?? ""
        initialPanel = Secrets.get(account: server.panelPasswordAccount) ?? ""
        initialToken = Secrets.get(account: server.panelTokenAccount) ?? ""
        sshPassword = initialSSH
        panelPassword = initialPanel
        token = initialToken
    }

    /// Пустой хост у нового сервера — ещё не ошибка: просто «Добавить» недоступна
    func fieldError(_ f: Server.InputField) -> String? {
        if f == .host, server.host.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        return server.validationError(for: f)
    }

    /// Пароли зашифрованы: подгрузить после разблокировки хранилища
    func reloadSecrets() async {
        guard Secrets.needsUnlock else { return }
        guard await Secrets.unlock() else { return }
        initialSSH = Secrets.get(account: server.sshSecretAccount) ?? ""
        initialPanel = Secrets.get(account: server.panelPasswordAccount) ?? ""
        initialToken = Secrets.get(account: server.panelTokenAccount) ?? ""
        if sshPassword.isEmpty { sshPassword = initialSSH }
        if panelPassword.isEmpty { panelPassword = initialPanel }
        if token.isEmpty { token = initialToken }
    }
}

struct ServerSettingsPage: View {
    @Environment(ThemeStore.self) var theme
    @State private var m: ServerSettingsModel
    let original: Server
    let isNew: Bool
    var onSave: (Server) -> Void
    var onCancel: () -> Void
    var onDelete: () -> Void

    init(
        server: Server, isNew: Bool, onSave: @escaping (Server) -> Void,
        onCancel: @escaping () -> Void, onDelete: @escaping () -> Void
    ) {
        _m = State(initialValue: ServerSettingsModel(server: server))
        original = server
        self.isNew = isNew
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
    }

    private var dirty: Bool {
        isNew || m.server != original
            || m.sshPassword != m.initialSSH
            || m.panelPassword != m.initialPanel
            || m.token != m.initialToken
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .frame(maxWidth: pageWidth, alignment: .leading)
            DSScroll {
                content
                    .frame(maxWidth: pageWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            m.width = $0
        }
        .task { await m.reloadSecrets() }
    }

    private var pageWidth: CGFloat { wide ? 1240 : 820 }

    private var header: some View {
        PageHeader(
            title: isNew ? L("server.new.title") : L("server.settings.title"),
            subtitle: isNew ? L("server.new.subtitle") : original.displayName
        ) {
            if isNew || dirty {
                Button(isNew ? L("common.cancel") : L("server.settings.discard"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
            Button(isNew ? L("server.new.add") : L("common.save"), action: save)
                .buttonStyle(.ds(.primary))
                .keyboardShortcut("s")
                .disabled(m.server.validationError != nil || !dirty)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            if wide {
                HStack(alignment: .top, spacing: Space.gap) {
                    VStack(spacing: Space.gap) {
                        ServerIdentityCard(m: m)
                        ServerSSHCard(m: m)
                        ServerTunnelCard(m: m)
                    }
                    VStack(spacing: Space.gap) {
                        ServerPanelCard(m: m)
                        if !isNew { dangerCard }
                    }
                }
            } else {
                ServerIdentityCard(m: m)
                ServerSSHCard(m: m)
                ServerPanelCard(m: m)
                ServerTunnelCard(m: m)
                if !isNew { dangerCard }
            }
        }
        .padding(.horizontal, Space.page).padding(.bottom, Space.page)
    }

    private var wide: Bool { m.width > 1080 }

    private var dangerCard: some View {
        SettingsCard(title: L("server.delete.title"), subtitle: nil) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    dangerText
                    Spacer(minLength: 12)
                    Button("server.delete.action", role: .destructive, action: onDelete).buttonStyle(.ds(.danger))
                }
                VStack(alignment: .leading, spacing: 12) {
                    dangerText
                    Button("server.delete.action", role: .destructive, action: onDelete).buttonStyle(.ds(.danger))
                }
            }
        }
    }

    private var dangerText: some View {
        Text("server.delete.message")
            .font(Typo.body).foregroundStyle(theme.current.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        m.server.host = m.server.host.trimmingCharacters(in: .whitespaces)
        m.server.user = m.server.user.trimmingCharacters(in: .whitespaces)
        m.server.panelUser = m.server.panelUser.trimmingCharacters(in: .whitespaces)
        let s = m.server
        if s.authMethod == .password {
            Secrets.set(m.sshPassword, account: s.sshSecretAccount)
        } else {
            Secrets.delete(account: s.sshSecretAccount)
        }
        if s.panelAuth == .password {
            Secrets.set(m.panelPassword, account: s.panelPasswordAccount)
            Secrets.delete(account: s.panelTokenAccount)
        } else {
            Secrets.set(m.token.trimmingCharacters(in: .whitespacesAndNewlines), account: s.panelTokenAccount)
            Secrets.delete(account: s.panelPasswordAccount)
        }
        onSave(s)
    }
}
