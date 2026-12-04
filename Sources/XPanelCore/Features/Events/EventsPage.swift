import AppKit
import Foundation
import SwiftUI

@MainActor
final class EventsUI: ObservableObject {
    @Published var problemsOnly = false
}

struct EventsPage: View {
    @EnvironmentObject var theme: ThemeStore
    @ObservedObject var log = EventLog.shared
    let server: Server
    @StateObject private var ui = EventsUI()

    private var items: [LogEvent] {
        let all = log.entries(server.id).reversed()
        return ui.problemsOnly ? all.filter { $0.level == .error || $0.level == .warning } : Array(all)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L("events.title"), subtitle: server.displayName) {
                Segmented(selection: $ui.problemsOnly, options: [(false, L("events.filter.all")), (true, L("events.filter.problems"))])
                Button {
                    export()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.ds(.icon))
                .help("events.export.help")
                Button {
                    Dialog.confirm(L("events.clear.title \(server.displayName)"), L("events.clear.message"), action: L("common.clear")) {
                        log.clear(server.id)
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.ds(.icon))
                .help("events.clear.help")
            }
            if items.isEmpty {
                EmptyState(
                    icon: ui.problemsOnly ? "checkmark.shield" : "list.bullet.rectangle",
                    title: ui.problemsOnly ? L("events.empty.problems") : L("events.empty.title"), message: L("events.empty.text")
                )
                .frame(maxHeight: .infinity)
            } else {
                DSScroll {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(groups, id: \.0) { day, list in
                            Text(day).font(.callout.weight(.semibold)).foregroundStyle(theme.current.muted)
                                .padding(.top, 8).padding(.leading, 4)
                            ListCard {
                                ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { RowDivider(inset: 44) }
                                    EventRow(event: e)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Space.page).padding(.bottom, Space.page)
                }
            }
        }
    }

    private var groups: [(String, [LogEvent])] {
        let cal = Calendar.current
        let f = DateFormatter(); f.locale = L10n.locale; f.setLocalizedDateFormatFromTemplate("d MMMM yyyy")
        var out: [(String, [LogEvent])] = []
        for e in items {
            let key =
                cal.isDateInToday(e.date)
                ? L("events.today") : (cal.isDateInYesterday(e.date) ? L("events.yesterday") : f.string(from: e.date))
            if out.last?.0 == key { out[out.count - 1].1.append(e) } else { out.append((key, [e])) }
        }
        return out
    }

    private func export() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "XPanel — \(server.displayName).txt"
        p.allowedContentTypes = [.plainText]
        if p.runModal() == .OK, let url = p.url {
            try? log.exportText(server.id, title: server.displayName).write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

struct EventRow: View {
    @EnvironmentObject var theme: ThemeStore
    let event: LogEvent
    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 12, weight: .semibold)).frame(width: 16)
            Text(event.text).foregroundStyle(theme.current.ink).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(Self.time.string(from: event.date))
                .font(Typo.monoSmall).foregroundStyle(theme.current.muted)
        }
        .font(Typo.body)
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private var icon: String {
        switch event.level {
        case .info: return "circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
    private var color: Color {
        switch event.level {
        case .info: return theme.current.muted.opacity(0.6)
        case .success: return Tone.success
        case .warning: return Tone.warning
        case .error: return Tone.danger
        }
    }
}
