// BackupJson.java and BackupProfiles.java: the small strict JSON reader the backup code uses (objects keep their key
// order, whole numbers are Java longs, others doubles, duplicate keys and deep nesting refused), and the reading of
// Android's saved scooters (`profiles.items`) with Java's checks. Text positions count UTF-16 units, as Java's do.
import Foundation

public indirect enum BackupJsonValue: Equatable, Sendable {
    case object(OrderedMap<BackupJsonValue>)
    case array([BackupJsonValue])
    case string(String)
    case long(Int64)
    case double(Double)
    case bool(Bool)
    case null

    var number: Double? {
        switch self { case let .long(v): return Double(v); case let .double(v): return v; default: return nil }
    }
}

struct BackupJson {
    private let text: [UInt16]
    private let maxDepth: Int
    private var at = 0
    private(set) var rawElements: [String] = []

    private init(_ text: String, _ maxDepth: Int) { self.text = Array(text.utf16); self.maxDepth = maxDepth }

    static func parse(_ text: String, _ maxDepth: Int) throws -> BackupJsonValue {
        var parser = BackupJson(text, maxDepth)
        return try parser.document()
    }
    /// The exact source text of each element of a top-level array.
    static func elements(_ text: String, _ maxDepth: Int) throws -> [String] {
        var parser = BackupJson(text, maxDepth)
        guard case .array = try parser.document() else { throw BackupError("backup_engine_expected_json_list") }
        return parser.rawElements
    }
    static func object(_ value: BackupJsonValue) throws -> OrderedMap<BackupJsonValue> {
        guard case let .object(map) = value else { throw BackupError("backup_engine_expected_json_object") }
        return map
    }
    static func quote(_ value: String) -> String { quoteUnits(value) }
    private static func quoteUnits(_ value: String) -> String {
        var units: [UInt16] = [0x22]
        for c in value.utf16 {
            if c == 0x22 || c == 0x5c { units += [0x5c, c] }
            else if c < 0x20 { units += Array(String(format: "\\u%04x", Int(c)).utf16) }
            else { units.append(c) }
        }
        units.append(0x22)
        return String(decoding: units, as: UTF16.self)
    }

