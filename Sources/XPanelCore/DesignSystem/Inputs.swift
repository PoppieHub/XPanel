import Foundation
import SwiftUI

struct DSToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { DSToggleBody(configuration: configuration) }
}

private struct DSToggleBody: View {
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var enabled
    let configuration: ToggleStyleConfiguration

    var body: some View {
        let small = controlSize == .mini || controlSize == .small
        let w: CGFloat = small ? 30 : 38, h: CGFloat = small ? 18 : 22
        HStack(spacing: 10) {
            configuration.label
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? theme.current.accent : theme.current.ink.opacity(0.14))
                Circle().fill(.white)
                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                    .padding(2)
            }
            .frame(width: w, height: h)
            .animation(.spring(duration: 0.22), value: configuration.isOn)
            .opacity(enabled ? 1 : 0.45)
            .decorativeTap { if enabled { configuration.isOn.toggle() } }
        }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

extension ToggleStyle where Self == DSToggleStyle {
    static var ds: DSToggleStyle { DSToggleStyle() }
}

struct Segmented<T: Hashable>: View {
    @EnvironmentObject var theme: ThemeStore
    @Namespace private var ns
    @State private var hovered: T?
    @Binding var selection: T
    let options: [(T, String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Text(title)
                    .font(.system(size: 12.5, weight: on ? .semibold : .medium))
                    .foregroundStyle(on ? theme.current.ink : theme.current.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 12).frame(height: 26)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(theme.current.surface)
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(theme.current.line))
                                .matchedGeometryEffect(id: "seg", in: ns)
                        } else if hovered == value {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(theme.current.ink.opacity(0.06))
                        }
                    }
                    .decorativeTap { withAnimation(.spring(duration: 0.25)) { selection = value } }
                    .onHover { inside in
                        if inside || hovered == value { hovered = inside ? value : nil }
                    }
            }
        }
        .accessibilityRepresentation {
            Picker("", selection: $selection) { ForEach(options, id: \.0) { Text(verbatim: $0.1).tag($0.0) } }
                .pickerStyle(.segmented)
        }
        .padding(2)
        .background(theme.current.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .fixedSize()
    }
}

private struct FieldChrome: ViewModifier {
    @FocusState private var focused: Bool
    let t: AppTheme
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($focused)
            .padding(.horizontal, 11).frame(minHeight: 34)
            .background(t.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .stroke(focused ? t.accent : t.line, lineWidth: focused ? 1.5 : 1)
            )
            .shadow(color: focused ? t.accent.opacity(0.18) : .clear, radius: 4)
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

extension View {
    func inputChrome(_ t: AppTheme) -> some View { modifier(FieldChrome(t: t)) }
}

/// ⌘F из меню: фокус в поле поиска открытого экрана (на экране оно одно)
@Observable
final class DSFocus {
    @MainActor static let shared = DSFocus()
    private(set) var searchTick = 0
    func requestSearch() { searchTick += 1 }
}

struct SearchField: View {
    @EnvironmentObject var theme: ThemeStore
    @Binding var text: String
    var prompt = L("common.search")
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(theme.current.muted)
            TextField("", text: $text, prompt: Text(prompt))
                .focused($focused)
                .accessibilityLabel(Text(verbatim: prompt))
                .onChange(of: DSFocus.shared.searchTick) { focused = true }
                .onExitCommand { if text.isEmpty { focused = false } else { text = "" } }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(theme.current.muted)
                }
                .buttonStyle(.plain).help("common.clear")
            }
        }
        .inputChrome(theme.current)
        .frame(minWidth: 120, maxWidth: 200)
    }
}

struct CopyField: View {
    @EnvironmentObject var theme: ThemeStore
    let text: String
    @StateObject private var copied = Box(false)

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: text)
                .font(Typo.mono).foregroundStyle(theme.current.ink)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
            Image(systemName: copied.value ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(copied.value ? theme.current.accent : theme.current.muted)
                .frame(width: 14)
        }
        .padding(.horizontal, 11).frame(height: 30)
        .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).stroke(theme.current.line))
        .contentShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .pressable(text, action: copy)
        .accessibilityHint(L("common.copy"))
        .help("common.copy")
        .animation(.easeOut(duration: 0.15), value: copied.value)
    }

    private func copy() {
        Dialog.copy(text)
        copied.value = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied.value = false }
    }
}

struct MenuSelect<T: Hashable>: View {
    @EnvironmentObject var theme: ThemeStore
    @Binding var selection: T
    let options: [(T, String)]
    @State private var hovered = false

    var body: some View {
        NativeMenuButton {
            options.map { value, title in .action(title, checked: value == selection) { selection = value } }
        } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.0 == selection }?.1 ?? "")
                    .font(.system(size: 13)).foregroundStyle(theme.current.ink).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.current.muted)
            }
            .padding(.horizontal, 11).frame(height: 34)
            .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .stroke(hovered ? theme.current.accent.opacity(0.5) : theme.current.line)
            )
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
    }
}

struct DSStepper: View {
    @EnvironmentObject var theme: ThemeStore
    @Binding var value: Int
    let range: ClosedRange<Int>
    var zeroText: String? = nil

    var body: some View {
        HStack(spacing: 0) {
            step("minus", -1).disabled(value <= range.lowerBound)
            Text(value == 0 && zeroText != nil ? zeroText! : "\(value)")
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(theme.current.ink)
                .frame(minWidth: 84)
            step("plus", 1).disabled(value >= range.upperBound)
        }
        .frame(height: 34)
        .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).stroke(theme.current.line))
        .fixedSize()
    }

    private func step(_ icon: String, _ d: Int) -> some View {
        Button {
            value = min(range.upperBound, max(range.lowerBound, value + d))
        } label: {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 32, height: 32)
        }
        .buttonStyle(.ds(.icon))
    }
}

struct JSONEditor: View {
    @EnvironmentObject var theme: ThemeStore
    @Binding var text: String
    var height: CGFloat = 180

    private var valid: Bool {
        guard let d = text.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: d)) is [String: Any]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextEditor(text: $text)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.current.ink)
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .padding(8)
                .frame(height: height)
                .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .stroke(valid ? theme.current.line : Tone.danger, lineWidth: valid ? 1 : 1.5))
            if !valid {
                Label("ds.json.invalid", systemImage: "exclamationmark.circle")
                    .font(Typo.caption).foregroundStyle(Tone.danger)
            }
        }
    }
}
