import Foundation

enum HostKeys {
    enum Status {
        case known(ResolvedHost)
        case unknown(ResolvedHost, fingerprints: [String], lines: String)
        case failed(String)
    }

    static func baseArgs(_ s: Server) -> [String] {
        var a: [String] = []
        if s.sshPort != 0 { a += ["-p", "\(s.sshPort)"] }
        let u = s.user.trimmingCharacters(in: .whitespaces)
        if !u.isEmpty { a += ["-l", u] }
        return a
    }

    static func resolve(_ s: Server) async -> ResolvedHost? {
        let r = await runTool("/usr/bin/ssh", ["-G"] + baseArgs(s) + ["--", s.host])
        guard r.code == 0 else { return nil }
        return parseSSHConfig(r.out, host: s.host)
    }

    static func parseSSHConfig(_ out: String, host: String) -> ResolvedHost {
        var hostname = host, port = 22, files = ["~/.ssh/known_hosts"]
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "hostname": hostname = parts[1]
            case "port": port = Int(parts[1]) ?? 22
            case "userknownhostsfile": files = parts[1].split(separator: " ").map(String.init)
            default: break
            }
        }
        files = files.map { ($0 as NSString).expandingTildeInPath }
        return ResolvedHost(hostname: hostname, port: port, knownHostsFiles: files)
    }

    static func check(_ s: Server) async -> Status {
        guard let rh = await resolve(s) else { return .failed(L("ssh.configUnreadable \(s.host)")) }
        for f in rh.knownHostsFiles where FileManager.default.fileExists(atPath: f) {
            let r = await runTool("/usr/bin/ssh-keygen", ["-F", rh.knownHostsName, "-f", f])
            if r.code == 0, !r.out.isEmpty { return .known(rh) }
        }
        let scan = await runTool("/usr/bin/ssh-keyscan", ["-T", "8", "-p", "\(rh.port)", "--", rh.hostname], timeout: 15)
        let lines = scan.out.split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.isEmpty }.joined(separator: "\n")
        guard !lines.isEmpty else {
            return .failed(L("ssh.keyscanFailed \(rh.hostname) \(rh.port)"))
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("xpanel-\(UUID().uuidString)")
        try? (lines + "\n").write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fp = await runTool("/usr/bin/ssh-keygen", ["-l", "-f", tmp.path])
        let fps = fp.out.split(separator: "\n").compactMap { line -> String? in
            let p = line.split(separator: " ")
            guard p.count >= 2 else { return nil }
            let type = p.last.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "()")) } ?? ""
            return "\(type)  \(p[1])"
        }
        return .unknown(rh, fingerprints: fps, lines: lines)
    }

    static func trust(_ rh: ResolvedHost, lines: String) throws {
        let path = rh.knownHostsFiles.first ?? (NSHomeDirectory() + "/.ssh/known_hosts")
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: dir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let h = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? h.close() }
        try h.seekToEnd()
        // ssh-keyscan уже пишет имя в формате known_hosts ([host]:port для нестандартного порта)
        try h.write(contentsOf: Data((lines + "\n").utf8))
    }

    static func panelIsPublic(_ rh: ResolvedHost, port: Int) async -> Bool {
        let r = await runTool("/usr/bin/nc", ["-z", "-G", "4", "-w", "4", rh.hostname, "\(port)"], timeout: 8)
        return r.code == 0
    }
}
