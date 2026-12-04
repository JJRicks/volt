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
        XCTAssertTrue(RideLiveChart.points(trend, key: "power_w", units: "mi").allSatisfy { !$0.gapBefore })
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
}
