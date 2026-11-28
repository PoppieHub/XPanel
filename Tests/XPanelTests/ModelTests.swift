import Foundation
import SwiftUI

@testable import XPanelCore

@MainActor
func modelTests() async {
    suite("JSON")
    await test("разбирает вложенные объекты и массивы") {
        let j = JSON.parse(Data(#"{"a":{"b":[1,"x",true,null]},"n":"42"}"#.utf8))!
        checkEqual(j["a"]["b"][0].int, 1)
        checkEqual(j["a"]["b"][1].str, "x")
        check(j["a"]["b"][2].bool)
        check(j["a"]["b"][3].isNull)
        checkEqual(j["n"].int, 42, "число строкой")
        check(j["нет"]["глубже"].isNull, "отсутствующий ключ")
        checkEqual(j["a"]["b"][99].str, "", "индекс за пределами")
    }
    await test("unwrapped разворачивает JSON внутри строки (формат 2.x)") {
        let j = JSON.parse(Data(#"{"s":"{\"clients\":[{\"email\":\"x\"}]}"}"#.utf8))!
        checkEqual(j["s"].unwrapped["clients"][0]["email"].str, "x")
        checkEqual(JSON.string("просто текст").unwrapped, JSON.string("просто текст"))
    }
    await test("any → JSON туда и обратно") {
        let j = JSON.parse(Data(#"{"i":5,"f":1.5,"s":"т","b":false,"a":[1,2]}"#.utf8))!
        let back = JSON.parse(try JSONSerialization.data(withJSONObject: j.any))!
        checkEqual(back, j)
    }
    await test("jsonString сериализует со стабильным порядком ключей") {
        checkEqual(jsonString(["b": 1, "a": 2]), #"{"a":2,"b":1}"#)
        checkEqual(jsonString("не объект"), "{}")
    }

    suite("Переподключение SSH")
    await test("обрыв сети и сон — временные ошибки, отказ в доступе и смена ключа — нет") {
        for out in [
            "Timeout, server 203.0.113.42 not responding.",
            "Connection to 203.0.113.42 closed by remote host.",
            "Connection timed out during banner exchange\r\nConnection to 203.0.113.42 port 22 timed out",
            "ssh: Could not resolve hostname demo-node: nodename nor servname provided, or not known",
            "ssh: connect to host 203.0.113.42 port 22: Network is unreachable",
            "client_loop: send disconnect: Broken pipe",
            "",
        ] {
            check(SSHError.isTransient(out), "временная: \(out)")
        }
        for out in [
            "root@203.0.113.42: Permission denied (publickey,password).",
            "Host key verification failed.",
            "@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @",
            "Received disconnect from 203.0.113.42 port 22:2: Too many authentication failures",
        ] {
            check(!SSHError.isTransient(out), "постоянная: \(out)")
        }
    }
    await test("паузы между попытками растут и упираются в минуту") {
        checkEqual((1...8).map { Reconnect.delay(attempt: $0) }, [2, 5, 10, 20, 30, 60, 60, 60])
        checkEqual(Reconnect.delay(attempt: 0), 2)
    }

    suite("Сервер: проверка полей")
    func srv(_ host: String, user: String = "root", port: Int = 22) -> Server {
        var s = Server(); s.host = host; s.user = user; s.sshPort = port; return s
    }
    await test("пропускает нормальные адреса и алиасы") {
        for h in ["demo-node", "203.0.113.42", "my-vps.example.com", "2001:db8::1", "node-1"] {
            check(srv(h).validationError == nil, "хост \(h) должен быть допустим")
        }
    }
    await test("отклоняет попытки подставить опции ssh и мусор") {
        for h in ["-oProxyCommand=touch /tmp/x", "-p", "a b", "host;rm -rf ~", "$(id)", "", ":1"] {
            check(srv(h).validationError != nil, "хост «\(h)» должен быть отклонён")
        }
        check(srv("demo-node", user: "-oProxyCommand=x").validationError != nil, "пользователь с «-»")
        check(srv("demo-node", user: "ro ot").validationError != nil, "пробел в пользователе")
        checkEqual(srv("-bad").validationIssue?.field, .host, "ошибка показывается у поля «Хост»")
        checkEqual(srv("demo-node", user: "ro ot").validationIssue?.field, .user)
        check(srv("demo-node", user: "ro ot").validationError(for: .host) == nil, "у других полей ошибки нет")
        check(srv("demo-node", user: "").validationError == nil, "пустой пользователь — из ssh config")
    }
    await test("порты и путь панели") {
        check(srv("demo-node", port: 0).validationError == nil, "0 — из ssh config")
        check(srv("demo-node", port: 70000).validationError != nil)
        var s = srv("demo-node"); s.panelPort = 0
        check(s.validationError != nil, "порт панели 0")
        s = srv("demo-node"); s.localPort = 80
        check(s.validationError != nil, "привилегированный локальный порт")
        s = srv("demo-node"); s.panelPath = "/a b/"
        check(s.validationError != nil, "пробел в пути")
        s = srv("demo-node"); s.panelPath = "/admin_demo-panel.1~/"
        check(s.validationError == nil)
        s = srv("demo-node"); s.keyPath = "-i"
        check(s.validationError != nil, "ключ, похожий на опцию")
    }
    await test("panelURL нормализует путь и всегда указывает на 127.0.0.1") {
        var s = srv("demo-node"); s.localPort = 28100; s.panelPath = "secret"
        checkEqual(s.normalizedPath, "/secret/")
        checkEqual(s.panelURL.absoluteString, "http://127.0.0.1:28100/secret/")
        s.useHTTPS = true; s.panelPath = "/"
        checkEqual(s.panelURL.absoluteString, "https://127.0.0.1:28100/")
        checkEqual(s.panelURL.host, "127.0.0.1")
    }
    await test("sshTarget и displayName") {
        var s = srv("demo-node", user: "")
        checkEqual(s.sshTarget, "demo-node")
        s.user = "root"
        checkEqual(s.sshTarget, "root@demo-node")
        checkEqual(s.displayName, "demo-node")
        s.name = "Финляндия"
        checkEqual(s.displayName, "Финляндия")
    }
    await test("старые сохранённые данные читаются с значениями по умолчанию") {
        let id = UUID()
        let s = try JSONDecoder().decode(Server.self, from: Data(#"{"id":"\#(id.uuidString)","host":"old"}"#.utf8))
        checkEqual(s.id, id)
        checkEqual(s.sshPort, 22)
        checkEqual(s.panelPath, "/")
        checkEqual(s.panelAuth, .password)
        checkEqual(s.authMethod, .key)
        checkEqual(s.panelPort, 2053)
    }
    await test("connectionKey меняется от параметров подключения, но не от названия") {
        var a = srv("demo-node"); a.localPort = 28100
        var b = a; b.name = "Другое"; b.tint = 5; b.symbol = "🇫🇮"
        checkEqual(a.connectionKey, b.connectionKey)
        b.panelPort = 1
        check(a.connectionKey != b.connectionKey)
    }

    suite("Список серверов")
    await test("назначает уникальные локальные порты и сохраняет между запусками") {
        let name = "xpanel.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let store = ServerStore(load: false, defaults: d)
        var a = Server(); a.host = "a"
        var b = Server(); b.host = "b"
        store.upsert(a); store.upsert(b)
        checkEqual(store.servers.map(\.localPort), [28100, 28101])
        var c = Server(); c.host = "c"; c.localPort = 28100
        store.upsert(c)
        checkEqual(store.servers.last?.localPort, 28102, "занятый порт должен быть заменён")
        a = store.servers[0]; a.name = "Изменён"
        store.upsert(a)
        checkEqual(store.servers.count, 3, "изменение не добавляет копию")
        let reloaded = ServerStore(load: true, defaults: d)
        checkEqual(reloaded.servers.map(\.host), ["a", "b", "c"])
        checkEqual(reloaded.servers.first?.name, "Изменён")
        store.move(store.servers[2], by: -1)
        checkEqual(store.servers.map(\.host), ["a", "c", "b"])
        store.delete(store.servers[0])
        checkEqual(ServerStore(load: true, defaults: d).servers.map(\.host), ["c", "b"])
    }

    suite("Данные панели")
    await test("статус сервера из ответа 3.x") {
        let s = ServerStatus(JSON.parse(jsonData(FakePanel(v3: true).status))!)
        checkEqual(s.cpu, 12.5); checkEqual(s.cpuCores, 2)
        checkEqual(s.memTotal, 4_000_000_000); checkEqual(s.netDown, 2000)
        checkEqual(s.loads, [0.1, 0.2, 0.3])
        check(s.xrayRunning); checkEqual(s.xrayVersion, "26.1.1")
        checkEqual(s.ipv4, "203.0.113.5")
        check(!ServerStatus(JSON.parse(Data(#"{"xray":{"state":"stop"}}"#.utf8))!).xrayRunning)
    }
    await test("инбаунд 3.x и 2.x разбираются одинаково") {
        for v3 in [true, false] {
            let ib = Inbound(JSON.parse(jsonData(FakePanel(v3: v3).inbounds[0]))!)
            checkEqual(ib.id, 1); checkEqual(ib.proto, "vless"); checkEqual(ib.port, 443)
            checkEqual(ib.network, "tcp"); checkEqual(ib.security, "reality")
            check(ib.supportsFlow, "VLESS TCP Reality поддерживает flow (v3=\(v3))")
            check(ib.hasClients)
            checkEqual(ib.settings["clients"][0]["email"].str, "anna", "v3=\(v3)")
        }
        let bare = Inbound(JSON.parse(Data(#"{"id":3,"protocol":"dokodemo-door","port":1}"#.utf8))!)
        checkEqual(bare.network, "tcp"); checkEqual(bare.security, "none")
        checkEqual(bare.title, "DOKODEMO-DOOR 1")
        check(!bare.hasClients); check(!bare.supportsFlow)
    }
    await test("updatePayload для 2.x: вложенное строками, без статистики, enable переопределён") {
        let ib = Inbound(JSON.parse(jsonData(FakePanel(v3: true).inbounds[0]))!)
        let p = ib.updatePayload(enable: false)
        check(p["settings"] is String, "settings строкой")
        check(p["streamSettings"] is String, "streamSettings строкой")
        check(p["clientStats"] == nil, "clientStats убран")
        checkEqual(p["enable"] as? Bool, false)
        checkEqual(JSON.parse(Data((p["settings"] as! String).utf8))?["clients"][0]["email"].str, "anna")
    }
    await test("клиенты 3.x") {
        let c = PanelClient.fromV3(JSON.parse(jsonData(FakePanel(v3: true).clientsV3[0]))!)
        checkEqual(c.email, "anna"); checkEqual(c.uuid, "11111111-1111-1111-1111-111111111111")
        checkEqual(c.inboundIds, [1]); checkEqual(c.used, 300); checkEqual(c.limitIp, 2)
        check(abs(c.progress - 300.0 / 10_737_418_240) < 1e-12)
        check(c.enable)
    }
    await test("клиенты 2.x собираются из инбаундов и сливаются по email") {
        var a = FakePanel(v3: true).inbounds[0]; a["id"] = 1
        var b = a; b["id"] = 5
        let list = [a, b].map { Inbound(JSON.parse(jsonData($0))!) }
        let cs = PanelClient.fromInbounds(list)
        checkEqual(cs.count, 1)
        checkEqual(cs.first?.inboundIds, [1, 5])
        checkEqual(cs.first?.up, 100); checkEqual(cs.first?.down, 200)
        checkEqual(cs.first?.uuid, "11111111-1111-1111-1111-111111111111")
    }
    await test("срок и лимиты клиента") {
        func c(_ exp: Int64, total: Int64 = 0, used: Int64 = 0) -> PanelClient {
            PanelClient(
                email: "x", uuid: "", password: "", subId: "", enable: true, totalBytes: total, expiryTime: exp,
                limitIp: 0, comment: "", flow: "", tgId: "", inboundIds: [], up: used, down: 0, raw: .null)
        }
        check(c(0).expiryDate == nil)
        checkEqual(Fmt.expiry(c(0)), "Бессрочно")
        let past = Int64((Date().timeIntervalSince1970 - 86400) * 1000)
        check(c(past).isExpired)
        check(Fmt.expiry(c(past)).hasPrefix("Истёк"))
        checkEqual(c(-7 * 86_400_000).delayedDays, 7)
        checkEqual(Fmt.expiry(c(-7 * 86_400_000)), "7 дн. с первого подключения")
        check(c(0, total: 100, used: 100).isDepleted)
        check(!c(0, total: 0, used: 100).isDepleted, "без лимита не исчерпан")
        checkEqual(c(0, total: 100, used: 500).progress, 1, "прогресс не больше 1")
    }
    await test("черновик клиента: ГБ → байты, дата → мс") {
        var d = ClientDraft()
        d.limitGB = 1.5
        checkEqual(d.totalBytes, 1_610_612_736)
        d.limitGB = -3
        checkEqual(d.totalBytes, 0, "отрицательный лимит → без лимита")
        checkEqual(d.expiryMs, 0)
        d.expiryEnabled = true
        d.expiry = Date(timeIntervalSince1970: 1_800_000_000)
        checkEqual(d.expiryMs, 1_800_000_000_000)
        check(ClientDraft().email.hasPrefix("user-"))
        check(ClientDraft().email != ClientDraft().email, "случайные имена")
    }

    suite("Форматирование")
    await test("длинный список названий: первые три и «и ещё N»") {
        checkEqual(Fmt.list(["A", "B"]), "A, B")
        checkEqual(Fmt.list(["A", "B", "C"]), "A, B, C")
        checkEqual(Fmt.list(["A", "B", "C", "D", "E"]), "A, B, C и ещё 2")
    }
    await test("байты, скорость, пары") {
        checkEqual(Fmt.bytes(0.0), "0 Б")
        checkEqual(Fmt.bytes(1536.0), "1,5 КБ")
        checkEqual(Fmt.bytes(1_073_741_824.0), "1,0 ГБ")
        checkEqual(Fmt.bytes(150 * 1_048_576.0), "150 МБ")
        checkEqual(Fmt.bytes(-5.0), "0 Б")
        checkEqual(Fmt.speed(2048), "2,0 КБ/с")
        checkEqual(Fmt.pair(1.4e9, 3.9e9), "1,3 / 3,6 ГБ")
        checkEqual(Fmt.pair(500e6, 3.9e9), "477 МБ / 3,6 ГБ")
    }
    await test("время работы") {
        checkEqual(Fmt.uptime(90061), "1 д 1 ч")
        checkEqual(Fmt.uptime(3700), "1 ч 1 мин")
        checkEqual(Fmt.uptime(59), "0 мин")
    }
    await test("склонения из каталога строк") {
        let f = { (n: Int) in L("fmt.days \(n)") }
        checkEqual(f(1), "1 день"); checkEqual(f(2), "2 дня"); checkEqual(f(5), "5 дней")
        checkEqual(f(11), "11 дней"); checkEqual(f(12), "12 дней"); checkEqual(f(21), "21 день")
        checkEqual(f(22), "22 дня"); checkEqual(f(111), "111 дней"); checkEqual(f(0), "0 дней")
    }
    await test("понятные ошибки ssh") {
        checkEqual(SSHError.explain("root@x: Permission denied (publickey).").title, "Сервер не принял вход")
        checkEqual(SSHError.explain("ssh: Could not resolve hostname zz: nodename").title, "Хост не найден")
        checkEqual(SSHError.explain("connect to host x port 22: Connection refused").title, "SSH-порт закрыт")
        checkEqual(SSHError.explain("Host key verification failed.").title, "Ключ сервера изменился")
        checkEqual(SSHError.explain("@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @").title, "Ключ сервера изменился")
        checkEqual(SSHError.explain("connect to host x port 22: Operation timed out").title, "Сервер не отвечает")
        checkEqual(SSHError.explain("bind [127.0.0.1]:28100: Address already in use").title, "Локальный порт занят")
        checkEqual(SSHError.explain("что-то странное").title, "Не удалось подключиться")
    }
    await test("темы: у всех есть имя, контрастный текст на акценте") {
        checkEqual(Set(AppTheme.all.map(\.id)).count, AppTheme.all.count, "id тем уникальны")
        for t in AppTheme.all { check(!t.name.isEmpty) }
        checkEqual(AppTheme.tunnel.onAccent, Color(hex: 0x0B1020), "тёмная тема → тёмный текст на светлом акценте")
        checkEqual(AppTheme.glacier.onAccent, .white)
    }
}
