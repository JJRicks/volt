// The iPhone half of Android 2.0.8's #985 + #1000 (recording safety) and #989 (a typed key's tie), each case as Android's
// own test states it: ChargeSessionStoreTest.stopEndsATornTailOnItsOwnLine and stopAfterAResumeTornAtItsNewline,
// BackupPlanTest.copyCutShortIsRemoved, NewOwnerKeyTest.setupKeys (the legacy store's fold), madeAndTyped (the gate) and
// the F06 rows (TypedKeyOfferValidation's way on from setup). NightScheduleTest's rows are in DataSafetyPort208Tests;
// the restore's record merges (setupBackups, keyTiesOntoOneProfile) replay Java in BackupPlannerParityTests.
import XCTest
@testable import VoltKit

// MARK: - #985 item 1, #1000 F02: a charge stop never joins its end marker to a torn row, and closes only an open pause

final class ChargeStopTornTailTests: XCTestCase {
    typealias Store = ChargeSessionStore
    static let WALL: Int64 = 1_800_000_000_000, MONO: Int64 = 1_000_000
    private var dirs: [URL] = []
    override func tearDown() {
        for d in dirs {
            if let names = try? FileManager.default.contentsOfDirectory(atPath: d.path) {
                for n in names { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: d.appendingPathComponent(n).path) }
            }
            try? FileManager.default.removeItem(at: d)
        }
    }

    private func frame(_ offset: Int64, soc: Double) -> Store.Frame {
        let mono = Self.MONO + offset
        func v(_ x: Double) -> Store.Value { Store.Value(x, mono: mono, source: 0x72) }
        return Store.Frame(wall: Self.WALL + offset, mono: mono, state: v(1), soc: v(soc), voltage: v(50), current: v(-2), temperature: nil)
    }

    /// A running recording after two samples (and a schedule pause when paused), its journal then rewritten as `tail`
    /// makes it, as a failed write leaves it. Android's `running`.
    private func running(paused: Bool, _ tail: (String) -> String) throws -> (dir: URL, recorder: ChargeRecorder, journal: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("charge-stop-torn-" + UUID().uuidString)
        dirs.append(dir)
        let recorder = ChargeRecorder(library: try ChargeLibrary(directory: dir))
        try recorder.start(profile: "one", charger: .stock, wall: Self.WALL, mono: Self.MONO)
        XCTAssertTrue(try recorder.sample(frame(0, soc: 50)), "fixture: first sample")
        XCTAssertTrue(try recorder.sample(frame(10_000, soc: 51)), "fixture: second sample")
        if paused { try recorder.pause(wall: Self.WALL + 20_000, mono: Self.MONO + 20_000); XCTAssertTrue(recorder.paused, "fixture: paused") }
        let name = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: dir.path).first { $0.hasSuffix(".active") })
        let url = dir.appendingPathComponent(name)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        try Data(tail(text).utf8).write(to: url)
        return (dir, recorder, url)
    }
    private func journal(_ dir: URL) throws -> String {
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.count, 1, "one journal")
        return String(decoding: try Data(contentsOf: dir.appendingPathComponent(names[0])), as: UTF8.self)
    }

    func testStopEndsATornTailOnItsOwnLine() throws {
        // A sample cut short (a capture stops with ERROR when a write fails): the half row goes, the marker is its own line.
        var r = try running(paused: false) { String($0.dropLast(12)) }
        XCTAssertTrue(try r.recorder.stop(.error), "torn sample at the stop: the recording is saved")
        var got = try r.recorder.library.recordings("one")
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .error); XCTAssertEqual(got.first?.points.count, 1)
        XCTAssertTrue(try journal(r.dir).hasSuffix("\nend,ERROR\n"), "the end marker is a line of its own")
        XCTAssertEqual(try journal(r.dir).split(separator: "\n").count, 3, "header, one sample, the marker")
        XCTAssertEqual(try ChargeLibrary(directory: r.dir).recordings("one").first?.stop, .error, "the next start reads it as saved")
        // A whole row that lost only its newline: kept, the marker on the next line.
        r = try running(paused: false) { String($0.dropLast()) }
        try r.recorder.stop(.stopped)
        got = try r.recorder.library.recordings("one")
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .stopped); XCTAssertEqual(got.first?.points.count, 2)
        // A schedule pause line that lost its newline: kept, then the closing pause line and the marker on their own lines.
        r = try running(paused: true) { String($0.dropLast()) }
        try r.recorder.stop(.stopped)
        got = try r.recorder.library.recordings("one")
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .stopped); XCTAssertEqual(got.first?.points.count, 2)
        XCTAssertTrue(try journal(r.dir).contains(",1\np,"), "the pause line kept, the closing one on its own line")
        XCTAssertFalse(r.recorder.paused)
        // A clean journal: only the marker is added.
        var clean = ""
        r = try running(paused: false) { clean = $0; return $0 }
        try r.recorder.stop(.stopped)
        XCTAssertEqual(try journal(r.dir), clean + "end,STOPPED\n", "clean journal at the stop: unchanged, then the marker")
        // Paused, the pause line whole: one closing line, then the marker.
        r = try running(paused: true) { clean = $0; return $0 }
        try r.recorder.stop(.stopped)
        XCTAssertTrue(try journal(r.dir).hasPrefix(clean + "p,"), "the closing pause line follows")
        XCTAssertTrue(try journal(r.dir).hasSuffix(",0\nend,STOPPED\n"))
    }

    /// No room even for the newline: the stop fails before writing, the journal stays open, nothing reports a pause, and
    /// the next start ends it. Root (a Linux container) can write a read-only file, so the case is skipped there.
    func testNoRoomAtTheStopLeavesTheJournalForRecovery() throws {
        let r = try running(paused: true) { String($0.dropLast()) }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: r.journal.path)
        if FileManager.default.isWritableFile(atPath: r.journal.path) { throw XCTSkip("read-only files are writable here (root)") }
        XCTAssertThrowsError(try r.recorder.stop(.stopped), "no room at the stop: it fails before any end marker")
        XCTAssertTrue(FileManager.default.fileExists(atPath: r.journal.path), "the journal stays open on disk")
        XCTAssertFalse(try journal(r.dir).contains("end,"))
        XCTAssertFalse(r.recorder.isActive)
        XCTAssertFalse(r.recorder.paused, "a stop that threw never leaves a pause reported (#985)")
        XCTAssertFalse(r.recorder.chargerPaused)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: r.journal.path)
        let got = try ChargeLibrary(directory: r.dir).recordings("one")
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .interrupted); XCTAssertEqual(got.first?.points.count, 2,
                                                                                                    "recovered with both samples")
    }

    /// A resume whose write failed after its line, losing only the newline (#985 r1 F02, #1000): the stop keeps that
    /// closing line and adds no second one.
    func testStopAfterAResumeTornAtItsNewline() throws {
        let r = try running(paused: true) { $0 }
        r.recorder.heartbeat(mono: Self.MONO + 60_000)
        // What resume() leaves when its append throws after the line: the recorder is still paused.
        let handle = try FileHandle(forWritingTo: r.journal)
        try handle.seekToEnd(); try handle.write(contentsOf: Data("p,\(Self.WALL + 90_000),\(Self.MONO + 90_000),0".utf8)); try handle.close()
        XCTAssertTrue(r.recorder.paused, "fixture: the recorder still thinks it's paused")
        XCTAssertTrue(try r.recorder.stop(.error), "resume torn at its newline: the recording is saved")
        let text = try journal(r.dir)
        XCTAssertEqual(text.split(separator: "\n").filter { $0.hasPrefix("p,") && $0.hasSuffix(",0") }.count, 1, "one closing pause line")
        XCTAssertTrue(text.hasSuffix(",0\nend,ERROR\n"), "then the end marker")
        let got = try r.recorder.library.recordings("one")
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .error); XCTAssertEqual(got.first?.points.count, 2)
        XCTAssertEqual(try ChargeLibrary(directory: r.dir).recordings("one").count, 1, "listed after a restart")
    }

    func testPauseOpenReadsTheLastPauseLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pause-open-" + UUID().uuidString)
        dirs.append(dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("j")
        for (text, open) in [("h\n", false), ("h\np,1,1,1\n", true), ("h\np,1,1,2\n", true), ("h\np,1,1,1\np,2,2,0\n", false),
                             ("h\np,1,1,1\np,2,2,0\np,3,3,2", true), ("h\r\np,1,1,1\r\n", true), ("h\np,1,1,0\r\n", false)] {
            try Data(text.utf8).write(to: url)
            XCTAssertEqual(try ChargeLibrary.pauseOpen(url), open, text.debugDescription)
        }
    }
}

