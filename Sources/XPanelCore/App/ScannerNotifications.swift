import Foundation
import UserNotifications
import os

/// Уведомление macOS о визите РКН. Разрешение спрашивается при первом визите, не при запуске
@MainActor
enum ScannerNotifications {
    private static let log = Logger(subsystem: "local.xpanel.app", category: "notifications")

    /// Проверка уведомлений без настоящего визита РКН: XPANEL_NOTIFY_TEST=1 — тестовое через 2 с после запуска
    static func install() {
        guard !DemoServers.enabled, Bundle.main.bundleIdentifier != nil else { return }
        ScannerMonitor.onRKNVisit = { server, visit in post(server, visit) }
        log.notice("installed, test=\(ProcessInfo.processInfo.environment["XPANEL_NOTIFY_TEST"] != nil, privacy: .public)")
        if ProcessInfo.processInfo.environment["XPANEL_NOTIFY_TEST"] != nil {
            let hit = ScanHit(
                time: Date(), ip: "185.224.228.17", port: 443, proto: "tcp", source: .rkn, action: .drop,
                network: "185.224.228.0-185.224.228.255")
            let visit = ScanVisit(
                id: "test-\(Date().timeIntervalSince1970)", source: .rkn, network: hit.network, label: "CMU_GRCHC", hits: [hit])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { post("XPanel", visit) }
        }
    }

    private static func post(_ server: String, _ v: ScanVisit) {
        let title = L("scanners.notify.title \(server)")
        var parts = [ScanText.place(v)]
        if !v.ports.isEmpty { parts.append(L("scanners.hero.ports \(ScanText.ports(v.ports))")) }
        parts.append(ScanText.action(v.outcome).lowercased())
        let body = parts.joined(separator: ", ")
        let id = v.id
        log.notice("post requested")
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            log.notice("authorization granted=\(granted, privacy: .public) error=\(String(describing: error), privacy: .public)")
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
                log.notice("posted error=\(String(describing: error), privacy: .public)")
            }
        }
    }
}