    private mutating func document() throws -> BackupJsonValue {
        let value = try self.value(0, true)
        space()
        guard at == text.count else { throw BackupError("backup_engine_unexpected_json_content") }
        return value
    }
    private mutating func value(_ depth: Int, _ top: Bool) throws -> BackupJsonValue {
        space()
        guard at < text.count else { throw BackupError("backup_engine_incomplete_json") }
        let c = text[at]
        if c == 0x7b || c == 0x5b {
            guard depth < maxDepth else { throw BackupError("backup_engine_json_nested_too_deeply") }
            at += 1
            if c == 0x7b {
                var result = OrderedMap<BackupJsonValue>()
                space()
                if peek(0x7d) { return .object(result) }
                repeat {
                    space()
                    guard peek(0x22) else { throw BackupError("backup_engine_invalid_json_key") }
                    at -= 1
                    let key = try string()
                    space()
                    guard peek(0x3a) else { throw BackupError("backup_engine_invalid_json_object") }
                    if result.put(key, try value(depth + 1, false)) != nil { throw BackupError("backup_engine_duplicate_json_key") }
                    space()
                } while peek(0x2c)
                guard peek(0x7d) else { throw BackupError("backup_engine_invalid_json_object") }
                return .object(result)
            }
            var result: [BackupJsonValue] = []
            space()
            if peek(0x5d) { return .array(result) }
            repeat {
                space()
                let start = at
                result.append(try value(depth + 1, false))
                if top { rawElements.append(String(decoding: text[start..<at], as: UTF16.self)) }
                space()
            } while peek(0x2c)
            guard peek(0x5d) else { throw BackupError("backup_engine_invalid_json_list") }
            return .array(result)
        }
        if c == 0x22 { return .string(try string()) }
        if starts("true") { at += 4; return .bool(true) }
        if starts("false") { at += 5; return .bool(false) }
        if starts("null") { at += 4; return .null }
        return try number()
    }
    private func starts(_ word: String) -> Bool {
        let w = Array(word.utf16)
        return at + w.count <= text.count && Array(text[at..<(at + w.count)]) == w
    }
    private mutating func peek(_ c: UInt16) -> Bool { if at < text.count && text[at] == c { at += 1; return true }; return false }
    private mutating func space() { while at < text.count && [0x20, 0x09, 0x0d, 0x0a].contains(text[at]) { at += 1 } }
    private mutating func string() throws -> String {
        at += 1
        var out: [UInt16] = []
        while true {
            guard at < text.count else { throw BackupError("backup_engine_unterminated_json_text") }
            let c = text[at]; at += 1
            if c == 0x22 { return String(decoding: out, as: UTF16.self) }
            if c < 0x20 { throw BackupError("backup_engine_invalid_json_text") }
            if c != 0x5c { out.append(c); continue }
            guard at < text.count else { throw BackupError("backup_engine_invalid_json_escape") }
            let e = text[at]; at += 1
            let escapes: [UInt16: UInt16] = [0x22: 0x22, 0x5c: 0x5c, 0x2f: 0x2f, 0x62: 0x08, 0x66: 0x0c, 0x6e: 0x0a, 0x72: 0x0d, 0x74: 0x09]
            if let mapped = escapes[e] { out.append(mapped) }
            else if e == 0x75 && at + 4 <= text.count {
                // Integer.parseInt(s, 16) also takes a leading sign; four units with a sign are at most three digits.
                let hex = String(decoding: text[at..<(at + 4)], as: UTF16.self)
                guard let v = javaParseHex(hex) else { throw BackupError("backup_engine_invalid_json_escape") }
                out.append(UInt16(truncatingIfNeeded: v)); at += 4
            } else { throw BackupError("backup_engine_invalid_json_escape") }
        }
    }
    private func javaParseHex(_ s: String) -> Int? {
        var body = Substring(s); var sign = 1
        if body.first == "-" { sign = -1; body = body.dropFirst() } else if body.first == "+" { body = body.dropFirst() }
        guard !body.isEmpty, body.allSatisfy({ $0.isASCII && $0.isHexDigit }), let v = Int(body, radix: 16) else { return nil }
        return sign * v
    }
    private mutating func number() throws -> BackupJsonValue {
        let start = at
        _ = peek(0x2d)
        let digits = at
        while at < text.count && text[at] >= 0x30 && text[at] <= 0x39 { at += 1 }
        if at == digits || (text[digits] == 0x30 && at - digits > 1) { throw BackupError("backup_engine_invalid_json_value") }
        var integral = true
        if peek(0x2e) {
            integral = false
            let fraction = at
            while at < text.count && text[at] >= 0x30 && text[at] <= 0x39 { at += 1 }
            if at == fraction { throw BackupError("backup_engine_invalid_json_number") }
        }
        if at < text.count && (text[at] == 0x65 || text[at] == 0x45) {
            integral = false; at += 1
            if !peek(0x2b) { _ = peek(0x2d) }
            let exponent = at
            while at < text.count && text[at] >= 0x30 && text[at] <= 0x39 { at += 1 }
            if at == exponent { throw BackupError("backup_engine_invalid_json_number") }
        }
        let value = String(decoding: text[start..<at], as: UTF16.self)
        guard value.utf16.count <= 64 else { throw BackupError("backup_engine_invalid_json_number") }
        if integral, let long = Int64(value) { return .long(long) }
        guard let parsed = Double(value), parsed.isFinite else { throw BackupError("backup_engine_invalid_json_number") }
        return .double(parsed)
    }
}

/// BackupProfiles.Profile: one saved scooter of a backup, its JSON element kept as written.
public struct BackupProfile: Equatable, Sendable {
    public let id, name, identity, mac, serial, raw: String
    public let role: Int
}

enum BackupProfiles {
    static let MAX_PROFILES = 2000, MAX_DEPTH = 8

