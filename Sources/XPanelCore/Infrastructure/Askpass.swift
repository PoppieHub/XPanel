import Darwin
import Foundation

/// Передача SSH-пароля процессу askpass через одноразовый FIFO (не через окружение и не через связку ключей)
enum AskpassChannel {
    /// Канал живёт, пока askpass его не прочтёт; если ssh так и не спросил пароль — убирается через 60 с
    static func make(secret: String) -> String? {
        let runDir = AppPaths.dir("run")
        let path = runDir.appendingPathComponent(UUID().uuidString).path
        guard mkfifo(path, 0o600) == 0 else { return nil }
        DispatchQueue.global().async {
            let fd = open(path, O_WRONLY)
            if fd >= 0 {
                let data = Array((secret + "\n").utf8)
                _ = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
                close(fd)
            }
            unlink(path)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
            if FileManager.default.fileExists(atPath: path) {
                let fd = open(path, O_RDONLY | O_NONBLOCK)
                if fd >= 0 { close(fd) }
                unlink(path)
            }
        }
        return path
    }
}

extension AskpassChannel {
    private static let variables = ["SSH_ASKPASS", "SSH_ASKPASS_REQUIRE", "XPANEL_ASKPASS_ID", "XPANEL_ASKPASS_FIFO"]

    /// Окружение дочернего ssh: свои переменные askpass из окружения XPanel убираем, чтобы ssh не подхватил чужой канал
    static func processEnvironment(adding extra: [String: String]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for k in variables { env.removeValue(forKey: k) }
        return env.merging(extra) { _, new in new }
    }

    /// Переменные, с которыми ssh спрашивает пароль у этого же бинарника. nil — пароля нет или канал не создать.
    static func environment(password: String) -> [String: String]? {
        guard !password.isEmpty, let exe = Bundle.main.executablePath, let fifo = make(secret: password) else { return nil }
        return [
            "SSH_ASKPASS": exe, "SSH_ASKPASS_REQUIRE": "force", "XPANEL_ASKPASS_FIFO": fifo,
            "DISPLAY": ProcessInfo.processInfo.environment["DISPLAY"] ?? ":0",
        ]
    }
}

/// Режим SSH_ASKPASS: тот же бинарник читает пароль из одноразового FIFO (AskpassChannel).
enum Askpass {
    /// Отвечаем только на запрос пароля, никаких "yes/no" о ключах хоста
    static func shouldAnswer(_ prompt: String) -> Bool {
        let p = prompt.lowercased()
        if p.contains("yes/no") || p.contains("fingerprint") || p.contains("passphrase") { return false }
        return InputWords.passwordPrompt.contains { p.contains($0) }
    }

    static func runIfNeeded() {
        guard let fifo = ProcessInfo.processInfo.environment["XPANEL_ASKPASS_FIFO"] else { return }
        let prompt = CommandLine.arguments.dropFirst().joined(separator: " ")
        guard shouldAnswer(prompt), let h = FileHandle(forReadingAtPath: fifo) else { exit(1) }
        let data = h.readDataToEndOfFile()
        FileHandle.standardOutput.write(data)
        exit(0)
    }
}
