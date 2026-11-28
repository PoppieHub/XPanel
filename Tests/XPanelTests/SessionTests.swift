import Foundation

@testable import XPanelCore

@MainActor
func sessionTests() async {
    func makeServer(path: String = "/secret/", auth: Server.PanelAuth = .password) -> Server {
        var s = Server(); s.host = "xpanel-test.invalid"; s.localPort = 28100; s.panelPath = path
        s.panelAuth = auth; s.panelUser = "admin"
        return s
    }
    func session(_ s: Server) -> PanelSession {
        PanelSession(
            server: s, host: ResolvedHost(hostname: "203.0.113.5", port: 22, knownHostsFiles: []),
            api: PanelAPI(base: s.panelURL, configuration: MockURL.config()))
    }
    func ready(v3: Bool = true, configure: (FakePanel) -> Void = { _ in }) async -> (PanelSession, FakePanel, Server) {
        let fake = FakePanel(v3: v3); configure(fake); fake.install(basePath: "/secret/")
        let s = makeServer()
        Secrets.set("secret", account: s.panelPasswordAccount)
        let ses = session(s)
        await ses.signIn()
        ses.stopPolling()
        return (ses, fake, s)
    }

    suite("Опрос панели")
    await test("окно видно, но в фокусе другое приложение — статус всё равно раз в 2 с") {
        checkEqual(PanelSession.pollInterval(screenOpen: true, windowVisible: true), 2)
        checkEqual(PanelSession.pollInterval(screenOpen: true, windowVisible: false), 30, "окно свёрнуто или закрыто другими")
        checkEqual(PanelSession.pollInterval(screenOpen: false, windowVisible: true), 30, "открыт другой сервер")
    }

    suite("Сессия панели 3.x")
    await test("вход по паролю: данные загружены, версия определена") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        checkEqual(ses.phase, .ready)
        check(ses.isV3)
        checkEqual(ses.inbounds.map(\.id), [1, 2, 3])
        checkEqual(ses.clients.map(\.email), ["anna"])
        check(ses.onlines.contains("anna"))
        checkEqual(ses.lastOnline["anna"].map { Int($0.timeIntervalSince1970) }, 1_700_000_000, "миллисекунды → секунды")
        checkEqual(ses.status?.xrayVersion, "26.1.1")
        check(ses.history.count >= 1)
        check(MockURL.requests("panel/api/clients/onlines").allSatisfy { $0.headers["X-CSRF-Token"] == "csrf-token-1" })
    }
    await test("вход по API-токену") {
        let fake = FakePanel(v3: true); fake.token = "tok"; fake.install(basePath: "/secret/")
        let s = makeServer(auth: .token)
        Secrets.set("tok", account: s.panelTokenAccount)
        let ses = session(s)
        await ses.signIn(); ses.stopPolling()
        defer { ses.shutdown() }
        checkEqual(ses.phase, .ready, "токен должен работать")
        check(MockURL.log.filter { $0.path.hasPrefix("panel/api") }.allSatisfy { $0.headers["Authorization"] == "Bearer tok" })
        check(MockURL.requests("login").isEmpty, "с токеном пароль не нужен")
    }
    await test("без сохранённого пароля — форма входа, запросов входа нет") {
        FakePanel(v3: true).install(basePath: "/secret/")
        var s = makeServer(); s.panelUser = ""
        let ses = session(s)
        await ses.signIn()
        checkEqual(ses.phase, .needsCredentials(nil))
        check(MockURL.requests("login").isEmpty)
    }
    await test("неверный пароль → форма с понятной ошибкой") {
        let fake = FakePanel(v3: true); fake.install(basePath: "/secret/")
        let s = makeServer()
        let ses = session(s)
        await ses.signIn(user: "admin", password: "wrong")
        checkEqual(ses.phase, .needsCredentials("Wrong username or password"))
        check(Secrets.get(account: s.panelPasswordAccount) != "wrong", "неверный пароль не сохраняется")
    }
    await test("двухфакторный вход: неверный код, затем верный") {
        let fake = FakePanel(v3: true); fake.twoFactor = true; fake.install(basePath: "/secret/")
        let s = makeServer()
        let ses = session(s)
        await ses.signIn(user: "admin", password: "secret")
        checkEqual(ses.phase, .needsOTP(nil))
        await ses.submitOTP("000000")
        checkEqual(ses.phase, .needsOTP("Invalid 2FA code"))
        await ses.submitOTP("123456")
        ses.stopPolling()
        defer { ses.shutdown() }
        checkEqual(ses.phase, .ready)
        checkEqual(MockURL.requests("login").last?.json["twoFactorCode"] as? String, "123456")
        checkEqual(Secrets.get(account: s.panelPasswordAccount), "secret", "пароль сохранён после успешного входа")
    }
    await test("панель не отвечает через туннель → понятная ошибка") {
        MockURL.reset(basePath: "/secret/")
        MockURL.handler = { _ in MockURL.Resp(fail: .cannotConnectToHost) }
        let s = makeServer()
        Secrets.set("secret", account: s.panelPasswordAccount)
        let ses = session(s)
        await ses.signIn()
        if case .failed(let m) = ses.phase { check(m.contains("не отвечает"), m) } else { check(false, "\(ses.phase)") }
    }
    await test("путь «/», панели там нет и путь не узнать → понятная ошибка") {
        MockURL.reset(basePath: "/")
        MockURL.handler = { _ in MockURL.status(404) }
        let s = makeServer(path: "/")
        Secrets.set("secret", account: s.panelPasswordAccount)
        let ses = session(s)
        var detected: String?
        ses.onPathDetected = { detected = $0 }
        await ses.signIn()
        if case .failed(let m) = ses.phase { check(m.contains("не найдена"), m) } else { check(false, "\(ses.phase)") }
        check(detected == nil)
    }
    await test("сессия истекла → автоматический повторный вход") {
        let (ses, fake, _) = await ready()
        defer { ses.shutdown() }
        fake.loggedIn = false
        await ses.refreshStatus()
        try await Task.sleep(nanoseconds: 300_000_000)
        ses.stopPolling()
        checkEqual(ses.phase, .ready)
        checkEqual(MockURL.requests("login").count, 2)
    }

    suite("Действия 3.x")
    await test("добавление клиента: правильное тело запроса") {
        let (ses, _, s) = await ready()
        defer { ses.shutdown() }
        var d = ClientDraft()
        d.email = "neo"; d.inboundIds = [1]; d.limitGB = 10; d.flow = "xtls-rprx-vision"; d.limitIp = 3; d.comment = "ноутбук"
        let ok0 = await ses.addClient(d); check(ok0)
        let body = MockURL.requests("panel/api/clients/add").last?.json ?? [:]
        let c = body["client"] as? [String: Any] ?? [:]
        checkEqual(body["inboundIds"] as? [Int], [1])
        checkEqual(c["email"] as? String, "neo")
        checkEqual((c["totalGB"] as? NSNumber)?.int64Value, 10_737_418_240)
        checkEqual(c["flow"] as? String, "xtls-rprx-vision")
        checkEqual(c["limitIp"] as? Int, 3)
        checkEqual(c["comment"] as? String, "ноутбук")
        checkEqual((c["subId"] as? String)?.count, 16)
        check(c["password"] == nil && c["method"] == nil, "секреты протоколов генерирует сервер")
        checkEqual(ses.toast?.text, "Клиент добавлен: neo")
        check(EventLog.shared.entries(s.id).contains { $0.text == "Клиент добавлен: neo" && $0.level == .success })
    }
    await test("добавление без выбранного инбаунда не отправляется") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        var d = ClientDraft(); d.inboundIds = []
        let ok1 = await ses.addClient(d); check(!ok1)
        check(MockURL.requests("panel/api/clients/add").isEmpty)
        checkEqual(ses.toast?.isError, true)
    }
    await test("flow не отправляется для инбаундов без его поддержки") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        var d = ClientDraft(); d.email = "t"; d.inboundIds = [2]; d.flow = "xtls-rprx-vision"
        _ = await ses.addClient(d)
        let c = MockURL.requests("panel/api/clients/add").last?.json["client"] as? [String: Any] ?? [:]
        check(c["flow"] == nil)
    }
    await test("изменение клиента: обновление, привязка и отвязка инбаундов") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        let anna = ses.clients[0]
        var d = ClientDraft(anna)
        d.inboundIds = [2]; d.enable = false
        let ok2 = await ses.updateClient(anna, d); check(ok2)
        let upd = MockURL.requests("panel/api/clients/update/anna").last?.json ?? [:]
        checkEqual(upd["enable"] as? Bool, false)
        checkEqual(MockURL.requests("panel/api/clients/anna/attach").last?.json["inboundIds"] as? [Int], [2])
        checkEqual(MockURL.requests("panel/api/clients/anna/detach").last?.json["inboundIds"] as? [Int], [1])
    }
    await test("удаление и сброс трафика клиента; имя кодируется в пути") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        var c = ses.clients[0]; c.email = "a b/c"
        await ses.delete(c)
        check(MockURL.log.contains { $0.path == "panel/api/clients/del/a%20b%2Fc" }, "\(MockURL.log.map(\.path).suffix(3))")
        await ses.resetTraffic(ses.clients[0])
        checkEqual(MockURL.requests("panel/api/clients/resetTraffic/anna").count, 1)
    }
    await test("включение инбаунда: setEnable, а если его нет — полный update") {
        let (ses, fake, _) = await ready()
        defer { ses.shutdown() }
        await ses.setInbound(ses.inbounds[0], enabled: false)
        checkEqual(MockURL.requests("panel/api/inbounds/setEnable/1").last?.json["enable"] as? Bool, false)
        fake.setEnableMissing = true
        await ses.setInbound(ses.inbounds[0], enabled: true)
        let u = MockURL.requests("panel/api/inbounds/update/1").last?.json ?? [:]
        checkEqual(u["enable"] as? Bool, true)
        check(u["settings"] is String)
    }
    await test("ссылки: от панели по subId, только этого клиента") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        let links = await ses.links(for: ses.clients[0])
        checkEqual(links, ["vless://u@h:443?type=tcp#Reality-anna"])
    }
    await test("ссылки: без subId собираются локально на публичный IP") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        var c = ses.clients[0]; c.subId = ""
        let links = await ses.links(for: c)
        checkEqual(links.count, 1)
        check(links.first?.contains("@203.0.113.5:443") == true, "\(links)")
        check(links.first?.contains("pbk=PUBKEY") == true)
    }
    await test("дублирование инбаунда: настройки как есть, без клиентов") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        var d = InboundBuilder.draft(copying: ses.inbounds[0])
        d.remark = "Reality NL"
        let ok = await ses.duplicateInbound(d); check(ok)
        let add = MockURL.requests("panel/api/inbounds/add").last?.json ?? [:]
        checkEqual(add["protocol"] as? String, "vless"); checkEqual(add["port"] as? Int, 443, "порт как у основы")
        checkEqual(add["remark"] as? String, "Reality NL")
        let stream = JSON.parse(Data((add["streamSettings"] as? String ?? "").utf8))
        checkEqual(stream, ses.inbounds[0].stream, "streamSettings переданы без изменений")
        checkEqual(JSON.parse(Data((add["settings"] as? String ?? "").utf8))?["clients"].array.count, 0)
        checkEqual(JSON.parse(Data((add["settings"] as? String ?? "").utf8))?["decryption"].str, "none")
        check(MockURL.requests("panel/api/clients/add").isEmpty)
    }
    await test("дублирование Hysteria2 и битый JSON") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        let hy = ses.inbounds.first { $0.proto == "hysteria" }!
        let ok = await ses.duplicateInbound(InboundBuilder.draft(copying: hy)); check(ok)
        let add = MockURL.requests("panel/api/inbounds/add").last?.json ?? [:]
        checkEqual(add["protocol"] as? String, "hysteria")
        checkEqual(JSON.parse(Data((add["streamSettings"] as? String ?? "").utf8))?["tlsSettings"]["serverName"].str, "fi.example.com")
        var bad = InboundBuilder.draft(copying: hy); bad.stream = "{ не json"
        let ok2 = await ses.duplicateInbound(bad); check(!ok2)
        checkEqual(MockURL.requests("panel/api/inbounds/add").count, 1, "битый JSON не отправлен")
        checkEqual(ses.toast?.isError, true)
    }
    await test("совпадающий порт — предупреждение, а не запрет (TCP+UDP, ноды)") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        let d = InboundBuilder.draft(copying: ses.inbounds[0])
        check(InboundBuilder.validate(d) == nil)
        let w = InboundBuilder.portWarning(d, others: ses.inbounds)
        check(w?.contains("Reality") == true && w?.contains("TCP") == true, w ?? "")
        check(w?.contains("hysteria2") == false, "Hysteria2 на 443 — UDP, с TCP не конфликтует: \(w ?? "")")
        var hy = InboundBuilder.draft(copying: ses.inbounds.first { $0.proto == "hysteria" }!)
        let hw = InboundBuilder.portWarning(hy, others: ses.inbounds)
        check(hw?.contains("hysteria2") == true && hw?.contains("UDP") == true && hw?.contains("Reality") == false, hw ?? "")
        hy.port = 12345
        check(InboundBuilder.portWarning(hy, others: ses.inbounds) == nil)
        var local = d
        local.listen = "127.0.0.2"
        var other = ses.inbounds.first { $0.proto == "vless" }!
        other.listen = "127.0.0.1"
        check(InboundBuilder.portWarning(local, others: [other]) == nil, "разные адреса прослушивания — не конфликт")
        let kcp = Inbound(JSON.parse(Data(#"{"id":9,"protocol":"vless","port":443,"streamSettings":{"network":"kcp"}}"#.utf8))!)
        check(InboundBuilder.portWarning(d, others: [kcp]) == nil, "mKCP — UDP")
        let ss = Inbound(JSON.parse(Data(#"{"id":8,"protocol":"shadowsocks","port":443,"settings":{"network":"tcp,udp"}}"#.utf8))!)
        hy.port = 443
        check(InboundBuilder.portWarning(hy, others: [ss]) != nil, "Shadowsocks tcp,udp занимает и UDP")
    }
    await test("изменение настроек инбаунда не теряет клиентов") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        let ib = ses.inbounds[0]
        var d = ses.editDraft(for: ib)
        check(((InboundBuilder.object(d.settings)?["clients"] as? [Any]) ?? [1]).isEmpty, "клиенты в редакторе скрыты")
        d.remark = "Reality NL"; d.port = 2443
        var stream = InboundBuilder.object(d.stream)!
        var rs = stream["realitySettings"] as! [String: Any]; rs["serverNames"] = ["new.example.com"]; stream["realitySettings"] = rs
        d.stream = InboundBuilder.pretty(stream)
        let ok = await ses.updateInbound(ib, d); check(ok)
        let u = MockURL.requests("panel/api/inbounds/update/1").last?.json ?? [:]
        checkEqual(u["remark"] as? String, "Reality NL"); checkEqual(u["port"] as? Int, 2443)
        checkEqual(JSON.parse(Data((u["settings"] as? String ?? "").utf8))?["clients"][0]["email"].str, "anna", "клиенты на месте")
        checkEqual(
            JSON.parse(Data((u["streamSettings"] as? String ?? "").utf8))?["realitySettings"]["serverNames"][0].str, "new.example.com")
    }

    suite("Генератор подключений")
    await test("список людей: пустые строки пропускаются, ошибки у конкретной строки") {
        var r = IssueRequest(); r.people = ["мама", "  папа ", "", "anna", "мама", "a/b", "c\nd"]
        checkEqual(r.names, ["мама", "папа", "anna", "мама", "a/b", "c\nd"])
        let p = r.problems()
        checkEqual(p[4], "Повторяется в списке")
        checkEqual(p[5], "Нельзя использовать пробелы, «/», «\\» и перенос строки")
        checkEqual(p[6], "Нельзя использовать пробелы, «/», «\\» и перенос строки")
        check(p[3] == nil, "существующий клиент — не ошибка, а продление")
        checkEqual(r.renewals(existing: ["anna", "bob"]), ["anna"])
    }
    await test("ошибка в списке людей: имя и текст как есть, без смены регистра") {
        let (ses, _, _) = await readySession()
        defer { ses.shutdown() }
        var r = IssueRequest(); r.inboundIds = [1]; r.people = ["vpn", "vpn"]
        let out = await ses.issue(r)
        check(out.isEmpty)
        checkEqual(ses.toast?.text, "vpn: Повторяется в списке")
    }
    await test("поля продления: «с первого подключения» только для ещё не подключавшихся") {
        var r = IssueRequest(); r.days = 30; r.limitGB = 50; r.limitIp = 2
        let now = Date(timeIntervalSince1970: 1_000)
        checkEqual((r.renewalFields(usedBytes: 0, now: now)["expiryTime"] as? Int64), -30 * 86_400_000)
        checkEqual((r.renewalFields(usedBytes: 5, now: now)["expiryTime"] as? Int64), (1_000 + 30 * 86_400) * 1000)
        checkEqual((r.renewalFields(usedBytes: 5, now: now)["totalGB"] as? Int64), 50 * 1_073_741_824)
        checkEqual(r.renewalFields(usedBytes: 5)["enable"] as? Bool, true)
        r.limitDays = false
        checkEqual((r.renewalFields(usedBytes: 5)["expiryTime"] as? Int64), 0)
    }
    await test("свободные имена для новых строк") {
        checkEqual(IssueRequest.freeNames(3, existing: ["user-2"]), ["user-1", "user-3", "user-4"])
        checkEqual(IssueRequest.freeNames(0, existing: []), [])
    }
    await test("срок: с первого подключения — отрицательный, с сегодня — дата") {
        var r = IssueRequest(); r.days = 30
        checkEqual(r.expiryTime(), -30 * 86_400_000)
        r.startOnFirstUse = false
        checkEqual(r.expiryTime(now: Date(timeIntervalSince1970: 1_000)), (1_000 + 30 * 86_400) * 1000)
        r.limitDays = false
        checkEqual(r.expiryTime(), 0)
        r.limitGB = 2
        checkEqual(r.totalBytes, 2_147_483_648)
    }
    await test("пачка клиентов на VLESS + Hysteria2: одним запросом, обе ссылки каждому") {
        let (ses, _, s) = await ready()
        defer { ses.shutdown() }
        var r = IssueRequest(); r.inboundIds = [1, 3]; r.people = ["fam-1", "fam-2"]; r.limitGB = 100; r.days = 30; r.limitIp = 2
        let res = await ses.issue(r)
        let body =
            (try? JSONSerialization.jsonObject(with: MockURL.requests("panel/api/clients/bulkCreate").last?.body ?? Data()))
            as? [[String: Any]] ?? []
        checkEqual(body.count, 2, "один запрос на всех")
        checkEqual(body.first?["inboundIds"] as? [Int], [1, 3])
        let c = body.first?["client"] as? [String: Any] ?? [:]
        checkEqual(c["email"] as? String, "fam-1")
        checkEqual((c["totalGB"] as? NSNumber)?.int64Value, 107_374_182_400)
        checkEqual((c["expiryTime"] as? NSNumber)?.int64Value, -30 * 86_400_000)
        checkEqual(c["limitIp"] as? Int, 2)
        checkEqual(c["flow"] as? String, "xtls-rprx-vision", "flow унаследован у клиента этого инбаунда")
        check(c["id"] == nil && c["password"] == nil && c["auth"] == nil, "секреты протоколов генерирует панель")
        checkEqual(res.map(\.email), ["fam-1", "fam-2"])
        check(res.allSatisfy { $0.error == nil && $0.links.count == 2 }, "\(res)")
        check(res.first?.links.contains { $0.hasPrefix("hysteria2://") } == true)
        check(EventLog.shared.entries(s.id).contains { $0.text.hasPrefix("Выдан доступ: 2 из 2") })
        checkEqual(ses.toast?.text, "Готово: выдано 2")
    }
    await test("без bulkCreate — по одному; без flow, если его нет у инбаунда") {
        let (ses, fake, _) = await ready()
        defer { ses.shutdown() }
        fake.bulkMissing = true
        var r = IssueRequest(); r.inboundIds = [3]; r.people = ["a", "b"]
        let res = await ses.issue(r)
        checkEqual(MockURL.requests("panel/api/clients/add").count, 2)
        checkEqual((MockURL.requests("panel/api/clients/add").first?.json["client"] as? [String: Any])?["flow"] as? String, nil)
        checkEqual(res.map { $0.links.count }, [1, 1])
    }
    await test("ничего не создаётся без инбаунда или имён") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        var r = IssueRequest(); r.inboundIds = []; r.people = ["x"]
        var res = await ses.issue(r); check(res.isEmpty)
        r.inboundIds = [1]; r.people = ["", " "]
        res = await ses.issue(r); check(res.isEmpty, "пустой список")
        r.people = ["a/b"]
        res = await ses.issue(r); check(res.isEmpty, "недопустимое имя")
        check(MockURL.requests("panel/api/clients/bulkCreate").isEmpty)
    }
    await test("одна выдача: новый клиент создаётся, существующий продлевается") {
        let (ses, _, s) = await readySession()
        defer { ses.shutdown() }
        var r = IssueRequest(); r.inboundIds = [1, 3]; r.people = ["new-one", "anna"]; r.limitGB = 100; r.days = 30
        let res = await ses.issue(r)
        checkEqual(res.map(\.email), ["new-one", "anna"])
        check(res.allSatisfy { $0.error == nil }, "\(res)")
        let bulk =
            (try? JSONSerialization.jsonObject(with: MockURL.requests("panel/api/clients/bulkCreate").last?.body ?? Data()))
            as? [[String: Any]] ?? []
        checkEqual(bulk.compactMap { ($0["client"] as? [String: Any])?["email"] as? String }, ["new-one"], "создаётся только новый")
        let upd = MockURL.requests("panel/api/clients/update/anna").last?.json ?? [:]
        checkEqual((upd["totalGB"] as? NSNumber)?.int64Value, 107_374_182_400)
        check(((upd["expiryTime"] as? NSNumber)?.int64Value ?? 0) > 0, "anna уже пользовалась — срок от сегодня")
        checkEqual(
            MockURL.requests("panel/api/clients/anna/attach").last?.json["inboundIds"] as? [Int], [3], "добавлен недостающий инбаунд")
        checkEqual(MockURL.requests("panel/api/clients/resetTraffic/anna").count, 1)
        checkEqual(ses.toast?.text, "Готово: выдано 1, продлено 1")
        check(EventLog.shared.entries(s.id).contains { $0.text == "Продлён по тарифу: anna" })
    }
    await test("разбор ввода в полях сроков и лимитов") {
        checkEqual(Presets.parseTraffic("45"), 45); checkEqual(Presets.parseTraffic("1 ТБ"), 1024)
        checkEqual(Presets.parseTraffic("2,5 гб"), 2.5); checkEqual(Presets.parseTraffic("без лимита"), 0)
        check(Presets.parseTraffic("много") == nil)
        // Оба языка понимаются при любом языке интерфейса
        checkEqual(Presets.parseTraffic("1 TB"), 1024); checkEqual(Presets.parseTraffic("unlimited"), 0)
        checkEqual(Presets.parseDays("2 мес"), 60); checkEqual(Presets.parseDays("2 months"), 60)
        checkEqual(Presets.parseDays("1 год"), 365); checkEqual(Presets.parseDays("1 year"), 365)
        checkEqual(Presets.parseDays("3 нед"), 21); checkEqual(Presets.parseDays("3 weeks"), 21)
        checkEqual(Presets.parseDays("never"), 0)
        checkEqual(Presets.parseDays("45"), 45); checkEqual(Presets.parseDays("2 мес"), 60)
        checkEqual(Presets.parseDays("год"), nil, "без числа"); checkEqual(Presets.parseDays("1 год"), 365)
        checkEqual(Presets.parseDays("3 недели"), 21); checkEqual(Presets.parseDays("бессрочно"), 0)
        checkEqual(Presets.parseDevices("3"), 3); checkEqual(Presets.parseDevices("∞"), 0)
        checkEqual(Presets.trafficText(0), "Без лимита"); checkEqual(Presets.trafficText(2048), "2 ТБ")
        checkEqual(Presets.trafficText(45), "45 ГБ"); checkEqual(Presets.daysText(30), "Месяц")
        checkEqual(Presets.daysText(45), "45 дней"); checkEqual(Presets.devicesText(2), "2 устройства")
    }
    await test("экспорт: текст и QR-картинки") {
        let items = [
            IssuedConnection(email: "a/b", links: ["vless://x", "hysteria2://y"], error: nil),
            IssuedConnection(email: "bad", links: [], error: "нет"),
        ]
        checkEqual(ConnectionExport.text(items), "a/b\nvless://x\nhysteria2://y\n")
        let d = tempDir("qr")
        defer { try? FileManager.default.removeItem(at: d) }
        checkEqual(ConnectionExport.writeQR(items, to: d), 2)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: d.path))?.sorted()
        checkEqual(files, ["a_b-2.png", "a_b.png"], "имя без «/»")
    }
    await test("Xray: перезапуск и журнал подключений") {
        let (ses, _, _) = await ready()
        defer { ses.shutdown() }
        await ses.restartXray()
        checkEqual(MockURL.requests("panel/api/server/restartXrayService").count, 1)
        let logs = try await ses.xrayLogs()
        checkEqual(logs.first?.email, "anna"); checkEqual(logs.first?.to, "example.com:443"); check(logs.first?.blocked == false)
    }
    await test("ошибка действия показывается и пишется в журнал") {
        let (ses, _, s) = await ready()
        defer { ses.shutdown() }
        let inner = MockURL.handler
        MockURL.handler = { r in r.path.hasPrefix("panel/api/clients/del/") ? MockURL.fail("Клиент не найден") : inner(r) }
        await ses.delete(ses.clients[0])
        checkEqual(ses.toast?.isError, true)
        checkEqual(ses.toast?.text, "Клиент не найден")
        check(EventLog.shared.entries(s.id).contains { $0.level == .error && $0.text.contains("Клиент не найден") })
    }

    suite("Сессия панели 2.x")
    await test("определяет 2.x, читает статус и клиентов из инбаундов") {
        let (ses, _, _) = await ready(v3: false)
        defer { ses.shutdown() }
        checkEqual(ses.phase, .ready)
        check(!ses.isV3)
        checkEqual(ses.status?.cpuCores, 2, "статус через POST server/status")
        checkEqual(ses.clients.map(\.email), ["anna"])
        checkEqual(ses.clients.first?.inboundIds, [1])
        check(ses.onlines.contains("anna"))
    }
    await test("действия 2.x идут через методы инбаундов") {
        let (ses, _, _) = await ready(v3: false)
        defer { ses.shutdown() }
        var d = ClientDraft(); d.email = "neo"; d.inboundIds = [1]; d.flow = "xtls-rprx-vision"
        let ok4 = await ses.addClient(d); check(ok4)
        let add = MockURL.requests("panel/api/inbounds/addClient").last?.json ?? [:]
        checkEqual(add["id"] as? Int, 1)
        let inner = JSON.parse(Data((add["settings"] as? String ?? "").utf8))
        checkEqual(inner?["clients"][0]["email"].str, "neo")
        checkEqual(inner?["clients"][0]["id"].str.count, 36, "UUID для VLESS генерируем сами")
        checkEqual(inner?["clients"][0]["flow"].str, "xtls-rprx-vision")

        let anna = ses.clients[0]
        var e = ClientDraft(anna); e.enable = false
        let ok5 = await ses.updateClient(anna, e); check(ok5)
        let upd = MockURL.requests("panel/api/inbounds/updateClient/11111111-1111-1111-1111-111111111111").last?.json ?? [:]
        checkEqual(JSON.parse(Data((upd["settings"] as? String ?? "").utf8))?["clients"][0]["enable"].bool, false)

        await ses.resetTraffic(anna)
        checkEqual(MockURL.requests("panel/api/inbounds/1/resetClientTraffic/anna").count, 1)
        await ses.delete(anna)
        checkEqual(MockURL.requests("panel/api/inbounds/1/delClient/11111111-1111-1111-1111-111111111111").count, 1)
        await ses.restartXray()
        checkEqual(MockURL.requests("server/restartXrayService").count, 1)
    }
    await test("генератор в 2.x: клиенты по одному внутри инбаунда") {
        let (ses, _, _) = await ready(v3: false)
        defer { ses.shutdown() }
        var r = IssueRequest(); r.inboundIds = [1]; r.people = ["user-1", "user-2"]
        _ = await ses.issue(r)
        let reqs = MockURL.requests("panel/api/inbounds/addClient")
        checkEqual(reqs.count, 2)
        let c = JSON.parse(Data((reqs.first?.json["settings"] as? String ?? "").utf8))?["clients"][0]
        checkEqual(c?["email"].str, "user-1"); checkEqual(c?["id"].str.count, 36)
        checkEqual(c?["flow"].str, "xtls-rprx-vision")
    }
    await test("дублирование в 2.x") {
        let (ses, _, _) = await ready(v3: false)
        defer { ses.shutdown() }
        let ok = await ses.duplicateInbound(InboundBuilder.draft(copying: ses.inbounds[0])); check(ok)
        let add = MockURL.requests("panel/api/inbounds/add").last?.json ?? [:]
        checkEqual(JSON.parse(Data((add["settings"] as? String ?? "").utf8))?["clients"].array.count, 0)
    }
}
