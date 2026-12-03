// Replays All rides & compare's golden cases (ios/Parity/ride-history-v1.json, written from Volt's Java by
// tests/ParityExportRideHistory.java): every line of a ride's details and of a comparison, a history row's words and the
// list's count, in miles, kilometres and both, Celsius and Fahrenheit. Every string matches exactly.
import Foundation
import XCTest
@testable import VoltKit

final class RideHistoryParityTests: XCTestCase {
    private static var cached: [String: Any]?
    private func json() throws -> [String: Any] {
        if let cached = Self.cached { return cached }
        let loaded = try Parity.load("ride-history-v1.json")
        Self.cached = loaded
        return loaded
    }
    private func summaries() throws -> [RideStore.Summary] {
        let rides = try json()["rides"] as! [[String: Any]]
        return rides.enumerated().map { RideStore.summary(R.rows($0.element), id: "ride-\($0.offset)")! }
    }
    private func optional(_ value: Any?) -> String? { value is NSNull ? nil : value as? String }

    func testRideDetailsMatchJava() throws {
        let rides = try json()["rides"] as! [[String: Any]]
        let all = try summaries()
        var checked = 0
        for (index, ride) in rides.enumerated() {
            let name = ride["name"] as! String, s = all[index]
            let details = ride["details"] as! [String: [String: Any]]
            for (variant, e) in details {
                let parts = variant.split(separator: "-").map(String.init)
                let d = RideHistoryText.details(s, units: parts[0], temperature: parts[1])
                let where_ = "\(name) \(variant)"
                XCTAssertEqual(d.title, e["title"] as? String, where_)
                XCTAssertEqual(d.journey.map { [$0.glyph, $0.label, $0.value] }, e["journey"] as? [[String]], "\(where_) journey")
                XCTAssertEqual(d.journeyReason, optional(e["journeyReason"]), "\(where_) journeyReason")
                XCTAssertEqual(d.energyTiles.map { [$0.glyph, $0.label, $0.value] }, e["energyTiles"] as? [[String]], "\(where_) energy tiles")
                XCTAssertEqual(d.batteryDescription, optional(e["batteryDescription"]), "\(where_) battery description")
                XCTAssertEqual(d.efficiencyReason, optional(e["efficiencyReason"]), "\(where_) efficiency reason")
                XCTAssertEqual(d.directionChip, e["directionChip"] as? String, where_)
                XCTAssertEqual(d.directionReason, e["directionReason"] as? String, where_)
                check(d.energyRows, e["energyRows"], "\(where_) energy rows")
                XCTAssertEqual(d.split, e["split"] as? [String], "\(where_) split")
                check(d.qualityRows, e["qualityRows"], "\(where_) quality rows")
                XCTAssertEqual(d.recoveredPill, optional(e["recoveredPill"]), where_)
                XCTAssertEqual(d.automaticPill, optional(e["automaticPill"]), where_)
                XCTAssertEqual(d.automaticDescription, optional(e["automaticDescription"]), where_)
                XCTAssertEqual(d.notes, optional(e["notes"]), where_)
                checked += 1
            }
            let row = ride["row"] as! [String: [String]]
            for (units, e) in row {
                let mine = RideHistoryText.historyRow(s, units: units, longDate: "LONG DATE")
                XCTAssertEqual([mine.name, mine.distance, mine.duration, mine.spoken], e, "\(name) row \(units)")
            }
        }
        XCTAssertEqual(checked, rides.count * 5)
    }

    private func check(_ rows: [RideHistoryText.Row], _ expect: Any?, _ where_: String) {
        guard let expect = expect as? [[Any]] else { return XCTFail("\(where_): no rows") }
        XCTAssertEqual(rows.count, expect.count, where_)
        for (mine, e) in zip(rows, expect) {
            XCTAssertEqual(mine.label, e[0] as? String, where_)
            XCTAssertEqual(mine.value, e[1] as? String, "\(where_) \(mine.label)")
            XCTAssertEqual(mine.quiet, e[2] as? Bool, "\(where_) \(mine.label) quiet")
            XCTAssertEqual(mine.partialSpoken, optional(e[3]), "\(where_) \(mine.label) partial")
            XCTAssertEqual(mine.reason, optional(e[4]), "\(where_) \(mine.label) reason")
        }
    }

