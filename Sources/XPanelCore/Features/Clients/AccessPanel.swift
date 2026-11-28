import Foundation
import SwiftUI

final class AccessPanelModel: ObservableObject {
    @Published var tariffs: [Tariff] = []
    @Published var selected: UUID?
    @Published var editing: Tariff?
    @Published var people: [String] = [""]
    /// Постоянные id строк «Кому»: по номеру строки SwiftUI отдал бы состояние удалённого поля соседнему
    @Published var rowIDs: [UUID] = [UUID()]

    func addPerson() { people.append(""); rowIDs.append(UUID()) }
    func removePerson(at i: Int) {
        guard people.count > 1, people.indices.contains(i) else { return }
        people.remove(at: i); rowIDs.remove(at: i)
    }
    func resetPeople() { people = [""]; rowIDs = [UUID()] }
    @Published var busy = false
    @Published var result: [IssuedConnection]?
    @Published var sub: SubscriptionSettings?
    @Published var copied = false
}

struct AccessPanel: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    var onClose: () -> Void
    @StateObject private var m = AccessPanelModel()

    private var existing: Set<String> { Set(session.clients.map(\.email)) }
    private var tariff: Tariff? { m.tariffs.first { $0.id == m.selected } }
    private var request: IssueRequest? { tariff?.request(people: m.people) }
    private var problems: [Int: String] { request?.problems() ?? [:] }
    private var count: Int { request?.names.count ?? 0 }
    private var renewCount: Int { request?.renewals(existing: existing).count ?? 0 }

    private var actionTitle: String {
        let new = count - renewCount
        if count == 0 { return L("access.action.grant") }
        if new == 0 { return renewCount > 1 ? L("access.action.renewMany \(renewCount)") : L("access.action.renew") }
        if renewCount > 0 { return L("access.action.grantAndRenew") }
        return count > 1 ? L("access.action.grantMany \(count)") : L("access.action.grant")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.result == nil ? "access.title" : "access.done.title").font(Typo.heading).foregroundStyle(theme.current.ink)
                    Text(m.result == nil ? "access.subtitle" : "access.done.subtitle")
                        .font(Typo.caption).foregroundStyle(theme.current.muted)
                }
                Spacer()
                IconButton(systemName: "xmark", help: L("common.close"), action: onClose)
            }
            .padding(.horizontal, Space.card).padding(.top, 18).padding(.bottom, 8)
            if let res = m.result { results(res) } else { form }
        }
        .onAppear {
            m.tariffs = TariffStore.tariffs(session.server.id, inbounds: session.inbounds)
            if m.selected == nil { m.selected = m.tariffs.first?.id }
        }
        .task { m.sub = await session.loadSubscription() }
    }

    private var form: some View {
        VStack(spacing: 0) {
            DSScroll {
                VStack(alignment: .leading, spacing: 24) {
                    Field(L("access.tariff")) {
                        VStack(alignment: .leading, spacing: 12) {
                            WrapStack(spacing: 8) {
                                ForEach(m.tariffs) { t in
                                    Chip(title: t.title, selected: t.id == m.selected) {
                                        m.selected = t.id; m.editing = nil
                                    }
                                }
                                Chip(title: L("tariffs.new"), icon: "plus", selected: false) {
                                    let all = session.inbounds.filter { $0.hasClients && $0.enable }.map(\.id)
                                    m.editing = Tariff(name: L("tariffs.defaultName"), inboundIds: all)
                                }
                            }
                            if let e = m.editing {
                                TariffEditor(
                                    session: session, tariff: e, isNew: !m.tariffs.contains { $0.id == e.id },
                                    onSave: saveTariff, onDelete: deleteTariff, onCancel: { m.editing = nil })
                            } else if let t = tariff {
                                TariffSummary(session: session, tariff: t) { m.editing = t }
                            }
                        }
                    }
                    if m.editing == nil {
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
                }
                .padding(Space.card)
            }
            if m.editing == nil {
                HStack(spacing: 10) {
                    Spacer()
                    Button("common.cancel", action: onClose).keyboardShortcut(.cancelAction)
                    Button(actionTitle, action: issue)
                        .buttonStyle(.ds(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(count == 0 || !problems.isEmpty || tariff == nil || tariff?.inboundIds.isEmpty == true)
                        .loading(m.busy)
                }
                .padding(Space.card)
                .overlay(alignment: .top) { Rectangle().fill(theme.current.line).frame(height: 1) }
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

    private func exportText(_ res: [IssuedConnection]) -> String {
        ConnectionExport.text(res, sub: { m.sub?.url(subId: $0.subId, host: session.shareHost) })
    }

    private func issue() {
        guard let r = request, !m.busy, count > 0, problems.isEmpty else { return }
        m.busy = true
        Task {
            let res = await session.issue(r)
            m.busy = false
            if !res.isEmpty { withAnimation(.easeOut(duration: 0.2)) { m.result = res } }
        }
    }

    private func saveTariff(_ t: Tariff) {
        if let i = m.tariffs.firstIndex(where: { $0.id == t.id }) { m.tariffs[i] = t } else { m.tariffs.append(t) }
        TariffStore.save(m.tariffs, server: session.server.id)
        m.selected = t.id
        m.editing = nil
    }

    private func deleteTariff(_ t: Tariff) {
        Dialog.confirm(L("tariffs.delete.confirmTitle \(t.title)"), L("tariffs.delete.confirmMessage"), action: L("common.delete")) {
            m.tariffs.removeAll { $0.id == t.id }
            TariffStore.save(m.tariffs, server: session.server.id)
            m.selected = m.tariffs.first?.id
            m.editing = nil
        }
    }

    private func results(_ res: [IssuedConnection]) -> some View {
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
}
