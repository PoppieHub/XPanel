import Foundation

@MainActor
func localizationTests() async {
    suite("Локализация")
    let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let sources = repo.appendingPathComponent("Sources/XPanelCore")
    let catalogURL = repo.appendingPathComponent("Resources/Localizable.xcstrings")

    func norm(_ s: String) -> String {
        s.replacingOccurrences(of: "%(lld|ld|d|@|lf|f|\\.[0-9]+f)", with: "%", options: .regularExpression)
    }
    let catalog = (try? JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL))) as? [String: Any]
    let strings = catalog?["strings"] as? [String: [String: Any]] ?? [:]
    let catalogKeys = Set(strings.keys.map(norm))

    /// Строковые литералы вне комментариев; интерполяция \(…) → «%», как в ключе каталога
    struct Literal { let file: String; let line: Int; let text: String }
    var literals: [Literal] = []
    var allSource = ""
    let lit = try! NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
    let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
    while let url = walker?.nextObject() as? URL {
        guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let rel = String(url.path.dropFirst(sources.path.count + 1))
        allSource += text
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("//") { continue }
            let ns = raw as NSString
            for m in lit.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
                literals.append(Literal(file: rel, line: i + 1, text: stripInterpolation(ns.substring(with: m.range(at: 1)))))
            }
        }
    }

    await test("в коде нет русских строк: тексты — ключами из каталога") {
        /// DevTools — демо-данные; InputWords — слова ввода, которые понимаются на обоих языках всегда
        let exempt = ["App/DevTools/", "Domain/InputWords.swift"]
        let ru = literals.filter { l in
            !exempt.contains { l.file.hasPrefix($0) } && l.text.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil
        }
        check(
            ru.isEmpty,
            "русских строк в коде: \(ru.count), например:\n"
                + ru.prefix(15).map { "  \($0.file):\($0.line) «\($0.text)»" }.joined(separator: "\n"))
    }
    await test("у каждого ключа есть русский и английский") {
        check(!strings.isEmpty || literals.isEmpty, "каталог пуст или не прочитан: \(catalogURL.path)")
        for (key, entry) in strings {
            let locs = entry["localizations"] as? [String: Any] ?? [:]
            for lang in ["en", "ru"] where locs[lang] == nil { check(false, "«\(key)»: нет перевода \(lang)") }
        }
    }
    await test("каждый ключ из кода есть в каталоге") {
        let prefixes = L10nKeys.areas.map { $0 + "." }
        /// Похожие на ключи, но не тексты: имя иконки SF Symbols и ключ хранения тарифов в UserDefaults
        let notKeys: Set<String> = ["server.rack", "tariffs.%"]
        let missing = literals.filter { l in
            prefixes.contains { l.text.hasPrefix($0) } && !notKeys.contains(l.text) && !catalogKeys.contains(norm(l.text))
        }
        check(missing.isEmpty, missing.prefix(20).map { "\($0.file):\($0.line) «\($0.text)»" }.joined(separator: "\n"))
    }
    await test("в каталоге нет ключей, которые код уже не использует") {
        /// Ключ бывает внутри интерполяции другой строки — ищем начало ключа в кавычках по всему исходнику
        let unused = strings.keys.filter { !allSource.contains("\"" + ($0.split(separator: " ").first.map(String.init) ?? $0)) }.sorted()
        check(unused.isEmpty, "не используются: " + unused.prefix(20).joined(separator: ", "))
    }
}

/// \(…) со вложенными скобками → «%», как формат в ключе каталога
private func stripInterpolation(_ s: String) -> String {
    var out = "", chars = Array(s), i = 0
    while i < chars.count {
        if chars[i] == "\\", i + 1 < chars.count, chars[i + 1] == "(" {
            var depth = 0, j = i + 1
            while j < chars.count {
                if chars[j] == "(" { depth += 1 } else if chars[j] == ")" { depth -= 1; if depth == 0 { break } }
                j += 1
            }
            out += "%"; i = j + 1
        } else {
            out.append(chars[i]); i += 1
        }
    }
    return out
}

/// Первая часть ключа — раздел интерфейса. По этому списку тест отличает ключи от прочих строк с точкой.
enum L10nKeys {
    static let areas = [
        "common", "app", "lock", "sidebar", "welcome", "server", "connect", "panel", "overview",
        "xray", "service", "inbounds", "clients", "access", "tariffs", "renew", "logs", "events",
        "settings", "updates", "web", "errors", "ssh", "fmt", "presets", "ds", "scanners",
    ]
}
