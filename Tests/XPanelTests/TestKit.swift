import Foundation

/// Минимальный тест-раннер: XCTest и Swift Testing без Xcode недоступны.
enum TestRun {
    nonisolated(unsafe) static var passed = 0
    nonisolated(unsafe) static var failed: [(String, [String])] = []
    nonisolated(unsafe) static var skipped: [String] = []
    nonisolated(unsafe) static var current: [String] = []
    nonisolated(unsafe) static var filter: String? = ProcessInfo.processInfo.environment["XPANEL_TEST_FILTER"]
}

func suite(_ name: String) { print("\n▸ \(name)") }

@MainActor
func test(_ name: String, _ body: () async throws -> Void) async {
    if let f = TestRun.filter, !name.localizedCaseInsensitiveContains(f) { return }
    TestRun.current = []
    do { try await body() } catch { TestRun.current.append("исключение: \(error)") }
    if TestRun.current.isEmpty {
        TestRun.passed += 1
        print("  ✓ \(name)")
    } else {
        TestRun.failed.append((name, TestRun.current))
        print("  ✗ \(name)")
        for m in TestRun.current { print("      \(m)") }
    }
}

func skip(_ name: String, _ why: String) {
    TestRun.skipped.append(name)
    print("  – \(name) (пропущен: \(why))")
}

func check(
    _ cond: @autoclosure () throws -> Bool, _ msg: @autoclosure () -> String = "",
    file: String = #fileID, line: Int = #line
) {
    do {
        if try !cond() { TestRun.current.append("\(file):\(line) \(msg())") }
    } catch {
        TestRun.current.append("\(file):\(line) исключение: \(error)")
    }
}

func checkEqual<T: Equatable>(
    _ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ msg: String = "",
    file: String = #fileID, line: Int = #line
) {
    do {
        let x = try a(), y = try b()
        if x != y { TestRun.current.append("\(file):\(line) \(msg) получено «\(x)», ожидалось «\(y)»") }
    } catch {
        TestRun.current.append("\(file):\(line) исключение: \(error)")
    }
}

func checkThrows(
    _ body: () async throws -> Void, where match: (Error) -> Bool = { _ in true }, _ msg: String = "",
    file: String = #fileID, line: Int = #line
) async {
    do {
        try await body()
        TestRun.current.append("\(file):\(line) ожидалась ошибка, но её не было. \(msg)")
    } catch {
        if !match(error) { TestRun.current.append("\(file):\(line) не та ошибка: \(error). \(msg)") }
    }
}

func tempDir(_ name: String = "t") -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("xpanel-tests-\(name)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

func jsonData(_ any: Any) -> Data { (try? JSONSerialization.data(withJSONObject: any)) ?? Data() }

func jsonObject(_ d: Data?) -> [String: Any] {
    guard let d, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
    return o
}