// MARK: - #985 item 3: a restore copy cut short leaves no half file

final class RestoreCopyCutShortTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("copy-cut-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testCopyCutShortIsRemoved() throws {
        let source = dir.appendingPathComponent("source.csv"), target = dir.appendingPathComponent("out/target.csv")
        try Data(repeating: 0x41, count: 10_000).write(to: source)
        XCTAssertThrowsError(try Durable.copyFile(source, target, limit: 4_000), "over its limit")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "a copy over its limit leaves no file")
        try Durable.copyFile(source, target, limit: 10_000)
        XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: source), "a whole copy is kept")
        // A missing source: a destination it never opened is untouched.
        try Data("kept".utf8).write(to: target)
        XCTAssertThrowsError(try Durable.copyFile(dir.appendingPathComponent("missing"), target, limit: 10_000))
        XCTAssertEqual(try Data(contentsOf: target), Data("kept".utf8), "a missing source leaves an existing destination untouched")
        // Over its limit onto an existing file: the half copy goes (the transaction's snapshot and rollback copy only
        // onto names they own).
        XCTAssertThrowsError(try Durable.copyFile(source, target, limit: 100))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }
}

// MARK: - #989 F01: a typed key's record in app_settings; an earlier build's dictionary folded in

final class SetupKeyOfferStoreTests: XCTestCase {
    private var suite = "", defaults: UserDefaults!
    override func setUp() { suite = "volt-setup-key-offer-" + UUID().uuidString; defaults = UserDefaults(suiteName: suite)! }
    override func tearDown() { UserDefaults().removePersistentDomain(forName: suite) }
    static let typo = "E0000000-0000-4000-8000-00000000000E", right = "D0000000-0000-4000-8000-00000000000D"
    static let A = "C0:FF:EE:00:00:0A", B = "C0:FF:EE:00:00:0B"

