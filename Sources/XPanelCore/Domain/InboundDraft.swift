import Foundation

/// Черновик инбаунда для копии и правки JSON
struct InboundDraft: Equatable {
    var remark = ""
    var port = 443
    var proto = "vless"
    var listen = ""
    var settings = "{}"
    var stream = "{}"
    var sniffing = "{}"

    var settingsJSON: [String: Any]? { InboundBuilder.object(settings) }
    var streamJSON: [String: Any]? { InboundBuilder.object(stream) }
    var sniffingJSON: [String: Any]? { InboundBuilder.object(sniffing) }

    var summary: String {
        var parts = [proto, (streamJSON?["network"] as? String) ?? "tcp"]
        if let s = streamJSON?["security"] as? String, s != "none" { parts.append(s) }
        return parts.joined(separator: ", ")
    }

    static func == (a: InboundDraft, b: InboundDraft) -> Bool {
        a.remark == b.remark && a.port == b.port && a.proto == b.proto && a.listen == b.listen
            && a.settings == b.settings && a.stream == b.stream && a.sniffing == b.sniffing
    }
}

enum InboundBuilder {
    static func object(_ text: String) -> [String: Any]? {
        guard let d = text.data(using: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    static func pretty(_ any: Any) -> String {
        guard JSONSerialization.isValidJSONObject(any),
            let d = try? JSONSerialization.data(withJSONObject: any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "{}" }
        return String(data: d, encoding: .utf8) ?? "{}"
    }

    static func draft(copying ib: Inbound) -> InboundDraft {
        var settings = (ib.settings.any as? [String: Any]) ?? [:]
        settings["clients"] = []
        var d = InboundDraft()
        let name = ib.remark.isEmpty ? ib.proto : ib.remark
        d.remark = L("service.inbound.copyName \(name)")
        d.port = ib.port
        d.proto = ib.proto
        d.listen = ib.listen
        d.settings = pretty(settings)
        d.stream = pretty((ib.stream.any as? [String: Any]) ?? [:])
        d.sniffing = pretty((ib.raw["sniffing"].unwrapped.any as? [String: Any]) ?? [:])
        return d
    }

    static func freePort(preferred: Int, used: Set<Int>) -> Int {
        if (1...65535).contains(preferred), !used.contains(preferred) { return preferred }
        for p in [443, 8443, 2053, 2083, 2087, 2096, 9443] where !used.contains(p) { return p }
        var p = 10000
        while used.contains(p) { p += 1 }
        return p
    }

    /// Ошибка, при которой отправлять нельзя. Совпадение порта — не ошибка:
    /// TCP и UDP (VLESS и Hysteria2) или инбаунды на разных нодах законно делят 443.
    static func validate(_ d: InboundDraft) -> String? {
        if d.remark.trimmingCharacters(in: .whitespaces).isEmpty { return L("errors.inbound.noName") }
        if !(1...65535).contains(d.port) { return L("errors.inbound.badPort") }
        for (field, ok) in [
            ("settings", d.settingsJSON != nil), ("streamSettings", d.streamJSON != nil), ("sniffing", d.sniffingJSON != nil),
        ] where !ok {
            return L("errors.inbound.notObject \(field)")
        }
        return nil
    }
}

/// Какой транспорт занимает порт: TCP и UDP на одном номере не мешают друг другу (VLESS Reality + Hysteria2 на 443)
enum PortTransport: Hashable, Comparable {
    case tcp, udp

    /// XHTTP только на HTTP/3 идёт по QUIC
    static func of(proto: String, settings: JSON, stream: JSON) -> Set<PortTransport> {
        switch proto {
        case "hysteria", "hysteria2", "tuic", "wireguard": return [.udp]
        case "shadowsocks", "dokodemo-door", "tunnel":
            let n = settings["network"].str.lowercased()
            var s: Set<PortTransport> = []
            if n.isEmpty || n.contains("tcp") { s.insert(.tcp) }
            if n.contains("udp") { s.insert(.udp) }
            return s
        case "socks", "mixed": return settings["udp"].bool ? [.tcp, .udp] : [.tcp]
        default: break
        }
        let net = stream["network"].string ?? "tcp"
        if ["kcp", "mkcp", "quic"].contains(net) { return [.udp] }
        let alpn = stream["tlsSettings"]["alpn"].array.compactMap(\.string)
        if net == "xhttp", alpn == ["h3"] { return [.udp] }
        return [.tcp]
    }

    /// Пусто, 0.0.0.0 или :: — слушает все адреса и пересекается с любым
    static func sameAddress(_ a: String, _ b: String) -> Bool {
        let any: Set<String> = ["", "0.0.0.0", "::", "[::]"]
        let x = a.trimmingCharacters(in: .whitespaces), y = b.trimmingCharacters(in: .whitespaces)
        return any.contains(x) || any.contains(y) || x == y
    }
}

extension InboundBuilder {
    /// Предупреждение, а не запрет: инбаунды могут быть на разных нодах
    static func portWarning(_ d: InboundDraft, others: [Inbound]) -> String? {
        let mine = PortTransport.of(
            proto: d.proto, settings: JSON.parse(Data(d.settings.utf8)) ?? .null, stream: JSON.parse(Data(d.stream.utf8)) ?? .null)
        var shared: Set<PortTransport> = []
        let busy = others.filter { ib in
            guard ib.port == d.port, PortTransport.sameAddress(ib.listen, d.listen) else { return false }
            let both = mine.intersection(PortTransport.of(proto: ib.proto, settings: ib.settings, stream: ib.stream))
            shared.formUnion(both)
            return !both.isEmpty
        }
        guard !busy.isEmpty else { return nil }
        let transport = shared.sorted().map { $0 == .tcp ? "TCP" : "UDP" }.joined(separator: " + ")
        let titles = busy.map(\.title).joined(separator: ", ")
        return L("errors.inbound.portBusy \(d.port) \(transport) \(titles)")
    }
}
