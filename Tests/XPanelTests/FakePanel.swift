import Foundation

@MainActor
final class FakePanel {
    let v3: Bool
    var token: String?
    var user = "admin", pass = "secret"
    var twoFactor = false, otp = "123456"
    var loggedIn = false
    let csrf = "csrf-token-1"
    var requireCSRF = true
    var setEnableMissing = false
    var bulkMissing = false
    var xrayRunning = true
    /// Сколько ещё запросов статуса отдавать старое состояние (как кэш 3x-ui)
    var staleStatusReads = 0
    var xrayIgnoresCommands = false
    var failSetEnable = false
    /// Сколько запросов статуса панель «лежит» (перезапуск, обновление)
    var panelDown = 0
    var updateResult = "success"
    var pendingUpdateReads = 1
    var installedXray: String?
    /// Журнал доступа Xray: "none" — выключен (так в 3x-ui по умолчанию), тогда xraylogs отдаёт null
    var accessLog = "./access.log"

    private func addClients(_ items: [[String: Any]]) {
        for it in items {
            guard var c = it["client"] as? [String: Any] else { continue }
            c["uuid"] = UUID().uuidString.lowercased()
            c["inboundIds"] = it["inboundIds"] ?? []
            c["traffic"] = ["up": 0, "down": 0]
            clientsV3.append(c)
        }
    }

    var inbounds: [[String: Any]]
    var clientsV3: [[String: Any]]
    var onlines = ["anna"]
    /// Панель ответила «удалён», но клиент остался в списке
    var keepDeletedClients = false
    var status: [String: Any] = [
        "cpu": 12.5, "cpuCores": 2,
        "mem": ["current": 1_000_000_000, "total": 4_000_000_000],
        "disk": ["current": 10_000_000_000, "total": 40_000_000_000],
        "swap": ["current": 0, "total": 0],
        "netIO": ["up": 1000, "down": 2000],
        "netTraffic": ["sent": 5_000_000, "recv": 7_000_000],
        "uptime": 3600, "loads": [0.1, 0.2, 0.3], "tcpCount": 10, "udpCount": 2,
        "xray": ["state": "running", "errorMsg": "", "version": "26.1.1"],
        "panelVersion": "3.4.1",
        "publicIP": ["ipv4": "203.0.113.5", "ipv6": "N/A"],
    ]

    static var realityStream: [String: Any] {
        [
            "network": "tcp", "security": "reality",
            "realitySettings": [
                "serverNames": ["www.example.com"], "shortIds": ["abcd"],
                "settings": ["publicKey": "PUBKEY", "fingerprint": "chrome", "spiderX": "/"],
            ],
        ]
    }

    init(v3: Bool) {
        self.v3 = v3
        let annaV2: [String: Any] = [
            "id": "11111111-1111-1111-1111-111111111111", "email": "anna", "enable": true,
            "totalGB": 0, "expiryTime": 0, "limitIp": 0, "flow": "xtls-rprx-vision", "subId": "sub1",
        ]
        let stats: [[String: Any]] = [["email": "anna", "up": 100, "down": 200, "inboundId": 1]]
        if v3 {
            inbounds = [
                [
                    "id": 1, "remark": "Reality", "protocol": "vless", "port": 443, "enable": true,
                    "up": 1, "down": 2, "total": 0, "tag": "in-443",
                    "settings": ["clients": [annaV2], "decryption": "none"],
                    "streamSettings": FakePanel.realityStream, "clientStats": stats,
                ],
                [
                    "id": 2, "remark": "Trojan", "protocol": "trojan", "port": 8443, "enable": false,
                    "settings": ["clients": []], "streamSettings": ["network": "ws", "security": "tls"],
                ],
                [
                    "id": 3, "remark": "hysteria2 🇫🇮", "protocol": "hysteria", "port": 443, "enable": true,
                    "settings": ["clients": []],
                    "streamSettings": [
                        "network": "hysteria", "security": "tls",
                        "tlsSettings": ["serverName": "fi.example.com"],
                    ],
                ],
            ]
        } else {
            // 2.x: settings/streamSettings — строки с JSON
            inbounds = [
                [
                    "id": 1, "remark": "Reality", "protocol": "vless", "port": 443, "enable": true,
                    "up": 1, "down": 2, "total": 0, "tag": "in-443",
                    "settings": String(data: jsonData(["clients": [annaV2], "decryption": "none"]), encoding: .utf8)!,
                    "streamSettings": String(data: jsonData(FakePanel.realityStream), encoding: .utf8)!,
                    "sniffing": "{}", "clientStats": stats,
                ]
            ]
        }
        clientsV3 = [
            [
                "id": 7, "email": "anna", "uuid": "11111111-1111-1111-1111-111111111111", "subId": "sub1",
                "enable": true, "totalGB": 10_737_418_240, "expiryTime": 0, "limitIp": 2, "flow": "xtls-rprx-vision",
                "inboundIds": [1], "traffic": ["up": 100, "down": 200], "tgId": 12_345, "reset": 30, "limitHwid": 3,
                "group": "family",
            ]
        ]
    }

