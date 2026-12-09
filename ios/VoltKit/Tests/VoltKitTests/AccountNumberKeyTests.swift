// The owner key from a NAVEE account's number (AccountNumberKey): NewOwnerKey.java's rule (six big-endian bytes, 0x88
// on top when the number leaves the top byte zero), its refusals, and the route word through a backup both ways.
// Synthetic numbers only.
import XCTest
@testable import VoltKit

final class AccountNumberKeyTests: XCTestCase {
    private func key(_ text: String) -> String? { AccountNumberKey.key(text).key }
    private func refusal(_ text: String) -> AccountNumberKey.Refusal? { AccountNumberKey.key(text).refusal }

    // MARK: the rule

    func testRangeEnds() {
        XCTAssertEqual(refusal("0"), .zero)
        XCTAssertEqual(key("1"), "880000000001")
        // The largest 12-digit number makes a key; 2^40 - 1 (13 digits) is refused as a NAVEE ID, though the rule
        // would still give it the marker.
        XCTAssertEqual(key("999999999999"), "88E8D4A50FFF")
        // 2^40 up to 2^48 - 1: the top byte isn't zero. No ordinary account ID is that large: it's the NAVEE ID from the
        // NAVEE app's Settings, refused with its own words.
        XCTAssertEqual(refusal("1099511627776"), .naveeID)
        XCTAssertEqual(refusal("281474976710655"), .naveeID)
        // The rule itself still covers them (the top byte is the number's).
        XCTAssertEqual(AccountNumberKey.key(number: 1 << 40), "010000000000")
        XCTAssertEqual(AccountNumberKey.key(number: AccountNumberKey.maxNumber), "FFFFFFFFFFFF")
        // 2^48 and anything longer: too long, never wrapped or cut.
        XCTAssertEqual(refusal("281474976710656"), .tooLong)
        XCTAssertEqual(refusal("18446744073709551615"), .tooLong, "UInt64's largest")
        XCTAssertEqual(refusal("18446744073709551616"), .tooLong, "past UInt64: no overflow trap")
        XCTAssertEqual(refusal(String(repeating: "9", count: 400)), .tooLong)
    }

    func testBigEndianBytes() {
        // 0x0102030405 = 4328719365: five low bytes in order, top byte zero -> marker.
        XCTAssertEqual(key("4328719365"), "880102030405")
        // 0x7F0102030405: the top byte is the number's.
        XCTAssertEqual(AccountNumberKey.key(number: 0x7F01_0203_0405), "7F0102030405")
        XCTAssertEqual(AccountNumberKey.key(number: 0x00AB_CDEF_0123), "88ABCDEF0123")
    }

    func testTheMarker() {
        XCTAssertEqual(NewOwnerKey.MARKER, 0x88)
        // Every number below 2^40 starts 88 and keeps its five bytes below.
        var rng = SplitMix(seed: 20261203)
        for _ in 0..<2000 {
            let n = 1 + rng.next() % ((1 << 40) - 1)
            let k = AccountNumberKey.key(number: n)
            XCTAssertTrue(k.hasPrefix("88"))
            XCTAssertEqual(UInt64(k.dropFirst(2), radix: 16), n)
        }
        // At and above 2^40 the key is the number's own twelve digits.
        for _ in 0..<2000 {
            let n = (1 << 40) + rng.next() % (AccountNumberKey.maxNumber - (1 << 40) + 1)
            XCTAssertEqual(UInt64(AccountNumberKey.key(number: n), radix: 16), n)
        }
        // NAVEE's rule, as written: a number whose top byte is already 0x88 makes the same key as the one below 2^40.
        XCTAssertEqual(AccountNumberKey.key(number: 0x8800_0000_0001), key("1"))
    }

    // MARK: what is read

    func testSpacesAndLeadingZeros() {
        XCTAssertEqual(key("12345678"), "880000BC614E")
        XCTAssertEqual(key("  12345678\n"), "880000BC614E", "outer whitespace trimmed")
        XCTAssertEqual(key("12 345 678"), "880000BC614E", "spaces between digit groups")
        XCTAssertEqual(key("1234  5678"), "880000BC614E")
        XCTAssertEqual(key("\u{00A0}12345678\u{2009}"), "880000BC614E", "outer Unicode spaces from a paste")
        XCTAssertEqual(key("00012345678"), "880000BC614E", "leading zeros: the value counts")
        XCTAssertEqual(key("000000000000000000000000000000001"), "880000000001")
        XCTAssertEqual(refusal("0000"), .zero)
        XCTAssertEqual(refusal("0 0"), .zero)
    }

