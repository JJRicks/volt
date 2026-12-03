// Android's settings as a backup carries them (AppDataArchive.encodePreferences / decodePreferences): typed values in
// the five namespaces, each namespace's keys in Java's String order, every text as a 4-byte length and UTF-8. Decoding
// then encoding gives back the same bytes. Ported from AppDataArchive.java; BackupRegistry.validateTypes too.
import Foundation

/// One stored value with Android's Java type. A string set keeps the order it was read in (Java's LinkedHashSet), so
/// the same bytes are written back.
public enum BackupValue: Equatable, Sendable {
    case string(String)
    case boolean(Bool)
    case int(Int32)
    case long(Int64)
    case float(Float)
    case stringSet([String])

    /// The registry's type name for this value.
    public var type: PrefType {
        switch self {
        case .string: return .string
        case .boolean: return .boolean
        case .int: return .int
        case .long: return .long
        case .float: return .float
        case .stringSet: return .stringSet
        }
    }
    /// The same value as the settings layer holds it.
    public var prefValue: PrefValue {
        switch self {
        case let .string(v): return .string(v)
        case let .boolean(v): return .boolean(v)
        case let .int(v): return .int(Int(v))
        case let .long(v): return .long(v)
        case let .float(v): return .float(v)
        case let .stringSet(v): return .stringSet(Set(v))
        }
    }
    public static func == (a: BackupValue, b: BackupValue) -> Bool {
        switch (a, b) {
        case let (.string(x), .string(y)): return x == y
        case let (.boolean(x), .boolean(y)): return x == y
        case let (.int(x), .int(y)): return x == y
        case let (.long(x), .long(y)): return x == y
        case let (.float(x), .float(y)): return x.bitPattern == y.bitPattern || x == y
        case let (.stringSet(x), .stringSet(y)): return Set(x) == Set(y) && x.count == y.count
        default: return false
        }
    }
}

/// An insertion-ordered map (Java's LinkedHashMap), as the archive code reads and builds its maps.
public struct OrderedMap<Value: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var keys: [String] = []
    private var storage: [String: Value] = [:]
    public init() {}
    public subscript(key: String) -> Value? { storage[key] }
    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }
    public func contains(_ key: String) -> Bool { storage[key] != nil }
    /// Map.put: the previous value, if any. A new key goes last; a replaced one keeps its place.
    @discardableResult public mutating func put(_ key: String, _ value: Value) -> Value? {
        let old = storage.updateValue(value, forKey: key)
        if old == nil { keys.append(key) }
        return old
    }
    public var entries: [(key: String, value: Value)] { keys.map { ($0, storage[$0]!) } }
    /// Map.remove: the removed value, if any.
    @discardableResult public mutating func remove(_ key: String) -> Value? {
        guard let old = storage.removeValue(forKey: key) else { return nil }
        keys.removeAll { $0 == key }
        return old
    }
    /// keySet().removeIf.
    public mutating func removeAll(where drop: (String) -> Bool) {
        let gone = keys.filter(drop)
        for key in gone { storage.removeValue(forKey: key) }
        if !gone.isEmpty { keys.removeAll { storage[$0] == nil } }
    }
}

/// Namespace → key → value.
public typealias BackupPrefs = OrderedMap<OrderedMap<BackupValue>>

public enum BackupPreferences {
    /// AppDataArchive.PREFERENCES: the namespaces, in their fixed order.
    public static let namespaces = ["app_settings", "profiles", "scooter", "control_evidence", "onboarding"]
    public static let MAX_PREFERENCES = 16 * 1024 * 1024
    static let MAX_KEYS = 20000

    /// encodePreferences(all, names): the declared namespaces in the fixed order, keys in Java order.
    public static func encode(_ all: BackupPrefs, namespaces names: [String]? = nil) throws -> [UInt8] {
        let wanted = names ?? namespaces
        let declared = namespaces.filter { wanted.contains($0) }
        guard declared.count == Set(wanted).count else { throw BackupError("backup_engine_unsupported_app_preference_group") }
        var out = JavaDataWriter()
        out.writeInt(Int32(declared.count))
        for name in declared {
            try string(&out, name)
            guard let values = all[name] else { throw BackupError("backup_engine_missing_app_preferences") }
            guard values.count <= MAX_KEYS else { throw BackupError("backup_engine_too_many_app_preferences") }
            out.writeInt(Int32(values.count))
            for key in values.keys.sorted(by: JavaText.javaLess) {
                guard key.utf16.count <= 512 else { throw BackupError("backup_engine_app_preference_key_too_long") }
                try string(&out, key)
                switch values[key]! {
                case let .string(v): out.writeByte(1); try string(&out, v)
                case let .boolean(v): out.writeByte(2); out.writeBoolean(v)
                case let .int(v): out.writeByte(3); out.writeInt(v)
                case let .long(v): out.writeByte(4); out.writeLong(v)
                case let .float(v): out.writeByte(5); out.writeFloat(v)
                case let .stringSet(items):
                    out.writeByte(6)
                    guard items.count <= MAX_KEYS else { throw BackupError("backup_engine_app_preference_set_too_large") }
                    out.writeInt(Int32(items.count))
                    for item in items { try string(&out, item) }
                }
                guard out.bytes.count <= MAX_PREFERENCES else { throw BackupError("backup_engine_app_preferences_exceed_backup") }
            }
        }
        return out.bytes
    }

