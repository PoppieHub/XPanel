import Foundation

enum AppPaths {
    nonisolated(unsafe) static var support: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("XPanel", isDirectory: true)

    static func dir(_ sub: String? = nil) -> URL {
        let d = sub.map { support.appendingPathComponent($0, isDirectory: true) } ?? support
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }
}
