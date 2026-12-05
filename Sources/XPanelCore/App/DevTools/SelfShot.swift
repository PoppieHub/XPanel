import AppKit
import Foundation
import SwiftUI

/// XPANEL_SELFSHOT=<папка>: снять окно в нескольких разделах и выйти
@MainActor
enum SelfShot {
    static var dir: String? { ProcessInfo.processInfo.environment["XPANEL_SELFSHOT"] }
    static var pending: String?
    /// Шаг «combo»: панель выдачи с раскрытым списком «Кому»
    static var comboOpen = false

    @discardableResult
    static func hook(_ name: String, _ action: @escaping @MainActor () -> Void) -> Bool {
        guard dir != nil, pending == name else { return false }
        pending = nil
        DispatchQueue.main.async(execute: action)
        return true
    }

    /// Хук панели клиентов пересоздаётся на каждом шаге: иначе шаг зависит от предыдущего
    /// (с XPANEL_SELFSHOT_ONLY панель не открывалась). Поповер — отдельное окно, его снимаем рядом.
    static func run(ui: UIState, store: ServerStore, tunnels: TunnelManager) {
        guard let dir else { return }
        DSScrollState.alwaysShowThumb = true
        if let n = Stress.rounds {
            DemoServers.attachPreview(store: store, tunnels: tunnels)
            Stress.run(rounds: n, dir: dir, ui: ui, store: store, tunnels: tunnels)
            return
        }
        let live = ProcessInfo.processInfo.environment["XPANEL_SELFSHOT_LIVE"] != nil
        if !live, let s = store.servers.first {
            DemoServers.attachPreview(store: store, tunnels: tunnels)
            let log = EventLog.shared
            log.add(s.id, .warning, "Сервер ещё не известен: нужно сверить отпечаток ключа")
            log.add(s.id, .info, "Ключ сервера подтверждён и сохранён в known_hosts")
            log.add(s.id, .success, "Туннель открыт")
            log.add(s.id, .success, "Вход в панель выполнен")
            log.add(s.id, .success, "Клиент добавлен: anna")
            log.add(s.id, .error, "Сервер не принял вход: Permission denied (publickey)")
            log.add(s.id, .error, "Xray остановился")
            log.add(s.id, .success, "Xray снова работает")
        }
        if let n = ResizeBench.steps {
            ResizeBench.run(steps: n, dir: dir, ui: ui, store: store, tunnels: tunnels)
            return
        }
        let overflow = ProcessInfo.processInfo.environment["XPANEL_DEMO"] == "overflow"
        if overflow, store.servers.count > 3 {
            tunnels.tunnel(for: store.servers[1]).previewState(
                .failed(
                    """
                    Сервер не принял вход: Permission denied (publickey,password).
                    ssh: connect to host fra.example.net port 22: Operation timed out
                    kex_exchange_identification: read: Connection reset by peer, а дальше ещё очень длинная строка без переносов, чтобы проверить, как она поместится в окне
                    """))
            tunnels.tunnel(for: store.servers[3]).previewState(.connecting)
            tunnels.tunnel(for: store.servers[2]).previewState(.reconnecting)
        }
        var steps: [(String, UIState.Route?)] = [
            ("start", ui.route), ("app-settings", .appSettings), ("about", .about), ("new-server", .newServer),
        ]
        if let s = store.servers.first {
            steps.append(("events", .events(s.id))); steps.append(("server-settings", .serverSettings(s.id)));
            steps.append(("confirm-long-server", .serverSettings(s.id)))
            steps.append(("panel", .panel(s.id))); steps.append(("clients", .panel(s.id))); steps.append(("confirm", .panel(s.id)));
            steps.append(("share", .panel(s.id)))
            steps.append(("newclient", .panel(s.id))); steps.append(("newreality", .panel(s.id)));
            steps.append(("newclient-exposed", .panel(s.id))); steps.append(("newreality-exposed", .panel(s.id)))
            steps.append(("generator", .panel(s.id))); steps.append(("combo", .panel(s.id))); steps.append(("logs", .panel(s.id)));
            steps.append(("exposed", .panel(s.id))); steps.append(("stopped", .panel(s.id))); steps.append(("starting", .panel(s.id)))
            steps.append(("login", .panel(s.id)))
            steps.append(("too-old", .panel(s.id)))
            steps.append(("scanners", .panel(s.id))); steps.append(("scanner-visit", .panel(s.id)));
            steps.append(("scanners-intro", .panel(s.id)))
            steps.append(("scanners-settings", .panel(s.id))); steps.append(("scanner-visit-exposed", .panel(s.id)));
            steps.append(("newreality-json", .panel(s.id)))
            if store.servers.count > 1 { steps.append(("events-empty", .events(store.servers[1].id))) }
            steps.append(("symbols", .serverSettings(s.id)))
        }
        if overflow, store.servers.count > 3 {
            steps += [
                ("failed", .panel(store.servers[1].id)), ("bad-settings", .serverSettings(store.servers[2].id)),
                ("connecting", .panel(store.servers[3].id)), ("reconnecting", .panel(store.servers[2].id)),
                ("idle", .panel(store.servers[4].id)),
                ("inbounds", .panel(store.servers[0].id)),
            ]
        }
        if let only = ProcessInfo.processInfo.environment["XPANEL_SELFSHOT_ONLY"] {
            let keys = only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            steps = steps.filter { keys.contains($0.0) }
        }
        if live {
            steps =
                [("live", ui.route), ("live-settings", .appSettings)]
                + (store.servers.first.map { [("live-server", UIState.Route.serverSettings($0.id)), ("live-events", .events($0.id))] } ?? [])
        }
        let sizes: [CGSize] = (ProcessInfo.processInfo.environment["XPANEL_SELFSHOT_SIZES"] ?? (live ? "" : "1000x688"))
            .split(separator: ",").compactMap { p in
                let wh = p.split(separator: "x").compactMap { Double($0) }
                return wh.count == 2 ? CGSize(width: wh[0], height: wh[1]) : nil
            }
        let base = steps
        if !sizes.isEmpty { steps = sizes.flatMap { sz in base.map { ("\($0.0)-\(Int(sz.width))", $0.1) } } }
        func shoot(_ i: Int) {
            guard i < steps.count else {
                let titles = NSApp.mainMenu?.items.map { $0.submenu?.title ?? $0.title } ?? []
                try? titles.joined(separator: "\n").write(toFile: dir + "/menus.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
            let szIndex = i / max(1, base.count)
            if let w = NSApp.windows.first(where: { $0.isVisible }), sizes.indices.contains(szIndex) {
                w.setContentSize(sizes[szIndex])
            }
            ui.route = steps[i].1
            if steps[i].0.hasPrefix("confirm-long-server") {
                let name = String(repeating: "z", count: 5000)
                Dialog.confirm(L("app.deleteServer.title \(name)"), L("app.deleteServer.message"), action: L("common.delete")) {}
            } else if steps[i].0.hasPrefix("confirm") {
                Dialog.confirm("Удалить anna?", "Клиент потеряет доступ, его ссылки перестанут работать.", action: "Удалить") {}
            } else {
                ConfirmCenter.shared.current = nil
            }
            if steps[i].0.hasPrefix("newclient") { pending = "newclient" }
            if steps[i].0.hasPrefix("newreality") { pending = "newreality" }
            comboOpen = steps[i].0.hasPrefix("combo")
            SymbolPicker.openOnAppear = steps[i].0.hasPrefix("symbols")
            if let s = store.servers.first, let p = tunnels.tunnel(for: s).panel {
                let name = steps[i].0
                p.service = name.hasPrefix("stopped") || name.hasPrefix("starting") ? .stopped : .running
                if name.hasPrefix("starting") { p.busy.insert(.panel) } else { p.busy.remove(.panel) }
                p.phase =
                    name.hasPrefix("login")
                    ? .needsCredentials("Неверный логин или пароль") : name.hasPrefix("too-old") ? .outdated : .ready
            }
            if steps[i].0.hasPrefix("generator") { pending = "generator" }
            if steps[i].0.hasPrefix("panel") || steps[i].0.hasPrefix("start"), let s = store.servers.first {
                tunnels.tunnel(for: s).panel?.tab = .overview
            }
            if steps[i].0.hasPrefix("logs"), let s = store.servers.first { tunnels.tunnel(for: s).panel?.tab = .logs }
            ScannersView.openFirstOnAppear = steps[i].0.hasPrefix("scanner-visit")
            ScannersView.openSettingsOnAppear = steps[i].0.hasPrefix("scanners-settings")
            ScanRulesCard.openKeepOnAppear = steps[i].0.hasPrefix("scanners-settings")
            InboundEditorModel.openJSONOnAppear = steps[i].0.hasPrefix("newreality-json")
            if steps[i].0.hasPrefix("panel"), let s = store.servers.first { tunnels.tunnel(for: s).panel?.loadScannersPreview() }
            if steps[i].0.hasPrefix("scanner"), let s = store.servers.first, let p = tunnels.tunnel(for: s).panel {
                p.loadScannersPreview(installed: !steps[i].0.hasPrefix("scanners-intro"))
                p.tab = .overview
                DispatchQueue.main.async { p.tab = .scanners }
            }
            if let s = store.servers.first {
                let name = steps[i].0
                tunnels.tunnel(for: s).panelExposed = name.hasPrefix("exposed") || name.contains("-exposed")
            }
            if steps[i].0.hasPrefix("exposed"), let s = store.servers.first { tunnels.tunnel(for: s).panel?.tab = .overview }
            if steps[i].0.hasPrefix("newreality") || steps[i].0.hasPrefix("inbounds"), let s = store.servers.first {
                tunnels.tunnel(for: s).panel?.tab = .inbounds
            }
            if steps[i].0.hasPrefix("clients") || steps[i].0.hasPrefix("newclient") || steps[i].0.hasPrefix("generator"),
                let s = store.servers.first
            {
                tunnels.tunnel(for: s).panel?.tab = .clients
            }
            let name = steps[i].0
            let hookName =
                comboOpen || name.hasPrefix("generator") ? "generator" : ["newclient", "share"].first { name.hasPrefix($0) }
            if let hookName, let s = store.servers.first, let p = tunnels.tunnel(for: s).panel {
                p.tab = .inbounds
                DispatchQueue.main.async {
                    pending = hookName; p.tab = .clients
                }
            } else if name.hasPrefix("newreality"), let s = store.servers.first, let p = tunnels.tunnel(for: s).panel {
                p.tab = .clients
                DispatchQueue.main.async {
                    pending = "newreality"; p.tab = .inbounds
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                    let v = w.contentView?.superview ?? w.contentView,
                    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
                {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: dir + "/" + steps[i].0 + ".png"))
                }
                for pw in NSApp.windows where pw.isVisible && String(describing: type(of: pw)).contains("Popover") {
                    if let v = pw.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: dir + "/" + steps[i].0 + "-popover.png"))
                    }
                }
                shoot(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (live ? 20 : 1.5)) { shoot(0) }
    }
}
