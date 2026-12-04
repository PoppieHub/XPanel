import Foundation
import SwiftUI

struct OverviewView: View {
    @Environment(ThemeStore.self) var theme
    let session: PanelSession
    @State private var width: CGFloat = 0
    @State private var ui = OverviewUI()

    /// Только тревожный сигнал: когда Xray работает, состояние и так видно в карточке Xray
    /// Плитки одним рядом, на узком окне 2×2 — без одинокой плитки в последнем ряду
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("overview.title"), subtitle: subtitle) {
                if let s = session.status, !s.xrayRunning {
                    Pill(text: s.xrayState == .unknown ? L("xray.pill.noData") : L("xray.pill.stopped"), color: Tone.danger)
                }
            }
            DSScroll {
                if let s = session.status {
                    VStack(alignment: .leading, spacing: Space.gap) {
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
                        NetworkCard(session: session, status: s)
                        let xray = XrayCard(session: session, status: s, ui: ui)
                        let panel = PanelServiceCard(session: session, status: s, ui: ui)
                        if width >= 900 {
                            HStack(alignment: .top, spacing: Space.gap) {
                                xray
                                panel
                                SystemCard(status: s)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } else if width >= 600 {
                            HStack(alignment: .top, spacing: Space.gap) {
                                xray
                                panel
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            SystemCard(status: s)
                        } else {
                            xray
                            panel
                            SystemCard(status: s)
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
}

@Observable
@MainActor
final class OverviewUI {
    var versions: [String]?
    var picked = ""
    var loadingVersions = false
    var update: PanelUpdateInfo?
    /// Какую кнопку нажали: индикатор только на ней, остальные просто недоступны
    var pressed = ""
    /// Пока действие идёт, набор кнопок Xray не меняется — иначе нажатая исчезнет вместе с индикатором
    @ObservationIgnored var xrayWasRunning = false

    func press(_ name: String, _ s: ServerStatus, _ op: @escaping @MainActor () async -> Void) {
        pressed = name
        xrayWasRunning = s.xrayRunning
        Task { await op() }
    }

    func busy(_ name: String, _ key: PanelSession.BusyKey, in session: PanelSession) -> Bool { pressed == name && session.isBusy(key) }
}
