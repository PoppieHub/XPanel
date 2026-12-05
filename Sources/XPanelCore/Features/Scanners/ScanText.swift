import Foundation
import SwiftUI

/// Названия, цвета и форматы раздела «Сканеры»: одни и те же во вкладке, на «Обзоре» и в уведомлениях
enum ScanText {
    static func source(_ s: ScanSource) -> String {
        switch s {
        case .rkn: L("scanners.source.rkn")
        case .gov: L("scanners.source.gov")
        case .scan: L("scanners.source.scan")
        case .custom: L("scanners.source.custom")
        case .auto: L("scanners.source.auto")
        case .manual: L("scanners.source.manual")
        }
    }

    static func sourceHint(_ s: ScanSource) -> String {
        switch s {
        case .rkn: L("scanners.source.rkn.hint")
        case .gov: L("scanners.source.gov.hint")
        case .scan: L("scanners.source.scan.hint")
        case .custom: L("scanners.source.custom.hint")
        case .auto: L("scanners.source.auto.hint")
        case .manual: L("scanners.source.manual.hint")
        }
    }

    /// Красный — только у РКН: его метки видно сразу. Остальные дорожки подписаны, им хватает оттенков серого
    static func color(_ s: ScanSource, _ t: AppTheme) -> Color {
        switch s {
        case .rkn: Tone.danger
        case .gov: Tone.warning
        case .manual: t.ink.opacity(0.7)
        case .scan, .custom: t.ink.opacity(0.45)
        case .auto: t.ink.opacity(0.3)
        }
    }

    /// Порядок дорожек: от самого важного
    static let order: [ScanSource] = [.rkn, .gov, .manual, .custom, .scan, .auto]

    /// «Только что» вместо «через 0 секунд»: часы сервера и Mac расходятся на секунды
    static func ago(_ d: Date) -> String {
        Date().timeIntervalSince(d) < 60 ? L("scanners.justNow") : Fmt.relative(d)
    }

    static func action(_ a: ScanAction) -> String {
        switch a {
        case .drop: L("scanners.action.drop")
        case .web: L("scanners.action.web")
        case .pass: L("scanners.action.pass")
        }
    }

    static func actionColor(_ a: ScanAction, _ t: AppTheme) -> Color {
        switch a {
        case .drop: Tone.success
        case .web: t.accent
        case .pass: Tone.warning
        }
    }

    static func modeHint(_ m: ScanMode) -> String {
        switch m {
        case .record: L("scanners.mode.record.hint")
        case .protect: L("scanners.mode.protect.hint")
        case .strict: L("scanners.mode.strict.hint")
        }
    }

    static func modeIcon(_ m: ScanMode) -> String {
        switch m {
        case .record: "eye.fill"
        case .protect: "globe"
        case .strict: "eye.slash.fill"
        }
    }

    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    static let time = formatter("HH:mm")
    static let seconds = formatter("HH:mm:ss")
    static let dayMonth = formatter("d MMMM")
    static let shortDay = formatter("d MMM")

    static func day(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return L("scanners.today") }
        if cal.isDateInYesterday(d) { return L("scanners.yesterday") }
        return dayMonth.string(from: d)
    }

    /// «Сегодня в 14:02»
    static func when(_ d: Date) -> String { L("scanners.when \(day(d)) \(time.string(from: d))") }

    static func ports(_ p: [Int], limit: Int = 4) -> String { Fmt.list(p.map(String.init), limit: limit) }

    static func duration(_ t: TimeInterval) -> String {
        t < 60 ? L("scanners.duration.seconds \(max(1, Int(t)))") : L("scanners.duration.minutes \(Int(t / 60))")
    }

    /// Диапазон из списка «a.b.c.0-a.b.c.255» короче записать сетью /24; IPv6 и неровные диапазоны — как есть
    static func network(_ s: String) -> String {
        let parts = s.split(separator: "-")
        guard parts.count == 2, let lo = v4(parts[0]), let hi = v4(parts[1]), hi >= lo else { return s }
        let size = UInt64(hi - lo) + 1
        guard size & (size - 1) == 0, lo % UInt32(truncatingIfNeeded: size) == 0 else { return s }
        return "\(parts[0])/\(32 - size.trailingZeroBitCount)"
    }

    private static func v4(_ s: Substring) -> UInt32? {
        let o = s.split(separator: ".").compactMap { UInt32($0) }
        guard o.count == 4, o.allSatisfy({ $0 < 256 }) else { return nil }
        return o[0] << 24 | o[1] << 16 | o[2] << 8 | o[3]
    }

    /// «Сегодня в 21:41, 4 адреса в 185.224.228.0/24, порты 22, 443, заблокирован»
    static func detail(_ v: ScanVisit) -> String {
        var parts = [when(v.start), place(v)]
        let list = ports(v.ports)
        if !v.ports.isEmpty { parts.append(L("scanners.hero.ports \(list)")) }
        parts.append(action(v.outcome).lowercased())
        return parts.joined(separator: ", ")
    }

    /// Подсказка у метки на шкале: время, где и итог
    static func tip(_ v: ScanVisit) -> String {
        let t =
            Calendar.current.isDateInToday(v.start)
            ? time.string(from: v.start) : shortDay.string(from: v.start) + ", " + time.string(from: v.start)
        return [t, source(v.source), place(v), action(v.outcome).lowercased()].joined(separator: ", ")
    }

    /// Метка визита на шкале периода, начатой в from: доли шкалы, обрезанные по её краям
    static func mark(_ v: ScanVisit, from: Date, period: ScanPeriod, color: Color? = nil) -> TimelineLanes.Mark {
        TimelineLanes.Mark(
            start: max(0, v.start.timeIntervalSince(from) / period.length), end: min(1, v.end.timeIntervalSince(from) / period.length),
            id: v.id, color: color)
    }

    /// Подписи делений шкалы: время для суток, дата для недели и месяца
    static func ticks(_ period: ScanPeriod, from: Date) -> [String] {
        (0..<period.ticks).map { i in
            let d = from.addingTimeInterval(period.length * Double(i) / Double(period.ticks - 1))
            return period == .day ? time.string(from: d) : shortDay.string(from: d)
        }
    }

    /// Где был визит: адрес или «3 адреса в 185.224.228.0/22»
    static func place(_ v: ScanVisit) -> String {
        let a = v.addresses
        if a.count == 1 { return a[0] }
        return L("scanners.place \(a.count) \(network(v.network))")
    }
}

/// Значок раздела в красном круге: виджет на «Обзоре», экран установки
struct ScanIcon: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle().fill(Tone.danger.opacity(0.14))
            Image(systemName: PanelSession.Tab.scanners.icon).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(
                Tone.danger)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
