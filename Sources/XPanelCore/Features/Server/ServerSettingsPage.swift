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
                        identityCard; sshCard; tunnelCard
                    }
                    VStack(spacing: Space.gap) {
                        panelCard; if !isNew { dangerCard }
                    }
                }
            } else {
                identityCard
                sshCard
                panelCard
                tunnelCard
                if !isNew { dangerCard }
            }
        }
        .padding(.horizontal, Space.page).padding(.bottom, Space.page)
    }

    private var wide: Bool { m.width > 1080 }

    private let cols = [GridItem(.adaptive(minimum: 240), spacing: 16, alignment: .top)]

    private var identityCard: some View {
        SettingsCard(title: L("server.identity.title"), subtitle: L("server.identity.subtitle")) {
            HStack(alignment: .center, spacing: 16) {
                ServerBadge(server: m.server, size: 56)
                Field(L("server.name")) {
                    TextField("", text: $m.server.name, prompt: Text("server.name.placeholder")).inputChrome(theme.current)
                }
            }
            LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                Field(L("server.color")) {
                    HStack(spacing: 10) {
                        ForEach(ServerTint.palette.indices, id: \.self) { i in
                            Circle().fill(ServerTint.color(i)).frame(width: 20, height: 20)
                                .overlay(Circle().stroke(theme.current.ink.opacity(m.server.tint == i ? 0.9 : 0), lineWidth: 2).padding(-4))
                                .pressable(L("server.color") + " \(i + 1)", id: "tint:\(i)", selected: m.server.tint == i) {
                                    m.server.tint = i
                                }
                        }
                    }
                    .padding(.vertical, 6)
                }
                Field(L("server.symbol"), hint: L("server.symbol.hint")) {
                    SymbolPicker(
                        selection: $m.server.symbol,
                        sections: [(L("server.symbol.flags"), Presets.serverFlags), (L("server.symbol.icons"), Presets.serverSymbols)],
                        noneTitle: L("server.symbol.none"), customPrompt: L("server.symbol.custom"))
                }
            }
        }
    }

    /// Пустой хост у нового сервера — ещё не ошибка: просто «Добавить» недоступна
    private func err(_ f: Server.InputField) -> String? {
        if f == .host, m.server.host.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        return m.server.validationError(for: f)
    }

    private var sshCard: some View {
        SettingsCard(title: L("server.ssh.title"), subtitle: L("server.ssh.subtitle")) {
            Field(L("server.ssh.host"), hint: L("server.ssh.host.hint"), error: err(.host)) {
                TextField("", text: $m.server.host, prompt: Text("server.ssh.host.placeholder")).inputChrome(theme.current)
            }
            LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                Field(L("server.ssh.user"), error: err(.user)) {
                    TextField("", text: $m.server.user, prompt: Text("server.ssh.user.placeholder")).inputChrome(theme.current)
                }
                Field(L("server.ssh.port"), hint: L("server.ssh.port.hint"), error: err(.sshPort)) {
                    TextField("", value: $m.server.sshPort, format: .number.grouping(.never)).inputChrome(theme.current)
                }
            }
            Field(L("server.ssh.auth")) {
                Segmented(selection: $m.server.authMethod, options: Server.AuthMethod.allCases.map { ($0, $0.title) })
            }
            if m.server.authMethod == .key {
                Field(L("server.ssh.key"), hint: L("server.ssh.key.hint"), error: err(.keyPath)) {
                    HStack(spacing: 8) {
                        TextField("", text: $m.server.keyPath, prompt: Text(verbatim: "~/.ssh/id_ed25519")).inputChrome(theme.current)
                        Button("server.ssh.key.choose", action: pickKey).buttonStyle(.ds(.secondary))
                    }
                }
            } else {
                Field(L("server.ssh.password"), hint: L("server.ssh.password.hint")) {
                    SecureField("", text: $m.sshPassword).inputChrome(theme.current)
                }
            }
        }
    }

    private var panelCard: some View {
        SettingsCard(title: L("server.panel.title"), subtitle: L("server.panel.subtitle")) {
            LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                Field(L("server.panel.port"), error: err(.panelPort)) {
                    TextField("", value: $m.server.panelPort, format: .number.grouping(.never)).inputChrome(theme.current)
                }
                Field(L("server.panel.path"), hint: L("server.panel.path.hint"), error: err(.panelPath)) {
                    TextField("", text: $m.server.panelPath, prompt: Text(verbatim: "/")).inputChrome(theme.current)
                }
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("server.panel.https").font(Typo.label).foregroundStyle(theme.current.ink)
                    Text("server.panel.https.hint").font(Typo.caption).foregroundStyle(theme.current.muted)
                }
                Spacer(minLength: 12)
                Toggle("", isOn: $m.server.useHTTPS).labelsHidden().accessibilityLabel(Text("server.panel.https"))
            }
            Divider().overlay(theme.current.line)
            Field(L("server.panel.auth")) {
                Segmented(selection: $m.server.panelAuth, options: Server.PanelAuth.allCases.map { ($0, $0.title) })
            }
            if m.server.panelAuth == .password {
                LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                    Field(L("panel.login.user")) {
                        TextField("", text: $m.server.panelUser, prompt: Text(verbatim: "admin")).inputChrome(theme.current)
                    }
                    Field(L("panel.login.password"), hint: L("server.panel.password.hint")) {
                        SecureField("", text: $m.panelPassword).inputChrome(theme.current)
                    }
                }
            } else {
                Field(L("server.panel.token"), hint: L("server.panel.token.hint")) {
                    SecureField("", text: $m.token).inputChrome(theme.current)
                }
            }
        }
    }

    private var tunnelCard: some View {
        SettingsCard(title: L("server.tunnel.title"), subtitle: L("server.tunnel.subtitle")) {
            Field(L("server.tunnel.localPort"), hint: L("server.tunnel.localPort.hint"), error: err(.localPort)) {
                TextField("", value: $m.server.localPort, format: .number.grouping(.never)).inputChrome(theme.current)
                    .frame(maxWidth: 200)
            }
        }
    }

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

    private func pickKey() {
        let p = NSOpenPanel()
        p.showsHiddenFiles = true
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if p.runModal() == .OK, let url = p.url {
            m.server.keyPath = url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
    }
}