    func install(basePath: String) {
        MockURL.reset(basePath: basePath)
        MockURL.handler = { r in self.handle(r) }
    }

    private func authorized(_ r: MockURL.Req) -> Bool {
        if let t = token, r.headers["Authorization"] == "Bearer \(t)" { return true }
        return loggedIn
    }

    private func handle(_ r: MockURL.Req) -> MockURL.Resp {
        let p = r.path
        if p == "" || p == "login" && r.method == "GET" {
            return MockURL.status(200, "<html><body>login</body></html>", type: "text/html")
        }
        if p == "getTwoFactorEnable" { return MockURL.ok(twoFactor) }
        if p == "login" {
            var u = r.json["username"] as? String, pw = r.json["password"] as? String
            var code = r.json["twoFactorCode"] as? String
            if u == nil { u = r.form["username"]; pw = r.form["password"]; code = r.form["twoFactorCode"] }
            guard u == user, pw == pass else { return MockURL.fail("Wrong username or password") }
            if twoFactor && code != otp { return MockURL.fail("Invalid 2FA code") }
            loggedIn = true
            return MockURL.ok()
        }
        if p == "csrf-token" { return authorized(r) ? MockURL.ok(csrf) : MockURL.status(401) }

        guard authorized(r) else { return MockURL.status(401, "{}", type: "application/json") }
        if v3, requireCSRF, r.method == "POST", r.headers["Authorization"] == nil, r.headers["X-CSRF-Token"] != csrf {
            return MockURL.status(403, "{}", type: "application/json")
        }
        if (p == "panel/api/server/status" || p == "server/status"), panelDown > 0 {
            panelDown -= 1
            return MockURL.status(502)
        }
        if r.method == "POST", p.hasPrefix("panel/api/server/installXray/") || p.hasPrefix("server/installXray/") {
            installedXray = String(p.split(separator: "/").last ?? "")
            return MockURL.ok()
        }
        switch (r.method, p) {
        case ("GET", "panel/api/server/getXrayVersion") where v3, ("POST", "server/getXrayVersion") where !v3:
            return MockURL.ok(["v26.3.27", "v25.10.31"])
        case ("POST", "panel/api/setting/restartPanel") where v3, ("POST", "panel/setting/restartPanel") where !v3:
            panelDown = 2
            return MockURL.ok()
        case ("GET", "panel/api/server/getPanelUpdateInfo") where v3:
            return MockURL.ok(["channel": "stable", "currentVersion": "3.4.1", "latestVersion": "3.11.0", "updateAvailable": true])
        case ("POST", "panel/api/server/updatePanel") where v3:
            panelDown = 1
            return MockURL.ok(["runId": "42"])
        case ("GET", "panel/api/server/getUpdateStatus") where v3:
            if pendingUpdateReads > 0 { pendingUpdateReads -= 1; return MockURL.ok(["runId": "42", "state": "pending"]) }
            return MockURL.ok(["runId": "42", "state": updateResult, "exitCode": updateResult == "success" ? 0 : 1])
        default: break
        }
        return v3 ? routeV3(r) : routeV2(r)
    }

