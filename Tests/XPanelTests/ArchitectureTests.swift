import Foundation

@MainActor
func architectureTests() async {
    suite("Архитектура")
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/XPanelCore")
    let layers = ["App", "Features", "Services", "Infrastructure", "Domain", "DesignSystem"]

    struct SourceFile { let path: String; let layer: String; let imports: [String]; let code: String; let lines: Int }
    var files: [SourceFile] = []
    let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
    while let url = walker?.nextObject() as? URL {
        guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let rel = String(url.path.dropFirst(root.path.count + 1))
        let lines = text.components(separatedBy: "\n")
        let imports = lines.filter { $0.hasPrefix("import ") }.map { String($0.dropFirst(7)) }
        let code = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        files.append(
            SourceFile(path: rel, layer: String(rel.split(separator: "/").first ?? ""), imports: imports, code: code, lines: lines.count))
    }

    func uses(_ f: SourceFile, _ names: [String]) -> [String] {
        names.filter { f.code.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }
    }
    func checkLayer(_ layer: String, _ body: (SourceFile) -> [String]) {
        for f in files where f.layer == layer {
            for problem in body(f) { check(false, "\(f.path): \(problem)") }
        }
    }

    await test("каждый файл лежит в своём слое") {
        check(!files.isEmpty, "исходники не найдены: \(root.path)")
        for f in files { check(layers.contains(f.layer), "\(f.path) вне слоёв") }
    }
    await test("Domain: чистые модели без ввода-вывода и интерфейса") {
        checkLayer("Domain") { f in
            f.imports.filter { !["Foundation", "Synchronization"].contains($0) }.map { "импорт \($0)" }
                + uses(
                    f,
                    [
                        "FileManager", "UserDefaults", "URLSession", "Process", "PanelAPI", "PanelSession",
                        "Secrets", "EventLog", "Tunnel", "TunnelManager", "ServerStore", "TariffStore",
                    ]
                ).map { "использует \($0)" }
        }
    }
    await test("Infrastructure: без интерфейса и без сервисов") {
        checkLayer("Infrastructure") { f in
            f.imports.filter { ["SwiftUI", "AppKit", "WebKit", "Charts"].contains($0) }.map { "импорт \($0)" }
                + uses(f, ["PanelSession", "Tunnel", "TunnelManager"]).map { "использует \($0)" }
        }
    }
    await test("Services: без интерфейса") {
        checkLayer("Services") { f in
            f.imports.filter { ["SwiftUI", "AppKit", "WebKit", "Charts"].contains($0) }.map { "импорт \($0)" }
        }
    }
    await test("DesignSystem не знает доменных и сервисных типов") {
        checkLayer("DesignSystem") { f in
            uses(
                f,
                [
                    "PanelSession", "Server", "Inbound", "PanelClient", "Tunnel", "Secrets", "Tariff", "EventLog",
                    "ServerStore", "InboundBuilder", "SelfShot", "PanelAPI",
                ]
            ).map { "использует \($0)" }
        }
    }
    await test("Features не ходят в сеть и не запускают процессы напрямую") {
        checkLayer("Features") { f in
            uses(f, ["PanelAPI", "Process", "runTool"]).map { "использует \($0)" }
                + ["api.call(", "URLSession.shared", "URLSession(", "dataTask("].filter { f.code.contains($0) }.map {
                    "сетевой вызов \($0)"
                }
        }
    }
    await test("нажимаемые области видны автоматизации и VoiceOver") {
        for f in files where f.path != "DesignSystem/Accessibility.swift" {
            check(!f.code.contains(".onTapGesture"), "\(f.path): onTapGesture — через pressable / decorativeTap / backdropDismiss")
            let lines = f.code.components(separatedBy: "\n")
            for (i, l) in lines.enumerated() where l.contains(".labelsHidden()") {
                let near = lines[i..<min(i + 3, lines.count)].joined()
                check(near.contains("accessibilityLabel"), "\(f.path):\(i + 1): переключатель без подписи для доступности")
            }
        }
    }
    await test("файлы небольшие, без MARK-разметки") {
        for f in files {
            check(f.lines <= 400, "\(f.path): \(f.lines) строк — разделите")
            check(!f.code.contains("// MARK"), "\(f.path): MARK")
        }
    }
}
