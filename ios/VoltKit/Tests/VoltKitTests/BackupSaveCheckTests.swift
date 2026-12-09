// A backup counts only once its saved file is checked (Android #998, BackupSaveCheckTest): the staging check before
// the save sheet (a restore's own staging of the written copy; its categories, completeness and owner keys), the room
// it needs, the read-back of the saved file against the staged bytes' length and SHA-256, the 20 s stall limit, and the
// held-list rule (#993/#1004: a backup carrying set-aside text checks and records its fingerprint). The read-back's
// clock is scripted: no test waits for real time. Writing and staging need backup encryption (skipped on Linux); the
// room check and the read-back run everywhere.
import Foundation
import XCTest
@testable import VoltKit

/// A scripted clock for the read-back's watch: `advancesOnWait` moves it by each wait (a provider that never answers
/// reaches the stall limit at once); otherwise only the test (or a slow provider) moves it.
final class ScriptedReadBackClock: @unchecked Sendable {
    private let lock = NSLock()
    private var ms: Int64 = 0
    let advancesOnWait: Bool
    init(advancesOnWait: Bool) { self.advancesOnWait = advancesOnWait }
    func advance(_ by: Int64) { lock.lock(); ms += by; lock.unlock() }
    var now: Int64 { lock.lock(); defer { lock.unlock() }; return ms }
    var clock: BackupSaveCheck.Clock {
        BackupSaveCheck.Clock(nowMs: { self.now }, wait: { condition, ms in
            if self.advancesOnWait { self.advance(ms) }
            // A moment of real time, so the reader thread runs; the watch only ever reads the scripted time.
            _ = condition.wait(until: Date(timeIntervalSinceNow: 0.002))
        })
    }
}

/// A provider that answers with `bytes` in blocks, or hangs: before opening, or after the first block, until abandoned.
final class ScriptedSavedFile: BackupSavedFile, @unchecked Sendable {
    enum Behaviour { case answers, hangsBeforeOpening, hangsAfterFirstBlock, refuses, failsAfterFirstBlock }
    let bytes: [UInt8], behaviour: Behaviour
    /// A slow provider: the clock moves this far before each block (it still makes progress).
    var slowMs: Int64 = 0
    var clock: ScriptedReadBackClock?
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var abandonedFlag = false
    var abandoned: Bool { lock.lock(); defer { lock.unlock() }; return abandonedFlag }
    init(_ bytes: [UInt8], _ behaviour: Behaviour = .answers) { self.bytes = bytes; self.behaviour = behaviour }

    func read(opened: () -> Void, chunk: (UnsafeRawBufferPointer) -> Bool) throws {
        switch behaviour {
        case .refuses: throw CocoaError(.fileReadNoPermission)
        case .hangsBeforeOpening: gate.wait(); throw CocoaError(.fileReadUnknown)
        default: break
        }
        opened()
        var at = 0, blocks = 0
        while at < bytes.count {
            if blocks == 1 && behaviour == .hangsAfterFirstBlock { gate.wait(); throw CocoaError(.fileReadUnknown) }
            if blocks == 1 && behaviour == .failsAfterFirstBlock { throw CocoaError(.fileReadCorruptFile) }
            if slowMs > 0 { clock?.advance(slowMs) }
            let n = min(4096, bytes.count - at)
            let more = bytes[at..<(at + n)].withUnsafeBytes { chunk($0) }
            at += n; blocks += 1
            if !more { return }
        }
    }
    func abandon() { lock.lock(); abandonedFlag = true; lock.unlock(); gate.signal() }
}

extension AppBackupStoresTests {
    static let savePassword = "a long backup password"

