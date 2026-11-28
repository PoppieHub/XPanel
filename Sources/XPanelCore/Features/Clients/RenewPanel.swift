import Foundation
import SwiftUI

struct RenewPanel: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    let email: String
    var onClose: () -> Void
    @StateObject private var busy = Box(false)

    private var client: PanelClient? { session.clients.first { $0.email == email } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("renew.title \(email)").font(Typo.heading).foregroundStyle(theme.current.ink).lineLimit(1)
                    if let c = client {
                        Text(
                            verbatim:
                                "\(Fmt.expiry(c)), \(c.totalBytes > 0 ? Fmt.pair(Double(c.used), Double(c.totalBytes)) : L("renew.trafficUnlimited"))"
                        )
                        .font(Typo.caption).foregroundStyle(theme.current.muted)
                    }
                }
                Spacer()
                IconButton(systemName: "xmark", help: L("common.close"), action: onClose)
            }
            .padding(.horizontal, Space.card).padding(.top, 18).padding(.bottom, 8)
            if let c = client {
                DSScroll {
                    VStack(alignment: .leading, spacing: 24) {
                        Field(
                            L("renew.days"),
                            hint: c.delayedDays != nil
                                ? L("renew.days.hintDelayed")
                                : L("renew.days.hint")
                        ) {
                            WrapStack(spacing: 8) {
                                ForEach([7, 30, 90, 365], id: \.self) { d in
                                    Button("renew.addDays \(d)") { run { await session.renew(c, days: d) } }
                                }
                            }
                        }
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
                        let tariffs = TariffStore.tariffs(session.server.id, inbounds: session.inbounds)
                        if !tariffs.isEmpty {
                            Field(L("renew.applyTariff"), hint: L("renew.applyTariff.hint")) {
                                WrapStack(spacing: 8) {
                                    ForEach(tariffs) { t in
                                        Button(t.title) { run { await session.applyTariff(t, to: c) } }
                                    }
                                }
                            }
                        }
                        if !c.enable {
                            Button {
                                run {
                                    await session.setClient(c, enabled: true); return true
                                }
                            } label: {
                                Label("renew.enableClient", systemImage: "power")
                            }.buttonStyle(.ds(.primary))
                        }
                    }
                    .padding(Space.card)
                    .disabled(busy.value)
                }
            } else {
                Text("renew.notFound").foregroundStyle(theme.current.muted).padding(Space.card)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer(); Button("common.done", action: onClose).buttonStyle(.ds(.primary)).keyboardShortcut(.defaultAction)
            }
            .padding(Space.card)
            .overlay(alignment: .top) { Rectangle().fill(theme.current.line).frame(height: 1) }
        }
    }

    private func run(_ op: @escaping () async -> Bool) {
        busy.value = true
        Task {
            _ = await op(); busy.value = false
        }
    }
}
