import Foundation
import SwiftUI

@MainActor
final class ShareModel: ObservableObject {
    @Published var item: IssuedConnection?
    @Published var sub: SubscriptionSettings?
}

struct ShareSheet: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    let client: PanelClient
    var onClose: () -> Void
    @StateObject private var m = ShareModel()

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
