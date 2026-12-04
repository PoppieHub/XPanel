import Foundation

/// Ссылки подключения из панели
enum ShareLink {
    /// Ссылка, собранная панелью по запросу через туннель, указывает на localhost — подставляем адрес сервера
    static func replacingLoopbackHost(_ link: String, with host: String) -> String {
        guard !host.isEmpty, let at = link.range(of: "@") else { return link }
        let rest = link[at.upperBound...]
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        for loop in ["localhost:", "127.0.0.1:", "[::1]:"] where rest.hasPrefix(loop) {
            return String(link[..<at.upperBound]) + h + ":" + rest.dropFirst(loop.count)
        }
        return link
    }
}
