// Volt's settings on the iPhone, under Android's names (BackupRegistry.java): every preference key and per-scooter key
// prefix Android classifies for backups, with Android's namespace, type, backup category, default and valid values, so
// an Android backup can later restore here one to one. PrefsRegistry holds the table; Prefs reads and writes it over a
// small storage protocol (UserDefaults in the app, memory in tests). ios/Parity/prefs-v1.json (tests/ParityExportPrefs.java)
// is the Java's own registry and read-site defaults; PrefsParityTests fails when this table differs from it.
//
// Owner keys never pass through here. The entries that hold one (PrefsRegistry.secret: Android's profiles.items and the
// pre-profile scooter.identity) read as nil and refuse every write, in Prefs and in UserDefaultsPrefStorage. The backup
// restore must translate Android's profiles into SavedScooter records plus the device-only Keychain (OwnerKeyStore).
import Foundation

/// A stored value's type, as BackupRegistry.Rule.type names it (String, Boolean, Integer, Long, Float, Set<String>).
public enum PrefType: String, Sendable, CaseIterable {
    case string, boolean, int, long, float, stringSet
}

/// A backup category (BackupRegistry.CATEGORIES), with its English label (BackupRegistry.LABELS).
public enum PrefCategory: String, Sendable, CaseIterable {
    case scooters, dashboards, preferences, rides, charges, history
    case scooterPreferences = "scooter-preferences"

    public var label: String {
        switch self {
        case .scooters: return TextCatalog.string("backup_engine_category_scooters")
        case .dashboards: return TextCatalog.string("backup_engine_category_dashboards")
        case .preferences: return TextCatalog.string("backup_engine_category_preferences")
        case .rides: return TextCatalog.string("backup_engine_category_rides")
        case .charges: return TextCatalog.string("backup_engine_category_charges")
        case .history: return TextCatalog.string("backup_engine_category_history")
        case .scooterPreferences: return TextCatalog.string("backup_engine_category_scooter_preferences")
        }
    }
}

/// One stored value with Android's type. A string set has no order (SharedPreferences keeps a HashSet).
public enum PrefValue: Equatable, Sendable {
    case string(String)
    case boolean(Bool)
    case int(Int)
    case long(Int64)
    case float(Float)
    case stringSet(Set<String>)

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
}

/// The values a key may hold, where Android limits them: its settings' choices, a clamp, or a backup check.
public enum PrefAllowed: Equatable, Sendable {
    case any
    case oneOf([String])
    case ints([Int])
    case intRange(ClosedRange<Int>)
    case floatRange(ClosedRange<Float>)

    public func admits(_ value: PrefValue) -> Bool {
        switch (self, value) {
        case (.any, _): return true
        case let (.oneOf(values), .string(s)): return values.contains(s)
        case let (.ints(values), .int(i)): return values.contains(i)
        case let (.intRange(range), .int(i)): return range.contains(i)
        case let (.floatRange(range), .float(f)): return f.isFinite && range.contains(f)
        default: return false
        }
    }
}

/// One BackupRegistry.Rule, plus what the iPhone needs to read it: the value a missing key reads as, the valid values,
/// and the defaults Android's read sites give (`reads`, as tests/ParityExportPrefs.java finds them: a Java literal, a
/// resolved constant, or "expr:" and the expression's source).
public struct PrefRule: Equatable, Sendable {
    public let namespace: String
    /// The key, or for a prefix rule the prefix every key starts with (a scooter's profile ID or another ID follows).
    public let key: String
    public let prefix: Bool
    public let type: PrefType
    /// The backup category, or nil for a key backups never carry (`reason` says why).
    public let category: PrefCategory?
    public let reason: String?
    public let perProfile: Bool
    /// A per-profile key ending in "_<digit>" (dashboard_slot_v1_<profile>_<slot>).
    public let slot: Bool
    /// Restored by an exact restore only, never merged (the pre-profile "scooter" setup).
    public let replaceOnly: Bool
    /// What a missing key reads as on Android; nil when Android reads absence as its own state.
    public let fallback: PrefValue?
    public let allowed: PrefAllowed
    public let reads: [String]
    public let about: String

    /// The entry holds an owner key or identity (PrefsRegistry.secret): never read or written through Prefs.
    public var secret: Bool { PrefsRegistry.secret[namespace + "/" + key] != nil }

    /// A string key's choices (its settings row's stored values, in Android's order), else [].
    public var choices: [String] {
        if case let .oneOf(values) = allowed { return values }
        return []
    }

