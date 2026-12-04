import AppKit
import Foundation
import SwiftUI

struct ServerIdentityCard: View {
    @Environment(ThemeStore.self) private var theme
    @Bindable var m: ServerSettingsModel

    var body: some View {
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

    private let cols = [GridItem(.adaptive(minimum: 240), spacing: 16, alignment: .top)]
}

struct ServerSSHCard: View {
    @Environment(ThemeStore.self) private var theme
    @Bindable var m: ServerSettingsModel

    var body: some View {
        SettingsCard(title: L("server.ssh.title"), subtitle: L("server.ssh.subtitle")) {
            Field(L("server.ssh.host"), hint: L("server.ssh.host.hint"), error: m.fieldError(.host)) {
                TextField("", text: $m.server.host, prompt: Text("server.ssh.host.placeholder")).inputChrome(theme.current)
            }
            LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                Field(L("server.ssh.user"), error: m.fieldError(.user)) {
                    TextField("", text: $m.server.user, prompt: Text("server.ssh.user.placeholder")).inputChrome(theme.current)
                }
                Field(L("server.ssh.port"), hint: L("server.ssh.port.hint"), error: m.fieldError(.sshPort)) {
                    TextField("", value: $m.server.sshPort, format: .number.grouping(.never)).inputChrome(theme.current)
                }
            }
            Field(L("server.ssh.auth")) {
                Segmented(selection: $m.server.authMethod, options: Server.AuthMethod.allCases.map { ($0, $0.title) })
            }
            if m.server.authMethod == .key {
                Field(L("server.ssh.key"), hint: L("server.ssh.key.hint"), error: m.fieldError(.keyPath)) {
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

    private let cols = [GridItem(.adaptive(minimum: 240), spacing: 16, alignment: .top)]

    private func pickKey() {
        if let url = FilePanels.chooseFile(in: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")) {
            m.server.keyPath = url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
    }
}

struct ServerPanelCard: View {
    @Environment(ThemeStore.self) private var theme
    @Bindable var m: ServerSettingsModel

    var body: some View {
        SettingsCard(title: L("server.panel.title"), subtitle: L("server.panel.subtitle")) {
            LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                Field(L("server.panel.port"), error: m.fieldError(.panelPort)) {
                    TextField("", value: $m.server.panelPort, format: .number.grouping(.never)).inputChrome(theme.current)
                }
                Field(L("server.panel.path"), hint: L("server.panel.path.hint"), error: m.fieldError(.panelPath)) {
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

    private let cols = [GridItem(.adaptive(minimum: 240), spacing: 16, alignment: .top)]
}

struct ServerTunnelCard: View {
    @Environment(ThemeStore.self) private var theme
    @Bindable var m: ServerSettingsModel

    var body: some View {
        SettingsCard(title: L("server.tunnel.title"), subtitle: L("server.tunnel.subtitle")) {
            Field(L("server.tunnel.localPort"), hint: L("server.tunnel.localPort.hint"), error: m.fieldError(.localPort)) {
                TextField("", value: $m.server.localPort, format: .number.grouping(.never)).inputChrome(theme.current)
                    .frame(maxWidth: 200)
            }
        }
    }
}
