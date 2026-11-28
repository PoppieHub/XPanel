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

    static func make(inbound ib: Inbound, client c: PanelClient, host: String) -> String? {
        let s = ib.stream
        let net = ib.network
        let sec = ib.security
        var q: [(String, String)] = [("type", net)]
        let hostPart = host.contains(":") ? "[\(host)]" : host
        let name = (ib.remark.isEmpty ? "" : ib.remark + "-") + c.email

        switch sec {
        case "reality":
            let r = s["realitySettings"]
            q.append(("security", "reality"))
            q.append(("pbk", r["settings"]["publicKey"].str))
            q.append(("fp", r["settings"]["fingerprint"].string ?? "chrome"))
            if let sni = r["serverNames"][0].string { q.append(("sni", sni)) }
            if let sid = r["shortIds"][0].string { q.append(("sid", sid)) }
            if let spx = r["settings"]["spiderX"].string, !spx.isEmpty { q.append(("spx", spx)) }
        case "tls":
            let t = s["tlsSettings"]
            q.append(("security", "tls"))
            if let sni = t["serverName"].string, !sni.isEmpty { q.append(("sni", sni)) }
            if let fp = t["settings"]["fingerprint"].string, !fp.isEmpty { q.append(("fp", fp)) }
            let alpn = t["alpn"].array.map(\.str).filter { !$0.isEmpty }
            if !alpn.isEmpty { q.append(("alpn", alpn.joined(separator: ","))) }
        default:
            q.append(("security", "none"))
        }

        switch net {
        case "ws":
            let w = s["wsSettings"]
            q.append(("path", w["path"].string ?? "/"))
            let h = w["host"].string ?? w["headers"]["Host"].str
            if !h.isEmpty { q.append(("host", h)) }
        case "grpc":
            let g = s["grpcSettings"]
            q.append(("serviceName", g["serviceName"].str))
            if g["multiMode"].bool { q.append(("mode", "multi")) }
        case "xhttp", "splithttp":
            let x = s["xhttpSettings"].isNull ? s["splithttpSettings"] : s["xhttpSettings"]
            q.append(("path", x["path"].string ?? "/"))
            if let h = x["host"].string, !h.isEmpty { q.append(("host", h)) }
            if let m = x["mode"].string, !m.isEmpty { q.append(("mode", m)) }
        case "httpupgrade":
            let x = s["httpupgradeSettings"]
            q.append(("path", x["path"].string ?? "/"))
            if let h = x["host"].string, !h.isEmpty { q.append(("host", h)) }
        case "tcp":
            let h = s["tcpSettings"]["header"]
            if h["type"].str == "http" {
                q.append(("headerType", "http"))
                if let p = h["request"]["path"][0].string { q.append(("path", p)) }
                if let hh = h["request"]["headers"]["Host"][0].string { q.append(("host", hh)) }
            }
        default: break
        }

        func query(_ items: [(String, String)]) -> String {
            var comps = URLComponents()
            comps.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
            return comps.percentEncodedQuery ?? ""
        }
        let frag = name.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? name

        switch ib.proto {
        case "vless":
            var items = q
            items.insert(("encryption", ib.settings["encryption"].string ?? "none"), at: 1)
            if !c.flow.isEmpty, ib.supportsFlow { items.append(("flow", c.flow)) }
            return "vless://\(c.uuid)@\(hostPart):\(ib.port)?\(query(items))#\(frag)"
        case "trojan":
            return "trojan://\(c.password)@\(hostPart):\(ib.port)?\(query(q))#\(frag)"
        case "vmess":
            let d = Dictionary(uniqueKeysWithValues: q)
            let obj: [String: Any] = [
                "v": "2", "ps": name, "add": host, "port": "\(ib.port)", "id": c.uuid, "aid": "0",
                "scy": "auto", "net": net, "type": d["headerType"] ?? "none",
                "host": d["host"] ?? "", "path": d["path"] ?? d["serviceName"] ?? "",
                "tls": sec == "tls" ? "tls" : "", "sni": d["sni"] ?? "", "fp": d["fp"] ?? "", "alpn": d["alpn"] ?? "",
            ]
            return "vmess://" + Data(jsonString(obj).utf8).base64EncodedString()
        case "shadowsocks":
            let method = ib.settings["method"].str
            var secret = c.password
            if method.hasPrefix("2022"), let server = ib.settings["password"].string, !server.isEmpty {
                secret = server + ":" + c.password
            }
            let user = Data("\(method):\(secret)".utf8).base64EncodedString()
                .replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
            return "ss://\(user)@\(hostPart):\(ib.port)#\(frag)"
        default:
            return nil
        }
    }
}
