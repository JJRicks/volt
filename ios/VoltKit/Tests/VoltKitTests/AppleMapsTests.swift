// The iPhone's online map settings (AppleMaps, AppleMapSettings): its own switch and consent, registered as iPhone-only
// keys, backed up and restored by iPhone backups; Android's map keys never written and carried through untouched.
import XCTest
@testable import VoltKit

final class AppleMapsTests: XCTestCase {
    let androidKeys = ["map_basemap_enabled", "map_basemap_explained", "map_tile_url", "map_tile_attribution", "map_tile_attribution_url"]

    func testOnlyWithTheSwitchAndTheConsent() {
        XCTAssertFalse(AppleMaps.rideMapsOn(enabled: true, explained: false))
        XCTAssertFalse(AppleMaps.rideMapsOn(enabled: false, explained: true))
        XCTAssertTrue(AppleMaps.rideMapsOn(enabled: true, explained: true))
        XCTAssertFalse(AppleMaps.cardOn(card: true, explained: false))
        XCTAssertTrue(AppleMaps.cardOn(card: true, explained: true))
        XCTAssertEqual(AppleMaps.turnOn(explained: false), .ask)
        XCTAssertEqual(AppleMaps.turnOn(explained: true), .on)
        XCTAssertEqual(AppleMaps.choice(rideMapsOn: false), 0)
        XCTAssertEqual(AppleMaps.choice(rideMapsOn: true), 1)
    }

    func testTheIPhoneKeysAreRegisteredApartFromAndroids() {
        for key in [AppleMaps.enabledKey, AppleMaps.explainedKey] {
            let rule = PrefsRegistry.rule("app_settings", key)
            XCTAssertEqual(rule?.category, .preferences, key)
            XCTAssertEqual(rule?.type, .boolean, key)
            XCTAssertFalse(rule?.secret ?? true, key)
            XCTAssertFalse(PrefsRegistry.rules.contains { $0.key == key }, "\(key) stays out of the list that must equal Java's")
        }
        XCTAssertEqual(PrefsRegistry.iPhoneRules.count, 2)
        XCTAssertEqual(PrefsRegistry.rule("app_settings", "map_basemap_enabled")?.category, .preferences)
        XCTAssertNil(PrefsRegistry.rule("app_settings", "ios_map_apple_other"))
    }

    func testTurningOnAsksFirstAndWritesOnlyTheIPhonesKeys() {
        let storage = MemoryPrefStorage(), maps = AppleMapSettings(storage)
        XCTAssertFalse(maps.rideMapsOn)
        XCTAssertEqual(maps.setRideMaps(true), .ask)
        XCTAssertFalse(maps.rideMapsOn, "nothing until approved")
        XCTAssertNil(storage.value("app_settings", AppleMaps.enabledKey, as: .boolean))
        maps.approveRideMaps()
        XCTAssertTrue(maps.rideMapsOn)
        XCTAssertNil(maps.setRideMaps(false))
        XCTAssertFalse(maps.rideMapsOn)
        XCTAssertTrue(maps.explained, "turning off keeps the consent")
        XCTAssertEqual(maps.setRideMaps(true), .on)
        XCTAssertTrue(maps.rideMapsOn)
        XCTAssertNil(maps.style)
        XCTAssertTrue(maps.dark(darkTheme: true))
        maps.setDark(false)
        XCTAssertEqual(maps.style, "light")
        XCTAssertFalse(maps.dark(darkTheme: true))
        XCTAssertEqual(Set(storage.keys(in: "app_settings")), [AppleMaps.enabledKey, AppleMaps.explainedKey, MapStyle.KEY])
        for key in androidKeys { XCTAssertNil(storage.value("app_settings", key, as: .boolean), key); XCTAssertNil(storage.value("app_settings", key, as: .string), key) }
    }