    func testRefusals() {
        XCTAssertEqual(refusal(""), .empty)
        XCTAssertEqual(refusal("   "), .empty)
        XCTAssertEqual(refusal("\n\t "), .empty)
        for text in ["+5", "-5", "5.0", "5,000", "1_000", "12\t34", "12\u{00A0}34", "0x10", "1e6", "12a", "١٢٣", "۱۲۳",
                     "１２３", "१२३", "12١", "1/2", "\"123\""] {
            XCTAssertEqual(refusal(text), .notANumber, text)
        }
        // A bad character after a too-long run is still "not a number": the text isn't a number at all.
        XCTAssertEqual(refusal(String(repeating: "9", count: 20) + "x"), .notANumber)
    }

    // The NAVEE app's Settings show a 13-digit "NAVEE ID" with a Copy button; it isn't the account's user ID (usually 8
    // digits). Synthetic numbers.
    func testANaveeIDIsRefusedWithItsOwnWords() {
        for text in ["1234567890123", "9876543210987", "1 234 567 890 123", " 5000000000000\n", "0001234567890123"] {
            XCTAssertEqual(refusal(text), .naveeID, text)
        }
        XCTAssertEqual(refusal("12345678901234567"), .tooLong, "2^48 and over stays too long")
        XCTAssertEqual(refusal("1099511627775"), .naveeID, "every 13-digit number, below 2^40 too (#823 r1 F01)")
        XCTAssertEqual(refusal("1000000000000"), .naveeID, "10^12, the smallest")
        XCTAssertEqual(key("999999999999"), AccountNumberKey.key(number: 999_999_999_999), "12 digits still make a key")
        XCTAssertEqual(AccountNumberKey.key(number: (1 << 40) - 1), "88FFFFFFFFFF", "the rule itself is unchanged")
        XCTAssertEqual(key("12345678"), "880000BC614E", "an 8-digit user ID")
        XCTAssertEqual(AccountNumberKey.Refusal.naveeID.textKey, "ios_setup_account_navee_id")
    }

    func testRefusalsAreCatalogText() {
        for r in AccountNumberKey.Refusal.allCases {
            XCTAssertTrue(TextCatalog.has(r.textKey), r.textKey)
            XCTAssertFalse(TextCatalog.string(r.textKey).isEmpty)
        }
    }

    // MARK: the key Volt saves

    func testRoundTripThroughTheKeyParsers() throws {
        var rng = SplitMix(seed: 48)
        var numbers: [UInt64] = [1, 255, 256, 12345678, 99999999, 999_999_999_999]
        for _ in 0..<500 { numbers.append(1 + rng.next() % 999_999_999_999) }
        for n in numbers {
            let k = try XCTUnwrap(AccountNumberKey.key(String(n)).key)
            XCTAssertEqual(OwnerKeyText.normalize(k), k, "the twelve-digit form Volt stores")
            let parsed = try OwnerIdentityParser.parse(k)
            XCTAssertEqual(parsed.identity, k)
            XCTAssertEqual(parsed.role, 0, "an account's key is an owner's")
            XCTAssertEqual(SetupFlow.identity(k).key, k, "the identity step takes it as typed")
            XCTAssertEqual(KeyRoute.ofIdentityInput(k), KeyRoute.TYPED)
        }
    }

    func testDescriptionsNeverShowTheKey() {
        let result = AccountNumberKey.key("12345678")
        for text in ["\(result)", String(describing: result), String(reflecting: result)] {
            XCTAssertFalse(text.contains("BC614E"), text)
            XCTAssertFalse(text.contains("12345678"), text)
        }
        XCTAssertEqual("\(AccountNumberKey.key("0"))", "refused zero")
    }

    func testGuideLinkIsOneLowerCaseGitHubDocsURL() {
        XCTAssertEqual(AccountNumberKey.guideURL, "https://github.com/jjricks/volt/blob/main/docs/iphone-account-number.md")
    }

    // MARK: the route word

