// Android's org.json as DashboardConfig uses it, so the iPhone reads and writes Widgets Home's saved form exactly as
// Android does: names in insertion order (LinkedHashMap; a name put again keeps its place), Integer, Long and Double kept
// apart as JSONTokener reads them (int when it fits, else long, else double), JSONObject.numberToString's numbers ("0",
// not "0.0"), JSONStringer's text ("/" escaped, control characters as \u00xx), toString(2)'s indentation, and the lenient
// reader (comments, unquoted and single-quoted text, "=" or "=>" after a name, ";" between values, hex and octal
// integers, a byte order mark). The accessors coerce as Android's do (getString of a number is its text, optInt of
// "2.5" is 2). Proven against the Java with tests/json-stubs (a test-only copy, itself checked against a file Android
// wrote) in ios/Parity/dashboard-v1.json.

import Foundation

public struct AndroidJSONError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// One org.json value. `javaNull` is an array slot Java holds as null (a reader's empty element), apart from NULL.
public indirect enum AndroidJSON: Equatable, Sendable {
    case object(AndroidJSONObject)
    case array([AndroidJSON])
    case string(String)
    case int(Int32)
    case long(Int64)
    case double(Double)
    case bool(Bool)
    case null
    case javaNull

    // MARK: reading (JSONTokener)

    /// `new JSONArray(text)`: the first value, which must be an array (anything after it is ignored, as on Android).
    public static func array(_ text: String) throws -> [AndroidJSON] {
        var reader = Reader(text)
        guard case .array(let a) = try reader.nextValue() else { throw AndroidJSONError("not a JSONArray") }
        return a
    }

    /// `new JSONObject(text)`.
    public static func object(_ text: String) throws -> AndroidJSONObject {
        var reader = Reader(text)
        guard case .object(let o) = try reader.nextValue() else { throw AndroidJSONError("not a JSONObject") }
        return o
    }

    struct Reader {
        let u: [UInt16]
        var pos = 0

        init(_ text: String) {
            var units = Array(text.utf16)
            if units.first == 0xFEFF { units.removeFirst() }
            u = units
        }

        mutating func nextValue() throws -> AndroidJSON {
            let c = try nextClean()
            switch c {
            case -1: throw AndroidJSONError("End of input")
            case 0x7B: return try readObject()
            case 0x5B: return try readArray()
            case 0x27, 0x22: return .string(try nextString(UInt16(c)))
            default: pos -= 1; return try readLiteral()
            }
        }

        mutating func nextClean() throws -> Int {
            while pos < u.count {
                let c = u[pos]; pos += 1
                switch c {
                case 0x09, 0x20, 0x0A, 0x0D: continue
                case 0x2F:
                    if pos == u.count { return Int(c) }
                    let peek = u[pos]
                    if peek == 0x2A {
                        pos += 1
                        var end = -1
                        var i = pos
                        while i + 1 < u.count { if u[i] == 0x2A && u[i + 1] == 0x2F { end = i; break }; i += 1 }
                        if end < 0 { throw AndroidJSONError("Unterminated comment") }
                        pos = end + 2
                        continue
                    }
                    if peek == 0x2F { pos += 1; skipToEndOfLine(); continue }
                    return Int(c)
                case 0x23: skipToEndOfLine(); continue
                default: return Int(c)
                }
            }
            return -1
        }

        mutating func skipToEndOfLine() {
            while pos < u.count {
                let c = u[pos]
                if c == 0x0D || c == 0x0A { pos += 1; break }
                pos += 1
            }
        }

        mutating func nextString(_ quote: UInt16) throws -> String {
            var out: [UInt16] = []
            while pos < u.count {
                let c = u[pos]; pos += 1
                if c == quote { return String(decoding: out, as: UTF16.self) }
                if c == 0x5C {
                    if pos == u.count { throw AndroidJSONError("Unterminated escape sequence") }
                    let e = u[pos]; pos += 1
                    switch e {
                    case 0x75:
                        if pos + 4 > u.count { throw AndroidJSONError("Unterminated escape sequence") }
                        let hex = String(decoding: u[pos..<(pos + 4)], as: UTF16.self)
                        pos += 4
                        guard let v = UInt16(hex, radix: 16) else { throw AndroidJSONError("Invalid escape sequence") }
                        out.append(v)
                    case 0x74: out.append(0x09)
                    case 0x62: out.append(0x08)
                    case 0x6E: out.append(0x0A)
                    case 0x72: out.append(0x0D)
                    case 0x66: out.append(0x0C)
                    default: out.append(e)
                    }
                    continue
                }
                out.append(c)
            }
            throw AndroidJSONError("Unterminated string")
        }

        mutating func readLiteral() throws -> AndroidJSON {
            let start = pos
            let stops: Set<UInt16> = Set("{}[]/\\:,=;# \t\u{0C}".utf16)
            while pos < u.count, u[pos] != 0x0D, u[pos] != 0x0A, !stops.contains(u[pos]) { pos += 1 }
            let literal = String(decoding: u[start..<pos], as: UTF16.self)
            if literal.isEmpty { throw AndroidJSONError("Expected literal value") }
            let lower = literal.lowercased()
            if lower == "null" { return .null }
            if lower == "true" { return .bool(true) }
            if lower == "false" { return .bool(false) }
            if !literal.contains(".") {
                var base = 10
                var number = Substring(literal)
                if number.hasPrefix("0x") || number.hasPrefix("0X") { number = number.dropFirst(2); base = 16 }
                else if number.hasPrefix("0") && number.count > 1 { number = number.dropFirst(); base = 8 }
                if let v = AndroidJSON.parseLong(number, base) {
                    if v >= Int64(Int32.min) && v <= Int64(Int32.max) { return .int(Int32(v)) }
                    return .long(v)
                }
            }
            if let d = AndroidJSON.javaDoubleValueOf(literal) { return .double(d) }
            return .string(literal)
        }

        mutating func readObject() throws -> AndroidJSON {
            var result = AndroidJSONObject()
            let first = try nextClean()
            if first == 0x7D { return .object(result) }
            if first != -1 { pos -= 1 }
            while true {
                let name = try nextValue()
                guard case .string(let key) = name else { throw AndroidJSONError("Names must be strings") }
                let separator = try nextClean()
                if separator != 0x3A && separator != 0x3D { throw AndroidJSONError("Expected ':' after " + key) }
                if pos < u.count && u[pos] == 0x3E { pos += 1 }
                let value = try nextValue()
                try result.put(key, value)
                switch try nextClean() {
                case 0x7D: return .object(result)
                case 0x3B, 0x2C: continue
                default: throw AndroidJSONError("Unterminated object")
                }
            }
        }

        mutating func readArray() throws -> AndroidJSON {
            var result: [AndroidJSON] = []
            var trailing = false
            while true {
                switch try nextClean() {
                case -1: throw AndroidJSONError("Unterminated array")
                case 0x5D:
                    if trailing { result.append(.javaNull) }
                    return .array(result)
                case 0x2C, 0x3B:
                    result.append(.javaNull)
                    trailing = true
                    continue
                default: pos -= 1
                }
                result.append(try nextValue())
                switch try nextClean() {
                case 0x5D: return .array(result)
                case 0x2C, 0x3B: trailing = true; continue
                default: throw AndroidJSONError("Unterminated array")
                }
            }
        }
    }

    /// Java's Long.parseLong(text, radix): an optional sign, then at least one digit of the radix; nil past Long.
    static func parseLong(_ text: Substring, _ radix: Int) -> Int64? {
        var digits = text
        var negative = false
        if let f = digits.first, f == "+" || f == "-" { negative = f == "-"; digits = digits.dropFirst() }
        if digits.isEmpty || digits.contains(where: { !$0.isASCII || $0.hexDigitValue.map { $0 >= radix } ?? true }) { return nil }
        guard let magnitude = UInt64(digits, radix: radix) else { return nil }
        if negative {
            if magnitude > UInt64(Int64.max) + 1 { return nil }
            return magnitude == UInt64(Int64.max) + 1 ? Int64.min : -Int64(magnitude)
        }
        return magnitude > UInt64(Int64.max) ? nil : Int64(magnitude)
    }

    /// Java's Double.valueOf(text) (ChargeJava.parseDouble), the reader's last try before an unquoted string.
    static func javaDoubleValueOf(_ text: String) -> Double? { ChargeJava.parseDouble(text) }

    // MARK: writing (JSONStringer)

    /// `toString()`: compact.
    public var text: String { var out = ""; write(&out, indent: nil, depth: 0); return out }

    /// `toString(spaces)`: indented, ": " after a name.
    public func text(indent spaces: Int) -> String {
        var out = ""
        write(&out, indent: String(repeating: " ", count: spaces), depth: 0)
        return out
    }

    func write(_ out: inout String, indent: String?, depth: Int) {
        switch self {
        case .object(let o):
            out += "{"
            for (i, key) in o.keys.enumerated() {
                if i > 0 { out += "," }
                AndroidJSON.newline(&out, indent, depth + 1)
                out += AndroidJSON.quote(key)
                out += indent == nil ? ":" : ": "
                o.values[key]!.write(&out, indent: indent, depth: depth + 1)
            }
            if !o.keys.isEmpty { AndroidJSON.newline(&out, indent, depth) }
            out += "}"
        case .array(let a):
            out += "["
            for (i, v) in a.enumerated() {
                if i > 0 { out += "," }
                AndroidJSON.newline(&out, indent, depth + 1)
                v.write(&out, indent: indent, depth: depth + 1)
            }
            if !a.isEmpty { AndroidJSON.newline(&out, indent, depth) }
            out += "]"
        case .string(let s): out += AndroidJSON.quote(s)
        case .int(let v): out += String(v)
        case .long(let v): out += String(v)
        case .double(let d): out += AndroidJSON.number(d)
        case .bool(let b): out += b ? "true" : "false"
        case .null, .javaNull: out += "null"
        }
    }

    static func newline(_ out: inout String, _ indent: String?, _ depth: Int) {
        guard let indent else { return }
        out += "\n"
        for _ in 0..<depth { out += indent }
    }

    /// JSONObject.numberToString for a Double: "-0", a whole number as a long (Java's saturating cast), else Double.toString.
    public static func number(_ d: Double) -> String {
        if d == 0 && d.sign == .minus { return "-0" }
        let two63: Double = 9_223_372_036_854_775_808
        let asLong: Int64
        if d.isNaN { asLong = 0 } else if d >= two63 { asLong = Int64.max } else if d <= -two63 { asLong = Int64.min } else { asLong = Int64(d.rounded(.towardZero)) }
        if d == Double(asLong) { return String(asLong) }
        return ChargeJava.double(d)
    }

    /// JSONStringer.string, by UTF-16 unit.
    public static func quote(_ s: String) -> String {
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"", "\\", "/": out += "\\" + String(c)
            case "\t": out += "\\t"
            case "\u{8}": out += "\\b"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\u{c}": out += "\\f"
            default:
                if c.value <= 0x1f {
                    let hex = String(c.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else { out.unicodeScalars.append(c) }
            }
        }
        return out + "\""
    }

    // MARK: Android's coercions (org.json's JSON class)

    /// JSON.toString: text as itself, anything else non-null as String.valueOf (NULL is "null"); nil for Java null.
    public var javaString: String? {
        switch self {
        case .string(let s): return s
        case .int(let v): return String(v)
        case .long(let v): return String(v)
        case .double(let d): return ChargeJava.double(d)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .javaNull: return nil
        case .object, .array: return text
        }
    }

    /// JSON.toInteger: Number.intValue (Java's narrowing), or a text's (int) Double.parseDouble.
    public var javaInt: Int32? {
        switch self {
        case .int(let v): return v
        case .long(let v): return Int32(truncatingIfNeeded: v)
        case .double(let d): return AndroidJSON.intCast(d)
        case .string(let s): return ChargeJava.parseDouble(s).map(AndroidJSON.intCast)
        default: return nil
        }
    }

    /// JSON.toLong.
    public var javaLong: Int64? {
        switch self {
        case .int(let v): return Int64(v)
        case .long(let v): return v
        case .double(let d): return AndroidJSON.longCast(d)
        case .string(let s): return ChargeJava.parseDouble(s).map(AndroidJSON.longCast)
        default: return nil
        }
    }

    /// JSON.toDouble.
    public var javaDouble: Double? {
        switch self {
        case .int(let v): return Double(v)
        case .long(let v): return Double(v)
        case .double(let d): return d
        case .string(let s): return ChargeJava.parseDouble(s)
        default: return nil
        }
    }

    /// JSON.toBoolean: a boolean, or the text "true" / "false" in any case.
    public var javaBool: Bool? {
        switch self {
        case .bool(let b): return b
        case .string(let s):
            let l = s.lowercased()
            return l == "true" ? true : l == "false" ? false : nil
        default: return nil
        }
    }

    /// `instanceof Integer || instanceof Long`.
    public var isIntegral: Bool { if case .int = self { return true }; if case .long = self { return true }; return false }
    /// `instanceof Number`.
    public var isNumber: Bool { if case .double = self { return true }; return isIntegral }

    /// Java's (int) cast of a double: NaN 0, saturating.
    static func intCast(_ d: Double) -> Int32 {
        if d.isNaN { return 0 }
        if d >= Double(Int32.max) { return Int32.max }
        if d <= Double(Int32.min) { return Int32.min }
        return Int32(d.rounded(.towardZero))
    }

    /// Java's (long) cast of a double.
    static func longCast(_ d: Double) -> Int64 {
        if d.isNaN { return 0 }
        if d >= 9_223_372_036_854_775_808 { return Int64.max }
        if d <= -9_223_372_036_854_775_808 { return Int64.min }
        return Int64(d.rounded(.towardZero))
    }

    public var objectValue: AndroidJSONObject? { if case .object(let o) = self { return o }; return nil }
    public var arrayValue: [AndroidJSON]? { if case .array(let a) = self { return a }; return nil }
    /// JSONArray.isNull / JSONObject.isNull for a present value.
    public var isNullish: Bool { self == .null || self == .javaNull }
}

