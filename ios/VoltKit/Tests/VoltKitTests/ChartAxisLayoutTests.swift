// Android's tests/ChartAxisLayoutTest, line for line: fitted columns and a strip of whole columns within a third.
import Foundation
import XCTest
@testable import VoltKit

final class ChartAxisLayoutTests: XCTestCase {
    func testAndroidsChecks() {
        let d = 2.625 // 420 dpi, as the Java test
        func column(_ label: Double) -> Double { ChartAxisLayout.column(label * d, density: d, max: 48 * d) }
        let power = column(24), speed = column(17), battery = column(16), elevation = column(20), distance = column(18)
        let four = [power, speed, battery, elevation], five = four + [distance], wide = [48 * d, 48 * d, 48 * d, 48 * d]
        let before = ChartAxisLayout.strip(wide, budget: min(144 * d, 760 * d * 0.34))
        XCTAssertEqual(ChartAxisLayout.shown(wide, strip: before), 3, "the old strip showed three of four")
        XCTAssertEqual(power, 38 * d, accuracy: 0.01); XCTAssertEqual(battery, 30 * d, accuracy: 0.01)
        XCTAssertEqual(column(0), 30 * d, "the narrowest column keeps room for the unit and line")
        XCTAssertEqual(column(80), 48 * d, "never wider than the set width")
        XCTAssertEqual(ChartAxisLayout.column(.nan, density: d, max: 48 * d), 30 * d, "an unmeasured label: the narrowest")
        let foldExpanded = ChartAxisLayout.budget(760 * d)
        XCTAssertEqual(ChartAxisLayout.shown(four, strip: ChartAxisLayout.strip(four, budget: foldExpanded)), 4)
        XCTAssertEqual(ChartAxisLayout.shown(five, strip: ChartAxisLayout.strip(five, budget: foldExpanded)), 5)
        XCTAssertEqual(ChartAxisLayout.shown(four, strip: ChartAxisLayout.strip(four, budget: ChartAxisLayout.budget(440 * d))), 4)
        XCTAssertEqual(ChartAxisLayout.shown(four, strip: ChartAxisLayout.strip(four, budget: ChartAxisLayout.budget(355 * d))), 3,
                       "phone card: three, the fourth a drag away")
        for width in [220.0, 355, 412, 760, 1200] {
            let strip = ChartAxisLayout.strip(five, budget: ChartAxisLayout.budget(width * d))
            XCTAssertTrue(strip <= width * d * ChartAxisLayout.share + 0.5 || strip == five.max(), "within a third at \(width)")
        }
        XCTAssertEqual(ChartAxisLayout.strip(four, budget: 10), four.max(), "a tiny budget still fits the widest column")
        XCTAssertEqual(ChartAxisLayout.strip(four, budget: 10_000), four.reduce(0, +), "a large budget is all of them")
        XCTAssertEqual(ChartAxisLayout.strip([], budget: 500), 0); XCTAssertEqual(ChartAxisLayout.shown([], strip: 0), 0)
        XCTAssertEqual(ChartAxisLayout.strip([100, 100, 100], budget: 250), 200, "two whole columns, not two and a half")
        XCTAssertEqual(ChartAxisLayout.budget(.nan), 0); XCTAssertEqual(ChartAxisLayout.budget(-5), 0)
    }

    /// #801 r1 F01's case on the iPhone (points): Power, Wheel speed and Voltage on a 393 pt phone's card no longer cut
    /// Voltage part-way: two whole columns show and the third is a drag away, settling on a column boundary.
    func testThreeLinesOnAPhoneShowWholeColumns() {
        let columns = [ChartAxisLayout.column(30), ChartAxisLayout.column(24), ChartAxisLayout.column(26)]
        XCTAssertEqual(columns, [44, 38, 40])
        let strip = ChartAxisLayout.strip(columns, budget: ChartAxisLayout.budget(345))
        XCTAssertEqual(strip, 82, "two whole columns in 117 pt")
        XCTAssertEqual(ChartAxisLayout.shown(columns, strip: strip), 2)
        XCTAssertEqual(ChartAxisLayout.snap(30, columns: columns, strip: strip), 40, "past halfway: the end (limit 40)")
        XCTAssertEqual(ChartAxisLayout.snap(15, columns: columns, strip: strip), 0)
        XCTAssertEqual(ChartAxisLayout.snap(90, columns: columns, strip: strip), 40, "held to the end")
    }
}
