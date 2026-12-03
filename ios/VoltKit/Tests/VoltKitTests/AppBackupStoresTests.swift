// The iPhone's real stores behind a restore: Android's complete synthetic backup (BackupTestStore.rich, as Java staged
// it: ios/Parity/backup-planner-v1.json) restored into the app's settings (UserDefaults), saved scooters, owner keys
// (the Keychain's double) and folders. Runs on Linux: the staged folder needs no encryption, and the history database
// is the fixture one (the SQLite one is Apple-only, SQLiteHistoryTests).
import XCTest
@testable import VoltKit

final class AppBackupStoresTests: XCTestCase {
    static var golden: [String: Any] = try! Parity.load("backup-planner-v1.json")
    var json: [String: Any] { Self.golden }
    var blobs: [String: String] { json["blobs"] as! [String: String] }
    var scratch: URL!
    var suites: [String] = []
    let A = "A0000000-0000-4000-8000-00000000000A", B = "B0000000-0000-4000-8000-00000000000B"
    let keyA = "ABCDEF012345", keyC = "0123456789AB"

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-stores-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        try? FileManager.default.removeItem(at: scratch)
    }

    struct Phone { let storage: AppBackupStorage; let secrets: InMemorySecretBackend; let defaults: UserDefaults; let suite: String }
    func phone(_ name: String, secrets: InMemorySecretBackend = InMemorySecretBackend(), suite: String? = nil, backend: SecretBackend? = nil) throws -> Phone {
        let suite = suite ?? "volt-stores-test-" + UUID().uuidString
        if !suites.contains(suite) { suites.append(suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let store = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults))
        let storage = try AppBackupStorage(root: scratch.appendingPathComponent(name), defaults: defaults, scooters: store, secrets: backend ?? secrets,
                                           versionCode: 36, history: FixtureHistoryDatabase(), layouts: FixtureLayoutReader())
        return Phone(storage: storage, secrets: secrets, defaults: defaults, suite: suite)
    }
    /// The same phone, as a new process opens it.
    func reopen(_ p: Phone, _ name: String) throws -> Phone { try phone(name, secrets: p.secrets, suite: p.suite) }

    /// Java's staged copy of the complete backup, in this phone's work folder, read again and brought to the iPhone's
    /// spelling of scooter IDs.
    func staged(_ p: Phone) throws -> BackupPrepared {
        let directory = p.storage.work.appendingPathComponent("stage-00000000-0000-4000-8000-0000000000ff")
        for pair in json["staged"] as! [[String]] {
            let url = directory.appendingPathComponent(pair[0])
            if pair[0].hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
        let j = json["prepared"] as! [String: Any]
        var table = OrderedMap<BackupSource>()
        for s in j["sources"] as! [[String]] { table.put(s[0], BackupSource(id: s[0], name: s[1], serial: s[2])) }
        let prefs = try BackupPreferences.decode([UInt8](Data(base64Encoded: j["preferences"] as! String)!))
        let present = BackupArchive.CATEGORIES.filter { (j["categories"] as! [String: Int])[$0] != nil }
        let prepared = try BackupArchive.finish(p.storage, "v2", directory, directory.appendingPathComponent("data"), (j["created"] as! NSNumber).int64Value,
                                                true, present, prefs, table, j["fileCount"] as! Int, (j["totalBytes"] as! NSNumber).int64Value)
        prepared.appVersionCode = Int32(j["appVersionCode"] as! Int)
        return try AppBackup.canonicalize(p.storage, prepared)
    }
    func suggested(_ p: Phone, _ prepared: BackupPrepared) throws -> OrderedMap<String> {
        var chosen = OrderedMap<String>()
        for d in try AppBackup.destinations(p.storage, prepared, BackupArchive.CATEGORIES) { chosen.put(d.source, d.suggested ?? BackupArchive.SKIP) }
        return chosen
    }
    /// A phone with one scooter of its own (C) and its owner key.
    func withScooterC(_ p: Phone) throws -> UUID {
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        try p.storage.keys.save(keyC, for: c)
        p.storage.scooters.put(SavedScooter(id: c, name: "Phone UT5", hardwareAddress: "02:00:00:00:00:C0", serial: "SERIAL-C"))
        UserDefaultsPrefStorage(p.defaults).set(.string("dark"), "app_settings", "theme")
        return c
    }
    /// Everything a restore may change, as one comparable value: settings (keys excluded: they can't be read here),
    /// scooters, keys, files.
    func snapshot(_ p: Phone) throws -> String {
        var out = ""
        let prefs = try p.storage.preferences()
        for (name, values) in prefs.entries {
            for (k, v) in values.entries.sorted(by: { $0.key < $1.key }) where !(name == "profiles" && k == "items") { out += "\(name)/\(k)=\(v)\n" }
        }
        for s in p.storage.scooters.scooters.sorted(by: { $0.id.uuidString < $1.id.uuidString }) { out += "scooter \(s.id) \(s.name) \(s.hardwareAddress ?? "") \(s.serial ?? "")\n" }
        for a in p.secrets.accounts { out += "key \(a)=\(String(decoding: try p.secrets.read(account: a)!, as: UTF8.self))\n" }
        if let walker = FileManager.default.enumerator(atPath: p.storage.root.path) {
            for case let path as String in walker where !path.hasPrefix("no_backup") {
                let url = p.storage.root.appendingPathComponent(path)
                if !BackupTransaction.isDirectory(url) { out += "file \(path) \(BackupParityTests.sha([UInt8](try Data(contentsOf: url))))\n" }
            }
        }
        return out.split(separator: "\n").sorted().joined(separator: "\n")
    }
    /// No synthetic key's text (either case) or bytes in any file under the root or in the settings store.
    func assertNoKeyOutsideKeychain(_ p: Phone, _ keys: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let settings = "\(p.defaults.persistentDomain(forName: p.suite) ?? [:])"
        for key in keys {
            let needles: [[UInt8]] = [Array(key.utf8), Array(key.lowercased().utf8), OwnerIdentity(hex: key)!.withBytes { $0 }]
            XCTAssertFalse(settings.contains(key) || settings.lowercased().contains(key.lowercased()), "\(key) in the settings store", file: file, line: line)
            if let walker = FileManager.default.enumerator(atPath: p.storage.root.path) {
                for case let path as String in walker {
                    let url = p.storage.root.appendingPathComponent(path)
                    guard !BackupTransaction.isDirectory(url), let data = try? Data(contentsOf: url) else { continue }
                    for needle in needles { XCTAssertNil(data.range(of: Data(needle)), "\(key) in \(path)", file: file, line: line) }
                }
            }
        }
    }

    // MARK: - a whole restore

    func testWholeRestoreIntoTheAppsStores() throws {
        let p = try phone("whole")
        let prepared = try staged(p)
        XCTAssertEqual(prepared.profiles.map(\.id), [A, B], "the backup's scooters in the iPhone's spelling")
        XCTAssertTrue(prepared.rides.allSatisfy { [A, B].contains($0.profile) }); XCTAssertTrue(prepared.charges.allSatisfy { [A, B].contains($0.profile) })
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
        try AppBackup.apply(p.storage, plan)
        let q = try reopen(p, "whole")
        // Both scooters, the key only in the Keychain's double.
        XCTAssertEqual(q.storage.scooters.scooters.map(\.id.uuidString), [A, B])
        XCTAssertEqual(q.storage.scooters.scooters.map(\.name), ["Fold UT5", "Spare"])
        XCTAssertEqual(q.storage.scooters.scooters.map(\.hardwareAddress), ["02:00:00:00:00:A0", "02:00:00:00:00:B0"])
        XCTAssertEqual(q.storage.scooters.scooters.map(\.serial), ["SERIAL-A", "SERIAL-B"])
        XCTAssertEqual(q.storage.keys.keyText(for: UUID(uuidString: A)!), keyA)
        XCTAssertFalse(q.storage.keys.hasKey(for: UUID(uuidString: B)!), "Spare had no key")
        // Every setting the plan wrote reads back with Android's value.
        let live = try q.storage.preferences()
        var checked = 0
        for (name, values) in plan.preferences.entries {
            for (key, value) in values.entries where !(name == "profiles" && key == "items") {
                XCTAssertEqual(live[name]?[key], value, "\(name)/\(key)"); checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 30)
        let prefs = Prefs(UserDefaultsPrefStorage(q.defaults))
        XCTAssertEqual(prefs.get(PrefsRegistry.App.theme), "light"); XCTAssertEqual(prefs.get(PrefsRegistry.App.units), "km")
        // Every per-scooter key belongs to a scooter that exists.
        let ids = Set(q.storage.scooters.scooters.map(\.id.uuidString))
        var perScooter = 0
        for (name, values) in live.entries {
            for key in values.keys {
                guard let rule = PrefsRegistry.rule(name, key), rule.perProfile, let id = rule.profile(key), id != BackupArchive.NO_SCOOTER else { continue }
                XCTAssertTrue(ids.contains(id), "\(name)/\(key) belongs to no scooter"); perScooter += 1
            }
        }
        XCTAssertGreaterThan(perScooter, 10)
        print("AppBackupStoresTests: \(checked) settings read back, \(perScooter) per-scooter keys all attached")
        // Rides and charges in the app's libraries, attached to the restored scooters.
        let rides = try RideLibrary(directory: q.storage.files.appendingPathComponent("rides")).list()
        XCTAssertEqual(rides.count, 3)
        XCTAssertEqual(Set(rides.map(\.scooterId)), [A, B])
        let charges = try ChargeLibrary(directory: q.storage.files.appendingPathComponent("charge-recordings"), rules: ChargeAutoRecordPolicy.keep)
        XCTAssertEqual(try charges.recordings(A).count + charges.recordings(B).count, 2, "both charges listed under their scooters")
        XCTAssertNoThrow(try FixtureHistoryDatabase().validate(q.storage.database))
        XCTAssertEqual(try FixtureHistoryDatabase().profiles(q.storage.database), [A, B], "history attached to the restored scooters")
        try assertNoKeyOutsideKeychain(q, [keyA])
        XCTAssertFalse(BackupTransaction.needsRecovery(q.storage))
    }

    /// Replace everything on a phone with its own scooter and a saved backup of its key: the backup's scooters replace
    /// it, its key goes only with its record.
    func testReplaceEverythingTakesKeysWithRecords() throws {
        let p = try phone("replace")
        let c = try withScooterC(p)
        let prefs = UserDefaultsPrefStorage(p.defaults)
        prefs.set(.string(KeyBackups.value(KeyBackups.fingerprint(c.uuidString, keyC), 1)), "app_settings", KeyBackups.key(c.uuidString))
        XCTAssertTrue(AppBackup.mayForget(p.storage, c), "a saved backup holds C's key")
        let prepared = try staged(p)
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        try AppBackup.apply(p.storage, plan)
        let q = try reopen(p, "replace")
        XCTAssertEqual(q.storage.scooters.scooters.map(\.id.uuidString), [A, B])
        XCTAssertFalse(q.storage.keys.hasKey(for: c), "C's key went with its record, as the plan allowed")
        XCTAssertEqual(q.storage.keys.keyText(for: UUID(uuidString: A)!), keyA)
        try assertNoKeyOutsideKeychain(q, [keyA, keyC])
        // Without the saved backup of C's key the same Replace is refused, nothing touched.
        let r = try phone("replace-refused")
        _ = try withScooterC(r)
        let before = try snapshot(r)
        XCTAssertThrowsError(try AppBackup.plan(r.storage, try staged(r), BackupArchive.CATEGORIES, replace: true, chosen: nil)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_replace_owner_key_unsaved")
        }
        XCTAssertEqual(try snapshot(r), before)
        XCTAssertFalse(AppBackup.mayForget(r.storage, UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!), "no saved backup holds C's key")
    }

    /// Add previewed onto this phone's own scooter, then Replace everything on the same staged file: the Replace installs
    /// what the file holds (the journals under the backup's scooters, byte for byte), not what the Add preview rewrote.
    func testReplaceAfterAnAddPreviewInstallsTheFileAsItIs() throws {
        let p = try phone("add-then-replace")
        let c = try withScooterC(p)
        UserDefaultsPrefStorage(p.defaults).set(.string(KeyBackups.value(KeyBackups.fingerprint(c.uuidString, keyC), 1)), "app_settings", KeyBackups.key(c.uuidString))
        let prepared = try staged(p)
        let files = prepared.data.appendingPathComponent("files")
        var original: [String: Data] = [:]
        for r in prepared.rides + prepared.charges { original[r.path] = try Data(contentsOf: files.appendingPathComponent(r.path)) }
        var chosen = try suggested(p, prepared)
        chosen.put(A, c.uuidString)
        _ = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        let moved = try prepared.rides.filter { try Data(contentsOf: files.appendingPathComponent($0.path)) != original[$0.path] }
        XCTAssertFalse(moved.isEmpty, "the Add preview re-associated A's journals onto C in the staged copy")
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        for r in prepared.rides + prepared.charges { XCTAssertEqual(try Data(contentsOf: files.appendingPathComponent(r.path)), original[r.path], r.path) }
        try AppBackup.apply(p.storage, plan)
        let q = try reopen(p, "add-then-replace")
        XCTAssertEqual(Set(try RideLibrary(directory: q.storage.files.appendingPathComponent("rides")).list().map(\.scooterId)), [A, B])
        for r in prepared.rides where FileManager.default.fileExists(atPath: q.storage.files.appendingPathComponent(r.path).path) {
            XCTAssertEqual(try Data(contentsOf: q.storage.files.appendingPathComponent(r.path)), original[r.path], "installed as the file holds it: \(r.path)")
        }
    }

    // MARK: - deaths at the storage's own boundaries

    /// A process death at each boundary this storage adds (a key written, a namespace's pending copy saved, the scooter
    /// records written) and at each of the transaction's: a new process finishes the namespace write and recovery rolls
    /// back. The phone is as it was, and C's key is still there.
    func testDeathAtEveryNewBoundaryKeepsThePhoneAndItsKeys() throws {
        var points: [String] = []
        do {
            let probe = try phone("probe")
            _ = try withScooterC(probe)
            probe.storage.boundary = { points.append($0) }
            let prepared = try staged(probe)
            try AppBackup.apply(probe.storage, try AppBackup.plan(probe.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(probe, prepared)))
        }
        points = points.filter { $0 != "cleanup" }
        XCTAssertTrue(points.contains("key:" + A) && points.contains("scooters") && points.contains("pending:profiles"), "\(points)")
        var deaths = 0
        for point in points {
            let p = try phone("death-\(deaths)")
            let c = try withScooterC(p)
            let before = try snapshot(p)
            let prepared = try staged(p)
            let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
            let died = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
            var armed = true
            p.storage.boundary = { b in if armed && b == point { armed = false; died.signal(); while true { sleep(3600) } } }
            let thread = Thread { try? AppBackup.apply(p.storage, plan); done.signal() }
            thread.start()
            var outcome = 0
            while outcome == 0 {
                if died.wait(timeout: .now() + .milliseconds(5)) == .success { outcome = 1 }
                else if done.wait(timeout: .now() + .milliseconds(5)) == .success { outcome = 2 }
            }
            XCTAssertEqual(outcome, 1, "no death at \(point)")
            let q = try reopen(p, "death-\(deaths)")
            try BackupRecovery.atLaunch(q.storage, rides: q.storage.rides)
            XCTAssertEqual(try snapshot(q).split(separator: "\n").filter { !$0.hasPrefix("key A") }.joined(separator: "\n"),
                           before.split(separator: "\n").filter { !$0.hasPrefix("key A") }.joined(separator: "\n"), "death at \(point)")
            XCTAssertEqual(q.storage.keys.keyText(for: c), keyC, "C's key survives a death at \(point)")
            XCTAssertFalse(q.storage.scooters.scooters.contains { !q.storage.keys.hasKey(for: $0.id) && $0.id == c }, "never a record without its key")
            try assertNoKeyOutsideKeychain(q, [keyA, keyC])
            deaths += 1
        }
        print("AppBackupStoresTests: \(deaths) deaths, every one back to the phone as it was")
        XCTAssertGreaterThanOrEqual(deaths, 15)
    }

    /// The Keychain refusing a write: the restore fails and rolls back, the phone as it was.
    func testKeychainRefusingRollsBack() throws {
        final class Refusing: SecretBackend {
            let inner: InMemorySecretBackend; var refuse = false, refuseReads = false
            init(_ inner: InMemorySecretBackend) { self.inner = inner }
            func read(account: String) throws -> Data? { if refuseReads { throw SecretStoreError.keychain(-25308) }; return try inner.read(account: account) }
            func write(_ data: Data, account: String) throws { if refuse { throw SecretStoreError.keychain(-25308) }; try inner.write(data, account: account) }
            func delete(account: String) throws { try inner.delete(account: account) }
        }
        let inner = InMemorySecretBackend()
        let secrets = Refusing(inner)
        let p = try phone("refusing", secrets: inner, backend: secrets)
        _ = try withScooterC(p)
        let before = try snapshot(p)
        let prepared = try staged(p)
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
        secrets.refuse = true
        XCTAssertThrowsError(try AppBackup.apply(p.storage, plan))
        secrets.refuse = false
        XCTAssertEqual(try snapshot(p), before)
        XCTAssertFalse(BackupTransaction.needsRecovery(p.storage) && FileManager.default.fileExists(atPath: p.storage.work.appendingPathComponent("transaction").path))
        // Locked before the first unlock: a backup holding Scooters is refused, never written without its keys.
        secrets.refuseReads = true
        let file = scratch.appendingPathComponent("locked.voltbackup")
        XCTAssertThrowsError(try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_saved_scooters_phone_cant_read")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.path).filter { $0.hasPrefix(".locked") }, [], "no partial file left")
        XCTAssertFalse(p.storage.writers.paused)
    }

    // MARK: - writers, recognition

    func testRestoreWaitsForWritersAndRefusesWhileRecording() throws {
        let p = try phone("writers")
        var recording = true, paused = 0, resumed = 0
        p.storage.writers.register(.init(name: "rides", busy: { recording ? "service_stop_recording_first" : nil }, pause: { paused += 1 }, resume: { resumed += 1 }))
        let prepared = try staged(p)
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
        XCTAssertThrowsError(try AppBackup.apply(p.storage, plan)) { XCTAssertEqual(($0 as? BackupError)?.english, "Stop the current recording first") }
        XCTAssertEqual(paused, 0)
        XCTAssertThrowsError(try BackupTransaction.apply(p.storage, plan, planner: VoltBackupPlanner()), "the transaction refuses running writers") {
            XCTAssertEqual(($0 as? BackupError)?.key, "service_maintenance_in_progress")
        }
        recording = false
        try AppBackup.apply(p.storage, plan)
        XCTAssertEqual([paused, resumed], [1, 1])
        XCTAssertFalse(p.storage.writers.paused)
    }

    /// A restored scooter is recognised by the existing matcher when it advertises Android's address; another address
    /// is never offered its key.
    func testRestoredScooterIsRecognisedByItsAddress() throws {
        let p = try phone("recognise")
        let prepared = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
        let saved = p.storage.scooters.scooters
        let a = saved.first { $0.id.uuidString == A }!
        XCTAssertNil(a.peripheralID, "a restored scooter has no identifier on this phone")
        let near = ScooterCandidate(peripheralID: UUID(), hardwareAddress: HardwareAddress(text: "02:00:00:00:00:A0"))
        guard case .saved(let found, .address) = ScooterMatcher.keyOffer(near, saved: saved, addPick: nil) else { return XCTFail("not recognised") }
        XCTAssertEqual(found.id, a.id)
        let other = ScooterCandidate(peripheralID: UUID(), hardwareAddress: HardwareAddress(text: "02:00:00:00:00:EE"))
        XCTAssertEqual(ScooterMatcher.keyOffer(other, saved: saved, addPick: nil), .refuse)
    }

    /// Launch order: recovery runs before the stores open, and a store opened afterwards sees the rolled-back phone.
    func testRecoveryRunsBeforeStoresOpen() throws {
        AppStartup.reset()
        let p = try phone("launch")
        let c = try withScooterC(p)
        let before = try snapshot(p)
        let prepared = try staged(p)
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
        let died = DispatchSemaphore(value: 0)
        p.storage.boundary = { b in if b == "scooters" { died.signal(); while true { sleep(3600) } } }
        Thread { try? AppBackup.apply(p.storage, plan) }.start()
        died.wait()
        XCTAssertFalse(AppStartup.recovered)
        // A store opened before recovery would see the half-restored phone: the backup's scooters already listed.
        let early = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: p.defaults))
        XCTAssertTrue(early.scooters.contains { $0.id.uuidString == A }, "the order matters")
        let storage = try AppStartup.recoverBeforeStores { try reopen(p, "launch").storage }
        XCTAssertTrue(AppStartup.recovered)
        let store = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: p.defaults))
        XCTAssertEqual(store.scooters.map(\.id), [c], "opened after recovery: the phone as it was")
        XCTAssertFalse(BackupTransaction.needsRecovery(storage))
        _ = before
    }

    // MARK: - and back

    /// A backup written from the restored stores (writers paused, KeyBackups recorded) stages again into the same
    /// scooters, settings, rides, charges and history; restored on a second phone, everything stays attached to the
    /// right scooter. Needs backup encryption (the Mac; Linux skips).
    func testBackupWrittenFromTheStoresRestoresOnAnotherPhone() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("source")
        let prepared = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
        let file = scratch.appendingPathComponent("iphone.voltbackup")
        let a = UUID(uuidString: A)!
        XCTAssertFalse(AppBackup.mayForget(p.storage, a), "KeyBackups' records are never restored: no backup saved on this phone yet")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // The source phone's settings as written (the golden is a pre-Hub backup, so this phone now also holds Widgets).
        let written = try p.storage.preferences()
        XCTAssertEqual(written["app_settings"]?["home_style"], .string("widgets"))
        try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES, now: now)
        // KeyBackups' record for A (the scooter with a key), a fingerprint and the time, never the key.
        let record = UserDefaultsPrefStorage(p.defaults).value("app_settings", KeyBackups.key(A), as: .string)
        XCTAssertEqual(record, .string(KeyBackups.fingerprint(A, keyA) + "1800000000000"))
        XCTAssertTrue(AppBackup.mayForget(p.storage, a))
        XCTAssertEqual(AppBackup.backedUpAt(p.storage, a), 1_800_000_000_000)
        try assertNoKeyOutsideKeychain(p, [keyA])
        // A pending new key is in no backup: Forget asks again until it is saved and backed up.
        try p.storage.keys.savePending("0A0B0C0D0E0F", for: a)
        XCTAssertFalse(AppBackup.mayForget(p.storage, a))
        p.storage.keys.discardPending(for: a)
        XCTAssertTrue(AppBackup.mayForget(p.storage, a))
        let q = try phone("second")
        let again = try AppBackup.stage(q.storage, file: file, password: "a long backup password")
        XCTAssertEqual(again.profiles.map(\.id), [A, B])
        XCTAssertEqual(again.categories.keys, prepared.categories.keys)
        XCTAssertEqual(again.rides.map(\.profile).sorted(), prepared.rides.map(\.profile).sorted())
        XCTAssertEqual(again.charges.map(\.profile).sorted(), prepared.charges.map(\.profile).sorted())
        XCTAssertEqual(again.history, prepared.history)
        for category in ["dashboards", "preferences", "scooter-preferences"] {
            XCTAssertEqual(BackupArchive.subset(again.preferences, category), BackupArchive.subset(written, category), category)
        }
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(q, again)))
        XCTAssertEqual(q.storage.scooters.scooters.map(\.id.uuidString), [A, B])
        XCTAssertEqual(q.storage.keys.keyText(for: UUID(uuidString: A)!), keyA)
        XCTAssertEqual(Set(try RideLibrary(directory: q.storage.files.appendingPathComponent("rides")).list().map(\.scooterId)), [A, B])
        XCTAssertEqual(try FixtureHistoryDatabase().profiles(q.storage.database), [A, B])
        let original = try p.storage.preferences(), copy = try q.storage.preferences()
        for category in ["dashboards", "preferences", "scooter-preferences"] {
            XCTAssertEqual(BackupArchive.subset(copy, category), BackupArchive.subset(original, category), "\(category) on the second phone")
        }
        try assertNoKeyOutsideKeychain(q, [keyA])
    }
}
