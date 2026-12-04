import Foundation

/// Карта кода для людей и агентов: файл → объявления верхнего уровня с первой фразой их `///`.
/// У файлов Services ещё и методы: по ним чаще всего ищут, где что делается.
/// Запуск: `swift Tools/make_map.swift > docs/MAP.md` (делает ./test.sh).

let root = URL(fileURLWithPath: "Sources/XPanelCore")
let layers = ["Domain", "Infrastructure", "Services", "DesignSystem", "Features", "App"]
let declaration = try Regex(
    #"^(?:@\w+(?:\([^)]*\))?\s+)*(?:public |final |nonisolated )*(struct|final class|class|enum|protocol|actor|extension|func)\s+([A-Za-z_][\w.]*)"#
)
let sentenceEnd = try Regex(#"\.(\s|$)"#)
let method = try Regex(#"^    (?:@\w+\s+)*(?:static |nonisolated(?:\(nonsending\))? )*func\s+(\w+)"#)

func summary(_ doc: [String]) -> String {
    let text = doc.joined(separator: " ")
    let end = text.firstMatch(of: sentenceEnd)?.range.lowerBound ?? text.endIndex
    return String(text[..<end]).trimmingCharacters(in: .whitespaces)
}

func describe(_ file: URL) throws -> [String] {
    let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
    var out: [String] = [], doc: [String] = [], methods: [String] = []
    for line in lines {
        if line.hasPrefix("///") {
            doc.append(String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces))
            continue
        }
        if let m = line.firstMatch(of: declaration), let kind = m.output[1].substring, let name = m.output[2].substring {
            let note = summary(doc)
            let label = kind == "extension" ? "+\(name)" : kind == "func" ? "\(name)()" : String(name)
            let entry = note.isEmpty ? "`\(label)`" : "`\(label)` — \(note)"
            if !out.contains(entry) { out.append(entry) }
        } else if !line.hasPrefix("    private"), let m = line.firstMatch(of: method), let name = m.output[1].substring {
            methods.append(String(name))
        }
        if !line.hasPrefix("@") { doc = [] }
    }
    if file.path.contains("/Services/"), !methods.isEmpty {
        out.append("методы: " + Array(NSOrderedSet(array: methods)).map { "`\($0)`" }.joined(separator: ", "))
    }
    return out
}

print("# Карта кода XPanel")
print()
print("Генерируется `Tools/make_map.swift` при каждом `./test.sh` — руками не править.")
print("Слои и правила зависимостей — docs/ARCHITECTURE.md. Назначение — первая фраза `///` над объявлением.")
for layer in layers {
    let dir = root.appendingPathComponent(layer)
    guard let items = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { continue }
    let files = items.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
    print()
    print("## \(layer)")
    for f in files {
        let rel = f.path.replacingOccurrences(of: dir.path + "/", with: "")
        let parts = try describe(f)
        print("- **\(rel)**" + (parts.isEmpty ? "" : ": " + parts.joined(separator: "; ")))
    }
}
