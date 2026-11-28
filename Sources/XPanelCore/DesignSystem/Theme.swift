import AppKit
import Foundation
import SwiftUI

struct AppTheme: Identifiable, Equatable {
    let id: String
    let name: String
    let note: String
    /// nil — как в macOS
    let dark: Bool?
    let accent: Color
    let canvas: Color
    let sidebar: Color
    let surface: Color
    let ink: Color
    let muted: Color
    let line: Color
    var onAccent: Color { dark == true ? Color(hex: 0x0B1020) : .white }

    static let system = AppTheme(
        id: "system", name: L("ds.theme.system"), note: L("ds.theme.system.note"), dark: nil,
        accent: Color(hex: 0x5B6CFF),
        canvas: Color(nsColor: .windowBackgroundColor),
        sidebar: Color(nsColor: .controlBackgroundColor),
        surface: Color(nsColor: .controlBackgroundColor),
        ink: .primary, muted: .secondary,
        line: Color(nsColor: .separatorColor))

    static let tunnel = AppTheme(
        id: "tunnel", name: L("ds.theme.tunnel"), note: L("ds.theme.tunnel.note"), dark: true,
        accent: Color(hex: 0x4FD1FF),
        canvas: Color(hex: 0x0E1630), sidebar: Color(hex: 0x0A1126), surface: Color(hex: 0x16213F),
        ink: Color(hex: 0xE6F0FF), muted: Color(hex: 0x8396BD), line: Color(hex: 0x24325A))

    static let aurora = AppTheme(
        id: "aurora", name: L("ds.theme.aurora"), note: L("ds.theme.aurora.note"), dark: true,
        accent: Color(hex: 0x6EF0C2),
        canvas: Color(hex: 0x13111F), sidebar: Color(hex: 0x0E0C18), surface: Color(hex: 0x1F1B33),
        ink: Color(hex: 0xEEEAF8), muted: Color(hex: 0x918AAE), line: Color(hex: 0x2E2948))

    static let graphite = AppTheme(
        id: "graphite", name: L("ds.theme.graphite"), note: L("ds.theme.graphite.note"), dark: true,
        accent: Color(hex: 0xF2A93B),
        canvas: Color(hex: 0x1E1F23), sidebar: Color(hex: 0x17181B), surface: Color(hex: 0x2A2C31),
        ink: Color(hex: 0xEDEDED), muted: Color(hex: 0x9A9BA1), line: Color(hex: 0x34363C))

    static let glacier = AppTheme(
        id: "glacier", name: L("ds.theme.glacier"), note: L("ds.theme.glacier.note"), dark: false,
        accent: Color(hex: 0x2F5BEA),
        canvas: Color(hex: 0xEEF3F7), sidebar: Color(hex: 0xE1E9F0), surface: Color(hex: 0xFFFFFF),
        ink: Color(hex: 0x14213D), muted: Color(hex: 0x5B6B82), line: Color(hex: 0xD3DDE7))

    static let lilac = AppTheme(
        id: "lilac", name: L("ds.theme.lilac"), note: L("ds.theme.lilac.note"), dark: false,
        accent: Color(hex: 0x7B4DE0),
        canvas: Color(hex: 0xF5F1FB), sidebar: Color(hex: 0xEBE3F6), surface: Color(hex: 0xFFFFFF),
        ink: Color(hex: 0x22163A), muted: Color(hex: 0x6B5F80), line: Color(hex: 0xDDD2EC))

    static let all: [AppTheme] = [.system, .tunnel, .aurora, .graphite, .glacier, .lilac]
}

@MainActor
final class ThemeStore: ObservableObject {
    /// Выбор сохраняется, кроме демо: оно не трогает настоящие настройки
    @Published var current: AppTheme {
        didSet {
            if ProcessInfo.processInfo.environment["XPANEL_DEMO"] == nil { UserDefaults.standard.set(current.id, forKey: "theme") }
            apply()
            onChange?()
        }
    }
    @Published var requireUnlock: Bool {
        didSet { UserDefaults.standard.set(requireUnlock, forKey: "requireUnlock") }
    }
    var onChange: (() -> Void)?

    init() {
        let d = UserDefaults.standard
        let id = d.string(forKey: "theme") ?? AppTheme.tunnel.id
        current = AppTheme.all.first { $0.id == id } ?? .tunnel
        requireUnlock = d.bool(forKey: "requireUnlock")
    }

    func apply() {
        switch current.dark {
        case .none: NSApp?.appearance = nil
        case .some(true): NSApp?.appearance = NSAppearance(named: .darkAqua)
        case .some(false): NSApp?.appearance = NSAppearance(named: .aqua)
        }
    }
}

enum ServerTint {
    static let palette: [Color] = [
        Color(hex: 0x4F7CFF), Color(hex: 0x2CC5B5), Color(hex: 0x8B5CF6), Color(hex: 0xF2A93B),
        Color(hex: 0xEF5B7B), Color(hex: 0x4CB860), Color(hex: 0x64748B), Color(hex: 0x00A3E0),
    ]
    static func color(_ i: Int) -> Color { palette[((i % palette.count) + palette.count) % palette.count] }
}
