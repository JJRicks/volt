// A ride journal's START reads with any number in its wall time, as Android's RideStore.acceptedStartRecord: a start no
// phone could have written (Int64.min, past year 9999) still makes a ride, shown with its start unknown, so a restore
// never refuses or skips it (#846 r1).
import XCTest
@testable import VoltKit

final class RideStartWallTests: XCTestCase {
    private func start(wall: String) -> [String] {
        ["1", "START", "", wall, "0", "", "scooter", "", "", "", "", "", "", "", ""]
    }

    func testAnyReadableStartIsTaken() {
        for wall in ["1767225600000", "0", "-1", String(Int64.min), String(Int64.max), String(DisplayTime.maxWallMs + 1)] {
            XCTAssertTrue(RideJournal.acceptedStart(start(wall: wall)), wall)
        }
        XCTAssertFalse(RideJournal.acceptedStart(start(wall: "x")), "unreadable, as Android")
        XCTAssertFalse(DisplayTime.shows(Int64.min), "shown as unknown")
    }

    /// A journal whose START wall time is Int64.min still replays into a ride (a restore keeps it), and nothing in the
    /// replay overflows.
    func testAJournalWithADamagedStartStillReplays() throws {
        let start = RideJournal.csvRow(["1", "START", "", String(Int64.min), "0", "", "scooter", "", "", "", "", "", "", "", ""])
        let stop = RideJournal.csvRow(["1", "STOP", "", String(Int64.min + 60_000), "60000", "", "", "", "", "", "", "", "", "", ""])
        let ride = try XCTUnwrap(try RideJournal.replay(start + stop, id: "damaged"), "the ride reads")
        XCTAssertEqual(ride.startWall, Int64.min)
        XCTAssertNotNil(RideJournal.start(start + stop), "the restore's identity check reads it too")
    }
}
