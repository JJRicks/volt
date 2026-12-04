import XCTest
@testable import VoltKit

/// Clean Home's Just back moment (tests/JustBackFitTest.java, TileFitTest.java and HomeMomentTest.java's cases): the
/// Battery tile's signed change, the distance's size, the tile values' one size, the route's share of the room, the
/// names' share, the tiles' layout, the recording moment's hand-off hold, and the route outline from a phone journal.
final class JustBackFitTests: XCTestCase {
    func testTheBatteryChange() {
        XCTAssertEqual(JustBackFit.signedChange(18), "\u{2212}18", "a true minus")
        XCTAssertEqual(JustBackFit.signedChange(-2), "+2")
        XCTAssertEqual(JustBackFit.signedChange(0), "0")
        XCTAssertEqual(JustBackFit.signedChange(-0.0), "0")
        XCTAssertEqual(JustBackFit.signedChange(0.4), "0")
        XCTAssertEqual(JustBackFit.signedChange(-0.4), "0")
        XCTAssertEqual(JustBackFit.signedChange(0.5), "\u{2212}1", "half a percent rounds away")
        XCTAssertNil(JustBackFit.signedChange(nil))
        XCTAssertNil(JustBackFit.signedChange(.nan))
    }

    func testTheDistance() {
        XCTAssertEqual(JustBackFit.distanceSp(1), 60)
        XCTAssertEqual(JustBackFit.distanceSp(1.4) * 1.4, 69, accuracy: 0.01)
        XCTAssertEqual(JustBackFit.distanceSp(1.1) * 1.1, 66, accuracy: 0.01)
        XCTAssertEqual(JustBackFit.distanceSp(.nan), 60)
        XCTAssertEqual(JustBackFit.distanceSp(0), 60)
    }

    func testTheValues() {
        XCTAssertEqual(JustBackFit.valueSize(21, floor: 12, widthAtTop: 77, room: 78), 21)
        let large = JustBackFit.valueSize(29.4, floor: 16.8, widthAtTop: 108, room: 78)
        XCTAssertTrue(large >= 16.8 && large < 29.4 && 108 * large / 29.4 <= 78.01, "\(large)")
        XCTAssertEqual(JustBackFit.valueSize(21, floor: 12, widthAtTop: 300, room: 78), -1)
        XCTAssertEqual(JustBackFit.valueSize(21, floor: 12, widthAtTop: 0, room: 78), 21)
        XCTAssertEqual(JustBackFit.valueSize(21, floor: 12, widthAtTop: 10, room: 0), -1)
        let time = JustBackFit.valueSize(29.4, floor: 16.8, widthAtTop: 112, room: 78)
        let speed = JustBackFit.valueSize(29.4, floor: 16.8, widthAtTop: 76, room: 78)
        let battery = JustBackFit.valueSize(29.4, floor: 16.8, widthAtTop: 60, room: 78)
        XCTAssertEqual(JustBackFit.rowValueSize(29.4, [time, speed, battery]), time, "the row takes the smallest fit")
        XCTAssertEqual(JustBackFit.rowValueSize(21, [21, 21, 21]), 21)
        XCTAssertEqual(JustBackFit.rowValueSize(21, [12, 21, 18]), 12)
        XCTAssertEqual(JustBackFit.rowValueSize(21, [-1, 0]), 21)
    }

    func testTheSplit() {
        let gap = JustBackFit.ROUTE_GAP_DP, minRoute = JustBackFit.MIN_ROUTE_DP
        XCTAssertEqual(minRoute, 56)
        XCTAssertEqual(JustBackFit.split(304 - 48 - 74, distanceFull: 70, distanceFloor: 33, minRoute: minRoute, routeGap: gap), [70, 106, 6])
        XCTAssertEqual(Array(JustBackFit.split(304 - 48 - 109, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap).prefix(2)), [80, 61])
        XCTAssertEqual(JustBackFit.split(208 - 157, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap), [51, 0, 0])
        XCTAssertEqual(JustBackFit.split(10, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap)[0], 46)
        XCTAssertEqual(JustBackFit.split(-5, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap)[0], 46)
        XCTAssertEqual(Array(JustBackFit.split(80 + gap + 55, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap).prefix(2)), [79, 56])
        XCTAssertEqual(Array(JustBackFit.split(80 + gap + 44, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap).prefix(2)), [68, 56])
        XCTAssertEqual(Array(JustBackFit.split(46 + gap + 55, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap).prefix(2)), [107, 0])
        for room in 0..<400 {
            let r = JustBackFit.split(room, distanceFull: 80, distanceFloor: 46, minRoute: minRoute, routeGap: gap)
            XCTAssertLessThanOrEqual(r[0] + r[1] + r[2], max(room, 46), "\(room)")
        }
    }

