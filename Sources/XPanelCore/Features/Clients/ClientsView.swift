import Foundation
import SwiftUI

@Observable
final class ClientsUI {
    var search = ""
    var selection: Set<String> = []
    var panel: Side?
    enum Side: Equatable {
        case edit(PanelClient?)
        case share(PanelClient)
        case issue
        case renew(String)
    }
    var filterInbound: Int = 0
    var width: CGFloat = 1000

}

struct ClientsView: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    @State private var ui = ClientsUI()
    @FocusState private var listFocused: Bool

    private var rows: [PanelClient] {
        let q = ui.search.trimmingCharacters(in: .whitespaces).lowercased()
        return session.clients.filter { c in
            (ui.filterInbound == 0 || c.inboundIds.contains(ui.filterInbound))
                && (q.isEmpty || c.email.lowercased().contains(q) || c.comment.lowercased().contains(q))
        }
    }

    var body: some View {
        SidePanelHost(isOpen: ui.panel != nil, width: ui.panel == .issue ? 460 : 380, onClose: { ui.panel = nil }) {
            list.onAppear {
                if let f = session.clientsFilter { ui.filterInbound = f; session.clientsFilter = nil }
            }
        } panel: {
            Group {
                switch ui.panel {
                case .edit(let c):
                    ClientEditor(session: session, client: c, onClose: { ui.panel = nil }).id(c?.email ?? "new")
                case .share(let c):
                    ShareSheet(session: session, client: c, onClose: { ui.panel = nil }).id(c.email)
                case .issue:
                    AccessPanel(session: session, onClose: { ui.panel = nil })
                case .renew(let email):
                    RenewPanel(session: session, email: email, onClose: { ui.panel = nil }).id("renew-\(email)")
                case nil:
                    EmptyView()
                }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L("clients.title"), subtitle: subtitle) {
                let _ = SelfShot.hook("newclient") { ui.panel = .edit(nil) }
                let _ = SelfShot.hook("generator") { ui.panel = .issue }
                let _ = SelfShot.hook("share") {
                    if let client = session.clients.first { ui.panel = .share(client) }
                }
                MenuSelect(
                    selection: $ui.filterInbound,
                    options: [(0, L("clients.filter.allInbounds"))] + session.inbounds.filter(\.hasClients).map { ($0.id, $0.title) }
                )
                .frame(maxWidth: 190)
                SearchField(text: $ui.search)
                IconButton(systemName: "person.badge.plus", help: L("clients.addManually")) { ui.panel = .edit(nil) }
                    .disabled(!session.inbounds.contains { $0.hasClients })
                Button {
                    ui.panel = .issue
                } label: {
                    Label("access.title", systemImage: "qrcode")
                }
                .buttonStyle(.ds(.primary))
                .keyboardShortcut("n")
                .disabled(!session.inbounds.contains { $0.hasClients })
            }

            DSScroll {
                ListCard {
                    ClientColumnsHeader(compact: ui.width < 720)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { RowDivider(inset: 44) }
                            ClientRowView(client: c, session: session, selected: ui.selection.contains(c.email), compact: ui.width < 720)
                                .pressable(
                                    c.email, id: "client:\(c.email)", selected: ui.selection.contains(c.email),
                                    open: (
                                        L("clients.open"),
                                        {
                                            ui.selection = [c.email]; ui.panel = .share(c)
                                        }
                                    )
                                ) {
                                    ui.selection = [c.email]
                                    listFocused = true
                                }
                                .rowContextMenu { menu(c) }
                        }
                        if rows.isEmpty && session.loadedData {
                            if ui.search.isEmpty {
                                EmptyState(icon: "person.2", title: L("clients.empty.title"), message: L("clients.empty.message"))
                            } else {
                                EmptyState(icon: "magnifyingglass", title: L("clients.notFound"))
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.page).padding(.bottom, Space.page)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { moveSelection(-1) }
            .onKeyPress(.downArrow) { moveSelection(1) }
            .onKeyPress(.return) {
                guard let c = client(ui.selection) else { return .ignored }
                ui.panel = .share(c)
                return .handled
            }
            .onKeyPress(.delete) {
                guard let c = client(ui.selection) else { return .ignored }
                confirmDelete(c)
                return .handled
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            ui.width = $0
        }
    }

    private var subtitle: String {
        let on = session.clients.filter { session.onlines.contains($0.email) }.count
        return session.clients.isEmpty ? L("clients.subtitle.none") : L("clients.subtitle \(session.clients.count) \(on)")
    }

    private func menu(_ c: PanelClient) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .action(L("clients.menu.renew")) { ui.panel = .renew(c.email) },
            .action(L("clients.menu.share")) { ui.panel = .share(c) },
            .action(L("common.edit")) { ui.panel = .edit(c) },
            .action(L("clients.menu.copyName")) { Dialog.copy(c.email) },
        ]
        if !c.uuid.isEmpty { entries.append(.action(L("clients.menu.copyUUID")) { Dialog.copy(c.uuid) }) }
        return entries + [
            .separator,
            .action(L("clients.resetTraffic")) {
                Dialog.confirm(
                    L("clients.resetTraffic.confirmTitle \(c.email)"), L("clients.resetTraffic.confirmMessage"),
                    action: L("clients.resetTraffic.action")
                ) {
                    Task { await session.resetTraffic(c) }
                }
            },
            .action(L("common.delete"), destructive: true) { confirmDelete(c) },
        ]
    }

    private func confirmDelete(_ c: PanelClient) {
        Dialog.confirm(L("clients.delete.confirmTitle \(c.email)"), L("clients.delete.confirmMessage"), action: L("common.delete")) {
            Task { await session.delete(c) }
        }
    }

    private func moveSelection(_ d: Int) -> KeyPress.Result {
        let list = rows
        guard !list.isEmpty else { return .ignored }
        let i = list.firstIndex { ui.selection.contains($0.email) }.map { $0 + d } ?? (d > 0 ? 0 : list.count - 1)
        ui.selection = [list[min(max(i, 0), list.count - 1)].email]
        return .handled
    }

    private func client(_ ids: Set<String>) -> PanelClient? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return session.clients.first { $0.email == id }
    }

}
