// The history database on SQLite (Apple only: the Linux build has no SQLite headers, so this file's cases skip there).
import XCTest
@testable import VoltKit
#if canImport(SQLite3)
import SQLite3
#endif

final class SQLiteHistoryTests: XCTestCase {
    #if canImport(SQLite3)
    var scratch: URL!
    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-sqlite-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    /// TelemetryHistory's schema (version 1), with rows.
    func database(_ name: String, version: Int = 1, extra: String? = nil, rows: [String]) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var sql = ["PRAGMA user_version=\(version)", "PRAGMA auto_vacuum=INCREMENTAL",
                   "CREATE TABLE latest(profile TEXT PRIMARY KEY,data TEXT NOT NULL)",
                   "CREATE TABLE profiles(id INTEGER PRIMARY KEY,name TEXT UNIQUE NOT NULL)",
                   "CREATE TABLE keys(id INTEGER PRIMARY KEY,name TEXT UNIQUE NOT NULL)",
                   "CREATE TABLE detail(pid INTEGER,kid INTEGER,wall INTEGER,value REAL,session INTEGER,UNIQUE(pid,kid,wall))"]
        for t in ["minute", "daily"] {
            sql.append("CREATE TABLE \(t)(pid INTEGER,kid INTEGER,bucket INTEGER,total REAL,samples INTEGER,last_value REAL,first_wall INTEGER,last_wall INTEGER,first_session INTEGER,last_session INTEGER,gaps INTEGER,UNIQUE(pid,kid,bucket))")
        }
        if let extra { sql.append(extra) }
        for statement in sql + rows { XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK, statement) }
        return url
    }
    func query(_ url: URL, _ sql: String) throws -> [[String?]] { try SQLiteHistoryDatabase.Connection(url, readOnly: true).rows(sql) }
    let now: Int64 = 1_800_000_000_000

    /// Another connection holding the file's lock when a write comes (BEGIN EXCLUSIVE, as TelemetryHistory's own writes
    /// take it): the write waits for the lock, as Android's connection waits (BUSY_TIMEOUT_MS), instead of being dropped.
    /// Before the busy timeout every such write failed with SQLITE_BUSY and nothing was kept (BackgroundConnectionTests'
    /// testConnectedReadingsGoIntoTheHistory under load: keys [], no snapshot).
    func testAWriteWaitsForAnotherConnectionsLockInsteadOfBeingDropped() throws {
        let url = scratch.appendingPathComponent("busy.db")
        let first = TelemetryHistory(file: url, now: { self.now })
        let opened = expectation(description: "created")
        first.storage { _ in opened.fulfill() } // creates the file and its tables
        wait(for: [opened], timeout: 30)
        var holder: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &holder), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(holder, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        let history = TelemetryHistory(file: url, now: { self.now })
        var readings = OrderedMap<HistoryReading>()
        readings.put("battery_percent", HistoryReading(key: "battery_percent", label: "Battery", group: "Battery", value: "67 %",
                                                       unit: HistoryCatalog.unitFor("battery_percent"), number: 67, capturedWallMs: now, live: true))
        history.record("p1", HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: now), session: 1, enabled: true)
        // The lock goes 300 ms later, well inside the busy timeout (the write is already waiting on the worker).
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            sqlite3_exec(holder, "COMMIT", nil, nil, nil)
            sqlite3_close(holder)
        }
        let looked = expectation(description: "read back")
        var keys: [String] = []
        var latest = HistorySnapshot.empty
        history.recordedKeys("p1") { found in
            keys = found
            history.load("p1") { latest = $0; looked.fulfill() }
        }
        wait(for: [looked], timeout: 30)
        XCTAssertEqual(keys, ["battery_percent"], "the timeline row was written once the lock went")
        XCTAssertEqual(latest.readings["battery_percent"]?.number, 67, "and the latest snapshot")
        XCTAssertNotEqual(history.status, TelemetryHistory.UNAVAILABLE_LIVE)
        history.close()
        first.close()
    }

    func testValidatesAsAndroidDoes() throws {
        let history = SQLiteHistoryDatabase(now: { self.now })
        XCTAssertNoThrow(try history.validate(try database("good.db", rows: [])))
        let refusals: [(URL, String)] = [
            (try database("newer.db", version: 2, rows: []), "backup_engine_backup_history_database_damaged"),
            (try database("view.db", extra: "CREATE VIEW v AS SELECT 1", rows: []), "backup_engine_backup_history_database_unsupported"),
            (try database("table.db", extra: "CREATE TABLE extra(x)", rows: []), "backup_engine_backup_history_database_unsupported"),
        ]
        for (url, key) in refusals { XCTAssertThrowsError(try history.validate(url)) { XCTAssertEqual(($0 as? BackupError)?.key, key, url.lastPathComponent) } }
        let text = scratch.appendingPathComponent("text.db")
        try Data("VOLTTESTDB\n".utf8).write(to: text)
        XCTAssertThrowsError(try history.validate(text)) { XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_backup_history_database_invalid") }
        // Missing a column: a table with Android's name but another shape.
        let url = scratch.appendingPathComponent("shape.db")
        var db: OpaquePointer?
        sqlite3_open(url.path, &db)
        for s in ["PRAGMA user_version=1", "CREATE TABLE latest(profile TEXT PRIMARY KEY)", "CREATE TABLE profiles(id INTEGER PRIMARY KEY,name TEXT)",
                  "CREATE TABLE keys(id INTEGER PRIMARY KEY,name TEXT)", "CREATE TABLE detail(pid,kid,wall,value,session)",
                  "CREATE TABLE minute(pid,kid,bucket,total,samples,last_value,first_wall,last_wall,first_session,last_session,gaps)",
                  "CREATE TABLE daily(pid,kid,bucket,total,samples,last_value,first_wall,last_wall,first_session,last_session,gaps)"] { sqlite3_exec(db, s, nil, nil, nil) }
        sqlite3_close(db)
        XCTAssertThrowsError(try history.validate(url)) { XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_backup_history_database_missing") }
    }

    func testMergeKeepsThisPhonesRowsAndRemapsTheBackups() throws {
        let day = SQLiteHistoryDatabase.DAY
        let live = try database("live.db", rows: [
            "INSERT INTO profiles(id,name) VALUES(1,'C')", "INSERT INTO keys(id,name) VALUES(1,'speed')",
            "INSERT INTO detail VALUES(1,1,\(now - day),50,1)",
            "INSERT INTO latest VALUES('C','{\"wall\":\(now - day)}')"])
        let incoming = try database("in.db", rows: [
            "INSERT INTO profiles(id,name) VALUES(7,'a0000000'),(8,'b0000000')", "INSERT INTO keys(id,name) VALUES(3,'battery'),(4,'speed')",
            "INSERT INTO detail VALUES(7,4,\(now - day),99,2)", "INSERT INTO detail VALUES(7,3,\(now - 2 * day),80,2)",
            "INSERT INTO detail VALUES(8,3,\(now - 30 * day),70,3)",
            "INSERT INTO latest VALUES('a0000000','{\"wall\":\(now - 3 * day)}')", "INSERT INTO latest VALUES('b0000000','{\"wall\":\(now - 2 * day)}')"])
        let out = scratch.appendingPathComponent("merged/merged.db")
        let history = SQLiteHistoryDatabase(now: { self.now })
        try history.merge(live: live, incoming: incoming, mapping: ["a0000000": "C", "b0000000": "B"], out: out)
        XCTAssertNoThrow(try history.validate(out))
        XCTAssertEqual(try history.profiles(out).sorted(), ["B", "C"])
        let speed = try query(out, "SELECT d.value FROM detail d JOIN profiles p ON p.id=d.pid JOIN keys k ON k.id=d.kid WHERE p.name='C' AND k.name='speed'")
        XCTAssertEqual(speed.map { $0[0] }, ["50.0"], "this phone's row wins on the same key and time")
        let battery = try query(out, "SELECT d.value FROM detail d JOIN profiles p ON p.id=d.pid JOIN keys k ON k.id=d.kid WHERE p.name='C' AND k.name='battery'")
        XCTAssertEqual(battery.map { $0[0] }, ["80.0"], "the backup's row added under the mapped scooter")
        XCTAssertTrue(try query(out, "SELECT 1 FROM detail d JOIN profiles p ON p.id=d.pid WHERE p.name='B'").isEmpty, "older than seven days: pruned by retention")
        XCTAssertEqual(try query(out, "SELECT profile FROM latest ORDER BY profile").map { $0[0] }, ["B", "C"], "this phone's snapshot kept, the backup's added for B")
        XCTAssertEqual(try query(out, "SELECT 1 FROM detail").count, try query(live, "SELECT 1 FROM detail").count + 1, "the live file untouched, the copy merged")
        // Without a live database: the backup's rows alone, remapped.
        let fresh = scratch.appendingPathComponent("fresh.db")
        try history.merge(live: nil, incoming: incoming, mapping: ["a0000000": "A"], out: fresh)
        XCTAssertEqual(try history.profiles(fresh), ["A"])
        // A damaged last-seen time out of Int64's range is clamped as Java's (long) cast does, never a trap.
        let huge = try database("huge.db", rows: ["INSERT INTO profiles(id,name) VALUES(1,'a0000000')", "INSERT INTO latest VALUES('a0000000','{\"wall\":1e19}')"])
        let clamped = scratch.appendingPathComponent("clamped.db")
        XCTAssertNoThrow(try history.merge(live: nil, incoming: huge, mapping: ["a0000000": "A"], out: clamped))
        XCTAssertEqual(try history.profiles(clamped), ["A"])
        // Renaming a staged copy's profiles (AppBackup.canonicalize).
        try history.rename(incoming, ["a0000000": "A0000000", "b0000000": "B0000000"])
        XCTAssertEqual(try history.profiles(incoming).sorted(), ["A0000000", "B0000000"])
    }
    #else
    func testSQLiteNeedsApple() throws { throw XCTSkip("The Linux test build has no SQLite headers: the history database is Apple-only (SQLiteHistoryDatabase.swift)") }
    #endif
}
