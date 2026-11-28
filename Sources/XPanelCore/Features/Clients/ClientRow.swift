import Foundation
import SwiftUI

enum ClientCols {
    static let traffic: CGFloat = 190
    static let expiry: CGFloat = 160
    static let toggle: CGFloat = 44
}

struct ClientColumnsHeader: View {
    @EnvironmentObject var theme: ThemeStore
    var compact = false
    var body: some View {
        HStack(spacing: 16) {
            Text("clients.column.client").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 22)
            Text("clients.column.traffic").frame(width: compact ? 150 : ClientCols.traffic, alignment: .leading)
            if !compact { Text("clients.column.expiry").frame(width: ClientCols.expiry, alignment: .leading) }
            Text("clients.column.enabled").frame(width: ClientCols.toggle, alignment: .trailing)
        }
        .font(Typo.caption.weight(.medium))
        .foregroundStyle(theme.current.muted)
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.current.line).frame(height: 1) }
    }
}

struct ClientRowView: View {
    @EnvironmentObject var theme: ThemeStore
    let client: PanelClient
    let session: PanelSession
    let selected: Bool
    var compact = false

    var body: some View {
        let c = client
        let online = session.onlines.contains(c.email)
        HStack(spacing: 16) {
            HStack(spacing: 12) {
                StatusDot(
                    color: online
                        ? Tone.success
                        : (c.enable && !c.isExpired && !c.isDepleted ? theme.current.muted.opacity(0.35) : Tone.danger.opacity(0.75)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.email).font(Typo.label).foregroundStyle(theme.current.ink).lineLimit(1)
                    Text(subtitle(online)).font(Typo.caption).foregroundStyle(theme.current.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                Text(
                    c.totalBytes > 0 ? Fmt.pair(Double(c.used), Double(c.totalBytes)) : L("clients.traffic.unlimited \(Fmt.bytes(c.used))")
                )
                .font(Typo.body).monospacedDigit().foregroundStyle(theme.current.ink).lineLimit(1)
                if c.totalBytes > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.current.line)
                            Capsule().fill(c.progress > 0.9 ? Tone.danger : theme.current.accent)
                                .frame(width: max(4, g.size.width * c.progress))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .frame(width: compact ? 150 : ClientCols.traffic, alignment: .leading)

            if !compact {
                Text(Fmt.expiry(c))
                    .font(Typo.body).lineLimit(1)
                    .foregroundStyle(c.isExpired ? Tone.danger : theme.current.ink)
                    .frame(width: ClientCols.expiry, alignment: .leading)
            }

            Toggle("", isOn: Binding(get: { c.enable }, set: { v in Task { await session.setClient(c, enabled: v) } }))
                .disabled(session.isBusy("client:\(c.email)"))
                .labelsHidden().controlSize(.small)
                .accessibilityLabel(Text(verbatim: c.email))
                .frame(width: ClientCols.toggle, alignment: .trailing)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(selected ? theme.current.accent.opacity(0.12) : .clear)
        .contentShape(Rectangle())
        .opacity(c.enable ? 1 : 0.65)
    }

    private func subtitle(_ online: Bool) -> String {
        if compact { return online ? L("clients.row.online \(Fmt.expiryInline(client))") : Fmt.expiry(client) }
        let ib = session.inboundTitles(client.inboundIds)
        if online { return L("clients.row.online \(ib)") }
        if let d = session.lastOnline[client.email] { return L("clients.row.lastSeen \(Fmt.relative(d)) \(ib)") }
        if !client.comment.isEmpty { return client.comment }
        return ib
    }
}
