// The readings history against Android's TelemetryHistory, run by tools/ios/history-check.sh (golden):
// ios/Parity/history-v1.json holds a scripted month and a half of readings for two scooters and what Android's own class
// made of them (every table row, the latest snapshots, the charts' points at every window and over fixed ranges, the
// storage counts, a clear, and the size-pressure case); ios/Parity/history-android-db.bin is Android's database itself.
// Doubles compare by their bits. Apple platforms only (the Linux build has no SQLite).
//
// With VOLT_HISTORY_OUT set (history-check.sh check), the iPhone records the same script, moved to now, into
// $VOLT_HISTORY_OUT/iphone.db and writes its own reading of it; Android's TelemetryHistory then reads that file.
#if canImport(SQLite3)
import Foundation
import XCTest
@testable import VoltKit

final class TelemetryHistoryParityTests: XCTestCase {
    struct Golden {
        let json: [String: Any]
        var t0: Int64 { (json["t0"] as! NSNumber).int64Value }
        var clock: Int64 { (json["clock"] as! NSNumber).int64Value }
        var end: Int64 { (json["end"] as! NSNumber).int64Value }
        var steps: [[Any]] { json["steps"] as! [[Any]] }
    }

    static func golden() throws -> Golden {
        Golden(json: try JSONSerialization.jsonObject(with: Data(contentsOf: Parity.folder.appendingPathComponent("history-v1.json"))) as! [String: Any])
    }

    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-parity-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// A clock the test moves.
    final class Clock { var now: Int64 = 0 }

    static func history(_ file: URL, _ clock: Clock) -> TelemetryHistory {
        TelemetryHistory(file: file, now: { clock.now }, reply: { $0() })
    }

    static func double(_ hex: Any?) -> Double? {
        guard let s = hex as? String, let bits = UInt64(s, radix: 16) else { return nil }
        return Double(bitPattern: bits)
    }
    static func hex(_ d: Double) -> String { String(d.bitPattern, radix: 16) }

    /// HistoryCheck.snapshot: one scripted step as the snapshot Android records, walls moved by `shift`.
    static func snapshot(_ step: [Any], shift: Int64) -> (profile: String, snapshot: HistorySnapshot, session: Int64, enabled: Bool) {
        var readings = OrderedMap<HistoryReading>()
        for case let r as [Any] in step[5] as! [Any] {
            let key = r[0] as! String
            readings.put(key, HistoryReading(key: key, label: key, group: "Ride", value: r[1] as? String, unit: HistoryCatalog.unitFor(key),
                                             number: double(r[2]), capturedWallMs: (r[3] as! NSNumber).int64Value + shift, live: r[4] as! Bool))
        }
        var features = OrderedMap<Int>()
        for (k, v) in (step[6] as! [String: Any]).sorted(by: { $0.key < $1.key }) { features.put(k, (v as! NSNumber).intValue) }
        return (step[1] as! String, HistorySnapshot(readings: readings, features: features, capturedWallMs: (step[3] as! NSNumber).int64Value + shift),
                (step[2] as! NSNumber).int64Value, step[4] as! Bool)
    }

    /// Records the script as Android did: every step at one instant (Android's maintenance runs at the first record and
    /// not again inside the minute the recording takes), then retention at the end.
    static func record(_ g: Golden, into h: TelemetryHistory, _ clock: Clock, shift: Int64 = 0) throws {
        clock.now = g.clock + shift
        for step in g.steps {
            let s = snapshot(step, shift: shift)
            h.record(s.profile, s.snapshot, session: s.session, enabled: s.enabled)
        }
        h.drain()
        clock.now = g.end + shift
        try h.worker.sync { try TelemetryHistory.applyRetention(try h.database(), clock.now) }
    }

    static let A = "A0000000-0000-4000-8000-00000000000A", B = "B0000000-0000-4000-8000-00000000000B"
    static let chartKeys = ["battery_percent", "speed_kmh", "odometer_km", "voltage_v"]
    static let windows: [Int64] = [0, 3_600_000, 12 * 3_600_000, 7 * 86_400_000, 30 * 86_400_000, 365 * 86_400_000]

    /// The callback runs on the history's worker (reply runs it where it is): wait for it.
    static func wait<T>(_ call: (@escaping (T) -> Void) -> Void) -> T {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        call { result = $0; done.signal() }
        done.wait()
        return result!
    }

