// The live card's chart data against RidesScreen.points, chartUnit and the chips' choice (an Android view class the JVM
// suite doesn't compile, so the cases follow the Java line by line).
import XCTest
@testable import VoltKit

final class RideLiveChartTests: XCTestCase {
    private func point(_ wall: Int64, power: Double? = nil, speed: Double? = nil, voltage: Double? = nil, battery: Double? = nil) -> RideStore.Point {
        RideStore.Point(wallMs: wall, monotonicMs: wall, elapsedMs: wall, segment: 0, speedCoverageMs: 0, voltageV: voltage, powerW: power,
                        speedKmh: speed, batteryPercent: battery, odometerKm: nil, chargingState: nil)
    }

    func testPointsTakeTheChosenReadingAndSkipTheRest() {
        let trend = [point(1000, power: 250, speed: 16.09344, voltage: 52.1), point(2000, power: nil, speed: 32.18688, battery: 80),
                     point(3000, power: -40, voltage: 51.9, battery: 79)]
        XCTAssertEqual(RideLiveChart.points(trend, key: "power_w", units: "mi").map(\.value), [250, -40])
        XCTAssertEqual(RideLiveChart.points(trend, key: "power_w", units: "mi").map(\.wallMs), [1000, 3000])
        XCTAssertEqual(RideLiveChart.points(trend, key: "voltage_v", units: "mi").map(\.value), [52.1, 51.9])
        XCTAssertEqual(RideLiveChart.points(trend, key: "battery_percent", units: "km").map(\.value), [80, 79])
        // Speed in mph unless the units are km (dual reads mph, as "km".equals(units) is false).
        let mph = RideLiveChart.points(trend, key: "speed_kmh", units: "mi").map(\.value)
        XCTAssertEqual(mph[0], 10, accuracy: 1e-9); XCTAssertEqual(mph[1], 20, accuracy: 1e-9)
        XCTAssertEqual(RideLiveChart.points(trend, key: "speed_kmh", units: "dual").map(\.value)[0], 10, accuracy: 1e-9)
        XCTAssertEqual(RideLiveChart.points(trend, key: "speed_kmh", units: "km").map(\.value), [16.09344, 32.18688])
        // An unknown key falls through to power, as points()'s last branch does.
        XCTAssertEqual(RideLiveChart.points(trend, key: "nonsense", units: "mi").map(\.value), [250, -40])
        // #969 (RideChartData.live): a missing reading breaks the line, as a recorded gap does; a leading one doesn't.
        XCTAssertEqual(RideLiveChart.points(trend, key: "power_w", units: "mi").map(\.gapBefore), [false, true])
        XCTAssertEqual(RideLiveChart.points(trend, key: "voltage_v", units: "mi").map(\.gapBefore), [false, true])
        XCTAssertEqual(RideLiveChart.points(trend, key: "battery_percent", units: "mi").map(\.gapBefore), [false, false])
        XCTAssertEqual(RideLiveChart.points(trend, key: "speed_kmh", units: "mi").map(\.gapBefore), [false, false])
    }

    func testUnits() {
        XCTAssertEqual(RideLiveChart.unit("voltage_v", units: "km"), "V")
        XCTAssertEqual(RideLiveChart.unit("battery_percent", units: "mi"), "%")
        XCTAssertEqual(RideLiveChart.unit("speed_kmh", units: "mi"), "mph")
        XCTAssertEqual(RideLiveChart.unit("speed_kmh", units: "dual"), "mph")
        XCTAssertEqual(RideLiveChart.unit("speed_kmh", units: "km"), "km/h")
        XCTAssertEqual(RideLiveChart.unit("power_w", units: "km"), "W")
        XCTAssertEqual(RideLiveChart.unit("nonsense", units: "km"), "W")
    }

