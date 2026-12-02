// The settings store against Android's own registry (ios/Parity/prefs-v1.json, written from Volt's Java by
// tests/ParityExportPrefs.java). The drift guard: every BackupRegistry rule, field for field and in order, and the
// defaults Android's read sites give, must be in PrefsRegistry exactly; a new or changed Android setting fails here until
// the iPhone's table follows it. Then the registry's lookups (Rule.matches, profile, rename, BackupRegistry.rule) and
// validateTypes' text size bound replay Java's answers, and every key round-trips through both storages.
import Foundation
import XCTest
@testable import VoltKit

final class PrefsParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("prefs-v1.json") }

    private func javaRules() throws -> [[String: Any]] { try XCTUnwrap(try json()["rules"] as? [[String: Any]]) }

    private func describe(_ rule: [String: Any]) -> String { "\(rule["namespace"] ?? "")/\(rule["key"] ?? "")" }

    // MARK: - The drift guard

    private func id(_ namespace: String?, _ key: String?, _ prefix: Bool?) -> String {
        "\(namespace ?? "")/\(key ?? "")\(prefix == true ? "*" : "")"
    }

    /// Each Java rule with its Swift rule, matched by namespace, key and prefix (not position, so one new Android
    /// setting is reported once, by name).
    private func pairs() throws -> [(PrefRule, [String: Any])] {
        let swift = Dictionary(PrefsRegistry.rules.map { (id($0.namespace, $0.key, $0.prefix), $0) }, uniquingKeysWith: { a, _ in a })
        return try javaRules().compactMap { j in
            swift[id(j["namespace"] as? String, j["key"] as? String, j["prefix"] as? Bool)].map { ($0, j) }
        }
    }

    func testTheTableIsAndroidsRegistryRuleForRule() throws {
        let java = try javaRules()
        let javaIDs = java.map { id($0["namespace"] as? String, $0["key"] as? String, $0["prefix"] as? Bool) }
        let swiftIDs = PrefsRegistry.rules.map { id($0.namespace, $0.key, $0.prefix) }
        XCTAssertEqual(Set(swiftIDs).count, swiftIDs.count, "PrefsRegistry lists a key twice")
        for missing in javaIDs where !swiftIDs.contains(missing) {
            XCTFail("Android's BackupRegistry has \(missing); add it to PrefsRegistry with its Java default")
        }
        for extra in swiftIDs where !javaIDs.contains(extra) {
            XCTFail("PrefsRegistry has \(extra), which Android's BackupRegistry no longer has")
        }
        if Set(javaIDs) == Set(swiftIDs) { XCTAssertEqual(swiftIDs, javaIDs, "PrefsRegistry.rules must keep BackupRegistry's order") }
        for (swift, javaRule) in try pairs() {
            let name = describe(javaRule)
            XCTAssertEqual(swift.type.rawValue, javaRule["type"] as? String, name)
            XCTAssertEqual(swift.category?.rawValue, javaRule["category"] as? String, name)
            XCTAssertEqual(swift.reason, javaRule["reason"] as? String, name)
            XCTAssertEqual(swift.perProfile, javaRule["perProfile"] as? Bool, name)
            XCTAssertEqual(swift.slot, javaRule["slot"] as? Bool, name)
            XCTAssertEqual(swift.replaceOnly, javaRule["replaceOnly"] as? Bool, name)
            XCTAssertEqual(swift.reads, javaRule["reads"] as? [String], "\(name): Android's read-site defaults changed")
        }
    }

    func testCategoriesAndNamespacesAreAndroids() throws {
        let j = try json()
        XCTAssertEqual(j["registryVersion"] as? Int, PrefsRegistry.version)
        let categories = try XCTUnwrap(j["categories"] as? [[String: String]])
        XCTAssertEqual(categories.map { $0["id"]! }, PrefCategory.allCases.map(\.rawValue))
        XCTAssertEqual(categories.map { $0["label"]! }, PrefCategory.allCases.map(\.label))
        XCTAssertEqual(j["namespaces"] as? [String], PrefsRegistry.namespaces)
        XCTAssertEqual(j["privateNamespaces"] as? [String], PrefsRegistry.privateNamespaces)
        XCTAssertEqual(Set(PrefsRegistry.rules.map(\.namespace)), Set(PrefsRegistry.namespaces))
    }

    /// A Swift value as the Java literal the read sites would spell it ("dark" quoted, 2000, true, 0.62).
    private func javaLiteral(_ value: PrefValue) -> String? {
        switch value {
        case let .string(s): return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        case let .boolean(b): return String(b)
        case let .int(i): return String(i)
        case let .long(l): return String(l)
        case let .float(f): return f == f.rounded() && abs(f) < 1e7 ? String(Int(f)) : String(f)
        case .stringSet: return nil
        }
    }

    /// The default each key reads as is the one Android gives: a function's answer for a missing key where Android
    /// reads through one ("absent"); else the read sites' only default; else a hand-checked pick among them.
    func testFallbacksAreAndroidsDefaults() throws {
        for (swift, javaRule) in try pairs() {
            let name = describe(javaRule)
            if let fallback = swift.fallback { XCTAssertEqual(fallback.type, swift.type, name) }
            if let absent = javaRule["absent"] {
                switch (swift.fallback, absent) {
                case let (.stringSet(set)?, items as [String]): XCTAssertEqual(set, Set(items), name)
                case let (.string(s)?, text as String): XCTAssertEqual(s, text, name)
                case let (.boolean(b)?, text as String): XCTAssertEqual(String(b), text, name)
                case let (.int(i)?, text as String): XCTAssertEqual(String(i), text, name)
                case let (.float(f)?, text as String): XCTAssertEqual(f, Float(text), name)
                default: XCTFail("\(name): Android reads a missing key as \(absent); the table has \(String(describing: swift.fallback))")
                }
                continue
            }
            let reads = swift.reads, literals = reads.filter { !$0.hasPrefix("expr:") && $0 != "null" }
            if reads.count == 1, literals.count == 1 {
                XCTAssertEqual(swift.fallback.flatMap(javaLiteral), literals[0], "\(name): Android's one read default")
            } else if reads.isEmpty || reads == ["null"] {
                if PrefsRegistry.handChecked[swift.key] == nil { XCTAssertNil(swift.fallback, "\(name): Android reads absence itself") }
            } else if let fallback = swift.fallback, let literal = javaLiteral(fallback) {
                XCTAssertTrue(literals.contains(literal), "\(name): \(literal) isn't one of Android's read defaults \(reads)")
            }
        }
    }

    func testDefaultsAreAllowedValues() {
        for rule in PrefsRegistry.rules {
            if let fallback = rule.fallback { XCTAssertTrue(rule.allowed.admits(fallback), "\(rule.namespace)/\(rule.key)") }
        }
    }

    func testEveryListedKeyIsRegistered() {
        let keys = Set(PrefsRegistry.rules.map(\.key))
        for key in PrefsRegistry.androidOnly.keys { XCTAssertTrue(keys.contains(key), key) }
        for key in PrefsRegistry.retired { XCTAssertTrue(keys.contains(key), key) }
        for key in PrefsRegistry.handChecked.keys { XCTAssertTrue(keys.contains(key), key) }
    }

    // MARK: - Lookups and the text size bound

    func testLookupsMatchJava() throws {
        let cases = try XCTUnwrap(try json()["cases"] as? [[String: Any]])
        var rules = 0, scales = 0
        for c in cases {
            switch c["kind"] as? String {
            case "rule":
                let namespace = c["namespace"] as! String, name = c["name"] as! String
                let expect = c["expect"] as! [String: Any]
                let index = PrefsRegistry.index(namespace, name)
                XCTAssertEqual(index ?? -1, expect["rule"] as? Int, "\(namespace)/\(name)")
                let profile = index.flatMap { PrefsRegistry.rules[$0].profile(name) }
                XCTAssertEqual(profile, expect["profile"] as? String, "\(namespace)/\(name) profile")
                let renamed = index.flatMap { PrefsRegistry.rules[$0].rename(name, to: "q-42") }
                XCTAssertEqual(renamed, expect["renamed"] as? String, "\(namespace)/\(name) renamed")
                rules += 1
            case "textScale":
                let bits = UInt32(c["value"] as! String, radix: 16)!
                XCTAssertEqual(PrefsRegistry.validTextScale(Float(bitPattern: bits)), c["expect"] as? Bool, c["value"] as! String)
                scales += 1
            default: XCTFail("unknown case \(c)")
            }
        }
        XCTAssertGreaterThan(rules, 40); XCTAssertEqual(scales, 10)
    }

    // MARK: - The store

    private func sample(_ type: PrefType) -> PrefValue {
        switch type {
        case .string: return .string("value ü \"x\"")
        case .boolean: return .boolean(true)
        case .int: return .int(-2_147_483_648)
        case .long: return .long(9_007_199_254_740_993)
        case .float: return .float(0.62)
        case .stringSet: return .stringSet(["b", "a", ""])
        }
    }

    private func storedName(_ rule: PrefRule) -> String { rule.prefix ? rule.key + (rule.slot ? "p1_3" : "p1") : rule.key }

    /// Every registered key, Android-only ones included, stores and reads back its type exactly in both storages.
    func testEveryKeyRoundTripsInBothStorages() throws {
        let suite = "volt.prefs.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for storage in [MemoryPrefStorage(), UserDefaultsPrefStorage(defaults)] as [PrefStorage] {
            let prefs = Prefs(storage)
            for rule in PrefsRegistry.rules where !rule.secret {
                let name = storedName(rule), value = sample(rule.type)
                XCTAssertNil(prefs.raw(rule.namespace, name), "\(rule.namespace)/\(name) starts empty")
                XCTAssertTrue(prefs.setRaw(value, rule.namespace, name), "\(rule.namespace)/\(name)")
                XCTAssertEqual(prefs.raw(rule.namespace, name), value, "\(rule.namespace)/\(name) in \(type(of: storage))")
            }
            for namespace in PrefsRegistry.namespaces {
                let expected = Set(PrefsRegistry.rules.filter { $0.namespace == namespace && !$0.secret }.map(storedName))
                XCTAssertEqual(Set(storage.keys(in: namespace)), expected, namespace)
            }
            for rule in PrefsRegistry.rules where !rule.secret {
                XCTAssertTrue(prefs.setRaw(nil, rule.namespace, storedName(rule)))
                XCTAssertNil(prefs.raw(rule.namespace, storedName(rule)))
            }
        }
    }

    /// Owner keys stay in the Keychain: no setter puts a secret entry in UserDefaults (typed, raw, bulk, or the storage
    /// itself), and none reads one back even when something else wrote it there.
    func testSecretEntriesNeverReachUserDefaults() throws {
        XCTAssertEqual(Set(PrefsRegistry.rules.filter(\.secret).map { $0.namespace + "/" + $0.key }), Set(PrefsRegistry.secret.keys))
        XCTAssertTrue(PrefsRegistry.Profiles.items.rule.secret); XCTAssertTrue(PrefsRegistry.Scooter.identity.rule.secret)
        let suite = "volt.prefs.secret.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let before = Set(defaults.dictionaryRepresentation().keys)
        let storage = UserDefaultsPrefStorage(defaults), prefs = Prefs(storage)
        let profiles = "[{\"id\":\"p1\",\"identity\":\"00112233445566778899aabbccddeeff\"}]"
        XCTAssertFalse(prefs.set(PrefsRegistry.Profiles.items, profiles))
        XCTAssertFalse(prefs.set(PrefsRegistry.Scooter.identity, "00112233445566778899aabbccddeeff"))
        XCTAssertFalse(prefs.setRaw(.string(profiles), "profiles", "items"))
        XCTAssertFalse(prefs.setRaw(.string("00112233445566778899aabbccddeeff"), "scooter", "identity"))
        XCTAssertEqual(prefs.setAll([("profiles", "items", .string(profiles)), ("scooter", "identity", .string("00")),
                                     ("app_settings", "units", .string("km"))]), ["profiles/items", "scooter/identity"])
        XCTAssertFalse(storage.set(.string(profiles), "profiles", "items"))
        XCTAssertFalse(storage.set(.string("00"), "scooter", "identity"))
        XCTAssertEqual(Set(defaults.dictionaryRepresentation().keys).subtracting(before), ["units"], "only the ordinary setting")
        XCTAssertNil(defaults.object(forKey: "profiles.items")); XCTAssertNil(defaults.object(forKey: "scooter.identity"))
        // Even a value something else left in UserDefaults never reads back through Prefs or the storage.
        defaults.set(profiles, forKey: "profiles.items"); defaults.set("00", forKey: "scooter.identity")
        XCTAssertNil(prefs.get(PrefsRegistry.Profiles.items)); XCTAssertNil(prefs.stored(PrefsRegistry.Scooter.identity))
        XCTAssertNil(prefs.raw("profiles", "items")); XCTAssertNil(storage.value("scooter", "identity", as: .string))
        XCTAssertFalse(storage.keys(in: "profiles").contains("items")); XCTAssertFalse(storage.keys(in: "scooter").contains("identity"))
        // Prefs refuses them over any storage, memory included.
        let memory = Prefs(MemoryPrefStorage())
        XCTAssertFalse(memory.set(PrefsRegistry.Profiles.items, profiles))
        XCTAssertNil(memory.storage.value("profiles", "items", as: .string))
    }

    /// The float reader takes only a number stored as a floating-point value.
    func testFloatReaderRejectsOtherTypes() throws {
        let suite = "volt.prefs.float.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Prefs(UserDefaultsPrefStorage(defaults))
        defaults.set(2, forKey: "text_scale"); XCTAssertNil(prefs.stored(PrefsRegistry.App.textScale), "a whole number")
        defaults.set(true, forKey: "text_scale"); XCTAssertNil(prefs.stored(PrefsRegistry.App.textScale), "a Bool")
        defaults.set("1.2", forKey: "text_scale"); XCTAssertNil(prefs.stored(PrefsRegistry.App.textScale), "a string")
        defaults.set(Float(1.25), forKey: "text_scale"); XCTAssertEqual(prefs.stored(PrefsRegistry.App.textScale), 1.25)
        defaults.set(Double(1.5), forKey: "text_scale"); XCTAssertEqual(prefs.stored(PrefsRegistry.App.textScale), 1.5)
        XCTAssertEqual(prefs.get(PrefsRegistry.App.rangeSource("p1")!), "scooter", "ScooterService: RangeSource.SCOOTER")
    }

    /// Every Android read site the exporter can't tie to a key is listed here, checked by hand.
    func testUnscannedReadsAreListed() throws {
        let java = try XCTUnwrap(try json()["unresolvedReads"] as? [String])
        XCTAssertEqual(Set(java), Set(PrefsRegistry.unscannedReads.keys),
                       "A new Android read site the exporter can't resolve: check its key's default and list it in PrefsRegistry.unscannedReads")
    }

    func testWrongTypesAndUnknownKeysAreRefused() {
        let prefs = Prefs(MemoryPrefStorage())
        XCTAssertFalse(prefs.setRaw(.int(1), "app_settings", "theme"))
        XCTAssertFalse(prefs.setRaw(.string("x"), "app_settings", "not_a_volt_key"))
        XCTAssertFalse(prefs.setRaw(.string("x"), "pending_documents", "x"))
        XCTAssertNil(prefs.raw("app_settings", "theme"))
    }

    func testTypedAccessorsReadAndroidsDefaults() {
        let prefs = Prefs(MemoryPrefStorage())
        XCTAssertEqual(prefs.get(PrefsRegistry.App.units), "mi")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.temperatureUnit), "c")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.theme), "dark")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.autoConnect), true)
        XCTAssertEqual(prefs.get(PrefsRegistry.App.pollIntervalMs), 2000)
        XCTAssertEqual(prefs.get(PrefsRegistry.App.textScale), 1)
        XCTAssertEqual(prefs.get(PrefsRegistry.App.rideChartSeries), ["power_w", "speed_kmh"])
        XCTAssertEqual(prefs.get(PrefsRegistry.App.homeMomentCharging), true)
        XCTAssertNil(prefs.get(PrefsRegistry.App.mapStyle))
        let reading = PrefsRegistry.App.chargeTimeReading("p1")!
        XCTAssertEqual(reading.name, "charge_time_reading_p1")
        XCTAssertNil(prefs.get(reading))
        XCTAssertNil(PrefsRegistry.App.chargeTimeReading(""))
        prefs.set(reading, "full")
        XCTAssertEqual(prefs.get(reading), "full")
        XCTAssertNil(prefs.get(PrefsRegistry.App.chargeTimeReading("p2")!))
        // An unknown stored choice reads as Android's default through valid(), as it is through get().
        prefs.set(PrefsRegistry.App.units, "furlongs")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.units), "furlongs")
        XCTAssertEqual(prefs.valid(PrefsRegistry.App.units), "mi")
        prefs.set(PrefsRegistry.App.units, "km")
        XCTAssertEqual(prefs.valid(PrefsRegistry.App.units), "km")
        prefs.remove(PrefsRegistry.App.units)
        XCTAssertEqual(prefs.get(PrefsRegistry.App.units), "mi")
    }

    /// The settings the app already stored before this store keep their names, values and defaults.
    func testTheAppsExistingSettingsAreTheRegistrys() {
        XCTAssertEqual(UnitPreferences.unitsKey, "units")
        XCTAssertEqual(UnitPreferences.unitsDefault, "mi")
        XCTAssertEqual(UnitPreferences.unitsValues, ["mi", "km", "dual"])
        XCTAssertEqual(UnitPreferences.temperatureKey, "temperature_unit")
        XCTAssertEqual(UnitPreferences.temperatureDefault, "c")
        XCTAssertEqual(UnitPreferences.temperatureValues, ["c", "f"])
        XCTAssertEqual(PrefsRegistry.App.chargeTimeReading.rule.key, ChargeTimeReadings.KEY)
        XCTAssertEqual(PrefsRegistry.App.chargeTimeReading("p1")?.name, ChargeTimeReadings.key("p1"))
        XCTAssertEqual(PrefsRegistry.App.chargeTimeReading.rule.choices.sorted(),
                       [ChargeTimeReadings.FULL_CHOICE, ChargeTimeReadings.LIMIT_CHOICE].sorted())
        XCTAssertEqual(PrefsRegistry.App.chargeTimeReading.rule.category, .scooterPreferences)
        XCTAssertTrue(PrefsRegistry.App.chargeTimeReading.rule.perProfile)
        XCTAssertEqual(PrefsRegistry.App.autoConnect.name, "auto_connect")
        XCTAssertEqual(PrefsRegistry.App.autoConnect.defaultValue, true)
    }

    /// Units read through Prefs as they did straight from UserDefaults: Android's default for a missing or unknown value.
    func testUnitPreferencesReadThroughPrefs() throws {
        let suite = "volt.prefs.units.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(UnitPreferences.units(defaults), "mi"); XCTAssertEqual(UnitPreferences.temperature(defaults), "c")
        for value in ["mi", "km", "dual"] { defaults.set(value, forKey: "units"); XCTAssertEqual(UnitPreferences.units(defaults), value) }
        for value in ["c", "f"] { defaults.set(value, forKey: "temperature_unit"); XCTAssertEqual(UnitPreferences.temperature(defaults), value) }
        defaults.set("furlongs", forKey: "units"); defaults.set("k", forKey: "temperature_unit")
        XCTAssertEqual(UnitPreferences.units(defaults), "mi"); XCTAssertEqual(UnitPreferences.temperature(defaults), "c")
    }

    /// app_settings keys sit in UserDefaults under their own names, where @AppStorage and the units settings read them;
    /// other namespaces are kept apart by a "<namespace>." prefix.
    func testUserDefaultsLayout() throws {
        let suite = "volt.prefs.layout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Prefs(UserDefaultsPrefStorage(defaults))
        prefs.set(PrefsRegistry.App.units, "km")
        XCTAssertEqual(defaults.string(forKey: "units"), "km")
        XCTAssertEqual(UnitPreferences.units(defaults), "km")
        defaults.set("f", forKey: "temperature_unit")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.temperatureUnit), "f")
        prefs.set(PrefsRegistry.Profiles.active, "p1")
        XCTAssertEqual(defaults.string(forKey: "profiles.active"), "p1")
        XCTAssertNil(defaults.object(forKey: "active"))
        // Types stay apart: a stored Bool isn't an int, and an int isn't a float's Bool.
        defaults.set(true, forKey: "dashboard_columns")
        XCTAssertNil(prefs.stored(PrefsRegistry.App.dashboardColumns))
        defaults.set(3, forKey: "haptics_enabled")
        XCTAssertNil(prefs.stored(PrefsRegistry.App.hapticsEnabled))
        defaults.set(Int64(Int32.max) + 1, forKey: "poll_interval_ms")
        XCTAssertNil(prefs.stored(PrefsRegistry.App.pollIntervalMs), "beyond Android's int")
    }
}