    /// HistoryCheck.readSide: the same reading of a database, as JSON-shaped values.
    static func readSide(_ h: TelemetryHistory, now: Int64, t0: Int64) throws -> [String: Any] {
        var tables: [String: Any] = [:]
        for table in ["profiles", "keys", "detail", "minute", "daily"] {
            _ = wait { h.storage($0) }
            tables[table] = try h.worker.sync { try dump(try h.database(), table) }
        }
        var latest: [String: Any] = [:], recorded: [String: Any] = [:]
        for profile in [A, B] {
            let snap: HistorySnapshot = wait { h.load(profile, $0) }
            var readings: [String: Any] = [:]
            for r in snap.readings.values {
                readings[r.key] = [NSNumber(value: r.capturedWallMs), r.value.map { $0 as Any } ?? NSNull(), r.number.map { hex($0) as Any } ?? NSNull()]
            }
            var features: [String: Any] = [:]
            for (k, v) in snap.features.entries { features[k] = NSNumber(value: v) }
            latest[profile] = [NSNumber(value: snap.capturedWallMs), readings, features]
        }
        for profile in [A, B] { recorded[profile] = (wait { h.recordedKeys(profile, $0) } as [String]).sorted() }
        var windowRows: [Any] = []
        for profile in [A, B] {
            for key in chartKeys {
                for window in windows {
                    let points: [HistoryPoint] = wait { h.queryWindow(profile, key, windowMs: window, to: now, $0) }
                    windowRows.append([profile, key, NSNumber(value: window), json(points)])
                }
            }
        }
        let day: Int64 = 86_400_000
        let ranges: [(Int64, Int64)] = [(now - 2 * 3_600_000, now), (now - 3 * day, now - 2 * day), (now - 20 * day, now - 10 * day), (t0, now), (t0 + 3 * day, t0 + 4 * day)]
        var rangeRows: [Any] = []
        for (from, to) in ranges {
            for key in chartKeys {
                let points: [HistoryPoint] = wait { h.query(A, key, from: from, to: to, $0) }
                rangeRows.append([key, NSNumber(value: from), NSNumber(value: to), json(points)])
            }
        }
        return ["tables": tables, "latest": latest, "recordedKeys": recorded, "windows": windowRows, "ranges": rangeRows]
    }

    static func json(_ points: [HistoryPoint]) -> [Any] {
        points.map { [NSNumber(value: $0.wallMs), hex($0.value), $0.gapBefore] as [Any] }
    }

    static func dump(_ db: HistorySQL, _ table: String) throws -> [Any] {
        let columns = table == "profiles" || table == "keys" ? 2 : table == "detail" ? 5 : 11
        return try db.query("SELECT * FROM " + table + " ORDER BY rowid").map { row in
            (0..<columns).map { i -> Any in
                let real = table == "detail" ? i == 3 : (i == 3 || i == 5)
                if case .null = row[i].raw { return NSNull() }
                if columns == 2 && i == 1 { return row[i].text ?? "" }
                if real { return hex(row[i].double) }
                return NSNumber(value: row[i].long)
            }
        }
    }

