// Replays Data's tabs' golden cases (ios/Parity/data-tabs-v1.json, written from Volt's Java by
// tests/ParityExportDataTabs.java): the favourites' order, the chart windows and their words, unit symbols, the
// simulation's chart previews (sin: compared within 1e-9 relative), ChartScale on a relative axis for the synthetic
// series (log10/pow: within 1e-9), the Overview's range headline and words, and Diagnostics' payload block.
import Foundation
import XCTest
@testable import VoltKit

final class DataTabsParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("data-tabs-v1.json") }
    private func close(_ a: Double, _ b: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        if a == b { return }
        XCTAssertLessThanOrEqual(abs(a - b), 1e-9 * max(abs(a), abs(b)), "\(what): \(a) vs \(b)", file: file, line: line)
    }

    func testFavouriteOrderResolvesMovesAndEncodes() throws {
        let cases = try XCTUnwrap(try json()["favourites"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 8)
        var moves = 0
        for c in cases {
            let order = StatsFavouriteOrder.resolve(c["saved"] as? String, readings: Set(c["readings"] as! [String]),
                                                    charts: Set(c["charts"] as! [String]), catalog: c["catalog"] as! [String])
            XCTAssertEqual(order, c["order"] as! [String], "\(c)")
            XCTAssertEqual(StatsFavouriteOrder.encode(order), c["encoded"] as? String)
            for m in c["moves"] as! [[String: Any]] {
                var moved = order
                let result = StatsFavouriteOrder.move(&moved, m["id"] as! String, m["direction"] as! Int)
                XCTAssertEqual(result, m["result"] as? Bool, "\(m)")
                XCTAssertEqual(moved, m["after"] as! [String], "\(m)")
                moves += 1
            }
        }
        XCTAssertGreaterThan(moves, 60)
    }

    func testWindowsWordsAndUnitSymbols() throws {
        let j = try json()
        XCTAssertEqual(StatsChartRules.windows, (j["windows"] as! [NSNumber]).map { $0.int64Value })
        XCTAssertEqual(StatsChartRules.windowLabels(), j["windowLabels"] as! [String])
        for pair in j["unitSymbols"] as! [[String]] { XCTAssertEqual(StatsChartRules.unitSymbol(pair[0]), pair[1], pair[0]) }
    }

    /// ScooterSimulation.historyValue in its parked scene: uses sin, so within 1e-9 relative.
    func testSimulationPreviewsMatchTheParkedScene() throws {
        let j = try json()
        XCTAssertEqual(j["simulationScene"] as? String, "PARKED")
        var values = 0
        for c in j["simulation"] as! [[String: Any]] {
            let key = c["key"] as! String, base = Parity.double(c["base"])!
            for (i, v) in (c["values"] as! [Any]).enumerated() {
                close(StatsChartRules.simulationValue(key, base: base, fraction: Double(i) / 119), Parity.double(v)!, "\(key) #\(i)")
                values += 1
            }
        }
        XCTAssertEqual(values, 960)
        for t in j["simulationTimes"] as! [[String: Any]] {
            let from = (t["from"] as! NSNumber).int64Value, to = (t["to"] as! NSNumber).int64Value
            let times = (t["times"] as! [NSNumber]).map { $0.int64Value }
            let points = StatsChartRules.simulationHistory("voltage_v", base: 50, from: from, to: to)
            XCTAssertEqual(points.map(\.wallMs), times)
        }
    }

    /// ChartScale.range (log10, pow): within 1e-9 relative. The series are rebuilt here exactly as the Java builds them.
    func testRelativeScalesOfTheSyntheticSeries() throws {
        let cases = try XCTUnwrap(try json()["scales"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 66)
        for c in cases {
            let unit = c["unit"] as! String, seed = c["seed"] as! Int
            var low = Double.greatestFiniteMagnitude, high = -Double.greatestFiniteMagnitude, v = Double(seed) * 7.5
            for i in 0..<400 {
                v += Double((i * 37 + seed * 11) % 17 - 8) * 0.25 * Double(seed)
                low = min(low, v); high = max(high, v)
            }
            XCTAssertEqual(low.bitPattern, Parity.double(c["low"])!.bitPattern)
            XCTAssertEqual(high.bitPattern, Parity.double(c["high"])!.bitPattern)
            let series = StatsChartSeries([StatsChartPoint(wallMs: 1, value: low, gapBefore: false),
                                           StatsChartPoint(wallMs: 2, value: high, gapBefore: false)], unit: unit)
            close(series.range.min, Parity.double(c["min"])!, "\(unit) \(seed) min")
            close(series.range.max, Parity.double(c["max"])!, "\(unit) \(seed) max")
        }
    }

    func testOverviewHeadlinesAndWords() throws {
        let j = try json()
        let headlines = j["headlines"] as! [[String: Any]]
        XCTAssertEqual(headlines.count, 33)
        for h in headlines {
            let value = h["value"] as? String
            let reading = value.map { HistoryReading(key: "remaining_range_km", label: "Remaining range", group: "Ride", value: $0, unit: "km",
                                                     number: Parity.double(h["number"]), capturedWallMs: 1, live: true) }
            XCTAssertEqual(StatsOverview.rangeHeadline(reading, units: h["units"] as! String), h["headline"] as? String, "\(h)")
        }
        let w = j["words"] as! [String: String]
        XCTAssertEqual(TextCatalog.string("stats_pack"), w["pack"])
        XCTAssertEqual(TextCatalog.string("stats_health"), w["health"])
        XCTAssertEqual(TextCatalog.string("stats_health_after"), w["healthAfter"])
        XCTAssertEqual(TextCatalog.string("stats_health_chip"), w["chip"])
        XCTAssertEqual(TextCatalog.string("stats_health_chip_said"), w["chipSaid"])
        XCTAssertEqual(TextCatalog.string("stats_battery_no_reading"), w["noReading"])
        XCTAssertEqual(TextCatalog.string("stats_battery_last_seen"), w["lastSeen"])
        XCTAssertEqual(StatsOverview.savedTime(0) { _ in "x" }, w["savedNoTime"])
        XCTAssertEqual(StatsOverview.savedTime(5) { _ in "14:02" }, w["savedWhen"])
    }

    /// Diagnostics: the payload block, and that no sensitive command (credentials, owner check, PIN) is ever shown.
    func testPayloadBlockHidesWhatTheJavaHides() throws {
        let j = try json()
        let sensitive = (j["sensitive"] as! [Int])
        XCTAssertEqual(sensitive, (0..<256).filter { ScooterCommands.sensitiveCommand($0) })
        XCTAssertEqual(ScooterCommands.diagnosticReads(), j["diagnosticReads"] as! [Int])
        for p in j["payloads"] as! [[String: Any]] {
            let frames = (p["frames"] as! [[Any]]).map { f -> StatsDiagnostics.Frame in
                let bytes = Parity.bytes(f[1])
                return StatsDiagnostics.Frame(cmd: f[0] as! Int, status: Int(bytes[0]), bytes: bytes)
            }
            XCTAssertEqual(StatsDiagnostics.payloads(frames), p["block"] as? String)
            for f in frames where sensitive.contains(f.cmd) {
                XCTAssertFalse(StatsDiagnostics.payloads(frames)?.contains(StatsDiagnostics.hex(f.bytes)) ?? false)
            }
        }
    }
}
