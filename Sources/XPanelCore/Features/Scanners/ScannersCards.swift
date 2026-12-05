import Foundation
import SwiftUI

/// Рубильники: слева монитор вкл/выкл, справа что видят сканеры; второй строкой — что это значит
struct ScanControlStrip: View {
    @Environment(ThemeStore.self) var theme
    let monitor: ScannerMonitor

    var body: some View {
        let s = monitor.status
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        watch
                        Spacer(minLength: 16)
                        if s.enabled { picker }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        watch
                        if s.enabled { picker }
                    }
                }
                Notice(
                    kind: s.enabled ? .info : .warning, icon: s.enabled ? ScanText.modeIcon(s.mode) : "eye.slash.fill",
                    title: s.enabled ? ScanText.modeHint(s.mode) : L("scanners.control.watch.off"))
            }
        }
    }

    private var watch: some View {
        let on = monitor.status.enabled
        return HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { on }, set: setEnabled)).labelsHidden().accessibilityLabel(Text("scanners.control.watch"))
                .disabled(monitor.busy(.setting(.enabled)))
            VStack(alignment: .leading, spacing: 1) {
                Text("scanners.control.watch").font(Typo.label).foregroundStyle(theme.current.ink)
                Text(on ? L("scanners.control.on") : L("scanners.control.off")).font(Typo.caption).foregroundStyle(theme.current.muted)
            }
            if monitor.busy(.setting(.enabled)) { DSSpinner(size: 11).foregroundStyle(theme.current.muted) }
        }
        .fixedSize()
    }

    private var picker: some View {
        HStack(spacing: 10) {
            if monitor.busy(.mode) { DSSpinner(size: 11).foregroundStyle(theme.current.muted) }
            Segmented(
                selection: Binding(get: { monitor.status.mode }, set: changeMode),
                options: ScanMode.allCases.map { ($0, ScannerMonitor.modeTitle($0)) })
        }
    }

    private func setEnabled(_ on: Bool) { Task { await monitor.set(.enabled, on) } }
    private func changeMode(_ m: ScanMode) { Task { await monitor.setMode(m) } }
}

/// Виджет на «Обзоре» (только когда агент установлен): РКН, счётчики за сутки, шкала суток и рубильник
struct ScannersSummaryCard: View {
    @Environment(ThemeStore.self) var theme
    let session: PanelSession
    let monitor: ScannerMonitor

    var body: some View {
        let s = monitor.status
        let window = ScanPeriod.day.window(now: Date())
        let visits = monitor.visits.filter { $0.end >= window.from }
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Tone.danger.opacity(0.14))
                        Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(
                            Tone.danger)
                    }
                    .frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("scanners.summary.title").font(Typo.cardLabel).foregroundStyle(theme.current.ink)
                        Text(s.enabled ? L("scanners.summary.mode \(ScannerMonitor.modeTitle(s.mode))") : L("scanners.summary.off"))
                            .font(Typo.caption).foregroundStyle(theme.current.muted)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(get: { s.enabled }, set: setEnabled)).labelsHidden()
                        .accessibilityLabel(Text("scanners.control.watch"))
                    Button("scanners.summary.open") { session.tab = .scanners }.buttonStyle(.ds(.ghost))
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 20) {
                        ScanRKNHeadline(monitor: monitor, compact: true)
                        Spacer(minLength: 12)
                        counters(visits)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        ScanRKNHeadline(monitor: monitor, compact: true)
                        counters(visits)
                    }
                }
                TimelineLanes(
                    lanes: [
                        .init(
                            id: "day", title: L("scanners.summary.day"), value: L("scanners.visits.count \(visits.count)"),
                            color: theme.current.muted,
                            marks: visits.map { v in
                                .init(
                                    start: max(0, v.start.timeIntervalSince(window.from) / ScanPeriod.day.length),
                                    end: min(1, v.end.timeIntervalSince(window.from) / ScanPeriod.day.length), id: v.id,
                                    color: ScanText.color(v.source, theme.current))
                            })
                    ],
                    ticks: (0..<ScanPeriod.day.ticks).map { i in
                        ScanText.time.string(
                            from: window.from.addingTimeInterval(ScanPeriod.day.length * Double(i) / Double(ScanPeriod.day.ticks - 1)))
                    },
                    labelWidth: 110,
                    tooltip: { id in visits.first { $0.id == id }.map(ScanText.tip) },
                    onSelect: { _ in session.tab = .scanners })
            }
        }
    }

    private func counters(_ visits: [ScanVisit]) -> some View {
        let rkn = visits.filter { $0.source == .rkn }.count, gov = visits.filter { $0.source == .gov }.count
        return HStack(spacing: 8) {
            Counter(value: rkn, title: ScanText.source(.rkn), color: ScanText.color(.rkn, theme.current))
            Counter(value: gov, title: ScanText.source(.gov), color: ScanText.color(.gov, theme.current))
            Counter(value: visits.count - rkn - gov, title: L("scanners.filter.other"), color: ScanText.color(.scan, theme.current))
        }
    }

    private func setEnabled(_ on: Bool) { Task { await monitor.set(.enabled, on) } }
}

/// «РКН проверял сервер 11 мин. назад» и подробности: общая для монитора и виджета на «Обзоре»
struct ScanRKNHeadline: View {
    @Environment(ThemeStore.self) var theme
    let monitor: ScannerMonitor
    /// На «Обзоре» — статус в одну строку, подробности в подсказке у «i»
    var compact = false

    var body: some View {
        let last = monitor.lastRKN
        let recent = last.map { $0.end > Date().addingTimeInterval(-900) } ?? false
        let title = last.map { L("scanners.monitor.rknWas \(ScanText.ago($0.end))") } ?? L("scanners.monitor.rknNever")
        let detail = last.map(ScanText.detail) ?? L("scanners.hero.neverHint")
        let dot = recent ? Tone.danger : (last == nil ? Tone.success : theme.current.muted.opacity(0.6))
        if compact {
            HStack(spacing: 8) {
                StatusDot(color: dot, pulsing: recent)
                Text(title).font(Typo.label).foregroundStyle(theme.current.ink).lineLimit(1)
                InfoButton(text: detail)
            }
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 4)
            .background(theme.current.ink.opacity(0.05), in: Capsule())
            .fixedSize()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    StatusDot(color: dot, pulsing: recent)
                    Text(title).font(Typo.title).foregroundStyle(theme.current.ink).lineLimit(1).minimumScaleFactor(0.6)
                }
                Text(detail).font(Typo.body).foregroundStyle(theme.current.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