    func testTheNamesShare() {
        XCTAssertEqual(JustBackFit.nameScale([50, 70], room: 70, fullSp: 12.5, floorSp: 12), 1)
        XCTAssertEqual(JustBackFit.nameScale([50, 80], room: 70, fullSp: 17.5, floorSp: 12), 0.87)
        XCTAssertEqual(JustBackFit.nameScale([50, 100], room: 70, fullSp: 17.5, floorSp: 12), 1)
        XCTAssertEqual(JustBackFit.nameScale([50, 72], room: 70, fullSp: 12.5, floorSp: 12), 0.97)
        XCTAssertEqual(JustBackFit.nameScale([50, 76], room: 70, fullSp: 12.5, floorSp: 12), 1)
        XCTAssertEqual(JustBackFit.nameScale([80], room: 0, fullSp: 17.5, floorSp: 12), 1)
    }

    /// TileFitTest's cases, a character each.
    func testTheTilesLayout() {
        let chars: (String) -> Double = { Double($0.count) }
        XCTAssertFalse(TileFit.fits("Medelhastighet", width: chars, room: 12, maxLines: 2))
        XCTAssertTrue(TileFit.fits("Medelhastighet", width: chars, room: 14, maxLines: 2))
        XCTAssertFalse(TileFit.fits("Spadek poziomu baterii", width: chars, room: 9, maxLines: 2))
        XCTAssertTrue(TileFit.fits("Spadek poziomu baterii", width: chars, room: 9, maxLines: 3))
        XCTAssertTrue(TileFit.fits("Spadek poziomu baterii", width: chars, room: 14, maxLines: 2))
        XCTAssertTrue(TileFit.fits("Battery drop", width: chars, room: 12, maxLines: 1))
        XCTAssertFalse(TileFit.fits("Battery drop", width: chars, room: 11, maxLines: 1))
        XCTAssertTrue(TileFit.fits("Battery drop", width: chars, room: 7, maxLines: 2))
        XCTAssertTrue(TileFit.fits("", width: chars, room: 0, maxLines: 1))
        XCTAssertTrue(TileFit.fits(nil, width: chars, room: 5, maxLines: 1))
        XCTAssertFalse(TileFit.fits("a", width: chars, room: 0, maxLines: 1))
        XCTAssertFalse(TileFit.fits("a", width: chars, room: 5, maxLines: 0))
        XCTAssertTrue(TileFit.fits("  Ride   time ", width: chars, room: 9, maxLines: 1))
        XCTAssertEqual(TileFit.columns(["Ride time", "Avg speed", "Battery drop"], width: chars, thirdRoom: 12, nameLines: 2), 3)
        XCTAssertEqual(TileFit.columns(["Tripptid", "Medelhastighet", "Minskad batterinivå"], width: chars, thirdRoom: 12, nameLines: 2), 2)
        let swedish = ["Tripptid", "Medelhastighet", "Minskad batterinivå"]
        XCTAssertEqual(TileFit.layout(swedish, width: chars, thirdRoom: 12, nameLines: 2, twoRowHeight: 180, tightHeight: 160, room: 200), .two)
        XCTAssertEqual(TileFit.layout(swedish, width: chars, thirdRoom: 12, nameLines: 2, twoRowHeight: 180, tightHeight: 160, room: 170), .twoTight)
        XCTAssertEqual(TileFit.layout(swedish, width: chars, thirdRoom: 12, nameLines: 2, twoRowHeight: 180, tightHeight: 160, room: 150), .threeCut)
        XCTAssertEqual(TileFit.nameLines("Medelhastighet", width: chars, room: 12, nameLines: 2), 1, "a word too wide: one line, an ellipsis")
        XCTAssertEqual(TileFit.nameLines("Avg speed", width: chars, room: 6, nameLines: 2), 2)
    }