/// A JSONObject: names in the order first put, values replaced in place.
public struct AndroidJSONObject: Equatable, Sendable {
    public private(set) var keys: [String] = []
    public private(set) var values: [String: AndroidJSON] = [:]

    public init() {}

    /// put(name, value): a Double must be finite (JSON.checkDouble); a name put again keeps its place.
    public mutating func put(_ key: String, _ value: AndroidJSON) throws {
        if case .double(let d) = value, !d.isFinite { throw AndroidJSONError("Forbidden numeric value") }
        if values[key] == nil { keys.append(key) }
        values[key] = value
    }

    public var count: Int { keys.count }
    public func has(_ key: String) -> Bool { values[key] != nil }
    public func opt(_ key: String) -> AndroidJSON? { values[key] }

    /// get(name): throws for a missing name.
    public func get(_ key: String) throws -> AndroidJSON {
        guard let v = values[key] else { throw AndroidJSONError("No value for " + key) }
        return v
    }

    public func getString(_ key: String) throws -> String {
        guard let s = try get(key).javaString else { throw AndroidJSONError("not a String: " + key) }
        return s
    }
    public func getInt(_ key: String) throws -> Int32 {
        guard let v = try get(key).javaInt else { throw AndroidJSONError("not an int: " + key) }
        return v
    }
    public func getLong(_ key: String) throws -> Int64 {
        guard let v = try get(key).javaLong else { throw AndroidJSONError("not a long: " + key) }
        return v
    }
    public func getArray(_ key: String) throws -> [AndroidJSON] {
        guard let a = try get(key).arrayValue else { throw AndroidJSONError("not a JSONArray: " + key) }
        return a
    }
    public func getObject(_ key: String) throws -> AndroidJSONObject {
        guard let o = try get(key).objectValue else { throw AndroidJSONError("not a JSONObject: " + key) }
        return o
    }

