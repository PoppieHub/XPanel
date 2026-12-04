import Foundation

@testable import XPanelCore

@MainActor
func shareLinkTests() async {
    suite("Ссылки подключения")
    await test("ссылка панели через туннель: localhost заменяется адресом сервера") {
        checkEqual(
            ShareLink.replacingLoopbackHost("vless://u@localhost:443?type=xhttp#a", with: "node.example.com"),
            "vless://u@node.example.com:443?type=xhttp#a")
        checkEqual(
            ShareLink.replacingLoopbackHost("hysteria2://x@127.0.0.1:443?sni=a#b", with: "2001:db8::1"),
            "hysteria2://x@[2001:db8::1]:443?sni=a#b")
        checkEqual(
            ShareLink.replacingLoopbackHost("vless://u@fi.example.com:443#a", with: "node.example.com"), "vless://u@fi.example.com:443#a")
    }
    await test("ссылки клиента из панели: адрес из подписки, а не localhost") {
        let (ses, fake, _) = await readySession()
        defer { ses.shutdown() }
        fake.clientsV3[0]["subId"] = "sub-anna"
        await ses.refreshData(silent: true)
        let links = await ses.links(for: ses.clients[0])
        check(!links.isEmpty)
        check(links.allSatisfy { !$0.contains("localhost") }, "\(links)")
        check(links.contains { $0.contains("@sub.example.com:443") }, "\(links)")
        checkEqual(MockURL.requests("panel/api/clients/subLinks/sub-anna").last?.headers["X-Forwarded-Host"], "sub.example.com")
    }
}
