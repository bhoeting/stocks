import Foundation

/// Loosely typed JSON, for a server whose response fields aren't documented.
enum JSON: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): if let i = Int(exactly: v) { try c.encode(i) } else { try c.encode(v) }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    static func parse(_ data: Data) throws -> JSON { try JSONDecoder().decode(JSON.self, from: data) }
    static func parse(_ text: String) -> JSON? { try? parse(Data(text.utf8)) }

    subscript(key: String) -> JSON? { if case .object(let o) = self { o[key] } else { nil } }

    var string: String? {
        switch self {
        case .string(let s): s
        case .number(let n): Int(exactly: n).map(String.init) ?? String(n)
        default: nil
        }
    }
    /// Reads numbers sent as strings, and money sent as `{"amount": "1.00"}`.
    var double: Double? {
        switch self {
        case .number(let n): n
        case .string(let s): Double(s.filter { $0 != "," && $0 != "$" })
        case .object(let o): (o["amount"] ?? o["value"])?.double
        default: nil
        }
    }
    var array: [JSON]? { if case .array(let a) = self { a } else { nil } }
    var object: [String: JSON]? { if case .object(let o) = self { o } else { nil } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }

    func first<T>(_ keys: [String], _ read: (JSON) -> T?) -> T? {
        for k in keys { if let v = self[k], let r = read(v) { return r } }
        return nil
    }

    /// Every object at any depth, outermost first.
    var objects: [JSON] {
        switch self {
        case .object(let o): [self] + o.sorted { $0.key < $1.key }.flatMap(\.value.objects)
        case .array(let a): a.flatMap(\.objects)
        default: []
        }
    }

    /// The field names and types with every value removed, safe to share in a bug report.
    var shape: String {
        switch self {
        case .null: "null"
        case .bool: "bool"
        case .number: "number"
        case .string(let s): Double(s) == nil ? "string" : "numeric string"
        case .array(let a): "[" + (a.first?.shape ?? "") + "]"
        case .object(let o): "{" + o.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.shape)" }.joined(separator: ", ") + "}"
        }
    }
}
