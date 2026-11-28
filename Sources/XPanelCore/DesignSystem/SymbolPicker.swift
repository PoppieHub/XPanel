import Foundation
import SwiftUI

/// Пустая строка — «без значка».
struct SymbolPicker: View {
    @EnvironmentObject var theme: ThemeStore
    @Binding var selection: String
    let sections: [(title: String, symbols: [String])]
    let noneTitle: String
    let customPrompt: String
    @State private var open = false
    nonisolated(unsafe) static var openOnAppear = false
    @State private var custom = ""

    var body: some View {
        Button {
            custom = ""
            open = true
        } label: {
            HStack(spacing: 8) {
                if selection.isEmpty {
                    Text(noneTitle).font(Typo.body).foregroundStyle(theme.current.muted).lineLimit(1)
                } else {
                    Text(selection).font(.system(size: 17))
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.current.muted)
            }
            .padding(.horizontal, 11).frame(height: 34)
            .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous).stroke(open ? theme.current.accent : theme.current.line)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dsPopover(isPresented: $open) { panel }
        .onAppear { if Self.openOnAppear { open = true } }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(sections.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    Text(sections[i].title).font(Typo.caption.weight(.semibold)).foregroundStyle(theme.current.muted)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 4), count: 8), spacing: 4) {
                        ForEach(sections[i].symbols, id: \.self) { s in cell(s) }
                    }
                }
            }
            Rectangle().fill(theme.current.line).frame(height: 1)
            HStack(spacing: 8) {
                Button(noneTitle) { pick("") }.buttonStyle(.ds(.ghost))
                Spacer(minLength: 4)
                TextField("", text: $custom, prompt: Text(customPrompt))
                    .inputChrome(theme.current)
                    .frame(width: 84)
                    .onChange(of: custom) {
                        if let c = custom.first { pick(String(c)) }
                    }
            }
        }
        .padding(16)
        .frame(width: 8 * 34 + 7 * 4 + 32)
    }

    private func cell(_ s: String) -> some View {
        let on = s == selection
        return Button {
            pick(s)
        } label: {
            Text(s).font(.system(size: 20))
                .frame(width: 34, height: 34)
                .background(on ? theme.current.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? theme.current.accent : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func pick(_ s: String) {
        selection = s
        open = false
    }
}
