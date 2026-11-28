import Foundation
import SwiftUI

struct InboundTiles: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    @Binding var selection: Set<Int>
    var multiple = true
    var locked = false

    var body: some View {
        VStack(spacing: 6) {
            ForEach(session.inbounds.filter(\.hasClients)) { ib in
                let on = selection.contains(ib.id)
                let port = String(ib.port)
                HStack(spacing: 10) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? theme.current.accent : theme.current.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ib.title).font(Typo.label).foregroundStyle(theme.current.ink)
                        Text(
                            verbatim: ib.enable
                                ? L("inbounds.tile.details \(ib.proto) \(port)") : L("inbounds.tile.detailsOff \(ib.proto) \(port)")
                        )
                        .font(Typo.caption).foregroundStyle(theme.current.muted)
                    }
                    Spacer()
                }
                .padding(10)
                .background(
                    on ? theme.current.accent.opacity(0.1) : theme.current.canvas,
                    in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .stroke(on ? theme.current.accent.opacity(0.5) : theme.current.line)
                )
                .pressable(ib.title, id: "inbound:\(ib.id)", selected: on) {
                    guard !locked else { return }
                    if multiple {
                        if on { selection.remove(ib.id) } else { selection.insert(ib.id) }
                    } else {
                        selection = [ib.id]
                    }
                }
            }
        }
    }
}
