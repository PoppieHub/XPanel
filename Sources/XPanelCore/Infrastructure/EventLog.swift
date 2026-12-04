import Foundation
import Observation

/// Журнал событий по серверам: локальные файлы JSONL, без паролей и путей панели
@MainActor
@Observable
final class EventLog {
    static var shared = EventLog()
    private let directory: URL?
    init(directory: URL? = nil) { self.directory = directory }
    private(set) var events: [UUID: [LogEvent]] = [:]
    @ObservationIgnored var limit = 2000
    private let enc: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e
    }()
    private let dec: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }()

    private var dir: URL {
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }
        return AppPaths.dir("events")
    }
    private func file(_ id: UUID) -> URL { dir.appendingPathComponent(id.uuidString + ".jsonl") }
    @ObservationIgnored private var disabled: Bool { ProcessInfo.processInfo.environment["XPANEL_DEMO"] != nil }

    /// Кэш пополняется после текущего обновления экрана: менять наблюдаемое состояние из body нельзя
    func entries(_ id: UUID) -> [LogEvent] {
        if let e = events[id] { return e }
        let list = load(id)
        Task { if self.events[id] == nil { self.events[id] = list } }
        return list
    }

    private func load(_ id: UUID) -> [LogEvent] {
        guard let data = try? String(contentsOf: file(id), encoding: .utf8) else { return [] }
        return data.split(separator: "\n").compactMap { try? dec.decode(LogEvent.self, from: Data($0.utf8)) }
    }

    func add(_ id: UUID, _ level: LogEvent.Level, _ text: String) {
        if disabled {
            events[id, default: []].append(LogEvent(date: Date(), level: level, text: text))
            return
        }
        var list = events[id] ?? load(id)
        let e = LogEvent(date: Date(), level: level, text: text)
        list.append(e)
        if list.count > limit {
            list.removeFirst(list.count - limit)
            rewrite(id, list)
        } else if let line = try? enc.encode(e) {
            let url = file(id)
            var d = line; d.append(0x0A)
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: d)
            } else {
                FileManager.default.createFile(atPath: url.path, contents: d, attributes: [.posixPermissions: 0o600])
            }
        }
        events[id] = list
    }

    private func rewrite(_ id: UUID, _ list: [LogEvent]) {
        let text = list.compactMap { try? enc.encode($0) }.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n") + "\n"
        try? text.write(to: file(id), atomically: true, encoding: .utf8)
    }

    func clear(_ id: UUID) {
        events[id] = []
        try? FileManager.default.removeItem(at: file(id))
    }

    func remove(_ id: UUID) { clear(id); events[id] = nil }

    func exportText(_ id: UUID, title: String) -> String {
        let f = DateFormatter(); f.dateFormat = "dd.MM.yyyy HH:mm:ss"
        let lvl: [LogEvent.Level: String] = [
            .info: L("service.export.info"), .success: L("service.export.success"),
            .warning: L("service.export.warning"), .error: L("service.export.error"),
        ]
        return L("service.export.title \(title)") + "\n\n"
            + entries(id).map {
                "\(f.string(from: $0.date))  [\(lvl[$0.level] ?? "")]  \($0.text)"
            }.joined(separator: "\n") + "\n"
    }
}
