// Replays ios/Parity/backup-restore-v1.json (tests/ParityExportBackupPlan.java): the restore transaction on the iPhone
// leaves the same files, settings and records as Volt's Java, after success, after an error at every boundary, and
// after a process death at every boundary (the thread is abandoned mid-restore; recovery reopens from disk). Java's own
// on-disk trees at each death are recovered here too, and Swift's trees at each death equal Java's. Runs on Linux
// (no encryption involved: everything starts from staged, decrypted folders).
import XCTest
@testable import VoltKit

final class BackupRestoreParityTests: XCTestCase {
    static var golden: [String: Any] = try! Parity.load("backup-restore-v1.json")
    var json: [String: Any] { Self.golden }
    var blobs: [String: String] { json["blobs"] as! [String: String] }
    var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-restore-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        _ = try? Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: ["-R", "u+rwx", scratch.path]).waitUntilExit()
        try? FileManager.default.removeItem(at: scratch)
    }

    var cases: [[String: Any]] { json["cases"] as! [[String: Any]] }
    func pairs(_ value: Any?) -> [[String]] { value as! [[String]] }
    func map(_ value: Any?) -> [String: String] { Dictionary(uniqueKeysWithValues: pairs(value).map { ($0[0], $0[1]) }) }

    /// A phone from the golden file, with the case's staged folder in its work folder, and Java's plan.
    func phone(_ item: [String: Any], _ name: String) throws -> (BackupRestoreStore, BackupPlan) {
        let store = try BackupRestoreStore(scratch.appendingPathComponent(name))
        try store.materialise(pairs(json["phone"]), blobs: blobs)
        let directory = store.work.appendingPathComponent("stage-" + BackupRestoreStore.stageId)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for pair in pairs(item["staged"]) {
            let url = directory.appendingPathComponent(pair[0])
            if pair[0].hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
        let prepared = BackupPrepared(kind: "v2", directory: directory, data: directory.appendingPathComponent("data"), created: 1, complete: true,
                                      categories: OrderedMap(), sources: [], preferences: BackupPrefs(), profiles: [], rides: [], charges: [], orphans: [],
                                      history: [], files: 0, bytes: 0)
        let p = item["plan"] as! [String: Any]
        var mapping = OrderedMap<String>(), historyMapping = OrderedMap<String>()
        for (k, v) in (p["mapping"] as! [String: String]).sorted(by: { $0.key < $1.key }) { mapping.put(k, v) }
        for (k, v) in (p["historyMapping"] as! [String: String]).sorted(by: { $0.key < $1.key }) { historyMapping.put(k, v) }
        let plan = BackupPlan(prepared: prepared, categories: p["categories"] as! [String], replace: p["replace"] as! Bool, mapping: mapping,
                              historyMapping: historyMapping, additions: p["additions"] as! [String], lines: p["lines"] as! [String],
                              preferences: try BackupPreferences.decode([UInt8](Data(base64Encoded: p["preferences"] as! String)!), subset: true),
                              history: p["history"] as! Bool)
        return (store, plan)
    }
    func boundaries(_ store: BackupRestoreStore) -> [String] { store.events.filter { !$0.hasPrefix("sync:") && !$0.hasPrefix("prefs:") } }
    func deathPoints(_ item: [String: Any]) -> [String] { (item["deaths"] as! [[String: Any]]).map { $0["point"] as! String } }

    // MARK: - success

    func testRestoreLeavesJavasData() throws {
        XCTAssertEqual(cases.count, 2)
        for item in cases {
            let mode = item["mode"] as! String
            let (store, plan) = try phone(item, "ok-" + mode)
            XCTAssertEqual(try store.state(), map(item["before"]), mode)
            try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan))
            XCTAssertEqual(boundaries(store), item["boundaries"] as! [String], mode)
            XCTAssertEqual(try store.state(), map(item["after"]), "\(mode): the restored data differs from Java's")
            XCTAssertFalse(BackupTransaction.needsRecovery(store), mode)
            XCTAssertTrue(plan.prepared.consumed)
            XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan)), "an applied review cannot replay")
        }
    }

    // MARK: - an error at every boundary

    func testErrorAtEveryBoundaryKeepsThePreviousData() throws {
        var count = 0
        for item in cases {
            let mode = item["mode"] as! String
            for point in deathPoints(item) {
                let (store, plan) = try phone(item, "fail-\(mode)-\(count)"); count += 1
                if point.hasPrefix("prefs:") { store.failPrefsAt = String(point.dropFirst(6)) } else { store.failStep = point }
                XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan)), "\(mode) \(point)")
                XCTAssertEqual(try store.state(), map(item["before"]), "\(mode) error at \(point) rolls back")
                XCTAssertFalse(FileManager.default.fileExists(atPath: store.work.appendingPathComponent("transaction").path), "\(mode) \(point)")
                try BackupArchive.discard(store, plan.prepared)
                XCTAssertFalse(BackupTransaction.needsRecovery(store), "\(mode) \(point) leaves no private data once dismissed")
            }
        }
        XCTAssertEqual(count, 33)
    }

    // MARK: - a process death at every boundary

    /// The restore's thread stops at the boundary for good (no catch, no defer, no clean-up). The folder left on disk is
    /// Java's own at that boundary, and a new process's recovery brings back the previous data, repeatably.
    func testDeathAtEveryBoundaryRecovers() throws {
        var count = 0
        for item in cases {
            let mode = item["mode"] as! String
            for death in item["deaths"] as! [[String: Any]] {
                let point = death["point"] as! String
                let (store, plan) = try phone(item, "death-\(mode)-\(count)"); count += 1
                if point.hasPrefix("prefs:") { store.crashPrefsAt = String(point.dropFirst(6)) } else { store.crashStep = point }
                let planner = GoldenPlanner(plan)
                guard case .died = store.run({ try BackupTransaction.apply(store, plan, planner: planner) }) else { XCTFail("\(mode) \(point): no death"); continue }
                XCTAssertEqual(try store.tree(), map(death["tree"]), "\(mode) death at \(point): the folder left differs from Java's")
                let reopened = try BackupRestoreStore(store.root)
                XCTAssertEqual(try BackupTransaction.recover(reopened), death["recovered"] as! Bool, "\(mode) \(point): rolled back")
                XCTAssertEqual(try reopened.state(), map(item["before"]), "\(mode) death at \(point) recovers the previous data")
                XCTAssertFalse(try BackupTransaction.recover(reopened), "\(mode) \(point): recovery is complete")
                XCTAssertFalse(BackupTransaction.needsRecovery(reopened))
            }
        }
        XCTAssertEqual(count, 33)
    }

    /// Mixed states: the folder Java's restore left at each death, recovered by Swift, ends where Java's recovery ended.
    func testJavasDeathTreesRecoverHere() throws {
        var count = 0
        for item in cases {
            let mode = item["mode"] as! String
            for death in item["deaths"] as! [[String: Any]] {
                let store = try BackupRestoreStore(scratch.appendingPathComponent("mixed-\(count)")); count += 1
                try store.materialise(pairs(death["tree"]), blobs: blobs)
                try fillIdentities(store.work.appendingPathComponent("transaction/additions.bin"), live: store.files,
                                   staged: store.work.appendingPathComponent("transaction/incoming/data/files"))
                XCTAssertEqual(try BackupTransaction.recover(store), death["recovered"] as! Bool, "\(mode) \(death["point"]!)")
                XCTAssertEqual(try store.state(), map(item["before"]), "\(mode) Java's tree at \(death["point"]!) recovers to the previous data")
                XCTAssertFalse(BackupTransaction.needsRecovery(store))
            }
        }
        XCTAssertEqual(count, 33)
    }
    /// The golden trees hold "path:<path>" where Java wrote its own files' identities: write this disk's identities of
    /// the same files (installed below `live`, else still staged).
    func fillIdentities(_ record: URL, live: URL, staged: URL) throws {
        guard FileManager.default.fileExists(atPath: record.path) else { return }
        var input = JavaDataReader([UInt8](try Data(contentsOf: record))), out = JavaDataWriter()
        let count = try input.readInt(); out.writeInt(count)
        for _ in 0..<count {
            let path = try input.readUTF(); _ = try input.readUTF()
            let installed = live.appendingPathComponent(path)
            let file = FileManager.default.fileExists(atPath: installed.path) ? installed : staged.appendingPathComponent(path)
            try out.writeUTF(path); try out.writeUTF(try Durable.identity(file))
        }
        try Data(out.bytes).write(to: record)
    }

    /// Recovery itself dies at each of its folder flushes and settings commits, then runs again: same end.
    func testRecoveryInterruptedAnywhereEndsTheSame() throws {
        var interruptions = 0
        for item in cases {
            let mode = item["mode"] as! String
            for death in (item["deaths"] as! [[String: Any]]) where death["recovered"] as! Bool {
                let point = death["point"] as! String
                let store = try BackupRestoreStore(scratch.appendingPathComponent("again-\(mode)-\(interruptions)"))
                try store.materialise(pairs(death["tree"]), blobs: blobs)
                try fillIdentities(store.work.appendingPathComponent("transaction/additions.bin"), live: store.files,
                                   staged: store.work.appendingPathComponent("transaction/incoming/data/files"))
                var n = 1
                while true {
                    let attempt = try BackupRestoreStore(store.root)
                    attempt.crashAtSync = n
                    if case .died = attempt.run({ try BackupTransaction.recover(attempt) }) { interruptions += 1; n += 1; continue }
                    break
                }
                for namespace in BackupPreferences.namespaces {
                    let attempt = try BackupRestoreStore(store.root)
                    attempt.crashPrefsAt = namespace
                    if case .died = attempt.run({ try BackupTransaction.recover(attempt) }) { interruptions += 1 }
                }
                let last = try BackupRestoreStore(store.root)
                _ = try BackupTransaction.recover(last)
                XCTAssertEqual(try last.state(), map(item["before"]), "\(mode) \(point): interrupted recoveries end at the previous data")
                XCTAssertFalse(BackupTransaction.needsRecovery(last))
            }
        }
        XCTAssertGreaterThan(interruptions, 100)
        print("BackupRestoreParityTests: recovery interrupted \(interruptions) times")
    }

    // MARK: - the phone locks mid-restore

    /// The staged and snapshot files become unreadable at a boundary (FileProtectionType.completeUnlessOpen on a
    /// locked phone: closed files can't be opened; new ones can still be made). The restore either finishes, or fails
    /// and rolls back; when the rollback itself can't read its snapshot, the record stays and launch recovery, once the
    /// phone is unlocked, brings back the previous data. Never between.
    func testLockedPhoneEndsWholeEitherWay() throws {
        try XCTSkipIf(getuid() == 0, "root reads mode-000 files")
        var finished = 0, rolledBack = 0, deferred = 0
        for item in cases {
            let mode = item["mode"] as! String
            let points = deathPoints(item).filter { !$0.hasPrefix("prefs:") }
            // Each boundary twice: locked there and left to finish; locked there and then failing at commit, so the
            // rollback has to read a snapshot the lock made unreadable.
            for (point, failAtCommit) in points.map({ ($0, false) }) + points.prefix(while: { $0 != "commit" }).map({ ($0, true) }) {
                let (store, plan) = try phone(item, "lock-\(mode)-\(finished + rolledBack + deferred)")
                final class Locking: BackupRestoreStore {
                    var lockAt: String?
                    override func step(_ boundary: String) throws { try super.step(boundary); if boundary == lockAt { lock(work) } }
                    func lock(_ folder: URL) {
                        guard let walker = FileManager.default.enumerator(atPath: folder.path) else { return }
                        for case let path as String in walker {
                            let url = folder.appendingPathComponent(path)
                            if !BackupTransaction.isDirectory(url) { chmod(url.path, 0) }
                        }
                    }
                }
                let locking = try Locking(store.root)
                locking.lockAt = point
                if failAtCommit { locking.failStep = "commit" }
                let result = Result { try BackupTransaction.apply(locking, plan, planner: GoldenPlanner(plan)) }
                _ = try Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: ["-R", "u+rw", store.root.path]).waitUntilExit()
                let reopened = try BackupRestoreStore(store.root)
                switch result {
                case .success:
                    finished += 1
                    XCTAssertFalse(failAtCommit, "\(mode) locked at \(point): a failed commit never finishes")
                    XCTAssertEqual(try reopened.state(), map(item["after"]), "\(mode) locked at \(point): finished whole")
                case .failure:
                    if BackupTransaction.needsRecovery(reopened) && FileManager.default.fileExists(atPath: reopened.work.appendingPathComponent("transaction").path) { deferred += 1 } else { rolledBack += 1 }
                    _ = try BackupTransaction.recover(reopened)
                    XCTAssertEqual(try reopened.state(), map(item["before"]), "\(mode) locked at \(point): the previous data, after launch recovery")
                }
            }
        }
        print("BackupRestoreParityTests: locked phone: \(finished) finished, \(rolledBack) rolled back, \(deferred) left for launch recovery")
        XCTAssertGreaterThan(finished + rolledBack + deferred, 40)
        XCTAssertGreaterThan(rolledBack + deferred, 10, "the failing half reaches rollback")
    }

    // MARK: - refusals before anything is touched

    func testRefusedBeforeAnyChange() throws {
        let item = cases[0]
        // Too little free space: NO_SPACE, nothing written, the review kept.
        var (store, plan) = try phone(item, "space")
        store.usable = BackupTransaction.MARGIN
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan))) {
            XCTAssertEqual(($0 as? BackupError)?.code, .noSpace); XCTAssertEqual(($0 as? BackupError)?.english, "Not enough free storage")
        }
        XCTAssertEqual(try store.state(), map(item["before"])); XCTAssertFalse(plan.prepared.consumed)
        store.usable = .max
        try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan))
        XCTAssertEqual(try store.state(), map(item["after"]), "the same review applies once space is free")
        // Saved data changed since the review: CHANGED, nothing applied.
        (store, plan) = try phone(item, "changed")
        let planner = GoldenPlanner(plan); planner.changed = true
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: planner)) {
            XCTAssertEqual(($0 as? BackupError)?.code, .changed); XCTAssertEqual(($0 as? BackupError)?.english, "Saved data changed. Review again.")
        }
        XCTAssertEqual(try store.state(), map(item["before"]))
        XCTAssertThrowsError(try BackupTransaction.apply(store, nil, planner: planner), "no restore without a review")
        // A transaction already there (another restore, or one left by a death): refused before anything changes.
        try FileManager.default.createDirectory(at: store.work.appendingPathComponent("transaction"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan))) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_reopen_volt_finish_recovering")
        }
        XCTAssertEqual(try store.state(), map(item["before"]))
        // An open history database (a writer still running).
        try FileManager.default.removeItem(at: store.work.appendingPathComponent("transaction"))
        try Data("x".utf8).write(to: URL(fileURLWithPath: store.database.path + "-wal"))
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan))) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_history_still_open_close")
        }
    }

    func testCleanupFailureAndFailingRollbackAndFlushes() throws {
        let item = cases[0]
        // A committed restore whose clean-up fails keeps its record; launch removes it without rolling back.
        var (store, plan) = try phone(item, "cleanup")
        store.failStep = "cleanup"
        try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan))
        XCTAssertTrue(BackupTransaction.needsRecovery(store))
        XCTAssertFalse(try BackupTransaction.recover(store))
        XCTAssertEqual(try store.state(), map(item["after"]))
        // A rollback that keeps failing keeps the snapshot; a later launch finishes it.
        (store, plan) = try phone(item, "failing-rollback")
        store.failPrefsAlways = true
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.work.appendingPathComponent("transaction/previous/prefs.bin").path))
        XCTAssertThrowsError(try BackupTransaction.recover(store))
        store.failPrefsAlways = false
        XCTAssertTrue(try BackupTransaction.recover(store))
        XCTAssertEqual(try store.state(), map(item["before"]))
        // A folder flush that fails is never success.
        for folder in ["no_backup/app-data-transfer/transaction", "files/rides", "databases", "files"] {
            (store, plan) = try phone(item, "sync-" + folder.replacingOccurrences(of: "/", with: "-"))
            store.failSync = folder
            XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan)), folder)
            try BackupArchive.discard(store, plan.prepared)
            XCTAssertEqual(try store.state(), map(item["before"]), folder)
            XCTAssertFalse(BackupTransaction.needsRecovery(store), folder)
        }
        // Unexpected files in the work folder block launch.
        try Data([1]).write(to: store.work.appendingPathComponent("surprise"))
        XCTAssertThrowsError(try BackupTransaction.recover(store))
    }

    /// Rollback removes only files whose identity is what the restore installed.
    func testUnrelatedFileAtAnAddedPathSurvives() throws {
        let item = cases[0]
        let (store, plan) = try phone(item, "unrelated")
        let first = plan.additions[0]
        store.crashStep = "move:" + first
        let planner = GoldenPlanner(plan)
        guard case .died = store.run({ try BackupTransaction.apply(store, plan, planner: planner) }) else { return XCTFail("no death") }
        let installed = store.files.appendingPathComponent(first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path), "the first addition was installed before the death")
        // A different file (new identity: made while the installed one still exists) now holds that name, as Java's test.
        let other = URL(fileURLWithPath: installed.path + ".other")
        try Data("unrelated file".utf8).write(to: other)
        XCTAssertEqual(rename(other.path, installed.path), 0)
        let reopened = try BackupRestoreStore(store.root)
        XCTAssertTrue(try BackupTransaction.recover(reopened))
        XCTAssertEqual(try String(contentsOf: installed, encoding: .utf8), "unrelated file")
    }

    /// On a file system that ignores case (the iPhone's), an added ride whose name differs only in case from one already
    /// here never replaces it: the move is refused and the restore rolls back.
    func testCaseOnlyCollisionNeverReplaces() throws {
        let item = cases[0]
        let (store, plan) = try phone(item, "case")
        let path = plan.additions.first { $0.hasPrefix("rides/") }!
        let upper = store.files.appendingPathComponent("rides/" + path.dropFirst(6).uppercased().replacingOccurrences(of: ".CSV", with: ".csv"))
        try Data("phone's own ride\n".utf8).write(to: upper)
        let caseInsensitive = FileManager.default.fileExists(atPath: store.files.appendingPathComponent(path).path)
        try XCTSkipUnless(caseInsensitive, "this file system tells case apart: no collision to test")
        let before = try store.state()
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan)))
        XCTAssertEqual(try store.state(), before)
        XCTAssertEqual(try String(contentsOf: upper, encoding: .utf8), "phone's own ride\n")
    }

    /// A transaction left by the older full restore (no scope.bin) is still rolled back by its rules.
    func testOlderFullRestoreTransactionRecovers() throws {
        let store = try BackupRestoreStore(scratch.appendingPathComponent("legacy"))
        try store.materialise(pairs(json["phone"]), blobs: blobs)
        let before = try store.state()
        let transaction = store.work.appendingPathComponent("transaction"), previous = transaction.appendingPathComponent("previous")
        // The snapshot AppDataArchive.apply takes: every recording, the database and all settings.
        for folder in ["rides", "phone-rides", "charge-recordings"] {
            let from = store.files.appendingPathComponent(folder), to = previous.appendingPathComponent("files/" + folder)
            try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: from.path)) ?? [] {
                try FileManager.default.copyItem(at: from.appendingPathComponent(name), to: to.appendingPathComponent(name))
            }
        }
        try FileManager.default.createDirectory(at: previous.appendingPathComponent("database"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: store.database, to: previous.appendingPathComponent("database/telemetry-history.db"))
        try FileManager.default.copyItem(at: store.prefsFile, to: previous.appendingPathComponent("preferences.bin"))
        try Data("active".utf8).write(to: transaction.appendingPathComponent("state"))
        // Then the live data half replaced.
        try FileManager.default.removeItem(at: store.files.appendingPathComponent("rides"))
        try store.write(BackupRestoreStore.empty())
        XCTAssertTrue(try BackupTransaction.recover(try BackupRestoreStore(store.root)))
        XCTAssertEqual(try store.state(), before)
        XCTAssertFalse(BackupTransaction.needsRecovery(store))
        // Version 1 recovery never interprets a category transaction.
        try FileManager.default.createDirectory(at: transaction, withIntermediateDirectories: true)
        try Data([1]).write(to: transaction.appendingPathComponent("scope.bin"))
        XCTAssertThrowsError(try LegacyRestore.recover(store))
    }

    // MARK: - .voltrides

    var ride: [String: Any] { json["ride"] as! [String: Any] }
    func ridePhone(_ name: String) throws -> (BackupRestoreStore, RideArchive.Prepared) {
        let store = try BackupRestoreStore(scratch.appendingPathComponent(name))
        try store.materialise(pairs(json["phone"]), blobs: blobs)
        let directory = store.rideWork.appendingPathComponent("stage-" + BackupRestoreStore.stageId)
        for pair in pairs(ride["staged"]) {
            let url = directory.appendingPathComponent(pair[0])
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
        var summaries: [RideStore.Summary] = []
        for name in BackupFiles.sortedNames(directory.appendingPathComponent("rides")) { summaries.append(try RideArchive.inspectJournal(directory.appendingPathComponent("rides/" + name))) }
        var profiles = OrderedMap<String>()
        for s in summaries { profiles.put(s.scooterId, "Saved scooter") }
        return (store, RideArchive.Prepared(directory: directory, createdAtMs: 1, bytes: 1, profiles: profiles, rides: summaries))
    }
    var rideMappings: OrderedMap<String> { var m = OrderedMap<String>(); for (k, v) in (ride["mappings"] as! [String: String]).sorted(by: { $0.key < $1.key }) { m.put(k, v) }; return m }

    func testRideRestoreMatchesJava() throws {
        let (store, prepared) = try ridePhone("ride-ok")
        XCTAssertEqual(try store.state(), map(ride["before"]))
        let plan = try RideArchive.plan(store.rides, prepared, rideMappings)
        XCTAssertEqual(Set(plan.paths), Set(ride["paths"] as! [String]))
        XCTAssertEqual([plan.added, plan.identical, plan.conflicts], [ride["added"] as! Int, ride["identical"] as! Int, ride["conflicts"] as! Int])
        try RideArchive.apply(store.rides, plan)
        XCTAssertEqual(try store.state(), map(ride["after"]), "the restored rides differ from Java's (re-associated journals included)")
        XCTAssertFalse(RideArchive.needsRecovery(store.rides))
    }

    func testRideDeathsRecoverAndJavasTreesRecoverHere() throws {
        var count = 0
        for death in ride["deaths"] as! [[String: Any]] {
            let point = death["point"] as! String
            // Swift dies at the boundary: the same folder as Java's, then recovery.
            let (store, prepared) = try ridePhone("ride-death-\(count)")
            store.crashStep = "copied:" + point
            let plan = try RideArchive.plan(store.rides, prepared, rideMappings)
            guard case .died = store.run({ try RideArchive.apply(store.rides, plan) }) else { XCTFail("no death at \(point)"); continue }
            XCTAssertEqual(try store.tree(), map(death["tree"]), "ride death at \(point): the folder left differs from Java's")
            try RideArchive.recover(try BackupRestoreStore(store.root).rides)
            XCTAssertEqual(try store.state(), map(ride["before"]), "ride death at \(point) recovers")
            // Java's tree, recovered here.
            let mixed = try BackupRestoreStore(scratch.appendingPathComponent("ride-mixed-\(count)")); count += 1
            try mixed.materialise(pairs(death["tree"]), blobs: blobs)
            try fillIdentities(mixed.rideWork.appendingPathComponent("transaction/paths.bin"), live: mixed.files,
                               staged: mixed.rideWork.appendingPathComponent("transaction/incoming"))
            try RideArchive.recover(mixed.rides)
            XCTAssertEqual(try mixed.state(), map(ride["before"]), "Java's ride tree at \(point) recovers here")
            XCTAssertFalse(RideArchive.needsRecovery(mixed.rides))
        }
        XCTAssertEqual(count, 7)
    }

    /// RideArchiveTest's apply cases: an error at every copy, failing flushes, a file appearing at a target after the
    /// review, a replayed approval, cancel and abandoned staging.
    func testRideFailuresCollisionsAndStaging() throws {
        let before = map(ride["before"])
        var count = 0
        for point in ride["boundaries"] as! [String] {
            let (store, prepared) = try ridePhone("ride-fail-\(count)"); count += 1
            store.failStep = "copied:" + point
            let plan = try RideArchive.plan(store.rides, prepared, rideMappings)
            XCTAssertThrowsError(try RideArchive.apply(store.rides, plan), point)
            XCTAssertEqual(try store.state(), before, "an error copying \(point) rolls back")
            try RideArchive.recover(store.rides)
            XCTAssertFalse(RideArchive.needsRecovery(store.rides), point)
        }
        XCTAssertEqual(count, 7)
        for folder in ["no_backup/ride-transfer/transaction", "files/rides", "files/phone-rides"] {
            let (store, prepared) = try ridePhone("ride-sync-" + folder.replacingOccurrences(of: "/", with: "-"))
            store.failSync = folder
            let plan = try RideArchive.plan(store.rides, prepared, rideMappings)
            XCTAssertThrowsError(try RideArchive.apply(store.rides, plan), folder)
            try RideArchive.recover(store.rides)
            XCTAssertEqual(try store.state(), before, "a failing flush of \(folder) rolls back")
        }
        // A file appears at an added path while the restore runs (another writer, after the first copy): refused, and
        // never deleted or overwritten, also after a death.
        final class Colliding: BackupRestoreStore {
            var at: String?, target: URL?
            override func step(_ boundary: String) throws {
                if boundary == at, let target { try Data([7, 8, 9]).write(to: target) }
                try super.step(boundary)
            }
        }
        for crash in [false, true] {
            let (plain, prepared) = try ridePhone("ride-collision-\(crash)")
            let store = try Colliding(plain.root)
            let plan = try RideArchive.plan(store.rides, prepared, rideMappings)
            let target = store.files.appendingPathComponent(plan.paths.last!)
            store.at = "copied:" + plan.paths.first!; store.target = target
            if crash {
                store.crashStep = "copied:" + plan.paths[1]
                guard case .died = store.run({ try RideArchive.apply(store.rides, plan) }) else { XCTFail("no death"); continue }
            } else {
                XCTAssertThrowsError(try RideArchive.apply(store.rides, plan))
            }
            try RideArchive.recover(try BackupRestoreStore(store.root).rides)
            XCTAssertEqual(try Data(contentsOf: target), Data([7, 8, 9]), "an unrelated target survives (crash \(crash))")
            try FileManager.default.removeItem(at: target)
            XCTAssertEqual(try store.state(), before)
        }
        // An applied approval cannot replay; cancel and startup clear private staging.
        var (store, prepared) = try ridePhone("ride-replay")
        let plan = try RideArchive.plan(store.rides, prepared, rideMappings)
        try RideArchive.apply(store.rides, plan)
        XCTAssertThrowsError(try RideArchive.apply(store.rides, plan), "consumed approval cannot replay")
        (store, prepared) = try ridePhone("ride-cancel")
        XCTAssertTrue(RideArchive.needsRecovery(store.rides), "staging is private recovery data")
        try RideArchive.discard(store.rides, prepared)
        XCTAssertFalse(RideArchive.needsRecovery(store.rides), "cancel clears private staging")
        (store, _) = try ridePhone("ride-abandoned")
        try RideArchive.recover(store.rides)
        XCTAssertFalse(RideArchive.needsRecovery(store.rides), "startup clears abandoned staging")
    }

    /// BackupTransactionTest.cancel: staging is private recovery data; startup removes staging a death left.
    func testAbandonedStagingIsRemovedAtLaunch() throws {
        let (store, plan) = try phone(cases[0], "abandoned")
        XCTAssertTrue(BackupTransaction.needsRecovery(store))
        XCTAssertTrue(BackupRecovery.needed(store, rides: store.rides))
        XCTAssertFalse(try BackupRecovery.atLaunch(store, rides: store.rides), "nothing to roll back")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.prepared.directory.path))
        XCTAssertFalse(BackupRecovery.needed(store, rides: store.rides))
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan)), "a removed staging cannot be applied")
    }

    // MARK: - durability and protection (review F06, F04, F01, F03)

    /// Records every flush and every live-protection call (the platform's own call, through a wrapper).
    final class Watch: BackupPlatform {
        let inner: BackupPlatform, root: String
        var flushed: [String: Int] = [:], live: [String] = [], platformLive: [String] = []
        init(_ inner: BackupPlatform, root: URL) { self.inner = inner; self.root = root.standardizedFileURL.path + "/" }
        func relative(_ path: String) -> String {
            let p = URL(fileURLWithPath: path).standardizedFileURL.path
            return p.hasPrefix(root) ? String(p.dropFirst(root.count)) : p
        }
        func event(_ e: Durable.Event) {
            switch e {
            case .flushed(let p): flushed[relative(p), default: 0] += 1
            case .live(let p): live.append(relative(p))
            }
        }
        func pbkdf2SHA256(password: [UInt8], salt: [UInt8], iterations: Int, length: Int) throws -> [UInt8] { try inner.pbkdf2SHA256(password: password, salt: salt, iterations: iterations, length: length) }
        func sealGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], plain: UnsafeRawBufferPointer) throws -> [UInt8] { try inner.sealGCM(key: key, nonce: nonce, aad: aad, plain: plain) }
        func openGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], sealed: [UInt8]) -> [UInt8]? { inner.openGCM(key: key, nonce: nonce, aad: aad, sealed: sealed) }
        func sha256() -> BackupHasher { inner.sha256() }
        func md5(_ bytes: [UInt8]) -> [UInt8] { inner.md5(bytes) }
        func protectPrivateFolder(_ url: URL) { inner.protectPrivateFolder(url) }
        func protectLive(_ url: URL) throws { platformLive.append(relative(url.path)); try inner.protectLive(url) }
    }
    func watching<T>(_ root: URL, _ body: (Watch) throws -> T) rethrows -> T {
        let saved = Backup.platform
        let watch = Watch(saved, root: root)
        Backup.platform = watch
        Durable.observer = { watch.event($0) }
        defer { Backup.platform = saved; Durable.observer = nil }
        return try body(watch)
    }
    func goldenFiles(_ state: [String: String], _ prefix: String) -> [String] { state.keys.filter { $0.hasPrefix(prefix) }.sorted() }

    /// Every file the transaction writes and relies on gets one full flush; every file moved into live storage gets the
    /// live class, through the platform.
    func testApplyFlushesEveryRecordAndMakesMovedFilesLive() throws {
        for item in cases {
            let mode = item["mode"] as! String
            let (store, plan) = try phone(item, "flush-" + mode)
            let stage = "no_backup/app-data-transfer/stage-" + BackupRestoreStore.stageId
            let t = "no_backup/app-data-transfer/transaction/"
            let watch = try watching(store.root) { w -> Watch in try BackupTransaction.apply(store, plan, planner: GoldenPlanner(plan)); return w }
            var expected = [stage + "/prefs.bin": 1, t + "scope.bin": 1, t + "previous/prefs.bin": 1, t + "additions.bin": 1, t + "state.tmp": 2]
            if plan.history { expected[t + "previous/database/telemetry-history.db"] = 1 }
            if plan.history && !plan.replace { expected[stage + "/merged.db"] = 1 }
            for path in goldenFiles(map(json["phone"]).filter { $0.value != "" }, "files/") where plan.replace {
                expected[t + "previous/" + path] = 1   // the snapshot of every replaced folder's file
            }
            for (path, n) in expected { XCTAssertEqual(watch.flushed[path], n, "\(mode): \(path) flushed \(watch.flushed[path] ?? 0) times") }
            XCTAssertEqual(watch.live, watch.platformLive, "every live call reaches the platform")
            for path in plan.additions { XCTAssertTrue(watch.live.contains(t + "incoming/data/files/" + path), "\(mode): \(path) made live before its move") }
            if plan.replace {
                let moved = goldenFiles(map(item["staged"]).filter { $0.value != "" }, "data/files/")
                XCTAssertFalse(moved.isEmpty, "the staged folders hold files")
                for path in moved {
                    XCTAssertTrue(watch.live.contains(t + "incoming/" + path), "\(mode): \(path) made live before its folder moved")
                }
                if plan.history { XCTAssertTrue(watch.live.contains(t + "incoming/data/database/telemetry-history.db"), mode) }
            } else if plan.history {
                XCTAssertTrue(watch.live.contains(t + "incoming/merged.db"), "\(mode): the merged database made live")
            }
            XCTAssertEqual(try store.state(), map(item["after"]), mode)
        }
    }

    /// A rollback flushes every file it puts back, and gives each the live class.
    func testRollbackFlushesAndMakesRestoredFilesLive() throws {
        let item = cases.first { ($0["mode"] as! String) == "replace" }!
        let (store, plan) = try phone(item, "rollback-flush")
        store.crashStep = "preferences"
        let planner = GoldenPlanner(plan)
        guard case .died = store.run({ try BackupTransaction.apply(store, plan, planner: planner) }) else { return XCTFail("no death") }
        let reopened = try BackupRestoreStore(store.root)
        let watch = try watching(store.root) { w -> Watch in XCTAssertTrue(try BackupTransaction.recover(reopened)); return w }
        let restored = goldenFiles(map(json["phone"]).filter { $0.value != "" }, "files/")
        XCTAssertFalse(restored.isEmpty)
        for path in restored {
            XCTAssertEqual(watch.flushed[path], 1, "\(path) flushed once as it is put back")
            XCTAssertTrue(watch.live.contains(path), "\(path) made live as it is put back")
        }
        if plan.history {
            XCTAssertEqual(watch.flushed["databases/telemetry-history.db"], 1)
            XCTAssertTrue(watch.live.contains("databases/telemetry-history.db"))
        }
        XCTAssertEqual(watch.flushed["no_backup/app-data-transfer/transaction/state.tmp"], 2, "re-armed, then committed")
        XCTAssertEqual(watch.live, watch.platformLive)
        XCTAssertEqual(try reopened.state(), map(item["before"]))
    }

    /// A marker that reads as neither state: recovery refuses and keeps everything (Java's BackupTransaction.recover
    /// throws backupEngineRestoreRecoveryRecordUnreadableKeep the same way); once the marker is readable it rolls back.
    func testUnreadableMarkerKeepsEverything() throws {
        let item = cases[0]
        let death = (item["deaths"] as! [[String: Any]]).first { ($0["point"] as! String) == "active" }!
        let store = try BackupRestoreStore(scratch.appendingPathComponent("marker"))
        try store.materialise(pairs(death["tree"]), blobs: blobs)
        try fillIdentities(store.work.appendingPathComponent("transaction/additions.bin"), live: store.files,
                           staged: store.work.appendingPathComponent("transaction/incoming/data/files"))
        let marker = store.work.appendingPathComponent("transaction/state")
        for garbage in ["", "activ", "committed\n", "ACTIVE"] {
            try Data(garbage.utf8).write(to: marker)
            let before = try store.tree()
            XCTAssertThrowsError(try BackupTransaction.recover(store)) { XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_restore_recovery_record_unreadable_keep") }
            XCTAssertEqual(try store.tree(), before, "\(garbage.debugDescription): nothing touched")
        }
        try Data("active".utf8).write(to: marker)
        XCTAssertTrue(try BackupTransaction.recover(store))
        XCTAssertEqual(try store.state(), map(item["before"]))
    }

    /// A plan whose settings namespaces are not in the registry's order still records the scope in that order, so its
    /// rollback works.
    func testPlanInAnotherNamespaceOrderRollsBack() throws {
        let item = cases[0]
        for crash in ["active", "preferences", "finish"] {
            let (store, plan) = try phone(item, "order-" + crash)
            var reordered = BackupPrefs()
            let keys = plan.preferences.keys
            XCTAssertTrue(keys.contains("profiles") && keys.contains("app_settings"))
            for name in ["profiles"] + keys.filter({ $0 != "profiles" }) { reordered.put(name, plan.preferences[name]!) }
            XCTAssertNotEqual(reordered.keys, BackupPreferences.namespaces.filter { keys.contains($0) })
            let odd = BackupPlan(prepared: plan.prepared, categories: plan.categories, replace: plan.replace, mapping: plan.mapping,
                                 historyMapping: plan.historyMapping, additions: plan.additions, lines: plan.lines, preferences: reordered, history: plan.history)
            let planner = GoldenPlanner(odd)
            if crash == "finish" {
                try BackupTransaction.apply(store, odd, planner: planner)
                XCTAssertEqual(try store.state(), map(item["after"]))
                continue
            }
            store.crashStep = crash
            guard case .died = store.run({ try BackupTransaction.apply(store, odd, planner: planner) }) else { XCTFail("no death at \(crash)"); continue }
            let reopened = try BackupRestoreStore(store.root)
            XCTAssertTrue(try BackupTransaction.recover(reopened), crash)
            XCTAssertEqual(try reopened.state(), map(item["before"]), "\(crash): rolled back")
        }
    }
}
