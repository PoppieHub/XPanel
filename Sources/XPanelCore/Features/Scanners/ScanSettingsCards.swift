import Foundation
import SwiftUI

/// Чьи адреса отслеживать: переключатель на каждый источник и что с ним делать — блокировать по режиму или только логировать
struct ScanSourcesCard: View {
    @Environment(ThemeStore.self) var theme
    let monitor: ScannerMonitor

    enum Action: String { case block, watch }

    var body: some View {
        let s = monitor.status
        SettingsCard(title: L("scanners.sources.title"), subtitle: subtitle(s)) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(ScanSource.switchable.filter { $0 != .custom || !s.lists.isEmpty }) { src in
                    row(src, s)
                }
                Button("scanners.sources.update") { Task { await monitor.updateLists() } }.loading(monitor.busy(.update))
            }
        }
    }

    private func row(_ src: ScanSource, _ s: ScannerStatus) -> some View {
        let info = s.sources[src]
        return HStack(alignment: .top, spacing: 10) {
            Circle().fill(ScanText.color(src, theme.current)).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 8) {
                SwitchRow(
                    title: ScanText.source(src), hint: hint(src, s),
                    isOn: Binding(
                        get: { info?.on ?? false },
                        set: { on in if let sw = ScannerSwitch(source: src) { Task { await monitor.set(sw, on) } } }),
                    busy: ScannerSwitch(source: src).map { monitor.busy(.setting($0)) } ?? false)
                if info?.on == true {
                    HStack(spacing: 8) {
                        Segmented(
                            selection: Binding(
                                get: { info?.watch == true ? Action.watch : .block },
                                set: { a in Task { await monitor.setWatch(src, a == .watch) } }),
                            options: [(.block, L("scanners.sources.block")), (.watch, L("scanners.sources.watch"))])
                        if monitor.busy(.watch(src)) { DSSpinner(size: 11).foregroundStyle(theme.current.muted) }
                    }
                }
            }
        }
    }

    private func subtitle(_ s: ScannerStatus) -> String {
        guard let u = s.updated else { return L("scanners.sources.subtitle") }
        return L("scanners.sources.updated \(Fmt.relative(u))")
    }

    private func hint(_ src: ScanSource, _ s: ScannerStatus) -> String {
        let n = s.sources[src]?.count ?? 0
        let count = src == .auto ? L("scanners.sources.learned \(n)") : L("scanners.sources.networks \(n)")
        return ScanText.sourceHint(src) + " " + count
    }
}

/// Исключения и блокировка: свои правила, адреса XPanel и серверов, свои списки по ссылке
struct ScanRulesCard: View {
    @Environment(ThemeStore.self) var theme
    let monitor: ScannerMonitor
    @State private var address = ""
    @State private var listURL = ""
    @State private var showKeep = ScanRulesCard.openKeepOnAppear
    /// Снимки окна: аккордеон с адресами открыт
    nonisolated(unsafe) static var openKeepOnAppear = false
    @State private var allKeep = false
    @State private var addingList: String?

