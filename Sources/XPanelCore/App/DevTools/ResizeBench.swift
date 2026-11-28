import AppKit
import Foundation

/// XPANEL_RESIZEBENCH=<шаги> вместе с XPANEL_DEMO и XPANEL_SELFSHOT=<папка>: менять ширину окна шаг за шагом
/// с принудительной раскладкой и отрисовкой, записать среднее время шага по экранам в resize.txt
@MainActor
enum ResizeBench {
    static var steps: Int? { ProcessInfo.processInfo.environment["XPANEL_RESIZEBENCH"].flatMap(Int.init) }

    static func run(steps n: Int, dir: String, ui: UIState, store: ServerStore, tunnels: TunnelManager) {
        guard let s = store.servers.first else { return }
        let session = tunnels.tunnel(for: s).panel
        let screens: [(String, () -> Void)] = [
            (
                "обзор",
                {
                    ui.route = .panel(s.id); session?.tab = .overview
                }
            ),
            (
                "клиенты",
                {
                    ui.route = .panel(s.id); session?.tab = .clients
                }
            ),
            ("настройки сервера", { ui.route = .serverSettings(s.id) }),
        ]
        var lines: [String] = []
        func measure(_ i: Int) {
            guard i < screens.count else {
                try? (lines.joined(separator: "\n") + "\n").write(toFile: dir + "/resize.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
            screens[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let v = w.contentView else { return }
                var worst = 0.0
                let start = CFAbsoluteTimeGetCurrent()
                for k in 0..<n {
                    // Пила 800…1400 pt: пересекает порог 940, где сворачивается левая панель
                    let x = Double(k % 60) / 59
                    let width = 800 + 600 * (k / 60 % 2 == 0 ? x : 1 - x)
                    let t0 = CFAbsoluteTimeGetCurrent()
                    w.setContentSize(NSSize(width: width, height: 820))
                    v.layoutSubtreeIfNeeded()
                    v.displayIfNeeded()
                    worst = max(worst, CFAbsoluteTimeGetCurrent() - t0)
                }
                let avg = (CFAbsoluteTimeGetCurrent() - start) / Double(n) * 1000
                lines.append(String(format: "%@: %.2f мс/шаг, худший %.1f мс", screens[i].0, avg, worst * 1000))
                measure(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { measure(0) }
    }
}
