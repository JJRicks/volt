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
        // Off the main thread, as every backup and restore runs (the pause drains the recorder's queue there).
        let done = expectation(description: "paused and resumed off the main thread")
        final class Outcome: @unchecked Sendable { var error: Error?; var pausedInside = false }
        let outcome = Outcome()
        BackupFlow.queue.async {
            do { try storage.writers.whilePaused { outcome.pausedInside = storage.writers.paused } } catch { outcome.error = error }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertNil(outcome.error)
        XCTAssertTrue(outcome.pausedInside)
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

    /// The app's host takes Android's version code (AppBackup.ANDROID_VERSION_CODE), not the iPhone's build number: a
    /// backup carrying Android's current version code stages through AppBackupHost.makeStorage's path, and the iPhone's own
    /// backups carry it; one from a newer Android is refused with Android's words.
    func testTheHostReadsAndWritesAndroidsVersionCode() throws {
        let secrets = InMemorySecretBackend()
        let host = try AppBackupHost.makeStorage(root: folder.appendingPathComponent("host"), defaults: settings, secrets: secrets)
        XCTAssertEqual(host.versionCode, 67)
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        try host.keys.save("0C0C0C0C0C0C", for: c)
        host.scooters.put(SavedScooter(id: c, name: "Phone UT5", hardwareAddress: "02:00:00:00:00:C0"))
        let current = folder.appendingPathComponent("current.voltbackup"), newer = folder.appendingPathComponent("newer.voltbackup")
        try AppBackup.write(host, to: current, password: "a long backup password", categories: BackupArchive.CATEGORIES)
        let android = try AppBackupStorage(root: folder.appendingPathComponent("android"), defaults: settings, scooters: SavedScooterStore(storage: InMemoryScooterListStorage()),
                                           secrets: secrets, versionCode: 68, history: SQLiteHistoryDatabase(), layouts: FixtureLayoutReader())
        try AppBackup.write(android, to: newer, password: "a long backup password", categories: BackupArchive.CATEGORIES)
        let reader = try AppBackupHost.makeStorage(root: folder.appendingPathComponent("reader"), defaults: UserDefaults(suiteName: suite + "-reader")!, secrets: InMemorySecretBackend())
        defer { UserDefaults().removePersistentDomain(forName: suite + "-reader") }
        let staged = try AppBackup.stage(reader, file: current, password: "a long backup password")
        XCTAssertEqual(staged.appVersionCode, 67, "the iPhone's backup says it comes from Android's version 67")
        try BackupArchive.discard(reader, staged)
        XCTAssertThrowsError(try AppBackup.stage(reader, file: newer, password: "a long backup password")) {
            XCTAssertEqual(($0 as? BackupError)?.message, TextCatalog.string("backup_engine_backup_needs_newer_app"))
        }
    }

    /// One scooter list: a scooter added through the model after launch is in a backup written through the host, with
    /// its key and its KeyBackups record, and survives an Add restore of a different scooter; the model's later writes
    /// never put its old copy of the list back.
    func testAScooterAddedAfterLaunchIsBackedUpAndSurvivesARestore() throws {
        let secrets = InMemorySecretBackend()
        let host = try AppBackupHost.makeStorage(root: folder.appendingPathComponent("host"), defaults: settings, secrets: secrets)
        let model = AppModel(storage: UserDefaultsScooterListStorage(defaults: settings), secrets: secrets, settings: settings, ridesRoot: folder)
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        model.store.put(SavedScooter(id: c, name: "Added later", hardwareAddress: "02:00:00:00:00:C0"))
        try model.keys.save("0C0C0C0C0C0C", for: c)
        let file = folder.appendingPathComponent("phone.voltbackup")
        try AppBackup.write(host, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES)
        XCTAssertTrue(model.backupHoldsKeys(c), "KeyBackups recorded the scooter added after launch")
        // Restore, as Add, a backup holding a different scooter (made on another phone).
        let otherDefaults = UserDefaults(suiteName: suite + "-other")!
        defer { UserDefaults().removePersistentDomain(forName: suite + "-other") }
        let other = try AppBackupHost.makeStorage(root: folder.appendingPathComponent("other"), defaults: otherDefaults, secrets: InMemorySecretBackend())
        let d = UUID(uuidString: "D0000000-0000-4000-8000-00000000000D")!
        try other.keys.save("0D0D0D0D0D0D", for: d)
        other.scooters.put(SavedScooter(id: d, name: "Friend's", hardwareAddress: "02:00:00:00:00:D0"))
        let theirs = folder.appendingPathComponent("theirs.voltbackup")
        try AppBackup.write(other, to: theirs, password: "a long backup password", categories: ["scooters"])
        let staged = try AppBackup.stage(host, file: theirs, password: "a long backup password")
        var chosen = OrderedMap<String>()
        for dest in try AppBackup.destinations(host, staged, ["scooters"]) { chosen.put(dest.source, dest.suggested ?? BackupArchive.SKIP) }
        try AppBackup.apply(host, try AppBackup.plan(host, staged, ["scooters"], replace: false, chosen: chosen))
        // The model writes again (a connection learning a serial): onto the list as stored, so both scooters stay.
        model.store.record(c, serial: "SERIAL-C")
        let list = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: settings)).scooters
        XCTAssertEqual(Set(list.map(\.id)), [c, d])
        XCTAssertEqual(list.first { $0.id == c }?.serial, "SERIAL-C")
        XCTAssertEqual(model.keys.keyText(for: c), "0C0C0C0C0C0C")
    }
}

extension AppModel {
    /// Tests: KeyBackups' record of a saved backup holding this scooter's key (what AppBackup.write records), then Forget.
    func forgetAfterBackup(_ id: UUID) -> Bool {
        AppBackup.recordSaved(settings: settings, keys: keys, id)
        return forget(id)
    }
}