    /// An app_settings store that refuses some writes.
    final class Refusing: NewOwnerKey.Records {
        var values: [String: String] = [:], refuse: Set<String> = []
        func get(_ key: String) -> String? { values[key] }
        func write(_ key: String, _ value: String?) throws -> Bool {
            if refuse.contains(key) { return false }
            values[key] = value
            return true
        }
    }

    func testItsOwnPrefixRegisteredAsAndroidsSetupKeyOffer() {
        XCTAssertEqual(AccountKeyOffers.PREFIX, "setup_key_offer")
        XCTAssertEqual(AccountKeyOffers.key(Self.typo), "setup_key_offer" + Self.typo)
        XCTAssertFalse(AccountKeyOffers.key(Self.typo).hasPrefix(NewOwnerKey.PREFIX), "never a made key's")
        XCTAssertEqual(AccountKeyOffers.stored(NewOwnerKey.key(Self.typo)), AccountKeyOffers.key(Self.typo))
        XCTAssertNil(AccountKeyOffers.stored(NewOwnerKey.PREFIX), "no profile ID")
        XCTAssertNil(AccountKeyOffers.stored("odometer_record" + Self.typo))
        let rule = PrefsRegistry.rule(UserDefaultsPrefStorage.appNamespace, AccountKeyOffers.key(Self.typo))
        XCTAssertEqual(rule?.category, .scooters, "T0: Scooters & setup keys")
        XCTAssertEqual(rule?.perProfile, true, "per profile")
        XCTAssertEqual(rule?.profile(AccountKeyOffers.key(Self.typo)), Self.typo)
    }

    func testRecordsLiveInAppSettings() throws {
        let records = AccountKeyOffers.Records(defaults)
        XCTAssertTrue(NewOwnerKey.recordNew(records, profileId: Self.typo))
        XCTAssertEqual(NewOwnerKey.offerTo(records, profileId: Self.typo, savedMac: nil, address: Self.A), .SEND)
        XCTAssertEqual(defaults.string(forKey: AccountKeyOffers.key(Self.typo)), Self.A, "tied, in app_settings")
        XCTAssertNil(defaults.object(forKey: NewOwnerKey.key(Self.typo)), "never under the made key's prefix")
        XCTAssertNil(defaults.object(forKey: AccountKeyOffers.STORE), "nothing in the older dictionary")
        // The backup reads it as a Scooters preference.
        let prefs = Prefs(UserDefaultsPrefStorage(defaults))
        XCTAssertEqual(prefs.raw("app_settings", AccountKeyOffers.key(Self.typo)), .string(Self.A))
        XCTAssertEqual(NewOwnerKey.offerTo(AccountKeyOffers.Records(defaults), profileId: Self.typo, savedMac: nil, address: Self.B), .ELSEWHERE,
                       "a fresh read refuses another scooter")
    }

