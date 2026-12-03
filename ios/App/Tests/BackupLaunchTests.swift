// Backups in the app: launch recovery runs before any store opens, the ride recorder is a writer a restore waits for,
// and Forget on an owner scooter takes Android's evidence (a saved backup holding its key, KeyBackups).
import XCTest
import VoltKit
@testable import Volt

final class BackupLaunchTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var folder: URL!

    override func setUpWithError() throws {
        suite = "volt-backup-launch-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The test host launched Volt: VoltApp.init ran backup recovery (AppBackupHost.launch) before it made the model.
    func testRecoveryRanAtLaunchBeforeTheModel() {
        XCTAssertTrue(AppStartup.recovered)
        XCTAssertNotNil(AppBackupHost.storage)
        XCTAssertNil(AppBackupHost.recoveryError)
    }

    /// The ride recorder, registered as a writer: idle, a restore may pause it (and resumes it afterwards).
    func testTheRideRecorderIsAWriter() throws {
        let storage = try XCTUnwrap(AppBackupHost.storage)
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: folder)
        AppBackupHost.register(model)
        XCTAssertNil(AppBackupHost.busy(model), "idle: nothing recording, no library opening, no charging schedule work")
        XCTAssertNoThrow(try storage.writers.whilePaused { XCTAssertTrue(storage.writers.paused) })
        XCTAssertFalse(storage.writers.paused)
    }

    /// Forget on an owner scooter follows Android: refused until a saved backup holds its key (no confirmation of the
    /// owner's own counts); once a backup holding Scooters is saved (AppBackup.write records KeyBackups' fingerprint),
    /// Forget goes ahead; a key changed since the backup needs a new one.
    func testForgetTakesASavedBackupAsEvidence() throws {
        let secrets = InMemorySecretBackend(), list = InMemoryScooterListStorage()
        let model = AppModel(storage: list, secrets: secrets, settings: settings, ridesRoot: folder)
        let id = UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!, other = UUID(uuidString: "B0000000-0000-4000-8000-00000000000B")!
        for s in [id, other] {
            model.store.put(SavedScooter(id: s, name: "Test", hardwareAddress: "02:00:00:00:00:0" + String(s.uuidString.prefix(1)), serial: nil))
            try model.keys.save(s == id ? "0A1B2C3D4E5F" : "1A2B3C4D5E6F", for: s)
        }
        XCTAssertFalse(model.backupHoldsKeys(id))
        XCTAssertEqual(model.keysToSaveBeforeForgetting(id).count, 1)
        XCTAssertFalse(model.forget(id))

        let storage = try AppBackupStorage(root: folder.appendingPathComponent("stores"), defaults: settings, scooters: SavedScooterStore(storage: list),
                                           secrets: secrets, versionCode: 1, history: SQLiteHistoryDatabase(), layouts: FixtureLayoutReader())
        try AppBackup.write(storage, to: folder.appendingPathComponent("phone.voltbackup"), password: "a long backup password", categories: ["scooters"])
        XCTAssertTrue(model.backupHoldsKeys(id))
        XCTAssertGreaterThan(model.backupHeldAt(id), 0)

        // The other scooter's key changed after the backup: its record no longer matches.
        try model.keys.save("3A4B5C6D7E8F", for: other)
        XCTAssertFalse(model.backupHoldsKeys(other))

        XCTAssertTrue(model.forget(id))
        XCTAssertNil(model.store.scooter(id))
        XCTAssertNil(model.keys.keyText(for: id))
    }
}

extension AppModel {
    /// Tests: KeyBackups' record of a saved backup holding this scooter's key (what AppBackup.write records), then Forget.
    func forgetAfterBackup(_ id: UUID) -> Bool {
        AppBackup.recordSaved(settings: settings, keys: keys, id)
        return forget(id)
    }
}
