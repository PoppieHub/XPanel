import Foundation

/// Аргументы и окружение ssh. Правила безопасности (CLAUDE.md): только массив аргументов, цель после «--»,
/// строгая проверка ключа хоста, без проброса агента и X11, пароль — через askpass.
extension Tunnel {
    /// Без шелла; цель после «--», чтобы хост не мог стать опцией ssh.
    static func sshArguments(for server: Server) -> [String] {
        ["-N", "-T", "-L", "127.0.0.1:\(server.localPort):127.0.0.1:\(server.panelPort)", "-o", "ExitOnForwardFailure=yes"]
            + commonOptions(server) + ["--", server.sshTarget]
    }

    /// Одна фиксированная команда на сервере (остановка/запуск 3x-ui): без проброса портов
    static func execArguments(for server: Server, command: RemoteCommand) -> [String] {
        ["-T"] + commonOptions(server) + ["--", server.sshTarget, command.line]
    }

    private static func commonOptions(_ server: Server) -> [String] {
        var args =
            [
                "-o", "ServerAliveInterval=20",
                "-o", "ServerAliveCountMax=3",
                "-o", "ConnectTimeout=15",
                "-o", "StrictHostKeyChecking=yes",
                "-o", "ControlMaster=no",
                "-o", "ControlPath=none",
                "-o", "ForwardAgent=no",
                "-o", "ForwardX11=no",
                "-o", "PermitLocalCommand=no",
                "-o", "GatewayPorts=no",
            ] + HostKeys.baseArgs(server)
        switch server.authMethod {
        case .key:
            args += ["-o", "BatchMode=yes"]
            let key = server.keyPath.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                args += ["-i", (key as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"]
            }
        case .password:
            args += [
                "-o", "PreferredAuthentications=password,keyboard-interactive",
                "-o", "PubkeyAuthentication=no",
                "-o", "NumberOfPasswordPrompts=1",
            ]
        }
        return args
    }

    /// Пустое окружение для входа по ключу; nil — вход по паролю, но пароль не сохранён
    func authEnvironment() -> [String: String]? {
        guard server.authMethod == .password else { return [:] }
        return AskpassChannel.environment(password: Secrets.get(account: server.sshSecretAccount) ?? "")
    }

    func runRemote(_ command: RemoteCommand) async -> ProcResult {
        guard let auth = authEnvironment() else { return ProcResult(code: -1, out: L("ssh.noPassword")) }
        return await runTool(
            "/usr/bin/ssh", Self.execArguments(for: server, command: command), timeout: 60, env: auth,
            separateErrors: command.separatesErrors)
    }
}
