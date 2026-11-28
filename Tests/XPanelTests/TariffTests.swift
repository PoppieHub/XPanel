import Foundation

@testable import XPanelCore

@MainActor
func tariffTests() async {
    suite("Подписка")
    await test("адрес подписки собирается как в 3x-ui") {
        var s = SubscriptionSettings()
        s.enabled = true; s.port = 2096; s.path = "/sub/"; s.https = true
        checkEqual(s.url(subId: "abc", host: "203.0.113.5"), "https://203.0.113.5:2096/sub/abc")
        s.domain = "sub.example.com"
        checkEqual(s.url(subId: "abc", host: "203.0.113.5"), "https://sub.example.com:2096/sub/abc", "домен важнее IP")
        s.port = 443
        checkEqual(s.url(subId: "abc", host: "x"), "https://sub.example.com/sub/abc", "стандартный порт не пишется")
        s.https = false; s.port = 80; s.path = "feed"
        checkEqual(s.url(subId: "abc", host: "x"), "http://sub.example.com/feed/abc")
        s.uri = "https://cdn.example.com/s"
        checkEqual(s.url(subId: "abc", host: "x"), "https://cdn.example.com/s/abc", "subURI важнее всего")
        s.domain = ""; s.uri = ""; s.port = 2096
        checkEqual(s.url(subId: "abc", host: "2001:db8::1"), "http://[2001:db8::1]:2096/feed/abc")
        check(s.url(subId: "", host: "x") == nil, "без subId подписки нет")
        s.enabled = false
        check(s.url(subId: "abc", host: "x") == nil, "выключена в панели")
    }
    await test("JSON и Clash только когда включены") {
        let j = JSON.parse(
            jsonData([
                "subEnable": true, "subPort": 2096, "subPath": "/sub/", "subJsonEnable": true,
                "subJsonPath": "/json/", "subClashEnable": false, "subClashPath": "/clash/",
            ]))!
        let s = SubscriptionSettings(j)
        checkEqual(s.jsonURL(subId: "a", host: "h"), "http://h:2096/json/a")
        check(s.clashURL(subId: "a", host: "h") == nil)
    }

    suite("Тарифы")
    await test("строки «Кому» удаляются вместе со своим id, последняя остаётся") {
        let m = AccessPanelModel()
        m.people = ["anna"]
        m.addPerson(); m.people[1] = "boris"
        m.addPerson(); m.people[2] = "vera"
        let ids = m.rowIDs
        m.removePerson(at: 0)
        checkEqual(m.people, ["boris", "vera"])
        checkEqual(m.rowIDs, Array(ids.dropFirst()), "у оставшихся строк те же id — поля не путают состояние")
        m.removePerson(at: 0); m.removePerson(at: 0)
        checkEqual(m.people, ["vera"], "единственную строку не удалить")
        checkEqual(m.rowIDs.count, 1)
    }
    await test("стартовые тарифы на все включённые инбаунды и сохранение") {
        let name = "xpanel.tests.tariffs.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        TariffStore.defaults = d
        defer { TariffStore.defaults = UserDefaults(suiteName: "xpanel.tests.tariffs")! }
        let inbounds = FakePanel(v3: true).inbounds.map { Inbound(JSON.parse(jsonData($0))!) }
        let server = UUID()
        let list = TariffStore.tariffs(server, inbounds: inbounds)
        checkEqual(list.map(\.name), ["Без ограничений", "Пробный"])
        checkEqual(list[0].inboundIds, [1, 3], "выключенный инбаунд не входит")
        checkEqual(list[1].limitGB, 10); checkEqual(list[1].days, 7)
        var t = list[1]; t.name = "Неделя"; t.inboundIds = [3, 99]
        TariffStore.save([t], server: server)
        checkEqual(TariffStore.tariffs(server, inbounds: inbounds).first?.inboundIds, [3], "удалённые инбаунды отбрасываются")
        checkEqual(TariffStore.load(UUID())?.count, nil, "у другого сервера свои тарифы")
    }
    await test("тариф → запрос на выдачу и описание") {
        let t = Tariff(name: "Семья", inboundIds: [1, 3], limitGB: 100, days: 30, startOnFirstUse: true, limitIp: 3)
        let r = t.request(people: ["мама"])
        checkEqual(r.inboundIds, [1, 3]); checkEqual(r.totalBytes, 107_374_182_400)
        checkEqual(r.expiryTime(), -30 * 86_400_000); checkEqual(r.limitIp, 3); checkEqual(r.names, ["мама"])
        checkEqual(t.terms, "100 ГБ, 30 дней с первого подключения, 3 устройства")
        let free = Tariff(name: "Без", inboundIds: [1])
        checkEqual(free.request(people: ["x"]).expiryTime(), 0)
        checkEqual(free.terms, "без лимита трафика, бессрочно")
    }

    await test("стартовые тарифы: название по языку интерфейса, своё — как ввели") {
        var t = Tariff(name: "Unlimited", inboundIds: [1], starter: .unlimited)
        checkEqual(t.title, L("service.tariff.unlimited"), "создан на другом языке — показываем на текущем")
        var e = t.forEditing()
        e.finishEditing()
        checkEqual(e.starter, .unlimited, "не переименовали — остаётся стартовым")
        t.name = " Семья "
        t.finishEditing()
        checkEqual(t.starter, nil)
        checkEqual(t.title, "Семья")
        let old = try JSONDecoder().decode(
            Tariff.self,
            from: Data(
                #"{"id":"\#(UUID().uuidString)","name":"Мой","inboundIds":[1],"limitGB":0,"days":0,"startOnFirstUse":true,"limitIp":0}"#
                    .utf8))
        checkEqual(old.title, "Мой", "старые сохранённые тарифы читаются")
    }
    await test("дата: порядок дня и месяца по языку интерфейса") {
        checkEqual(Fmt.date.dateFormat, "d MMM yyyy")
        let en = Bundle(path: L10n.bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("en.lproj").path)
        checkEqual(en.map { String(localized: "fmt.dateFormat", bundle: $0) }, "MMM d, yyyy")
    }

    suite("Продление")
    await test("срок: от окончания, от сегодня, для ещё не начатого") {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let nowMs: Int64 = 1_000_000_000
        let day: Int64 = 86_400_000
        checkEqual(Renewal.extend(expiry: nowMs + 5 * day, days: 30, now: now), nowMs + 35 * day, "ещё действует — от окончания")
        checkEqual(Renewal.extend(expiry: nowMs - 5 * day, days: 30, now: now), nowMs + 30 * day, "истёк — от сегодня")
        checkEqual(Renewal.extend(expiry: 0, days: 30, now: now), nowMs + 30 * day, "был бессрочным — 30 дней от сегодня")
        checkEqual(Renewal.extend(expiry: -7 * day, days: 30, now: now), -37 * day, "срок с первого подключения растёт")
        checkEqual(Renewal.extend(expiry: 123, days: 0, now: now), 123)
    }
    await test("трафик: прибавка к лимиту, без лимита остаётся без лимита") {
        checkEqual(Renewal.addTraffic(total: 1_073_741_824, gb: 10), 11 * 1_073_741_824)
        checkEqual(Renewal.addTraffic(total: 0, gb: 10), 0)
    }
    await test("продление через панель: меняет срок и трафик, остальное у клиента сохраняется") {
        let (ses, fake, s) = await readySession()
        defer { ses.shutdown() }
        let anna = ses.clients[0]
        let ok = await ses.renew(anna, days: 30, addGB: 50)
        check(ok)
        let b = MockURL.requests("panel/api/clients/update/anna").last?.json ?? [:]
        checkEqual((b["totalGB"] as? NSNumber)?.int64Value, 10_737_418_240 + 50 * 1_073_741_824)
        check(((b["expiryTime"] as? NSNumber)?.int64Value ?? 0) > Int64(Date().timeIntervalSince1970 * 1000) + 29 * 86_400_000)
        check(b["uuid"] == nil && b["password"] == nil && b["id"] == nil, "ключи протоколов не передаём")
        // 3x-ui 3.11 заменяет клиента целиком: без полного тела клиент отключался и терял лимиты
        let after = fake.clientsV3[0]
        checkEqual(after["enable"] as? Bool, true)
        checkEqual(after["limitIp"] as? Int, 2)
        checkEqual((after["tgId"] as? NSNumber)?.intValue, 12_345)
        checkEqual(after["reset"] as? Int, 30)
        checkEqual(after["limitHwid"] as? Int, 3)
        checkEqual(after["group"] as? String, "family")
        checkEqual(after["flow"] as? String, "xtls-rprx-vision")
        checkEqual(after["subId"] as? String, "sub1")
        let ok3 = await ses.renew(ses.clients[0], addGB: 5)
        check(ok3)
        check(((fake.clientsV3[0]["expiryTime"] as? NSNumber)?.int64Value ?? 0) > 0, "+ГБ не стирает срок")
        check(EventLog.shared.entries(s.id).contains { $0.text.hasPrefix("Продлён anna: +30 дней, +50 ГБ") })
        let ok2 = await ses.renew(anna, resetTraffic: true); check(ok2)
        checkEqual(MockURL.requests("panel/api/clients/resetTraffic/anna").count, 1)
    }
    await test("вкл/выкл не теряет срок «с первого подключения» и точный лимит трафика") {
        let (ses, fake, _) = await readySession()
        defer { ses.shutdown() }
        fake.clientsV3[0]["expiryTime"] = -7 * 86_400_000
        fake.clientsV3[0]["totalGB"] = 10_737_418_241
        await ses.refreshData(silent: true)
        let ok = await ses.setClient(ses.clients[0], enabled: false)
        check(ok)
        checkEqual((fake.clientsV3[0]["expiryTime"] as? NSNumber)?.int64Value, -7 * 86_400_000)
        checkEqual((fake.clientsV3[0]["totalGB"] as? NSNumber)?.int64Value, 10_737_418_241)
        checkEqual(fake.clientsV3[0]["enable"] as? Bool, false)
    }
    await test("имя для выдачи: пробел и обратная косая черта не принимаются, как в 3x-ui") {
        let r = IssueRequest(people: ["ok-name", "with space", "a\\b", "таб\tименем"])
        checkEqual(Set(r.problems().keys), [1, 2, 3])
    }
    await test("тариф «с первого подключения» к ещё не подключавшемуся: срок отложен, клиент включён") {
        let c = PanelClient.fromV3(
            JSON.parse(Data(#"{"email":"bob","enable":false,"totalGB":0,"expiryTime":0,"traffic":{"up":0,"down":0}}"#.utf8))!)
        let t = Tariff(name: "Пробный", inboundIds: [1], limitGB: 10, days: 7, startOnFirstUse: true, limitIp: 1)
        let d = Renewal.apply(t, to: c)
        checkEqual(d.expiryMs, -7 * 86_400_000)
        check(d.enable)
        var used = c
        used.up = 5
        check(Renewal.apply(t, to: used).expiryMs > 0, "уже подключался — срок от сегодня")
    }
    await test("применить тариф к клиенту") {
        let (ses, _, _) = await readySession()
        defer { ses.shutdown() }
        let t = Tariff(name: "Неделя", inboundIds: [3], limitGB: 10, days: 7, startOnFirstUse: false, limitIp: 1)
        let ok = await ses.applyTariff(t, to: ses.clients[0]); check(ok)
        let b = MockURL.requests("panel/api/clients/update/anna").last?.json ?? [:]
        checkEqual((b["totalGB"] as? NSNumber)?.int64Value, 10_737_418_240)
        checkEqual(b["limitIp"] as? Int, 1)
        checkEqual(MockURL.requests("panel/api/clients/anna/attach").last?.json["inboundIds"] as? [Int], [3])
        checkEqual(MockURL.requests("panel/api/clients/anna/detach").last?.json["inboundIds"] as? [Int], [1])
    }
    await test("настройки подписки читаются из панели") {
        let (ses, _, _) = await readySession()
        defer { ses.shutdown() }
        let s = await ses.loadSubscription()
        checkEqual(s?.url(subId: "sub1", host: ses.shareHost), "https://sub.example.com:2096/sub/sub1")
        checkEqual(s?.jsonURL(subId: "sub1", host: ses.shareHost), "https://sub.example.com:2096/json/sub1")
    }
}

@MainActor
func readySession() async -> (PanelSession, FakePanel, Server) {
    let fake = FakePanel(v3: true); fake.install(basePath: "/secret/")
    var s = Server(); s.host = "xpanel-test.invalid"; s.localPort = 28100; s.panelPath = "/secret/"; s.panelUser = "admin"
    Secrets.set("secret", account: s.panelPasswordAccount)
    let ses = PanelSession(
        server: s, host: ResolvedHost(hostname: "203.0.113.5", port: 22, knownHostsFiles: []),
        api: PanelAPI(base: s.panelURL, configuration: MockURL.config()))
    await ses.signIn()
    ses.stopPolling()
    return (ses, fake, s)
}
