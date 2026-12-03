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