    func testChoiceAndSavedKey() {
        XCTAssertEqual(RideLiveChart.keys, ["power_w", "speed_kmh", "voltage_v", "battery_percent"])
        XCTAssertEqual(RideLiveChart.choice(nil), 0)
        XCTAssertEqual(RideLiveChart.choice("voltage_v"), 2)
        XCTAssertEqual(RideLiveChart.choice("nonsense"), 0, "liveChoice stays 0 for a key not in liveKeys")
        XCTAssertEqual(RideLiveChart.key(nil), "power_w")
        XCTAssertEqual(RideLiveChart.key("battery_percent"), "battery_percent")
        TextCatalog.withLanguage("en") {
            XCTAssertEqual(RideLiveChart.labelKeys.map { TextCatalog.string($0) }, ["Power", "Speed", "Voltage", "Battery %"])
        }
    }

    func testSeriesGoesThroughChartViewSet() {
        let trend = [point(3000, power: 30), point(1000, power: 10), point(1000, power: 11), point(2000, power: nil)]
        let s = RideLiveChart.series(trend, key: "power_w", units: "mi")
        XCTAssertEqual(s.points.map(\.wallMs), [1000, 3000], "sorted, one point per time (the later kept)")
        XCTAssertEqual(s.points.map(\.value), [11, 30])
        XCTAssertEqual(s.unit, "W")
        XCTAssertTrue(RideLiveChart.series([], key: "power_w", units: "mi").points.isEmpty, "waiting: no points")
    }

    // ---------------------------------------------------------------- #969: the live line on a long ride (RideReadingsTest)

    private func seg(_ wall: Int64, _ segment: Int, power: Double? = 200, speed: Double? = 20) -> RideStore.Point {
        RideStore.Point(wallMs: wall, monotonicMs: wall, elapsedMs: wall, segment: segment, speedCoverageMs: 0, voltageV: 50, powerW: power,
                        speedKmh: speed, batteryPercent: 80, odometerKm: nil, chargingState: nil)
    }

    /// The bug: past 600 points the preview doubles its stride, so a 40-minute ride's points are 4 s apart, past the old
    /// 3.5 s rule, and every point stood alone. The live line now breaks only where the recording does: one run.
    func testALongRideStaysOneLine() {
        let thinned = (0..<600).map { seg(Int64($0) * 4000, 0) }
        for key in RideLiveChart.keys {
            let line = RideChartData.live(thinned, key: key, imperial: false)
            XCTAssertEqual(line.count, 600, key)
            XCTAssertEqual(Set(line.map(\.segment)), [0], "\(key): one unbroken line, not dots")
            let points = RideLiveChart.points(thinned, key: key, units: "km")
            XCTAssertFalse(points.contains { $0.gapBefore }, key)
        }
    }

    func testTheLineBreaksOnlyWhereTheRecordingDoes() {
        // A recorded gap only 1.5 s long (the old rule joined it), then a sample without power, then a non-finite one.
        var source = (0..<5).map { seg(Int64($0) * 1000, 0) }
        source.append(seg(5500, 1))
        source.append(seg(6500, 1, power: nil))
        source.append(seg(7500, 1))
        source.append(seg(8500, 1, power: .nan))
        source.append(seg(9500, 1))
        let power = RideChartData.live(source, key: "power_w", imperial: false)
        XCTAssertEqual(power.map(\.time), [0, 1000, 2000, 3000, 4000, 5500, 7500, 9500])
        XCTAssertEqual(power.map(\.segment), [0, 0, 0, 0, 0, 1, 2, 3], "a new segment, a missing and a non-finite reading each break it")
        let speed = RideChartData.live(source, key: "speed_kmh", imperial: false)
        XCTAssertEqual(speed.map(\.segment), [0, 0, 0, 0, 0, 1, 1, 1, 1, 1], "speed has every reading: only the segment breaks it")
        // A leading missing reading doesn't start a new run.
        let lead = RideChartData.live([seg(0, 0, power: nil), seg(1000, 0), seg(2000, 0)], key: "power_w", imperial: false)
        XCTAssertEqual(lead.map(\.segment), [0, 0])
        // mph with imperial.
        XCTAssertEqual(RideChartData.live([seg(0, 0, speed: 16.09344)], key: "speed_kmh", imperial: true)[0].value!, 10, accuracy: 1e-9)
        // The chart's points mark the same breaks (missing readings are left out, as before).
        let points = RideLiveChart.points(Array(source.prefix(8)), key: "power_w", units: "km")
        XCTAssertEqual(points.map(\.gapBefore), [false, false, false, false, false, true, true])
    }
}