    func testRouteWord() {
        XCTAssertEqual(KeyRoute.ACCOUNT_ID, "account_id")
        XCTAssertEqual(KeyRoute.known(KeyRoute.ACCOUNT_ID), KeyRoute.ACCOUNT_ID)
        XCTAssertEqual(KeyRoute.kept(KeyRoute.ACCOUNT_ID), KeyRoute.ACCOUNT_ID, "KeyRoute.SHAPE, so Android keeps it too")
        XCTAssertEqual(KeyRoute.saved(KeyRoute.ACCOUNT_ID), KeyRoute.ACCOUNT_ID)
        XCTAssertEqual(KeyRoute.reported(KeyRoute.ACCOUNT_ID, nil), KeyRoute.ACCOUNT_ID)
        XCTAssertEqual(KeyRoute.madeKey(KeyRoute.ACCOUNT_ID, nil, true), KeyRoute.MADE_NONE, "not a made key")
    }

    /// An iPhone backup carries the word as Android's profile field, and a backup (Android's or the iPhone's) with it
    /// restores, keeping it for the next backup.
    func testRouteWordThroughABackupBothWays() throws {
        let suite = "volt-account-id-" + UUID().uuidString
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { UserDefaults().removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: scratch) }
        func phone(_ name: String) throws -> (AppBackupStorage, UserDefaults) {
            let defaults = UserDefaults(suiteName: suite + name)!
            let store = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults))
            let storage = try AppBackupStorage(root: scratch.appendingPathComponent(name), defaults: defaults, scooters: store,
                                               secrets: InMemorySecretBackend(), versionCode: 36, history: FixtureHistoryDatabase(),
                                               layouts: FixtureLayoutReader())
            return (storage, defaults)
        }
        defer { for n in ["a", "b", "c"] { UserDefaults().removePersistentDomain(forName: suite + n) } }
        func items(_ s: AppBackupStorage) throws -> [[String: Any]] {
            try JSONSerialization.jsonObject(with: Data(try s.profileItems().utf8)) as! [[String: Any]]
        }

        // The iPhone saves a scooter set up from an account number.
        let (a, aDefaults) = try phone("a")
        let id = UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!
        let k = try XCTUnwrap(AccountNumberKey.key("12345678").key)
        try a.keys.save(k, for: id)
        a.scooters.put(SavedScooter(id: id, name: "Synthetic UT5", hardwareAddress: "02:00:00:00:00:A0", serial: "SERIAL-A"))
        AppBackupStorage.keyRouteSaved(defaults: aDefaults, id, route: KeyRoute.ACCOUNT_ID)
        let written = try items(a)
        XCTAssertEqual(written[0]["key_route"] as? String, "account_id")
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: aDefaults, id), KeyRoute.ACCOUNT_ID)
        XCTAssertEqual(written[0]["identity"] as? String, k)
        // Android's checks of a backup's profile: the word has KeyRoute.SHAPE (BackupProfiles.validModelEvidence).
        let element = try a.profileItems()
        let parsed = try BackupJson.elements(element, BackupProfiles.MAX_DEPTH).map { try BackupJson.parse($0, BackupProfiles.MAX_DEPTH) }
        guard case let .object(o)? = parsed.first else { return XCTFail("one profile") }
        XCTAssertTrue(BackupProfiles.validModelEvidence(o))

        // Restored on another iPhone, the word stays for its next backup.
        let (b, _) = try phone("b")
        var prefs = try b.preferences()
        var profiles = prefs["profiles"] ?? OrderedMap()
        profiles.put("items", .string(element))
        prefs.put("profiles", profiles)
        try b.setPreferences(prefs)
        XCTAssertEqual(b.keys.keyText(for: id), k)
        XCTAssertEqual(try items(b)[0]["key_route"] as? String, "account_id")

        // An Android backup's profile with the word (as ScooterProfiles.save writes it) restores and keeps it.
        let (c, cDefaults) = try phone("c")
        var androidPrefs = try c.preferences()
        var androidProfiles = androidPrefs["profiles"] ?? OrderedMap()
        androidProfiles.put("items", .string("[{\"id\":\"\(id.uuidString)\",\"name\":\"Synthetic UT5\",\"identity\":\"\(k)\",\"role\":0,"
            + "\"mac\":\"02:00:00:00:00:A0\",\"serial\":\"SERIAL-A\",\"lastConnected\":0,\"key_route\":\"account_id\"}]"))
        androidPrefs.put("profiles", androidProfiles)
        try c.setPreferences(androidPrefs)
        XCTAssertEqual(try items(c)[0]["key_route"] as? String, "account_id")

        // Saving another known word replaces it; "unknown" removes it (KeyRoute.saved).
        AppBackupStorage.keyRouteSaved(defaults: cDefaults, id, route: KeyRoute.TYPED)
        XCTAssertEqual(try items(c)[0]["key_route"] as? String, "typed")
        AppBackupStorage.keyRouteSaved(defaults: cDefaults, id, route: KeyRoute.UNKNOWN)
        XCTAssertNil(try items(c)[0]["key_route"])
        XCTAssertEqual(try items(c)[0]["serial"] as? String, "SERIAL-A", "the profile's other fields stay")
    }
}

