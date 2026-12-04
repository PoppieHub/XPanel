import AppKit
import Foundation
import SwiftUI

struct ComboOption<T: Hashable> {
    var value: T
    var title: String
    var detail: String? = nil
    var tag: String? = nil
    var icon: String? = nil
}

@MainActor
@Observable
final class ComboModel {
    var text = ""
    var open = false
    var highlighted = 0
    var outsideClicks = 0
    @ObservationIgnored var frame: CGRect = .zero
    @ObservationIgnored private var monitor: Any?

    /// Клик по пустому месту окна на macOS не снимает фокус с поля — ловим его сами, пока список открыт.
    func watchOutside(_ on: Bool) {
        if on, monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
                guard let self, let win = e.window, let content = win.contentView else { return e }
                let p = CGPoint(x: e.locationInWindow.x, y: content.bounds.height - e.locationInWindow.y)
                if !self.frame.contains(p) { self.outsideClicks += 1 }
                return e
            }
        } else if !on, let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }

    isolated deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
}

/// Список раскрывается в разметке под полем, чтобы его не обрезал край прокрутки.
struct ComboField<T: Hashable>: View {
    @Environment(ThemeStore.self) var theme
    @Binding var value: T
    let options: [ComboOption<T>]
    var prompt = ""
    var header: String? = nil
    var display: (T) -> String
    var parse: ((String) -> T?)? = nil
    var custom: ((T) -> ComboOption<T>)? = nil
    var maxRows = 6
    var initiallyOpen = false
    @State private var m = ComboModel()
    @FocusState private var focused: Bool
    @Environment(\.fieldLabel) private var fieldLabel

    private var showsAll: Bool {
        let q = m.text.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || q == display(value)
    }

    private var rows: [ComboOption<T>] {
        let q = m.text.trimmingCharacters(in: .whitespaces).lowercased()
        var list = showsAll ? options : options.filter { $0.title.lowercased().contains(q) }
        if !showsAll, let parse, let v = parse(m.text), !list.contains(where: { $0.value == v }) {
            let row = options.first { $0.value == v } ?? custom?(v) ?? ComboOption(value: v, title: display(v))
            list.insert(row, at: 0)
        }
        return Array(list.prefix(maxRows))
    }

    /// Список закрывается с задержкой: клик по его строке должен успеть сработать
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("", text: $m.text, prompt: Text(prompt))
                    .accessibilityLabel(ifPresent: fieldLabel)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .onSubmit(commit)
                    .onKeyPress(.downArrow) {
                        move(1); return .handled
                    }
                    .onKeyPress(.upArrow) {
                        move(-1); return .handled
                    }
                    .onKeyPress(.escape) {
                        m.open = false
                        m.text = display(value)
                        return .handled
                    }
                Image(systemName: m.open ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.current.muted)
                    .frame(width: 18, height: 30)
                    .decorativeTap {
                        if focused { m.open.toggle() } else { focused = true }
                    }
            }
            .padding(.leading, 11).padding(.trailing, 6).frame(height: 34)
            .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .stroke(focused ? theme.current.accent : theme.current.line, lineWidth: focused ? 1.5 : 1))

            if m.open, !rows.isEmpty { list }
        }
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            m.frame = $0
        }
        .animation(.easeOut(duration: 0.12), value: m.open)
        .onAppear {
            m.text = display(value); if initiallyOpen { m.open = true }
        }
        .onDisappear { m.watchOutside(false) }
        .onChange(of: m.open) { m.watchOutside(m.open) }
        .onChange(of: m.outsideClicks) { close() }
        .onChange(of: value) { if !focused { m.text = display(value) } }
        .onChange(of: m.text) { if focused, !showsAll { m.open = true; m.highlighted = 0 } }
        .onChange(of: focused) {
            if focused {
                m.open = true
                m.highlighted = rows.firstIndex { $0.value == value } ?? 0
            } else {
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    if !focused, m.open { commitTyped(); m.open = false }
                }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsAll, let header {
                Text(header).font(Typo.caption).foregroundStyle(theme.current.muted)
                    .padding(.horizontal, 11).padding(.top, 4).padding(.bottom, 4)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                HStack(spacing: 10) {
                    if let icon = row.icon {
                        Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.current.accent).frame(width: 16)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.system(size: 13)).foregroundStyle(theme.current.ink).lineLimit(1)
                        if let d = row.detail {
                            Text(d).font(Typo.caption).foregroundStyle(theme.current.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if row.value == value, !showsAll || !display(value).isEmpty {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.current.accent)
                    } else if let tag = row.tag {
                        Text(tag).font(Typo.caption).foregroundStyle(i == m.highlighted ? theme.current.accent : theme.current.muted)
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 6)
                .frame(minHeight: 30)
                .background(
                    i == m.highlighted ? theme.current.accent.opacity(0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: Radius.control - 3, style: .continuous)
                )
                .padding(.horizontal, 4)
                .pressable(display(row.value), selected: row.value == value) { choose(row.value) }
                .onHover { if $0 { m.highlighted = i } }
            }
        }
        .padding(.vertical, 4)
        .background(theme.current.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).stroke(theme.current.line))
        .transition(.opacity)
    }

    private func close() {
        guard m.open else { return }
        commitTyped()
        m.open = false
        if focused { focused = false }
    }

    private func move(_ d: Int) {
        if !m.open { m.open = true; return }
        guard !rows.isEmpty else { return }
        m.highlighted = (m.highlighted + d + rows.count) % rows.count
    }

    private func commit() {
        if m.open, rows.indices.contains(m.highlighted), !showsAll || m.highlighted != (rows.firstIndex { $0.value == value } ?? -1) {
            choose(rows[m.highlighted].value)
        } else {
            commitTyped()
            m.open = false
        }
    }

    private func commitTyped() {
        if showsAll { m.text = display(value); return }
        if let parse, let v = parse(m.text) { value = v } else if let first = rows.first { value = first.value }
        m.text = display(value)
    }

    private func choose(_ v: T) {
        value = v
        m.text = display(v)
        m.open = false
    }
}
