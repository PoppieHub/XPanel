import Foundation
import SwiftUI

@Observable
final class ClientEditorModel {
    var d: ClientDraft
    var busy = false
    let isNew: Bool
    @MainActor
    init(_ c: PanelClient?, defaultInbound: Int?, session: PanelSession) {
        isNew = c == nil
        if let c {
            d = .init(c)
        } else {
            d = .init()
            if let i = defaultInbound { d.inboundIds = [i] }
            d.flow = session.inheritedFlow(for: d.inboundIds)
        }
    }

    /// У существующего клиента flow — его настоящая настройка, её меняет только пользователь
    @MainActor
    func inboundsChanged(_ session: PanelSession) {
        if isNew { d.flow = session.inheritedFlow(for: d.inboundIds) }
    }
}

struct ClientEditor: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    let client: PanelClient?
    var onClose: () -> Void
    @State private var m: ClientEditorModel

    init(session: PanelSession, client: PanelClient?, onClose: @escaping () -> Void) {
        self.session = session
        self.client = client
        self.onClose = onClose
        _m = State(
            initialValue: ClientEditorModel(client, defaultInbound: session.inbounds.first { $0.hasClients }?.id, session: session))
    }

    /// Срок в днях от сегодня; 0 — бессрочно
    private var expiryDays: Binding<Double> {
        Binding(
            get: {
                guard m.d.expiryEnabled else { return 0 }
                return max(1, (m.d.expiry.timeIntervalSinceNow / 86_400).rounded())
            },
            set: { days in
                m.d.delayedExpiry = 0
                if days <= 0 {
                    m.d.expiryEnabled = false
                } else {
                    m.d.expiryEnabled = true
                    m.d.expiry = Calendar.current.date(byAdding: .day, value: Int(days), to: Date()) ?? Date()
                }
            })
    }

    private var flowCapable: Bool { session.inbounds.contains { m.d.inboundIds.contains($0.id) && $0.supportsFlow } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(client == nil ? L("clients.editor.newTitle") : client!.email)
                    .font(Typo.heading).foregroundStyle(theme.current.ink).lineLimit(1)
                Spacer()
                IconButton(systemName: "xmark", help: L("common.close"), action: onClose)
            }
            .padding(.horizontal, Space.card).padding(.top, 18).padding(.bottom, 8)

            DSScroll {
                VStack(alignment: .leading, spacing: 22) {
                    if client == nil {
                        Field(L("clients.editor.name"), hint: L("clients.editor.name.hint")) {
                            HStack(spacing: 8) {
                                TextField("", text: $m.d.email).inputChrome(theme.current)
                                IconButton(systemName: "dice", help: L("clients.editor.randomName")) {
                                    m.d.email = "user-" + randomToken(6)
                                }
                            }
                        }
                    }
                    Field(L("clients.editor.comment")) {
                        TextField("", text: $m.d.comment, prompt: Text("clients.editor.comment.prompt")).inputChrome(theme.current)
                    }
                    Toggle(isOn: $m.d.enable) {
                        Text("clients.editor.enabled").font(Typo.label).foregroundStyle(theme.current.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Field(session.isV3 ? L("clients.editor.inbounds") : L("clients.editor.inbound")) {
                        // В 2.x клиент живёт внутри одного инбаунда: у существующего его не сменить
                        InboundTiles(
                            session: session, selection: $m.d.inboundIds, multiple: session.isV3,
                            locked: !session.isV3 && client != nil)
                    }

                    Field(L("clients.editor.traffic")) {
                        StepSlider(
                            value: $m.d.limitGB, stops: Presets.trafficStops,
                            display: Presets.trafficText, parse: Presets.parseTraffic)
                    }

                    Field(
                        L("clients.editor.expiry"),
                        hint: m.d.expiryEnabled
                            ? L("clients.editor.expiry.until \(Fmt.date.string(from: m.d.expiry))") : L("clients.editor.expiry.noEnd")
                    ) {
                        StepSlider(
                            value: expiryDays, stops: Presets.dayStops,
                            display: { $0 == 0 ? L("clients.editor.expiry.never") : Presets.daysText(Int($0)) },
                            parse: { Presets.parseDays($0).map(Double.init) })
                    }

                    Field(L("clients.editor.devices"), hint: L("clients.editor.devices.hint")) {
                        StepSlider(
                            value: Binding(get: { Double(m.d.limitIp) }, set: { m.d.limitIp = Int($0) }),
                            stops: Presets.deviceStops,
                            display: { Presets.devicesText(Int($0)) }, parse: { Presets.parseDevices($0).map(Double.init) })
                    }

                    if flowCapable {
                        Field(L("clients.editor.flow"), hint: L("clients.editor.flow.hint")) {
                            MenuSelect(
                                selection: $m.d.flow,
                                options: [
                                    ("", L("clients.editor.flow.none")), ("xtls-rprx-vision", "xtls-rprx-vision"),
                                    ("xtls-rprx-vision-udp443", "xtls-rprx-vision-udp443"),
                                ])
                        }
                    }
                }
                .padding(Space.card)
            }

            HStack(spacing: 10) {
                Spacer()
                Button("common.cancel", action: onClose).keyboardShortcut(.cancelAction)
                Button(client == nil ? "clients.editor.add" : "common.save") {
                    m.busy = true
                    Task {
                        let ok = client == nil ? await session.addClient(m.d) : await session.updateClient(client!, m.d)
                        m.busy = false
                        if ok { onClose() }
                    }
                }
                .buttonStyle(.ds(.primary))
                .keyboardShortcut(.defaultAction)
                .disabled(m.d.email.trimmingCharacters(in: .whitespaces).isEmpty || m.d.inboundIds.isEmpty)
                .loading(m.busy)
            }
            .padding(Space.card)
            .overlay(alignment: .top) { Rectangle().fill(theme.current.line).frame(height: 1) }
        }
        .background(theme.current.surface)
        .onChange(of: m.d.inboundIds) { m.inboundsChanged(session) }
    }
}