extension AccountNumberKeyTests {
    /// #773 r2: an account key's offer record, NewOwnerKey's rule in its own store: released when never offered or
    /// refused, kept while tied to the scooter it went to.
    func testAccountKeyOfferRecords() throws {
        let suite = "volt-account-offers-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let records = AccountKeyOffers.Records(defaults)
        let id = "A0000000-0000-4000-8000-00000000000A", key = NewOwnerKey.key(id), a = "02:00:00:00:00:01"
        XCTAssertTrue(AccountKeyOffers.releasable(records.get(key)), "no record")
        XCTAssertTrue(NewOwnerKey.recordNew(records, profileId: id))
        XCTAssertEqual(records.get(key), NewOwnerKey.MADE)
        XCTAssertTrue(AccountKeyOffers.releasable(records.get(key)), "never offered")
        XCTAssertEqual(NewOwnerKey.offerTo(records, profileId: id, savedMac: nil, address: a), .SEND)
        XCTAssertEqual(records.get(key), a)
        XCTAssertFalse(AccountKeyOffers.releasable(records.get(key)), "tied: that scooter may hold it")
        XCTAssertEqual(NewOwnerKey.offerTo(records, profileId: id, savedMac: nil, address: "02:00:00:00:00:02"), .ELSEWHERE)
        XCTAssertTrue(NewOwnerKey.refusedBy(records, profileId: id, address: a))
        XCTAssertEqual(records.get(key), NewOwnerKey.OFFERED)
        XCTAssertTrue(AccountKeyOffers.releasable(records.get(key)), "refused by the scooter it went to")
        // Its own prefix: never a made key's record. Since #989 F01 it is app_settings' setup_key_offer<id> (Scooters &
        // setup keys, so backups carry it); the older device-only dictionary stays unregistered.
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertEqual(defaults.string(forKey: AccountKeyOffers.key(id)), NewOwnerKey.OFFERED)
        XCTAssertEqual(PrefsRegistry.rule(UserDefaultsPrefStorage.appNamespace, AccountKeyOffers.key(id))?.category, .scooters)
        XCTAssertNil(PrefsRegistry.rule(UserDefaultsPrefStorage.appNamespace, AccountKeyOffers.STORE))
        XCTAssertTrue(try records.write(key, nil))
        XCTAssertNil(records.get(key))
    }
}

extension AccountNumberKeyTests {
    /// #773 r3 (6): a pending account key's route word is saved only when that very key is promoted; the entry holds a
    /// fingerprint, never the key.
    func testPendingRouteWaitsForPromotion() {
        let suite = "volt-pending-route-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let id = UUID(), key = AccountNumberKey.key("12345678").key!
        AccountKeyOffers.pendingRoute(defaults: defaults, id, key: key, route: KeyRoute.ACCOUNT_ID)
        XCTAssertNil(AppBackupStorage.keyRoute(defaults: defaults, id))
        XCTAssertFalse("\(defaults.dictionaryRepresentation())".contains(key), "no key text stored")
        AccountKeyOffers.promoted(defaults: defaults, id, key: "860012345678")
        XCTAssertNil(AppBackupStorage.keyRoute(defaults: defaults, id), "another key was promoted")
        AccountKeyOffers.pendingRoute(defaults: defaults, id, key: key, route: KeyRoute.ACCOUNT_ID)
        AccountKeyOffers.promoted(defaults: defaults, id, key: key)
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: defaults, id), KeyRoute.ACCOUNT_ID)
        XCTAssertNil((defaults.dictionary(forKey: AccountKeyOffers.PENDING_ROUTES) as? [String: String])?[id.uuidString])
    }
}

/// A small seeded generator for synthetic numbers (SplitMix64).
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
