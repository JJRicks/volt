// The restore's speed rules (2.0.9, Android #1038 and #1040), on Java's staged synthetic backup (BackupTestStore.rich, as
// ios/Parity/backup-planner-v1.json holds it; runs on Linux):
// - a staged journal that already names its destination scooter is never written again (the restore plans again first);
// - Replace everything after a merge review gives back the backup's own journals, byte for byte, writing back only the
//   rides that review wrote (#1042 r1 F03: it keeps no second copy of them);
// - a ride whose START comes after the first records is read whole, as staging read it, never refused as unreadable;
// - a merge review writes no ride this phone has already, keeps one copy of each ride it writes, and is refused before
//   any write when the phone lacks the room (#1042 r1 F03).
// These use only calls the code had before the change, where each of them fails (the pull request shows it); the
// non-canonical journal's case passes before and after (the copy kept where writing back can't give the bytes).
import XCTest
@testable import VoltKit

final class RestoreSpeedRulesTests: XCTestCase {
    static let A = "a0000000-0000-4000-8000-00000000000a", B = "b0000000-0000-4000-8000-00000000000b", C = "c0000000-0000-4000-8000-00000000000c"
    var scratch: URL!
    var suites: [String] = []

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-restore-speed-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        try? FileManager.default.removeItem(at: scratch)
    }

    var golden: [String: Any] { BackupPlannerParityTests.golden }
    /// The phone that knows scooter C (variant "phone"), and Java's first request on it: A onto C, B added.
    var variant: [String: Any] { (golden["variants"] as! [[String: Any]])[0] }
    var chosen: OrderedMap<String> {
        let used = ((variant["requests"] as! [[String: Any]])[0]["used"] as! [String: String])
        var m = OrderedMap<String>()
        for (k, v) in used.sorted(by: { $0.key < $1.key }) { m.put(k, v) }
        return m
    }

    struct Journal: Equatable { let identity: String; let bytes: Data }
    /// Every staged ride and charge journal: its file's identity (device and inode) and its bytes.
    func journals(_ prepared: BackupPrepared) throws -> [String: Journal] {
        var out: [String: Journal] = [:]
        for r in prepared.rides + prepared.charges {
            let url = prepared.data.appendingPathComponent("files/" + r.path)
            out[r.path] = Journal(identity: try Durable.identity(url), bytes: try Data(contentsOf: url))
        }
        return out
    }

    /// The restore plans again before it changes anything (BackupTransaction.apply): every journal the review named for
    /// this phone's scooter stays as the review wrote it, the same file, not written a second time.
    func testPlanningAgainWritesNoJournal() throws {
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "again", scratch: scratch)
        let first = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        let reviewed = try journals(prepared)
        let moved = prepared.rides.filter { $0.profile == Self.A }
        XCTAssertFalse(moved.isEmpty)
        for r in moved { XCTAssertEqual(try BackupArchive.current(prepared.data.appendingPathComponent("files/" + r.path), false), Self.C, "the review named C") }
        let again = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        XCTAssertTrue(again.same(first))
        let after = try journals(prepared)
        for (path, j) in reviewed {
            XCTAssertEqual(after[path]?.identity, j.identity, "\(path) written again")
            XCTAssertEqual(after[path]?.bytes, j.bytes, path)
        }
        try BackupTransaction.apply(store, again, planner: VoltBackupPlanner())
        XCTAssertEqual(try store.state(), map(((variant["requests"] as! [[String: Any]])[0])["after"]), "the restore ends as Java's")
    }

    /// The app's Replace everything after a merge review of the same file (#716's gate: Add previewed, then Replace):
    /// the staged journals are the backup's own again, byte for byte (a ride the review wrote is written back for its own
    /// scooter, as the review kept no copy of it: #1042 r1 F03; one it didn't write is the very file staging wrote); and
    /// the restore installs them.
    func testReplaceAfterAMergeReviewGivesTheBackupsOwnJournals() throws {
        let p = try appPhone("replace-after-merge")
        let c = UUID(uuidString: Self.C)!
        p.storage.scooters.put(SavedScooter(id: c, name: "Phone UT5", hardwareAddress: "02:00:00:00:00:C0", serial: "SERIAL-C"))
        let prepared = try appStaged(p)
        let own = try journals(prepared)
        var choice = OrderedMap<String>()
        for d in try AppBackup.destinations(p.storage, prepared, ["rides", "charges"]) {
            choice.put(d.source, d.source == Self.A.uppercased() ? c.uuidString : BackupArchive.SKIP)
        }
        _ = try AppBackup.plan(p.storage, prepared, ["rides", "charges"], replace: false, chosen: choice)
        let reviewed = try journals(prepared)
        let onA = prepared.rides.filter { $0.profile == Self.A.uppercased() }.map(\.path)
        XCTAssertFalse(onA.isEmpty)
        for path in onA { XCTAssertNotEqual(reviewed[path]?.bytes, own[path]?.bytes, "\(path): the review named C") }
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        let back = try journals(prepared)
        for (path, j) in own {
            XCTAssertEqual(back[path]?.bytes, j.bytes, "\(path): the backup's own bytes")
            if path.hasPrefix("rides/") && !onA.contains(path) { XCTAssertEqual(back[path]?.identity, j.identity, "\(path): never written") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.directory.appendingPathComponent(BackupArchive.ORIGINALS).path), "nothing left aside")
        try AppBackup.apply(p.storage, plan)
        for path in onA {
            XCTAssertEqual(try Data(contentsOf: p.storage.files.appendingPathComponent(path)), own[path]?.bytes, "\(path) restored as the backup held it")
        }
    }

    /// A ride whose START comes after records Volt's reader skips (a journal Volt didn't write; rideStart reads only the
    /// first four records), merged onto another scooter: staging reads the whole journal and accepts it, and so does the
    /// review, which names this phone's scooter once and reads it whole again next time (Android #1040, #1038 F04).
    func testAStartPastTheFirstRecordsIsReadWhole() throws {
        var id = ""
        let lateStart: (URL) throws -> Void = { data in
            let rides = data.appendingPathComponent("files/rides")
            var name = ""
            for candidate in try FileManager.default.contentsOfDirectory(atPath: rides.path).sorted() {
                let scooter: String? = try? BackupArchive.current(rides.appendingPathComponent(candidate), false)
                if scooter == Self.A { name = candidate; break }
            }
            XCTAssertFalse(name.isEmpty, "a ride on Fold UT5")
            id = String(name.dropLast(4))
            let journal = rides.appendingPathComponent(name)
            let text = String(decoding: try Data(contentsOf: journal), as: UTF8.self)
            let skipped = "2,NOTE,,0,0,,,,,,,,,,\n"
            let header: String.Index = text.firstIndex(of: "\n")!
            var edited = String(text[...header])
            edited += skipped
            edited += skipped
            edited += skipped
            edited += String(text[text.index(after: header)...])
            try Data(edited.utf8).write(to: journal)
            XCTAssertNil(BackupArchive.rideStart(journal), "START past the first four records (the case under test)")
            XCTAssertEqual(try RideArchive.inspectJournal(journal).scooterId, Self.A)
        }
        let (store, prepared) = try phone("late-start", edit: lateStart)
        let found: BackupRecording? = prepared.rides.first { (r: BackupRecording) -> Bool in r.id == id }
        let ride = try XCTUnwrap(found)
        XCTAssertTrue(ride.readable && ride.profile == Self.A, "staging reads the whole journal and accepts it")
        let staged = prepared.data.appendingPathComponent("files/" + ride.path)
        var rides = OrderedMap<String>()
        rides.put(Self.A, Self.C); rides.put(Self.B, BackupArchive.SKIP)
        let first = try BackupArchive.plan(store, prepared, ["rides"], replace: false, chosen: rides)
        XCTAssertTrue(first.additions.contains(ride.path), "the review accepts it: \(first.lines)")
        XCTAssertEqual(try RideArchive.inspectJournal(staged).scooterId, Self.C, "on this phone's scooter")
        let identity = try Durable.identity(staged)
        let again = try BackupArchive.plan(store, prepared, ["rides"], replace: false, chosen: rides)
        XCTAssertTrue(again.same(first))
        XCTAssertEqual(try Durable.identity(staged), identity, "planning again reads it whole and rewrites nothing")
        try BackupTransaction.apply(store, again, planner: VoltBackupPlanner())
        XCTAssertEqual(try RideArchive.inspectJournal(store.files.appendingPathComponent(ride.path)).scooterId, Self.C, "restored on this phone's scooter")
        // A journal no read accepts is still refused as unreadable, at the review.
        let (other, broken) = try phone("late-start-unreadable")
        let path = try XCTUnwrap(broken.rides.first { $0.profile == Self.A }).path
        try Data("not a journal\n".utf8).write(to: broken.data.appendingPathComponent("files/" + path))
        XCTAssertThrowsError(try BackupArchive.plan(other, broken, ["rides"], replace: false, chosen: rides)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_backup_contains_unreadable_ride")
        }
    }

    /// The same file opened again on a phone it was restored to (the owner's re-restore): the review writes none of the
    /// rides and charges this phone has (each compared by the digest its journal would have), keeps nothing aside, and
    /// counts them as already here; the restore then changes nothing (#1042 r1 F03).
    func testAMergeReviewWritesNoRideThisPhoneHas() throws {
        let (store, first) = try BackupPlannerParityTests.phone(variant, "here", scratch: scratch)
        try BackupTransaction.apply(store, try BackupArchive.plan(store, first, BackupArchive.CATEGORIES, replace: false, chosen: chosen), planner: VoltBackupPlanner())
        let restored = try store.state()
        let prepared = try stagedAgain(store, "00000000-0000-4000-8000-0000000000aa")
        let own = try journals(prepared)
        XCTAssertTrue(prepared.rides.contains { $0.profile == Self.A }, "rides on Fold UT5, which this phone has as C")
        let plan = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        for (path, j) in own {
            XCTAssertEqual(try Durable.identity(prepared.data.appendingPathComponent("files/" + path)), j.identity, "\(path) written: this phone has it")
            XCTAssertEqual(try Data(contentsOf: prepared.data.appendingPathComponent("files/" + path)), j.bytes, path)
        }
        XCTAssertEqual(aside(prepared), [:], "nothing kept aside")
        XCTAssertTrue(plan.lines.contains("Rides: 0 new · 3 already here · 0 kept here"), "\(plan.lines)")
        XCTAssertTrue(plan.lines.contains("Charges: 0 new · 2 already here · 0 kept here"), "\(plan.lines)")
        XCTAssertTrue(plan.additions.isEmpty)
        try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())
        XCTAssertEqual(try store.state(), restored, "nothing changed")
    }

    /// A first merge review onto this phone's scooter writes each moved ride once, in place: no second copy is kept
    /// (writing one back for its own scooter gives the backup's bytes), only each moved charge's small copy; Replace
    /// everything afterwards still installs the backup's own bytes (#1042 r1 F03).
    func testAFirstMergeReviewKeepsOneCopyOfEachRide() throws {
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "one-copy", scratch: scratch)
        let own = try journals(prepared)
        let before = bytes(prepared.directory)
        _ = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        let onA = prepared.rides.filter { $0.profile == Self.A }.map(\.path)
        XCTAssertEqual(onA.count, 2)
        for path in onA { XCTAssertEqual(try BackupArchive.current(prepared.data.appendingPathComponent("files/" + path), false), Self.C, path) }
        let kept = aside(prepared)
        XCTAssertEqual(kept.filter { $0.key.hasPrefix("rides/") && $0.value > 0 }, [:], "no ride kept twice")
        let charges = prepared.charges.filter { $0.profile == Self.A }.map { Int64(own[$0.path]!.bytes.count) }.reduce(0, +)
        XCTAssertLessThanOrEqual(bytes(prepared.directory) - before, charges, "the stage grew by the moved charges' copies at most")
        let replace = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        for (path, j) in try journals(prepared) { XCTAssertEqual(j.bytes, own[path]?.bytes, "\(path): the backup's own bytes") }
        try BackupTransaction.apply(store, replace, planner: VoltBackupPlanner())
        for path in onA { XCTAssertEqual(try Data(contentsOf: store.files.appendingPathComponent(path)), own[path]?.bytes, "\(path) installed as the backup held it") }
    }

    /// Too little free space for the review's writes: refused with the restore's own words before any journal is
    /// written or kept aside; with room, the same review and restore go through (#1042 r1 F03).
    func testAReviewWithoutRoomIsRefusedBeforeAnyWrite() throws {
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "no-room", scratch: scratch)
        let own = try journals(prepared)
        store.usable = BackupTransaction.MARGIN
        XCTAssertThrowsError(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)) {
            XCTAssertEqual(($0 as? BackupError)?.code, .noSpace); XCTAssertEqual(($0 as? BackupError)?.english, "Not enough free storage")
        }
        XCTAssertEqual(try journals(prepared), own, "no journal written")
        XCTAssertEqual(aside(prepared), [:], "nothing kept aside")
        store.usable = .max
        let plan = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())
        XCTAssertEqual(try store.state(), map(((variant["requests"] as! [[String: Any]])[0])["after"]), "the restore ends as Java's")
    }

    /// A journal whose bytes aren't its records as Volt writes them (a field quoted that needn't be): writing it back
    /// couldn't give them, so the review keeps it aside, and Replace everything installs it byte for byte.
    func testAJournalVoltDidntWriteIsKeptAside() throws {
        var path = ""
        let quoted: (URL) throws -> Void = { data in
            let rides = data.appendingPathComponent("files/rides")
            for name in try FileManager.default.contentsOfDirectory(atPath: rides.path).sorted() {
                let journal = rides.appendingPathComponent(name)
                guard (try? BackupArchive.current(journal, false)) == Self.A else { continue }
                path = "rides/" + name
                var lines = String(decoding: try Data(contentsOf: journal), as: UTF8.self).components(separatedBy: "\n")
                let start = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("1,START,") })
                var fields = lines[start].components(separatedBy: ",")
                fields[8] = "\"quoted label\""
                lines[start] = fields.joined(separator: ",")
                try Data(lines.joined(separator: "\n").utf8).write(to: journal)
                return
            }
        }
        let (store, prepared) = try phone("quoted", edit: quoted)
        XCTAssertFalse(path.isEmpty)
        let own = try Data(contentsOf: prepared.data.appendingPathComponent("files/" + path))
        _ = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        XCTAssertEqual(try BackupArchive.current(prepared.data.appendingPathComponent("files/" + path), false), Self.C)
        XCTAssertEqual(aside(prepared)[path], Int64(own.count), "kept aside as the backup held it")
        let replace = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        XCTAssertEqual(try Data(contentsOf: prepared.data.appendingPathComponent("files/" + path)), own)
        try BackupTransaction.apply(store, replace, planner: VoltBackupPlanner())
        XCTAssertEqual(try Data(contentsOf: store.files.appendingPathComponent(path)), own, "installed byte for byte")
    }

    /// Every file a stage keeps aside, by its path below the kept folder, with its size.
    func aside(_ prepared: BackupPrepared) -> [String: Int64] {
        var out: [String: Int64] = [:]
        let root = prepared.directory.appendingPathComponent(BackupArchive.ORIGINALS)
        for folder in ["rides", "charge-recordings"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? [] {
                out[folder + "/" + name] = BackupArchive.size(root.appendingPathComponent(folder + "/" + name))
            }
        }
        return out
    }
    /// Every file's bytes below a folder.
    func bytes(_ folder: URL) -> Int64 {
        var n: Int64 = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let url = folder.appendingPathComponent(name)
            n += BackupTransaction.isDirectory(url) ? bytes(url) : max(0, BackupArchive.size(url))
        }
        return n
    }

    // MARK: phones

    /// Java's staged copy once more in this store's work folder, as the same file opened a second time.
    func stagedAgain(_ store: BackupRestoreStore, _ id: String) throws -> BackupPrepared {
        let blobs = golden["blobs"] as! [String: String]
        let directory = store.work.appendingPathComponent("stage-" + id)
        for pair in golden["staged"] as! [[String]] {
            let url = directory.appendingPathComponent(pair[0])
            if pair[0].hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
        let j = golden["prepared"] as! [String: Any]
        var table = OrderedMap<BackupSource>()
        for s in j["sources"] as! [[String]] { table.put(s[0], BackupSource(id: s[0], name: s[1], serial: s[2])) }
        let prefs = try BackupPreferences.decode([UInt8](Data(base64Encoded: j["preferences"] as! String)!))
        let present = BackupArchive.CATEGORIES.filter { (j["categories"] as! [String: Int])[$0] != nil }
        let prepared = try BackupArchive.finish(store, j["kind"] as! String, directory, directory.appendingPathComponent("data"), (j["created"] as! NSNumber).int64Value,
                                                j["complete"] as! Bool, present, prefs, table, j["fileCount"] as! Int, (j["totalBytes"] as! NSNumber).int64Value)
        prepared.appVersionCode = Int32(j["appVersionCode"] as! Int)
        return prepared
    }

    func map(_ value: Any?) -> [String: String] { Dictionary(uniqueKeysWithValues: (value as! [[String]]).map { ($0[0], $0[1]) }) }

    /// Variant "phone" with Java's staged folder, `edit` run on its data folder before staging reads it.
    func phone(_ name: String, edit: ((URL) throws -> Void)? = nil) throws -> (BackupRestoreStore, BackupPrepared) {
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, name, scratch: scratch)
        guard let edit else { return (store, prepared) }
        try edit(prepared.data)
        var table = OrderedMap<BackupSource>()
        for s in prepared.sources { table.put(s.id, s) }
        let again = try BackupArchive.finish(store, prepared.kind, prepared.directory, prepared.data, prepared.createdAtMs, prepared.complete,
                                             prepared.categories.keys, prepared.preferences, table, prepared.fileCount, prepared.totalBytes)
        return (store, again)
    }

    struct AppPhone { let storage: AppBackupStorage }
    func appPhone(_ name: String) throws -> AppPhone {
        let suite = "volt-restore-speed-" + UUID().uuidString
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let storage = try AppBackupStorage(root: scratch.appendingPathComponent(name), defaults: defaults,
                                           scooters: SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults)),
                                           secrets: InMemorySecretBackend(), versionCode: 36, history: FixtureHistoryDatabase(), layouts: FixtureLayoutReader())
        return AppPhone(storage: storage)
    }
    /// Java's staged copy in this phone's work folder, read and brought to the iPhone's spelling (AppBackup.stage's way).
    func appStaged(_ p: AppPhone) throws -> BackupPrepared {
        let blobs = golden["blobs"] as! [String: String]
        let directory = p.storage.work.appendingPathComponent("stage-00000000-0000-4000-8000-0000000000ff")
        for pair in golden["staged"] as! [[String]] {
            let url = directory.appendingPathComponent(pair[0])
            if pair[0].hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
        let j = golden["prepared"] as! [String: Any]
        var table = OrderedMap<BackupSource>()
        for s in j["sources"] as! [[String]] { table.put(s[0], BackupSource(id: s[0], name: s[1], serial: s[2])) }
        let prefs = try BackupPreferences.decode([UInt8](Data(base64Encoded: j["preferences"] as! String)!))
        let present = BackupArchive.CATEGORIES.filter { (j["categories"] as! [String: Int])[$0] != nil }
        let prepared = try BackupArchive.finish(p.storage, "v2", directory, directory.appendingPathComponent("data"), (j["created"] as! NSNumber).int64Value,
                                                true, present, prefs, table, j["fileCount"] as! Int, (j["totalBytes"] as! NSNumber).int64Value)
        prepared.appVersionCode = Int32(j["appVersionCode"] as! Int)
        return try AppBackup.canonicalize(p.storage, prepared)
    }
}
