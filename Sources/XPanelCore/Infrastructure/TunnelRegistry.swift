import Darwin
import Foundation

/// Учёт запущенных ssh, чтобы после аварийного выхода не оставались висящие туннели
enum TunnelRegistry {
    private static var url: URL { AppPaths.dir().appendingPathComponent("tunnels.json") }

    static func load() -> [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url))) ?? [:]
    }

    private static func save(_ d: [String: Int]) {
        try? JSONEncoder().encode(d).write(to: url, options: .atomic)
    }

    static func add(pid: Int32, port: Int) { var d = load(); d[String(pid)] = port; save(d) }
    static func remove(pid: Int32) { var d = load(); d.removeValue(forKey: String(pid)); save(d) }

    /// Вызывается до запуска интерфейса: туннель не должен стартовать, пока старый ssh держит порт.
    static func cleanupStaleSync() {
        for (pidStr, port) in load() {
            guard let pid = Int32(pidStr) else { continue }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-p", pidStr, "-o", "command="]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { continue }
            p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if out.contains("ssh"), out.contains("127.0.0.1:\(port):127.0.0.1:") {
                kill(pid, SIGTERM)
                for _ in 0..<20 where isLocalPortOpen(port) { usleep(50_000) }
            }
        }
        save([:])
    }

    static func cleanupStale() async {
        for (pidStr, port) in load() {
            guard let pid = Int32(pidStr) else { continue }
            let r = await runTool("/bin/ps", ["-p", pidStr, "-o", "command="])
            if r.code == 0, r.out.contains("ssh"), r.out.contains("127.0.0.1:\(port):127.0.0.1:") {
                kill(pid, SIGTERM)
            }
        }
        save([:])
    }
}
