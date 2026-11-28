import AppKit

/// Перезапуск после смены языка: новый экземпляр приложения, затем выход (туннели закроет onTerminate)
@MainActor
enum Relaunch {
    static func now() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