    func sha256(_ bytes: [UInt8]) -> [UInt8] {
        let hasher = Backup.platform.sha256()
        bytes.withUnsafeBytes { hasher.update($0) }
        return hasher.finish()
    }
    func checked(_ bytes: [UInt8]) -> BackupSaveCheck.Checked {
        BackupSaveCheck.Checked(length: Int64(bytes.count), sha256: sha256(bytes), held: .empty)
    }
    func stagesLeft(_ p: Phone) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: p.storage.work.path)) ?? []).filter { $0.hasPrefix("stage-") }
    }
    /// A backup written as Back up writes it (no record yet), and what it would record.
    func writtenBackup(_ p: Phone, _ name: String, categories: [String] = BackupArchive.CATEGORIES) throws -> (URL, AppBackup.HeldKeys) {
        let file = scratch.appendingPathComponent(name)
        let held = try AppBackup.write(p.storage, to: file, password: Self.savePassword, categories: categories,
                                       now: Date(timeIntervalSince1970: 1_800_000_000), record: false)
        return (file, held)
    }

    // MARK: the staging check (written)

    /// An intact copy checks; its saved twin matches; only then are the keys recorded. Nothing staged is left behind and
    /// live data is unchanged.
    func testAnIntactSavedBackupRecordsItsOwnerKeys() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("save-intact")
        let c = try withScooterC(p)
        let before = try snapshot(p)
        let (file, held) = try writtenBackup(p, "intact.voltbackup")
        XCTAssertFalse(held.isEmpty)
        XCTAssertEqual(AppBackup.backedUpAt(p.storage, c), 0, "nothing recorded by the write")
        let checked = try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: held)
        XCTAssertEqual(checked.length, BackupArchive.size(file))
        XCTAssertEqual(checked.held, held)
        XCTAssertEqual(stagesLeft(p), [], "the staging is discarded")
        let saved = scratch.appendingPathComponent("saved-intact.voltbackup")
        try FileManager.default.copyItem(at: file, to: saved)
        let matched = BackupSaveCheck.matches(LocalSavedFile(saved), checked)
        XCTAssertTrue(matched)
        AppBackup.recordKeys(p.storage, BackupSaveCheck.evidence(checked, matched: matched))
        XCTAssertGreaterThan(AppBackup.backedUpAt(p.storage, c), 0)
        XCTAssertEqual(BackupSaveCheck.evidence(checked, matched: false), .empty, "no match, no evidence")
        XCTAssertEqual(BackupSaveCheck.evidence(nil, matched: true), .empty)
        // Only the record changed.
        _ = UserDefaultsPrefStorage(p.defaults).set(nil, "app_settings", KeyBackups.key(c.uuidString))
        XCTAssertEqual(try snapshot(p), before)
    }

    /// A copy damaged before it is checked (truncated, a byte flipped in a record, the terminal record or the header,
    /// trailing bytes), the wrong password, or a check asked for other keys or categories than were written: refused,
    /// nothing staged left, nothing recorded.
    func testTheStagingCheckRefusesWhatWasntWritten() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("save-staging")
        let c = try withScooterC(p)
        let (file, held) = try writtenBackup(p, "staging.voltbackup")
        let good = [UInt8](try Data(contentsOf: file))
        var damaged: [(String, [UInt8])] = [
            ("one byte short", Array(good.dropLast())), ("half", Array(good.prefix(good.count / 2))), ("header only", Array(good.prefix(32))),
            ("empty", []), ("missing terminal record", Array(good.dropLast(4 + 16))), ("trailing byte", good + [0]),
        ]
        for (name, at) in [("record", good.count / 2), ("terminal record", good.count - 3), ("header", 10)] {
            var flipped = good; flipped[at] ^= 0x40; damaged.append(("flipped byte in the " + name, flipped))
        }
        for (name, bytes) in damaged {
            let copy = scratch.appendingPathComponent("damaged.voltbackup")
            try Data(bytes).write(to: copy)
            XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: copy, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: held), name)
            XCTAssertEqual(stagesLeft(p), [], name)
        }
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword + "!", categories: BackupArchive.CATEGORIES, held: held), "wrong password")
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: .empty), "keys it shouldn't hold")
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword, categories: ["scooters"], held: held), "other categories")
        XCTAssertEqual(stagesLeft(p), [])
        XCTAssertEqual(AppBackup.backedUpAt(p.storage, c), 0)
        // A partial backup: Rides only records nothing and can't claim a key; Scooters only records its key.
        let (rides, none) = try writtenBackup(p, "rides.voltbackup", categories: ["rides"])
        XCTAssertTrue(none.isEmpty)
        XCTAssertNoThrow(try BackupSaveCheck.written(p.storage, file: rides, password: Self.savePassword, categories: ["rides"], held: none))
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: rides, password: Self.savePassword, categories: ["rides"], held: held))
        let (scooters, keys) = try writtenBackup(p, "scooters.voltbackup", categories: ["scooters"])
        XCTAssertEqual(keys, held)
        XCTAssertNoThrow(try BackupSaveCheck.written(p.storage, file: scooters, password: Self.savePassword, categories: ["scooters"], held: keys))
    }

    /// No room to unpack the check's copy: NoRoom before anything is staged (the screen's "Not enough free storage");
    /// exactly enough room checks.
    func testNoRoomStopsBeforeStaging() throws {
        let p = try phone("save-room")
        _ = try withScooterC(p)
        let file = scratch.appendingPathComponent("any.voltbackup")
        try Data(repeating: 7, count: 1000).write(to: file)
        let need = try BackupSaveCheck.room(p.storage, file: file, categories: BackupArchive.CATEGORIES)
        XCTAssertEqual(need, BackupSaveCheck.margin + 1000 + (try BackupSaveCheck.unpacked(p.storage, BackupArchive.CATEGORIES)))
        p.storage.freeSpace = { _ in need - 1 }
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: .empty)) {
            XCTAssertTrue($0 is BackupSaveCheck.NoRoom, "\($0)")
        }
        XCTAssertEqual(stagesLeft(p), [], "nothing staged")
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let (real, held) = try writtenBackup(p, "room.voltbackup")
        let exact = try BackupSaveCheck.room(p.storage, file: real, categories: BackupArchive.CATEGORIES)
        p.storage.freeSpace = { _ in exact - 1 }
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: real, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: held)) {
            XCTAssertTrue($0 is BackupSaveCheck.NoRoom)
        }
        p.storage.freeSpace = { _ in exact }
        XCTAssertNoThrow(try BackupSaveCheck.written(p.storage, file: real, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: held))
    }

    /// #993/#1004: a phone whose list is held (or set aside) backs up the set-aside text; the check reads the staged copy
    /// by Back up's own rule, so it checks and records the owner keys plus the text's fingerprint. The list-only rule
    /// would fail every such check; another text's fingerprint fails it.
    func testAHeldListsBackupChecksWithItsSetAsideText() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("save-held")
        _ = try withScooterC(p)
        _ = try hold(p)
        let (file, held) = try writtenBackup(p, "held.voltbackup")
        XCTAssertNotNil(held.keys[KeyBackups.UNREADABLE], "the set-aside text's fingerprint is recorded")
        let checked = try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: held)
        XCTAssertEqual(checked.held, held)
        var listOnly = held.keys; listOnly.removeValue(forKey: KeyBackups.UNREADABLE)
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword, categories: BackupArchive.CATEGORIES,
                                                         held: AppBackup.HeldKeys(keys: listOnly)), "keys without the text's record")
        var other = held.keys; other[KeyBackups.UNREADABLE] = KeyBackups.fingerprint(unreadable: "[\"{}\"]")
        XCTAssertThrowsError(try BackupSaveCheck.written(p.storage, file: file, password: Self.savePassword, categories: BackupArchive.CATEGORIES,
                                                         held: AppBackup.HeldKeys(keys: other)), "another text's fingerprint")
        let saved = scratch.appendingPathComponent("saved-held.voltbackup")
        try FileManager.default.copyItem(at: file, to: saved)
        XCTAssertTrue(BackupSaveCheck.matches(LocalSavedFile(saved), checked))
        // After Set aside, the same.
        XCTAssertTrue(p.storage.scooters.setAside(p.secrets))
        let (after, keys) = try writtenBackup(p, "aside.voltbackup")
        XCTAssertEqual(keys, held)
        XCTAssertNoThrow(try BackupSaveCheck.written(p.storage, file: after, password: Self.savePassword, categories: BackupArchive.CATEGORIES, held: keys))
    }

    // MARK: the read-back (matches)

    /// Shorter, longer, different anywhere, empty, a provider that refuses or fails part way: never a match. A copy of the
    /// checked bytes changed afterwards doesn't move what is compared (the checked length and digest are kept).
    func testADamagedOrUnreadableSaveNeverMatches() {
        let good = (0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        let ok = checked(good)
        XCTAssertTrue(BackupSaveCheck.matches(ScriptedSavedFile(good), ok))
        var flipped = good; flipped[123_456] ^= 1
        for (name, bytes) in [("one byte short", Array(good.dropLast())), ("one byte more", good + [0]), ("half", Array(good.prefix(100_000))),
                              ("empty", []), ("flipped", flipped), ("first byte", [good[0] ^ 1] + good.dropFirst())] {
            XCTAssertFalse(BackupSaveCheck.matches(ScriptedSavedFile(bytes), ok), name)
        }
        XCTAssertFalse(BackupSaveCheck.matches(ScriptedSavedFile(good, .refuses), ok), "a provider that won't open it again")
        XCTAssertFalse(BackupSaveCheck.matches(ScriptedSavedFile(good, .failsAfterFirstBlock), ok), "fails part way")
        XCTAssertFalse(BackupSaveCheck.matches(nil, ok), "no saved file")
        XCTAssertFalse(BackupSaveCheck.matches(ScriptedSavedFile(good), nil), "no checked copy")
        XCTAssertFalse(BackupSaveCheck.matches(LocalSavedFile(scratch.appendingPathComponent("missing")), ok), "gone")
    }

    /// A provider that never opens, or stalls part way: given up at the stall limit, nothing matched, the provider told to
    /// stop. A slow provider that keeps making progress still matches. A cancelled read (the page went away) returns at once.
    func testAStalledReadBackIsGivenUp() {
        let good = (0..<40_000).map { UInt8(truncatingIfNeeded: $0) }
        let ok = checked(good)
        for behaviour in [ScriptedSavedFile.Behaviour.hangsBeforeOpening, .hangsAfterFirstBlock] {
            let clock = ScriptedReadBackClock(advancesOnWait: true)
            let file = ScriptedSavedFile(good, behaviour)
            XCTAssertFalse(BackupSaveCheck.matches(file, ok, clock: clock.clock), "\(behaviour)")
            XCTAssertTrue(file.abandoned, "\(behaviour): abandoned")
            XCTAssertGreaterThanOrEqual(clock.now, BackupSaveCheck.stallMs, "\(behaviour): only after the stall limit")
        }
        XCTAssertEqual(BackupSaveCheck.stallMs, 20_000)
        // Slow, but every block within the limit: 15 s between blocks, 10 blocks.
        let slowClock = ScriptedReadBackClock(advancesOnWait: false)
        let slow = ScriptedSavedFile(good)
        slow.slowMs = 15_000; slow.clock = slowClock
        XCTAssertTrue(BackupSaveCheck.matches(slow, ok, clock: slowClock.clock))
        XCTAssertGreaterThan(slowClock.now, BackupSaveCheck.stallMs, "slower than the limit in all, never stalled")
        // Cancelled: at once, even with a provider that hangs.
        let hung = ScriptedSavedFile(good, .hangsBeforeOpening)
        XCTAssertFalse(BackupSaveCheck.matches(hung, ok, cancelled: { true }, clock: ScriptedReadBackClock(advancesOnWait: false).clock))
        XCTAssertTrue(hung.abandoned)
    }
}
