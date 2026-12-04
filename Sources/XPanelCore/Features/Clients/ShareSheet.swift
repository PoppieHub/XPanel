import Foundation
import SwiftUI

@MainActor
@Observable
final class ShareModel {
    var item: IssuedConnection?
    var sub: SubscriptionSettings?
}

struct ShareSheet: View {
    @Environment(ThemeStore.self) var theme
    let session: PanelSession
    let client: PanelClient
    var onClose: () -> Void
    @State private var m = ShareModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidePanelHeader(
                title: client.email, subtitle: session.inboundTitles(client.inboundIds), escapeCloses: true, onClose: onClose)
            DSScroll {
                Group {
                    if let item = m.item, m.sub != nil {
                        AccessCard(session: session, item: item, sub: m.sub, showsName: false)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding(.horizontal, Space.card).padding(.bottom, Space.card)
            }
        }
        .task {
            async let links = session.links(for: client)
            async let sub = session.loadSubscription()
            let (l, s) = await (links, sub)
            m.sub = s ?? SubscriptionSettings()
            m.item = IssuedConnection(email: client.email, links: l, error: nil, subId: client.subId)
        }
    }
}
