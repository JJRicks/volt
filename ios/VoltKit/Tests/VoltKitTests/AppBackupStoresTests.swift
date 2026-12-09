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
    /// `extra`: more staged files, written into the staged copy's data folder before it is read.
    func staged(_ p: Phone, extra: ((URL) throws -> Void)? = nil) throws -> BackupPrepared {
        let directory = p.storage.work.appendingPathComponent("stage-00000000-0000-4000-8000-0000000000ff")
        for pair in json["staged"] as! [[String]] {
            let url = directory.appendingPathComponent(pair[0])
            if pair[0].hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
        try extra?(directory.appendingPathComponent("data"))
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
            // A's key saved before its record (a death between) is carried by Back up as set-aside text (#1004 r1 F05).
            func notA(_ line: Substring) -> Bool { !line.hasPrefix("key A") && !(line.hasPrefix("profiles/unreadable=") && line.contains(keyA)) }
            XCTAssertEqual(try snapshot(q).split(separator: "\n").filter(notA).joined(separator: "\n"),
                           before.split(separator: "\n").filter(notA).joined(separator: "\n"), "death at \(point)")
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
        // A pending new key (not yet the owner key) doesn't change the answer: the saved backup holds the owner key.
        try p.storage.keys.savePending("0A0B0C0D0E0F", for: a)
        XCTAssertTrue(AppBackup.mayForget(p.storage, a))
        p.storage.keys.discardPending(for: a)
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

    // MARK: - The iPhone's simulated rides (council #1028 r1 F10)

    /// A backup holding a simulated ride (scooter id "simulation", iPhone-only): the restore never offers a real scooter
    /// for it, never names it "Saved scooter", and a choice that names one anyway is ignored: the ride comes back as the
    /// simulated ride it was, so no real scooter's estimates can read it.
    func testARestoreKeepsSimulatedRidesApartFromRealScooters() throws {
        let p = try phone("phone")
        let c = try withScooterC(p)
        let made = scratch.appendingPathComponent("made")
        let lib = try RideLibrary(directory: made.appendingPathComponent("rides"), heldDirectory: made.appendingPathComponent("held"))
        let sim = try lib.start(scooterId: "simulation", label: "Simulated scooter · UT5 MAX · Ride", wallMs: 1_790_000_000_000, monoMs: 0)
        try lib.sample(wallMs: 1_790_000_060_000, monoMs: 60_000, readings: [
            ("speed_kmh", RideJournal.Reading(number: 0, text: "0", unit: "", sourceCmd: 0x92, updatedMonoMs: 60_000))])
        _ = try lib.stop(wallMs: 1_790_000_120_000, monoMs: 120_000)
        let prepared = try staged(p) { data in
            let to = data.appendingPathComponent("files/rides/\(sim).csv")
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: made.appendingPathComponent("rides/\(sim).csv"), to: to)
        }
        XCTAssertTrue(prepared.rides.contains { $0.profile == "simulation" }, "the simulated ride is in the backup")
        XCTAssertFalse(prepared.sources.contains { $0.id == "simulation" && $0.name == "Saved scooter" }, "not passed off as a saved scooter")
        let needed = try AppBackup.destinations(p.storage, prepared, BackupArchive.CATEGORIES)
        XCTAssertFalse(needed.contains { $0.source == "simulation" }, "no real scooter is offered for it")
        var chosen = try suggested(p, prepared)
        chosen.put("simulation", c.uuidString) // a choice naming a real scooter anyway
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen))
        let restored = try RideLibrary(directory: p.storage.files.appendingPathComponent("rides")).list()
        XCTAssertEqual(restored.first { $0.id == sim }?.scooterId, "simulation", "still the simulated ride")
        XCTAssertFalse(restored.contains { $0.scooterId == c.uuidString && $0.id == sim })
    }

    // MARK: - Shared rider's role (Android's ScooterProfiles.Profile.role)

    /// A restored profile's role is Android's optInt("role", 0): a profile from an old backup that has no role field is
    /// the owner's (0), one with role 1 a shared rider's (1); the restore keeps it in the profile's kept fields, which
    /// is where the connection and the next backup read it. The owner's key is synthetic.
    func testARestoredProfilesRoleIsAndroidsOptInt() throws {
        let old = UUID(uuidString: "C0000000-0000-4000-8000-0000000000A1")!, shared = UUID(uuidString: "C0000000-0000-4000-8000-0000000000A2")!
        let owner = UUID(uuidString: "C0000000-0000-4000-8000-0000000000A3")!
        let items = "[{\"id\":\"\(old.uuidString)\",\"name\":\"Old\",\"identity\":\"860012345678\",\"mac\":\"\",\"serial\":\"\",\"last_connected\":0}," +
            "{\"id\":\"\(shared.uuidString)\",\"name\":\"Shared\",\"identity\":\"860012345678\",\"role\":1,\"mac\":\"\",\"serial\":\"\"}," +
            "{\"id\":\"\(owner.uuidString)\",\"name\":\"Owner\",\"identity\":\"860012345678\",\"role\":0,\"mac\":\"\",\"serial\":\"\"}]"
        let parsed = try AppBackupStorage.parseItems(.string(items))
        let suite = "volt-role-restore-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Dictionary(uniqueKeysWithValues: parsed.map { ($0.id.uppercased(), $0.extras) }), forKey: AppBackupStorage.EXTRAS)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: defaults, old), 0, "an old backup without a role: the owner's")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: defaults, shared), 1)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: defaults, owner), 0)
        XCTAssertFalse(parsed[0].extras.contains("role"), "nothing invented for the old profile")
    }

    /// My scooters' "Last connected" is the profile's lastConnected (MoreScreen.refreshProfiles): a restore brings it with
    /// the kept fields, a connection keeps it current at most once a minute, and the role beside it stays (#761 r1 F08).
    func testLastConnectedIsTheProfilesAndAConnectionKeepsItCurrent() throws {
        let restored = UUID(uuidString: "C0000000-0000-4000-8000-0000000000B1")!, never = UUID(uuidString: "C0000000-0000-4000-8000-0000000000B2")!
        let items = "[{\"id\":\"\(restored.uuidString)\",\"name\":\"A\",\"identity\":\"860012345678\",\"role\":1,\"mac\":\"\",\"serial\":\"\",\"lastConnected\":1800000000000}," +
            "{\"id\":\"\(never.uuidString)\",\"name\":\"B\",\"identity\":\"860012345678\",\"mac\":\"\",\"serial\":\"\",\"lastConnected\":0}]"
        let parsed = try AppBackupStorage.parseItems(.string(items))
        let suite = "volt-last-connected-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Dictionary(uniqueKeysWithValues: parsed.map { ($0.id.uppercased(), $0.extras) }), forKey: AppBackupStorage.EXTRAS)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, restored), 1_800_000_000_000, "the restore's value")
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, never), 0, "never connected")
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, UUID()), 0, "no kept fields")
        AppBackupStorage.markConnected(defaults: defaults, never, nowMs: 1_800_000_100_000)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, never), 1_800_000_100_000, "a first connection: at once")
        AppBackupStorage.markConnected(defaults: defaults, restored, nowMs: 1_800_000_030_000)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, restored), 1_800_000_000_000, "within a minute: unchanged")
        AppBackupStorage.markConnected(defaults: defaults, restored, nowMs: 1_800_000_061_000)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, restored), 1_800_000_061_000, "after a minute: now")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: defaults, restored), 1, "the role beside it stays")
    }

    /// #761 r2: a restored lastConnected out of Int64's range (or not a number a phone writes) reads as never instead of
    /// trapping, and a fraction is dropped as Android's optLong drops it.
    func testAnOutOfRangeLastConnectedReadsAsNever() throws {
        let huge = UUID(uuidString: "C0000000-0000-4000-8000-0000000000C1")!, part = UUID(uuidString: "C0000000-0000-4000-8000-0000000000C2")!
        let negative = UUID(uuidString: "C0000000-0000-4000-8000-0000000000C3")!
        let items = "[{\"id\":\"\(huge.uuidString)\",\"name\":\"A\",\"identity\":\"860012345678\",\"mac\":\"\",\"serial\":\"\",\"lastConnected\":1e20}," +
            "{\"id\":\"\(part.uuidString)\",\"name\":\"B\",\"identity\":\"860012345678\",\"mac\":\"\",\"serial\":\"\",\"lastConnected\":1800000000000.75}," +
            "{\"id\":\"\(negative.uuidString)\",\"name\":\"C\",\"identity\":\"860012345678\",\"mac\":\"\",\"serial\":\"\",\"lastConnected\":-5}]"
        let parsed = try AppBackupStorage.parseItems(.string(items))
        let suite = "volt-last-connected-range-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Dictionary(uniqueKeysWithValues: parsed.map { ($0.id.uppercased(), $0.extras) }), forKey: AppBackupStorage.EXTRAS)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, huge), 0, "1e20: never, no trap")
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, part), 1_800_000_000_000, "the fraction dropped")
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, negative), 0)
        // A connection's readings then write a real time over it.
        AppBackupStorage.markConnected(defaults: defaults, huge, nowMs: 1_800_000_000_000)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: defaults, huge), 1_800_000_000_000)
        XCTAssertEqual(AppBackupStorage.lastConnectedMs(.infinity), 0)
        XCTAssertEqual(AppBackupStorage.lastConnectedMs(.nan), 0)
        XCTAssertEqual(AppBackupStorage.lastConnectedMs(9.3e18), 0)
    }

    /// Profiles kept without a role (as an old backup restores them) and a shared one, through a backup, a Replace
    /// everything on another phone and the backup that phone writes next: 0 and 1 as Android reads them, never flipped.
    /// Needs backup encryption (the Mac).
    func testRolesSurviveARestoreAndTheNextBackup() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("role-source")
        let prepared = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
        var extras = (p.defaults.dictionary(forKey: AppBackupStorage.EXTRAS) as? [String: String]) ?? [:]
        XCTAssertFalse(extras.isEmpty)
        for (id, raw) in extras {
            var o = (try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]) ?? [:]
            if id == A { o["role"] = 1 } else { o.removeValue(forKey: "role") } // A shared; the rest as an old backup's
            extras[id] = String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self)
        }
        p.defaults.set(extras, forKey: AppBackupStorage.EXTRAS)
        let file = scratch.appendingPathComponent("roles.voltbackup")
        try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES, now: Date(timeIntervalSince1970: 1_800_000_000))
        let q = try phone("role-copy")
        let again = try AppBackup.stage(q.storage, file: file, password: "a long backup password")
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        let items = BackupProfiles.readable(try q.storage.preferences()["profiles"]?["items"])
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let role = AppBackupStorage.profileRole(defaults: q.defaults, UUID(uuidString: item.id)!)
            XCTAssertEqual(role, item.id.uppercased() == A ? 1 : 0, item.id)
            XCTAssertEqual(item.role, role, "the next backup writes the same role")
        }
    }

    // MARK: - #718 review

    /// #724 r2: a profile restored as a shared user's (role 1) whose owner key this iPhone holds (typed before its first
    /// owner check turned it into the owner's) is guarded like an owner's: Replace everything with a backup lacking it is
    /// refused until a saved backup holds that key.
    func testReplaceGuardsARoleOneProfileWhoseKeyThisPhoneHolds() throws {
        let p = try phone("role-one")
        let c = try withScooterC(p)
        p.defaults.set([c.uuidString: "{\"role\":1}"], forKey: AppBackupStorage.EXTRAS)
        let before = try snapshot(p)
        XCTAssertThrowsError(try AppBackup.plan(p.storage, try staged(p), BackupArchive.CATEGORIES, replace: true, chosen: nil)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_replace_owner_key_unsaved")
        }
        XCTAssertEqual(try snapshot(p), before)
        UserDefaultsPrefStorage(p.defaults).set(.string(KeyBackups.value(KeyBackups.fingerprint(c.uuidString, keyC), 1)), "app_settings", KeyBackups.key(c.uuidString))
        XCTAssertNoThrow(try AppBackup.plan(p.storage, try staged(p), BackupArchive.CATEGORIES, replace: true, chosen: nil))
    }

    /// #724 r1 F12: the review's lines are messages (Plan.messages) shown in the app's language, a category name inside
    /// one included; Plan.lines, which `same` compares, stays English.
    func testReviewLinesRenderInTheShownLanguage() throws {
        let p = try phone("review-language")
        let plan = try AppBackup.plan(p.storage, try staged(p), BackupArchive.CATEGORIES, replace: true, chosen: nil)
        XCTAssertEqual(plan.messages.map(\.english), plan.lines)
        XCTAssertEqual(plan.messages.map(\.shown), plan.lines, "English shown")
        let german = TextCatalog.withLanguage("de") { plan.messages.map(\.shown) }
        XCTAssertEqual(german.first, TextCatalog.render("backup_engine_plan_replace_everything", language: "de"))
        XCTAssertNotEqual(german.first, plan.lines.first)
        XCTAssertEqual(TextCatalog.withLanguage("de") { plan.messages.map(\.english) }, plan.lines, "the comparison stays English")
        let kept = BackupLine("backup_engine_plan_kept", [.category("dashboards"), .value(.text("Spare"))])
        XCTAssertEqual(kept.english, TextCatalog.render("backup_engine_plan_kept", language: "en", args: [.text(BackupArchive.label("dashboards")), .text("Spare")]))
        let de = TextCatalog.render("backup_engine_plan_kept", language: "de",
                                    args: [.text(TextCatalog.render("backup_engine_category_dashboards", language: "de")), .text("Spare")])
        XCTAssertEqual(TextCatalog.withLanguage("de") { kept.shown }, de)
    }

    /// #724 r3: a backup holding a shared scooter (role 1, its key) restores with Replace everything, and again, on a
    /// phone with no record of any backup saved here: the backup keeps the key the phone holds, whatever its role. An
    /// owner's profile still needs an owner's profile in the backup (Android's rule). Needs backup encryption (the Mac).
    func testReplacingAgainWithABackupHoldingASharedScooter() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("shared-source")
        let prepared = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
        var extras = (p.defaults.dictionary(forKey: AppBackupStorage.EXTRAS) as? [String: String]) ?? [:]
        var a = (try JSONSerialization.jsonObject(with: Data((extras[A] ?? "{}").utf8)) as? [String: Any]) ?? [:]
        a["role"] = 1
        extras[A] = String(decoding: try JSONSerialization.data(withJSONObject: a), as: UTF8.self)
        p.defaults.set(extras, forKey: AppBackupStorage.EXTRAS)
        let file = scratch.appendingPathComponent("shared.voltbackup")
        try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES, now: Date(timeIntervalSince1970: 1_800_000_000))
        func roleOfA(_ phone: Phone) throws -> Int? {
            BackupProfiles.readable(try phone.storage.preferences()["profiles"]?["items"]).first { $0.id.uppercased() == A }?.role
        }
        XCTAssertEqual(try roleOfA(p), 1)

        let q = try phone("shared-copy")
        for round in 1...2 {
            let again = try AppBackup.stage(q.storage, file: file, password: "a long backup password")
            XCTAssertNoThrow(try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES, replace: true, chosen: nil)), "round \(round)")
            XCTAssertEqual(q.storage.keys.keyText(for: UUID(uuidString: A)!), keyA, "round \(round)")
            XCTAssertEqual(try roleOfA(q), 1, "round \(round)")
            XCTAssertEqual(AppBackup.backedUpAt(q.storage, UUID(uuidString: A)!), 0, "no record of a backup saved on this phone")
        }
        // Android never changes a profile's role (an owner check as role 1 leaves it 1): the restored shared rider stays one,
        // the connection checks in as role 1, and the next backup writes role 1 again.
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: q.defaults, UUID(uuidString: A)!), 1)
        XCTAssertEqual(try roleOfA(q), 1)
    }

    /// A pending key that differs from the saved one is in no backup: Replace everything is refused with Android's words
    /// while the backup lacks that scooter, even with the saved key backed up; a pending key equal to the saved one is the
    /// saved one; an Add never touches a pending key, and its rollback finds it in place.
    func testReplaceRefusedWhileAPendingKeyIsUnsaved() throws {
        let p = try phone("pending")
        let c = try withScooterC(p)
        UserDefaultsPrefStorage(p.defaults).set(.string(KeyBackups.value(KeyBackups.fingerprint(c.uuidString, keyC), 1)), "app_settings", KeyBackups.key(c.uuidString))
        try p.storage.keys.savePending("0F0F0F0F0F0F", for: c)
        let before = try snapshot(p)
        let prepared = try staged(p)
        XCTAssertThrowsError(try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_replace_owner_key_unsaved")
        }
        // Planned before the key went pending, applied after: apply refuses too.
        p.storage.keys.discardPending(for: c)
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        try p.storage.keys.savePending("0F0F0F0F0F0F", for: c)
        XCTAssertThrowsError(try AppBackup.apply(p.storage, plan)) { XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_replace_owner_key_unsaved") }
        XCTAssertEqual(try snapshot(p), before)
        // Equal to the saved key: allowed, and both go with the scooter.
        try p.storage.keys.savePending(keyC, for: c)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertNil(p.storage.keys.keyText(for: c)); XCTAssertNil(p.storage.keys.pendingKeyText(for: c))
    }

    /// A death mid-Add on a phone whose scooter has a pending key: the rollback leaves the pending key where it was.
    func testRollbackKeepsAPendingKey() throws {
        let p = try phone("pending-death")
        let c = try withScooterC(p)
        try p.storage.keys.savePending("0F0F0F0F0F0F", for: c)
        let before = try snapshot(p)
        let prepared = try staged(p)
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
        let died = DispatchSemaphore(value: 0)
        p.storage.boundary = { b in if b == "scooters" { died.signal(); while true { sleep(3600) } } }
        Thread { try? AppBackup.apply(p.storage, plan) }.start()
        died.wait()
        let q = try reopen(p, "pending-death")
        try BackupRecovery.atLaunch(q.storage, rides: q.storage.rides)
        XCTAssertEqual(q.storage.keys.pendingKeyText(for: c), "0F0F0F0F0F0F")
        XCTAssertEqual(try snapshot(q), before)
    }

    /// Replace everything with a keyless copy of a scooter this phone holds a key for: the key stays (the iPhone keeps it;
    /// Android would drop it once the owner-key rule allowed the Replace). Pinned; proposed for the differences list.
    func testReplaceWithAKeylessCopyKeepsTheKey() throws {
        let p = try phone("keyless")
        let b = UUID(uuidString: B)!
        try p.storage.keys.save("0B0B0B0B0B0B", for: b)
        p.storage.scooters.put(SavedScooter(id: b, name: "Spare", hardwareAddress: "02:00:00:00:00:B0", serial: "SERIAL-B"))
        UserDefaultsPrefStorage(p.defaults).set(.string(KeyBackups.value(KeyBackups.fingerprint(B, "0B0B0B0B0B0B"), 1)), "app_settings", KeyBackups.key(B))
        let prepared = try staged(p)
        XCTAssertEqual(prepared.profiles.first { $0.id == B }?.identity, "", "the backup holds B without a key")
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertEqual(p.storage.keys.keyText(for: b), "0B0B0B0B0B0B")
    }

    /// name_default both ways. Restored: Android's own name becomes the iPhone's empty name where the iPhone can name the
    /// model (the advertised model id, or the owner's model answer, F3), and stays where it can't. Written: an
    /// empty name goes as the model's name when the iPhone knows it, else Android's literal default, with the flag; a name
    /// Android chose that the iPhone keeps as text goes back with its flag (#724 r1 F17); a typed name goes as typed, never
    /// with a stale flag.
    func testDefaultNameBothWays() throws {
        let p = try phone("names")
        let C = "C0000000-0000-4000-8000-00000000000C", E = "E0000000-0000-4000-8000-00000000000E"
        var prefs = try p.storage.preferences()
        var profiles = prefs["profiles"] ?? OrderedMap()
        profiles.put("items", .string("[{\"id\":\"\(A)\",\"name\":\"UT5 MAX\",\"identity\":\"\",\"role\":0,\"mac\":\"02:00:00:00:00:A0\",\"serial\":\"\",\"pid_advertised\":\"25382\",\"name_default\":true},"
            + "{\"id\":\"\(B)\",\"name\":\"Spare\",\"identity\":\"\",\"role\":0,\"mac\":\"02:00:00:00:00:B0\",\"serial\":\"\",\"name_default\":false},"
            + "{\"id\":\"\(C)\",\"name\":\"GT5 Max\",\"identity\":\"\",\"role\":0,\"mac\":\"02:00:00:00:00:C0\",\"serial\":\"\",\"owner_model\":\"GT5 Max\",\"name_default\":true},"
            + "{\"id\":\"\(E)\",\"name\":\"Scooter\",\"identity\":\"\",\"role\":0,\"mac\":\"02:00:00:00:00:E0\",\"serial\":\"\",\"name_default\":true}]"))
        prefs.put("profiles", profiles)
        try p.storage.setPreferences(prefs)
        XCTAssertFalse(p.storage.scooters.scooters[0].modelName.isEmpty, "the iPhone names 25382 itself")
        XCTAssertEqual(p.storage.scooters.scooters.map(\.name), ["", "Spare", "", ""], "Android's default \"Scooter\" is the empty name, shown translated")
        XCTAssertEqual(p.storage.scooters.scooters[2].ownerModel, "GT5 Max", "the owner's answer is on the scooter")
        XCTAssertEqual(p.storage.scooters.scooters[2].modelName, "GT5 Max", "and names it")
        func items() throws -> [[String: Any]] { try JSONSerialization.jsonObject(with: Data(try p.storage.profileItems().utf8)) as! [[String: Any]] }
        XCTAssertEqual(try items()[0]["name"] as? String, p.storage.scooters.scooters[0].modelName); XCTAssertEqual(try items()[0]["name_default"] as? Bool, true)
        XCTAssertEqual(try items()[1]["name"] as? String, "Spare"); XCTAssertEqual(try items()[1]["name_default"] as? Bool, false)
        XCTAssertEqual(try items()[2]["name"] as? String, "GT5 Max"); XCTAssertEqual(try items()[2]["name_default"] as? Bool, true)
        XCTAssertEqual(try items()[2]["owner_model"] as? String, "GT5 Max")
        XCTAssertNil(try items()[0]["owner_model"], "no answer, no field (ScooterProfiles.save)")
        XCTAssertEqual(try items()[3]["name"] as? String, "Scooter"); XCTAssertEqual(try items()[3]["name_default"] as? Bool, true)
        // An unnamed scooter whose model the iPhone doesn't know: Android's literal default.
        let d = UUID(uuidString: "D0000000-0000-4000-8000-00000000000D")!
        p.storage.scooters.put(SavedScooter(id: d, name: "", hardwareAddress: "02:00:00:00:00:D0"))
        XCTAssertEqual(try items()[4]["name"] as? String, "Scooter"); XCTAssertEqual(try items()[4]["name_default"] as? Bool, true)
        // Named on the iPhone after the restore (AppModel.add with a typed name calls nameTyped): the flag doesn't travel.
        for id in [A, C] {
            var s = p.storage.scooters.scooter(UUID(uuidString: id)!)!
            s.name = "Commuter"; p.storage.scooters.put(s)
            AppBackupStorage.nameTyped(defaults: p.defaults, s.id)
        }
        XCTAssertEqual(try items()[0]["name"] as? String, "Commuter"); XCTAssertEqual(try items()[0]["name_default"] as? Bool, false)
        XCTAssertEqual(try items()[2]["name"] as? String, "Commuter"); XCTAssertEqual(try items()[2]["name_default"] as? Bool, false)
    }

    /// The owner's model answer (F3) under Android's field, owner_model: written from the scooter once, read back onto it,
    /// a restore without it clears it, a stale copy among the profile's other fields never comes back, and an answer an
    /// earlier restore left there moves onto the scooter once at start (liftOwnerModels).
    func testOwnerModelRoundTrips() throws {
        let p = try phone("owner-model")
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        p.storage.scooters.put(SavedScooter(id: c, name: "", hardwareAddress: "02:00:00:00:00:C0", advertisedPid: "39991", ownerModel: "GT5 Max"))
        func items() throws -> [[String: Any]] { try JSONSerialization.jsonObject(with: Data(try p.storage.profileItems().utf8)) as! [[String: Any]] }
        XCTAssertEqual(try items()[0]["owner_model"] as? String, "GT5 Max")
        XCTAssertEqual(try items()[0]["name"] as? String, "GT5 Max", "an unnamed scooter goes by its answer, flagged")
        XCTAssertEqual(try items()[0]["name_default"] as? Bool, true)
        // Back up, then restore that backup: the answer comes back.
        let prefs = try p.storage.preferences()
        var s = p.storage.scooters.scooter(c)!; s.ownerModel = ""; p.storage.scooters.put(s)
        try p.storage.setPreferences(prefs)
        XCTAssertEqual(p.storage.scooters.scooter(c)?.ownerModel, "GT5 Max")
        XCTAssertEqual(p.storage.scooters.scooter(c)?.name, "", "Android's default name, the answer's")
        // The answer never sits among the extras too: clearing it on the scooter leaves no field to write.
        s = p.storage.scooters.scooter(c)!; s.ownerModel = ""; p.storage.scooters.put(s)
        XCTAssertNil(try items()[0]["owner_model"])
        // A restore whose profile has no answer clears the phone's.
        s.ownerModel = "UT3 Max"; p.storage.scooters.put(s)
        var without = try p.storage.preferences()
        var profiles = without["profiles"]!
        profiles.put("items", .string("[{\"id\":\"\(c.uuidString)\",\"name\":\"Mine\",\"identity\":\"\",\"role\":0,\"mac\":\"02:00:00:00:00:C0\",\"serial\":\"\",\"pid_advertised\":\"39991\"}]"))
        without.put("profiles", profiles)
        try p.storage.setPreferences(without)
        XCTAssertEqual(p.storage.scooters.scooter(c)?.ownerModel, "")
        // An earlier build's restore left the answer among the extras: lifted once, onto a scooter without one.
        p.defaults.set([c.uuidString: "{\"role\":0,\"owner_model\":\"GT5 Max\",\"key_route\":\"typed\"}"], forKey: AppBackupStorage.EXTRAS)
        AppBackupStorage.liftOwnerModels(defaults: p.defaults, scooters: p.storage.scooters)
        XCTAssertEqual(p.storage.scooters.scooter(c)?.ownerModel, "GT5 Max")
        XCTAssertFalse((p.defaults.dictionary(forKey: AppBackupStorage.EXTRAS)?[c.uuidString] as? String ?? "").contains("owner_model"))
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: p.defaults, c), "typed", "the other fields stay")
        XCTAssertEqual(try items().compactMap { $0["owner_model"] as? String }, ["GT5 Max"], "written once")
        // A scooter that already has its own answer keeps it.
        p.defaults.set([c.uuidString: "{\"owner_model\":\"UT3 Max\"}"], forKey: AppBackupStorage.EXTRAS)
        AppBackupStorage.liftOwnerModels(defaults: p.defaults, scooters: p.storage.scooters)
        XCTAssertEqual(p.storage.scooters.scooter(c)?.ownerModel, "GT5 Max")
        XCTAssertEqual(try items()[0]["owner_model"] as? String, "GT5 Max")
        // The restored name_default flag lets the answer rename a name Android chose (rememberModel's nameDefault).
        p.defaults.set([c.uuidString: "{\"name_default\":true}"], forKey: AppBackupStorage.EXTRAS)
        XCTAssertTrue(AppBackupStorage.nameIsDefault(defaults: p.defaults, c))
        AppBackupStorage.nameTyped(defaults: p.defaults, c)
        XCTAssertFalse(AppBackupStorage.nameIsDefault(defaults: p.defaults, c))
    }

    /// #977 r1 F06: lifting an answer an earlier restore left among the extras drops a name Android chose itself
    /// (name_default), as a restore does, so the name follows the answer and later Volt's own identification; a typed
    /// name stays, and so does a default name nothing can name.
    func testLiftingTheAnswerDropsADefaultName() throws {
        let p = try phone("owner-model-lift")
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        let d = UUID(uuidString: "D0000000-0000-4000-8000-00000000000D")!
        let e = UUID(uuidString: "E0000000-0000-4000-8000-00000000000E")!
        p.storage.scooters.put(SavedScooter(id: c, name: "NAVEE scooter", hardwareAddress: "02:00:00:00:00:C0", advertisedPid: "39991"))
        p.storage.scooters.put(SavedScooter(id: d, name: "Mine", hardwareAddress: "02:00:00:00:00:D0", advertisedPid: "39991"))
        p.storage.scooters.put(SavedScooter(id: e, name: "NAVEE scooter", hardwareAddress: "02:00:00:00:00:E0", advertisedPid: "39991"))
        p.defaults.set([c.uuidString: "{\"owner_model\":\"GT5 Max\",\"name_default\":true}",
                        d.uuidString: "{\"owner_model\":\"GT5 Max\",\"name_default\":false}",
                        e.uuidString: "{\"owner_model\":\"Mystery 9\",\"name_default\":true}"], forKey: AppBackupStorage.EXTRAS)
        AppBackupStorage.liftOwnerModels(defaults: p.defaults, scooters: p.storage.scooters)
        XCTAssertEqual(p.storage.scooters.scooter(c)?.ownerModel, "GT5 Max")
        XCTAssertEqual(p.storage.scooters.scooter(c)?.name, "", "Android's own name goes: the answer names it")
        XCTAssertEqual(p.storage.scooters.scooter(c)?.modelName, "GT5 Max")
        XCTAssertEqual(p.storage.scooters.scooter(d)?.name, "Mine", "a typed name stays")
        XCTAssertEqual(p.storage.scooters.scooter(e)?.name, "NAVEE scooter", "an answer that names nothing leaves Android's name")
        // Identification later names it by the model it is, not the answer.
        var s = p.storage.scooters.scooter(c)!
        s.advertisedPid = "23452"; p.storage.scooters.put(s)
        XCTAssertEqual(p.storage.scooters.scooter(c)?.modelName, "ST3 Pro")
    }

    /// One scooter list: a scooter put through another store on the same list after the storage opened is in its
    /// backup, and a store holding an old copy never writes it back over a restored list.
    func testOneScooterList() throws {
        let p = try phone("one-list")
        let other = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: p.defaults))
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        try p.storage.keys.save(keyC, for: c)
        other.put(SavedScooter(id: c, name: "Phone UT5", hardwareAddress: "02:00:00:00:00:C0"))
        XCTAssertTrue(try BackupArchive.profiles(try p.storage.preferences()).contains { $0.id == c.uuidString && $0.identity == keyC })
        let prepared = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
        var mine = other.scooter(c)!
        mine.name = "Renamed"
        other.put(mine)
        XCTAssertEqual(Set(SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: p.defaults)).scooters.map(\.id.uuidString)), [c.uuidString, A, B])
    }

    /// The pause asks busy again once every writer has paused: a recording that started while it waited refuses, and
    /// every writer resumes.
    func testPauseAsksAgainAfterDraining() throws {
        let writers = BackupWriters()
        var recording = false, resumed = 0
        writers.register(.init(name: "rides", busy: { recording ? "service_stop_recording_first" : nil }, pause: { recording = true }, resume: { resumed += 1 }))
        XCTAssertThrowsError(try writers.pause()) { XCTAssertEqual(($0 as? BackupError)?.key, "service_stop_recording_first") }
        XCTAssertFalse(writers.paused)
        XCTAssertEqual(resumed, 1)
    }

    /// The Android version code the port implements is the manifest's: a newer Android fails this until it's raised.
    func testAndroidVersionCodeIsTheManifests() throws {
        let manifest = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../AndroidManifest.xml")
        let text = try String(contentsOf: manifest, encoding: .utf8)
        let code = try XCTUnwrap(text.range(of: #"android:versionCode="(\d+)""#, options: .regularExpression).map { String(text[$0]).filter(\.isNumber) })
        XCTAssertEqual(Int32(code), AppBackup.ANDROID_VERSION_CODE, "raise AppBackup.ANDROID_VERSION_CODE with Android's")
    }
}
