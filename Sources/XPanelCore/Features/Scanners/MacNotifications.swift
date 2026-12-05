import AppKit
import Foundation
import SwiftUI
import UserNotifications

/// Разрешены ли уведомления macOS: запрет в системных настройках иначе выглядит как «уведомления просто не приходят»
@MainActor
@Observable
final class MacNotificationsState {
    private(set) var denied = false

    func check() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        denied = s.authorizationStatus == .denied
    }

    static func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + id) {
            NSWorkspace.shared.open(url)
        }
    }
}
