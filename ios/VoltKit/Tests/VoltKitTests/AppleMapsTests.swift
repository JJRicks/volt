// The iPhone's online map settings (AppleMaps, AppleMapSettings): its own switch and consent, registered as iPhone-only
// keys, backed up and restored by iPhone backups; Android's map keys never written and carried through untouched.
import XCTest
@testable import VoltKit

final class AppleMapsTests: XCTestCase {
    let androidKeys = ["map_basemap_enabled", "map_basemap_explained", "map_tile_url", "map_tile_attribution", "map_tile_attribution_url",
                       "just_back_basemap"]

    func testOnlyWithTheSwitchAndTheConsent() {
        XCTAssertFalse(AppleMaps.rideMapsOn(enabled: true, explained: false))
        XCTAssertFalse(AppleMaps.rideMapsOn(enabled: false, explained: true))
        XCTAssertTrue(AppleMaps.rideMapsOn(enabled: true, explained: true))
        XCTAssertEqual(AppleMaps.turnOn(explained: false), .ask)
        XCTAssertEqual(AppleMaps.turnOn(explained: true), .on)
        XCTAssertEqual(AppleMaps.choice(rideMapsOn: false), 0)
        XCTAssertEqual(AppleMaps.choice(rideMapsOn: true), 1)
    }

    func testTheIPhoneKeysAreRegisteredApartFromAndroids() {
        for key in [AppleMaps.enabledKey, AppleMaps.cardKey, AppleMaps.explainedKey] {
            let rule = PrefsRegistry.rule("app_settings", key)
            XCTAssertEqual(rule?.category, .preferences, key)
            XCTAssertEqual(rule?.type, .boolean, key)
            XCTAssertFalse(rule?.secret ?? true, key)
            XCTAssertFalse(PrefsRegistry.rules.contains { $0.key == key }, "\(key) stays out of the list that must equal Java's")
        }
        XCTAssertEqual(PrefsRegistry.iPhoneRules.count, 3)
        XCTAssertEqual(AppleMaps.cardKey, "ios_map_apple_card")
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
        _ = storage.set(.boolean(true), "app_settings", "just_back_basemap")
        XCTAssertFalse(maps.card, "Android's card switch is Android's")
        _ = storage.set(.boolean(true), "app_settings", AppleMaps.cardKey)
        XCTAssertFalse(maps.cardOn, "the card's switch waits for Apple's consent too")
    }

    func testTheCardsSwitchAsksFirstAndNeverWritesAndroidsKey() {
        let storage = MemoryPrefStorage(), maps = AppleMapSettings(storage)
        XCTAssertEqual(maps.setCard(true), .ask)
        XCTAssertFalse(maps.cardOn)
        XCTAssertNil(storage.value("app_settings", AppleMaps.cardKey, as: .boolean))
        maps.approveCard()
        XCTAssertTrue(maps.cardOn)
        XCTAssertFalse(maps.rideMapsOn, "the card's approval turns on the card only")
        XCTAssertNil(maps.setCard(false))
        XCTAssertFalse(maps.cardOn)
        XCTAssertEqual(maps.setCard(true), .on)
        XCTAssertEqual(maps.setRideMaps(true), .on, "one consent for both maps, as Android's")
        XCTAssertEqual(Set(storage.keys(in: "app_settings")), [AppleMaps.enabledKey, AppleMaps.cardKey, AppleMaps.explainedKey])
        for key in androidKeys { XCTAssertNil(storage.value("app_settings", key, as: .boolean), key) }
        XCTAssertEqual(AppleMaps.summary(rideMaps: false, card: maps.cardOn, provider: "Apple Maps", off: "Off", home: "Last ride"), "Apple Maps · Last ride")
    }

    func testDiagnosticsNameTheIPhonesKeysOnlyWhenSet() {
        let android = DiagnosticsSettings.section(["map_basemap_enabled": true], profileId: nil)
        guard case let .map(app)? = android["app"] else { return XCTFail("no app section") }
        XCTAssertNil(app[AppleMaps.enabledKey], "a phone that never changed them: Android's file")
        let iphone = DiagnosticsSettings.section([AppleMaps.enabledKey: true, AppleMaps.cardKey: false, AppleMaps.explainedKey: true], profileId: nil)
        guard case let .map(mine)? = iphone["app"] else { return XCTFail("no app section") }
        XCTAssertEqual(mine[AppleMaps.enabledKey], .bool(true))
        XCTAssertEqual(mine[AppleMaps.cardKey], .bool(false))
        XCTAssertEqual(mine[AppleMaps.explainedKey], .bool(true))
        XCTAssertEqual(mine["just_back_basemap"], .null)
        XCTAssertEqual(Array(mine.keys.suffix(3)), DiagnosticsSettings.IPHONE_KEYS, "after Android's")
    }

