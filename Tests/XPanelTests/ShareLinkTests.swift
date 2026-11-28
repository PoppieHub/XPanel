import Foundation

@testable import XPanelCore

@MainActor
func shareLinkTests() async {
    suite("Ссылки подключения")
    func inbound(_ d: [String: Any]) -> Inbound { Inbound(JSON.parse(jsonData(d))!) }
    func client(flow: String = "", password: String = "pw") -> PanelClient {
        PanelClient(
            email: "anna", uuid: "uuid-1", password: password, subId: "", enable: true, totalBytes: 0, expiryTime: 0,
            limitIp: 0, comment: "", flow: flow, tgId: "", inboundIds: [1], up: 0, down: 0, raw: .null)
    }
    func q(_ link: String) -> [String: String] {
        let c = URLComponents(string: link)!
        return Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    await test("VLESS Reality: все параметры и flow") {
        let ib = inbound([
            "id": 1, "remark": "Reality 443", "protocol": "vless", "port": 443,
            "settings": ["decryption": "none"], "streamSettings": FakePanel.realityStream,
        ])
        let link = ShareLink.make(inbound: ib, client: client(flow: "xtls-rprx-vision"), host: "203.0.113.5")!
        let c = URLComponents(string: link)!
        checkEqual(c.scheme, "vless"); checkEqual(c.user, "uuid-1")
        checkEqual(c.host, "203.0.113.5"); checkEqual(c.port, 443)
        let p = q(link)
        checkEqual(p["type"], "tcp"); checkEqual(p["security"], "reality"); checkEqual(p["pbk"], "PUBKEY")
        checkEqual(p["fp"], "chrome"); checkEqual(p["sni"], "www.example.com"); checkEqual(p["sid"], "abcd")
        checkEqual(p["flow"], "xtls-rprx-vision"); checkEqual(p["encryption"], "none")
        checkEqual(c.fragment, "Reality 443-anna")
    }
    await test("VLESS WS TLS: путь, host, sni, alpn; flow не добавляется") {
        let ib = inbound([
            "id": 1, "protocol": "vless", "port": 8443,
            "streamSettings": [
                "network": "ws", "security": "tls",
                "wsSettings": ["path": "/ws", "headers": ["Host": "cdn.example.com"]],
                "tlsSettings": [
                    "serverName": "cdn.example.com", "alpn": ["h2", "http/1.1"],
                    "settings": ["fingerprint": "firefox"],
                ],
            ],
        ])
        let p = q(ShareLink.make(inbound: ib, client: client(flow: "xtls-rprx-vision"), host: "h")!)
        checkEqual(p["type"], "ws"); checkEqual(p["path"], "/ws"); checkEqual(p["host"], "cdn.example.com")
        checkEqual(p["security"], "tls"); checkEqual(p["sni"], "cdn.example.com"); checkEqual(p["alpn"], "h2,http/1.1")
        checkEqual(p["fp"], "firefox")
        check(p["flow"] == nil, "flow только для TCP с TLS/Reality")
    }
    await test("gRPC, XHTTP и HTTP-заголовки TCP") {
        let g = q(
            ShareLink.make(
                inbound: inbound([
                    "id": 1, "protocol": "vless", "port": 1,
                    "streamSettings": ["network": "grpc", "grpcSettings": ["serviceName": "svc", "multiMode": true]],
                ]), client: client(), host: "h")!)
        checkEqual(g["serviceName"], "svc"); checkEqual(g["mode"], "multi")
        let x = q(
            ShareLink.make(
                inbound: inbound([
                    "id": 1, "protocol": "vless", "port": 1,
                    "streamSettings": ["network": "xhttp", "xhttpSettings": ["path": "/x", "host": "h.example", "mode": "auto"]],
                ]), client: client(), host: "h")!)
        checkEqual(x["path"], "/x"); checkEqual(x["host"], "h.example"); checkEqual(x["mode"], "auto")
        let t = q(
            ShareLink.make(
                inbound: inbound([
                    "id": 1, "protocol": "vless", "port": 1,
                    "streamSettings": [
                        "network": "tcp",
                        "tcpSettings": [
                            "header": [
                                "type": "http",
                                "request": ["path": ["/p"], "headers": ["Host": ["a.example"]]],
                            ]
                        ],
                    ],
                ]), client: client(), host: "h")!)
        checkEqual(t["headerType"], "http"); checkEqual(t["path"], "/p"); checkEqual(t["host"], "a.example")
    }
    await test("IPv6 в квадратных скобках") {
        let link = ShareLink.make(inbound: inbound(["id": 1, "protocol": "vless", "port": 443]), client: client(), host: "2001:db8::1")!
        check(link.contains("@[2001:db8::1]:443"), link)
    }
    await test("Trojan использует пароль клиента") {
        let link = ShareLink.make(
            inbound: inbound([
                "id": 1, "protocol": "trojan", "port": 443,
                "streamSettings": ["network": "tcp", "security": "tls"],
            ]),
            client: client(password: "p@ss"), host: "h")!
        check(link.hasPrefix("trojan://p@ss@h:443?"), link)
    }
    await test("VMess: base64 JSON с адресом, портом и id") {
        let link = ShareLink.make(
            inbound: inbound([
                "id": 1, "remark": "VM", "protocol": "vmess", "port": 10086,
                "streamSettings": ["network": "ws", "security": "tls", "wsSettings": ["path": "/v"]],
            ]),
            client: client(), host: "h")!
        check(link.hasPrefix("vmess://"))
        let o = jsonObject(Data(base64Encoded: String(link.dropFirst(8))))
        checkEqual(o["add"] as? String, "h"); checkEqual(o["port"] as? String, "10086")
        checkEqual(o["id"] as? String, "uuid-1"); checkEqual(o["net"] as? String, "ws")
        checkEqual(o["tls"] as? String, "tls"); checkEqual(o["path"] as? String, "/v"); checkEqual(o["ps"] as? String, "VM-anna")
    }
    await test("Shadowsocks 2022: метод, ключ сервера и клиента") {
        let link = ShareLink.make(
            inbound: inbound([
                "id": 1, "protocol": "shadowsocks", "port": 8388,
                "settings": ["method": "2022-blake3-aes-256-gcm", "password": "SERVERKEY"],
            ]),
            client: client(password: "CLIENTKEY"), host: "h")!
        check(link.hasPrefix("ss://"))
        var user = String(link.dropFirst(5).prefix { $0 != "@" })
        user = user.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while user.count % 4 != 0 { user += "=" }
        checkEqual(String(data: Data(base64Encoded: user)!, encoding: .utf8), "2022-blake3-aes-256-gcm:SERVERKEY:CLIENTKEY")
        check(link.contains("@h:8388#"))
    }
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
    await test("протоколы без ссылок → nil") {
        check(ShareLink.make(inbound: inbound(["id": 1, "protocol": "wireguard", "port": 1]), client: client(), host: "h") == nil)
        check(ShareLink.make(inbound: inbound(["id": 1, "protocol": "socks", "port": 1]), client: client(), host: "h") == nil)
    }
}
