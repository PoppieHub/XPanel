import Foundation

@testable import XPanelCore

/// Песочница: никаких настоящих серверов, паролей и журналов пользователя
let sandbox = tempDir("sandbox")
AppPaths.support = sandbox
Secrets.memoryOnly = true
TariffStore.suiteName = "xpanel.tests.tariffs"
ScannerMonitor.firstDelay = .seconds(3600)
await MainActor.run { EventLog.shared = EventLog(directory: sandbox.appendingPathComponent("events")) }

let started = Date()
await architectureTests()
await localizationTests()
await modelTests()
await shareLinkTests()
await tariffTests()
await stateSyncTests()
await maintenanceTests()
await scannerTests()
await securityTests()
await apiTests()
await sessionTests()
await controlTests()
await mcpTests()
await integrationTests()
await uiSmokeTests()

try? FileManager.default.removeItem(at: sandbox)
UserDefaults().removePersistentDomain(forName: "xpanel.tests.tariffs")
let secs = String(format: "%.1f", Date().timeIntervalSince(started))
print("\n────────────────────────────")
print("Пройдено: \(TestRun.passed), упало: \(TestRun.failed.count), пропущено: \(TestRun.skipped.count) (\(secs) с)")
if !TestRun.failed.isEmpty {
    print("\nУпали:")
    for (name, msgs) in TestRun.failed {
        print("  ✗ \(name)")
        for m in msgs { print("      \(m)") }
    }
    exit(1)
}
exit(0)
