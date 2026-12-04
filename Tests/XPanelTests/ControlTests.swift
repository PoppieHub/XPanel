import Darwin
import Foundation

@testable import XPanelCore

@MainActor
func controlTests() async {
    suite("Управление через сокет")

    func setup(confirm answer: Bool = true) async -> (ControlAPI, PanelSession, ServerStore, FakePanel) {
        let (ses, fake, s) = await readySession()
        let store = ServerStore(load: false, defaults: UserDefaults(suiteName: "xpanel.tests.control.\(UUID().uuidString)")!)
        store.upsert(s)
        let tunnels = TunnelManager()
        tunnels.tunnel(for: store.servers[0]).attachPreview(ses)
        let api = ControlAPI(store: store, tunnels: tunnels, confirm: { _, _, _ in answer })
        return (api, ses, store, fake)
    }

    func rpc(_ api: ControlAPI, _ method: String, _ params: [String: Any] = [:]) async -> JSON {
        let req = try! JSONSerialization.data(withJSONObject: ["id": 7, "method": method, "params": params])
        return JSON.parse(await api.respond(req)) ?? .null
    }

    await test("список серверов: состояние туннеля и панели, сервер по имени или id") {
        let (api, ses, store, _) = await setup()
        defer { ses.shutdown() }
        let r = await rpc(api, "list_servers")
        checkEqual(r["id"].int, 7)
        checkEqual(r["result"][0]["state"].str, "connected")
        checkEqual(r["result"][0]["panel"].str, "ready")
        let name = store.servers[0].displayName
        let r0 = await rpc(api, "list_inbounds", ["server": name.uppercased()])
        checkEqual(r0["result"].array.count, ses.inbounds.count)
        let r1 = await rpc(api, "list_clients", ["server": store.servers[0].id.uuidString])
        checkEqual(r1["result"].array.count, ses.clients.count)
        let r2 = await rpc(api, "list_clients", ["server": "nope"])
        checkEqual(r2["error"]["code"].str, "not_found")
        let r3 = await rpc(api, "list_clients")
        checkEqual(r3["error"]["code"].str, "bad_request")
        let r4 = await rpc(api, "rm_rf")
        checkEqual(r4["error"]["code"].str, "unknown_method")
        let r5 = await api.respond(Data("not json".utf8))
        checkEqual(JSON.parse(r5)?["error"]["code"].str, "bad_request")
    }
    await test("добавление сервера: те же проверки полей, что и в окне; пароли через API не принимаются") {
        let (api, ses, store, _) = await setup()
        defer { ses.shutdown() }
        let bad = await rpc(api, "add_server", ["name": "x", "host": "-oProxyCommand=sh"])
        checkEqual(bad["error"]["code"].str, "invalid")
        check(bad["error"]["message"].str.contains("host"), bad["error"]["message"].str)
        let ok = await rpc(api, "add_server", ["name": "Нода", "host": "node.example.com", "auth": "password", "password": "secret"])
        checkEqual(ok["result"]["name"].str, "Нода")
        check(ok["result"]["next"].str.contains("password"), "пароль вводит человек: \(ok["result"]["next"].str)")
        checkEqual(store.servers.count, 2)
        let r6 = await rpc(api, "list_clients", ["server": "Нода"])
        checkEqual(r6["error"]["code"].str, "not_connected")
    }
    await test("выдача доступа по тарифу: ссылки и подписка в ответе, команда в журнале событий") {
        let (api, ses, store, _) = await setup()
        defer { ses.shutdown() }
        let tariffs = await rpc(api, "list_tariffs", ["server": store.servers[0].displayName])["result"].array
        check(!tariffs.isEmpty)
        let r = await rpc(
            api, "issue_access", ["server": store.servers[0].displayName, "tariff": tariffs[0]["name"].str, "people": ["newbie"]])
        checkEqual(r["result"][0]["name"].str, "newbie")
        check(!r["result"][0]["links"].array.isEmpty, "\(r)")
        check(r["result"][0]["subscription"].str.hasPrefix("https://sub.example.com"), r["result"][0]["subscription"].str)
        check(EventLog.shared.entries(store.servers[0].id).contains { $0.text.contains("issue_access") })
        let missing = await rpc(api, "issue_access", ["server": store.servers[0].displayName, "tariff": "нет такого", "people": ["a"]])
        checkEqual(missing["error"]["code"].str, "not_found")
    }
    await test("добавление сервера: порт 0, нет ключа, повтор имени, перенос строки — ошибка ввода на английском") {
        let (api, ses, store, _) = await setup()
        defer { ses.shutdown() }
        let existing = store.servers[0].displayName
        let cases: [[String: Any]] = [
            ["name": "a", "host": "h.example.com", "ssh_port": 0],
            ["name": "b", "host": "h.example.com", "panel_port": 70_000],
            ["name": "c", "host": "h.example.com", "key_path": "/nonexistent/key"],
            ["name": "d", "host": "h.example.com", "key_path": "relative/key"],
            ["name": existing.uppercased(), "host": "h.example.com"],
            ["name": "e\nf", "host": "h.example.com"],
            ["name": String(repeating: "z", count: 65), "host": "h.example.com"],
            ["name": "g", "host": "-oProxyCommand=sh"],
        ]
        for p in cases {
            let r = await rpc(api, "add_server", p)
            checkEqual(r["error"]["code"].str, "invalid", "\(p)")
            check(r["error"]["message"].str.range(of: "[А-Яа-яЁё]", options: .regularExpression) == nil, r["error"]["message"].str)
        }
        checkEqual(store.servers.count, 1, "ни одна запись не добавлена")
    }
    await test("выдача и продление: пустые и неверные параметры отбиваются до панели") {
        let (api, ses, store, _) = await setup()
        defer { ses.shutdown() }
        let srv = store.servers[0].displayName
        let tariff = await rpc(api, "list_tariffs", ["server": srv])["result"][0]["name"].str
        @MainActor func code(_ m: String, _ p: [String: Any]) async -> String {
            var q = p
            q["server"] = srv
            return await rpc(api, m, q)["error"]["code"].str
        }
        let before = MockURL.requests("panel/api/clients/").count
        let cases: [(String, [String: Any], String)] = [
            ("issue_access", ["tariff": "", "people": ["x"]], "bad_request"),
            ("issue_access", ["tariff": tariff, "people": ["", " "]], "bad_request"),
            ("issue_access", ["tariff": tariff, "people": ["with space"]], "invalid"),
            ("issue_access", ["tariff": tariff, "people": ["a", "a"]], "invalid"),
            ("renew_client", ["email": ""], "bad_request"),
            ("renew_client", ["email": "anna"], "bad_request"),
            ("renew_client", ["email": "anna", "days": 0], "bad_request"),
            ("renew_client", ["email": "anna", "days": 1_000_000_000], "invalid"),
            ("renew_client", ["email": "anna", "unlimited": true, "add_gb": 3], "bad_request"),
            ("renew_client", ["email": "anna", "tariff": ""], "bad_request"),
            ("delete_client", ["email": ""], "bad_request"),
        ]
        for (m, p, want) in cases {
            let got = await code(m, p)
            checkEqual(got, want, "\(m) \(p)")
        }
        checkEqual(MockURL.requests("panel/api/clients/").count, before, "в панель ничего не ушло")
    }
    await test("вкл/выкл: пока идёт другое изменение — busy; ответ не берёт чужой тост") {
        let (api, ses, store, _) = await setup()
        defer { ses.shutdown() }
        let p: [String: Any] = ["server": store.servers[0].displayName, "email": "anna", "enabled": false]
        ses.busy.insert(.client("anna"))
        let busy = await rpc(api, "set_client_enabled", p)
        checkEqual(busy["error"]["code"].str, "busy")
        ses.busy.remove(.client("anna"))
        ses.show("Готово: выдано 1")
        let r = await rpc(api, "set_client_enabled", p)
        check(r["result"]["ok"].bool, "\(r)")
        checkEqual(ses.clients.first { $0.email == "anna" }?.enable, false)
    }
    await test("удаление: панель ответила «успешно», а клиент остался — ошибка, а не ok") {
        let (api, ses, store, fake) = await setup()
        defer { ses.shutdown() }
        fake.keepDeletedClients = true
        let r = await rpc(api, "delete_client", ["server": store.servers[0].displayName, "email": "anna"])
        checkEqual(r["error"]["code"].str, "failed")
        check(r["error"]["message"].str.contains("still listed"), r["error"]["message"].str)
    }
    await test("удаление клиента — только после подтверждения человеком в окне") {
        let (api, ses, store, _) = await setup(confirm: false)
        defer { ses.shutdown() }
        let params: [String: Any] = ["server": store.servers[0].displayName, "email": "anna"]
        let r7 = await rpc(api, "delete_client", params)
        checkEqual(r7["error"]["code"].str, "declined")
        check(MockURL.requests("panel/api/clients/del/anna").isEmpty, "без согласия запрос в панель не уходит")
        api.confirm = { _, _, _ in true }
        let r8 = await rpc(api, "delete_client", params)
        check(r8["result"]["ok"].bool)
        checkEqual(MockURL.requests("panel/api/clients/del/anna").count, 1)
    }
    await test("сокет: строка JSON туда и обратно, файл доступен только владельцу") {
        let path = "/tmp/xpanel-test-\(UUID().uuidString.prefix(8)).sock"
        let sock = ControlSocket(path: path) { data in
            Data(#"{"echo":"#.utf8) + data + Data("}".utf8)
        }
        try sock.start()
        defer { sock.stop() }
        let mode = (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        checkEqual(mode & 0o777, 0o600)
        let reply = try await Task.detached { try controlClient(path, #"{"id":1}"#) }.value
        checkEqual(JSON.parse(Data(reply.utf8))?["echo"]["id"].int, 1)
    }
}

nonisolated func controlClient(_ path: String, _ line: String) throws -> String {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutablePointer(to: &addr.sun_path) { $0.withMemoryRebound(to: CChar.self, capacity: 104) { _ = strcpy($0, path) } }
    let ok = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard ok == 0 else { throw ControlSocket.Failure(errorDescription: "connect \(errno)") }
    let out = Array((line + "\n").utf8)
    _ = write(fd, out, out.count)
    // Как nc: запрос отправлен и запись закрыта — ответ всё равно должен прийти
    shutdown(fd, SHUT_WR)
    var buf = [UInt8](repeating: 0, count: 65_536)
    var got = [UInt8]()
    while !got.contains(0x0A) {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        got += buf[0..<n]
    }
    return String(decoding: got, as: UTF8.self).trimmingCharacters(in: .newlines)
}
