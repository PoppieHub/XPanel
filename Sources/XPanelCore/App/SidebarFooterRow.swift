import SwiftUI

struct FooterRow: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    let icon: String
    let selected: Bool
    var compact = false
    var badge = false
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(compact ? .system(size: 14, weight: .medium) : Typo.navIcon)
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                .overlay(alignment: .topTrailing) {
                    if badge {
                        StatusDot(color: theme.current.accent)
                            .overlay { Circle().stroke(theme.current.sidebar, lineWidth: 1.5) }
                            .offset(x: 2, y: -2)
                    }
                }
                .frame(width: 18)
            if !compact {
                Text(title).font(Typo.navItem(selected: selected))
                    .foregroundStyle(theme.current.ink)
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: compact ? .infinity : nil)
        .padding(.horizontal, compact ? 0 : 10).padding(.vertical, compact ? 9 : 6)
        .help(title)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
        )
        .contentShape(Rectangle())
    }
}
