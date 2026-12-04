import AppKit
import Foundation
import SwiftUI

struct StatusDot: View {
    let color: Color
    var pulsing = false
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
            .overlay(Circle().stroke(color.opacity(0.35), lineWidth: pulsing ? 4 : 0))
    }
}

struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(Typo.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct ToastView: View {
    let text: String
    let isError: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Tone.danger : Tone.success)
            Text(text).font(Typo.label)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.08)))
        .padding(.bottom, 18)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct Notice<Actions: View>: View {
    enum Kind { case info, warning, danger }
    @EnvironmentObject var theme: ThemeStore
    var kind: Kind = .warning
    var icon: String? = nil
    let title: String
    var message: String? = nil
    var onClose: (() -> Void)? = nil
    var fill = false
    @ViewBuilder var actions: Actions

    private var color: Color {
        switch kind {
        case .info: return theme.current.accent
        case .warning: return Tone.warning
        case .danger: return Tone.danger
        }
    }
    private var symbol: String {
        icon ?? (kind == .info ? "info.circle.fill" : kind == .danger ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol).font(Typo.label).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.label).foregroundStyle(theme.current.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let message {
                    Text(message).font(Typo.caption).foregroundStyle(theme.current.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 4) { actions }.fixedSize()
            if let onClose { IconButton(systemName: "xmark", help: L("common.hide"), action: onClose) }
        }
        .padding(.leading, 14).padding(.trailing, onClose == nil ? 14 : 6).padding(.vertical, 7)
        .frame(maxWidth: fill ? .infinity : nil, minHeight: 44, alignment: .leading)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.inner, style: .continuous).stroke(color.opacity(0.3)))
    }
}

extension Notice where Actions == EmptyView {
    init(
        kind: Kind = .warning, icon: String? = nil, title: String, message: String? = nil, onClose: (() -> Void)? = nil,
        fill: Bool = false
    ) {
        self.init(kind: kind, icon: icon, title: title, message: message, onClose: onClose, fill: fill, actions: { EmptyView() })
    }
}

private struct DSPopover<Body: View>: ViewModifier {
    @EnvironmentObject var theme: ThemeStore
    @Binding var isPresented: Bool
    let body: () -> Body
    func body(content: Content) -> some View {
        content.popover(isPresented: $isPresented, arrowEdge: .bottom) {
            body()
                .environmentObject(theme)
                .presentationBackground(theme.current.surface)
        }
    }
}

extension View {
    func dsPopover<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(DSPopover(isPresented: isPresented, body: content))
    }
}

@MainActor
enum Dialog {
    @MainActor
    static func confirm(
        _ title: String, _ message: String, action: String, destructive: Bool = true,
        then: @escaping () -> Void
    ) {
        ConfirmCenter.shared.ask(
            title, message, action: action, destructive: destructive,
            icon: destructive ? "exclamationmark.triangle.fill" : "questionmark.circle.fill", then: then)
    }

    /// Для запросов извне, которые ждут решения человека: false — отказ или окно закрыли
    @MainActor
    static func ask(_ title: String, _ message: String, action: String) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            ConfirmCenter.shared.ask(
                title, message, action: action, destructive: true, icon: "exclamationmark.triangle.fill",
                then: { c.resume(returning: true) }, cancel: { c.resume(returning: false) })
        }
    }

    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

@MainActor
final class ConfirmCenter: ObservableObject {
    static let shared = ConfirmCenter()
    struct Request: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let action: String
        let destructive: Bool
        let icon: String
        let onConfirm: () -> Void
        var onCancel: () -> Void = {}
    }
    @Published var current: Request?

    /// Новый вопрос вытесняет прежний: тот, кто ждал ответа на прежний, получает «нет»
    func ask(
        _ title: String, _ message: String, action: String, destructive: Bool = true,
        icon: String = "exclamationmark.triangle.fill", then: @escaping () -> Void, cancel: @escaping () -> Void = {}
    ) {
        current?.onCancel()
        current = Request(
            title: title, message: message, action: action, destructive: destructive, icon: icon, onConfirm: then, onCancel: cancel)
    }

    func dismiss() {
        let r = current
        current = nil
        r?.onCancel()
    }
}

struct ConfirmOverlay: View {
    @EnvironmentObject var theme: ThemeStore
    @ObservedObject var center = ConfirmCenter.shared

    var body: some View {
        ZStack {
            if let r = center.current {
                Color.black.opacity(theme.current.dark == true ? 0.5 : 0.25)
                    .ignoresSafeArea()
                    .backdropDismiss { center.dismiss() }
                    .transition(.opacity)
                    .zIndex(1)
                VStack(alignment: .leading, spacing: 16) {
                    ZStack {
                        Circle().fill((r.destructive ? Tone.danger : theme.current.accent).opacity(0.14))
                        Image(systemName: r.icon).font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(r.destructive ? Tone.danger : theme.current.accent)
                    }
                    .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.title).font(Typo.heading).foregroundStyle(theme.current.ink)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(r.message).font(Typo.body).foregroundStyle(theme.current.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        Spacer()
                        Button("common.cancel") { center.dismiss() }
                            .buttonStyle(.ds(.secondary, .large))
                            .keyboardShortcut(.cancelAction)
                        Button(r.action) {
                            let f = r.onConfirm
                            center.current = nil
                            f()
                        }
                        .buttonStyle(.ds(r.destructive ? .danger : .primary, .large))
                        .keyboardShortcut(.defaultAction)
                    }
                    .padding(.top, 4)
                }
                .padding(26)
                .frame(width: 400)
                .background(theme.current.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(theme.current.line))
                .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
                .id(r.id)
                .zIndex(2)
            }
        }
        .animation(.spring(duration: 0.28), value: center.current?.id)
    }
}
