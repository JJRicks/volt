import XCTest
@testable import VoltKit

/// RecordingFit's split (tests/l10n/RecordingFitTest.java's cases) and the spread at the end of RecordingFit.layout, and
/// the no-picture centring of Clean's charging stage (ChargingFit.noPhotoTop) as Home's top area uses them: the moment and
/// the charging view fill the area with no blank band.
final class RecordingFitTests: XCTestCase {
    func testSplitAsRecordingFitTest() {
        func split(_ room: Int) -> [Int] {
            RecordingFit.split(room, clockFull: 76, clockFloor: 39, ribbonFull: 92, ribbonMin: 56, ribbonMax: 132, gap: 10, bottom: 12)
        }
        let tall = split(500)
        XCTAssertEqual(tall[1], 132, "a tall area: the ribbon at its most")
        XCTAssertEqual(tall[3], 500 - 86 - 132, "the rest under the button")
        XCTAssertEqual(split(120), [76, 0, 0, 44], "no room for the ribbon: the time keeps its box, the rest is shared out")
        XCTAssertEqual(split(20)[0], 39, "never under the floor's box")
        XCTAssertEqual(split(190), [76, 92, 10, 12], "the ribbon at its usual height, the mock-up's 12 under the button")
        XCTAssertEqual(split(160), [76, 74, 10, 0], "short of that: the room under the button goes first, then the ribbon shrinks")
    }

    /// RecordingFit.layout's spread, case by case from the Java (layout at areas 208 to 460 dp, 326 dp wide, at 1x and 1.3x
    /// text): the room under the last part before spreading, the ribbon, the gaps → what each gap takes, what stays under.
    func testSpreadAsTheJavaLayout() {
        let cases: [(Int, Int, Int, Int, Int)] = [
            (0, 0, 3, 0, 0), (0, 0, 3, 0, 0), (2, 0, 3, 0, 2), (0, 0, 3, 0, 0), (31, 0, 3, 7, 10), (9, 0, 3, 2, 3),
            (42, 0, 3, 10, 12), (20, 0, 3, 5, 5), (0, 58, 4, 0, 0), (46, 0, 3, 11, 13), (0, 66, 4, 0, 0), (54, 0, 3, 13, 15),
            (0, 80, 4, 0, 0), (0, 58, 4, 0, 0), (12, 92, 4, 0, 12), (0, 82, 4, 0, 0), (12, 95, 4, 0, 12), (0, 85, 4, 0, 0),
            (12, 114, 4, 0, 12), (12, 92, 4, 0, 12), (12, 130, 4, 0, 12), (12, 108, 4, 0, 12), (90, 132, 4, 15, 30), (68, 132, 4, 11, 24)]
        for (bottom, ribbon, gaps, spread, under) in cases {
            let fit = RecordingFit.spread(bottom: bottom, ribbon: ribbon, gaps: gaps)
            XCTAssertEqual(fit.spread, spread, "\(bottom) \(ribbon) \(gaps)")
            XCTAssertEqual(fit.bottom, under, "\(bottom) \(ribbon) \(gaps)")
            XCTAssertEqual(fit.bottom + gaps * fit.spread, bottom, "the room is shared exactly")
        }
    }

    /// The iPhone's moment (the head, the time and the readings: two gaps, no ribbon or button yet) in the iPhone 14's
    /// 342 pt area: whatever the moment leaves is shared three ways, so no stretch is a band of 40 or more where the
    /// mock-up's gaps don't make one.
    func testTheIPhoneMomentFillsTheArea() {
        for natural in stride(from: 150, through: 342, by: 6) {
            let room = 342 - natural
            let fit = RecordingFit.spread(bottom: room, ribbon: 0, gaps: 2)
            XCTAssertEqual(2 * fit.spread + fit.bottom, room, "\(natural): the moment ends at the area's foot")
            XCTAssertLessThanOrEqual(fit.bottom - fit.spread, 2, "\(natural): the room under it is no larger than a gap's share")
        }
        XCTAssertEqual(RecordingFit.spread(bottom: -5, ribbon: 0, gaps: 2).spread, 0, "a moment taller than the area: nothing to share")
    }

    /// ChargingFit.noPhotoTop: with no charging picture the percentage and the track are centred together in the stage.
    func testTheChargingStageCentresWithoutAPicture() {
        // A stage like the iPhone 14's (216 pt, the percentage 70, the track's zone 27): the two sit 59 pt down with 60
        // under them; never a band between the number and the track.
        XCTAssertEqual(ChargingFit.noPhotoTop(216, 70, 27), 59)
        XCTAssertEqual(ChargingFit.noPhotoTop(97, 70, 27), 0, "no room to spare: the percentage at the stage's top")
        XCTAssertEqual(ChargingFit.noPhotoTop(50, 70, 27), 0, "never negative")
        for stage in stride(from: 97, through: 400, by: 7) {
            let top = ChargingFit.noPhotoTop(stage, 70, 27)
            XCTAssertLessThanOrEqual(abs((stage - 70 - 27 - top) - top), 1, "\(stage): as much above as below")
        }
    }
}
