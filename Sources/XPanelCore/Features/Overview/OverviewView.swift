import Foundation
import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    @State private var width: CGFloat = 0
    @State private var ui = OverviewUI()

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("overview.title"), subtitle: subtitle) {
                // Только тревожный сигнал: когда Xray работает, состояние и так видно в карточке Xray
                if let s = session.status, !s.xrayRunning {
                    Pill(text: s.xrayState.isEmpty ? L("xray.pill.noData") : L("xray.pill.stopped"), color: Tone.danger)
                }
            }
            DSScroll {
                if let s = session.status {
                    VStack(alignment: .leading, spacing: Space.gap) {
                        // Плитки одним рядом, на узком окне 2×2 — без одинокой плитки в последнем ряду
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: Space.gap), count: tileColumns(s)), spacing: Space.gap
                        ) {
                            Card {
                                Ring(title: "CPU", value: s.cpu / 100, caption: s.cpuCores > 0 ? L("overview.cpu.cores \(s.cpuCores)") : "")
                            }
                            Card {
                                Ring(
                                    title: L("overview.memory"), value: ratio(s.memCur, s.memTotal),
                                    caption: Fmt.pair(s.memCur, s.memTotal))
                            }
                            Card {
                                Ring(
                                    title: L("overview.disk"), value: ratio(s.diskCur, s.diskTotal),
                                    caption: Fmt.pair(s.diskCur, s.diskTotal))
                            }
                            if s.swapTotal > 0 {
                                Card {
                                    Ring(
                                        title: "Swap", value: ratio(s.swapCur, s.swapTotal),
                                        caption: Fmt.pair(s.swapCur, s.swapTotal))
                                }
                            }
                        }
                        network(s)
                        if width >= 900 {
                            HStack(alignment: .top, spacing: Space.gap) {
                                xray(s); panel(s); system(s)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } else if width >= 600 {
                            HStack(alignment: .top, spacing: Space.gap) {
                                xray(s); panel(s)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            system(s)
                        } else {
                            xray(s)
                            panel(s)
                            system(s)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        width = $0
                    }
                    .padding(.horizontal, Space.page).padding(.bottom, Space.page)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                }
            }
        }
    }

    private var subtitle: String {
        guard let s = session.status else { return session.server.displayName }
        let uptime = Fmt.uptime(s.uptime)
        return L("overview.subtitle \(session.server.displayName) \(uptime)")
    }

    private func tileColumns(_ s: ServerStatus) -> Int {
        let n = s.swapTotal > 0 ? 4 : 3
        let w = width
        if w == 0 || w >= CGFloat(n) * 175 { return n }
        return n == 4 && w >= 320 ? 2 : 1
    }

    private func ratio(_ a: Double, _ b: Double) -> Double { b > 0 ? a / b : 0 }

    private func network(_ s: ServerStatus) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 18) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 28) {
                        Text("overview.network").font(Typo.heading).foregroundStyle(theme.current.ink)
                        speed(L("overview.upload"), s.netUp, theme.current.accent)
                        speed(L("overview.download"), s.netDown, theme.current.ink.opacity(0.55))
                        Spacer(minLength: 16)
                        totals(s, alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("overview.network").font(Typo.heading).foregroundStyle(theme.current.ink)
                        HStack(spacing: 20) {
                            speed(L("overview.upload"), s.netUp, theme.current.accent)
                            speed(L("overview.download"), s.netDown, theme.current.ink.opacity(0.55))
                        }
                        totals(s, alignment: .leading)
                    }
                }
                LineChart(primary: session.history.map(\.up), secondary: session.history.map(\.down), label: Fmt.speed)
                    .frame(height: 170)
            }
        }
    }

    private func totals(_ s: ServerStatus, alignment: HorizontalAlignment) -> some View {
        let sent = Fmt.bytes(s.sent), received = Fmt.bytes(s.recv)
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

    private func xray(_ s: ServerStatus) -> some View {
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
                if let versions = ui.versions { versionPicker(s, versions) }
                // Пока действие идёт, набор кнопок не меняется — иначе нажатая исчезнет вместе с индикатором
                let running = session.isBusy("xray") ? ui.xrayWasRunning : s.xrayRunning
                WrapStack(spacing: 8) {
                    if running {
                        Button("common.restart") { press("xray-restart", s) { await session.restartXray() } }
                            .loading(busy("xray-restart", "xray"))
                        Button("common.stop") {
                            Dialog.confirm(L("xray.stop.confirmTitle"), L("xray.stop.confirmMessage"), action: L("common.stop")) {
                                press("xray-stop", s) { await session.stopXray() }
                            }
                        }
                        .loading(busy("xray-stop", "xray"))
                    } else {
                        Button("common.start") { press("xray-start", s) { await session.startXray() } }
                            .buttonStyle(.ds(.primary))
                            .loading(busy("xray-start", "xray"))
                    }
                }
                .disabled(session.isBusy("xray"))
                .padding(.top, 4)
            }
        }
    }

    private func versionPicker(_ s: ServerStatus, _ versions: [String]) -> some View {
        HStack(spacing: 8) {
            MenuSelect(
                selection: Binding(get: { ui.picked }, set: { ui.picked = $0 }),
                options: versions.map { ($0, isCurrent($0, s) ? L("xray.version.current \($0)") : $0) }
            )
            .frame(maxWidth: 200)
            Button("xray.install") {
                let v = ui.picked
                Dialog.confirm(L("xray.install.confirmTitle \(v)"), L("xray.install.confirmMessage"), action: L("xray.install")) {
                    press("xray-install", s) {
                        await session.installXray(v)
                        ui.versions = nil
                    }
                }
            }
            .disabled(ui.picked.isEmpty || isCurrent(ui.picked, s))
            .loading(busy("xray-install", "xray"))
            IconButton(systemName: "xmark", help: L("xray.version.keep")) { ui.versions = nil }
        }
    }

    private func press(_ name: String, _ s: ServerStatus, _ op: @escaping () async -> Void) {
        ui.pressed = name
        ui.xrayWasRunning = s.xrayRunning
        Task { await op() }
    }

    private func busy(_ name: String, _ key: String) -> Bool { ui.pressed == name && session.isBusy(key) }

    private func isCurrent(_ v: String, _ s: ServerStatus) -> Bool {
        !s.xrayVersion.isEmpty && v.trimmingCharacters(in: CharacterSet(charactersIn: "vV")) == s.xrayVersion
    }

    private func loadVersions() {
        ui.loadingVersions = true
        Task {
            defer { ui.loadingVersions = false }
            do {
                let list = try await session.xrayVersions()
                guard !list.isEmpty else { session.show(L("xray.versions.empty"), error: true); return }
                ui.picked = list.first { !isCurrent($0, session.status ?? ServerStatus()) } ?? list[0]
                ui.versions = list
            } catch {
                session.show(error)
            }
        }
    }

    private func panel(_ s: ServerStatus) -> some View {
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
                            InlineAction(title: L("common.update"), loading: busy("panel-update", "panel")) {
                                Dialog.confirm(
                                    L("overview.panel.update.confirmTitle \(u.latest)"),
                                    L("overview.panel.update.confirmMessage"), action: L("overview.panel.update.action")
                                ) {
                                    press("panel-update", s) {
                                        await session.updatePanel(); ui.update = await session.panelUpdateInfo()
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
                            press("panel-restart", s) { await session.restartPanel() }
                        }
                    }
                    .loading(busy("panel-restart", "panel"))
                    if session.remote != nil {
                        Button("common.stop") {
                            Dialog.confirm(
                                L("overview.panel.stop.confirmTitle"),
                                L("overview.panel.stop.confirmMessage"),
                                action: L("common.stop")
                            ) {
                                press("panel-stop", s) { await session.stopService() }
                            }
                        }
                        .loading(busy("panel-stop", "panel"))
                    }
                }
                .disabled(session.isBusy("panel"))
                .padding(.top, 4)
            }
        }
        .task { if ui.update == nil { ui.update = await session.panelUpdateInfo() } }
    }

    private func system(_ s: ServerStatus) -> some View {
        Card(fillHeight: true) {
            VStack(alignment: .leading, spacing: 12) {
                Text("overview.system").font(Typo.heading).foregroundStyle(theme.current.ink)
                InfoRow(L("overview.load"), s.loads.prefix(3).map { String(format: "%.2f", $0) }.joined(separator: "  "))
                InfoRow(L("overview.connections"), "TCP \(s.tcp), UDP \(s.udp)")
                if !s.ipv4.isEmpty { InfoRow("IPv4", s.ipv4, mono: true) }
                if !s.ipv6.isEmpty, s.ipv6 != "N/A" { InfoRow("IPv6", s.ipv6, mono: true) }
            }
        }
    }
}

@Observable
final class OverviewUI {
    var versions: [String]?
    var picked = ""
    var loadingVersions = false
    var update: PanelUpdateInfo?
    /// Какую кнопку нажали: индикатор только на ней, остальные просто недоступны
    var pressed = ""
    @ObservationIgnored var xrayWasRunning = false
}
