import Foundation
import SwiftUI

struct Card<Content: View>: View {
    @EnvironmentObject var theme: ThemeStore
    var padding: CGFloat = Space.card
    var fillHeight = false
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
            .background(theme.current.surface, in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).stroke(theme.current.line, lineWidth: 1))
    }
}

struct ListCard<Content: View>: View {
    @EnvironmentObject var theme: ThemeStore
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.current.surface, in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).stroke(theme.current.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
    }
}

/// Таблица в карточке: строка заголовков колонок остаётся видна при прокрутке длинного списка
struct TableCard<Header: View, Rows: View>: View {
    @EnvironmentObject var theme: ThemeStore
    @ViewBuilder var header: Header
    @ViewBuilder var rows: Rows
    private static var top: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: Space.radius, topTrailingRadius: Space.radius, style: .continuous)
    }

    var body: some View {
        ListCard {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    rows
                } header: {
                    header
                        .font(Typo.caption.weight(.medium))
                        .foregroundStyle(theme.current.muted)
                        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottom) { Rectangle().fill(theme.current.line).frame(height: 1) }
                        // Закреплённая шапка остаётся верхом карточки: те же скруглённые углы и обводка,
                        // под углами — фон страницы, чтобы строки не просвечивали
                        .background(theme.current.surface, in: Self.top)
                        .overlay(Self.top.stroke(theme.current.line, lineWidth: 1))
                        .background(theme.current.canvas)
                }
            }
        }
    }
}

struct RowDivider: View {
    @EnvironmentObject var theme: ThemeStore
    var inset: CGFloat = 18
    var body: some View { Rectangle().fill(theme.current.line).frame(height: 1).padding(.leading, inset) }
}

struct PageHeader<Actions: View>: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var actions: Actions

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Typo.title).foregroundStyle(theme.current.ink).lineLimit(1)
            if let subtitle {
                Text(subtitle).font(Typo.body).foregroundStyle(theme.current.muted).lineLimit(1)
            }
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                titleBlock.fixedSize()
                Spacer(minLength: 16)
                HStack(spacing: 10) { actions }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                titleBlock
                HStack(spacing: 10) { actions }
            }
        }
        // Раскладка в столбик уже доступной ширины — без этого родительский VStack ставит шапку по центру
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.page)
        .padding(.top, 22)
        .padding(.bottom, 22)
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.actions = EmptyView()
    }
}

struct Disclosure<Content: View>: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    var subtitle: String? = nil
    @Binding var isOpen: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .foregroundStyle(theme.current.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(Typo.label).foregroundStyle(theme.current.ink)
                        if let subtitle { Text(subtitle).font(Typo.caption).foregroundStyle(theme.current.muted) }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen { content }
        }
    }
}

struct WrapStack: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

struct SettingsCard<Content: View>: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    let subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.heading).foregroundStyle(theme.current.ink)
                if let subtitle {
                    Text(subtitle).font(Typo.caption).foregroundStyle(theme.current.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.current.surface, in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).stroke(theme.current.line, lineWidth: 1))
    }
}

struct Field<Content: View>: View {
    @EnvironmentObject var theme: ThemeStore
    let label: String
    let hint: String?
    let error: String?
    let content: Content

    init(_ label: String, hint: String? = nil, error: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.hint = hint
        self.error = error
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Typo.label).foregroundStyle(theme.current.ink).accessibilityHidden(true)
            // Группа с подписью поля: агент и VoiceOver находят «Хост», а не безымянное поле ввода
            content.accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: label))
            if let error {
                Label(error, systemImage: "exclamationmark.circle.fill").font(Typo.caption).foregroundStyle(Tone.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let hint {
                Text(hint).font(Typo.caption).foregroundStyle(theme.current.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InfoRow<Accessory: View>: View {
    @EnvironmentObject var theme: ThemeStore
    let label: String
    let value: String
    var mono = false
    var labelWidth: CGFloat = 96
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(theme.current.muted).frame(width: labelWidth, alignment: .leading)
            Text(value).font(mono ? Typo.mono : Typo.body)
                .foregroundStyle(theme.current.ink).textSelection(.enabled).monospacedDigit()
            accessory
        }
        .font(Typo.body)
        .frame(minHeight: 22)
    }
}

extension InfoRow where Accessory == EmptyView {
    init(_ label: String, _ value: String, mono: Bool = false) {
        self.init(label: label, value: value, mono: mono, accessory: { EmptyView() })
    }
}
