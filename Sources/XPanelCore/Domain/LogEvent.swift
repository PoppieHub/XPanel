import Foundation

struct LogEvent: Codable, Identifiable, Equatable {
    enum Level: String, Codable { case info, success, warning, error }
    var id = UUID()
    let date: Date
    let level: Level
    let text: String
}
