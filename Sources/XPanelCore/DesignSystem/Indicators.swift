import Foundation
import SwiftUI

/// Счётчик: цветная точка, подпись и число. Сводки по источникам, видам, статусам
struct Counter: View {
    @Environment(ThemeStore.self) var theme
    let value: Int
    let title: String
    var color: Color? = nil

    var body: some View {
        HStack(spacing: 7) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) }
            Text(title).font(Typo.caption).foregroundStyle(theme.current.muted).lineLimit(1)
            Text(verbatim: "\(value)").font(Typo.label).foregroundStyle(value > 0 ? theme.current.ink : theme.current.muted)
                .monospacedDigit()
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(theme.current.ink.opacity(0.05), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Отметка «есть новое» на пункте навигации: точка (просто новое) или число (сколько). Обводка цветом фона —
/// поверх иконки отметка читается и в узкой боковой панели
struct Badge: View {
    enum Kind: Equatable {
        case dot
        case count(Int)
    }
    @Environment(ThemeStore.self) var theme
    let kind: Kind
    /// nil — акцент темы
    var color: Color? = nil

    var body: some View {
        let c = color ?? theme.current.accent
        switch kind {
        case .dot:
            Circle().fill(c).frame(width: 8, height: 8)
                .overlay { Circle().stroke(theme.current.sidebar, lineWidth: 1.5) }
        case .count(let n):
            Text(verbatim: n > 99 ? "99+" : "\(n)")
                .font(.system(size: 10.5, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 16)
                .background(c, in: Capsule())
                .fixedSize()
        }
    }
}

extension View {
    /// Точка-отметка в правом верхнем углу иконки
    func iconBadge(_ on: Bool, color: Color? = nil) -> some View {
        overlay(alignment: .topTrailing) { if on { Badge(kind: .dot, color: color).offset(x: 3, y: -3) } }
    }
}

/// Значок «i»: пояснение всплывает при наведении (через 0,3 с), щелчок закрепляет его открытым
struct InfoButton: View {
    @Environment(ThemeStore.self) var theme
    let text: String
    @State private var open = false
    @State private var pinned = false
    @State private var hover = false
    @State private var delay: Task<Void, Never>?

    var body: some View {
        Button {
            pinned.toggle()
            open = pinned
        } label: {
            Image(systemName: "info.circle.fill").font(.system(size: 14, weight: .regular))
                .foregroundStyle(hover || open ? theme.current.accent : theme.current.muted)
                .frame(width: 22, height: 22).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hover = inside
            delay?.cancel()
            guard !pinned else { return }
            delay = Task {
                try? await Task.sleep(for: .milliseconds(inside ? 300 : 150))
                if !Task.isCancelled { open = inside }
            }
        }
        .onChange(of: open) { if !open { pinned = false } }
        .accessibilityLabel(Text(verbatim: text))
        .dsPopover(isPresented: $open) {
            Text(text).font(Typo.body).foregroundStyle(theme.current.ink).fixedSize(horizontal: false, vertical: true)
                .padding(14).frame(width: 300, alignment: .leading)
        }
    }
}