    private func routeV3(_ r: MockURL.Req) -> MockURL.Resp {
        let p = r.path
        switch (r.method, p) {
        case ("GET", "panel/api/server/status"):
            var s = status
            if staleStatusReads > 0 {
                staleStatusReads -= 1
            } else {
                s["xray"] = ["state": xrayRunning ? "running" : "stop", "errorMsg": "", "version": "26.1.1"]
            }
            if staleStatusReads > 0 || s["xray"] == nil { s["xray"] = status["xray"] }
            return MockURL.ok(s)
        case ("POST", "panel/api/server/stopXrayService"):
            status["xray"] = ["state": xrayRunning ? "running" : "stop", "errorMsg": "", "version": "26.1.1"]
            if !xrayIgnoresCommands { xrayRunning = false; staleStatusReads = 2 }
            return MockURL.ok()
        case ("GET", "panel/api/inbounds/list"): return MockURL.ok(inbounds)
        case ("GET", "panel/api/clients/list"): return MockURL.ok(clientsV3)
        case ("POST", "panel/api/clients/onlines"): return MockURL.ok(onlines)
        case ("POST", "panel/api/clients/lastOnline"): return MockURL.ok(["anna": 1_700_000_000_000])
        case ("POST", "panel/api/clients/add"):
            addClients([r.json])
            return MockURL.ok()
        case ("POST", "panel/api/clients/bulkCreate"):
            if bulkMissing { return MockURL.status(404) }
            let items = (try? JSONSerialization.jsonObject(with: r.body ?? Data())) as? [[String: Any]] ?? []
            addClients(items)
            return MockURL.ok(["created": items.count])
        case ("POST", "panel/api/inbounds/add"): return MockURL.ok(["id": 9])
        case ("GET", "panel/api/server/getNewX25519Cert"): return MockURL.ok(["privateKey": "PRIV", "publicKey": "PUB"])
        case ("POST", "panel/api/server/restartXrayService"):
            status["xray"] = ["state": xrayRunning ? "running" : "stop", "errorMsg": "", "version": "26.1.1"]
            if !xrayIgnoresCommands { xrayRunning = true; staleStatusReads = 2 }
            return MockURL.ok()
        case ("POST", "panel/api/setting/all"):
            return MockURL.ok([
                "subEnable": true, "subPort": 2096, "subPath": "/sub/", "subDomain": "sub.example.com",
                "subURI": "", "subCertFile": "/root/cert.pem", "subJsonEnable": true, "subJsonPath": "/json/",
                "subClashEnable": false, "subClashPath": "/clash/",
            ])
        case ("GET", "panel/api/server/getConfigJson"):
            return MockURL.ok(["log": ["access": accessLog, "loglevel": "warning"], "inbounds": [] as [Any]])
        case ("POST", "panel/api/server/xraylogs/300") where accessLog == "none":
            return MockURL.ok()
        case ("POST", "panel/api/server/xraylogs/300"):
            return MockURL.ok([
                [
                    "DateTime": "2026-01-01 10:00:00", "Email": "anna", "Event": 0, "FromAddress": "192.0.2.25:5",
                    "ToAddress": "example.com:443", "Inbound": "in-443", "Outbound": "direct",
                ]
            ])
        case ("GET", "panel/api/clients/subLinks/sub1"):
            return MockURL.ok(["vless://u@h:443?type=tcp#Reality-anna", "vless://u@h:443?type=tcp#Reality-bob"])
        default: break
        }
        if r.method == "GET", p.hasPrefix("panel/api/clients/subLinks/") {
            let sub = String(p.dropFirst("panel/api/clients/subLinks/".count))
            guard let c = clientsV3.first(where: { $0["subId"] as? String == sub }) else { return MockURL.ok([String]()) }
            let email = c["email"] as? String ?? ""
            // Адрес в ссылке — из запроса: через туннель это localhost, если не передан X-Forwarded-Host
            let host = r.headers["X-Forwarded-Host"] ?? "localhost"
            let links = ((c["inboundIds"] as? [Int]) ?? []).map { id -> String in
                id == 3
                    ? "hysteria2://auth@fi.example.com:443?sni=fi.example.com#hysteria2-\(email)"
                    : "vless://\(c["uuid"] as? String ?? "")@\(host):443?type=xhttp#Reality-\(email)"
            }
            return MockURL.ok(links)
        }
        if r.method == "POST", p.hasPrefix("panel/api/inbounds/setEnable/") {
            if failSetEnable { return MockURL.fail("Порт занят") }
            if setEnableMissing { return MockURL.status(404) }
            let id = Int(p.split(separator: "/").last ?? "") ?? 0
            if let i = inbounds.firstIndex(where: { $0["id"] as? Int == id }) { inbounds[i]["enable"] = r.json["enable"] }
            return MockURL.ok()
        }
        if r.method == "POST", p.hasPrefix("panel/api/inbounds/update/") { return MockURL.ok() }
        if r.method == "POST", p.hasPrefix("panel/api/inbounds/del/") { return MockURL.ok() }
        if r.method == "POST", p.hasPrefix("panel/api/clients/update/") {
            // Как 3x-ui 3.11: клиент заменяется целиком, непереданное обнуляется; ключи протоколов остаются
            let email = String(p.dropFirst("panel/api/clients/update/".count)).removingPercentEncoding ?? ""
            guard let i = clientsV3.firstIndex(where: { $0["email"] as? String == email }) else { return MockURL.fail("not found") }
            let b = r.json
            let old = clientsV3[i]
            var c: [String: Any] = [
                "enable": false, "totalGB": 0, "expiryTime": 0, "limitIp": 0, "tgId": 0, "reset": 0, "limitHwid": 0,
                "group": "", "comment": "", "flow": "",
            ]
            for (k, v) in b { c[k] = v }
            for k in ["id", "uuid", "password", "inboundIds", "traffic"] { c[k] = old[k] }
            if (c["subId"] as? String ?? "").isEmpty { c["subId"] = old["subId"] }
            clientsV3[i] = c
            return MockURL.ok()
        }
        if r.method == "POST", p.hasPrefix("panel/api/clients/del/") {
            let email = String(p.dropFirst("panel/api/clients/del/".count)).removingPercentEncoding ?? ""
            if !keepDeletedClients { clientsV3.removeAll { $0["email"] as? String == email } }
            return MockURL.ok()
        }
        if r.method == "POST", p.hasPrefix("panel/api/clients/") { return MockURL.ok() }  // attach/detach/resetTraffic
        return MockURL.status(404)
    }

