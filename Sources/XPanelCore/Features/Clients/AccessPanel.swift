import Foundation
import SwiftUI

@MainActor
@Observable
final class AccessPanelModel {
    var tariffs: [Tariff] = []
    var selected: UUID?
    var editing: Tariff?
    var people: [String] = [""]
    /// Постоянные id строк «Кому»: по номеру строки SwiftUI отдал бы состояние удалённого поля соседнему
    var rowIDs: [UUID] = [UUID()]

    func addPerson() { people.append(""); rowIDs.append(UUID()) }
    func removePerson(at i: Int) {
        guard people.count > 1, people.indices.contains(i) else { return }
        people.remove(at: i); rowIDs.remove(at: i)
    }
    func resetPeople() { people = [""]; rowIDs = [UUID()] }
    var busy = false
    var result: [IssuedConnection]?
    var sub: SubscriptionSettings?
    var copied = false
}

struct AccessPanel: View {
    @Environment(ThemeStore.self) var theme
    let session: PanelSession
    var onClose: () -> Void
    @State private var m = AccessPanelModel()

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
            SidePanelHeader(
                title: m.result == nil ? L("access.title") : L("access.done.title"),
                subtitle: m.result == nil ? L("access.subtitle") : L("access.done.subtitle"), onClose: onClose)
            if let res = m.result {
                AccessResults(session: session, m: m, results: res, onClose: onClose)
            } else {
                form
            }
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
                        AccessRecipients(session: session, m: m, problems: problems, existing: existing)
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

}
