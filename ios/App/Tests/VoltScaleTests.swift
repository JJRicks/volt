// Pins the iPhone's type and spacing to Android's numbers (work/ios-port/scale/AUDIT.md). A change here should be a
// change on Android first: these are Ui.java's and the screens' sp and dp, one point each at Dynamic Type Large.

import SwiftUI
import XCTest
@testable import Volt

final class VoltScaleTests: XCTestCase {
    func testTextSizesAreAndroids() {
        let android: [(VoltTypeSpec, CGFloat, String)] = [
            (VoltType.pageTitle, 24, "MainActivity.java:1966"),
            (VoltType.body, 15, "Ui.java:668"),
            (VoltType.rowTitle, 15, "Ui.java:588"),
            (VoltType.rowValue, 14, "Ui.java:670"),
            (VoltType.caption, 12, "Ui.java:215"),
            (VoltType.sectionLabel, 11, "Ui.java:290"),
            (VoltType.button, 14, "Ui.java:254"),
            (VoltType.pill, 11, "MoreScreen.java:1008"),
            (VoltType.tag, 11, "Ui.java:301"),
            (VoltType.banner, 12, "MainActivity.java:814"),
            (VoltType.homeStatus, 12.5, "DashboardScreen.java:687"),
            (VoltType.homeName, 23, "DashboardScreen.java:701"),
            (VoltType.cardCaption, 13, "DashboardScreen.java:5115"),
            (VoltType.heroPercent, 58, "DashboardScreen.java:5119"),
            (VoltType.rangeLine, 15, "DashboardScreen.java:5121"),
            (VoltType.readingLabel, 12.5, "DashboardScreen.java:5175"),
            (VoltType.readingValue, 20, "DashboardScreen.java:5180"),
            (VoltType.tileValue, 19, "DashboardScreen.java:5502"),
            (VoltType.lockWord, 15, "MainActivity.java:2443"),
            (VoltType.lockOffline, 14, "MainActivity.java:1552"),
            (VoltType.chargePill, 12.5, "ChargingFit.java:77"),
            (VoltType.chargePercent, 60, "ChargingFit.java:70"),
            (VoltType.chargeTileLabel, 12, "DashboardCaption.java:30"),
            (VoltType.chargeTileValue, 21, "ChargingFit.VALUE_SP, DashboardScreen.java:3125"),
            (VoltType.rideElapsed, 30, "RidesScreen.java:199"),
            (VoltType.speedTitle, 12.5, "MainActivity.java:4845"),
            (VoltType.speedNumber, 42, "MainActivity.java:4847"),
            (VoltType.speedUnit, 14, "MainActivity.java:4848"),
            (VoltType.speedChoice, 16, "MainActivity.java:4854"),
            (VoltType.scooterName, 19, "MoreScreen.java:996"),
        ]
        for (spec, sp, source) in android { XCTAssertEqual(spec.size, sp, source) }
        // The "%" after a percentage: Android's 0.42 and 0.4 of the number.
        XCTAssertEqual(VoltType.heroPercentSign.size, (58 * 0.42).rounded())
        XCTAssertEqual(VoltType.chargePercentSign.size, 24)
    }

    func testUnitsAreSmallButNeverTiny() {
        // Android draws a unit at 0.52 of its value; never below iOS's smallest text style here.
        XCTAssertEqual(VoltType.unit(of: VoltType.readingValue).size, 11)
        XCTAssertEqual(VoltType.unit(of: VoltType.tileValue).size, 11)
        XCTAssertEqual(VoltType.unit(of: VoltTypeSpec(.bold, 30, .title)).size, 16)
        for spec in [VoltType.caption, VoltType.sectionLabel, VoltType.pill, VoltType.tag, VoltType.banner,
                     VoltType.homeStatus, VoltType.readingLabel, VoltType.chargeTileLabel] {
            XCTAssertGreaterThanOrEqual(spec.size, 11)
        }
    }

    func testSpacingIsAndroids() {
        XCTAssertEqual(VoltMetrics.pageSide, 18)
        XCTAssertEqual(VoltMetrics.cardGap, 10)
        XCTAssertEqual(VoltMetrics.cardRadius, 20)
        XCTAssertEqual(VoltMetrics.cardPadding, 14)
        XCTAssertEqual(VoltMetrics.tileRadius, 20)
        XCTAssertEqual(VoltMetrics.batteryBar, 8)
        XCTAssertEqual(VoltMetrics.batteryBarAbove, 12)
        XCTAssertEqual(VoltMetrics.lockBarHeight, 58)
        XCTAssertEqual(VoltMetrics.lockBarHeight - 2 * VoltMetrics.lockKnobInset, 48)
        XCTAssertEqual(VoltMetrics.buttonRadius, 14)
        XCTAssertEqual(VoltMetrics.chargeTileRadius, 14)
        XCTAssertEqual(VoltMetrics.speedChoiceMinHeight, 60)
    }

    func testTapTargetsStayAtLeast44() {
        for target in [VoltMetrics.buttonMinHeight, VoltMetrics.lockBarHeight, VoltMetrics.rowMinHeight,
                       VoltMetrics.speedChoiceMinHeight, VoltMetrics.scooterMenu] {
            XCTAssertGreaterThanOrEqual(target, VoltMetrics.minTap)
        }
        XCTAssertEqual(VoltMetrics.minTap, 44)
    }
}