    /// L1-L4: the older device-only dictionary folds in on first use, never loosening a tie.
    func testTheOlderDictionaryFoldsIn() throws {
        let kTypo = NewOwnerKey.key(Self.typo), kRight = NewOwnerKey.key(Self.right)
        // L1: none: nothing happens.
        XCTAssertTrue(AccountKeyOffers.fold(defaults, into: Refusing()).isEmpty)
        // L2: folded in, the dictionary removed.
        defaults.set([kTypo: Self.A, kRight: NewOwnerKey.MADE], forKey: AccountKeyOffers.STORE)
        let records = AccountKeyOffers.Records(defaults)
        XCTAssertEqual(records.get(kTypo), Self.A); XCTAssertEqual(records.get(kRight), NewOwnerKey.MADE)
        XCTAssertEqual(defaults.string(forKey: AccountKeyOffers.key(Self.typo)), Self.A)
        XCTAssertNil(defaults.object(forKey: AccountKeyOffers.STORE), "every record stored: the dictionary goes")
        // A tie is never loosened: app_settings says offered, the dictionary tied: the tie wins.
        defaults.set(NewOwnerKey.OFFERED, forKey: AccountKeyOffers.key(Self.typo))
        defaults.set([kTypo: Self.B], forKey: AccountKeyOffers.STORE)
        XCTAssertEqual(AccountKeyOffers.Records(defaults).get(kTypo), Self.B)
        // ...and the stored tie stays when the dictionary says less.
        defaults.set([kTypo: NewOwnerKey.MADE], forKey: AccountKeyOffers.STORE)
        XCTAssertEqual(AccountKeyOffers.Records(defaults).get(kTypo), Self.B)
        XCTAssertNil(defaults.object(forKey: AccountKeyOffers.STORE))
        // L3: a record the store refuses stays in the dictionary and is honoured from there (F08); the rest is stored.
        let store = Refusing()
        store.refuse = [AccountKeyOffers.key(Self.typo)]
        defaults.set([kTypo: Self.A, kRight: Self.B], forKey: AccountKeyOffers.STORE)
        let left = AccountKeyOffers.fold(defaults, into: store)
        XCTAssertEqual(left, [kTypo: Self.A])
        XCTAssertEqual(store.values[AccountKeyOffers.key(Self.right)], Self.B)
        XCTAssertEqual(defaults.dictionary(forKey: AccountKeyOffers.STORE) as? [String: String], [kTypo: Self.A], "only the unstored record stays")
        let honoured = AccountKeyOffers.Records(store: store, unfolded: left)
        XCTAssertEqual(NewOwnerKey.offerTo(honoured, profileId: Self.typo, savedMac: nil, address: Self.B), .ELSEWHERE, "B refused before any write")
        XCTAssertEqual(NewOwnerKey.offerTo(honoured, profileId: Self.typo, savedMac: nil, address: Self.A), .SEND, "A sent")
        // L4: an entry that isn't a record is kept, never deleted; the records around it fold in.
        defaults.set([kRight: Self.A, "something else": 5, kTypo: 7] as [String: Any], forKey: AccountKeyOffers.STORE)
        XCTAssertTrue(AccountKeyOffers.fold(defaults, into: Refusing()).isEmpty)
        let kept = defaults.dictionary(forKey: AccountKeyOffers.STORE)
        XCTAssertEqual(kept?.count, 2, "the entries that aren't records stay")
        XCTAssertNil(kept?[kRight])
        // A value that isn't a dictionary is left alone.
        defaults.set("junk", forKey: AccountKeyOffers.STORE)
        XCTAssertTrue(AccountKeyOffers.fold(defaults, into: Refusing()).isEmpty)
        XCTAssertEqual(defaults.string(forKey: AccountKeyOffers.STORE), "junk")
    }

