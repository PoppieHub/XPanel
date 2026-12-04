import Foundation
import SwiftUI

struct NetworkCard: View {
    @Environment(ThemeStore.self) private var theme
    let session: PanelSession
    let status: ServerStatus

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 18) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 28) {
                        Text("overview.network").font(Typo.heading).foregroundStyle(theme.current.ink)
                        speed(L("overview.upload"), status.netUp, theme.current.accent)
                        speed(L("overview.download"), status.netDown, theme.current.ink.opacity(0.55))
                        Spacer(minLength: 16)
                        totals(alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("overview.network").font(Typo.heading).foregroundStyle(theme.current.ink)
                        HStack(spacing: 20) {
                            speed(L("overview.upload"), status.netUp, theme.current.accent)
                            speed(L("overview.download"), status.netDown, theme.current.ink.opacity(0.55))
                        }
                        totals(alignment: .leading)
                    }
                }
                LineChart(primary: session.history.map(\.up), secondary: session.history.map(\.down), label: Fmt.speed)
                    .frame(height: 170)
            }
        }
    }

    private func totals(alignment: HorizontalAlignment) -> some View {
        let sent = Fmt.bytes(status.sent), received = Fmt.bytes(status.recv)
        return VStack(alignment: alignment, spacing: 2) {
            Text("overview.totalSent \(sent)")
            Text("overview.totalReceived \(received)")
        }
        .font(Typo.caption).foregroundStyle(theme.current.muted).monospacedDigit()
        .fixedSize()
    }

    private func speed(_ title: String, _ v: Double, _ c: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 3)
            Text(title).foregroundStyle(theme.current.muted)
            Text(Fmt.speed(v)).font(Typo.rounded(15)).monospacedDigit().foregroundStyle(theme.current.ink)
        }
        .font(Typo.body)
        .fixedSize()
    }
}

struct XrayCard: View {
    @Environment(ThemeStore.self) private var theme
    let session: PanelSession
    let status: ServerStatus
    let ui: OverviewUI

    var body: some View {
        let s = status
        Card(fillHeight: true) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: "Xray").font(Typo.heading).foregroundStyle(theme.current.ink)
                InfoRow(label: L("overview.version"), value: s.xrayVersion.isEmpty ? L("common.unknown") : s.xrayVersion) {
                    if ui.versions == nil {
                        InlineAction(title: L("common.change"), loading: ui.loadingVersions) { loadVersions() }
                            .disabled(session.isBusy("xray"))
                    }
                }
                InfoRow(L("xray.stateLabel"), session.xrayStateText)
                if !s.xrayError.isEmpty {
                    Text(s.xrayError).font(Typo.caption).foregroundStyle(Tone.danger).textSelection(.enabled)
                }
                if let versions = ui.versions { versionPicker(versions) }
                let running = session.isBusy("xray") ? ui.xrayWasRunning : s.xrayRunning
                WrapStack(spacing: 8) {
                    if running {
                        Button("common.restart") { ui.press("xray-restart", s) { await session.restartXray() } }
                            .loading(ui.busy("xray-restart", "xray", in: session))
                        Button("common.stop") {
                            Dialog.confirm(L("xray.stop.confirmTitle"), L("xray.stop.confirmMessage"), action: L("common.stop")) {
                                ui.press("xray-stop", s) { await session.stopXray() }
                            }
                        }
                        .loading(ui.busy("xray-stop", "xray", in: session))
                    } else {
                        Button("common.start") { ui.press("xray-start", s) { await session.startXray() } }
                            .buttonStyle(.ds(.primary))
                            .loading(ui.busy("xray-start", "xray", in: session))
                    }
                }
                .disabled(session.isBusy("xray"))
                .padding(.top, 4)
            }
        }
    }

    private func versionPicker(_ versions: [String]) -> some View {
        HStack(spacing: 8) {
            MenuSelect(
                selection: Bindable(ui).picked,
                options: versions.map { ($0, isCurrent($0) ? L("xray.version.current \($0)") : $0) }
            )
            .frame(maxWidth: 200)
            Button("xray.install") {
                let v = ui.picked
                Dialog.confirm(L("xray.install.confirmTitle \(v)"), L("xray.install.confirmMessage"), action: L("xray.install")) {
                    ui.press("xray-install", status) {
                        await session.installXray(v)
                        ui.versions = nil
                    }
                }
            }
            .disabled(ui.picked.isEmpty || isCurrent(ui.picked))
            .loading(ui.busy("xray-install", "xray", in: session))
            IconButton(systemName: "xmark", help: L("xray.version.keep")) { ui.versions = nil }
        }
    }

    private func isCurrent(_ v: String) -> Bool {
        !status.xrayVersion.isEmpty && v.trimmingCharacters(in: CharacterSet(charactersIn: "vV")) == status.xrayVersion
    }

    private func loadVersions() {
        ui.loadingVersions = true
        Task {
            defer { ui.loadingVersions = false }
            do {
                let list = try await session.xrayVersions()
                guard !list.isEmpty else { session.show(L("xray.versions.empty"), error: true); return }
                ui.picked = list.first { !isCurrent($0) } ?? list[0]
                ui.versions = list
            } catch {
                session.show(error)
            }
        }
    }
}

