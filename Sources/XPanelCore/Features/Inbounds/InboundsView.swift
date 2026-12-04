import Foundation
import SwiftUI

struct InboundsView: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    var notice: ExposedNotice?
    @StateObject private var ui = InboundsUI()

    var body: some View {
        SidePanelHost(item: ui.panel, onClose: { ui.panel = nil }) {
            VStack(spacing: 0) {
                notice
                list
            }
            .onAppear { if Stress.rounds != nil { Stress.inbounds = ui } }
        } panel: { panel in
            InboundEditorPanel(session: session, mode: panel, onClose: { ui.panel = nil }).id(panel.id)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("inbounds.title"), subtitle: subtitle) {
                let _ = SelfShot.hook("newreality") { if let ib = session.inbounds.first { ui.panel = .duplicate(ib) } }
                Button {
                    Task { await session.refreshData(silent: false) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.ds(.icon))
                .help("common.refresh")
                Button {
                    WebPanelController.of(session).open(.newInbound)
                    session.tab = .web
                } label: {
                    Label("inbounds.new", systemImage: "plus")
                }
                .buttonStyle(.ds(.primary))
                .help("inbounds.new.help")
            }
            DSScroll {
                VStack(alignment: .leading, spacing: 12) {
                    if session.inbounds.isEmpty && session.loadedData {
                        EmptyState(
                            icon: "point.3.connected.trianglepath.dotted", title: L("inbounds.empty.title"),
                            message: L("inbounds.empty.message"))
                    }
                    ForEach(session.inbounds) { ib in
                        InboundRow(
                            inbound: ib, clients: session.clients.filter { $0.inboundIds.contains(ib.id) },
                            onlines: session.onlines, session: session,
                            onDuplicate: { ui.panel = .duplicate(ib) },
                            onEdit: { ui.panel = .edit(ib) })
                    }
                }
                .padding(.horizontal, Space.page).padding(.bottom, Space.page)
            }
        }
    }

    private var subtitle: String {
        let on = session.inbounds.filter(\.enable).count
        return session.inbounds.isEmpty ? L("inbounds.subtitle.none") : L("inbounds.subtitle.enabled \(on) \(session.inbounds.count)")
    }
}

struct InboundRow: View {
    @EnvironmentObject var theme: ThemeStore
    let inbound: Inbound
    let clients: [PanelClient]
    let onlines: Set<String>
    let session: PanelSession
    var onDuplicate: () -> Void = {}
    var onEdit: () -> Void = {}
    /// Узкая строка (открыта боковая панель): трафик — второстепенное, скрываем, а не обрезаем название
    @State private var narrow = false

    var body: some View {
        let online = clients.filter { onlines.contains($0.email) }.count
        Card(padding: 18) {
            HStack(spacing: 16) {
                ProtoBadge(proto: inbound.proto)
                VStack(alignment: .leading, spacing: 5) {
                    Text(inbound.title).font(Typo.heading).foregroundStyle(theme.current.ink).lineLimit(1)
                    Text(details).font(Typo.body).foregroundStyle(theme.current.muted).lineLimit(1)
                }
                Spacer()
                if !narrow { stats(online) }
                Toggle(
                    "",
                    isOn: Binding(
                        get: { inbound.enable },
                        set: { v in Task { await session.setInbound(inbound, enabled: v) } })
                )
                .disabled(session.isBusy("inbound:\(inbound.id)"))
                .labelsHidden()
                .accessibilityLabel(Text(verbatim: inbound.title))
                .help(inbound.enable ? L("inbounds.row.turnOff") : L("inbounds.row.turnOn"))
                IconMenu(help: L("common.actions"), entries: menu)
            }
        }
        .opacity(inbound.enable ? 1 : 0.6)
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 560
        } action: {
            narrow = $0
        }
    }

    private func menu() -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .action(L("inbounds.menu.duplicate")) { onDuplicate() },
            .action(L("inbounds.menu.editSettings")) { onEdit() },
            .separator,
            .action(L("inbounds.menu.showClients")) {
                session.clientsFilter = inbound.id
                session.tab = .clients
            },
            .action(L("inbounds.menu.copyTag")) { Dialog.copy(inbound.tag) },
        ]
        if session.isV3 {
            entries.append(
                .action(L("inbounds.menu.resetTraffic")) {
                    Dialog.confirm(
                        L("inbounds.reset.confirmTitle \(inbound.title)"), L("inbounds.reset.confirmMessage"),
                        action: L("inbounds.reset.action")
                    ) {
                        Task { await session.resetTraffic(inbound) }
                    }
                })
        }
        return entries + [
            .separator,
            .action(L("common.delete"), destructive: true) {
                Dialog.confirm(
                    L("inbounds.delete.confirmTitle \(inbound.title)"), session.inboundDeleteWarning,
                    action: L("common.delete")
                ) {
                    Task { await session.delete(inbound) }
                }
            },
        ]
    }

    private func stats(_ online: Int) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(verbatim: "↑ \(Fmt.bytes(inbound.up))   ↓ \(Fmt.bytes(inbound.down))").lineLimit(1).fixedSize()
                .font(Typo.body).monospacedDigit().foregroundStyle(theme.current.ink)
            Text(
                verbatim: inbound.hasClients
                    ? L("inbounds.row.clients \(clients.count)") + ", " + L("inbounds.row.online \(online)")
                    : (inbound.tag.isEmpty ? " " : inbound.tag)
            )
            .font(Typo.caption).foregroundStyle(theme.current.muted).lineLimit(1).fixedSize()
        }
    }

    private var details: String {
        let port = String(inbound.port)
        var parts = [L("inbounds.row.port \(port)"), inbound.network]
        if inbound.security != "none" { parts.append(inbound.security) }
        if inbound.total > 0 { let limit = Fmt.bytes(inbound.total); parts.append(L("inbounds.row.limit \(limit)")) }
        return parts.joined(separator: ", ")
    }
}

@MainActor
final class InboundsUI: ObservableObject {
    enum Panel: Equatable {
        case duplicate(Inbound)
        case edit(Inbound)
        var id: String {
            switch self {
            case .duplicate(let ib): return "dup-\(ib.id)"
            case .edit(let ib): return "edit-\(ib.id)"
            }
        }
    }
    @Published var panel: Panel?
}