    /// Rule.matches: the exact key, or a longer name starting with the prefix.
    public func matches(_ name: String) -> Bool {
        prefix ? name.hasPrefix(key) && name.count > key.count : name == key
    }

    /// Rule.profile: the profile ID a per-scooter key carries, or nil.
    public func profile(_ name: String) -> String? {
        guard perProfile, matches(name) else { return nil }
        var rest = String(name.dropFirst(key.count))
        if slot {
            guard let split = rest.lastIndex(of: "_"), split > rest.startIndex else { return nil }
            let suffix = rest[rest.index(after: split)...]
            guard suffix.count == 1, let c = suffix.first, ("0"..."9").contains(c) else { return nil }
            rest = String(rest[..<split])
        }
        return rest.isEmpty ? nil : rest
    }

    /// Rule.rename: the same key for another scooter, its slot suffix kept. Nil where Java throws (no profile).
    public func rename(_ name: String, to profile: String) -> String? {
        guard let source = self.profile(name) else { return nil }
        return key + profile + String(name.dropFirst(key.count + source.count))
    }
}

/// A Swift type a preference holds: String, Bool, Int (Android int), Int64 (long), Float, Set<String>.
public protocol PrefStorable: Equatable, Sendable {
    static var prefType: PrefType { get }
    init?(prefValue: PrefValue)
    var prefValue: PrefValue { get }
}

extension String: PrefStorable {
    public static var prefType: PrefType { .string }
    public init?(prefValue: PrefValue) { guard case let .string(v) = prefValue else { return nil }; self = v }
    public var prefValue: PrefValue { .string(self) }
}
extension Bool: PrefStorable {
    public static var prefType: PrefType { .boolean }
    public init?(prefValue: PrefValue) { guard case let .boolean(v) = prefValue else { return nil }; self = v }
    public var prefValue: PrefValue { .boolean(self) }
}
extension Int: PrefStorable {
    public static var prefType: PrefType { .int }
    public init?(prefValue: PrefValue) { guard case let .int(v) = prefValue else { return nil }; self = v }
    public var prefValue: PrefValue { .int(self) }
}
extension Int64: PrefStorable {
    public static var prefType: PrefType { .long }
    public init?(prefValue: PrefValue) { guard case let .long(v) = prefValue else { return nil }; self = v }
    public var prefValue: PrefValue { .long(self) }
}
extension Float: PrefStorable {
    public static var prefType: PrefType { .float }
    public init?(prefValue: PrefValue) { guard case let .float(v) = prefValue else { return nil }; self = v }
    public var prefValue: PrefValue { .float(self) }
}
extension Set: PrefStorable where Element == String {
    public static var prefType: PrefType { .stringSet }
    public init?(prefValue: PrefValue) { guard case let .stringSet(v) = prefValue else { return nil }; self = v }
    public var prefValue: PrefValue { .stringSet(self) }
}

/// One key with its Swift type.
public struct Pref<Value: PrefStorable>: Sendable {
    public let rule: PrefRule
    /// The stored key (for a per-scooter key, the prefix and the profile ID).
    public let name: String

    /// What a missing key reads as, or nil when Android reads absence as its own state.
    public var defaultValue: Value? { rule.fallback.flatMap(Value.init(prefValue:)) }

    init(_ namespace: String, _ key: String, _ category: PrefCategory?, reason: String? = nil, perProfile: Bool = false,
         slot: Bool = false, replaceOnly: Bool = false, fallback: PrefValue? = nil, allowed: PrefAllowed = .any,
         reads: [String], about: String = "") {
        rule = PrefRule(namespace: namespace, key: key, prefix: false, type: Value.prefType, category: category, reason: reason,
                        perProfile: perProfile, slot: slot, replaceOnly: replaceOnly, fallback: fallback, allowed: allowed,
                        reads: reads, about: about)
        name = key
    }

    init(rule: PrefRule, name: String) { self.rule = rule; self.name = name }
}

/// A key prefix with its Swift type: one key per scooter profile (or per tip, model or reading group).
public struct PrefFamily<Value: PrefStorable>: Sendable {
    public let rule: PrefRule

    init(_ namespace: String, _ key: String, _ category: PrefCategory?, reason: String? = nil, perProfile: Bool = false,
         slot: Bool = false, replaceOnly: Bool = false, fallback: PrefValue? = nil, allowed: PrefAllowed = .any,
         reads: [String], about: String = "") {
        rule = PrefRule(namespace: namespace, key: key, prefix: true, type: Value.prefType, category: category, reason: reason,
                        perProfile: perProfile, slot: slot, replaceOnly: replaceOnly, fallback: fallback, allowed: allowed,
                        reads: reads, about: about)
    }

