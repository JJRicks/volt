// A ride journal's START needs a wall time a phone could have written (#827 r1): a damaged one (Int64.min, past year
// 9999) would overflow every age worked from it, so the ride isn't read. Android takes any number there
// (IOS-ANDROID-DIFFERENCES.md).
import XCTest
@testable import VoltKit

final class RideStartWallTests: XCTestCase {
    private func start(wall: String) -> [String] {
        ["1", "START", "", wall, "0", "", "scooter", "", "", "", "", "", "", "", ""]
    }

    func testAStartNeedsAWallTimeAPhoneCouldWrite() {
        XCTAssertTrue(RideJournal.acceptedStart(start(wall: "1767225600000")))
        XCTAssertTrue(RideJournal.acceptedStart(start(wall: "0")), "an unset clock still reads, as before")
        XCTAssertTrue(RideJournal.acceptedStart(start(wall: String(DisplayTime.maxWallMs))))
        XCTAssertFalse(RideJournal.acceptedStart(start(wall: String(Int64.min))), "Int64.min")
        XCTAssertFalse(RideJournal.acceptedStart(start(wall: "-1")))
        XCTAssertFalse(RideJournal.acceptedStart(start(wall: String(DisplayTime.maxWallMs + 1))), "past year 9999")
        XCTAssertFalse(RideJournal.acceptedStart(start(wall: "x")), "unreadable, as before")
    }
}
