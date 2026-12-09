// The Battery temperature line on Ride details' Ride readings graph (#969, RideChartData.temperature, withTemperature,
// replayTemperatures), following tests/RideChartDataTest.java and tests/RideReadingsTest.java. The golden series are in
// ios/Parity/rides-v1.json (RidesParityTests.testRideChartDataMatchesJava).
import XCTest
@testable import VoltKit

final class RideTemperatureLineTests: XCTestCase {
    private func p(_ elapsed: Int64, _ segment: Int, _ c: Double?) -> RideStore.Point {
        RideStore.Point(wallMs: 1_000_000 + elapsed, monotonicMs: elapsed, elapsedMs: elapsed, segment: segment, speedCoverageMs: 0,
                        voltageV: 50, powerW: 100, speedKmh: 20, batteryPercent: 80, odometerKm: nil, chargingState: nil, temperatureC: c)
    }

    /// #969 round 2, F03: exactly one of the 32 cells replays a journal.
    func testReplayOnlyWhenChosenInlineOnScreenAndMissing() {
        XCTAssertTrue(RideChartData.replayTemperatures(chosen: true, expandedPanel: false, onScreen: true, previewHasTemperatures: false, recordedMaximumC: 31))
        XCTAssertFalse(RideChartData.replayTemperatures(chosen: false, expandedPanel: false, onScreen: true, previewHasTemperatures: false, recordedMaximumC: 31),
                       "not chosen (the default): no replay")
        XCTAssertFalse(RideChartData.replayTemperatures(chosen: true, expandedPanel: true, onScreen: true, previewHasTemperatures: false, recordedMaximumC: 31),
                       "the expanded panel's full load reads the journal itself")
        XCTAssertFalse(RideChartData.replayTemperatures(chosen: true, expandedPanel: false, onScreen: false, previewHasTemperatures: false, recordedMaximumC: 31))
        XCTAssertFalse(RideChartData.replayTemperatures(chosen: true, expandedPanel: false, onScreen: true, previewHasTemperatures: true, recordedMaximumC: 31))
        XCTAssertFalse(RideChartData.replayTemperatures(chosen: true, expandedPanel: false, onScreen: true, previewHasTemperatures: false, recordedMaximumC: nil))
        var wanted = 0
        for bits in 0..<32 {
            if RideChartData.replayTemperatures(chosen: bits & 1 != 0, expandedPanel: bits & 2 != 0, onScreen: bits & 4 != 0,
                                                previewHasTemperatures: bits & 8 != 0, recordedMaximumC: bits & 16 != 0 ? 31 : nil) { wanted += 1 }
        }
        XCTAssertEqual(wanted, 1)
        XCTAssertFalse(RideChartData.anyTemperature(nil))
        XCTAssertFalse(RideChartData.anyTemperature([]))
        XCTAssertFalse(RideChartData.anyTemperature([p(0, 0, nil)]))
        XCTAssertTrue(RideChartData.anyTemperature([p(0, 0, nil), p(1000, 0, 24)]), "one reading among the points is enough")
    }

    func testTheLineInCelsiusAndFahrenheitWithItsBreaks() {
        let points = [p(0, 0, 20), p(1000, 0, nil), p(2000, 0, 22.5), p(3000, 1, -5)]
        let c = RideChartData.temperature(points, temperatureUnit: nil)
        XCTAssertEqual(c.key, "temperature_c")
        XCTAssertEqual(c.label, "temperature_c")
        XCTAssertEqual(c.unit, "\u{00B0}C", "unset is °C, as DisplayTemperature")
        XCTAssertEqual(c.color, 0xffe8675f)
        XCTAssertEqual(c.index, 10)
        XCTAssertEqual(c.values.map(\.value), [20, nil, 22.5, -5], "a missing reading is a break, never a zero")
        XCTAssertEqual(c.values.map(\.segment), [0, 0, 0, 1], "a recorded gap stays one")
        XCTAssertEqual(c.values.map(\.time), [0, 1000, 2000, 3000], "on the scooter's elapsed timeline")
        XCTAssertTrue(c.available)
        let f = RideChartData.temperature(points, temperatureUnit: "f")
        XCTAssertEqual(f.unit, "\u{00B0}F")
        XCTAssertEqual(f.values.map(\.value), [68, nil, 72.5, 23])
        XCTAssertEqual(RideChartData.temperature(points, temperatureUnit: "c").unit, "\u{00B0}C")
        let none = RideChartData.temperature([p(0, 0, nil)], temperatureUnit: nil)
        XCTAssertFalse(none.available, "a ride that recorded none: no data")
    }

    /// forRide's lines: build()'s eight, GPS accuracy, Battery temperature, then distance last; off unless chosen.
    func testTheLineSitsBeforeDistanceAndIsOffByDefault() {
        let points = [p(0, 0, 20), p(1000, 0, 21)]
        let lines = RideChartData.forRide(points, phone: nil, miles: false, temperatureUnit: nil)
        XCTAssertEqual(lines.map(\.key), RideChartData.keys + [GpsAccuracy.key, RideChartData.temperatureKey, RideChartData.distanceKey])
        XCTAssertTrue(RideChartData.hasTemperature(lines))
        XCTAssertFalse(RideChartData.hasTemperature(RideChartData.forRide(points, phone: nil, miles: false)))
        XCTAssertFalse(RideChartData.defaults().contains(RideChartData.temperatureKey))
    }
}
