import Foundation
import SwiftUI

/// «Кому»: строка на человека; существующий клиент продлевается по тарифу
struct AccessRecipients: View {
    @Environment(ThemeStore.self) private var theme
    let session: PanelSession
    let m: AccessPanelModel
    let problems: [Int: String]
    let existing: Set<String>

    var body: some View {
        Field(L("access.who"), hint: L("access.who.hint")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(m.rowIDs.enumerated()), id: \.element) { i, _ in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ComboField(
                                value: Binding(
                                    get: { i < m.people.count ? m.people[i] : "" },
                                    set: { if i < m.people.count { m.people[i] = $0 } }),
                                options: session.clients.map { c in
                                    ComboOption(
                                        value: c.email, title: c.email, detail: Self.clientDetail(c),
                                        tag: L("access.who.renewTag"))
                                },
                                prompt: i == 0 ? L("access.who.prompt") : L("access.who.promptMore"),
                                header: session.clients.isEmpty ? nil : L("access.who.existingHeader"),
                                display: { $0 },
                                parse: {
                                    let t = $0.trimmingCharacters(in: .whitespaces); return t.isEmpty ? nil : t
                                },
                                custom: {
                                    ComboOption(
                                        value: $0, title: L("access.who.newClient \($0)"),
                                        detail: L("access.who.newClientDetail"), icon: "plus")
                                },
                                initiallyOpen: i == 0 && SelfShot.comboOpen)
                            if m.people.count > 1 {
                                IconButton(systemName: "xmark", help: L("access.who.remove")) { m.removePerson(at: i) }
                            }
                        }
                        if let p = problems[i] {
                            Text(p).font(Typo.caption).foregroundStyle(Tone.danger)
                        } else if i < m.people.count, existing.contains(m.people[i].trimmingCharacters(in: .whitespaces)) {
                            Label("access.who.willRenew", systemImage: "arrow.clockwise")
                                .font(Typo.caption).foregroundStyle(theme.current.accent)
                        }
                    }
                }
                Button {
                    m.addPerson()
                } label: {
                    Label("access.who.addPerson", systemImage: "plus")
                }
                .buttonStyle(.ds(.ghost))
                .disabled(m.people.count >= 100)
            }
        }
    }

    static func clientDetail(_ c: PanelClient) -> String {
        let traffic =
            c.totalBytes > 0
            ? L("clients.traffic.usedOf \(Fmt.bytes(c.used)) \(Fmt.bytes(c.totalBytes))")
            : L("clients.traffic.unlimited \(Fmt.bytes(c.used))")
        let state = c.enable ? Fmt.expiry(c) : L("clients.state.disabled")
        return "\(state), \(traffic)"
    }
}

struct AccessResults: View {
    @Environment(ThemeStore.self) private var theme
    let session: PanelSession
    let m: AccessPanelModel
    let results: [IssuedConnection]
    var onClose: () -> Void

    var body: some View {
        let res = results
        VStack(spacing: 0) {
            if res.count > 1 {
                HStack(spacing: 8) {
                    Button {
                        Dialog.copy(exportText(res))
                        m.copied = true
                    } label: {
                        Label(m.copied ? "common.copied" : "access.copyAll", systemImage: m.copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.ds(.primary))
                    Button {
                        ConnectionExport.saveText(exportText(res), server: session.server.displayName)
                    } label: {
                        Label("access.saveFile", systemImage: "doc.text")
                    }
                    Button {
                        if let n = ConnectionExport.saveQR(res) { session.show(L("access.toast.qrSaved \(n)")) }
                    } label: {
                        Label("access.saveQR", systemImage: "qrcode")
                    }
                    Spacer()
                }
                .padding(.horizontal, Space.card).padding(.bottom, 12)
            }
            DSScroll {
                VStack(spacing: 12) {
                    ForEach(res) { c in AccessCard(session: session, item: c, sub: m.sub) }
                }
                .padding(.horizontal, Space.card).padding(.bottom, Space.card)
            }
            HStack(spacing: 10) {
                Button("access.grantMore") {
                    m.result = nil; m.copied = false; m.resetPeople()
                }
                Spacer()
                Button("common.done", action: onClose).buttonStyle(.ds(.primary)).keyboardShortcut(.defaultAction)
            }
            .padding(Space.card)
            .overlay(alignment: .top) { Rectangle().fill(theme.current.line).frame(height: 1) }
        }
    }

    private func exportText(_ res: [IssuedConnection]) -> String {
        ConnectionExport.text(res, sub: { m.sub?.url(subId: $0.subId, host: session.shareHost) })
    }
}
