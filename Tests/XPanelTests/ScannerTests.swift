import Foundation

@testable import XPanelCore

private let statusJSON = #"""
    {"installed":true,"version":\#(ScanAgent.version),"enabled":true,"block":true,"web":true,"active":true,"updated":1796400000,"resume":0,
     "sources":{"rkn":{"on":true,"count":21},"gov":{"on":false,"count":2960},"auto":{"on":true,"count":3}},
     "counters":{"rkn":{"drop":12,"web":3},"scan":{"drop":5}},"allow":["203.0.113.50"],"deny":[],"keep":["192.0.2.10"],
     "lists":[],"ntfy":{"url":"https://ntfy.sh","topic":"xpanel-abc","level":"gov"},"legacy":[]}
    """#

private func hit(_ t: TimeInterval, _ ip: String, _ port: Int, _ src: ScanSource = .rkn, _ act: ScanAction = .drop, net: String = "")
    -> ScanHit
{
    ScanHit(time: Date(timeIntervalSince1970: t), ip: ip, port: port, proto: "tcp", source: src, action: act, network: net)
}

@MainActor
private func monitor(
    server: Server? = nil, _ reply: @escaping (ScannerCommand) -> ProcResult
) -> (ScannerMonitor, Locked<[ScannerCommand]>, PanelSession) {
    var s = server ?? Server(); s.host = "xpanel-test.invalid"; s.localPort = 28190
    let ses = PanelSession(
        server: s, host: ResolvedHost(hostname: "203.0.113.5", port: 22, knownHostsFiles: []),
        api: PanelAPI(base: s.panelURL, configuration: MockURL.config()))
    let sent = Locked<[ScannerCommand]>([])
    ses.remote = { c in
        guard case .scanner(let cmd) = c else { return ProcResult(code: 1, out: "") }
        sent.value.append(cmd)
        return reply(cmd)
    }
    ses.scanners.store = ScanStore(directory: tempDir("scanners"))
    return (ses.scanners, sent, ses)
}

@MainActor
func scannerTests() async {
    suite("Сканеры")

    await test("статус агента: переключатели, источники, ntfy") {
        let s = ScannerStatus(JSON.parse(Data(statusJSON.utf8))!)
        check(s.installed && s.enabled && s.block && s.web)
        checkEqual(s.mode, .protect)
        checkEqual(s.sources[.gov]?.on, false)
        checkEqual(s.sources[.rkn]?.count, 21)
        checkEqual(s.blocked, 17)
        checkEqual(s.ntfy?.topic, "xpanel-abc")
        checkEqual(s.ntfy?.level, .gov)
        checkEqual(ScannerStatus(JSON.parse(Data(#"{"installed":false,"legacy":["/usr/local/bin/traffic-guard"]}"#.utf8))!).legacy.count, 1)
    }

    await test("запись журнала агента разбирается, незнакомый источник пропускается") {
        let ok = ScanHit(
            JSON.parse(Data(#"[1796415890.92,"185.224.228.17",22,"tcp","rkn","drop","185.224.228.0-185.224.228.255","CMU_GRCHC"]"#.utf8))!)
        checkEqual(ok?.port, 22)
        checkEqual(ok?.source, .rkn)
        checkEqual(ok?.label, "CMU_GRCHC")
        check(ScanHit(JSON.parse(Data(#"[1,"1.2.3.4",22,"tcp","martian","drop","",""]"#.utf8))!) == nil)
    }

    await test("визит: одна сеть и источник с паузами до 5 минут, новые сверху") {
        let hits = [
            hit(1000, "185.224.228.17", 22), hit(1100, "185.224.228.18", 443, .rkn, .web), hit(1300, "185.224.228.17", 8443),
            hit(2000, "185.224.228.17", 22), hit(1050, "167.94.138.5", 22, .scan),
        ]
        let v = ScanVisit.group(hits)
        checkEqual(v.count, 3, "пауза 700 с делит визит РКН на два")
        checkEqual(v.first?.start, Date(timeIntervalSince1970: 2000))
        let big = v.first { $0.hits.count == 3 }
        checkEqual(big?.ports, [22, 443, 8443])
        checkEqual(big?.outcome, .web, "на 443 показан сайт, остальное отброшено — итог «видел только сайт»")
        checkEqual(big?.ruleTarget, "185.224.228.0/24", "несколько адресов одной /24 — правило на сеть")
        checkEqual(v.first { $0.source == .scan }?.ruleTarget, "167.94.138.5")
    }

    await test("адрес для правил: только IP и маска, ничего для шелла") {
        check(ScanAddress("203.0.113.7") != nil)
        check(ScanAddress("203.0.113.0/24") != nil)
        check(ScanAddress("2a0c:a9c7:156::/48") != nil)
        for bad in ["203.0.113.7; rm -rf /", "-x", "999.1.1.1", "1.2.3", "'1.2.3.4'", "1.2.3.4 5.6.7.8", "$(id)", ""] {
            check(ScanAddress(bad) == nil, bad)
        }
    }

    await test("команды агента: фиксированные строки, числа и проверенные адреса; секреты — только через stdin") {
        checkEqual(ScannerCommand.events(since: -5).line.hasSuffix("events 0"), true)
        check(ScannerCommand.allow(ScanAddress("203.0.113.7")!).line.hasSuffix("allow '203.0.113.7'"))
        check(ScannerCommand.set(.block, false).line.hasSuffix("set block off"))
        let secret = Data(#"{"topic":"secret-topic"}"#.utf8)
        let ntfy = RemoteCommand.scanner(.ntfy(secret))
        check(!ntfy.line.contains("secret"), "топик не в командной строке")
        checkEqual(ntfy.input, secret)
        check(ntfy.separatesErrors, "JSON агента не смешивается с сообщениями ssh")
        check(RemoteCommand.scanner(.status).line.contains(#"{\"installed\":false"#), "без агента статус всё равно JSON")
        checkEqual(RemoteCommand.scanner(.install(.amd64)).timeout, 300)
        let install = ScannerCommand.install(.amd64).line
        check(
            install.contains("install nftables") && !install.contains("systemctl enable nftables"),
            "ставим только утилиту nft, службу nftables не включаем")
    }

    await test("история: повтор на стыке запросов отсекается, старше 31 дня — удаляется") {
        let now = Date(timeIntervalSince1970: 40 * 86400)
        let old = [hit(1, "1.1.1.1", 22), hit(39 * 86400, "2.2.2.2", 22)]
        let merged = ScanStore.merge(old, [hit(39 * 86400, "2.2.2.2", 22), hit(39 * 86400 + 5, "2.2.2.2", 443)], now: now)
        checkEqual(merged.count, 2)
        checkEqual(merged.last?.port, 443)
    }

    await test("потолок истории: первыми уходят старые записи сканеров интернета, РКН остаётся") {
        let now = Date(timeIntervalSince1970: 40 * 86400)
        let rkn = hit(39 * 86400, "185.224.228.1", 22)
        let noise = (0..<(ScanStore.limit + 10)).map { hit(39 * 86400 + Double($0), "167.94.138.5", $0 % 60000, .scan) }
        let merged = ScanStore.merge([rkn], noise, now: now)
        checkEqual(merged.count, ScanStore.limit)
        check(merged.contains(rkn), "визит РКН не вытесняется шумом")
    }

    await test("выгрузка журнала: CSV по записи на строку, запятая в имени владельца не ломает колонки") {
        var h = hit(1000, "185.224.228.17", 22)
        h.label = "Org, Inc."
        let csv = ScanExport.csv([hit(2000, "1.1.1.1", 443, .scan, .web), h])
        let lines = csv.split(separator: "\n").map(String.init)
        checkEqual(lines.first, ScanExport.header)
        checkEqual(lines.count, 3)
        check(lines[1].contains(",rkn,185.224.228.17,22,tcp,drop,,\"Org, Inc.\""), lines[1])
    }

    await test("диапазон из списка показывается сетью") {
        checkEqual(ScanText.network("185.224.228.0-185.224.231.255"), "185.224.228.0/22")
        checkEqual(ScanText.network("1.2.3.5-1.2.3.9"), "1.2.3.5-1.2.3.9", "неровный диапазон — как есть")
        checkEqual(ScanText.network("2a0c::-2a0c::ff"), "2a0c::-2a0c::ff")
    }

    await test("установка: агент под архитектуру сервера идёт через stdin, затем статус и визиты") {
        let dir = tempDir("agent")
        let bin = Data("ELF-fake".utf8)
        try bin.write(to: dir.appendingPathComponent("xpanel-scanwatch-linux-arm64"))
        setenv("XPANEL_SCANWATCH_DIR", dir.path, 1)
        defer { unsetenv("XPANEL_SCANWATCH_DIR") }
        let (m, sent, ses) = monitor { c in
            switch c {
            case .arch: ProcResult(code: 0, out: "aarch64\n")
            case .install, .status: ProcResult(code: 0, out: statusJSON)
            case .events:
                ProcResult(code: 0, out: #"{"now":1796415900,"events":[[1796415890.9,"185.224.228.17",22,"tcp","rkn","drop","",""]]}"#)
            default: ProcResult(code: 1, out: "")
            }
        }
        defer { withExtendedLifetime(ses) {} }
        await m.install()
        checkEqual(m.phase, .ready)
        check(sent.value.contains(.install(.arm64)))
        checkEqual(ScannerCommand.install(.arm64).input, bin)
        checkEqual(m.visits.count, 1)
        checkEqual(m.lastRKN?.addresses, ["185.224.228.17"])
    }

    await test("последнее состояние агента — сразу при входе, до первого запроса по SSH") {
        let dir = tempDir("cached")
        let (m, _, ses) = monitor { _ in ProcResult(code: 0, out: statusJSON) }
        defer { withExtendedLifetime(ses) {} }
        m.store = ScanStore(directory: dir)
        await m.refresh()
        let (m2, sent, ses2) = monitor(server: ses.server) { _ in ProcResult(code: 1, out: "") }
        defer { withExtendedLifetime(ses2) {} }
        m2.store = ScanStore(directory: dir)
        _ = ses2
        ScannerMonitor.firstDelay = .seconds(3600)
        m2.start()
        m2.stop()
        checkEqual(m2.phase, .ready, "виджет на «Обзоре» виден сразу")
        check(sent.value.isEmpty)
    }

    await test("нет nft или прав — понятная ошибка, а не код выхода") {
        checkEqual(ScannerMonitor.error(ProcResult(code: 79, out: "XPS_NO_NFT\n")), L("errors.scanners.noNft"))
        checkEqual(ScannerMonitor.error(ProcResult(code: 1, out: "", err: "sudo: a password is required\n")), L("errors.remote.needsRoot"))
        checkEqual(ScannerMonitor.error(ProcResult(code: 77, out: "XPS_ERROR root required\n")), L("errors.remote.needsRoot"))
    }

    await test("смена режима: две настройки по очереди, при ошибке — откат") {
        var current = ScannerStatus(JSON.parse(Data(statusJSON.utf8))!)
        let (m, sent, ses) = monitor { c in
            if case .set(let sw, let on) = c {
                if sw == .block { return ProcResult(code: 1, out: "XPS_ERROR nft: boom") }
                current.set(sw, on)
            }
            return ProcResult(code: 0, out: statusJSON)
        }
        defer { withExtendedLifetime(ses) {} }
        await m.refresh()
        await m.setMode(.strict)
        checkEqual(sent.value.filter { if case .set = $0 { true } else { false } }.count, 1, "block уже включён — меняется только web")
        await m.setMode(.record)
        checkEqual(m.status.mode, .protect, "блокировка не выключилась — режим откатился")
    }

    await test("источник «только записывать» и адреса серверов — фиксированные команды, адреса через stdin") {
        check(ScannerCommand.watch(.gov, true).line.hasSuffix("watch gov on"))
        let data = Data(#"["185.88.36.114"]"#.utf8)
        check(ScannerCommand.peers(data).line.hasSuffix("xpanel-scanwatch peers"))
        checkEqual(RemoteCommand.scanner(.peers(data)).input, data)
    }

    await test("адреса серверов XPanel уходят агенту, только когда список поменялся") {
        var peer = Server(); peer.host = "127.0.0.1"
        ScannerMonitor.servers = { [peer] }
        defer { ScannerMonitor.servers = nil }
        var reply = statusJSON
        let (m, sent, ses) = monitor { c in
            if case .peers = c {
                reply = statusJSON.replacingOccurrences(of: #"{"installed""#, with: #"{"peers":["127.0.0.1"],"installed""#)
            }
            return ProcResult(code: 0, out: reply)
        }
        defer { withExtendedLifetime(ses) {} }
        await m.refresh()
        let peers = sent.value.compactMap { c -> [String]? in
            if case .peers(let d) = c { return try? JSONSerialization.jsonObject(with: d) as? [String] }
            return nil
        }
        checkEqual(peers.first, ["127.0.0.1"])
        checkEqual(m.status.peers, ["127.0.0.1"])
        await m.refresh()
        checkEqual(sent.value.filter { if case .peers = $0 { true } else { false } }.count, 1, "список не поменялся — повторно не шлём")
    }

    await test("ssh-команда получает stdin целиком: агент и настройки ntfy не идут в командную строку") {
        let r = await runTool("/bin/cat", [], input: Data("binary-bytes".utf8))
        checkEqual(r.out, "binary-bytes")
    }

    await test("адрес сервера: IP как есть, имя — через резолвер") {
        let ip = await HostAddresses.resolve("127.0.0.1")
        checkEqual(ip, ["127.0.0.1"])
        let local = await HostAddresses.resolve("localhost")
        check(local.contains("127.0.0.1") || local.contains("::1"), "\(local)")
    }

    await test("история визитов переживает перезапуск: сохраняется и читается по серверу") {
        let store = ScanStore(directory: tempDir("store"))
        let id = UUID()
        var snap = ScanStore.Snapshot()
        snap.since = 42
        snap.hits = [hit(1000, "185.224.228.17", 22)]
        snap.notify = false
        store.save(id, snap)
        let back = store.load(id)
        checkEqual(back.since, 42)
        checkEqual(back.hits.first?.ip, "185.224.228.17")
        checkEqual(back.notify, false)
        store.remove(id)
        checkEqual(store.load(id).hits.count, 0)
    }

    await test("уведомление о РКН: о новом визите — да, о накопленных при первом опросе — нет") {
        var events = #"{"now":1796415900,"events":[[1796415000,"185.224.228.17",22,"tcp","rkn","drop","",""]]}"#
        let (m, _, ses) = monitor { c in
            if case .events = c { return ProcResult(code: 0, out: events) }
            return ProcResult(code: 0, out: statusJSON)
        }
        defer { withExtendedLifetime(ses) {} }
        var notified: [ScanVisit] = []
        ScannerMonitor.onRKNVisit = { _, v in notified.append(v) }
        defer { ScannerMonitor.onRKNVisit = nil }
        await m.refresh()
        checkEqual(notified.count, 0, "первый опрос приносит историю — это не новость")
        let now = Int(Date().timeIntervalSince1970)
        events = #"{"now":\#(now),"events":[[\#(now - 5),"185.224.229.9",443,"tcp","rkn","web","",""]]}"#
        await m.sync()
        checkEqual(notified.count, 1)
        checkEqual(notified.first?.addresses, ["185.224.229.9"])
        checkEqual(m.unseenRKN, 2, "раздел не открыт — оба визита непросмотрены")
        m.markSeen()
        checkEqual(m.unseenRKN, 0)
    }

    await test("«только логировать»: сервер отказал — переключатель возвращается назад") {
        let (m, _, ses) = monitor { c in
            if case .watch = c { return ProcResult(code: 1, out: "XPS_ERROR nft: boom") }
            return ProcResult(code: 0, out: statusJSON)
        }
        defer { withExtendedLifetime(ses) {} }
        await m.refresh()
        await m.setWatch(.rkn, true)
        checkEqual(m.status.sources[.rkn]?.watch, false)
        checkEqual(ses.toast?.isError, true)
    }

    await test("удаление агента стирает и историю на этом Mac") {
        var installed = true
        let now = Int(Date().timeIntervalSince1970)
        let (m, _, ses) = monitor { c in
            if case .uninstall = c { installed = false }
            if case .events = c {
                return ProcResult(code: 0, out: #"{"now":\#(now),"events":[[\#(now - 60),"1.2.3.4",22,"tcp","scan","drop","",""]]}"#)
            }
            return ProcResult(code: 0, out: installed ? statusJSON : #"{"installed":false}"#)
        }
        defer { withExtendedLifetime(ses) {} }
        await m.refresh()
        check(!m.visits.isEmpty)
        await m.uninstall()
        checkEqual(m.phase, .notInstalled)
        check(m.visits.isEmpty)
    }

    await test("управление для ИИ: состояние агента, режим с проверкой значения, удаление только с согласия человека") {
        let (ses, _, s) = await readySession()
        defer { ses.shutdown() }
        var current = statusJSON
        ses.remote = { c in
            if case .scanner(.set(.web, false)) = c { current = current.replacingOccurrences(of: #""web":true"#, with: #""web":false"#) }
            if case .scanner(.events) = c { return ProcResult(code: 0, out: #"{"now":1,"events":[]}"#) }
            return ProcResult(code: 0, out: current)
        }
        let store = ServerStore(load: false, defaults: UserDefaults(suiteName: "xpanel.tests.scan.\(UUID().uuidString)")!)
        store.upsert(s)
        let tunnels = TunnelManager()
        tunnels.tunnel(for: store.servers[0]).attachPreview(ses)
        func rpc(_ api: ControlAPI, _ method: String, _ params: [String: Any]) async -> JSON {
            let req = try! JSONSerialization.data(withJSONObject: ["id": 1, "method": method, "params": params])
            return JSON.parse(await api.respond(req)) ?? .null
        }
        let api = ControlAPI(store: store, tunnels: tunnels, confirm: { _, _, _ in false })
        let st = await rpc(api, "scanner_status", ["server": s.id.uuidString])
        checkEqual(st["result"]["installed"].bool, true)
        checkEqual(st["result"]["mode"].str, "protect")
        let bad = await rpc(api, "scanner_set", ["server": s.id.uuidString, "mode": "nuke"])
        checkEqual(bad["error"]["code"].str, "invalid")
        let strict = await rpc(api, "scanner_set", ["server": s.id.uuidString, "mode": "strict"])
        checkEqual(strict["result"]["mode"].str, "strict")
        let declined = await rpc(api, "scanner_uninstall", ["server": s.id.uuidString])
        checkEqual(declined["error"]["code"].str, "declined", "без согласия человека агент не удаляется")
    }

    await test("версия агента в приложении совпадает с Go-исходником") {
        let src = try String(contentsOfFile: "Tools/scanwatch/main.go", encoding: .utf8)
        check(src.contains("version   = \(ScanAgent.version)"), "Tools/scanwatch/main.go: version")
    }
}
