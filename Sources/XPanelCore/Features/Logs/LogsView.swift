import Foundation
import SwiftUI

final class LogsModel: ObservableObject {
    enum Kind: String, CaseIterable, Identifiable { case xray, panel; var id: String { rawValue } }
    @Published var kind: Kind = .xray
    @Published var xray: [XrayLogEntry] = []
    @Published var panel: [String] = []
    @Published var error: String?
    @Published var loading = false
    /// Xray не пишет access-лог — журнал подключений пуст не потому, что никто не подключался
    @Published var accessOff = false
    @Published var filter = ""
    @Published var width: CGFloat = 1000
}

struct LogsView: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    @StateObject private var m = LogsModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L("logs.title"), subtitle: m.kind == .xray ? L("logs.subtitle.xray") : L("logs.subtitle.panel")) {
                Segmented(selection: $m.kind, options: [(.xray, L("logs.kind.connections")), (.panel, L("logs.kind.panel"))])
                SearchField(text: $m.filter, prompt: L("logs.filter"))
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.ds(.icon))
                .disabled(m.loading).help("logs.refresh")
            }

            if let e = m.error {
                Text(e).foregroundStyle(theme.current.muted).padding(.horizontal, Space.page)
                Spacer()
            } else if m.kind == .xray, m.accessOff {
                DSScroll {
                    accessOffCard.padding(.horizontal, Space.page).padding(.bottom, Space.page)
                }
            } else if m.kind == .xray {
                DSScroll {
                    ListCard {
                        HStack(spacing: 14) {
                            Text("logs.column.time").frame(width: 150, alignment: .leading)
                            Text("logs.column.client").frame(width: 120, alignment: .leading)
                            if m.width > 820 { Text("logs.column.from").frame(width: 160, alignment: .leading) }
                            Text("logs.column.to").frame(maxWidth: .infinity, alignment: .leading)
                            if m.width > 680 { Text("logs.column.outbound").frame(width: 80, alignment: .leading) }
                        }
                        .font(Typo.caption.weight(.medium)).foregroundStyle(theme.current.muted)
                        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
                        .overlay(alignment: .bottom) { Rectangle().fill(theme.current.line).frame(height: 1) }
                        LazyVStack(spacing: 0) {
                            ForEach(filteredXray) { e in
                                HStack(spacing: 14) {
                                    Text(e.displayTime).frame(width: 150, alignment: .leading).foregroundStyle(theme.current.muted)
                                    Text(e.email).frame(width: 120, alignment: .leading).foregroundStyle(theme.current.ink)
                                    if m.width > 820 {
                                        Text(e.from).frame(width: 160, alignment: .leading).foregroundStyle(theme.current.muted)
                                    }
                                    Text(e.to).frame(maxWidth: .infinity, alignment: .leading)
                                        .foregroundStyle(e.blocked ? Tone.danger : theme.current.ink)
                                    if m.width > 680 {
                                        Text(e.outbound).frame(width: 80, alignment: .leading).foregroundStyle(theme.current.muted)
                                    }
                                }
                                .font(Typo.monoSmall)
                                .lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled)
                                .padding(.horizontal, 18).padding(.vertical, 8)
                            }
                            if filteredXray.isEmpty && !m.loading {
                                if m.filter.isEmpty {
                                    EmptyState(icon: "text.alignleft", title: L("logs.empty.title"), message: L("logs.empty.message"))
                                } else {
                                    EmptyState(icon: "magnifyingglass", title: L("logs.noMatches"))
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .padding(.horizontal, Space.page).padding(.bottom, Space.page)
                }
            } else {
                DSScroll {
                    ListCard {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(filteredPanel.enumerated()), id: \.offset) { _, l in
                                Text(l).font(Typo.monoSmall)
                                    .foregroundStyle(l.contains("ERROR") ? Tone.danger : theme.current.ink)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(18)
                    }
                    .padding(.horizontal, Space.page).padding(.bottom, Space.page)
                }
            }
        }
        .task(id: m.kind) { await load() }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            m.width = $0
        }
    }

    private var accessOffCard: some View {
        SettingsCard(
            title: L("logs.accessOff.title"),
            subtitle: L("logs.accessOff.subtitle")
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, Text("logs.accessOff.step1"))
                    let file = Text(verbatim: "./access.log").font(Typo.mono)
                    let none = Text(verbatim: "none").font(Typo.mono)
                    step(2, Text("logs.accessOff.step2 \(file) \(none)"))
                    step(3, Text("logs.accessOff.step3"))
                }
                Button("logs.accessOff.open") {
                    WebPanelController.of(session).open(.xraySettings)
                    session.tab = .web
                }
                .buttonStyle(.ds(.primary))
            }
        }
        .frame(maxWidth: 820, alignment: .leading)
    }

    private func step(_ n: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(n).").font(Typo.body).foregroundStyle(theme.current.muted)
            text.font(Typo.body).foregroundStyle(theme.current.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var filteredXray: [XrayLogEntry] {
        let q = m.filter.lowercased()
        return q.isEmpty ? m.xray : m.xray.filter { "\($0.email) \($0.from) \($0.to) \($0.outbound)".lowercased().contains(q) }
    }

    private var filteredPanel: [String] {
        let q = m.filter.lowercased()
        return q.isEmpty ? m.panel : m.panel.filter { $0.lowercased().contains(q) }
    }

    private func load() async {
        m.loading = true
        defer { m.loading = false }
        do {
            m.error = nil
            switch m.kind {
            case .xray:
                m.xray = try await session.xrayLogs()
                m.accessOff = m.xray.isEmpty ? await session.xrayAccessLogEnabled() == false : false
            case .panel: m.panel = try await session.panelLogs()
            }
        } catch {
            m.error = error.localizedDescription
        }
    }
}
