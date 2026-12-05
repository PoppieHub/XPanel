import Foundation
import SwiftUI

/// Подробности визита и правило для его адреса: не трогать или блокировать всегда
struct ScanVisitPanel: View {
    @Environment(ThemeStore.self) var theme
    let visit: ScanVisit
    let monitor: ScannerMonitor
    var onClose: () -> Void

    var body: some View {
        let v = visit
        VStack(spacing: 0) {
            SidePanelHeader(
                title: ScanText.source(v.source), subtitle: ScanText.when(v.start) + ", " + ScanText.duration(v.duration),
                escapeCloses: true,
                onClose: onClose)
            DSScroll {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        if !v.label.isEmpty { InfoRow(L("scanners.visit.owner"), v.label) }
                        InfoRow(L("scanners.visit.network"), ScanText.network(v.network), mono: true)
                        InfoRow(L("scanners.visit.addresses"), Fmt.list(v.addresses, limit: 4), mono: true)
                        if !v.ports.isEmpty { InfoRow(L("scanners.visit.ports"), ScanText.ports(v.ports, limit: 10), mono: true) }
                        InfoRow(L("scanners.visit.outcome"), ScanText.action(v.outcome))
                    }
                    Text(ScanText.sourceHint(v.source)).font(Typo.caption).foregroundStyle(theme.current.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("scanners.visit.hits \(v.hits.count)")).font(Typo.label).foregroundStyle(theme.current.ink)
                    ListCard {
                        ForEach(Array(v.hits.suffix(200).reversed().enumerated()), id: \.offset) { i, h in
                            if i > 0 { RowDivider() }
                            hitRow(h)
                        }
                    }
                    if v.hits.count > 200 {
                        Text(L("scanners.visit.hitsCapped \(200)")).font(Typo.caption).foregroundStyle(theme.current.muted)
                    }
                }
                .padding(.horizontal, Space.card).padding(.vertical, 12)
            }
            if let target = v.ruleTarget, let addr = ScanAddress(target) { footer(addr) }
        }
    }

    private func hitRow(_ h: ScanHit) -> some View {
        HStack(spacing: 10) {
            Text(ScanText.seconds.string(from: h.time)).foregroundStyle(theme.current.muted)
            Text(h.ip).foregroundStyle(theme.current.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            Text(verbatim: h.port > 0 ? "\(h.port)/\(h.proto)" : h.proto).foregroundStyle(theme.current.muted)
            Circle().fill(ScanText.actionColor(h.action, theme.current)).frame(width: 6, height: 6)
                .help(ScanText.action(h.action))
        }
        .font(Typo.monoSmall)
        .textSelection(.enabled)
        .padding(.horizontal, 14).padding(.vertical, 7)
    }

    /// Что делать с адресом визита: не трогать (исключение) или блокировать всегда; правило уже есть — убрать
    @ViewBuilder private func footer(_ a: ScanAddress) -> some View {
        let s = monitor.status
        let busy = monitor.busy(.rule(a.value))
        let trusted = s.allow.contains(a.value), blocked = s.deny.contains(a.value)
        SidePanelFooter {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    trusted
                        ? L("scanners.rule.trusted \(a.value)")
                        : blocked ? L("scanners.rule.blocked \(a.value)") : L("scanners.rule.what \(a.value)")
                )
                .font(Typo.caption).foregroundStyle(theme.current.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if trusted || blocked {
                        Button("scanners.rule.remove") { Task { await monitor.forget(a) } }.loading(busy)
                    } else {
                        Button("scanners.rule.trust") {
                            Dialog.confirm(
                                L("scanners.rule.trustTitle \(a.value)"), L("scanners.rule.trustMessage"), action: L("scanners.rule.trust"),
                                destructive: false
                            ) { Task { await monitor.allow(a) } }
                        }
                        .disabled(busy)
                        Button("scanners.rule.block") { Task { await monitor.deny(a) } }.buttonStyle(.ds(.danger)).loading(busy)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}
