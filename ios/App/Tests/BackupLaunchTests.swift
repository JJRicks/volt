// Backups in the app: launch recovery runs before any store opens, the ride recorder is a writer a restore waits for,
// and Forget on an owner scooter takes Android's evidence (a saved backup holding its key, KeyBackups).
import UIKit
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

    /// ScooterService.dataMaintenanceUnavailable's rideAutoExportBusy: while a ride's automatic copy is being written, a
    /// backup or restore waits for it, in Android's words; once the copy is done, nothing holds it.
    func testABackupWaitsForARideCopyBeingWritten() throws {
        let (model, runner, _) = try autoSaveModel()
        // The copy holds on the worker until the test lets it go.
        let writing = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        runner.source = { _ in writing.signal(); release.wait(); return nil }
        var finished = false
        runner.done = { _, _, _ in finished = true }
        runner.queue("00000000-0000-4000-8000-000000000000")
        runner.start()
        XCTAssertEqual(writing.wait(timeout: .now() + 30), .success)
        XCTAssertTrue(runner.busy)
        XCTAssertEqual(AppBackupHost.busy(model), "service_wait_auto_save")
        XCTAssertEqual(TextCatalog.string("service_wait_auto_save"), "Wait for the ride copy to finish saving")
        release.signal()
        let end = Date().addingTimeInterval(30)
        while !finished && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(runner.busy)
        XCTAssertNil(AppBackupHost.busy(model))
    }

    /// A model whose automatic copies run into a temporary folder, with one ride id waiting (a deleted one: nothing to
    /// write, so a pass finishes at once) and the ride library open.
    private func autoSaveModel() throws -> (AppModel, RideAutoExportRunner, () -> Int) {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: folder)
        model.rides.open()
        let end = Date().addingTimeInterval(30)
        while !model.rides.storageReady && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let runner = model.rides.autoExport
        runner.enabled = true
        let picked = folder.appendingPathComponent("picked", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        try runner.keep(picked, turnOn: true)
        final class Count { var n = 0 }
        let reads = Count()
        runner.source = { _ in reads.n += 1; return nil }
        return (model, runner, { reads.n })
    }

    private func spinUntil(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(30)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// ScooterService.startRideAutoExport returns while dataMaintenance: Back up & restore's writer pause holds every
    /// pass until its resume, then the waiting rides go.
    func testTheBackupPauseHoldsRideCopiesUntilItsResume() throws {
        let storage = try XCTUnwrap(AppBackupHost.storage)
        let kept = VoltAppDelegate.model
        defer { if let kept { AppBackupHost.register(kept) } }
        let (model, runner, reads) = try autoSaveModel()
        AppBackupHost.register(model)
        runner.queue("00000000-0000-4000-8000-000000000000")
        final class Outcome: @unchecked Sendable { var startedInside = true; var readsInside = -1; var error: Error? }
        let outcome = Outcome()
        let done = expectation(description: "paused and resumed off the main thread")
        BackupFlow.queue.async {
            do {
                try storage.writers.whilePaused {
                    // Checked inside the pause: once it ends, the resume may run the ride at any moment.
                    DispatchQueue.main.sync { runner.start(); outcome.startedInside = runner.busy; outcome.readsInside = reads() }
                }
            } catch { outcome.error = error }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertNil(outcome.error)
        XCTAssertFalse(outcome.startedInside, "no pass while the writers are paused")
        XCTAssertEqual(outcome.readsInside, 0, "nothing read while paused")
        spinUntil { reads() > 0 && !runner.busy }
        XCTAssertEqual(reads(), 1, "the resume runs the waiting ride")
        XCTAssertEqual(runner.pending, [])
    }

    /// #872 r1: a restore never overlaps a pass, so the pass's check after writing never reads a restore's folder swap as a
    /// deleted ride. A copy being written refuses the restore before any of its work (busy); a pass that slips in after
    /// that check is waited for by the pause (pauseForBackup, waitForPass) before the restore's work runs.
    func testARestoreNeverOverlapsACopy() throws {
        let storage = try XCTUnwrap(AppBackupHost.storage)
        let kept = VoltAppDelegate.model
        defer { if let kept { AppBackupHost.register(kept) } }
        let (model, runner, _) = try autoSaveModel()
        AppBackupHost.register(model)
        final class Log: @unchecked Sendable {
            private let lock = NSLock(); private var list: [String] = []
            func add(_ e: String) { lock.lock(); list.append(e); lock.unlock() }
            var events: [String] { lock.lock(); defer { lock.unlock() }; return list }
        }
        let log = Log()
        // Each copy holds on the worker, its file written, until the test lets it check the ride again.
        let writing = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        runner.source = { _ in writing.signal(); release.wait(); log.add("checked again"); return nil }
        final class Outcome: @unchecked Sendable { var error: Error? }

        // A copy being written: the restore is refused with Android's words, and none of its work runs.
        runner.queue("00000000-0000-4000-8000-000000000000")
        runner.start()
        XCTAssertEqual(writing.wait(timeout: .now() + 30), .success)
        let refused = Outcome()
        let first = expectation(description: "the restore was refused")
        BackupFlow.queue.async {
            do { try storage.writers.whilePaused { log.add("restore") } } catch { refused.error = error }
            first.fulfill()
        }
        wait(for: [first], timeout: 30)
        let error = try XCTUnwrap(refused.error)
        XCTAssertTrue(String(describing: error).contains(TextCatalog.string("service_wait_auto_save")), String(describing: error))
        XCTAssertEqual(log.events, [], "nothing of the restore")
        release.signal()
        spinUntil { !runner.busy && runner.pending.isEmpty }
        XCTAssertEqual(log.events, ["checked again"])

        // A pass that started after the busy check: the pause waits for it, so the restore's work comes after its check.
        runner.queue("00000000-0000-4000-8000-000000000001")
        runner.start()
        XCTAssertEqual(writing.wait(timeout: .now() + 30), .success)
        runner.pauseForBackup()
        let second = expectation(description: "the restore's work ran")
        BackupFlow.queue.async {
            runner.waitForPass()
            log.add("restore")
            second.fulfill()
        }
        XCTAssertEqual(log.events, ["checked again"], "the restore waits while the copy is held")
        release.signal()
        wait(for: [second], timeout: 30)
        XCTAssertEqual(log.events, ["checked again", "checked again", "restore"])
        runner.resumeAfterBackup()
        spinUntil { !runner.busy }
        XCTAssertEqual(runner.pending, [])
    }

    /// Back up & restore stops the model (stopForBackup): the front-of-screen retry goes with the notices' observers and
    /// nothing starts a pass any more.
    func testStoppingForBackupEndsRideCopies() throws {
        let (model, runner, reads) = try autoSaveModel()
        runner.queue("00000000-0000-4000-8000-000000000000")
        settings.set(RideAutoExport.Problem.SAVE.id, forKey: RideAutoExport.problem)
        // Before: Volt coming to the front retries.
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        spinUntil { reads() > 0 && !runner.busy }
        XCTAssertEqual(reads(), 1, "the retry ran")
        runner.queue("00000000-0000-4000-8000-000000000001")
        settings.set(RideAutoExport.Problem.SAVE.id, forKey: RideAutoExport.problem)
        model.stopForBackup()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        runner.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(runner.busy)
        XCTAssertEqual(reads(), 1, "nothing starts once stopped for Back up & restore")
        XCTAssertEqual(runner.pending, ["00000000-0000-4000-8000-000000000001"], "the ride waits for the next model")
    }

    /// #733 F09: the pause waits for the phone recorder too, so a backup right after a ride's stop has its last batch.
    func testThePauseWaitsForThePhoneRecorder() throws {
        let storage = try XCTUnwrap(AppBackupHost.storage)
        let kept = VoltAppDelegate.model
        defer { if let kept { AppBackupHost.register(kept) } }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: folder)
        AppBackupHost.register(model)
        final class Outcome: @unchecked Sendable { var written = false; var writtenInside = false; var error: Error? }
        let outcome = Outcome()
        // The stop's last batch, still on the phone recorder's queue.
        model.phone.queue.async { Thread.sleep(forTimeInterval: 0.3); outcome.written = true }
        let done = expectation(description: "paused off the main thread")
        BackupFlow.queue.async {
            do { try storage.writers.whilePaused { outcome.writtenInside = outcome.written } } catch { outcome.error = error }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertNil(outcome.error)
        XCTAssertTrue(outcome.writtenInside, "written before anything is copied")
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

    /// #724 r2: VoltApp.init makes the session, its model and VoltAppDelegate.model before it returns (didFinishLaunching
    /// comes next and makes the one Bluetooth central from that model), with backup recovery first.
    func testVoltAppInitMakesTheModelBeforeLaunchFinishes() throws {
        let kept = VoltAppDelegate.model
        defer {
            VoltAppDelegate.model = kept
            if let kept { AppBackupHost.register(kept) } // the host app's own model writes again
        }
        VoltAppDelegate.model = nil
        _ = VoltApp()
        XCTAssertNotNil(VoltAppDelegate.model, "set while VoltApp.init ran, not when SwiftUI first reads the session")
        XCTAssertNotNil(AppBackupHost.storage, "backup recovery ran first")
    }

    /// #724 r2 F02: a recovery that fails when the page closes leaves no model, and the app delegate (Bluetooth
    /// restoration's way in) doesn't keep the stopped one.
    func testAFailedRecoveryLeavesTheDelegateNoModel() throws {
        let kept = VoltAppDelegate.model
        defer {
            AppBackupHost.recoveryError = nil
            VoltAppDelegate.model = kept
            if let kept { AppBackupHost.register(kept) }
        }
        let session = AppSession(make: {
            let m = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: self.settings, ridesRoot: self.folder)
            VoltAppDelegate.model = m
            return m
        })
        XCTAssertNotNil(VoltAppDelegate.model)
        session.model?.stopForBackup()
        session.recover = { AppBackupHost.recoveryError = CocoaError(.fileWriteUnknown) }
        session.restart()
        XCTAssertNil(session.model)
        XCTAssertNil(VoltAppDelegate.model)
    }

    /// #862 round 1: closing Back up & restore builds a new model, but the connection activity (BleController's events
    /// and results) carries over to it. An iPhone difference: Android's closeProcess ends both (IOS-ANDROID-DIFFERENCES).
    func testTheConnectionActivityOutlivesTheBackupPage() throws {
        let kept = VoltAppDelegate.model
        defer {
            VoltAppDelegate.model = kept
            if let kept { AppBackupHost.register(kept) }
        }
        let session = AppSession(make: {
            let m = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: self.settings, ridesRoot: self.folder)
            VoltAppDelegate.model = m
            return m
        })
        let before = try XCTUnwrap(session.model)
        before.activity.event("Connected", wallMs: 0)
        before.activity.loadResults("A")
        before.activity.result("lock", CommandEvidence.confirmed)
        before.stopForBackup()
        session.recover = {}
        session.restart()
        let after = try XCTUnwrap(session.model)
        XCTAssertFalse(after === before)
        XCTAssertTrue(after.activity === before.activity)
        XCTAssertEqual(after.activity.events.lines.count, 1)
        XCTAssertEqual(after.activity.results.map(\.key), ["lock"])
    }

    /// #724 review 1: a pending new key (typed on Add, waiting for its owner check) is in no backup, so a backup of the
    /// saved key doesn't cover it: Forget waits for the owner's word that it's saved. A pending key alone (no saved key
    /// left) asks the same.
    func testForgetWaitsForThePendingKeysOwnerConfirmation() throws {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: folder)
        let id = UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!
        model.store.put(SavedScooter(id: id, name: "Test", hardwareAddress: "02:00:00:00:00:0A", serial: nil))
        try model.keys.save("0A1B2C3D4E5F", for: id)
        AppBackup.recordSaved(settings: settings, keys: model.keys, id)
        try model.keys.savePending("1A2B3C4D5E6F", for: id)
        XCTAssertTrue(model.backupHoldsKeys(id), "the backup holds the saved key")
        XCTAssertTrue(model.pendingKeyAtRisk(id))
        XCTAssertFalse(model.forget(id), "a backup of the old key isn't enough for the new one")
        XCTAssertTrue(model.keys.hasPending(for: id))
        XCTAssertTrue(model.forget(id, pendingKeySaved: true))
        XCTAssertNil(model.store.scooter(id))

        let lone = UUID(uuidString: "B0000000-0000-4000-8000-00000000000B")!
        model.store.put(SavedScooter(id: lone, name: "Lone", hardwareAddress: "02:00:00:00:00:0B", serial: nil))
        try model.keys.savePending("2A2B3C4D5E6F", for: lone)
        XCTAssertFalse(model.keys.hasKey(for: lone))
        XCTAssertFalse(model.forget(lone), "only a pending key: still the owner's confirmation")
        XCTAssertTrue(model.forget(lone, pendingKeySaved: true))
    }

    /// A profile's role as Android keeps it (ScooterProfiles.Profile.role, optInt("role", 0)): read from the kept profile
    /// fields; never changed by an owner check (#724 r3's flip to 0 is gone: the iPhone now checks in with the role);
    /// set to 1 only for a new scooter, never over an owner's.
    func testAProfilesRoleIsKeptAsAndroidKeepsIt() throws {
        let key = "volt.backup.profileExtras.v1"
        let shared = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        let owner = UUID(uuidString: "C0000000-0000-4000-8000-00000000000D")!
        let old = UUID(uuidString: "C0000000-0000-4000-8000-00000000000E")!
        settings.set([shared.uuidString: "{\"role\":1,\"firmware_seen\":\"1.2\"}", owner.uuidString: "{\"role\":0}",
                      old.uuidString: "{\"firmware_seen\":\"1.2\"}"], forKey: key)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared), 1)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, owner), 0)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, old), 0, "an old backup's profile without a role is the owner's")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, UUID()), 0, "a scooter set up as the owner's")
        // Never demoted: an owner's record keeps role 0; a role-0 setup writes nothing.
        AppBackupStorage.setNewProfileRole(defaults: settings, owner, role: 1)
        AppBackupStorage.setNewProfileRole(defaults: settings, old, role: 0)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, owner), 0)
        XCTAssertEqual((settings.dictionary(forKey: key) as? [String: String])?[old.uuidString], "{\"firmware_seen\":\"1.2\"}")
        let fresh = UUID()
        AppBackupStorage.setNewProfileRole(defaults: settings, fresh, role: 1)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, fresh), 1)
        // The role goes with the key that passed (setProfileRole): the other fields stay; a missing role stays missing
        // for an owner's key (it already reads 0).
        AppBackupStorage.setProfileRole(defaults: settings, shared, role: 0)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared), 0)
        XCTAssertTrue((settings.dictionary(forKey: key) as? [String: String])?[shared.uuidString]?.contains("firmware_seen") == true)
        AppBackupStorage.setProfileRole(defaults: settings, old, role: 0)
        XCTAssertEqual((settings.dictionary(forKey: key) as? [String: String])?[old.uuidString], "{\"firmware_seen\":\"1.2\"}")
        // A waiting key's role is kept apart (never in a backup's fields) and reads 0 when none was kept.
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, shared), 0)
        AppBackupStorage.setPendingRole(defaults: settings, shared, role: 1)
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, shared), 1)
        XCTAssertFalse((settings.dictionary(forKey: key) as? [String: String])?[shared.uuidString]?.contains("pending") == true)
        AppBackupStorage.setPendingRole(defaults: settings, shared, role: nil)
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PENDING_ROLES))
    }

    /// #724 review 5 and 8: closing the page runs launch recovery again before the model is rebuilt, and recovery removes
    /// pages' private folders an ended Volt left behind (only "volt-backup-<UUID>" ones). The old model's history closes.
    func testRestartRecoversThenRebuilds() throws {
        var made = 0, recovered = 0
        let session = AppSession(make: { made += 1; return AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: self.settings, ridesRoot: self.folder) })
        session.recover = { recovered += 1 }
        let first = session.model
        session.restart()
        XCTAssertEqual(recovered, 1)
        XCTAssertEqual(made, 2)
        XCTAssertFalse(session.model === first)
        // The old model's readings history closed (no more writes; the new one waits for its queued ones).
        XCTAssertEqual(first?.history.isClosed, true)
        XCTAssertEqual(session.model?.history.isClosed, false)

        let temp = folder.appendingPathComponent("temp", isDirectory: true)
        let stale = temp.appendingPathComponent("volt-backup-" + UUID().uuidString), other = temp.appendingPathComponent("volt-backup-screens-x")
        for f in [stale, other] { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        BackupFlow.removeStaleSessions(in: temp)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    /// The app's host takes Android's version code (AppBackup.ANDROID_VERSION_CODE), not the iPhone's build number: a
    /// backup carrying Android's current version code stages through AppBackupHost.makeStorage's path, and the iPhone's own
    /// backups carry it; one from a newer Android is refused with Android's words.
    func testTheHostReadsAndWritesAndroidsVersionCode() throws {
        let secrets = InMemorySecretBackend()
        let host = try AppBackupHost.makeStorage(root: folder.appendingPathComponent("host"), defaults: settings, secrets: secrets)
        XCTAssertEqual(host.versionCode, AppBackup.ANDROID_VERSION_CODE)
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        try host.keys.save("0C0C0C0C0C0C", for: c)
        host.scooters.put(SavedScooter(id: c, name: "Phone UT5", hardwareAddress: "02:00:00:00:00:C0"))
        let current = folder.appendingPathComponent("current.voltbackup"), newer = folder.appendingPathComponent("newer.voltbackup")
        try AppBackup.write(host, to: current, password: "a long backup password", categories: BackupArchive.CATEGORIES)
        let android = try AppBackupStorage(root: folder.appendingPathComponent("android"), defaults: settings, scooters: SavedScooterStore(storage: InMemoryScooterListStorage()),
                                           secrets: secrets, versionCode: AppBackup.ANDROID_VERSION_CODE + 1, history: SQLiteHistoryDatabase(), layouts: FixtureLayoutReader())
        try AppBackup.write(android, to: newer, password: "a long backup password", categories: BackupArchive.CATEGORIES)
        let reader = try AppBackupHost.makeStorage(root: folder.appendingPathComponent("reader"), defaults: UserDefaults(suiteName: suite + "-reader")!, secrets: InMemorySecretBackend())
        defer { UserDefaults().removePersistentDomain(forName: suite + "-reader") }
        let staged = try AppBackup.stage(reader, file: current, password: "a long backup password")
        XCTAssertEqual(staged.appVersionCode, AppBackup.ANDROID_VERSION_CODE, "the iPhone's backup says it comes from Android's current version code")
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
    func forgetAfterBackup(_ id: UUID, pendingKeySaved: Bool = false) -> Bool {
        AppBackup.recordSaved(settings: settings, keys: keys, id)
        return forget(id, pendingKeySaved: pendingKeySaved)
    }
}
