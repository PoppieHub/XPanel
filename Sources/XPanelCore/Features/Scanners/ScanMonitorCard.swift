import Foundation
import SwiftUI

/// Монитор: когда был РКН и дорожки визитов по источникам на шкале выбранного периода
struct ScanMonitorCard: View {
    @Environment(ThemeStore.self) var theme
    let monitor: ScannerMonitor
    let visits: [ScanVisit]
    @Binding var period: ScanPeriod
    var selected: String?
    var onSelect: (ScanVisit) -> Void

    var body: some View {
        let from = period.window(now: Date()).from
        let byID = Dictionary(visits.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        Card {
            VStack(alignment: .leading, spacing: 22) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        headline
                        Spacer(minLength: 16)
                        periodPicker
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        headline
                        periodPicker
                    }
                }
                TimelineLanes(
                    lanes: lanes(from: from), ticks: ticks(from: from),
                    tooltip: { id in byID[id].map(ScanText.tip) },
                    onSelect: { id in if let v = byID[id] { onSelect(v) } },
                    selected: selected)
                summary
            }
        }
    }

    private var headline: some View { ScanRKNHeadline(monitor: monitor) }

    private var periodPicker: some View {
        Segmented(
            selection: $period,
            options: [(.day, L("scanners.period.day")), (.week, L("scanners.period.week")), (.month, L("scanners.period.month"))])
    }

    /// РКН и госорганы — всегда (пустая дорожка тоже ответ), остальные — когда были визиты
    private func lanes(from: Date) -> [TimelineLanes.Lane] {
        let len = period.length
        return ScanText.order.compactMap { s in
            let items = visits.filter { $0.source == s }
            guard s == .rkn || s == .gov || !items.isEmpty else { return nil }
            let marks = items.map { v in
                TimelineLanes.Mark(
                    start: max(0, v.start.timeIntervalSince(from) / len), end: min(1, v.end.timeIntervalSince(from) / len), id: v.id)
            }
            return TimelineLanes.Lane(
                id: s.rawValue, title: ScanText.source(s),
                value: items.isEmpty ? L("scanners.monitor.none") : L("scanners.visits.count \(items.count)"),
                color: ScanText.color(s, theme.current), marks: marks)
        }
    }

    private func ticks(from: Date) -> [String] {
        (0..<period.ticks).map { i in
            let d = from.addingTimeInterval(period.length * Double(i) / Double(period.ticks - 1))
            return period == .day ? ScanText.time.string(from: d) : ScanText.shortDay.string(from: d)
        }
    }

    /// Итог периода счётчиками: сколько визитов и с какого числа адресов
    private var summary: some View {
        HStack(spacing: 8) {
            Counter(value: visits.count, title: L("scanners.monitor.visits"))
            Counter(value: Set(visits.flatMap(\.addresses)).count, title: L("scanners.monitor.addressesTitle"))
        }
    }
}
