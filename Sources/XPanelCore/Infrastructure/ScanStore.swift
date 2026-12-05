import Foundation

/// История визитов сканеров по серверам. Журнал на сервере ротируется, здесь хранится 31 день
struct ScanStore: Sendable {
    struct Snapshot: Codable, Sendable {
        /// С какого момента (unix) просить у агента новые записи
        var since = 0
        var hits: [ScanHit] = []
        /// До этого момента визиты РКН просмотрены (отметка в боковой панели)
        var seen = Date.distantPast
        var notify = true
        /// Последний ответ агента: раздел и виджет на «Обзоре» видны сразу при входе, до первого запроса по SSH
        var status: String?
    }

    static let keep: TimeInterval = 31 * 86400
    /// Потолок истории: сканеры интернета стучатся весь день; при переполнении первыми уходят их старые записи, РКН и госсети — последними
    static let limit = 60000
    var directory: URL?

    private var disabled: Bool { directory == nil && ProcessInfo.processInfo.environment["XPANEL_DEMO"] != nil }
    private func file(_ id: UUID) -> URL { (directory ?? AppPaths.dir("scanners")).appendingPathComponent(id.uuidString + ".json") }

    func load(_ id: UUID) -> Snapshot {
        guard !disabled, let data = try? Data(contentsOf: file(id)) else { return Snapshot() }
        return (try? JSONDecoder().decode(Snapshot.self, from: data)) ?? Snapshot()
    }

    func save(_ id: UUID, _ s: Snapshot) {
        guard !disabled, let data = try? JSONEncoder().encode(s) else { return }
        if let d = directory { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        let url = file(id)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func remove(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }

    /// Новые записи к старым: без повторов на стыке запросов и не старше 31 дня
    static func merge(_ old: [ScanHit], _ new: [ScanHit], now: Date) -> [ScanHit] {
        let floor = now.addingTimeInterval(-keep)
        var seen = Set(old.map { "\($0.time.timeIntervalSince1970)|\($0.ip)|\($0.port)" })
        var out = old.filter { $0.time >= floor }
        for h in new where h.time >= floor && seen.insert("\(h.time.timeIntervalSince1970)|\(h.ip)|\(h.port)").inserted {
            out.append(h)
        }
        out.sort { $0.time < $1.time }
        guard out.count > limit else { return out }
        var extra = out.count - limit
        let noisy: Set<ScanSource> = [.scan, .auto, .custom]
        out.removeAll { h in
            guard extra > 0, noisy.contains(h.source) else { return false }
            extra -= 1
            return true
        }
        return extra > 0 ? Array(out.suffix(limit)) : out
    }
}

/// Агент сканеров для Linux: собирается из Tools/scanwatch в ресурсы приложения (build.sh)
enum ScanAgent {
    /// Совпадает с `version` в Tools/scanwatch/main.go: на сервере старее — XPanel обновляет агент сам
    static let version = 8

    static func binary(_ arch: ScanArch) -> Data? {
        let name = "xpanel-scanwatch-linux-" + arch.rawValue
        var dirs: [URL] = []
        if let d = getenv("XPANEL_SCANWATCH_DIR") { dirs.append(URL(fileURLWithPath: String(cString: d))) }
        if let r = Bundle.main.resourceURL { dirs.append(r.appendingPathComponent("scanwatch")) }
        return dirs.lazy.compactMap { try? Data(contentsOf: $0.appendingPathComponent(name)) }.first
    }
}