    var body: some View {
        let s = monitor.status
        SettingsCard(title: L("scanners.rules.title"), subtitle: L("scanners.rules.subtitle")) {
            VStack(alignment: .leading, spacing: 14) {
                let parsed = ScanAddress(address)
                Field(L("scanners.rules.address"), error: !address.isEmpty && parsed == nil ? L("scanners.rules.addressError") : nil) {
                    HStack(spacing: 8) {
                        TextField("", text: $address, prompt: Text(verbatim: "203.0.113.7")).textFieldStyle(.plain).font(Typo.mono)
                            .inputChrome(theme.current)
                        Button("scanners.rule.trust") { if let a = parsed { address = ""; Task { await monitor.allow(a) } } }.disabled(
                            parsed == nil)
                        Button("scanners.rule.block") { if let a = parsed { address = ""; Task { await monitor.deny(a) } } }
                            .buttonStyle(.ds(.danger)).disabled(parsed == nil)
                    }
                }
                if s.allow.isEmpty && s.deny.isEmpty {
                    Text("scanners.rules.empty").font(Typo.caption).foregroundStyle(theme.current.muted).fixedSize(
                        horizontal: false, vertical: true)
                } else {
                    ListCard {
                        ForEach(Array((s.allow.map { ($0, true) } + s.deny.map { ($0, false) }).enumerated()), id: \.offset) { i, item in
                            if i > 0 { RowDivider() }
                            ruleRow(item.0, trusted: item.1)
                        }
                    }
                }
                let own = Array(Set(s.keep + s.peers)).sorted()
                if !own.isEmpty {
                    Disclosure(title: L("scanners.rules.keep \(own.count)"), subtitle: L("scanners.rules.keepHint"), isOpen: $showKeep) {
                        addressChips(own)
                    }
                }
                RowDivider(inset: 0)
                let url = Self.listURL(listURL)
                Field(
                    L("scanners.lists.title"), hint: L("scanners.lists.hint"),
                    error: !listURL.isEmpty && url == nil ? L("scanners.lists.error") : nil
                ) {
                    HStack(spacing: 8) {
                        TextField("", text: $listURL, prompt: Text(verbatim: "https://example.com/list.txt")).textFieldStyle(.plain)
                            .font(Typo.mono).inputChrome(theme.current)
                        Button("scanners.lists.add") {
                            guard let u = url else { return }
                            listURL = ""
                            addingList = u.value
                            Task {
                                await monitor.addList(u)
                                addingList = nil
                            }
                        }
                        .disabled(url == nil).loading(addingList != nil)
                    }
                }
                ForEach(s.lists, id: \.self) { l in
                    HStack(spacing: 8) {
                        Text(l).font(Typo.monoSmall).foregroundStyle(theme.current.ink).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        if let u = URL(string: l).flatMap(RemoteURL.init) {
                            IconButton(systemName: "xmark", help: L("scanners.lists.remove")) { Task { await monitor.removeList(u) } }
                        }
                    }
                }
            }
        }
    }

    /// Агент берёт списки только по HTTPS
    static func listURL(_ s: String) -> RemoteURL? {
        s.hasPrefix("https://") ? URL(string: s).flatMap(RemoteURL.init) : nil
    }

    /// Адресов может быть десятки: плашками в несколько колонок, сначала 12, остальные — по кнопке
    private func addressChips(_ list: [String]) -> some View {
        let shown = allKeep ? list : Array(list.prefix(12))
        return VStack(alignment: .leading, spacing: 8) {
            WrapStack(spacing: 6) {
                ForEach(shown, id: \.self) { a in
                    Text(verbatim: a).font(Typo.monoSmall).foregroundStyle(theme.current.ink).textSelection(.enabled)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(theme.current.ink.opacity(0.06), in: Capsule())
                }
            }
            if list.count > 12 {
                InlineAction(title: allKeep ? L("scanners.rules.keepLess") : L("scanners.rules.keepAll \(list.count)")) { allKeep.toggle() }
            }
        }
    }

