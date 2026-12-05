import Foundation

enum DemoServers {
    static var enabled: Bool { ProcessInfo.processInfo.environment["XPANEL_DEMO"] != nil }

    /// Первый сервер «подключён» к демо-панели: самоснимки и разработка моста управления работают без сети
    @MainActor
    static func attachPreview(store: ServerStore, tunnels: TunnelManager) {
        guard let s = store.servers.first else { return }
        let p = PanelSession(server: s, host: ResolvedHost(hostname: s.host, port: 22, knownHostsFiles: []))
        p.loadPreview()
        tunnels.tunnel(for: s).attachPreview(p)
    }

    /// XPANEL_DEMO=overflow — длинные имена, десятки серверов, сервер с неверными полями
    static func list() -> [Server] {
        var s = Server()
        s.name = L("service.demo.amsterdam"); s.host = "ams.example.net"; s.tint = 0; s.localPort = 28100
        var f = Server()
        f.name = L("service.demo.frankfurt"); f.host = "fra.example.net"; f.tint = 3; f.symbol = "🇩🇪"; f.localPort = 28101
        guard ProcessInfo.processInfo.environment["XPANEL_DEMO"] == "overflow" else { return [s, f] }
        s.name = L("service.demo.longName"); s.host = "very-long-hostname-for-testing.ams.example.net"
        var bad = Server()
        bad.name = L("service.demo.broken"); bad.host = "-bad host"; bad.localPort = 28102; bad.panelPort = 99999
        return [s, f, bad]
            + (1...22).map { i in
                var x = Server()
                x.name = i % 3 == 0 ? L("service.demo.longNumbered \(i)") : L("service.demo.node \(i)")
                x.host = "node\(i).example.net"; x.tint = i % 8; x.localPort = 28110 + i
                return x
            }
    }
}

