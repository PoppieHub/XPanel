import Foundation

/// Настройки сервера: SSH, панель, вид в списке. Проверка полей перед ssh — `validationError`
struct Server: Identifiable, Codable, Hashable {
    enum AuthMethod: String, Codable, CaseIterable, Identifiable {
        case key, password
        var id: String { rawValue }
        var title: String { self == .key ? L("service.auth.key") : L("service.auth.password") }
    }

    enum PanelAuth: String, Codable, CaseIterable, Identifiable {
        case password, token
        var id: String { rawValue }
        var title: String { self == .password ? L("service.panelAuth.password") : L("service.panelAuth.token") }
    }

    var id = UUID()
    var name: String = ""
    var host: String = ""
    /// 0 — взять из ~/.ssh/config
    var sshPort: Int = 22
    var user: String = "root"
    var authMethod: AuthMethod = .key
    var keyPath: String = ""
    var panelPort: Int = 2053
    var panelPath: String = "/"
    var useHTTPS: Bool = false
    var localPort: Int = 0
    var symbol: String = ""
    var tint: Int = 0
    var panelAuth: PanelAuth = .password
    var panelUser: String = ""

    var sshSecretAccount: String { id.uuidString }
    var panelPasswordAccount: String { id.uuidString + ".panel" }
    var panelTokenAccount: String { id.uuidString + ".token" }

    init() { tint = Int.random(in: 0..<ServerTint.palette.count) }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        sshPort = try c.decodeIfPresent(Int.self, forKey: .sshPort) ?? 22
        user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        authMethod = try c.decodeIfPresent(AuthMethod.self, forKey: .authMethod) ?? .key
        keyPath = try c.decodeIfPresent(String.self, forKey: .keyPath) ?? ""
        panelPort = try c.decodeIfPresent(Int.self, forKey: .panelPort) ?? 2053
        panelPath = try c.decodeIfPresent(String.self, forKey: .panelPath) ?? "/"
        useHTTPS = try c.decodeIfPresent(Bool.self, forKey: .useHTTPS) ?? false
        localPort = try c.decodeIfPresent(Int.self, forKey: .localPort) ?? 0
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        tint = try c.decodeIfPresent(Int.self, forKey: .tint) ?? 0
        panelAuth = try c.decodeIfPresent(PanelAuth.self, forKey: .panelAuth) ?? .password
        panelUser = try c.decodeIfPresent(String.self, forKey: .panelUser) ?? ""
    }

    var displayName: String { name.isEmpty ? host : name }

    var normalizedPath: String {
        var path = panelPath.trimmingCharacters(in: .whitespaces)
        if !path.hasPrefix("/") { path = "/" + path }
        if !path.hasSuffix("/") { path += "/" }
        return path
    }

    var panelURL: URL {
        URL(string: "\(useHTTPS ? "https" : "http")://127.0.0.1:\(localPort)\(normalizedPath)")!
    }

    var sshTarget: String {
        let u = user.trimmingCharacters(in: .whitespaces)
        return u.isEmpty ? host : "\(u)@\(host)"
    }

    /// Проверка полей: всё, что уходит в аргументы ssh, не должно выглядеть как опция
    enum InputField { case host, user, sshPort, panelPort, localPort, panelPath, keyPath }

    var validationError: String? { validationIssue?.message }

    func validationError(for f: InputField) -> String? {
        guard let i = validationIssue, i.field == f else { return nil }
        return i.message
    }

    var validationIssue: (field: InputField, message: String)? {
        func ok(_ s: String, _ pattern: String) -> Bool {
            s.range(of: pattern, options: .regularExpression) != nil
        }
        let hostRe = "^[A-Za-z0-9][A-Za-z0-9._:-]*$"
        let userRe = "^[A-Za-z0-9_][A-Za-z0-9._-]*$"
        let pathRe = "^[A-Za-z0-9/_.~-]*$"
        let h = host.trimmingCharacters(in: .whitespaces)
        if h.isEmpty { return (.host, L("errors.server.noHost")) }
        if !ok(h, hostRe) { return (.host, L("errors.server.badHost")) }
        let u = user.trimmingCharacters(in: .whitespaces)
        if !u.isEmpty, !ok(u, userRe) { return (.user, L("errors.server.badUser")) }
        if sshPort != 0, !(1...65535).contains(sshPort) { return (.sshPort, L("errors.server.badSSHPort")) }
        if !(1...65535).contains(panelPort) { return (.panelPort, L("errors.server.badPanelPort")) }
        if localPort != 0, !(1024...65535).contains(localPort) { return (.localPort, L("errors.server.badLocalPort")) }
        if !ok(panelPath.trimmingCharacters(in: .whitespaces), pathRe) { return (.panelPath, L("errors.server.badPanelPath")) }
        if keyPath.contains("\n") || keyPath.hasPrefix("-") { return (.keyPath, L("errors.server.badKeyPath")) }
        return nil
    }
}

extension Server {
    var connectionKey: String {
        [
            host, "\(sshPort)", user, authMethod.rawValue, keyPath, "\(panelPort)", normalizedPath,
            "\(useHTTPS)", "\(localPort)", panelAuth.rawValue,
        ].joined(separator: "|")
    }
}