    /// Android's mayRemoveCreated: a created profile with both records goes only when both let it.
    func testReleasableNeedsBothRecordsToLetGo() {
        XCTAssertTrue(AccountKeyOffers.releasable(nil, made: nil))
        XCTAssertTrue(AccountKeyOffers.releasable(NewOwnerKey.MADE, made: nil))
        XCTAssertTrue(AccountKeyOffers.releasable(NewOwnerKey.OFFERED, made: nil), "refused by every scooter it went to")
        XCTAssertFalse(AccountKeyOffers.releasable(Self.A, made: nil), "tied")
        XCTAssertTrue(AccountKeyOffers.releasable(NewOwnerKey.MADE, made: NewOwnerKey.MADE), "neither offered")
        XCTAssertFalse(AccountKeyOffers.releasable(NewOwnerKey.MADE, made: Self.A), "a made tie merged on by a restore keeps it")
        XCTAssertFalse(AccountKeyOffers.releasable(NewOwnerKey.OFFERED, made: NewOwnerKey.OFFERED), "an offered made key stays")
        XCTAssertFalse(AccountKeyOffers.releasable(Self.A, made: NewOwnerKey.MADE))
    }
}

// MARK: - #989 F03: the connection gate reads both records before writing either

final class OfferToAllTests: XCTestCase {
    static let P = "p1", A = "C0:FF:EE:00:00:0A", B = "C0:FF:EE:00:00:0B"
    private func store(_ record: String?) -> SetupParityTests.FakeRecords {
        let r = SetupParityTests.FakeRecords()
        if let record { r.memory[NewOwnerKey.key(Self.P)] = record; r.disk[NewOwnerKey.key(Self.P)] = record }
        return r
    }

    /// NewOwnerKeyTest.madeAndTyped's chain, in both store orders.
    func testMadeAndTyped() {
        let k = NewOwnerKey.key(Self.P)
        for madeFirst in [true, false] {
            let made = store(NewOwnerKey.MADE), typed = store(Self.A)
            let stores: [NewOwnerKey.Records] = madeFirst ? [made, typed] : [typed, made]
            XCTAssertEqual(NewOwnerKey.offerToAll(stores, profileId: Self.P, savedMac: "", address: Self.B), .ELSEWHERE)
            XCTAssertEqual(made.disk[k], NewOwnerKey.MADE, "the made record is not tied to B (the review's bug)")
            XCTAssertEqual(made.writes + typed.writes, 0)
            XCTAssertEqual(NewOwnerKey.offerToAll(stores, profileId: Self.P, savedMac: "", address: Self.A), .SEND)
            XCTAssertEqual(made.disk[k], Self.A, "the made record tied to A too")
            XCTAssertEqual(NewOwnerKey.offerToAll(stores, profileId: Self.P, savedMac: "", address: Self.B), .ELSEWHERE)
            XCTAssertEqual(NewOwnerKey.offerToAll(stores, profileId: Self.P, savedMac: "", address: ""), .ELSEWHERE, "no address")
            // Two ties that disagree: each named scooter is sent, a third refused, neither loosened.
            let tiedA = store(Self.A), tiedB = store(Self.B)
            let s4: [NewOwnerKey.Records] = madeFirst ? [tiedA, tiedB] : [tiedB, tiedA]
            XCTAssertEqual(NewOwnerKey.offerToAll(s4, profileId: Self.P, savedMac: "", address: "C0:FF:EE:00:00:0C"), .ELSEWHERE)
            XCTAssertEqual(NewOwnerKey.offerToAll(s4, profileId: Self.P, savedMac: "", address: Self.A), .SEND)
            XCTAssertEqual(NewOwnerKey.offerToAll(s4, profileId: Self.P, savedMac: "", address: Self.B), .SEND)
            XCTAssertEqual(tiedA.writes + tiedB.writes, 0)
            // Both never offered; the second write fails: the first is put back, nothing sent.
            let one = store(NewOwnerKey.MADE), two = store(NewOwnerKey.MADE)
            let s5: [NewOwnerKey.Records] = madeFirst ? [one, two] : [two, one]
            let first = madeFirst ? one : two, second = madeFirst ? two : one
            first.failures = []; second.failures = [1, 0]
            XCTAssertEqual(NewOwnerKey.offerToAll(s5, profileId: Self.P, savedMac: "", address: Self.A), .UNSAVED)
            XCTAssertEqual(first.disk[k], NewOwnerKey.MADE); XCTAssertEqual(first.memory[k], NewOwnerKey.MADE)
            XCTAssertEqual(second.memory[k], NewOwnerKey.MADE)
            XCTAssertEqual(NewOwnerKey.offerToAll(s5, profileId: Self.P, savedMac: "", address: Self.A), .SEND, "once both can be saved")
            XCTAssertEqual(one.disk[k], Self.A); XCTAssertEqual(two.disk[k], Self.A)
            // A saved address governs.
            let savedMade = store(NewOwnerKey.MADE), savedTyped = store(Self.A)
            XCTAssertEqual(NewOwnerKey.offerToAll([savedMade, savedTyped], profileId: Self.P, savedMac: Self.B, address: Self.B), .SEND)
            XCTAssertEqual(savedMade.writes, 0)
        }
        // A refusal from the tied scooter unties each store's record: B may be tried, and both tie to it.
        let made = store(Self.A), typed = store(Self.A)
        _ = NewOwnerKey.refusedBy(made, profileId: Self.P, address: Self.A); _ = NewOwnerKey.refusedBy(typed, profileId: Self.P, address: Self.A)
        XCTAssertEqual(NewOwnerKey.offerToAll([made, typed], profileId: Self.P, savedMac: "", address: Self.B), .SEND)
        XCTAssertEqual(made.disk[k], Self.B); XCTAssertEqual(typed.disk[k], Self.B)
    }