    private func ruleRow(_ value: String, trusted: Bool) -> some View {
        HStack(spacing: 10) {
            Text(value).font(Typo.mono).foregroundStyle(theme.current.ink).textSelection(.enabled).lineLimit(1)
            Spacer(minLength: 8)
            Pill(text: trusted ? L("scanners.rules.trusted") : L("scanners.rules.blocked"), color: trusted ? Tone.success : Tone.danger)
            if let a = ScanAddress(value) {
                if monitor.busy(.rule(value)) {
                    DSSpinner(size: 12).foregroundStyle(theme.current.muted).frame(width: 30)
                } else {
                    IconButton(systemName: "xmark", help: L("scanners.rule.remove")) { Task { await monitor.forget(a) } }
                }
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
    }
}

/// Уведомления: главное — ntfy с самого сервера (приходят, даже когда XPanel закрыт), Mac — дополнительно
struct ScanNtfyCard: View {
    @Environment(ThemeStore.self) var theme
    let monitor: ScannerMonitor
    @State private var level: NtfyLevel = .rkn
    @State private var loadedFrom: NtfySettings?
    @State private var mac = MacNotificationsState()
    /// Вернулись из системных настроек — перепроверить разрешение
    @Environment(\.controlActiveState) private var active
    static let server = "https://ntfy.sh"

    var body: some View {
        let saved = monitor.status.ntfy
        SettingsCard(title: L("scanners.notifyCard.title"), subtitle: saved == nil ? L("scanners.ntfy.lead") : nil) {
            VStack(alignment: .leading, spacing: 16) {
                if let saved { connected(saved) } else { connect }
                RowDivider(inset: 0)
                SwitchRow(
                    title: L("scanners.control.notify"), hint: L("scanners.control.notify.hint"),
                    isOn: Binding(get: { monitor.notify }, set: { monitor.setNotify($0) }))
                if monitor.notify && mac.denied {
                    Notice(kind: .warning, title: L("scanners.mac.denied")) {
                        Button("scanners.mac.open") { MacNotificationsState.openSettings() }.buttonStyle(.ds(.ghost))
                    }
                }
            }
        }
        .task { await mac.check() }
        .onChange(of: active) { Task { await mac.check() } }
        .onAppear { load(saved) }
        .onChange(of: saved) { load($1) }
    }

    /// Что присылать и кнопка — одной группой: выбрал и подключил
    private var connect: some View {
        Field(L("scanners.ntfy.level")) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    levelPicker
                    connectButton
                }
                VStack(alignment: .leading, spacing: 12) {
                    levelPicker
                    connectButton
                }
            }
        }
    }

    private var connectButton: some View {
        Button("scanners.ntfy.connect") { save(url: Self.server, topic: "xpanel-" + randomToken(20)) }
            .buttonStyle(.ds(.primary)).loading(monitor.busy(.ntfy))
    }

    /// Подписка, а не ссылка: ntfy:// в QR сразу подписывает приложение ntfy (Android); на iPhone топик вставляют вручную
    private func connected(_ s: NtfySettings) -> some View {
        let host = URL(string: s.url)?.host ?? "ntfy.sh"
        let name = ("XPanel " + (monitor.serverName ?? "")).trimmingCharacters(in: .whitespaces)
        let display = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "XPanel"
        let subscribe = "ntfy://\(host)/\(s.topic)?display=\(display)"
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                if let qr = QR.image(subscribe) {
                    Image(nsImage: qr).interpolation(.none).resizable().frame(width: 112, height: 112)
                        .padding(6).background(.white, in: RoundedRectangle(cornerRadius: Radius.control))
                        .accessibilityLabel(Text("scanners.ntfy.qr"))
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        StatusDot(color: Tone.success)
                        Text("scanners.ntfy.on").font(Typo.label).foregroundStyle(theme.current.ink)
                    }
                    Text("scanners.ntfy.subscribe").font(Typo.caption).foregroundStyle(theme.current.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Field(L("scanners.ntfy.topic"), hint: L("scanners.ntfy.topicHint")) { CopyField(text: s.topic) }
                }
            }
            Field(L("scanners.ntfy.level")) { levelPicker }
            WrapStack(spacing: 10) {
                Button("scanners.ntfy.test") { Task { await monitor.testNtfy() } }.loading(monitor.busy(.ntfy))
                Button("scanners.ntfy.off") { Task { await monitor.configureNtfy(url: s.url, topic: "", level: s.level) } }
                    .buttonStyle(.ds(.ghost)).disabled(monitor.busy(.ntfy))
            }
        }
    }

    /// У подключённого ntfy выбор сохраняется сразу
    private var levelPicker: some View {
        Segmented(
            selection: Binding(
                get: { level },
                set: { l in
                    level = l
                    if let s = monitor.status.ntfy { save(url: s.url, topic: s.topic) }
                }),
            options: [(.rkn, L("scanners.ntfy.level.rkn")), (.gov, L("scanners.ntfy.level.gov")), (.all, L("scanners.ntfy.level.all"))])
    }

    private func save(url: String, topic: String) {
        let l = level
        Task { await monitor.configureNtfy(url: url, topic: topic, level: l) }
    }

    private func load(_ s: NtfySettings?) {
        guard s != loadedFrom else { return }
        loadedFrom = s
        if let s { level = s.level }
    }
}