    func testAndroidsOnSwitchDoesNotTurnTheIPhoneMapOn() {
        let storage = MemoryPrefStorage()
        _ = storage.set(.boolean(true), "app_settings", "map_basemap_enabled")
        _ = storage.set(.boolean(true), "app_settings", "map_basemap_explained")
        let maps = AppleMapSettings(storage)
        XCTAssertFalse(maps.rideMapsOn)
        XCTAssertEqual(maps.setRideMaps(true), .ask, "Android's consent named another provider")
        _ = storage.set(.boolean(true), "app_settings", AppleMaps.cardKey)
        XCTAssertFalse(maps.cardOn, "the shared card switch waits for Apple's consent too")
    }
}

// MARK: - backups

extension AppBackupStoresTests {
    /// The map settings both phones may hold: the iPhone's own, Android's (as an Android backup brought them) and the
    /// shared ones.
    func setMaps(_ p: Phone, iPhone: Bool) {
        let s = UserDefaultsPrefStorage(p.defaults)
        _ = s.set(.boolean(true), "app_settings", "map_basemap_enabled")
        _ = s.set(.boolean(true), "app_settings", "map_basemap_explained")
        _ = s.set(.string("https://tiles.example.invalid/{z}/{x}/{y}.png"), "app_settings", "map_tile_url")
        _ = s.set(.string("dark"), "app_settings", MapStyle.KEY)
        if iPhone {
            _ = s.set(.boolean(true), "app_settings", AppleMaps.enabledKey)
            _ = s.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        }
    }

    func testIPhoneBackupsKeepTheIPhonesMapKeys() throws {
        let p = try phone("maps-source")
        setMaps(p, iPhone: true)
        let written = try p.storage.preferences()
        let settings = BackupArchive.subset(written, "preferences")["app_settings"]
        XCTAssertEqual(settings?[AppleMaps.enabledKey], .boolean(true))
        XCTAssertEqual(settings?[AppleMaps.explainedKey], .boolean(true))
        XCTAssertEqual(settings?["map_basemap_enabled"], .boolean(true))
        let q = try phone("maps-copy")
        try q.storage.setPreferences(written)
        let maps = AppleMapSettings(UserDefaultsPrefStorage(q.defaults))
        XCTAssertTrue(maps.rideMapsOn)
        XCTAssertEqual(maps.style, "dark")
        let copy = try q.storage.preferences()
        XCTAssertEqual(BackupArchive.subset(copy, "preferences"), BackupArchive.subset(written, "preferences"))
    }

    func testAnAndroidBackupLeavesTheIPhoneMapOffAndAndroidsKeysAsTheyCame() throws {
        let android = try phone("maps-android")
        setMaps(android, iPhone: false)
        let backup = try android.storage.preferences()
        XCTAssertNil(backup["app_settings"]?[AppleMaps.enabledKey])
        let q = try phone("maps-iphone")
        setMaps(q, iPhone: true)
        XCTAssertTrue(AppleMapSettings(UserDefaultsPrefStorage(q.defaults)).rideMapsOn)
        try q.storage.setPreferences(backup)
        let maps = AppleMapSettings(UserDefaultsPrefStorage(q.defaults))
        XCTAssertFalse(maps.rideMapsOn, "Android's consent was for another provider")
        XCTAssertFalse(maps.explained)
        let live = try q.storage.preferences()["app_settings"]
        for key in ["map_basemap_enabled", "map_basemap_explained", "map_tile_url", MapStyle.KEY] {
            XCTAssertEqual(live?[key], backup["app_settings"]?[key], key)
        }
        // And back: the iPhone's next backup gives Android its own keys as they came.
        let again = try q.storage.preferences()["app_settings"]
        XCTAssertEqual(again?["map_basemap_enabled"], .boolean(true))
        XCTAssertEqual(again?["map_tile_url"], .string("https://tiles.example.invalid/{z}/{x}/{y}.png"))
    }

    func testAnAndroidRestoreThroughThePlanTurnsTheIPhoneMapOff() throws {
        let p = try phone("maps-plan")
        setMaps(p, iPhone: true)
        let prepared = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
        let maps = AppleMapSettings(UserDefaultsPrefStorage(p.defaults))
        XCTAssertFalse(maps.rideMapsOn)
        XCTAssertNil(UserDefaultsPrefStorage(p.defaults).value("app_settings", AppleMaps.enabledKey, as: .boolean))
    }
}