    /// decodePreferences(data, subset): a subset declares any namespaces in the fixed order, each at most once;
    /// otherwise all five. Every count and length is checked before anything is set aside for it.
    public static func decode(_ data: [UInt8], subset: Bool = false) throws -> BackupPrefs {
        guard data.count <= MAX_PREFERENCES else { throw BackupError("backup_engine_app_preferences_exceed_backup") }
        var input = JavaDataReader(data)
        var result = BackupPrefs()
        let declared = Int(try input.readInt())
        if subset ? (declared < 0 || declared > namespaces.count) : declared != namespaces.count {
            throw BackupError("backup_engine_unsupported_app_preference_inventory")
        }
        var next = 0
        for n in 0..<declared {
            let expected = try string(&input, 512)
            let index = namespaces.firstIndex(of: expected) ?? -1
            if index < next || (!subset && index != n) { throw BackupError("backup_engine_unsupported_app_preference_inventory") }
            next = index + 1
            let count = Int(try input.readInt())
            guard count >= 0, count <= MAX_KEYS else { throw BackupError("backup_engine_invalid_preference_count") }
            var values = OrderedMap<BackupValue>()
            for _ in 0..<count {
                let key = try string(&input, 2048)
                if key.utf16.count > 512 || values.contains(key) { throw BackupError("backup_engine_invalid_duplicate_preference_key") }
                let value: BackupValue
                switch try input.readUnsignedByte() {
                case 1: value = .string(try string(&input, MAX_PREFERENCES))
                case 2:
                    let flag = try input.readUnsignedByte()
                    guard flag <= 1 else { throw BackupError("backup_engine_invalid_preference_boolean") }
                    value = .boolean(flag == 1)
                case 3: value = .int(try input.readInt())
                case 4: value = .long(try input.readLong())
                case 5: value = .float(try input.readFloat())
                case 6:
                    let size = Int(try input.readInt())
                    guard size >= 0, size <= MAX_KEYS else { throw BackupError("backup_engine_invalid_preference_set_size") }
                    var items: [String] = [], seen = Set<String>()
                    for _ in 0..<size {
                        let item = try string(&input, MAX_PREFERENCES)
                        guard seen.insert(item).inserted else { throw BackupError("backup_engine_duplicate_preference_set_item") }
                        items.append(item)
                    }
                    value = .stringSet(items)
                default: throw BackupError("backup_engine_unsupported_preference_type")
                }
                values.put(key, value)
            }
            result.put(expected, values)
        }
        guard input.read() == -1 else { throw BackupError("backup_engine_unexpected_preference_payload") }
        return result
    }

    private static func string(_ out: inout JavaDataWriter, _ value: String) throws {
        let bytes = Array(value.utf8)
        guard bytes.count <= MAX_PREFERENCES else { throw BackupError("backup_engine_app_preference_too_large") }
        out.writeInt(Int32(bytes.count)); out.write(bytes)
    }
    private static func string(_ input: inout JavaDataReader, _ maximum: Int) throws -> String {
        let length = Int(try input.readInt())
        guard length >= 0, length <= maximum, length <= input.available else { throw BackupError("backup_engine_invalid_preference_string") }
        guard let text = JavaText.strictUTF8(try input.readFully(length)) else { throw BackupError("backup_engine_invalid_preference_text") }
        return text
    }

    /// BackupRegistry.validateTypes: every namespace known, every registered key of its registered type, and the text
    /// size within Android's range. Unregistered keys travel unchanged.
    public static func validateTypes(_ all: BackupPrefs) throws {
        for (name, values) in all.entries {
            guard namespaces.contains(name) else { throw BackupError("backup_engine_backup_unsupported_preference_group") }
            for (key, value) in values.entries {
                if let rule = PrefsRegistry.rule(name, key), rule.type != value.type {
                    throw BackupError("backup_engine_backup_incompatible_app_preference")
                }
            }
        }
        if case let .float(scale)? = all["app_settings"]?["text_scale"], !(scale.isFinite && scale >= 0.5 && scale <= 3) {
            throw BackupError("backup_engine_backup_invalid_display_text")
        }
    }
}