    /// The key for one ID (Android writes the prefix and the ID with nothing between), nil for an empty ID.
    public func callAsFunction(_ id: String) -> Pref<Value>? {
        id.isEmpty ? nil : Pref(rule: rule, name: rule.key + id)
    }
}

/// Where preferences live: a SharedPreferences-like store of typed values by namespace and key.
public protocol PrefStorage: AnyObject {
    /// The stored value read as `type`, or nil when absent or stored as another type.
    func value(_ namespace: String, _ key: String, as type: PrefType) -> PrefValue?
    /// Stores the value, or removes the key for nil. False when the storage refuses the key (nothing is written).
    @discardableResult
    func set(_ value: PrefValue?, _ namespace: String, _ key: String) -> Bool
    /// Every key stored in the namespace (for app_settings in UserDefaults, only the keys BackupRegistry knows).
    func keys(in namespace: String) -> [String]
}

/// Preferences in memory, for tests and previews.
public final class MemoryPrefStorage: PrefStorage {
    private var values: [String: [String: PrefValue]] = [:]
    private let lock = NSLock()

    public init() {}

    public func value(_ namespace: String, _ key: String, as type: PrefType) -> PrefValue? {
        lock.lock(); defer { lock.unlock() }
        guard let stored = values[namespace]?[key], stored.type == type else { return nil }
        return stored
    }

    @discardableResult
    public func set(_ value: PrefValue?, _ namespace: String, _ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        values[namespace, default: [:]][key] = value
        return true
    }

    public func keys(in namespace: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return values[namespace].map { Array($0.keys).sorted() } ?? []
    }
}

/// Preferences in UserDefaults. Android's app_settings keys are stored under their own names, where the app's units
/// settings already were (and where SwiftUI's @AppStorage reads them); every other namespace's keys are stored as
/// "<namespace>.<key>" so the same key in two namespaces stays apart. A string set is stored as a sorted array.
public final class UserDefaultsPrefStorage: PrefStorage {
    public static let appNamespace = "app_settings"
    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    public static func storedKey(_ namespace: String, _ key: String) -> String {
        namespace == appNamespace ? key : namespace + "." + key
    }

    /// An entry that holds an owner key (PrefsRegistry.secret): never in UserDefaults, whoever asks.
    public static func refuses(_ namespace: String, _ key: String) -> Bool {
        PrefsRegistry.rule(namespace, key)?.secret == true
    }

    public func value(_ namespace: String, _ key: String, as type: PrefType) -> PrefValue? {
        guard !Self.refuses(namespace, key) else { return nil }
        guard let object = defaults.object(forKey: Self.storedKey(namespace, key)) else { return nil }
        switch type {
        case .string: return (object as? String).map(PrefValue.string)
        case .boolean:
            guard let n = object as? NSNumber, Self.isBoolean(n) else { return nil }
            return .boolean(n.boolValue)
        case .int:
            guard let n = Self.integer(object), let i = Int32(exactly: n) else { return nil }
            return .int(Int(i))
        case .long:
            guard let n = Self.integer(object) else { return nil }
            return .long(n)
        case .float:
            // Only a number stored as a floating-point value: a whole number or a Bool is another type, read as missing.
            guard let n = object as? NSNumber, !Self.isBoolean(n), Self.isFloat(n) else { return nil }
            return .float(n.floatValue)
        case .stringSet:
            guard let items = object as? [String] else { return nil }
            return .stringSet(Set(items))
        }
    }

    #if canImport(Darwin)
    private static func isBoolean(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }
    private static func isFloat(_ n: NSNumber) -> Bool { CFNumberIsFloatType(n) }
    #else
    // Linux CI only (the iPhone and Mac use Core Foundation's checks above): swift-corelibs-foundation keeps the Swift
    // value's type and reports a Bool as "c", a Float or Double as "f" or "d". Prefs never stores an Int8.
    private static func isBoolean(_ n: NSNumber) -> Bool { String(cString: n.objCType) == "c" }
    private static func isFloat(_ n: NSNumber) -> Bool { ["f", "d"].contains(String(cString: n.objCType)) }
    #endif

    private static func integer(_ object: Any) -> Int64? {
        guard let n = object as? NSNumber, !Self.isBoolean(n), !Self.isFloat(n) else { return nil }
        return n.int64Value
    }