    func testComparisonsMatchJava() throws {
        let comparisons = try json()["comparisons"] as! [[String: Any]]
        let all = try summaries()
        for c in comparisons {
            let a = all[(c["a"] as! NSNumber).intValue], b = all[(c["b"] as! NSNumber).intValue]
            for units in ["mi", "km", "dual"] {
                let expect = c[units] as! [[Any]]
                let mine = RideHistoryText.comparison(a, b, units: units)
                XCTAssertEqual(mine.count, expect.count)
                for (m, e) in zip(mine, expect) {
                    XCTAssertEqual([m.title, m.first, m.second, m.spoken], [e[0], e[1], e[2], e[4]].map { $0 as? String ?? "" }, "\(c["a"]!)/\(c["b"]!) \(units)")
                    XCTAssertEqual(m.reason, optional(e[3]), "\(m.title) reason")
                }
            }
        }
        XCTAssertGreaterThan(comparisons.count, 50)
    }

    func testHistoryCountsMatchJava() throws {
        for pair in try json()["counts"] as! [[Any]] {
            XCTAssertEqual(RideHistoryText.historyCount((pair[0] as! NSNumber).intValue), pair[1] as? String)
        }
    }

    /// RegenInference on scripted unsigned-current rides, label for label.
    func testRegenInferenceMatchesJava() throws {
        var regen = 0
        for (n, seq) in (try json()["regen"] as! [[String: Any]]).enumerated() {
            let rows = seq["samples"] as! [[Any]]
            let samples = rows.map { r in
                RegenInference.Sample(timeMs: R.int(r[0])!, watts: R.double(r[1])!, volts: R.double(r[2])!, speedKmh: R.double(r[3])!,
                                      segment: Int(R.int(r[4])!))
            }
            let labels = RegenInference.wholeRide(samples)
            for (i, r) in rows.enumerated() { XCTAssertEqual(String(describing: labels[i]), r[5] as? String, "sequence \(n) sample \(i)") }
            regen += labels.filter { $0 == .REGEN }.count
        }
        XCTAssertGreaterThan(regen, 0, "the scripted rides brake")
    }

    /// The chart's Power as ride details builds it: inferred regen below zero on an unsigned ride, and its flag.
    func testChartPowerMatchesJava() throws {
        let rides = try json()["rides"] as! [[String: Any]]
        var inferred = 0
        for (index, ride) in rides.enumerated() {
            let a = RideStore.replay(R.rows(ride), id: "ride-\(index)")!
            let summary = RideStore.Summary(a)
            let power = RideChartData.build(RideChartData.trendPoints(a), miles: true, inferRegen: summary.unsignedCurrent)[0]
            let e = ride["power"] as! [String: Any]
            XCTAssertEqual(power.directionInferred, e["inferred"] as? Bool, "\(ride["name"]!)")
            let values = e["values"] as! [Any]
            XCTAssertEqual(power.values.count, values.count, "\(ride["name"]!)")
            for (v, ev) in zip(power.values, values) { XCTAssertTrue(R.same(v.value, R.double(ev)), "\(ride["name"]!) at \(v.time)") }
            if power.directionInferred { inferred += 1 }
        }
        print("RideHistoryParityTests: chart power on \(rides.count) rides, \(inferred) with inferred regen")
    }

    /// A damaged clock value near Int64's ends never traps the chart (wrapping, as Java's long arithmetic).
    func testChartTimesNearInt64LimitsDoNotTrap() {
        let values = [RideChartData.Value(time: Int64.min + 5, value: 1, segment: 0), RideChartData.Value(time: 0, value: 2, segment: 0),
                      RideChartData.Value(time: Int64.max - 5, value: 3, segment: 0), RideChartData.Value(time: Int64.max, value: 4, segment: 0)]
        let series = RideChartData.Series(key: "power_w", unit: "W", color: 0, index: 0, values: values, scale: nil)
        // Java's long arithmetic wraps here too; what matters is that nothing traps.
        _ = series.connects(values[0], values[2])
        XCTAssertTrue(series.connects(values[2], values[3]))
        XCTAssertGreaterThan(series.typicalIntervalMs, 0)
        _ = series.sampleAt(Double(Int64.max))
        _ = series.drawIndices(0, 1, columns: 10)
    }
}