    /// RouteThumb's area is JustBackBasemap.box of the outline's own fixes (Android's readThumb(file, area)).
    func testTheOutlinesAreaIsItsFixesBox() {
        var csv = "", lats: [Double] = [], lons: [Double] = []
        for i in 0..<200 {
            let lat = -43.5310 + 0.003 * sin(Double(i) / 30), lon = 172.6205 + 0.006 * cos(Double(i) / 30)
            csv += "GPS,\(i),\(i),\(lat),\(lon),4.0\n"
            lats.append(lat); lons.append(lon)
        }
        var area: [Double]?
        let outline = RouteThumb.outline(csv, area: &area)
        XCTAssertEqual(outline, RouteThumb.outline(csv))
        let picked = (0..<64).map { Int(Int64($0) * 199 / 63) }
        XCTAssertEqual(area, JustBackBasemap.box(picked.map { lats[$0] }, picked.map { lons[$0] }))
        var none: [Double]? = [1]
        XCTAssertEqual(RouteThumb.outline("", area: &none), [])
        XCTAssertEqual(none, [1], "left alone without a route, as Android's")
    }

    /// A ride across the 180th meridian keeps its shape, on the side its box takes (synthetic loop over open sea).
    func testARideAcrossTheMeridianKeepsItsShape() {
        func ride(_ centre: Double) -> String {
            var csv = ""
            for i in 0..<200 {
                let lat = -20.0 + 0.004 * sin(Double(i) / 30)
                var lon = centre + 0.008 * cos(Double(i) / 30)
                if lon > 180 { lon -= 360 } else if lon < -180 { lon += 360 }
                csv += "GPS,\(i),\(i),\(lat),\(lon),4.0\n"
            }
            return csv
        }
        var across: [Double]?, away: [Double]?
        let crossing = RouteThumb.outline(ride(180.002), area: &across)
        let plain = RouteThumb.outline(ride(170.002), area: &away)
        XCTAssertEqual(crossing.count, plain.count)
        for i in 0..<plain.count { XCTAssertEqual(crossing[i], plain[i], accuracy: 1e-4, "value \(i)") }
        let box = across!, other = away!
        XCTAssertEqual(box[2] - box[0], other[2] - other[0], accuracy: 1e-9, "the box is as narrow as the ride")
        // The first fix is just east of the meridian (-179.99°), so the box runs on from x 0 to the west, below 0.
        XCTAssertLessThan(box[0], 0, "west past the meridian, on the first fix's side")
        XCTAssertGreaterThan(box[2], 0)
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

    /// #800 r1: the restore review's "Online map: on" follows what the restore turns on for this iPhone. Android's
    /// complete backup has its tiles on: no line, and the iPhone's map stays off.
    func testAnAndroidBackupWithTilesOnSaysNoOnlineMap() throws {
        let p = try phone("maps-line-android")
        let prepared = try staged(p)
        let app = prepared.preferences["app_settings"]
        XCTAssert(app?["map_basemap_enabled"] == .boolean(true) || app?["just_back_basemap"] == .boolean(true), "the golden has Android's tiles on")
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
        XCTAssertFalse(plan.lines.contains(onlineMap), "\(plan.lines)")
        try AppBackup.apply(p.storage, plan)
        XCTAssertFalse(AppleMapSettings(UserDefaultsPrefStorage(p.defaults)).rideMapsOn)
    }

    /// And an iPhone backup with Apple's map on (Android's switches off) says so, with Preferences ticked.
    func testAnIPhoneBackupWithTheMapOnSaysOnlineMapOn() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        for (on, card) in [(false, false), (true, false), (false, true)] {
            let p = try phone("maps-line-\(on)-\(card)")
            let prepared = try staged(p)
            try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
            let s = UserDefaultsPrefStorage(p.defaults)
            _ = s.set(.boolean(false), "app_settings", "map_basemap_enabled")
            _ = s.set(.boolean(false), "app_settings", "just_back_basemap")
            _ = s.set(.boolean(on), "app_settings", AppleMaps.enabledKey)
            _ = s.set(.boolean(card), "app_settings", AppleMaps.cardKey)
            _ = s.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
            let file = scratch.appendingPathComponent("maps-line-\(on)-\(card).voltbackup")
            try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES,
                                now: Date(timeIntervalSince1970: 1_800_000_000))
            let q = try phone("maps-line-copy-\(on)-\(card)")
            let again = try AppBackup.stage(q.storage, file: file, password: "a long backup password")
            let plan = try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(q, again))
            XCTAssertEqual(plan.lines.contains(onlineMap), on || card, "ride map \(on), card \(card): \(plan.lines)")
            let without = try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES.filter { $0 != "preferences" }, replace: false,
                                             chosen: try suggested(q, again))
            XCTAssertFalse(without.lines.contains(onlineMap), "Preferences not ticked: nothing turns on")
        }
    }

    var onlineMap: String { TextCatalog.withLanguage("en") { TextCatalog.string("backup_engine_plan_online_map") } }
}
