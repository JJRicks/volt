// What opening a Data chart costs over a month of history at the detailed tier (one reading every 8 s for 30 days: the
// densest month the 24 MiB database cap holds, about 23 MiB; every 5 s or 6 s overflows it, SQLITE_FULL, on Android's
// database too; plus its minute and day buckets; VOLT_COST_STEP sets another step): every window's
// query runs on the history's own worker, so the caller (the main thread in the app) gets control back at once, and the
// answer stays within the chart's 600-odd points. Apple platforms only (the Linux build has no SQLite).
#if canImport(SQLite3)
import Foundation
import XCTest
@testable import VoltKit

final class DataTabsHistoryCostTests: XCTestCase {
    func testAMonthAtTheDetailedTierOpensEveryWindowOffTheCallersThread() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("volt-history-cost-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now: Int64 = 1_764_806_400_000
        let history = TelemetryHistory(file: folder.appendingPathComponent(TelemetryHistory.NAME), now: { now }, reply: { $0() })
        let start = now - 30 * 86_400_000
        let step = Int64(ProcessInfo.processInfo.environment["VOLT_COST_STEP"] ?? "8")!
        let detailRows: Int64 = 30 * 86_400 / step
        let filled = Date()
        try history.worker.sync {
            let db = try history.database()
            try db.exec("INSERT INTO profiles(id,name) VALUES(1,'p')")
            try db.exec("INSERT INTO keys(id,name) VALUES(1,'battery_percent')")
            try db.exec("BEGIN")
            // A session per day; the value a slow saw-tooth.
            try db.exec("WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i<?) "
                        + "INSERT INTO detail(pid,kid,wall,value,session) SELECT 1,1,?+i*?,20+(i%1440)*0.05,i/? FROM n",
                        [.int(detailRows - 1), .int(start), .int(step * 1000), .int(86_400 / step)])
            for (table, width) in [("minute", Int64(60_000)), ("daily", Int64(86_400_000))] {
                try db.exec("INSERT INTO " + table + "(pid,kid,bucket,total,samples,last_value,first_wall,last_wall,first_session,last_session,gaps) "
                            + "SELECT 1,1,wall/?*?,SUM(value),COUNT(*),MAX(value),MIN(wall),MAX(wall),MIN(session),MAX(session),0 "
                            + "FROM detail GROUP BY wall/?", [.int(width), .int(width), .int(width)])
            }
            try db.exec("COMMIT")
        }
        let fillSeconds = Date().timeIntervalSince(filled)
        let counts: [Int64] = try history.worker.sync {
            let db = try history.database()
            return try ["detail", "minute", "daily"].map { try db.int("SELECT COUNT(*) FROM " + $0) }
        }
        XCTAssertEqual(counts[0], detailRows)
        var lines: [String] = ["filled \(counts) rows in " + String(format: "%.2f", fillSeconds) + " s, " + String(history.bytes() / 1_048_576) + " MiB"]
        for (index, window) in StatsChartRules.windows.enumerated() {
            let done = expectation(description: "window \(index)")
            var points: [HistoryPoint] = []
            let asked = Date()
            history.queryWindow("p", "battery_percent", windowMs: window, to: now) { points = $0; done.fulfill() }
            let returned = Date().timeIntervalSince(asked)
            wait(for: [done], timeout: 60)
            let answered = Date().timeIntervalSince(asked)
            // The caller only queues the query: well under a frame (16 ms), however large the history.
            XCTAssertLessThan(returned, 0.016, "window \(index): the caller waited")
            XCTAssertFalse(points.isEmpty, "window \(index)")
            XCTAssertLessThanOrEqual(points.count, 620, "window \(index)")
            let series = StatsChartSeries.make(key: "battery_percent", saved: points, tail: [], windowMs: window, wallNow: now, units: "mi", temperature: "c")
            XCTAssertEqual(series.points.count, points.filter { window == 0 || $0.wallMs >= now - window }.count)
            lines.append("window \(StatsChartRules.windowLabelKeys[index]): returned in " + String(format: "%.3f", returned * 1000) + " ms, "
                         + "\(points.count) points in " + String(format: "%.1f", answered * 1000) + " ms")
        }
        print("DataTabsHistoryCost\n" + lines.joined(separator: "\n"))
    }
}
#endif
