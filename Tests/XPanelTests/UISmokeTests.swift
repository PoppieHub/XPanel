import Foundation

/// Запуск приложения в демо-режиме со снимками всех экранов в двух размерах.
/// Нужен собранный бинарник: XPANEL_APP_BINARY=build/XPanel.app/Contents/MacOS/XPanel
@MainActor
func uiSmokeTests() async {
    suite("Интерфейс (демо-данные, снимки окна)")
    guard let exe = ProcessInfo.processInfo.environment["XPANEL_APP_BINARY"],
        FileManager.default.isExecutableFile(atPath: exe)
    else {
        skip("снимки экранов", "не задан XPANEL_APP_BINARY")
        return
    }
    await test("все экраны отрисовываются в узком и широком окне") {
        let dir = tempDir("ui")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        var env = ProcessInfo.processInfo.environment
        env["XPANEL_DEMO"] = "1"
        env["XPANEL_SELFSHOT"] = dir.path
        env["XPANEL_SELFSHOT_SIZES"] = "780x560,1280x820"
        p.environment = env
        try p.run()
        let deadline = Date().addingTimeInterval(180)
        while p.isRunning && Date() < deadline { try await Task.sleep(nanoseconds: 300_000_000) }
        if p.isRunning {
            p.terminate()
            p.waitUntilExit()
            check(false, "приложение не завершилось за 3 минуты")
        } else {
            checkEqual(p.terminationStatus, 0, "приложение упало")
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let screens = [
            "start", "app-settings", "about", "new-server", "events", "server-settings", "panel", "clients",
            "confirm", "confirm-long-server", "newclient", "newreality", "generator", "share", "newclient-exposed", "newreality-exposed",
        ]
        for s in screens {
            for w in [780, 1280] {
                let name = "\(s)-\(w).png"
                let size = (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)[.size] as? Int) ?? 0
                check(files.contains(name), "нет снимка \(name)")
                check(size > 15_000, "\(name) подозрительно пустой (\(size) байт)")
            }
        }
        print("      снимки: \(dir.path)")
    }
}