    /// BackupProfiles.parse(items, modelEvidence).
    static func parse(_ items: BackupValue?, modelEvidence: Bool = false) throws -> [BackupProfile] {
        guard let items else { return [] }
        guard case let .string(listText) = items else { throw BackupError("backup_engine_backup_invalid_scooter_profiles") }
        let raw: [String]
        do { raw = try BackupJson.elements(listText, MAX_DEPTH) } catch { throw BackupError("backup_engine_backup_unreadable_scooter_profiles") }
        guard raw.count <= MAX_PROFILES else { throw BackupError("backup_engine_backup_too_many_scooter") }
        var ids = Set<String>(), result: [BackupProfile] = []
        for element in raw {
            let p: OrderedMap<BackupJsonValue>
            do { p = try BackupJson.object(BackupJson.parse(element, MAX_DEPTH)) } catch { throw BackupError("backup_engine_backup_unreadable_scooter_profiles") }
            guard case let .string(id)? = p["id"], !id.isEmpty, id.utf16.count <= 128, ids.insert(id).inserted else {
                throw BackupError("backup_engine_backup_invalid_scooter_profile_identifiers")
            }
            for field in ["name", "identity", "mac", "serial"] where p.contains(field) {
                guard case .string = p[field]! else { throw BackupError("backup_engine_backup_invalid_scooter_profile_fields") }
            }
            if p.contains("role") {
                guard let role = p["role"]!.number, role == 0 || role == 1 else { throw BackupError("backup_engine_backup_invalid_scooter_owner") }
            }
            if p.contains("lastConnected"), p["lastConnected"]!.number == nil { throw BackupError("backup_engine_backup_invalid_scooter_connection") }
            if modelEvidence && !validModelEvidence(p) { throw BackupError("backup_engine_backup_invalid_scooter_profile_fields") }
            let identity = text(p, "identity")
            if !identity.isEmpty && !hex12(identity) { throw BackupError("backup_engine_backup_invalid_scooter_setup") }
            let role = p["role"].flatMap { $0.number }.map { Int($0) } ?? 0
            result.append(BackupProfile(id: id, name: p.contains("name") ? text(p, "name") : "UT5 MAX", identity: identity, mac: text(p, "mac"),
                                        serial: text(p, "serial"), raw: element, role: role))
        }
        return result
    }
    static func validModelEvidence(_ p: OrderedMap<BackupJsonValue>) -> Bool {
        func matches(_ field: String, _ ok: (String) -> Bool) -> Bool {
            guard p.contains(field) else { return true }
            if case let .string(v) = p[field]! { return ok(v) }
            return false
        }
        let printable: (Int) -> (String) -> Bool = { max in { v in v.utf16.count <= max && v.utf16.allSatisfy { $0 >= 0x20 && $0 <= 0x7e } } }
        guard matches("pid_advertised", { v in v.utf16.count <= 5 && v.utf16.allSatisfy { $0 >= 0x30 && $0 <= 0x39 } }) else { return false }
        for field in ["fw_meter", "fw_controller", "fw_bms", "fw_screen", "fw_uwb"] where !matches(field, printable(16)) { return false }
        guard matches("owner_model", printable(40)) else { return false }
        // KeyRoute.SHAPE: [a-z_]{1,32}
        guard matches("key_route", { v in (1...32).contains(v.utf16.count) && v.utf16.allSatisfy { ($0 >= 0x61 && $0 <= 0x7a) || $0 == 0x5f } }) else { return false }
        for field in ["pid_advertised_wall", "fw_wall"] where p.contains(field) && p[field]!.number == nil { return false }
        if p.contains("pushes_seen"), case .bool = p["pushes_seen"]! {} else if p.contains("pushes_seen") { return false }
        if p.contains("name_default"), case .bool = p["name_default"]! {} else if p.contains("name_default") { return false }
        return true
    }
    static func hex12(_ s: String) -> Bool { s.utf16.count == 12 && s.unicodeScalars.allSatisfy { $0.isASCII && $0.properties.isASCIIHexDigit } }
    private static func text(_ p: OrderedMap<BackupJsonValue>, _ key: String) -> String {
        if case let .string(v)? = p[key] { return v }
        return ""
    }
}
