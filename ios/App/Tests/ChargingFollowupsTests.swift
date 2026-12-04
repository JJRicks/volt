// #730's smaller follow-ups on the iPhone: the auto-record caption says nothing of notifications (F06), a chart's time
// value past the range never traps (F12), and render scenes keep their rides and charges in a temporary root (r2 F01).

import XCTest
import VoltKit
@testable import Volt

final class ChargingFollowupsTests: XCTestCase {
    func testTheAutoRecordCaptionDoesntAskForNotifications() {
        XCTAssertFalse(L.autoRecordSub.lowercased().contains("notification"), L.autoRecordSub)
        XCTAssertTrue(TextCatalog.string("more_charge_auto_record_sub").lowercased().contains("notification"), "Android's own says it")
    }

    func testAChartTimePastTheRangeSaturates() {
        XCTAssertEqual(ChargeChartMs.whole(.nan), 0)
        XCTAssertEqual(ChargeChartMs.whole(.infinity), .max)
        XCTAssertEqual(ChargeChartMs.whole(-.infinity), .min)
        XCTAssertEqual(ChargeChartMs.whole(1e300), .max)
        XCTAssertEqual(ChargeChartMs.whole(2.5), 3)
        XCTAssertEqual(ChargeChartMs.whole(-2.5), -2, "Java's ties toward positive infinity")
        XCTAssertEqual(ChargeChartMs.whole(1_800_000_000_000.4), 1_800_000_000_000)
        // The texts it feeds don't trap at the ends.
        _ = L.clock(ChargeChartMs.whole(1e300))
        _ = ChargeHistoryText.dateTime(ChargeChartMs.whole(-1e300))
    }

    func testARenderSceneWithoutItsOwnRootGetsATemporaryOne() {
        let root = RenderSetup.scratchRoot()
        XCTAssertTrue(root.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        XCTAssertNotEqual(root.standardizedFileURL, RideController.applicationSupport().standardizedFileURL)
    }
}
