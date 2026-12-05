import Foundation
import SwiftUI

enum ScanFilter: String, CaseIterable, Identifiable {
    case all, rkn, gov, other
    var id: String { rawValue }
    func matches(_ s: ScanSource) -> Bool {
        switch self {
        case .all: true
        case .rkn: s == .rkn
        case .gov: s == .gov
        case .other: s != .rkn && s != .gov
        }
    }
}

/// Визиты по дням, новые сверху. Строка открывает подробности справа
struct ScanVisitsCard: View {
    @Environment(ThemeStore.self) var theme
    let visits: [ScanVisit]
    @Binding var filter: ScanFilter
    let wide: Bool
    var selected: String?
    var onSelect: (ScanVisit) -> Void
    @State private var limit = 60
    @State private var query = ""

    /// Шапка одной строкой, как в «Журнале»: заголовок слева, поиск и фильтр справа; на узком окне — ниже, со сжатием
    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = visits.filter { filter.matches($0.source) && matches($0, q) }
        ListCard {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    title(list.count)
                    Spacer(minLength: 12)
                    tools
                }
                VStack(alignment: .leading, spacing: 12) {
                    title(list.count)
                    HStack(spacing: 10) {
                        filterPicker
                        search(.infinity)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    title(list.count)
                    filterPicker
                    search(.infinity)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            RowDivider(inset: 0)
            if list.isEmpty {
                Group {
                    if query.isEmpty {
                        EmptyState(icon: "checkmark.shield", title: L("scanners.visits.empty"), message: L("scanners.visits.emptyHint"))
                    } else {
                        EmptyState(icon: "magnifyingglass", title: L("scanners.visits.noMatches"))
                    }
                }
                .padding(.vertical, 24)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups(Array(list.prefix(limit))), id: \.0) { day, items in
                        Text(day).font(Typo.caption.weight(.semibold)).foregroundStyle(theme.current.muted)
                            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 4)
                        ForEach(items) { v in
                            row(v)
                            if v.id != items.last?.id { RowDivider(inset: 78) }
                        }
                    }
                }
                if list.count > limit {
                    Button(L("scanners.visits.more \(list.count - limit)")) { limit += 100 }
                        .buttonStyle(.ds(.ghost)).padding(.horizontal, 12).padding(.vertical, 8)
                }
            }
        }
        .onChange(of: filter) { limit = 60 }
        .onChange(of: query) { limit = 60 }
    }

    /// Поиск по адресу, сети, владельцу (censys, CMU_GRCHC) и порту
    private func matches(_ v: ScanVisit, _ q: String) -> Bool {
        guard !q.isEmpty else { return true }
        return v.addresses.contains { $0.contains(q) } || ScanText.network(v.network).lowercased().contains(q)
            || v.label.lowercased().contains(q) || v.ports.contains { String($0) == q }
            || ScanText.source(v.source).lowercased().contains(q)
    }

    private func title(_ n: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("scanners.visits.title").font(Typo.heading).foregroundStyle(theme.current.ink)
            Text(verbatim: "\(n)").font(Typo.body).foregroundStyle(theme.current.muted).monospacedDigit()
        }
        .fixedSize()
    }

    private var tools: some View {
        HStack(spacing: 10) {
            search(240).frame(width: 240)
            filterPicker
        }
    }

    private func search(_ width: CGFloat) -> some View {
        SearchField(text: $query, prompt: L("scanners.visits.search"), maxWidth: width)
    }

    private var filterPicker: some View {
        Segmented(
            selection: $filter,
            options: [
                (.all, L("scanners.filter.all")), (.rkn, ScanText.source(.rkn)), (.gov, ScanText.source(.gov)),
                (.other, L("scanners.filter.other")),
            ], height: 30)
    }

    private func groups(_ list: [ScanVisit]) -> [(String, [ScanVisit])] {
        var out: [(String, [ScanVisit])] = []
        for v in list {
            let key = ScanText.day(v.start)
            if out.last?.0 == key { out[out.count - 1].1.append(v) } else { out.append((key, [v])) }
        }
        return out
    }

    private func row(_ v: ScanVisit) -> some View {
        let t = theme.current
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(ScanText.color(v.source, t)).frame(width: 4, height: 30)
            Text(ScanText.time.string(from: v.start)).font(Typo.monoSmall).foregroundStyle(t.muted).frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ScanText.source(v.source)).font(Typo.label).foregroundStyle(t.ink).lineLimit(1).layoutPriority(1)
                    if !v.label.isEmpty { Text(v.label).font(Typo.caption).foregroundStyle(t.muted).lineLimit(1) }
                }
                Text(ScanText.place(v)).font(Typo.monoSmall).foregroundStyle(t.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if wide, !v.ports.isEmpty {
                Text(ScanText.ports(v.ports, limit: 3)).font(Typo.monoSmall).foregroundStyle(t.muted).lineLimit(1)
                    .frame(maxWidth: 170, alignment: .trailing)
            }
            Pill(text: ScanText.action(v.outcome), color: ScanText.actionColor(v.outcome, t))
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(t.muted)
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .background(selected == v.id ? t.accent.opacity(0.08) : .clear)
        .contentShape(Rectangle())
        .pressable(ScanText.source(v.source) + " " + ScanText.time.string(from: v.start), id: "visit:\(v.id)", selected: selected == v.id) {
            onSelect(v)
        }
    }
}
