import Foundation
import SwiftUI

final class InboundEditorModel: ObservableObject {
    @Published var draft = InboundDraft()
    @Published var showJSON = false
    @Published var busy = false
}

/// Настройки протокола не интерпретируются: передаются панели как есть.
struct InboundEditorPanel: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    let mode: InboundsUI.Panel
    var onClose: () -> Void
    @StateObject private var m = InboundEditorModel()

    private var editing: Inbound? { if case .edit(let ib) = mode { return ib }; return nil }
    private var usedPorts: Set<Int> { Set(session.inbounds.filter { $0.id != editing?.id }.map(\.port)) }
    private var error: String? { InboundBuilder.validate(m.draft, usedPorts: usedPorts) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(editing == nil ? L("inbounds.editor.duplicateTitle") : L("inbounds.editor.editTitle")).font(Typo.heading)
                        .foregroundStyle(theme.current.ink)
                    Text(m.draft.summary).font(Typo.caption).foregroundStyle(theme.current.muted)
                }
                Spacer()
                IconButton(systemName: "xmark", help: L("common.close"), action: onClose)
            }
            .padding(.horizontal, Space.card).padding(.top, 18).padding(.bottom, 8)

            DSScroll {
                VStack(alignment: .leading, spacing: 20) {
                    if editing == nil {
                        Text("inbounds.editor.duplicateNote")
                            .font(Typo.caption).foregroundStyle(theme.current.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Field(L("inbounds.editor.name")) { TextField("", text: $m.draft.remark).inputChrome(theme.current) }
                    Field(
                        L("inbounds.editor.port"),
                        hint: InboundBuilder.portWarning(m.draft, others: session.inbounds.filter { $0.id != editing?.id }) == nil
                            ? L("inbounds.editor.portHint") : nil
                    ) {
                        HStack(spacing: 8) {
                            TextField("", value: $m.draft.port, format: .number.grouping(.never))
                                .inputChrome(theme.current).frame(maxWidth: 140)
                            IconButton(systemName: "wand.and.stars", help: L("inbounds.editor.freePort")) {
                                m.draft.port = InboundBuilder.freePort(preferred: m.draft.port, used: usedPorts)
                            }
                        }
                        if let w = InboundBuilder.portWarning(m.draft, others: session.inbounds.filter { $0.id != editing?.id }) {
                            Notice(title: w, fill: true)
                        }
                    }
                    Disclosure(
                        title: L("inbounds.editor.json.title"),
                        subtitle: L("inbounds.editor.json.subtitle"),
                        isOpen: $m.showJSON
                    ) {
                        VStack(alignment: .leading, spacing: 16) {
                            Field("settings", hint: L("inbounds.editor.json.settingsHint")) {
                                JSONEditor(text: $m.draft.settings, height: 150)
                            }
                            Field("streamSettings") { JSONEditor(text: $m.draft.stream, height: 260) }
                            Field("sniffing") { JSONEditor(text: $m.draft.sniffing, height: 110) }
                        }
                    }
                }
                .padding(Space.card)
            }

            VStack(alignment: .leading, spacing: 10) {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").font(Typo.caption).foregroundStyle(Tone.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Spacer()
                    Button("common.cancel", action: onClose).keyboardShortcut(.cancelAction)
                    Button(editing == nil ? L("inbounds.editor.createCopy") : L("common.save")) {
                        m.busy = true
                        Task {
                            let done: Bool
                            if let ib = editing {
                                done = await session.updateInbound(ib, m.draft)
                            } else {
                                done = await session.duplicateInbound(m.draft)
                            }
                            m.busy = false
                            if done { onClose() }
                        }
                    }
                    .buttonStyle(.ds(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(error != nil)
                    .loading(m.busy)
                }
            }
            .padding(Space.card)
            .overlay(alignment: .top) { Rectangle().fill(theme.current.line).frame(height: 1) }
        }
        .onAppear {
            switch mode {
            case .duplicate(let ib):
                m.draft = InboundBuilder.draft(copying: ib)  // порт как у основы: часто копия идёт на другую ноду
            case .edit(let ib):
                m.draft = session.editDraft(for: ib)
                m.showJSON = true
            }
        }
    }

}