    public func optString(_ key: String, _ fallback: String) -> String { opt(key)?.javaString ?? fallback }
    public func optInt(_ key: String, _ fallback: Int32) -> Int32 { opt(key)?.javaInt ?? fallback }
    public func optLong(_ key: String, _ fallback: Int64) -> Int64 { opt(key)?.javaLong ?? fallback }
    public func optDouble(_ key: String, _ fallback: Double) -> Double { opt(key)?.javaDouble ?? fallback }
    public func optBoolean(_ key: String, _ fallback: Bool) -> Bool { opt(key)?.javaBool ?? fallback }
    public func optArray(_ key: String) -> [AndroidJSON]? { opt(key)?.arrayValue }
    public func optObject(_ key: String) -> AndroidJSONObject? { opt(key)?.objectValue }

    public var text: String { AndroidJSON.object(self).text }
}

extension Array where Element == AndroidJSON {
    /// JSONArray.get(i): a Java null or a missing index throws.
    public func javaGet(_ i: Int) throws -> AndroidJSON {
        guard i >= 0, i < count else { throw AndroidJSONError("Index out of range") }
        if self[i] == .javaNull { throw AndroidJSONError("Value is null") }
        return self[i]
    }
    public func javaString(_ i: Int) throws -> String {
        guard let s = try javaGet(i).javaString else { throw AndroidJSONError("not a String") }
        return s
    }
    public func javaInt(_ i: Int) throws -> Int32 {
        guard let v = try javaGet(i).javaInt else { throw AndroidJSONError("not an int") }
        return v
    }
    public func javaObject(_ i: Int) throws -> AndroidJSONObject {
        guard let o = try javaGet(i).objectValue else { throw AndroidJSONError("not a JSONObject") }
        return o
    }
    /// JSONArray.isNull(i): missing, Java null or NULL.
    public func javaIsNull(_ i: Int) -> Bool { i < 0 || i >= count || self[i].isNullish }
    public var jsonText: String { AndroidJSON.array(self).text }
}
