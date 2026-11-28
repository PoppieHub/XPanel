import Foundation

@testable import XPanelCore

@MainActor
func apiTests() async {
    let base = URL(string: "http://127.0.0.1:28100/secret/")!
    func api() -> PanelAPI { PanelAPI(base: base, configuration: MockURL.config()) }

    suite("HTTP-клиент панели")
    await test("запрос после закрытия клиента — ошибка, а не падение приложения") {
        let fake = FakePanel(v3: true); fake.install(basePath: "/secret/")
        let api = PanelAPI(base: URL(string: "http://127.0.0.1:28100/secret/")!, configuration: MockURL.config())
        api.invalidate()
        await checkThrows({ try await api.call("GET", "panel/api/server/status") })
        let code = await api.statusCode("")
        checkEqual(code, 0)
    }
    await test("распаковывает ответ {success, obj}") {
        MockURL.reset(basePath: "/secret/")
        MockURL.handler = { _ in MockURL.ok(["x": 1]) }
        let v = try await api().call("GET", "panel/api/server/status")
        checkEqual(v["x"].int, 1)
        checkEqual(MockURL.log.first?.path, "panel/api/server/status")
        checkEqual(MockURL.log.first?.headers["X-Requested-With"], "XMLHttpRequest")
    }
    await test("success=false → ошибка с текстом панели") {
        MockURL.reset(basePath: "/secret/")
        MockURL.handler = { _ in MockURL.fail("Не хватает прав") }
        await checkThrows(
            { try await api().call("POST", "x") },
            where: { ($0 as? PanelAPI.Failure) == .panel("Не хватает прав") })
    }
    await test("коды ответов: 401/403 → вход, 3xx → вход, 404 → нет функции, HTML → вход, 500 → код") {
        let cases: [(MockURL.Resp, PanelAPI.Failure)] = [
            (MockURL.status(401), .unauthorized),
            (MockURL.status(302), .unauthorized),
            (MockURL.status(404), .notFound),
            (MockURL.status(200, "<html>login</html>", type: "text/html"), .unauthorized),
            (MockURL.status(500, "oops"), .http(500)),
            (MockURL.status(200, "not json"), .badResponse),
            (MockURL.Resp(fail: .cannotConnectToHost), .unreachable),
            (MockURL.Resp(fail: .timedOut), .unreachable),
        ]
        for (resp, expected) in cases {
            MockURL.reset(basePath: "/secret/")
            MockURL.handler = { _ in resp }
            await checkThrows(
                { try await api().call("GET", "x", retry: false) },
                where: { ($0 as? PanelAPI.Failure) == expected }, "ожидалось \(expected)")
        }
    }
    await test("никогда не ходит мимо 127.0.0.1, даже по абсолютной ссылке") {
        MockURL.reset(basePath: "/secret/")
        MockURL.handler = { _ in MockURL.ok() }
        for evil in ["http://evil.example/x", "//evil.example/x", "https://192.0.2.14/"] {
            await checkThrows({ try await api().call("GET", evil) }, "\(evil)")
        }
        check(MockURL.log.isEmpty, "ни одного запроса наружу: \(MockURL.log.map(\.url))")
    }
    await test("вход: JSON, затем CSRF-токен в каждом изменяющем запросе") {
        let fake = FakePanel(v3: true); fake.install(basePath: "/secret/")
        let a = api()
        try await a.login(user: "admin", password: "secret", otp: nil)
        let login = MockURL.requests("login").first
        checkEqual(login?.json["username"] as? String, "admin")
        check(login?.headers["Content-Type"]?.contains("json") == true)
        _ = try await a.call("POST", "panel/api/clients/onlines")
        checkEqual(MockURL.requests("panel/api/clients/onlines").last?.headers["X-CSRF-Token"], fake.csrf)
        _ = try await a.call("GET", "panel/api/inbounds/list")
        check(MockURL.requests("panel/api/inbounds/list").last?.headers["X-CSRF-Token"] == nil, "GET без CSRF")
    }
    await test("неверный пароль → понятная ошибка, сессии нет") {
        let fake = FakePanel(v3: true); fake.install(basePath: "/secret/")
        await checkThrows(
            { try await api().login(user: "admin", password: "nope", otp: nil) },
            where: { ($0 as? PanelAPI.Failure) == .panel("Wrong username or password") })
        check(!fake.loggedIn)
    }
    await test("старые панели: если JSON не принят, вход формой") {
        let fake = FakePanel(v3: false); fake.install(basePath: "/secret/")
        let inner = MockURL.handler
        MockURL.handler = { r in
            if r.path == "login", r.headers["Content-Type"]?.contains("json") == true { return MockURL.status(415) }
            return inner(r)
        }
        try await api().login(user: "admin", password: "secret", otp: nil)
        let reqs = MockURL.requests("login")
        checkEqual(reqs.count, 2)
        check(reqs.last?.headers["Content-Type"]?.contains("x-www-form-urlencoded") == true)
        checkEqual(reqs.last?.form["password"], "secret")
        check(fake.loggedIn)
    }
    await test("пароль со спецсимволами в форме не искажается") {
        let fake = FakePanel(v3: false); fake.pass = "p+ss&w=rd %"; fake.install(basePath: "/secret/")
        let inner = MockURL.handler
        MockURL.handler = { r in
            if r.path == "login", r.headers["Content-Type"]?.contains("json") == true { return MockURL.status(415) }
            return inner(r)
        }
        try await api().login(user: "admin", password: "p+ss&w=rd %", otp: nil)
        check(fake.loggedIn, "пароль дошёл без изменений")
    }
    await test("403 из-за CSRF → обновить токен и повторить один раз") {
        let fake = FakePanel(v3: true); fake.loggedIn = true; fake.install(basePath: "/secret/")
        let a = api()
        _ = try await a.call("POST", "panel/api/clients/onlines")
        let reqs = MockURL.requests("panel/api/clients/onlines")
        checkEqual(reqs.count, 2, "повтор после 403")
        checkEqual(reqs.last?.headers["X-CSRF-Token"], fake.csrf)
        checkEqual(MockURL.requests("csrf-token").count, 1)
    }
    await test("API-токен уходит в Authorization") {
        let fake = FakePanel(v3: true); fake.token = "tok"; fake.install(basePath: "/secret/")
        let a = api(); a.bearer = "tok"
        _ = try await a.call("GET", "panel/api/server/status")
        checkEqual(MockURL.log.last?.headers["Authorization"], "Bearer tok")
    }
    await test("statusCode: проверка, есть ли панель по пути") {
        MockURL.reset(basePath: "/")
        MockURL.handler = { r in r.path == "" ? MockURL.status(404) : MockURL.ok() }
        let c1 = await PanelAPI(base: URL(string: "http://127.0.0.1:1/")!, configuration: MockURL.config()).statusCode("")
        checkEqual(c1, 404)
        MockURL.handler = { _ in MockURL.Resp(fail: .cannotConnectToHost) }
        let c2 = await PanelAPI(base: URL(string: "http://127.0.0.1:1/")!, configuration: MockURL.config()).statusCode("")
        checkEqual(c2, 0)
    }
}