struct PanelServiceCard: View {
    @Environment(ThemeStore.self) private var theme
    let session: PanelSession
    let status: ServerStatus
    let ui: OverviewUI

    var body: some View {
        let s = status
        Card(fillHeight: true) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: "3x-ui").font(Typo.heading).foregroundStyle(theme.current.ink)
                InfoRow(L("overview.version"), s.panelVersion.isEmpty ? (ui.update?.current ?? L("common.unknown")) : s.panelVersion)
                if let u = ui.update {
                    InfoRow(
                        label: u.available ? L("overview.panel.newVersion") : L("overview.panel.updates"),
                        value: u.available ? u.latest : L("overview.panel.upToDate")
                    ) {
                        if u.available {
                            InlineAction(title: L("common.update"), loading: ui.busy("panel-update", "panel", in: session)) {
                                Dialog.confirm(
                                    L("overview.panel.update.confirmTitle \(u.latest)"),
                                    L("overview.panel.update.confirmMessage"), action: L("overview.panel.update.action")
                                ) {
                                    ui.press("panel-update", s) {
                                        await session.updatePanel()
                                        ui.update = await session.panelUpdateInfo()
                                    }
                                }
                            }
                            .disabled(session.isBusy("panel"))
                        }
                    }
                }
                WrapStack(spacing: 8) {
                    Button("common.restart") {
                        Dialog.confirm(
                            L("overview.panel.restart.confirmTitle"), L("overview.panel.restart.confirmMessage"),
                            action: L("common.restart")
                        ) {
                            ui.press("panel-restart", s) { await session.restartPanel() }
                        }
                    }
                    .loading(ui.busy("panel-restart", "panel", in: session))
                    if session.remote != nil {
                        Button("common.stop") {
                            Dialog.confirm(
                                L("overview.panel.stop.confirmTitle"), L("overview.panel.stop.confirmMessage"),
                                action: L("common.stop")
                            ) {
                                ui.press("panel-stop", s) { await session.stopService() }
                            }
                        }
                        .loading(ui.busy("panel-stop", "panel", in: session))
                    }
                }
                .disabled(session.isBusy("panel"))
                .padding(.top, 4)
            }
        }
        .task { if ui.update == nil { ui.update = await session.panelUpdateInfo() } }
    }
}

struct SystemCard: View {
    @Environment(ThemeStore.self) private var theme
    let status: ServerStatus

    var body: some View {
        Card(fillHeight: true) {
            VStack(alignment: .leading, spacing: 12) {
                Text("overview.system").font(Typo.heading).foregroundStyle(theme.current.ink)
                InfoRow(L("overview.load"), status.loads.prefix(3).map { String(format: "%.2f", $0) }.joined(separator: "  "))
                InfoRow(L("overview.connections"), "TCP \(status.tcp), UDP \(status.udp)")
                if !status.ipv4.isEmpty { InfoRow("IPv4", status.ipv4, mono: true) }
                if !status.ipv6.isEmpty, status.ipv6 != "N/A" { InfoRow("IPv6", status.ipv6, mono: true) }
            }
        }
    }
}
