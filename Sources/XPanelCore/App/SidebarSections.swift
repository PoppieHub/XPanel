import Foundation
import SwiftUI

struct SectionList: View {
    @Environment(ThemeStore.self) var theme
    @Environment(UIState.self) var ui
    let session: PanelSession
    let serverID: UUID
    var compact = false

    var body: some View {
        let ready = session.phase == .ready
        VStack(spacing: 1) {
            ForEach(PanelSession.Tab.allCases) { t in
                SectionRow(
                    tab: t, selected: ready && session.tab == t && ui.route == .panel(serverID),
                    count: count(t), enabled: ready, compact: compact,
                    alert: t == .scanners ? session.scanners.unseenRKN : 0
                )
                .pressable(t.title, id: "tab:\(t.rawValue)", selected: ready && session.tab == t && ui.route == .panel(serverID)) {
                    guard ready else { return }
                    session.tab = t
                    ui.route = .panel(serverID)
                }
            }
        }
        .padding(.horizontal, compact ? 4 : 6)
    }

    private func count(_ t: PanelSession.Tab) -> String? {
        guard session.loadedData else { return nil }
        switch t {
        case .inbounds: return "\(session.inbounds.count)"
        case .clients: return "\(session.clients.count)"
        default: return nil
        }
    }
}

struct SectionListPlaceholder: View {
    var compact = false
    var body: some View {
        VStack(spacing: 1) {
            ForEach(PanelSession.Tab.allCases) { t in
                SectionRow(tab: t, selected: false, count: nil, enabled: false, compact: compact)
            }
        }
        .padding(.horizontal, compact ? 4 : 6)
    }
}

struct SectionRow: View {
    @Environment(ThemeStore.self) var theme
    let tab: PanelSession.Tab
    let selected: Bool
    let count: String?
    let enabled: Bool
    var compact = false
    /// Непросмотренные визиты РКН: красный счётчик вместо обычного числа
    var alert = 0

    var body: some View {
        if compact {
            Image(systemName: tab.icon)
                .iconBadge(alert > 0, color: Tone.danger)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
                )
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.4)
                .help(tab.title)
        } else {
            full
        }
    }

    private var full: some View {
        HStack(spacing: 9) {
            Image(systemName: tab.icon)
                .font(Typo.navIcon)
                .frame(width: 18)
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
            Text(tab.title)
                .font(Typo.navItem(selected: selected))
                .foregroundStyle(theme.current.ink)
            Spacer(minLength: 0)
            if alert > 0 {
                Badge(kind: .count(alert), color: Tone.danger).accessibilityLabel(Text("scanners.sidebar.newVisit"))
            } else if let count {
                Text(count)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.current.muted)
                    .monospacedDigit()
            }
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
        )
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.4)
    }
}

struct ExtraRow: View {
    @Environment(ThemeStore.self) var theme
    let title: String
    let icon: String
    let selected: Bool
    var compact = false
    var body: some View {
        if compact {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
                )
                .contentShape(Rectangle())
                .help(title)
        } else {
            HStack(spacing: 9) {
                Image(systemName: icon).font(Typo.navIcon).frame(width: 18)
                    .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                Text(title).font(Typo.navItem(selected: selected))
                    .foregroundStyle(theme.current.ink)
                Spacer(minLength: 0)
            }
            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
            )
            .contentShape(Rectangle())
        }
    }
}

struct SettingsSectionRow: View {
    @Environment(ThemeStore.self) var theme
    let selected: Bool
    var compact = false
    var body: some View {
        if compact {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
                )
                .contentShape(Rectangle())
                .help("sidebar.serverSettings")
        } else {
            full
        }
    }

    private var full: some View {
        HStack(spacing: 9) {
            Image(systemName: "slider.horizontal.3")
                .font(Typo.navIcon).frame(width: 18)
                .foregroundStyle(selected ? theme.current.accent : theme.current.muted)
            Text("sidebar.serverSettings")
                .font(Typo.navItem(selected: selected))
                .foregroundStyle(theme.current.ink)
            Spacer(minLength: 0)
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? theme.current.accent.opacity(0.16) : .clear)
        )
        .contentShape(Rectangle())
    }
}
