import Foundation

enum ShareLink {
    /// Ссылка, собранная панелью по запросу через туннель, указывает на localhost — подставляем адрес сервера
    static func replacingLoopbackHost(_ link: String, with host: String) -> String {
        guard !host.isEmpty, let at = link.range(of: "@") else { return link }
        let rest = link[at.upperBound...]
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        for loop in ["localhost:", "127.0.0.1:", "[::1]:"] where rest.hasPrefix(loop) {
            return String(link[..<at.upperBound]) + h + ":" + rest.dropFirst(loop.count)
        }
        return link
    }

    /// Запасной путь для 2.x: ссылку собираем сами, если панель не отдала свою
    static func make(inbound ib: Inbound, client c: PanelClient, host: String) -> String? {
        let params = [("type", ib.network)] + security(ib) + transport(ib)
        let hostPart = host.contains(":") ? "[\(host)]" : host
        let name = (ib.remark.isEmpty ? "" : ib.remark + "-") + c.email
        let fragment = name.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? name
        switch ib.proto {
        case "vless":
            var items = params
            items.insert(("encryption", ib.settings["encryption"].string ?? "none"), at: 1)
            if !c.flow.isEmpty, ib.supportsFlow { items.append(("flow", c.flow)) }
            return "vless://\(c.uuid)@\(hostPart):\(ib.port)?\(query(items))#\(fragment)"
        case "trojan":
            return "trojan://\(c.password)@\(hostPart):\(ib.port)?\(query(params))#\(fragment)"
        case "vmess":
            return vmess(ib, c, host: host, name: name, params: Dictionary(params) { first, _ in first })
        case "shadowsocks":
            return "ss://\(shadowsocksUser(ib, c))@\(hostPart):\(ib.port)#\(fragment)"
        default:
            return nil
        }
    }

    private static func security(_ ib: Inbound) -> [(String, String)] {
        let s = ib.stream
        switch ib.security {
        case "reality":
            let r = s["realitySettings"]
            var q = [
                ("security", "reality"), ("pbk", r["settings"]["publicKey"].str), ("fp", r["settings"]["fingerprint"].string ?? "chrome"),
            ]
            if let sni = r["serverNames"][0].string { q.append(("sni", sni)) }
            if let sid = r["shortIds"][0].string { q.append(("sid", sid)) }
            if let spx = r["settings"]["spiderX"].string, !spx.isEmpty { q.append(("spx", spx)) }
            return q
        case "tls":
            let t = s["tlsSettings"]
            var q = [("security", "tls")]
            if let sni = t["serverName"].string, !sni.isEmpty { q.append(("sni", sni)) }
            if let fp = t["settings"]["fingerprint"].string, !fp.isEmpty { q.append(("fp", fp)) }
            let alpn = t["alpn"].array.map(\.str).filter { !$0.isEmpty }
            if !alpn.isEmpty { q.append(("alpn", alpn.joined(separator: ","))) }
            return q
        default:
            return [("security", "none")]
        }
    }

    private static func transport(_ ib: Inbound) -> [(String, String)] {
        let s = ib.stream
        switch ib.network {
        case "ws":
            let w = s["wsSettings"]
            let h = w["host"].string ?? w["headers"]["Host"].str
            return [("path", w["path"].string ?? "/")] + (h.isEmpty ? [] : [("host", h)])
        case "grpc":
            let g = s["grpcSettings"]
            return [("serviceName", g["serviceName"].str)] + (g["multiMode"].bool ? [("mode", "multi")] : [])
        case "xhttp", "splithttp":
            let x = s["xhttpSettings"].isNull ? s["splithttpSettings"] : s["xhttpSettings"]
            return [("path", x["path"].string ?? "/")] + nonEmpty("host", x["host"].string) + nonEmpty("mode", x["mode"].string)
        case "httpupgrade":
            let x = s["httpupgradeSettings"]
            return [("path", x["path"].string ?? "/")] + nonEmpty("host", x["host"].string)
        case "tcp":
            let h = s["tcpSettings"]["header"]
            guard h["type"].str == "http" else { return [] }
            return [("headerType", "http")] + nonEmpty("path", h["request"]["path"][0].string)
                + nonEmpty("host", h["request"]["headers"]["Host"][0].string)
        default:
            return []
        }
    }

    private static func nonEmpty(_ key: String, _ value: String?) -> [(String, String)] {
        guard let value, !value.isEmpty else { return [] }
        return [(key, value)]
    }

    private static func query(_ items: [(String, String)]) -> String {
        var comps = URLComponents()
        comps.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        return comps.percentEncodedQuery ?? ""
    }

    /// VMess — JSON в base64, а не URL с параметрами
    private static func vmess(_ ib: Inbound, _ c: PanelClient, host: String, name: String, params d: [String: String]) -> String {
        let obj: [String: Any] = [
            "v": "2", "ps": name, "add": host, "port": "\(ib.port)", "id": c.uuid, "aid": "0",
            "scy": "auto", "net": ib.network, "type": d["headerType"] ?? "none",
            "host": d["host"] ?? "", "path": d["path"] ?? d["serviceName"] ?? "",
            "tls": ib.security == "tls" ? "tls" : "", "sni": d["sni"] ?? "", "fp": d["fp"] ?? "", "alpn": d["alpn"] ?? "",
        ]
        return "vmess://" + Data(jsonString(obj).utf8).base64EncodedString()
    }

    /// Shadowsocks 2022: секрет — «ключ сервера:ключ клиента»; base64 в URL-безопасном виде без «=»
    private static func shadowsocksUser(_ ib: Inbound, _ c: PanelClient) -> String {
        let method = ib.settings["method"].str
        var secret = c.password
        if method.hasPrefix("2022"), let server = ib.settings["password"].string, !server.isEmpty {
            secret = server + ":" + c.password
        }
        return Data("\(method):\(secret)".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }
}
