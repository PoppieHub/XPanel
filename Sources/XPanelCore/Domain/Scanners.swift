import Foundation

/// Откуда адрес попал под наблюдение. Набор задаёт агент на сервере (Tools/scanwatch)
enum ScanSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case rkn, gov, scan, custom, auto, manual
    var id: String { rawValue }
    /// Источники с переключателем; свои правила действуют всегда
    static let switchable: [ScanSource] = [.rkn, .gov, .scan, .auto, .custom]
}

enum ScanAction: String, Codable, Sendable {
    /// Отброшен, увидел сайт на 80/443, пропущен без блокировки
    case drop, web, pass
}

/// Сборка агента под архитектуру сервера
enum ScanArch: String, Sendable {
    case amd64, arm64
    init?(uname: String) {
        switch uname.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "x86_64", "amd64": self = .amd64
        case "aarch64", "arm64": self = .arm64
        default: return nil
        }
    }
}

/// Переключатели агента; имена совпадают с командой `set`
enum ScannerSwitch: String, CaseIterable, Sendable {
    case enabled, block, web, rkn, gov, scan, custom, auto
    init?(source: ScanSource) { self.init(rawValue: source.rawValue) }
}

/// Режим защиты: две настройки агента (блокировать, пускать на сайт) одним выбором
enum ScanMode: String, CaseIterable, Identifiable, Sendable {
    case record, protect, strict
    var id: String { rawValue }
    init(block: Bool, web: Bool) { self = !block ? .record : (web ? .protect : .strict) }
    var block: Bool { self != .record }
    var web: Bool { self != .strict }
}

/// Какие визиты сервер отправляет в ntfy
enum NtfyLevel: String, CaseIterable, Identifiable, Sendable {
    case rkn, gov, all
    var id: String { rawValue }
}

/// Адрес или сеть для своих правил: в удалённую команду попадают только цифры, точки, двоеточия и маска
struct ScanAddress: Equatable, Sendable {
    let value: String
    init?(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespaces)
        let v4 = "^([0-9]{1,3}\\.){3}[0-9]{1,3}(/[0-9]{1,2})?$"
        let v6 = "^[0-9A-Fa-f:]*:[0-9A-Fa-f:.]*(/[0-9]{1,3})?$"
        guard t.count <= 64, t.range(of: v4, options: .regularExpression) != nil || t.range(of: v6, options: .regularExpression) != nil
        else { return nil }
        if t.contains("."), !t.contains(":") {
            let parts = t.split(separator: "/")[0].split(separator: ".").compactMap { Int($0) }
            guard parts.count == 4, parts.allSatisfy({ $0 <= 255 }) else { return nil }
        }
        value = t
    }
}

struct ScanHit: Codable, Hashable, Sendable {
    var time: Date
    var ip: String
    var port: Int
    var proto: String
    var source: ScanSource
    var action: ScanAction
    /// Сеть из списка (диапазон «a-b» или адрес); пусто — адрес не нашёлся в списках
    var network: String
    var label: String

    init(time: Date, ip: String, port: Int, proto: String, source: ScanSource, action: ScanAction, network: String = "", label: String = "")
    {
        self.time = time
        self.ip = ip
        self.port = port
        self.proto = proto
        self.source = source
        self.action = action
        self.network = network
        self.label = label
    }

    /// Строка ответа агента: [время, адрес, порт, протокол, источник, итог, сеть, владелец]
    init?(_ j: JSON) {
        let a = j.array
        guard a.count >= 8, let src = ScanSource(rawValue: a[4].str), let act = ScanAction(rawValue: a[5].str), !a[1].str.isEmpty
        else { return nil }
        self.init(
            time: Date(timeIntervalSince1970: a[0].double), ip: a[1].str, port: a[2].int, proto: a[3].str, source: src, action: act,
            network: a[6].str, label: a[7].str)
    }
}

struct NtfySettings: Equatable, Sendable {
    var url = "https://ntfy.sh"
    var topic = ""
    var hasToken = false
    var level: NtfyLevel = .rkn
}

struct ScannerStatus: Equatable, Sendable {
    struct Source: Equatable, Sendable {
        var on: Bool
        var count: Int
        /// Только записывать: визиты видны, блокировки нет в любом режиме
        var watch = false
    }
    var installed = false
    var version = 0
    var enabled = false
    var block = false
    var web = false
    var active = false
    var sources: [ScanSource: Source] = [:]
    var updated: Date?
    var counters: [ScanSource: [ScanAction: Int]] = [:]
    var allow: [String] = []
    var deny: [String] = []
    /// Адреса, с которых заходил XPanel: агент сам не блокирует их
    var keep: [String] = []
    /// Адреса серверов XPanel: агент не блокирует их
    var peers: [String] = []
    var lists: [String] = []
    var ntfy: NtfySettings?
    /// Другие блокировщики сканеров на сервере (старые скрипты, traffic-guard)
    var legacy: [String] = []

    init() {}

    init(_ j: JSON) {
        installed = j["installed"].bool
        version = j["version"].int
        enabled = j["enabled"].bool
        block = j["block"].bool
        web = j["web"].bool
        active = j["active"].bool
        updated = Self.date(j["updated"])
        for (k, v) in j["sources"].object {
            guard let s = ScanSource(rawValue: k) else { continue }
            sources[s] = Source(on: v["on"].bool, count: v["count"].int, watch: v["watch"].bool)
        }
        for (k, v) in j["counters"].object {
            guard let s = ScanSource(rawValue: k) else { continue }
            var byAction: [ScanAction: Int] = [:]
            for (a, n) in v.object { if let act = ScanAction(rawValue: a) { byAction[act] = n.int } }
            counters[s] = byAction
        }
        allow = j["allow"].array.map(\.str)
        deny = j["deny"].array.map(\.str)
        keep = j["keep"].array.map(\.str)
        peers = j["peers"].array.map(\.str)
        lists = j["lists"].array.map(\.str)
        legacy = j["legacy"].array.map(\.str)
        let n = j["ntfy"]
        if !n.isNull, !n["topic"].str.isEmpty {
            ntfy = NtfySettings(
                url: n["url"].str, topic: n["topic"].str, hasToken: n["token"].bool, level: NtfyLevel(rawValue: n["level"].str) ?? .rkn)
        }
    }

    private static func date(_ j: JSON) -> Date? {
        let t = j.double
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    var mode: ScanMode { ScanMode(block: block, web: web) }

    func isOn(_ s: ScannerSwitch) -> Bool {
        switch s {
        case .enabled: enabled
        case .block: block
        case .web: web
        default: ScanSource(rawValue: s.rawValue).flatMap { sources[$0]?.on } ?? false
        }
    }

    mutating func set(_ s: ScannerSwitch, _ on: Bool) {
        switch s {
        case .enabled: enabled = on
        case .block: block = on
        case .web: web = on
        default:
            if let src = ScanSource(rawValue: s.rawValue) { sources[src, default: Source(on: on, count: 0)].on = on }
        }
    }

    var blocked: Int { counters.values.reduce(0) { $0 + ($1[.drop] ?? 0) } }
}
