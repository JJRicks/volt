// #745 review F02: a scooter added from an Android backup keeps Android's lower-case profile ID in the file; the restore
// brings every per-scooter key, ride and charge to the iPhone's spelling (SavedScooter.id.uuidString), so Widgets Home's
// dashboard, Clean Home's quick actions and readings, the odometer carry and the off-hold all find theirs. Proven on
// tests/fixtures/legacy/full-v1.voltbackup (Volt 1.3.1's own file, profile 8c1f3a52-…, lower case).
import XCTest
@testable import VoltKit

final class RestoredProfileIdTests: XCTestCase {
    var scratch: URL!
    var suite = ""

    override func setUpWithError() throws {
        try skipWithoutBackupCrypto()
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-profile-ids-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        suite = "volt-profile-ids-" + UUID().uuidString
    }

    override func tearDownWithError() throws {
        if !suite.isEmpty { UserDefaults().removePersistentDomain(forName: suite) }
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    private func fixture() throws -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/legacy/full-v1.voltbackup")
    }

    func testAnAddedAndroidScooterKeepsItsSettingsAndRidesUnderTheIPhonesId() throws { try restore(replace: false) }

    func testAFullReplaceRestoreDoesTheSame() throws { try restore(replace: true) }

    private func restore(replace: Bool) throws {
        #if !canImport(SQLite3)
        throw XCTSkip("the fixture's history is a real SQLite database (Apple only)")
        #else
        let defaults = UserDefaults(suiteName: suite)!
        let store = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults))
        let storage = try AppBackupStorage(root: scratch.appendingPathComponent("phone"), defaults: defaults, scooters: store,
                                           secrets: InMemorySecretBackend(), versionCode: 36, history: SQLiteHistoryDatabase(),
                                           layouts: FixtureLayoutReader())
        let android = "8c1f3a52-0d7e-4b8e-9a41-5b2f6c7d8e90"
        let prepared = try AppBackup.stage(storage, file: try fixture(), password: "synthetic fixture password")
        var chosen = OrderedMap<String>()
        for d in try AppBackup.destinations(storage, prepared, BackupArchive.CATEGORIES) { chosen.put(d.source, d.suggested ?? BackupArchive.SKIP) }
        try AppBackup.apply(storage, try AppBackup.plan(storage, prepared, BackupArchive.CATEGORIES, replace: replace, chosen: chosen))

        let added = try XCTUnwrap(store.scooters.first { $0.id.uuidString.lowercased() == android })
        let id = added.id.uuidString
        XCTAssertNotEqual(id, android, "the iPhone spells it in upper case")
        // Widgets Home reads dashboard_v1_<id.uuidString>: the restored layout is there and reads.
        let dashboard = try XCTUnwrap(defaults.string(forKey: "dashboard_v1_" + id), "the restored dashboard under the iPhone's id")
        XCTAssertNotNil(DashboardConfig.parseWidgets(dashboard))
        // No per-scooter key is left under Android's spelling (quick actions, readings, carry, off-hold alike).
        for key in defaults.dictionaryRepresentation().keys {
            guard let rule = PrefsRegistry.rule("app_settings", key), rule.perProfile, let profile = rule.profile(key) else { continue }
            XCTAssertNotEqual(profile, android, key)
            if profile.lowercased() == android { XCTAssertEqual(profile, id, key) }
        }
        // Its rides are journalled under the same id the ride list compares (AppModel.rideFacts: id.uuidString).
        let rides = storage.files.appendingPathComponent("rides")
        let journals = (try? FileManager.default.contentsOfDirectory(at: rides, includingPropertiesForKeys: nil)) ?? []
        var seen = 0
        for journal in journals where journal.pathExtension == "csv" {
            XCTAssertEqual(try BackupArchive.current(journal, false), id, journal.lastPathComponent)
            seen += 1
        }
        XCTAssertGreaterThan(seen, 0, "the fixture's ride came back")
        #endif
    }
}
