import Foundation

/// Папка данных приложения; тесты и демо подменяют её на временную
enum AppPaths {
    private static let storedSupport = Locked(
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("XPanel", isDirectory: true))
    static var support: URL {
        get { storedSupport.value }
        set { storedSupport.value = newValue }
    }

    static func dir(_ sub: String? = nil) -> URL {
        let d = sub.map { support.appendingPathComponent($0, isDirectory: true) } ?? support
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }
}
