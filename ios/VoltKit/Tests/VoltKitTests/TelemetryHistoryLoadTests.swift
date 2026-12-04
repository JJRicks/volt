// The readings history under load, off the caller's thread, and a backup taken mid-write. Apple platforms only (SQLite).
#if canImport(SQLite3)
import Foundation
import SQLite3
import XCTest
@testable import VoltKit

final class TelemetryHistoryLoadTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-load-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    static let keys = ["battery_percent", "voltage_v", "current_a", "power_w", "temperature_c", "speed_kmh", "odometer_km", "remaining_range_km"]

    static func snapshot(_ wall: Int64, _ i: Int) -> HistorySnapshot {
        var readings = OrderedMap<HistoryReading>()
        for (k, key) in keys.enumerated() {
            let value = Double((i * 7 + k * 13) % 1000) / 10
            readings.put(key, HistoryReading(key: key, label: key, group: "Ride", value: "\(value)", unit: HistoryCatalog.unitFor(key),
                                             number: value, capturedWallMs: wall, live: true))
        }
        return HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: wall)
    }

    /// Records are queued and return at once: the caller (the main thread in the app) never waits for SQLite.
    func testRecordingNeverRunsOnTheCallersThread() throws {
        final class Clock: @unchecked Sendable { var now: Int64 = 1_800_000_000_000 }
        let clock = Clock()
        let h = TelemetryHistory(file: folder.appendingPathComponent(TelemetryHistory.NAME), now: { clock.now }, reply: { $0() })
        var threads: Set<Bool> = []
        let lock = NSLock()
        for i in 0..<200 {
            h.record("A", Self.snapshot(clock.now + Int64(i) * 5000, i), session: 1, enabled: true)
        }
        h.storage { _ in lock.lock(); threads.insert(Thread.isMainThread); lock.unlock() }
        h.drain()
        XCTAssertEqual(threads, [false], "the worker answers, never the caller's thread")
        let rows: Int64 = try h.worker.sync { try h.database().int("SELECT COUNT(*) FROM detail") }
        XCTAssertEqual(rows, 200 * Int64(Self.keys.count))
    }

    /// A backup while records keep coming: pauseForBackup lets what was accepted finish, closes the file and holds new
    /// work; the copy is a whole database; new records then land after resume.
    func testABackupMidWriteCopiesAWholeDatabase() throws {
        let file = folder.appendingPathComponent(TelemetryHistory.NAME)
        let h = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        for i in 0..<300 { h.record("A", Self.snapshot(1_800_000_000_000 + Int64(i) * 5000, i), session: 1, enabled: true) }
        let writer = DispatchQueue(label: "writer")
        writer.async { for i in 300..<600 { h.record("A", Self.snapshot(1_800_000_000_000 + Int64(i) * 5000, i), session: 1, enabled: true) } }
        h.pauseForBackup()
        let copy = folder.appendingPathComponent("copy.db")
        try FileManager.default.copyItem(at: file, to: copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + "-journal"), "no transaction open while paused")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "PRAGMA integrity_check", -1, &statement, nil)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(String(cString: sqlite3_column_text(statement, 0)), "ok")
        sqlite3_finalize(statement)
        sqlite3_close(db)
        try SQLiteHistoryDatabase(now: { 1_800_000_000_000 }).validate(copy)
        h.resumeAfterBackup()
        writer.sync {}
        h.drain()
        let rows: Int64 = try h.worker.sync { try h.database().int("SELECT COUNT(*) FROM detail") }
        XCTAssertEqual(rows, 600 * Int64(Self.keys.count), "nothing lost across the pause")
    }

    /// The pause's gap forced: a write accepted while pauseForBackup closes the file (the backup test's writer thread)
    /// must wait for resumeAfterBackup. It used to run between the close and the queue being held, reopening the file
    /// and writing into it while the backup copied it as paused (#753's hosted run: a journal while paused).
    func testAWriteAcceptedDuringThePauseWaitsForTheResume() throws {
        let file = folder.appendingPathComponent(TelemetryHistory.NAME)
        let h = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        h.record("A", Self.snapshot(1_800_000_000_000, 0), session: 1, enabled: true)
        h.drain()
        let perSnapshot = Int64(Self.keys.count)
        XCTAssertEqual(try Self.rows(file), perSnapshot)
        h.afterPauseClosed = {
            // The write comes in as the pause closes the file. Wait (up to 1 s) for the worker to take anything
            // queued behind it: a held queue never does, so the wait only bounds the old gap.
            h.record("A", Self.snapshot(1_800_000_000_000 + 5000, 1), session: 1, enabled: true)
            let ran = DispatchSemaphore(value: 0)
            h.worker.async { ran.signal() }
            _ = ran.wait(timeout: .now() + 1)
        }
        h.pauseForBackup()
        h.afterPauseClosed = nil
        XCTAssertEqual(try Self.rows(file), perSnapshot, "the file doesn't change while paused")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + "-journal"), "no transaction open while paused")
        h.resumeAfterBackup()
        h.drain()
        XCTAssertEqual(try Self.rows(file), 2 * perSnapshot, "the held write lands after the resume, not dropped")
        h.close()
    }

    /// AppSession.restart replaces the model while its history may still have writes queued (the gate holds them, as a
    /// busy worker would). The new model's history waits for them and the old one's close, so a clear right after the
    /// restart isn't undone by an old write recreating the cleared scooter.
    func testAClosedHistorysQueuedWriteLandsBeforeTheNextOnesClear() throws {
        let file = folder.appendingPathComponent(TelemetryHistory.NAME)
        let old = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        let gate = DispatchSemaphore(value: 0)
        old.worker.async { gate.wait() }
        old.record("A", Self.snapshot(1_800_000_000_000, 0), session: 1, enabled: true)
        old.close()
        XCTAssertTrue(old.isClosed)
        let new = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        let cleared = DispatchSemaphore(value: 0)
        new.clear("A") { cleared.signal() }
        // Without the hand-over the clear runs now, ahead of the held write; with it, it waits (this bounds that wait).
        _ = cleared.wait(timeout: .now() + 1)
        gate.signal()
        old.drain()
        var keys: [String] = ["unset"]
        var latest = HistorySnapshot.empty
        new.recordedKeys("A") { keys = $0 }
        new.load("A") { latest = $0 }
        new.drain()
        XCTAssertEqual(keys, [], "the old write landed first and the clear removed it")
        XCTAssertTrue(latest.readings.isEmpty)
        XCTAssertEqual(try Self.rows(file), 0)
        new.close()
    }

    /// The same hand-over against the new model's newer rows: the old history's older snapshot (same minute) lands
    /// first, so the latest snapshot (INSERT OR REPLACE) and each minute's last value are the new session's.
    func testAClosedHistorysQueuedWriteDoesntReplaceTheNextOnesNewerRows() throws {
        let file = folder.appendingPathComponent(TelemetryHistory.NAME)
        let t0: Int64 = 1_800_000_000_000
        let old = TelemetryHistory(file: file, now: { t0 }, reply: { $0() })
        let gate = DispatchSemaphore(value: 0)
        old.worker.async { gate.wait() }
        old.record("A", Self.snapshot(t0, 0), session: 1, enabled: true)
        old.close()
        let new = TelemetryHistory(file: file, now: { t0 + 5000 }, reply: { $0() })
        new.record("A", Self.snapshot(t0 + 5000, 1), session: 2, enabled: true)
        let written = DispatchSemaphore(value: 0)
        new.load("A") { _ in written.signal() }
        // Without the hand-over the new rows land now, ahead of the held write; with it, they wait (this bounds that wait).
        _ = written.wait(timeout: .now() + 1)
        gate.signal()
        old.drain()
        var latest = HistorySnapshot.empty
        new.load("A") { latest = $0 }
        new.drain()
        XCTAssertEqual(latest.capturedWallMs, t0 + 5000, "the latest snapshot is the new session's")
        let lastWalls: [Int64] = try new.worker.sync { try new.database().query("SELECT DISTINCT last_wall FROM minute").compactMap { $0[0].int } }
        XCTAssertEqual(lastWalls, [t0 + 5000], "each minute's last value is the new session's")
        XCTAssertEqual(try Self.rows(file), 2 * Int64(Self.keys.count), "both writes kept")
        new.close()
    }

    /// Closing a paused history lifts the pause: its held work runs, then the close, so nothing waits on it forever.
    func testClosingAPausedHistoryRunsItsHeldWork() throws {
        let file = folder.appendingPathComponent(TelemetryHistory.NAME)
        let h = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        h.pauseForBackup()
        h.record("A", Self.snapshot(1_800_000_000_000, 0), session: 1, enabled: true)
        h.close()
        h.drain()
        XCTAssertEqual(try Self.rows(file), Int64(Self.keys.count))
        let next = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        next.drain()
        next.close()
    }

    static func rows(_ file: URL) throws -> Int64 {
        var db: OpaquePointer?
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); throw CocoaError(.fileReadUnknown) }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM detail", -1, &statement, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw CocoaError(.fileReadCorruptFile) }
        return sqlite3_column_int64(statement, 0)
    }

    /// #738 r1 F09: a malformed latest snapshot (a hand-edited restore) doesn't fail every later write for its scooter:
    /// the next record replaces it and its rows land.
    func testAMalformedLatestSnapshotIsReplaced() throws {
        let file = folder.appendingPathComponent(TelemetryHistory.NAME)
        let first = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        first.record("A", Self.snapshot(1_800_000_000_000, 0), session: 1, enabled: true)
        try first.worker.sync { try first.database().exec("UPDATE latest SET data='{not json' WHERE profile='A'") }
        first.close(); first.drain()
        let h = TelemetryHistory(file: file, now: { 1_800_000_000_000 }, reply: { $0() })
        h.record("A", Self.snapshot(1_800_000_005_000, 1), session: 1, enabled: true)
        var snapshot = HistorySnapshot.empty
        h.load("A") { snapshot = $0 }
        h.drain()
        XCTAssertEqual(h.status, TelemetryHistory.STORED)
        XCTAssertEqual(snapshot.capturedWallMs, 1_800_000_005_000)
        XCTAssertEqual(snapshot.readings.values.count, Self.keys.count)
        let rows: Int64 = try h.worker.sync { try h.database().int("SELECT COUNT(*) FROM detail") }
        XCTAssertEqual(rows, 2 * Int64(Self.keys.count))
    }

    /// A week of detail at Android's rate (a snapshot of eight readings every five seconds), recorded and read back,
    /// prints its numbers. Opt-in (VOLT_HISTORY_WEEK=1): it writes about a million rows and takes a while; it asserts
    /// what was kept, never how long it took.
    func testAWeekOfDetail() throws {
        guard ProcessInfo.processInfo.environment["VOLT_HISTORY_WEEK"] != nil else { throw XCTSkip("VOLT_HISTORY_WEEK=1 runs the week") }
        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var value: Int64 = 0
            var now: Int64 { get { lock.lock(); defer { lock.unlock() }; return value } set { lock.lock(); value = newValue; lock.unlock() } }
        }
        let start: Int64 = 1_800_000_000_000, clock = Clock()
        clock.now = start
        let h = TelemetryHistory(file: folder.appendingPathComponent(TelemetryHistory.NAME), now: { clock.now }, reply: { $0() })
        let records = 7 * 17_280
        let began = Date()
        var slowestCall = 0.0
        for i in 0..<records {
            let wall = start + Int64(i) * 5000
            clock.now = wall
            let t = Date()
            h.record("A", Self.snapshot(wall, i), session: Int64(1 + i / 1440), enabled: true)
            slowestCall = max(slowestCall, Date().timeIntervalSince(t))
            if i % 5000 == 0 { h.drain() }
        }
        h.drain()
        let recorded = Date().timeIntervalSince(began)
        let storage: TelemetryHistory.Storage = { var s: TelemetryHistory.Storage?; h.storage { s = $0 }; h.drain(); return s! }()
        let q = Date()
        var points: [HistoryPoint] = []
        h.queryWindow("A", "speed_kmh", windowMs: 7 * 86_400_000, to: clock.now) { points = $0 }
        h.drain()
        let weekQuery = Date().timeIntervalSince(q)
        let q2 = Date()
        var recent: [HistoryPoint] = []
        h.queryWindow("A", "speed_kmh", windowMs: 3_600_000, to: clock.now) { recent = $0 }
        h.drain()
        let hourQuery = Date().timeIntervalSince(q2)
        print(String(format: "history week: %d records (%d readings) in %.1f s (%.2f ms each on the worker); slowest record() call %.2f ms; %.1f MiB; detail %lld, minute %lld, daily %lld; 7-day chart %d points in %.0f ms; 1-hour chart %d points in %.0f ms",
                     records, records * Self.keys.count, recorded, recorded * 1000 / Double(records), slowestCall * 1000, Double(storage.bytes) / 1_048_576,
                     storage.detailedRows, storage.minuteRows, storage.dailyRows, points.count, weekQuery * 1000, recent.count, hourQuery * 1000))
        XCTAssertLessThanOrEqual(storage.bytes, TelemetryHistory.LIMIT_BYTES)
        XCTAssertLessThanOrEqual(points.count, 601)
        XCTAssertGreaterThan(recent.count, 0)
    }
}
#endif
