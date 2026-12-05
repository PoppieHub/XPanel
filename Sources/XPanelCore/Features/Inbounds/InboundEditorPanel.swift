import Foundation
import SwiftUI

@MainActor
@Observable
final class InboundEditorModel {
    var draft = InboundDraft()
    var showJSON = InboundEditorModel.openJSONOnAppear
    /// Снимки окна: блок JSON раскрыт
    nonisolated(unsafe) static var openJSONOnAppear = false
    var busy = false
}

/// Настройки протокола не интерпретируются: передаются панели как есть.
struct InboundEditorPanel: View {
    @Environment(ThemeStore.self) var theme
    let session: PanelSession
    let mode: InboundsUI.Panel
    var onClose: () -> Void
    @State private var m = InboundEditorModel()

    private var editing: Inbound? { if case .edit(let ib) = mode { return ib }; return nil }
    private var usedPorts: Set<Int> { Set(session.inbounds.filter { $0.id != editing?.id }.map(\.port)) }
    private var error: String? { InboundBuilder.validate(m.draft) }

    private var portWarning: String? {
        InboundBuilder.portWarning(m.draft, others: session.inbounds.filter { $0.id != editing?.id })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidePanelHeader(
                title: editing == nil ? L("inbounds.editor.duplicateTitle") : L("inbounds.editor.editTitle"),
                subtitle: m.draft.summary, onClose: onClose)
            DSScroll {
                VStack(alignment: .leading, spacing: 20) {
                    if editing == nil {
                        Text("inbounds.editor.duplicateNote")
                            .font(Typo.caption).foregroundStyle(theme.current.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Field(L("inbounds.editor.name")) { TextField("", text: $m.draft.remark).inputChrome(theme.current) }
                    portField
                    jsonSection
                }
                .padding(Space.card)
            }
            footer
        }
        .onAppear {
            switch mode {
            case .duplicate(let ib):
                m.draft = InboundBuilder.draft(copying: ib)
            case .edit(let ib):
                m.draft = session.editDraft(for: ib)
                m.showJSON = true
            }
        }
    }

    /// Порт у копии как у основы: часто копия идёт на другую ноду. Совпадение — предупреждение, не ошибка.
    private var portField: some View {
        let warning = portWarning
        return Field(L("inbounds.editor.port"), hint: warning == nil ? L("inbounds.editor.portHint") : nil) {
            HStack(spacing: 8) {
                TextField("", value: $m.draft.port, format: .number.grouping(.never))
                    .inputChrome(theme.current).frame(maxWidth: 140)
                IconButton(systemName: "wand.and.stars", help: L("inbounds.editor.freePort")) {
                    m.draft.port = InboundBuilder.freePort(preferred: m.draft.port, used: usedPorts)
                }
            }
            if let warning { Notice(title: warning, fill: true) }
        }
    }

    private var jsonSection: some View {
        Disclosure(title: L("inbounds.editor.json.title"), subtitle: L("inbounds.editor.json.subtitle"), isOpen: $m.showJSON) {
            VStack(alignment: .leading, spacing: 16) {
                Field("settings", hint: L("inbounds.editor.json.settingsHint")) { JSONEditor(text: $m.draft.settings, height: 150) }
                Field("streamSettings") { JSONEditor(text: $m.draft.stream, height: 260) }
                Field("sniffing") { JSONEditor(text: $m.draft.sniffing, height: 110) }
            }
        }
    }

    private var footer: some View {
        SidePanelFooter {
            VStack(alignment: .leading, spacing: 10) {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").font(Typo.caption).foregroundStyle(Tone.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Spacer()
                    Button("common.cancel", action: onClose).keyboardShortcut(.cancelAction)
                    Button(editing == nil ? L("inbounds.editor.createCopy") : L("common.save"), action: save)
                        .buttonStyle(.ds(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(error != nil)
                        .loading(m.busy)
                }
            }
        }
    }

    private func save() {
        m.busy = true
        Task {
            let done = if let ib = editing { await session.updateInbound(ib, m.draft) } else { await session.duplicateInbound(m.draft) }
            m.busy = false
            if done { onClose() }
        }
    }
}