    /// HomeMomentTest's hand-off hold, look-again cadence and minutes.
    func testTheHandOffAndTheLooks() {
        let min: Int64 = 60_000, end: Int64 = 1_700_000_000_000
        XCTAssertEqual(HomeMoment.minutesAgo(lastRideEndWall: end, now: end + 12 * min + 30_000), 12)
        XCTAssertEqual(HomeMoment.minutesAgo(lastRideEndWall: end, now: end - min), 0)
        XCTAssertEqual(HomeMoment.minutesAgo(lastRideEndWall: end, now: end + 59_000), 0)
        XCTAssertTrue(HomeMoment.holdRecording(shown: .recording, next: .parked, endedRide: "r2", foundRide: "r1", sinceStopMs: 300))
        XCTAssertTrue(HomeMoment.holdRecording(shown: .recording, next: .justBack, endedRide: "r2", foundRide: "r1", sinceStopMs: 300))
        XCTAssertFalse(HomeMoment.holdRecording(shown: .recording, next: .justBack, endedRide: "r2", foundRide: "r2", sinceStopMs: 300))
        XCTAssertFalse(HomeMoment.holdRecording(shown: .recording, next: .parked, endedRide: "r2", foundRide: nil, sinceStopMs: HomeMoment.handoffMs))
        XCTAssertFalse(HomeMoment.holdRecording(shown: .recording, next: .parked, endedRide: "r2", foundRide: nil, sinceStopMs: 30 * min))
        XCTAssertFalse(HomeMoment.holdRecording(shown: .recording, next: .parked, endedRide: "r2", foundRide: nil, sinceStopMs: -1))
        XCTAssertFalse(HomeMoment.holdRecording(shown: .recording, next: .charging, endedRide: "r2", foundRide: nil, sinceStopMs: 300))
        XCTAssertFalse(HomeMoment.holdRecording(shown: .parked, next: .parked, endedRide: "r2", foundRide: nil, sinceStopMs: 300))
        XCTAssertFalse(HomeMoment.holdRecording(shown: .recording, next: .parked, endedRide: nil, foundRide: nil, sinceStopMs: 300))
        let t: Int64 = 5_000_000
        XCTAssertTrue(HomeMoment.lookAgain(lastLook: -1, now: t, recordingChanged: false))
        XCTAssertFalse(HomeMoment.lookAgain(lastLook: t, now: t + 1000, recordingChanged: false))
        XCTAssertTrue(HomeMoment.lookAgain(lastLook: t, now: t + 1000, recordingChanged: true))
        XCTAssertFalse(HomeMoment.lookAgain(lastLook: t, now: t + HomeMoment.ridesRecheckMs - 1, recordingChanged: false))
        XCTAssertTrue(HomeMoment.lookAgain(lastLook: t, now: t + HomeMoment.ridesRecheckMs, recordingChanged: false))
        XCTAssertTrue(HomeMoment.lookAgain(lastLook: t, now: t - 1, recordingChanged: false))
    }

    /// RidesScreen.readThumb: GPS rows with accuracy 35 m or better, up to 64 spread over the ride, the longer side 1.
    func testTheRouteOutline() {
        var csv = "START,0,phone\n"
        for i in 0..<200 {
            let lat = 43.6 + Double(i) * 0.0001, lon = -116.2 + Double(i) * 0.0002
            csv += "GPS,\(i),\(i * 1000),\(lat),\(lon),\(i % 50 == 0 ? 80 : 5)\n"
        }
        csv += "GPS,x,y,NaN,1,5\nGPS,1,2,95,1,5\nMOTION,1,2,3\n"
        let outline = RouteThumb.outline(csv)
        XCTAssertEqual(outline.count, 2 + 2 * 64, "64 fixes")
        XCTAssertEqual(max(outline[0], outline[1]), 1, accuracy: 1e-5, "the longer side is 1")
        XCTAssertEqual(outline[2], 0, accuracy: 1e-5, "it starts at the west edge")
        XCTAssertEqual(outline[outline.count - 2], 1, accuracy: 1e-5, "and ends at the east edge")
        XCTAssertEqual(outline[3], outline[1], accuracy: 1e-5, "the start is the southmost (north is up)")
        XCTAssertTrue(RouteThumb.outline("START\nMOTION,1\n").isEmpty, "no fixes: no route")
        XCTAssertTrue(RouteThumb.outline("GPS,1,2,43.6,-116.2,99\n").isEmpty, "only poor fixes: no route")
        XCTAssertEqual(RouteThumb.outline("GPS,1,2,43.6,-116.2,5\n"), [0, 0, 0, 0], "one fix: a point")
        XCTAssertTrue(RouteThumb.read(URL(fileURLWithPath: "/nonexistent/ride-phone.csv")).isEmpty)
    }
}
