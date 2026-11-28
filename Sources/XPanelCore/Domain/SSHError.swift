import Foundation

enum Reconnect {
    static func delay(attempt: Int) -> TimeInterval {
        let steps: [TimeInterval] = [2, 5, 10, 20, 30]
        return attempt <= steps.count ? steps[max(attempt, 1) - 1] : 60
    }
}

/// Итоговые параметры подключения с учётом ~/.ssh/config
struct ResolvedHost: Equatable {
    let hostname: String
    let port: Int
    let knownHostsFiles: [String]
    var knownHostsName: String { port == 22 ? hostname : "[\(hostname)]:\(port)" }
}

enum SSHError {
    /// Вывод самого ssh (не перевод): после сна, смены сети или перезагрузки сервера соединение стоит поднять снова,
    /// а отказ в доступе или подменённый ключ хоста повтором не лечатся.
    static func isTransient(_ sshOutput: String) -> Bool {
        let l = sshOutput.lowercased()
        let permanent = [
            "permission denied", "host key verification failed", "remote host identification has changed",
            "too many authentication failures", "bad configuration option", "no such identity",
        ]
        return !permanent.contains { l.contains($0) }
    }

    static func explain(_ log: String) -> (title: String, hint: String) {
        let l = log.lowercased()
        if l.contains("remote host identification has changed") || l.contains("host key verification failed") {
            return (L("ssh.hostKeyChanged.title"), L("ssh.hostKeyChanged.hint"))
        }
        if l.contains("permission denied") {
            return (L("ssh.denied.title"), L("ssh.denied.hint"))
        }
        if l.contains("could not resolve hostname") {
            return (L("ssh.hostNotFound.title"), L("ssh.hostNotFound.hint"))
        }
        if l.contains("connection refused") {
            return (L("ssh.refused.title"), L("ssh.refused.hint"))
        }
        // Сообщения самого туннеля (Tunnel) узнаём по их переводу
        if l.contains("timed out") || l.contains(L("ssh.timeout").lowercased()) {
            return (L("ssh.noResponse.title"), L("ssh.noResponse.hint"))
        }
        if l.contains("address already in use") || l.contains(L("ssh.localPortBusy.title").lowercased()) {
            return (L("ssh.localPortBusy.title"), L("ssh.localPortBusy.hint"))
        }
        return (L("ssh.failed.title"), L("ssh.failed.hint"))
    }
}
