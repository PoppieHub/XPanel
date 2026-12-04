import Foundation

/// Поиск пути веб-панели на сервере, если она не отвечает по «/»
enum PanelProbe {
    /// Читает webBasePath панели на сервере по SSH (только ключ; пароль/логин панели не извлекаются)
    static func detectBasePath(_ s: Server) async -> String? {
        guard s.authMethod == .key else { return nil }
        var args =
            [
                "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=10",
                "-o", "ControlMaster=no", "-o", "ControlPath=none", "-o", "ForwardAgent=no",
            ] + HostKeys.baseArgs(s)
        let key = s.keyPath.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty { args += ["-i", (key as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"] }
        args += [
            "--", s.sshTarget,
            "/usr/local/x-ui/x-ui setting -show true 2>/dev/null | grep -i -E '^[[:space:]]*webBasePath'",
        ]
        let r = await runTool("/usr/bin/ssh", args, timeout: 20)
        guard r.code == 0 else { return nil }
        return parseBasePath(r.out)
    }

    static func parseBasePath(_ out: String) -> String? {
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2,
                parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "webbasepath"
            else { continue }
            let v = parts[1].trimmingCharacters(in: .whitespaces)
            if !v.isEmpty, v.range(of: "^[A-Za-z0-9/_.~-]+$", options: .regularExpression) != nil { return v }
        }
        return nil
    }
}
