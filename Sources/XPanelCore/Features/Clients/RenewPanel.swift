import Foundation
import SwiftUI

struct RenewPanel: View {
    @Environment(ThemeStore.self) var theme
    let session: PanelSession
    let email: String
    var onClose: () -> Void
    @State private var busy = false
    @State private var tariffs: [Tariff] = []

    private var client: PanelClient? { session.clients.first { $0.email == email } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidePanelHeader(title: L("renew.title \(email)"), subtitle: client.map(summary), escapeCloses: true, onClose: onClose)
            if let c = client {
                DSScroll {
                    VStack(alignment: .leading, spacing: 24) {
                        daysField(c)
                        trafficField(c)
                        if !tariffs.isEmpty { tariffField(c) }
                        if !c.enable {
                            Button {
                                run {
                                    await session.setClient(c, enabled: true)
                                    return true
                                }
                            } label: {
                                Label("renew.enableClient", systemImage: "power")
                            }
                            .buttonStyle(.ds(.primary))
                        }
                    }
                    .padding(Space.card)
                    .disabled(busy)
                }
            } else {
                Text("renew.notFound").foregroundStyle(theme.current.muted).padding(Space.card)
            }
            Spacer(minLength: 0)
            SidePanelFooter {
                Spacer()
                Button("common.done", action: onClose).buttonStyle(.ds(.primary)).keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { tariffs = TariffStore.tariffs(session.server.id, inbounds: session.inbounds) }
    }

    private func summary(_ c: PanelClient) -> String {
        let traffic = c.totalBytes > 0 ? Fmt.pair(Double(c.used), Double(c.totalBytes)) : L("renew.trafficUnlimited")
        return "\(Fmt.expiry(c)), \(traffic)"
    }

    private func daysField(_ c: PanelClient) -> some View {
        Field(L("renew.days"), hint: c.delayedDays != nil ? L("renew.days.hintDelayed") : L("renew.days.hint")) {
            WrapStack(spacing: 8) {
                ForEach([7, 30, 90, 365], id: \.self) { d in
                    Button("renew.addDays \(d)") { run { await session.renew(c, days: d) } }
                }
            }
        }
    }

    private func trafficField(_ c: PanelClient) -> some View {
        Field(L("renew.traffic"), hint: c.totalBytes == 0 ? L("renew.traffic.hintUnlimited") : nil) {
            WrapStack(spacing: 8) {
                if c.totalBytes > 0 {
                    ForEach([10.0, 50.0, 100.0], id: \.self) { gb in
                        Button("renew.addGB \(Fmt.number(gb))") { run { await session.renew(c, addGB: gb) } }
                    }
                    Button("renew.removeLimit") { run { await session.renew(c, unlimited: true) } }
                }
                Button("clients.resetTraffic") { run { await session.renew(c, resetTraffic: true) } }
            }
        }
    }

    private func tariffField(_ c: PanelClient) -> some View {
        Field(L("renew.applyTariff"), hint: L("renew.applyTariff.hint")) {
            WrapStack(spacing: 8) {
                ForEach(tariffs) { t in
                    Button(t.title) { run { await session.applyTariff(t, to: c) } }
                }
            }
        }
    }

    private func run(_ op: @escaping () async -> Bool) {
        busy = true
        Task {
            _ = await op()
            busy = false
        }
    }
}
