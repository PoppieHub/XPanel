import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Раздел «Сканеры»: кто проверяет сервер, рубильники защиты, источники, свои правила и ntfy
struct ScannersView: View {
    @Environment(ThemeStore.self) var theme
    let session: PanelSession
    let monitor: ScannerMonitor
    var notice: ExposedNotice?
    enum Page: String { case monitor, settings }
    @State private var page: Page = .monitor
    @State private var period: ScanPeriod = .day
    @State private var filter: ScanFilter = .all
    @State private var selected: ScanVisit?
    @State private var width: CGFloat = 1000
    /// Снимки окна: открыть первый визит РКН
    nonisolated(unsafe) static var openFirstOnAppear = false
    nonisolated(unsafe) static var openSettingsOnAppear = false

    var body: some View {
        SidePanelHost(item: selected, onClose: { selected = nil }) {
            VStack(spacing: 0) {
                notice
                PageHeader(title: L("scanners.title"), subtitle: subtitle) { actions }
                content
            }
        } panel: { v in
            ScanVisitPanel(visit: v, monitor: monitor) { selected = nil }
        }
        .onAppear {
            monitor.isOpen = true
            if Self.openFirstOnAppear { selected = monitor.lastRKN }
            page = Self.openSettingsOnAppear ? .settings : page
        }
        .onDisappear { monitor.isOpen = false }
        .onChange(of: monitor.phase) { selected = nil }
        .task { if monitor.phase == .unknown { await monitor.refresh() } }
    }

    private var subtitle: String {
        if monitor.phase == .ready, let t = monitor.lastSync { return L("scanners.subtitle.synced \(ScanText.ago(t))") }
        return L("scanners.subtitle \(session.server.displayName)")
    }

    @ViewBuilder private var actions: some View {
        if monitor.phase == .ready {
            Segmented(selection: $page, options: [(.monitor, L("scanners.page.monitor")), (.settings, L("scanners.page.settings"))])
            if monitor.busy(.check) {
                DSSpinner(size: 13).foregroundStyle(theme.current.muted).frame(width: 30, height: 30)
            } else {
                IconButton(systemName: "arrow.clockwise", help: L("scanners.refresh")) { Task { await monitor.refresh() } }
            }
            IconMenu(help: L("scanners.more")) { menu }
        }
    }

    private var menu: [MenuEntry] {
        [
            .action(L("scanners.menu.export")) { export() },
            .action(L("scanners.menu.reinstall")) { Task { await monitor.install() } },
            .separator,
            .action(L("scanners.menu.uninstall"), destructive: true) {
                Dialog.confirm(L("scanners.uninstall.title"), L("scanners.uninstall.message"), action: L("scanners.uninstall.action")) {
                    Task { await monitor.uninstall() }
                }
            },
        ]
    }

    private func export() {
        let day = ScanText.shortDay.string(from: Date())
        guard let url = FilePanels.save(name: L("scanners.export.file \(session.server.displayName) \(day)"), types: [.commaSeparatedText])
        else { return }
        do {
            try ScanExport.csv(monitor.hits).write(to: url, atomically: true, encoding: .utf8)
            session.show(L("scanners.export.done \(monitor.hits.count)"))
        } catch {
            session.show(error)
        }
    }

    @ViewBuilder private var content: some View {
        switch monitor.phase {
        case .unknown:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notInstalled:
            ScannersIntro(monitor: monitor)
        case .failed(let message):
            StateScreen(title: L("scanners.failed.title"), message: message) {
                StateIcon(systemName: "exclamationmark.triangle.fill", tone: Tone.warning)
            } actions: {
                Button("scanners.failed.retry") { Task { await monitor.refresh() } }.buttonStyle(.ds(.primary, .large)).loading(
                    monitor.busy(.check))
            }
        case .ready:
            ready
        }
    }

    private var ready: some View {
        let from = period.window(now: Date()).from
        let visits = monitor.visits.filter { $0.end >= from }
        return DSScroll {
            VStack(alignment: .leading, spacing: Space.gap) {
                notices
                if page == .monitor {
                    ScanControlStrip(monitor: monitor)
                    ScanMonitorCard(monitor: monitor, visits: visits, period: $period, selected: selected?.id) { selected = $0 }
                    ScanVisitsCard(visits: visits, filter: $filter, wide: width >= 760, selected: selected?.id) { selected = $0 }
                } else {
                    settings
                }
            }
            .padding(.horizontal, Space.page).padding(.bottom, Space.page)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
        }
    }

    @ViewBuilder private var settings: some View {
        if width >= 1000 {
            HStack(alignment: .top, spacing: Space.gap) {
                VStack(spacing: Space.gap) {
                    ScanSourcesCard(monitor: monitor)
                    ScanNtfyCard(monitor: monitor)
                }
                ScanRulesCard(monitor: monitor)
            }
        } else {
            ScanSourcesCard(monitor: monitor)
            ScanRulesCard(monitor: monitor)
            ScanNtfyCard(monitor: monitor)
        }
    }

    @ViewBuilder private var notices: some View {
        let s = monitor.status
        if monitor.outdated {
            Notice(kind: .info, icon: "arrow.up.circle.fill", title: L("scanners.notice.outdated")) {
                Button("scanners.notice.update") { Task { await monitor.install() } }.loading(monitor.busy(.install))
            }
        }
        if !s.legacy.isEmpty {
            Notice(kind: .info, title: L("scanners.notice.legacy"), message: s.legacy.joined(separator: ", "))
        }
    }
}

/// Агент не установлен: что он даст и одна кнопка
struct ScannersIntro: View {
    @Environment(ThemeStore.self) var theme
    let monitor: ScannerMonitor

    var body: some View {
        DSScroll {
            Card {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .top, spacing: 16) {
                        ZStack {
                            Circle().fill(Tone.danger.opacity(0.14))
                            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 22, weight: .semibold)).foregroundStyle(
                                Tone.danger)
                        }
                        .frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("scanners.intro.title").font(Typo.stateTitle).foregroundStyle(theme.current.ink)
                            Text("scanners.intro.lead").font(Typo.lead).foregroundStyle(theme.current.muted).fixedSize(
                                horizontal: false, vertical: true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        feature("eye", L("scanners.intro.see"), L("scanners.intro.seeHint"))
                        feature("hand.raised", L("scanners.intro.control"), L("scanners.intro.controlHint"))
                        feature("bell", L("scanners.intro.notify"), L("scanners.intro.notifyHint"))
                        feature("leaf", L("scanners.intro.light"), L("scanners.intro.lightHint"))
                    }
                    if !monitor.status.legacy.isEmpty {
                        Notice(
                            kind: .info, title: L("scanners.notice.legacy"), message: monitor.status.legacy.joined(separator: ", "))
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            install; note
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            install; note
                        }
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, Space.page).padding(.bottom, Space.page)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var install: some View {
        Button("scanners.intro.install") { Task { await monitor.install() } }.buttonStyle(.ds(.primary, .large)).loading(
            monitor.busy(.install))
    }

    private var note: some View {
        Text("scanners.intro.note").font(Typo.caption).foregroundStyle(theme.current.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func feature(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.current.accent).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.label).foregroundStyle(theme.current.ink)
                Text(text).font(Typo.caption).foregroundStyle(theme.current.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