extension PanelSession {
    func loadPreview() {
        var s = ServerStatus()
        s.cpu = 23; s.cpuCores = 4
        s.memCur = 1.4e9; s.memTotal = 3.9e9
        s.diskCur = 14.2e9; s.diskTotal = 40e9
        s.swapCur = 0.2e9; s.swapTotal = 1e9
        s.netUp = 3.1e6; s.netDown = 2.4e6; s.sent = 812e9; s.recv = 790e9
        s.uptime = 1_210_000; s.loads = [0.42, 0.38, 0.31]; s.tcp = 214; s.udp = 31
        s.xrayState = .running; s.xrayVersion = "26.3.27"; s.panelVersion = "3.4.1"; s.ipv4 = "203.0.113.24"
        let history = (0..<90).map { i in
            let t = Double(i)
            return NetSample(
                id: i,
                up: 2.2e6 + sin(t / 6) * 1.1e6 + Double((i * 37) % 11) * 1e5,
                down: 1.8e6 + cos(t / 8) * 0.9e6 + Double((i * 53) % 7) * 1e5)
        }
        func ib(
            _ id: Int, _ remark: String, _ proto: String, _ port: Int, _ net: String, _ sec: String, _ up: Double, _ down: Double,
            _ en: Bool
        ) -> Inbound {
            Inbound(
                .object([
                    "id": .number(Double(id)), "remark": .string(remark), "protocol": .string(proto), "port": .number(Double(port)),
                    "enable": .bool(en), "up": .number(up), "down": .number(down), "tag": .string("in-\(port)"),
                    "streamSettings": .object(["network": .string(net), "security": .string(sec)]),
                ]))
        }
        let inbounds = [
            ib(1, "Reality 443", "vless", 443, "tcp", "reality", 412e9, 1.9e12, true),
            ib(2, "XHTTP CDN", "vless", 8443, "xhttp", "tls", 96e9, 380e9, true),
            ib(3, "Trojan запасной", "trojan", 2096, "ws", "tls", 3e9, 11e9, false),
        ]
        func cl(_ e: String, _ ids: [Int], _ used: Double, _ total: Double, _ days: Int?, _ en: Bool, _ comment: String = "") -> PanelClient
        {
            PanelClient(
                email: e, uuid: UUID().uuidString.lowercased(), subId: "", enable: en,
                totalBytes: Int64(total), expiryTime: days.map { Int64((Date().timeIntervalSince1970 + Double($0) * 86400) * 1000) } ?? 0,
                limitIp: 2, comment: comment, flow: "xtls-rprx-vision", inboundIds: ids,
                up: Int64(used * 0.1), down: Int64(used * 0.9), raw: .null)
        }
        let clients = [
            cl("anna", [1], 38e9, 100e9, 21, true, "ноутбук и телефон"), cl("mark", [1, 2], 212e9, 0, nil, true),
            cl("dad", [1], 9.6e9, 50e9, 3, true), cl("test-ios", [2], 49e9, 50e9, 40, true),
            cl("old-router", [3], 1e9, 10e9, -5, false),
        ]
        previewUpdate = PanelUpdateInfo(current: "3.4.1", latest: "3.11.0", available: true)
        previewLinks = Dictionary(
            uniqueKeysWithValues: clients.map { c in
                let links = c.inboundIds.compactMap { id in inbounds.first { $0.id == id } }.map { ib in
                    "\(ib.proto)://\(c.uuid)@203.0.113.24:\(ib.port)?type=\(ib.network)&security=\(ib.security)&pbk=demo&fp=chrome#\(ib.remark)-\(c.email)"
                        .replacingOccurrences(of: " ", with: "%20")
                }
                return (c.email, links)
            })
        remote = { _ in ProcResult(code: 0, out: "") }
        previewAccessLogOff = true
        loadScannersPreview()
        if ProcessInfo.processInfo.environment["XPANEL_DEMO"] == "overflow" {
            s.cpu = 100; s.memCur = s.memTotal; s.diskCur = s.diskTotal * 0.999; s.sent = 9.8e15; s.recv = 1.2e16
            s.xrayState = .stopped;
            s.xrayError =
                "Failed to start: main: failed to load config files: [/usr/local/x-ui/bin/config.json] > infra/conf: failed to build inbound config with tag inbound-443 > infra/conf: invalid REALITY privateKey"
            s.uptime = 400 * 86400; s.tcp = 123_456; s.udp = 98_765
            let protocols = ["vless", "vmess", "trojan", "shadowsocks", "hysteria2"]
            let networks = ["tcp", "xhttp", "ws", "grpc"]
            let big = (4...43).map { i -> Inbound in
                let name = i % 4 == 0 ? "Очень длинное название инбаунда для проверки переносов \(i)" : "Нода \(i)"
                let used = Double(i) * 1e14
                let total = Double(i) * 3e14
                return ib(i, name, protocols[i % 5], 10_000 + i, networks[i % 4], "reality", used, total, i % 3 != 0)
            }
            let many = (1...400).map { i -> PanelClient in
                let name = i % 7 == 0 ? "очень-длинное-имя-клиента-для-проверки-обрезки-\(i)@example.com" : "user\(i)"
                let ids = i % 5 == 0 ? Array(1...20) : [1, 2, 3]
                let used = Double(i) * 7e12
                let total: Double = i % 2 == 0 ? 0 : 1e13
                let days: Int? = i % 4 == 0 ? nil : (i % 9) - 4
                let comment = i % 11 == 0 ? "Комментарий очень длинный, чтобы посмотреть, как он обрезается в строке списка клиентов" : ""
                return cl(name, ids, used, total, days, i % 6 != 0, comment)
            }
            applySnapshot(
                status: s, history: history, inbounds: inbounds + big, clients: clients + many,
                onlines: Set((1...150).map { "user\($0)" }), lastOnline: [:])
            return
        }
        applySnapshot(
            status: s, history: history, inbounds: inbounds, clients: clients,
            onlines: ["anna", "mark"], lastOnline: ["dad": Date().addingTimeInterval(-3600 * 5)])
    }

}
