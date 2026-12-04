import Foundation

/// Нестрогий JSON: формат ответов 3x-ui отличается между версиями
enum JSON: Decodable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let d = try? c.decode(Double.self) {
            self = .number(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSON].self) {
            self = .array(a)
        } else if let o = try? c.decode([String: JSON].self) {
            self = .object(o)
        } else {
            self = .null
        }
    }

    static func parse(_ data: Data) -> JSON? { try? JSONDecoder().decode(JSON.self, from: data) }

    subscript(_ key: String) -> JSON {
        if case .object(let o) = self { return o[key] ?? .null }
        return .null
    }

    subscript(_ i: Int) -> JSON {
        if case .array(let a) = self, a.indices.contains(i) { return a[i] }
        return .null
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .bool(let b): return String(b)
        default: return nil
        }
    }
    var str: String { string ?? "" }
    var double: Double {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s) ?? 0
        case .bool(let b): return b ? 1 : 0
        default: return 0
        }
    }
    var int: Int { Int(double) }
    var int64: Int64 { Int64(double) }
    var bool: Bool {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return s == "true"
        default: return false
        }
    }
    var array: [JSON] { if case .array(let a) = self { return a }; return [] }
    var object: [String: JSON] { if case .object(let o) = self { return o }; return [:] }
    var isNull: Bool { self == .null }

    /// Панель отдаёт вложенный JSON строкой (settings, streamSettings, конфиг Xray)
    var unwrapped: JSON {
        if case .string(let s) = self, let d = s.data(using: .utf8), let j = JSON.parse(d) {
            switch j {
            case .object, .array: return j;
            default: break
            }
        }
        return self
    }

    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n == n.rounded() && abs(n) < 9e15 ? NSNumber(value: Int64(n)) : NSNumber(value: n)
        case .string(let s): return s
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }
}

func jsonString(_ value: Any) -> String {
    guard JSONSerialization.isValidJSONObject(value),
        let d = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    else { return "{}" }
    return String(data: d, encoding: .utf8) ?? "{}"
}
