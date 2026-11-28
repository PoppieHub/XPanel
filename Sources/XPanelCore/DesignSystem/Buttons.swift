import Foundation
import SwiftUI

struct DSButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, ghost, icon }
    enum Size { case regular, large }
    var kind: Kind = .secondary
    var size: Size = .regular

    func makeBody(configuration: Configuration) -> some View {
        DSButtonBody(configuration: configuration, kind: kind, size: size)
    }
}

private struct DSLoadingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var dsLoading: Bool {
        get { self[DSLoadingKey.self] }
        set { self[DSLoadingKey.self] = newValue }
    }
}

extension View {
    /// Действие кнопки идёт: вместо подписи индикатор, ширина та же, нажатия не проходят
    func loading(_ on: Bool) -> some View {
        environment(\.dsLoading, on).disabled(on)
    }
}

/// Индикатор загрузки цветом текста: 60 кадров/с, стоит, пока окно неактивно
struct DSSpinner: View {
    @Environment(\.controlActiveState) private var activeState
    var size: CGFloat = 13

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: activeState == .inactive)) { ctx in
            let angle = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360
            Circle()
                .trim(from: 0.08, to: 0.78)
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(angle))
        }
        .frame(width: size, height: size)
    }
}

private struct DSButtonBody: View {
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dsLoading) private var loading
    @State private var hover = false
    let configuration: ButtonStyleConfiguration
    let kind: DSButtonStyle.Kind
    let size: DSButtonStyle.Size

    var body: some View {
        let t = theme.current
        let destructive = configuration.role == .destructive
        let k: DSButtonStyle.Kind = (destructive && kind == .secondary) ? .danger : kind
        let pressed = configuration.isPressed

        configuration.label
            .font(size == .large ? .system(size: 14, weight: .semibold) : .system(size: 13, weight: .semibold))
            .lineLimit(1)
            .fixedSize()  // не сжимается: при нехватке места раскладка переносит кнопку
            .opacity(loading ? 0 : 1)
            .overlay { if loading { DSSpinner(size: size == .large ? 15 : 13) } }
            .foregroundStyle(foreground(k, t))
            .padding(.horizontal, k == .icon ? 0 : (size == .large ? 18 : 13))
            .frame(minWidth: k == .icon ? 30 : nil)
            .frame(height: k == .icon ? 30 : (size == .large ? 38 : 31))
            .background(background(k, t, pressed: pressed), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .stroke(k == .secondary ? t.line : .clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .scaleEffect(pressed ? 0.97 : 1)
            .opacity(enabled || loading ? 1 : 0.45)
            .animation(.easeOut(duration: 0.12), value: pressed)
            .animation(.easeOut(duration: 0.12), value: hover)
            .onHover { hover = $0 }
    }

    private func foreground(_ k: DSButtonStyle.Kind, _ t: AppTheme) -> Color {
        switch k {
        case .primary: return t.onAccent
        case .danger: return .white
        case .secondary: return t.ink
        case .ghost, .icon: return hover ? t.ink : t.muted
        }
    }

    private func background(_ k: DSButtonStyle.Kind, _ t: AppTheme, pressed: Bool) -> Color {
        let lift = (hover && enabled) ? 0.1 : 0
        switch k {
        case .primary: return t.accent.opacity(pressed ? 0.8 : 1 - lift * 0.8)
        case .danger: return Tone.danger.opacity(pressed ? 0.8 : 1 - lift * 0.8)
        case .secondary: return pressed ? t.ink.opacity(0.1) : (hover ? t.ink.opacity(0.06) : t.surface)
        case .ghost, .icon: return pressed ? t.ink.opacity(0.1) : (hover ? t.ink.opacity(0.07) : .clear)
        }
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static func ds(_ kind: DSButtonStyle.Kind, _ size: DSButtonStyle.Size = .regular) -> DSButtonStyle {
        DSButtonStyle(kind: kind, size: size)
    }
}

struct IconButton: View {
    let systemName: String
    let help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: 13.5, weight: .medium))
        }
        .buttonStyle(.ds(.icon))
        .help(help)
        .accessibilityLabel(Text(verbatim: help))
    }
}

struct IconMenu: View {
    @EnvironmentObject var theme: ThemeStore
    var systemName = "ellipsis"
    var vertical = false
    let help: String
    let entries: () -> [MenuEntry]
    @State private var hover = false
    var body: some View {
        NativeMenuButton(entries: entries) {
            Image(systemName: systemName).font(.system(size: 13.5, weight: .medium))
                .rotationEffect(.degrees(vertical ? 90 : 0))
                .foregroundStyle(hover ? theme.current.ink : theme.current.muted)
                .frame(width: 30, height: 30)
                .background(
                    hover ? theme.current.ink.opacity(0.07) : .clear,
                    in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .fixedSize()
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(Text(verbatim: help))
    }
}

struct InlineAction: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    var loading = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(Typo.label).foregroundStyle(theme.current.accent)
                .underline(hover)
                .opacity(loading ? 0 : 1)
                .overlay { if loading { DSSpinner(size: 11).foregroundStyle(theme.current.accent) } }
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .onHover { hover = $0 }
    }
}

struct Chip: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    var icon: String? = nil
    let selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(title).font(.system(size: 12.5, weight: selected ? .semibold : .medium)).lineLimit(1)
            }
            .fixedSize()
            .padding(.horizontal, 12).frame(height: 30)
            .foregroundStyle(selected ? theme.current.onAccent : theme.current.ink)
            .background(selected ? theme.current.accent : theme.current.canvas, in: Capsule())
            .overlay(Capsule().stroke(selected ? .clear : theme.current.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