    /// Parsed JSON on both sides (so number and key-order spellings don't matter), compared part by part.
    static func same(_ mine: [String: Any], _ theirs: [String: Any], _ keys: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let normalised = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: mine)) as! [String: Any]
        for key in keys {
            let a = normalised[key] as AnyObject, b = theirs[key] as AnyObject
            XCTAssertTrue(a.isEqual(b), "\(key) differs from Android's", file: file, line: line)
        }
    }

    // MARK: the cases

    /// The iPhone records Android's script into the same rows, roll-ups, snapshots and chart points.
    func testRecordingTheScriptMatchesAndroid() throws {
        let g = try Self.golden()
        let clock = Clock()
        let h = Self.history(folder.appendingPathComponent(TelemetryHistory.NAME), clock)
        try Self.record(g, into: h, clock)
        let storage: TelemetryHistory.Storage = Self.wait { h.storage($0) }
        let expected = g.json["storage"] as! [Any]
        XCTAssertEqual([storage.detailedRows, storage.minuteRows, storage.dailyRows], expected.prefix(3).map { ($0 as! NSNumber).int64Value })
        XCTAssertEqual(storage.status, expected[3] as? String)
        let side = try Self.readSide(h, now: g.end, t0: g.t0)
        try Self.same(side, g.json, ["tables", "latest", "recordedKeys", "windows", "ranges"])
        let detail = (g.json["tables"] as! [String: Any])["detail"] as! [Any]
        XCTAssertGreaterThan(detail.count, 1000, "the script records thousands of detail rows")
        XCTAssertEqual(((side["tables"] as! [String: Any])["detail"] as! [Any]).count, detail.count)
        let points = (side["windows"] as! [[Any]]).reduce(0) { $0 + ($1[3] as! [Any]).count }
        XCTAssertGreaterThan(points, 100, "the charts' points are compared, not just empty lists")
        // Clearing one scooter.
        let _: Void = Self.wait { done in h.clear(Self.B) { done(()) } }
        let cleared: TelemetryHistory.Storage = Self.wait { h.storage($0) }
        let after = g.json["afterClearB"] as! [Any]
        XCTAssertEqual([cleared.detailedRows, cleared.minuteRows, cleared.dailyRows], after.prefix(3).map { ($0 as! NSNumber).int64Value })
        XCTAssertEqual(cleared.status, after[3] as? String)
    }

    /// Android's own database opens on the iPhone with the same rows, snapshots and chart points.
    func testAndroidsDatabaseReadsTheSame() throws {
        let g = try Self.golden()
        let file = folder.appendingPathComponent(TelemetryHistory.NAME)
        try FileManager.default.copyItem(at: Parity.folder.appendingPathComponent("history-android-db.bin"), to: file)
        let clock = Clock()
        clock.now = g.end
        let h = Self.history(file, clock)
        let side = try Self.readSide(h, now: g.end, t0: g.t0)
        try Self.same(side, g.json, ["tables", "latest", "recordedKeys", "windows", "ranges"])
    }

    /// Size pressure: above 20 MiB used, the oldest rows go 2000 at a time until 20 MiB or less (Android's numbers).
    func testSizePressurePrunesAsAndroid() throws {
        let g = try Self.golden()
        let expected = (g.json["pressure"] as! [Any]).map { ($0 as! NSNumber).int64Value }
        let clock = Clock()
        let h = Self.history(folder.appendingPathComponent("pressure").appendingPathComponent(TelemetryHistory.NAME), clock)
        _ = Self.wait { h.storage($0) }
        let result: [Int64] = try h.worker.sync {
            let db = try h.database()
            let inserted = try Self.fill(db, t0: g.t0)
            let before = try db.int("SELECT COUNT(*) FROM detail")
            try TelemetryHistory.applyRetention(db, g.t0 + 2 * 86_400_000)
            return [inserted, before, try db.int("SELECT COUNT(*) FROM detail"), try db.int("SELECT MIN(wall) FROM detail")]
        }
        XCTAssertEqual(result, expected)
        XCTAssertLessThan(result[2], result[1])
    }

    /// HistoryCheck.fill.
    static func fill(_ db: HistorySQL, t0: Int64) throws -> Int64 {
        try db.exec("INSERT OR IGNORE INTO profiles(id,name) VALUES(1,'" + A + "')")
        for k in 1...10 { try db.exec("INSERT OR IGNORE INTO keys(id,name) VALUES(\(k),'k\(k)')") }
        var n: Int64 = 0
        while try TelemetryHistory.usedBytes(db) <= 21 * 1024 * 1024 {
            try db.exec("BEGIN EXCLUSIVE")
            for _ in 0..<10_000 {
                let value: Double = Double(n % 997) / 7
                try db.exec("INSERT INTO detail(pid,kid,wall,value,session) VALUES(1,?,?,?,1)", [.int(n % 10 + 1), .int(t0 + (n / 10) * 1000), .double(value)])
                n += 1
            }
            try db.exec("COMMIT")
        }
        return n
    }

    /// history-check.sh check: the script moved to now, recorded into a database Android then reads.
    func testRecordForAndroidToRead() throws {
        guard let out = ProcessInfo.processInfo.environment["VOLT_HISTORY_OUT"] else { throw XCTSkip("history-check.sh check sets VOLT_HISTORY_OUT") }
        let g = try Self.golden()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let shift = now - g.end
        let folder = URL(fileURLWithPath: out)
        let file = folder.appendingPathComponent("record").appendingPathComponent(TelemetryHistory.NAME)
        let clock = Clock()
        let h = Self.history(file, clock)
        try Self.record(g, into: h, clock, shift: shift)
        h.close()
        h.drain()
        try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent("iphone.db"))
        // Its own reading, on a fresh instance as Android's will be.
        let reader = Self.history(file, clock)
        let side = try Self.readSide(reader, now: now, t0: g.t0 + shift)
        try JSONSerialization.data(withJSONObject: side).write(to: folder.appendingPathComponent("iphone-read.json"))
        try String(now).write(to: folder.appendingPathComponent("now"), atomically: true, encoding: .utf8)
        try String(g.t0 + shift).write(to: folder.appendingPathComponent("t0"), atomically: true, encoding: .utf8)
    }
}
#endif
