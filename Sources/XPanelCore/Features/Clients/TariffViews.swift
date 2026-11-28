import Foundation
import SwiftUI

struct TariffSummary: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    let tariff: Tariff
    var onEdit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(access).font(Typo.label).foregroundStyle(theme.current.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(tariff.terms).font(Typo.caption).foregroundStyle(theme.current.muted)
            }
            Spacer(minLength: 8)
            Button("common.edit", action: onEdit).buttonStyle(.ds(.ghost))
        }
        .padding(14)
        .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.current.line))
    }

    private var access: String {
        let t = session.inbounds.filter { tariff.inboundIds.contains($0.id) }.map(\.title)
        return t.isEmpty ? L("tariffs.noInbounds") : t.joined(separator: ", ")
    }
}

@Observable
final class TariffEditModel {
    var t: Tariff
    init(_ t: Tariff) { self.t = t.forEditing() }
}

struct TariffEditor: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    let isNew: Bool
    var onSave: (Tariff) -> Void
    var onDelete: (Tariff) -> Void
    var onCancel: () -> Void
    @State private var m: TariffEditModel

    init(
        session: PanelSession, tariff: Tariff, isNew: Bool, onSave: @escaping (Tariff) -> Void,
        onDelete: @escaping (Tariff) -> Void, onCancel: @escaping () -> Void
    ) {
        self.session = session; self.isNew = isNew
        self.onSave = onSave; self.onDelete = onDelete; self.onCancel = onCancel
        _m = State(initialValue: TariffEditModel(tariff))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Field(L("tariffs.name")) { TextField("", text: $m.t.name).inputChrome(theme.current) }
            Field(L("tariffs.access"), hint: L("tariffs.access.hint")) {
                InboundTiles(
                    session: session, selection: Binding(get: { Set(m.t.inboundIds) }, set: { m.t.inboundIds = Array($0).sorted() }),
                    multiple: session.isV3)
            }
            Field(L("tariffs.traffic"), hint: L("tariffs.traffic.hint")) {
                StepSlider(
                    value: $m.t.limitGB, stops: Presets.trafficStops,
                    display: Presets.trafficText, parse: Presets.parseTraffic)
            }
            Field(L("tariffs.days")) {
                VStack(alignment: .leading, spacing: 12) {
                    StepSlider(
                        value: Binding(get: { Double(m.t.days) }, set: { m.t.days = Int($0) }),
                        stops: Presets.dayStops,
                        display: { Presets.daysText(Int($0)) }, parse: { Presets.parseDays($0).map(Double.init) })
                    if m.t.days > 0 {
                        Segmented(
                            selection: $m.t.startOnFirstUse,
                            options: [(true, L("tariffs.start.firstUse")), (false, L("tariffs.start.issued"))])
                    }
                }
            }
            Field(L("clients.editor.devices"), hint: L("clients.editor.devices.hint")) {
                StepSlider(
                    value: Binding(get: { Double(m.t.limitIp) }, set: { m.t.limitIp = Int($0) }),
                    stops: Presets.deviceStops,
                    display: { Presets.devicesText(Int($0)) }, parse: { Presets.parseDevices($0).map(Double.init) })
            }
            HStack(spacing: 8) {
                if !isNew { Button("common.delete", role: .destructive) { onDelete(m.t) }.buttonStyle(.ds(.ghost)) }
                Spacer()
                Button("common.cancel", action: onCancel)
                Button(isNew ? "tariffs.add" : "tariffs.save") {
                    var t = m.t
                    t.finishEditing()
                    onSave(t)
                }
                .buttonStyle(.ds(.primary))
                .disabled(m.t.name.trimmingCharacters(in: .whitespaces).isEmpty || m.t.inboundIds.isEmpty)
            }
        }
        .padding(16)
        .background(theme.current.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.current.accent.opacity(0.4)))
    }
}
