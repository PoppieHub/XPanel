import Foundation

struct ServerStatus: Equatable {
    var cpu = 0.0, cpuCores = 0
    var memCur = 0.0, memTotal = 0.0
    var swapCur = 0.0, swapTotal = 0.0
    var diskCur = 0.0, diskTotal = 0.0
    var netUp = 0.0, netDown = 0.0
    var sent = 0.0, recv = 0.0
    var uptime = 0.0
    var loads: [Double] = []
    var tcp = 0, udp = 0
    var xrayState = "", xrayError = "", xrayVersion = ""
    var panelVersion = ""
    var ipv4 = "", ipv6 = ""

    init() {}
    init(_ j: JSON) {
        cpu = j["cpu"].double; cpuCores = j["cpuCores"].int
        memCur = j["mem"]["current"].double; memTotal = j["mem"]["total"].double
        swapCur = j["swap"]["current"].double; swapTotal = j["swap"]["total"].double
        diskCur = j["disk"]["current"].double; diskTotal = j["disk"]["total"].double
        netUp = j["netIO"]["up"].double; netDown = j["netIO"]["down"].double
        sent = j["netTraffic"]["sent"].double; recv = j["netTraffic"]["recv"].double
        uptime = j["uptime"].double
        loads = j["loads"].array.map(\.double)
        tcp = j["tcpCount"].int; udp = j["udpCount"].int
        xrayState = j["xray"]["state"].str; xrayError = j["xray"]["errorMsg"].str
        xrayVersion = j["xray"]["version"].str
        panelVersion = j["panelVersion"].str
        ipv4 = j["publicIP"]["ipv4"].str; ipv6 = j["publicIP"]["ipv6"].str
    }

    var xrayRunning: Bool { xrayState == "running" }
}

struct NetSample: Identifiable, Equatable {
    let id: Int
    let date: Date
    let up: Double
    let down: Double
}

struct Inbound: Identifiable, Equatable {
    let id: Int
    var remark: String
    var proto: String
    var port: Int
    var listen: String
    var enable: Bool
    var up: Int64, down: Int64, total: Int64
    var expiryTime: Int64
    var tag: String
    var settings: JSON
    var stream: JSON
    var clientStats: [JSON]
    var raw: JSON

    init(_ j: JSON) {
        id = j["id"].int
        remark = j["remark"].str
        proto = j["protocol"].str
        port = j["port"].int
        listen = j["listen"].str
        enable = j["enable"].bool
        up = j["up"].int64; down = j["down"].int64; total = j["total"].int64
        expiryTime = j["expiryTime"].int64
        tag = j["tag"].str
        settings = j["settings"].unwrapped
        stream = j["streamSettings"].unwrapped
        clientStats = j["clientStats"].array
        raw = j
    }

    var network: String { stream["network"].string ?? "tcp" }
    var security: String { stream["security"].string ?? "none" }
    var title: String { remark.isEmpty ? "\(proto.uppercased()) \(port)" : remark }
    var supportsFlow: Bool { proto == "vless" && network == "tcp" && (security == "reality" || security == "tls") }
    var hasClients: Bool { ["vless", "vmess", "trojan", "shadowsocks", "hysteria", "hysteria2", "tuic"].contains(proto) }

    /// Тело для /update в формате 2.x (вложенные объекты строками)
    func updatePayload(enable: Bool? = nil) -> [String: Any] {
        var d = (raw.any as? [String: Any]) ?? [:]
        d.removeValue(forKey: "clientStats")
        for k in ["settings", "streamSettings", "sniffing", "allocate"] {
            if let v = d[k], !(v is String), !(v is NSNull) { d[k] = jsonString(v) }
        }
        if let enable { d["enable"] = enable }
        return d
    }
}

struct PanelClient: Identifiable, Equatable {
    var id: String { email }
    var email: String
    var uuid: String
    var password: String
    var subId: String
    var enable: Bool
    var totalBytes: Int64
    var expiryTime: Int64
    var limitIp: Int
    var comment: String
    var flow: String
    var tgId: String
    var inboundIds: [Int]
    var up: Int64
    var down: Int64
    /// Исходный объект клиента из settings (нужен для 2.x)
    var raw: JSON

    var used: Int64 { up + down }
    var progress: Double { totalBytes > 0 ? min(1, Double(used) / Double(totalBytes)) : 0 }
    var expiryDate: Date? { expiryTime > 0 ? Date(timeIntervalSince1970: Double(expiryTime) / 1000) : nil }
    var isExpired: Bool { expiryDate.map { $0 < Date() } ?? false }
    var isDepleted: Bool { totalBytes > 0 && used >= totalBytes }
    /// Отложенный старт: срок считается с первого подключения
    var delayedDays: Int? { expiryTime < 0 ? Int(-expiryTime / 86_400_000) : nil }

    /// 3.x: /panel/api/clients/list
    static func fromV3(_ j: JSON) -> PanelClient {
        PanelClient(
            email: j["email"].str,
            uuid: j["uuid"].string ?? (j["id"].string.flatMap { $0.count > 30 ? $0 : nil } ?? ""),
            password: j["password"].str,
            subId: j["subId"].str,
            enable: j["enable"].isNull ? true : j["enable"].bool,
            totalBytes: j["totalGB"].int64,
            expiryTime: j["expiryTime"].int64,
            limitIp: j["limitIp"].int,
            comment: j["comment"].str,
            flow: j["flow"].str,
            tgId: j["tgId"].str,
            inboundIds: j["inboundIds"].array.map(\.int),
            up: j["traffic"]["up"].int64,
            down: j["traffic"]["down"].int64,
            raw: j)
    }

    /// 2.x: клиенты лежат внутри settings инбаундов
    static func fromInbounds(_ inbounds: [Inbound]) -> [PanelClient] {
        var byEmail: [String: PanelClient] = [:]
        var order: [String] = []
        for ib in inbounds {
            for c in ib.settings["clients"].array {
                let email = c["email"].str
                guard !email.isEmpty else { continue }
                let st = ib.clientStats.first { $0["email"].str == email } ?? .null
                if var existing = byEmail[email] {
                    existing.inboundIds.append(ib.id)
                    byEmail[email] = existing
                    continue
                }
                order.append(email)
                byEmail[email] = PanelClient(
                    email: email,
                    uuid: c["id"].str,
                    password: c["password"].str,
                    subId: c["subId"].str,
                    enable: c["enable"].isNull ? true : c["enable"].bool,
                    totalBytes: c["totalGB"].int64,
                    expiryTime: c["expiryTime"].int64,
                    limitIp: c["limitIp"].int,
                    comment: c["comment"].str,
                    flow: c["flow"].str,
                    tgId: c["tgId"].str,
                    inboundIds: [ib.id],
                    up: st["up"].int64,
                    down: st["down"].int64,
                    raw: c)
            }
        }
        return order.compactMap { byEmail[$0] }
    }
}

struct XrayLogEntry: Identifiable, Equatable {
    let id: Int
    let time: String
    let email: String
    let from: String
    let to: String
    let inbound: String
    let outbound: String
    let blocked: Bool

    var displayTime: String { Fmt.logTime(time) }
}
