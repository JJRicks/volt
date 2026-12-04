// The diagnostics files' tree (Java's LinkedHashMap / ArrayList / String / Long / Boolean / null) and
// CompatibilityReport.json's writer: two-space indents, a flat list on one line, ASCII only (every other UTF-16 unit as
// \uXXXX), a final line feed. Only these value types exist, so a file can't carry anything but text, whole numbers,
// switches and nulls.
import Foundation

public indirect enum DiagnosticsValue: Equatable, Sendable {
    case null, bool(Bool), long(Int64), string(String), list([DiagnosticsValue]), map(DiagnosticsMap)

    public static func of(_ v: Int64?) -> DiagnosticsValue { v.map { .long($0) } ?? .null }
    public static func of(_ v: Int?) -> DiagnosticsValue { v.map { .long(Int64($0)) } ?? .null }
    public static func of(_ v: String?) -> DiagnosticsValue { v.map { .string($0) } ?? .null }
    public static func of(_ v: Bool?) -> DiagnosticsValue { v.map { .bool($0) } ?? .null }

    public var map: DiagnosticsMap? { if case .map(let m) = self { return m }; return nil }
    public var list: [DiagnosticsValue]? { if case .list(let l) = self { return l }; return nil }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
}

/// A LinkedHashMap: keys in the order first put; putting a key again keeps its place.
public struct DiagnosticsMap: Equatable, Sendable {
    public private(set) var keys: [String] = []
    private var values: [String: DiagnosticsValue] = [:]
    public init() {}

    public subscript(_ key: String) -> DiagnosticsValue? {
        get { values[key] }
        set {
            guard let newValue else { if values.removeValue(forKey: key) != nil { keys.removeAll { $0 == key } }; return }
            if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
        }
    }
    public mutating func put(_ key: String, _ value: DiagnosticsValue) { self[key] = value }
    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }
    public var entries: [(String, DiagnosticsValue)] { keys.map { ($0, values[$0]!) } }
}

public enum DiagnosticsJSON {
    /// CompatibilityReport.json(tree).
    public static func json(_ tree: DiagnosticsMap) -> String {
        var out = ""
        write(&out, .map(tree), 0)
        out += "\n"
        return out
    }

    static func write(_ out: inout String, _ v: DiagnosticsValue, _ indent: Int) {
        switch v {
        case .map(let m):
            if m.isEmpty { out += "{}"; return }
            out += "{\n"
            var i = 0
            for (k, value) in m.entries {
                pad(&out, indent + 1); quote(&out, k); out += ": "; write(&out, value, indent + 1)
                i += 1
                out += i < m.count ? ",\n" : "\n"
            }
            pad(&out, indent); out += "}"
        case .list(let l):
            if l.isEmpty { out += "[]"; return }
            let flat = l.allSatisfy { if case .map = $0 { return false }; if case .list = $0 { return false }; return true }
            if flat {
                out += "["
                for (i, o) in l.enumerated() { if i > 0 { out += ", " }; write(&out, o, indent) }
                out += "]"
                return
            }
            out += "[\n"
            for (i, o) in l.enumerated() { pad(&out, indent + 1); write(&out, o, indent + 1); out += i + 1 < l.count ? ",\n" : "\n" }
            pad(&out, indent); out += "]"
        case .string(let s): quote(&out, s)
        case .long(let n): out += String(n)
        case .bool(let b): out += b ? "true" : "false"
        case .null: out += "null"
        }
    }

    static func pad(_ out: inout String, _ indent: Int) { out += String(repeating: "  ", count: indent) }

    static func quote(_ out: inout String, _ s: String) {
        out += "\""
        for c in s.utf16 {
            if c == 0x22 || c == 0x5c { out += "\\" + String(UnicodeScalar(UInt8(c))) }
            else if c < 0x20 || c > 0x7e { out += String(format: "\\u%04x", c) }
            else { out += String(UnicodeScalar(UInt8(c))) }
        }
        out += "\""
    }
}
