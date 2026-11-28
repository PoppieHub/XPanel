import Foundation

@testable import XPanelCore

/// Проверка против настоящей панели (только чтение). Запускается, если задано окружение:
///   XPANEL_IT_URL=http://127.0.0.1:28100/путь/  (через уже открытый туннель)
///   XPANEL_IT_USER / XPANEL_IT_PASS  или  XPANEL_IT_TOKEN
@MainActor
func integrationTests() async {
    suite("Настоящая панель (только чтение)")
    let env = ProcessInfo.processInfo.environment
    guard let urlStr = env["XPANEL_IT_URL"], let url = URL(string: urlStr), url.host == "127.0.0.1" else {
        skip("вход, статус, инбаунды, клиенты", "не задан XPANEL_IT_URL")
        return
    }
    let api = PanelAPI(base: url)
    defer { api.invalidate() }
    await test("вход") {
        if let t = env["XPANEL_IT_TOKEN"] {
            api.bearer = t
        } else {
            try await api.login(user: env["XPANEL_IT_USER"] ?? "", password: env["XPANEL_IT_PASS"] ?? "", otp: env["XPANEL_IT_OTP"])
        }
    }
    var v3 = true
    await test("статус сервера читается и разбирается") {
        let j: JSON
        do { j = try await api.call("GET", "panel/api/server/status") } catch PanelAPI.Failure.notFound {
            v3 = false; j = try await api.call("POST", "server/status")
        }
        let s = ServerStatus(j)
        check(s.memTotal > 0, "память: \(s.memTotal)")
        check(!s.xrayState.isEmpty, "состояние Xray пустое")
        print("      Xray \(s.xrayVersion), \(s.xrayState); 3x-ui \(s.panelVersion.isEmpty ? "?" : s.panelVersion)")
    }
    await test("инбаунды разбираются") {
        let list = try await api.call("GET", "panel/api/inbounds/list").array.map(Inbound.init)
        check(list.allSatisfy { $0.id > 0 && $0.port > 0 && !$0.proto.isEmpty })
        print("      инбаундов: \(list.count) (\(list.map { "\($0.proto)/\($0.network)/\($0.security)" }.joined(separator: ", ")))")
    }
    await test("клиенты разбираются") {
        let clients: [PanelClient]
        if v3 {
            clients = try await api.call("GET", "panel/api/clients/list").array.map(PanelClient.fromV3)
        } else {
            clients = PanelClient.fromInbounds(try await api.call("GET", "panel/api/inbounds/list").array.map(Inbound.init))
        }
        check(clients.allSatisfy { !$0.email.isEmpty })
        print("      клиентов: \(clients.count)")
    }
}