    @discardableResult
    public func set(_ value: PrefValue?, _ namespace: String, _ key: String) -> Bool {
        guard !Self.refuses(namespace, key) else { return false }
        let name = Self.storedKey(namespace, key)
        switch value {
        case nil: defaults.removeObject(forKey: name)
        case let .string(v)?: defaults.set(v, forKey: name)
        case let .boolean(v)?: defaults.set(v, forKey: name)
        case let .int(v)?: defaults.set(v, forKey: name)
        case let .long(v)?: defaults.set(NSNumber(value: v), forKey: name)
        case let .float(v)?: defaults.set(NSNumber(value: v), forKey: name)
        case let .stringSet(v)?: defaults.set(v.sorted(), forKey: name)
        }
        return true
    }

    public func keys(in namespace: String) -> [String] {
        let all = defaults.dictionaryRepresentation().keys
        if namespace == Self.appNamespace {
            return all.filter { PrefsRegistry.rule(namespace, $0) != nil && !Self.refuses(namespace, $0) }.sorted()
        }
        let head = namespace + "."
        return all.filter { $0.hasPrefix(head) && $0.count > head.count }.map { String($0.dropFirst(head.count)) }
            .filter { !Self.refuses(namespace, $0) }.sorted()
    }
}

/// Typed reads and writes of Android's preferences.
public final class Prefs {
    public let storage: PrefStorage

    public init(_ storage: PrefStorage) { self.storage = storage }

    /// The app's own store: UserDefaults.standard, laid out as UserDefaultsPrefStorage describes.
    public static func standard() -> Prefs { Prefs(UserDefaultsPrefStorage(.standard)) }

    /// The stored value, or nil when there is none (or it is stored as another type).
    /// A secret entry (an owner key) always reads nil: it lives in the Keychain, not here.
    public func stored<V>(_ pref: Pref<V>) -> V? {
        guard !pref.rule.secret else { return nil }
        return storage.value(pref.rule.namespace, pref.name, as: V.prefType).flatMap(V.init(prefValue:))
    }

    /// The stored value, else Android's default (nil only for a key Android reads absence from).
    public func get<V>(_ pref: Pref<V>) -> V? { pref.rule.secret ? nil : stored(pref) ?? pref.defaultValue }

    /// The stored value when it is one Android allows, else Android's default: as Android's settings rows read a
    /// choice (MoreScreen.segmentedField), so an unknown value shows the default.
    public func valid<V>(_ pref: Pref<V>) -> V? {
        if let value = stored(pref), pref.rule.allowed.admits(value.prefValue) { return value }
        return pref.defaultValue
    }

    /// Stores the value, or removes the key for nil. False, with nothing written, for a secret entry (an owner key).
    @discardableResult
    public func set<V>(_ pref: Pref<V>, _ value: V?) -> Bool {
        guard !pref.rule.secret else { return false }
        return storage.set(value?.prefValue, pref.rule.namespace, pref.name)
    }

    @discardableResult
    public func remove<V>(_ pref: Pref<V>) -> Bool { set(pref, nil) }

    /// Any stored key as its registered type (a backup's view), or nil for an unregistered or absent key.
    public func raw(_ namespace: String, _ key: String) -> PrefValue? {
        guard let rule = PrefsRegistry.rule(namespace, key), !rule.secret else { return nil }
        return storage.value(namespace, key, as: rule.type)
    }

    /// Stores a value under any registered key whose type it has (a restore's write). False when the key isn't
    /// registered or the type differs, as BackupRegistry.validateTypes refuses it, and for a secret entry (an owner key:
    /// a restore puts those in SavedScooter and the Keychain, never here).
    @discardableResult
    public func setRaw(_ value: PrefValue?, _ namespace: String, _ key: String) -> Bool {
        guard let rule = PrefsRegistry.rule(namespace, key), !rule.secret else { return false }
        if let value, value.type != rule.type { return false }
        return storage.set(value, namespace, key)
    }

    /// Stores many values at once (a restore's batch), each as setRaw does. Returns the "namespace/key" of every entry
    /// refused (unregistered, wrong type, or secret); the others are written.
    @discardableResult
    public func setAll(_ values: [(namespace: String, key: String, value: PrefValue?)]) -> [String] {
        values.compactMap { setRaw($0.value, $0.namespace, $0.key) ? nil : $0.namespace + "/" + $0.key }
    }
}
