// The charge chart's value axes (RC1, C02): one column per chosen line, an estimate and its observed twin sharing one
// (Java's RideChartData.axes and sharesAxis over ChargeChartData.build's shared scales).
import XCTest
@testable import VoltKit

final class ChargeChartAxesTests: XCTestCase {
    private typealias C = ChargeChartData

    private func line(_ key: String, _ unit: String, data: Bool = true) -> RideChartData.Series {
        let values = data ? [RideChartData.Value(time: 0, value: 1, segment: 0), RideChartData.Value(time: 1000, value: 2, segment: 0)]
            : [RideChartData.Value(time: 0, value: nil, segment: 0)]
        return RideChartData.Series(key: key, unit: unit, color: 0xffe69f00, index: 0, values: values, scale: ChartScale.Range(0, 10))
    }

    func testOnlyAnEstimateAndItsObservedTwinShare() {
        XCTAssertTrue(C.sharesAxis(line(C.FINISH, C.UNIT_TIME), line(C.OBSERVED_FINISH, C.UNIT_TIME)))
        XCTAssertTrue(C.sharesAxis(line(C.COUNTDOWN, C.UNIT_MINUTE), line(C.OBSERVED_COUNTDOWN, C.UNIT_MINUTE)))
        // Two percentages on equal scales are still two axes (Java compares the scale objects).
        XCTAssertFalse(C.sharesAxis(line(C.BATTERY, "%"), line(C.LIMIT, "%")))
        XCTAssertFalse(C.sharesAxis(line(C.FINISH, C.UNIT_TIME), line(C.LIMIT_FINISH, C.UNIT_TIME)))
        XCTAssertFalse(C.sharesAxis(line(C.FINISH, C.UNIT_TIME), line(C.OBSERVED_FINISH, C.UNIT_MINUTE)))
    }

    func testAxesKeepOrderAndPreferALineWithData() {
        let power = line(C.POWER, "W"), finish = line(C.FINISH, C.UNIT_TIME, data: false), observed = line(C.OBSERVED_FINISH, C.UNIT_TIME)
        let battery = line(C.BATTERY, "%")
        let axes = C.axes([power, finish, battery, observed])
        XCTAssertEqual(axes.map(\.key), [C.POWER, C.OBSERVED_FINISH, C.BATTERY])
        let both = C.axes([power, line(C.FINISH, C.UNIT_TIME), battery, observed])
        XCTAssertEqual(both.map(\.key), [C.POWER, C.FINISH, C.BATTERY])
        XCTAssertEqual(C.sharedAxes(both, among: [power, both[1], battery, observed]), [C.FINISH])
        XCTAssertEqual(C.sharedAxes(C.axes([power, battery]), among: [power, battery]), [])
    }

    func testAxisDayIsTheMonthAndDay() {
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(C.axisDay(1_795_000_000_000, zone: utc, locale: Locale(identifier: "en_US_POSIX")), "Nov 18")
    }
}
