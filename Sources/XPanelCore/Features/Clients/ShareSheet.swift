import Foundation
import SwiftUI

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
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(client.email).font(Typo.heading).foregroundStyle(theme.current.ink).lineLimit(1)
                    Text(session.inboundTitles(client.inboundIds)).font(Typo.caption).foregroundStyle(theme.current.muted)
                }
                Spacer()
                IconButton(systemName: "xmark", help: L("common.close"), action: onClose).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.card).padding(.top, 18).padding(.bottom, 8)
            DSScroll {
                Group {
                    if let item = m.item, m.sub != nil {
                        AccessCard(session: session, item: item, sub: m.sub)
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
