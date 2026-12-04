// record() keeps one transaction per call (Android's record), and the DEBUG recordAll that renders use writes the same
// rows in one transaction. Apple platforms only (SQLite).
#if canImport(SQLite3) && DEBUG
import Foundation
import XCTest
@testable import VoltKit

final class TelemetryHistoryBulkTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-bulk-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    static let now: Int64 = 1_800_000_000_000

    /// Six hours of five-second snapshots crossing a day boundary, a new session each hour, every fifth snapshot
    /// missing a reading (merged with the one before) and every seventh with history switched off.
    static func made() -> [(snapshot: HistorySnapshot, session: Int64, enabled: Bool)] {
        let start = now - 6 * 3_600_000
        return (0..<(6 * 720)).map { i in
            let wall = start + Int64(i) * 5000
            var snapshot = TelemetryHistoryLoadTests.snapshot(wall, i)
            if i % 5 == 0 {
                var readings = OrderedMap<HistoryReading>()
                for (key, reading) in snapshot.readings.entries where key != "speed_kmh" { readings.put(key, reading) }
                snapshot = HistorySnapshot(readings: readings, features: snapshot.features, capturedWallMs: wall)
            }
            return (snapshot, 1 + Int64(i / 720), i % 7 != 0)
        }
    }

    func history(_ name: String) -> TelemetryHistory {
        TelemetryHistory(file: folder.appendingPathComponent(name), now: { Self.now }, reply: { $0() })
    }

    /// Every table's rows, in a fixed order.
    func rows(_ h: TelemetryHistory) throws -> [String: [String]] {
        try h.worker.sync {
            let db = try h.database()
            var out: [String: [String]] = [:]
            for (table, order) in [("latest", "profile"), ("profiles", "id"), ("keys", "id"), ("detail", "pid,kid,wall"),
                                   ("minute", "pid,kid,bucket"), ("daily", "pid,kid,bucket")] {
                out[table] = try db.query("SELECT * FROM " + table + " ORDER BY " + order).map { row in
                    row.map { "\($0.raw)" }.joined(separator: "|")
                }
            }
            return out
        }
    }

    /// The transaction statements in `statements`, and whether every write sits between the BEGIN and the COMMIT.
    static func transactions(_ statements: [String]) -> (bounds: [String], writesInside: Bool) {
        let bounds = statements.filter { $0.hasPrefix("BEGIN") || $0 == "COMMIT" || $0 == "ROLLBACK" }
        guard let begin = statements.firstIndex(of: "BEGIN EXCLUSIVE"), let commit = statements.lastIndex(of: "COMMIT") else { return (bounds, false) }
        let writes = statements.indices.filter { statements[$0].hasPrefix("INSERT") || statements[$0].hasPrefix("UPDATE") }
        return (bounds, writes.allSatisfy { $0 > begin && $0 < commit })
    }

    /// Production record(), as Android's record: one BEGIN EXCLUSIVE…COMMIT of its own each call, every write inside
    /// it, the connection out of any transaction before and after every record.
    func testRecordRunsOneTransactionOfItsOwnEachCall() throws {
        let h = history("each.db")
        try h.worker.sync { try h.database().traceStatements() }
        var seen = 0
        for (i, m) in Self.made().prefix(600).enumerated() {
            XCTAssertTrue(try h.autocommitNow(), "no transaction open before record \(i)")
            h.record("A", m.snapshot, session: m.session, enabled: m.enabled)
            h.drain()
            XCTAssertTrue(try h.autocommitNow(), "record \(i) committed its own transaction")
            let statements: [String] = try h.worker.sync { try h.database().statements }
            let call = Array(statements[seen...])
            seen = statements.count
            let t = Self.transactions(call)
            XCTAssertEqual(t.bounds, ["BEGIN EXCLUSIVE", "COMMIT"], "record \(i)")
            XCTAssertTrue(t.writesInside, "record \(i)")
            XCTAssertEqual(call.last, "COMMIT", "record \(i)")
        }
        XCTAssertEqual(h.status, TelemetryHistory.STORED)
    }

    func compare(_ made: [(snapshot: HistorySnapshot, session: Int64, enabled: Bool)], _ name: String) throws {
        let each = history(name + "-each.db")
        for m in made { each.record("A", m.snapshot, session: m.session, enabled: m.enabled) }
        each.drain()
        let bulk = history(name + "-bulk.db")
        try bulk.worker.sync { try bulk.database().traceStatements() }
        // recordAll takes one enabled flag per call: the runs of each, in order.
        var calls = 0
        var run: [(snapshot: HistorySnapshot, session: Int64)] = []
        var runEnabled = made[0].enabled
        for m in made {
            if m.enabled != runEnabled { bulk.recordAll("A", run, enabled: runEnabled); calls += 1; run = []; runEnabled = m.enabled }
            run.append((m.snapshot, m.session))
        }
        bulk.recordAll("A", run, enabled: runEnabled)
        calls += 1
        bulk.drain()
        XCTAssertTrue(try bulk.autocommitNow(), name)
        XCTAssertEqual(bulk.status, TelemetryHistory.STORED, name)
        let statements: [String] = try bulk.worker.sync { try bulk.database().statements }
        XCTAssertEqual(Self.transactions(statements).bounds, Array(repeating: ["BEGIN EXCLUSIVE", "COMMIT"], count: calls).flatMap { $0 },
                       name + ": one transaction per recordAll call")
        let a = try rows(each), b = try rows(bulk)
        for table in ["latest", "profiles", "keys", "detail", "minute", "daily"] {
            XCTAssertFalse(a[table, default: []].isEmpty, name + " " + table)
            XCTAssertEqual(a[table], b[table], name + " " + table)
        }
        let enabledCount = made.filter(\.enabled).count, short = made.filter { $0.enabled && $0.snapshot.readings["speed_kmh"] == nil }.count
        XCTAssertEqual(a["detail"]?.count, enabledCount * TelemetryHistoryLoadTests.keys.count - short, name)
    }

    /// recordAll (renders and tests only) writes exactly the rows one record() per snapshot writes, in one transaction
    /// per call, and leaves none open: everything in one call, and runs with history on and off.
    func testRecordAllWritesTheSameRowsAsOneRecordPerSnapshot() throws {
        try compare(Self.made().map { ($0.snapshot, $0.session, true) }, "one call")
        try compare(Self.made(), "on and off")
    }

    /// recordsOff (tests only): record() and recordAll() keep nothing, not even the latest snapshot.
    func testRecordsOffKeepsNothing() throws {
        let h = history("off.db")
        h.recordsOff = true
        let made = Self.made().prefix(100)
        for m in made { h.record("A", m.snapshot, session: m.session, enabled: true) }
        h.recordAll("A", made.map { ($0.snapshot, $0.session) }, enabled: true)
        h.drain()
        XCTAssertEqual(try rows(h).values.map(\.count).reduce(0, +), 0)
    }
}
#endif