    /// The iPhone's per-store form (KeyTie.offerAddress gives each store the tie itself when it is this scooter): a typed
    /// tie by identifier and a made key never offered tie the made record to that store's own form of the scooter.
    func testEachStoreItsOwnForm() {
        let k = NewOwnerKey.key(Self.P), byId = NewOwnerKey.peripheralAddress("8C2D0E4A-0000-4000-8000-000000000001")
        let made = store(NewOwnerKey.MADE), typed = store(byId)
        XCTAssertEqual(NewOwnerKey.offerToAll([(made, Self.A), (typed, byId)], profileId: Self.P, savedMac: nil), .SEND,
                       "the typed tie names this scooter by identifier")
        XCTAssertEqual(made.disk[k], Self.A, "the made record tied with its own form")
        XCTAssertEqual(typed.disk[k], byId, "the typed tie unchanged")
        let other = store(NewOwnerKey.MADE), tied = store(byId)
        XCTAssertEqual(NewOwnerKey.offerToAll([(other, Self.B), (tied, Self.B)], profileId: Self.P, savedMac: nil), .ELSEWHERE,
                       "another scooter: refused, nothing written")
        XCTAssertEqual(other.writes, 0)
        XCTAssertEqual(NewOwnerKey.offerToAll([(store(NewOwnerKey.MADE), nil)], profileId: Self.P, savedMac: nil), .ELSEWHERE, "no address")
    }
}

// MARK: - #989 F06: a typed key tied to a scooter that may hold it has a way on from setup

final class TiedTypedKeyWayOnTests: XCTestCase {
    func testTheLinkShowsOnlyForATiedTypedKeyOnceStopped() {
        let tie = "C0:FF:EE:00:00:0A"
        // W1: no attempt yet / never offered / refused: no link.
        XCTAssertFalse(AccountKeyOffers.tiedTypedKey(stopped: true, unacceptedCreated: true, record: nil))
        XCTAssertFalse(AccountKeyOffers.tiedTypedKey(stopped: true, unacceptedCreated: true, record: NewOwnerKey.MADE))
        XCTAssertFalse(AccountKeyOffers.tiedTypedKey(stopped: true, unacceptedCreated: true, record: NewOwnerKey.OFFERED))
        // W2/W3: tied, the attempt stopped: shown.
        XCTAssertTrue(AccountKeyOffers.tiedTypedKey(stopped: true, unacceptedCreated: true, record: tie))
        XCTAssertTrue(AccountKeyOffers.tiedTypedKey(stopped: true, unacceptedCreated: true, record: NewOwnerKey.peripheralAddress("X")))
        // Still trying, or another scooter than setup's own (or one an owner check accepted): not shown.
        XCTAssertFalse(AccountKeyOffers.tiedTypedKey(stopped: false, unacceptedCreated: true, record: tie))
        XCTAssertFalse(AccountKeyOffers.tiedTypedKey(stopped: true, unacceptedCreated: false, record: tie))
        // The footer: only while not busy; the made-key refusal still shows it (W7).
        XCTAssertTrue(SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: false, tiedTypedKey: true).otherWay)
        XCTAssertFalse(SetupLayout.connectFooter(busy: true, tried: true, refusedMadeKey: false, tiedTypedKey: true).otherWay)
        XCTAssertTrue(SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: true).otherWay)
        XCTAssertFalse(SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: false).otherWay)
    }
}