    private func routeV2(_ r: MockURL.Req) -> MockURL.Resp {
        let p = r.path
        switch (r.method, p) {
        case (_, "panel/api/clients/list"), (_, "panel/api/server/status"): return MockURL.status(404)
        case ("POST", "server/status"): return MockURL.ok(status)
        case ("GET", "panel/api/inbounds/list"): return MockURL.ok(inbounds)
        case ("POST", "panel/api/inbounds/onlines"): return MockURL.ok(onlines)
        case ("POST", "panel/api/inbounds/lastOnline"): return MockURL.ok(["anna": 1_700_000_000])
        case ("POST", "panel/api/inbounds/addClient"): return MockURL.ok()
        case ("POST", "server/restartXrayService"): return MockURL.ok()
        case ("POST", "server/getNewX25519Cert"): return MockURL.ok(["privateKey": "PRIV", "publicKey": "PUB"])
        case ("POST", "panel/api/inbounds/add"): return MockURL.ok(["id": 9])
        default: break
        }
        if r.method == "POST", p.hasPrefix("panel/api/inbounds/updateClient/") { return MockURL.ok() }
        if r.method == "POST", p.contains("/delClient/") { return MockURL.ok() }
        if r.method == "POST", p.contains("/resetClientTraffic/") { return MockURL.ok() }
        if r.method == "POST", p.hasPrefix("panel/api/inbounds/update/") { return MockURL.ok() }
        return MockURL.status(404)
    }
}
