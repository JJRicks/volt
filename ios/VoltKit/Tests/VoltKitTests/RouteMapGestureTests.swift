// Android's RouteGestureValidation, check for check, on RouteMapModel: scrubbing along the route, panning, the blank
// tap, cancel, the pinch and its hand-off, the full-screen copy, a crossing's hysteresis, gaps and a single fix. The
// shapes are Android's (a 41-fix line, a crossing, a gap, one fix), moved to a synthetic spot in Hagley Park,
// Christchurch, New Zealand; positions are points, as Android's are dp. Plus the fit, the view state and the colours.
import Foundation
import XCTest
@testable import VoltKit

final class RouteMapGestureTests: XCTestCase {
    static let baseLat = -43.5300, baseLon = 172.6200

    static func point(_ lat: Double, _ lon: Double, _ i: Int, gap: Bool = false, segment: Int = 0, power: Double? = nil,
                      speed: Double? = nil, scooter: Double? = nil, grade: Double? = nil, accel: Double? = nil,
                      elevation: Double? = nil) -> PhoneTrack.Point {
        PhoneTrack.Point(monoMs: 1000 + Int64(i) * 1000, wallMs: 1_800_000_000_000 + Int64(i) * 1000, elapsedMs: Int64(i) * 1000,
                         latitude: lat, longitude: lon, accuracyM: 2, segment: segment, gapBefore: gap,
                         speedMps: speed, speedAccuracyMps: speed == nil ? nil : 0.1, altitudeM: nil, verticalAccuracyM: nil,
                         relativeAltitudeM: elevation, gradePercent: grade, gpsAccelerationMps2: accel, scooterAccelerationMps2: nil,
                         powerW: power, batteryPercent: nil, scooterSpeedKmh: scooter, elevationSource: "", distanceSoFarMeters: 0)
    }

    /// Android's 41-fix line: one latitude, longitudes 0.00001° apart.
    static func line() -> [PhoneTrack.Point] {
        (0..<41).map { point(baseLat, baseLon + Double($0) * 0.00001, $0, speed: 5) }
    }

    private var reading: PhoneTrack.Point?
    private var readings = 0

    private func map(_ points: [PhoneTrack.Point], _ width: Double, _ height: Double) -> RouteMapModel {
        let map = RouteMapModel(points: points)
        map.selection = { [unowned self] in self.reading = $0; self.readings += 1 }
        map.setSize(width: width, height: height)
        map.fitIfNeeded()
        return map
    }
    private func at(_ map: RouteMapModel, _ p: PhoneTrack.Point) -> (Double, Double) { (map.screenX(p), map.screenY(p)) }
    private func pointer(_ x: Double, _ y: Double, id: Int = 3) -> RouteMapModel.Pointer { .init(id: id, x: x, y: y) }
    private func down(_ m: RouteMapModel, _ x: Double, _ y: Double) { m.down(pointer(x, y)) }
    private func move(_ m: RouteMapModel, _ x: Double, _ y: Double) { m.move([pointer(x, y)]) }
    private func up(_ m: RouteMapModel, _ x: Double, _ y: Double) { m.up(pointer(x, y)) }
    private func same(_ a: PhoneTrack.Point?, _ b: PhoneTrack.Point) -> Bool { a?.elapsedMs == b.elapsedMs && a?.longitude == b.longitude }
    private func unchanged(_ m: RouteMapModel, _ x: Double, _ y: Double, _ zoom: Double, _ message: String) {
        XCTAssert(abs(m.centerX - x) < 1e-10 && abs(m.centerY - y) < 1e-10 && m.zoom == zoom, message)
    }

    func testInspectAndNavigateAtBothSizes() {
        for size in [(344.0, 290.0), (725.0, 600.0)] { inspectAndNavigate(size.0, size.1) }
    }

    private func inspectAndNavigate(_ width: Double, _ height: Double) {
        let track = Self.line()
        reading = nil
        let map = map(track, width, height)
        let start = at(map, track[5]), end = at(map, track[35])
        var centerX = map.centerX, centerY = map.centerY, zoom = map.zoom
        let outside = start.1 + 75
        down(map, start.0, start.1 + 12)
        XCTAssert(same(reading, track[5]), "Near-line press immediately selects a reading")
        XCTAssert(map.claimsTouch, "Route gesture prevents parent page scrolling")
        move(map, end.0, outside)
        XCTAssert(same(reading, track[35]), "Drag beyond the line target continues to the nearest route reading")
        unchanged(map, centerX, centerY, zoom, "Route scrubbing never pans or zooms the map")
        move(map, start.0, -30)
        XCTAssert(same(reading, track[5]), "Captured drag can reverse beyond the map edge without losing inspection")
        move(map, end.0, outside); up(map, end.0, outside)
        XCTAssert(same(reading, track[35]), "Release away from the line preserves the last inspected reading")
        XCTAssert(!map.claimsTouch && map.activePointer == -1, "Release returns gesture control to the page")

        // A blank-area start stays a pan even when the finger later crosses the route.
        down(map, end.0, outside)
        move(map, start.0, start.1); up(map, start.0, start.1)
        XCTAssert(abs(map.centerX - centerX) > 1e-10, "Off-route drag pans even after crossing the route")
        XCTAssert(same(reading, track[35]), "Panning does not change the inspected reading")
        map.fitRoute(); map.fitIfNeeded()
        down(map, 10, 10); up(map, 10, 10)
        XCTAssertNil(reading, "Blank map tap still dismisses the reading")

        // A cancelled scrub must release interception and leave the next blank drag usable.
        down(map, start.0, start.1); move(map, end.0, outside); map.cancel()
        XCTAssert(!map.claimsTouch && !map.scrubbingRoute, "Cancel releases scrub ownership")
        centerX = map.centerX
        down(map, 20, 20); move(map, 65, 20); up(map, 65, 20)
        XCTAssert(abs(map.centerX - centerX) > 1e-10, "Normal panning works after cancelled inspection")
        map.fitRoute(); map.fitIfNeeded()

        // A second finger explicitly changes from inspection to pinch; lifting it cannot jump.
        down(map, start.0, start.1)
        let second = start.0 + 36
        map.pointerDown([pointer(start.0, start.1, id: 3), pointer(second, start.1, id: 7)])
        XCTAssert(!map.scrubbingRoute, "Second finger intentionally switches to map navigation")
        map.move([pointer(start.0 - 18, start.1, id: 3), pointer(second + 18, start.1, id: 7)])
        XCTAssert(map.zoom > zoom, "Pinch zoom remains usable after starting on the route")
        map.pointerUp([pointer(second + 18, start.1, id: 7), pointer(start.0 - 18, start.1, id: 3)], index: 1)
        centerX = map.centerX; centerY = map.centerY; zoom = map.zoom
        map.move([pointer(second + 18, start.1, id: 7)])
        unchanged(map, centerX, centerY, zoom, "Pointer handoff does not jump after the pinch")
        map.move([pointer(second + 40, start.1, id: 7)])
        XCTAssert(abs(map.centerX - centerX) > 1e-10, "Remaining pinch finger stays in navigation instead of recapturing route")
        map.up(pointer(second + 40, start.1, id: 7))

        // Opening and closing full screen copies the inspection and viewport, not the active gesture.
        let expanded = RouteMapModel(points: track)
        expanded.setSize(width: 725, height: 600)
        expanded.restore(map.viewState())
        XCTAssert(expanded.selected == map.selected && expanded.zoom == map.zoom, "Expanded view retains inspected point and zoom")
        XCTAssert(!expanded.scrubbingRoute, "Fullscreen copy does not inherit a held gesture")
        down(map, start.0, start.1); map.close()
        XCTAssert(!map.claimsTouch && map.activePointer == -1, "Closing a map releases any active gesture")
        expanded.close()
    }

    func testCrossingContinuity() {
        let b = (Self.baseLat, Self.baseLon)
        let track = [Self.point(b.0, b.1, 0), Self.point(b.0 + 0.0001, b.1 + 0.0001, 1),
                     Self.point(b.0 + 0.0001, b.1, 2), Self.point(b.0, b.1 + 0.0001, 3)]
        let map = map(track, 400, 350)
        let a = at(map, track[2]), bb = at(map, track[3])
        down(map, a.0 * 0.8 + bb.0 * 0.2, a.1 * 0.8 + bb.1 * 0.2)
        move(map, (a.0 + bb.0) / 2, (a.1 + bb.1) / 2)
        XCTAssert(abs(map.scrubPosition - 2.5) < 0.01, "Crossing retains the current pass rather than jumping to an earlier pass")
        let earlierA = at(map, track[0]), earlierB = at(map, track[1])
        let cx = (a.0 + bb.0) / 2, cy = (a.1 + bb.1) / 2
        let length = hypot(earlierB.0 - earlierA.0, earlierB.1 - earlierA.1)
        let ux = (earlierB.0 - earlierA.0) / length, uy = (earlierB.1 - earlierA.1) / length
        for direction in [1.0, -1.0] {
            let px = cx + ux * 2 * direction, py = cy + uy * 2 * direction
            XCTAssert(map.hitRoute(px, py) < 2, "Offset crossing fixture is geometrically closer to the earlier pass")
            move(map, px, py)
            XCTAssert(map.scrubPosition >= 2 && map.scrubPosition <= 3, "Small finger wobble at a crossing retains the current pass")
        }
        move(map, cx + ux * 10, cy + uy * 10)
        XCTAssert(map.scrubPosition < 1, "A clearly nearer pass escapes crossing hysteresis")
        move(map, a.0 * 0.8 + bb.0 * 0.2, a.1 * 0.8 + bb.1 * 0.2)
        move(map, a.0 * 0.2 + bb.0 * 0.8, a.1 * 0.2 + bb.1 * 0.8)
        XCTAssertEqual(map.selected, 3, "Dragging through the crossing continues in the finger's direction")
        up(map, bb.0, bb.1); map.close()
    }

    func testGapsAndSinglePoint() {
        let gap = [Self.point(Self.baseLat, Self.baseLon, 0), Self.point(Self.baseLat, Self.baseLon + 0.0002, 1, gap: true)]
        var map = map(gap, 400, 300)
        let a = at(map, gap[0]), b = at(map, gap[1])
        down(map, (a.0 + b.0) / 2, a.1)
        XCTAssert(!map.scrubbingRoute, "A missing GPS bridge cannot capture route inspection")
        map.cancel()
        down(map, a.0, a.1); move(map, b.0, b.1 + 40)
        XCTAssertEqual(map.selected, 1, "Scrubbing across a gap snaps to a real visible endpoint")
        up(map, b.0, b.1); map.close()
        let one = [Self.point(Self.baseLat, Self.baseLon, 0)]
        map = self.map(one, 344, 290)
        let p = at(map, one[0])
        down(map, p.0, p.1); move(map, p.0 + 100, p.1 + 100)
        XCTAssertEqual(map.selected, 0, "A single GPS marker remains inspectable while dragging")
        up(map, p.0, p.1); map.close()
    }

    func testNoRouteTakesNoTouches() {
        let map = map([], 300, 300)
        XCTAssertFalse(map.down(pointer(10, 10)), "A map with no route takes no touches (the page keeps them)")
        XCTAssertFalse(map.claimsTouch)
    }

    func testFitCentresAndZoomsTheRoute() {
        let track = Self.line()
        let map = map(track, 344, 290)
        // The route spans 0.0004° of longitude: the fitted zoom is the largest whole zoom at which it fits 70 pt inside
        // the map, capped at 18 (RouteMapView.fit).
        let span = RouteMapModel.x(track[40].longitude) - RouteMapModel.x(track[0].longitude)
        let expected = min(18.0, (log((274 / span) / 256) / log(2)).rounded(.down))
        XCTAssertEqual(map.zoom, expected)
        XCTAssertEqual(map.screenX(track[0]) + map.screenX(track[40]), 344, accuracy: 1e-6, "Centred across")
        XCTAssertEqual(map.screenY(track[20]), 145, accuracy: 1e-6, "Centred down")
        map.zoomBy(10); XCTAssertEqual(map.zoom, 19, "Zoom stops at 19")
        map.zoomBy(-30); XCTAssertEqual(map.zoom, 2, "and at 2")
        map.fitRoute(); map.fitIfNeeded()
        XCTAssertEqual(map.zoom, expected, "Fit restores the fitted view")
    }

    func testRestoredViewSurvivesTheFirstSize() {
        let track = Self.line()
        let inline = map(track, 344, 300)
        inline.zoomBy(-5)
        inline.metric = "speed"
        let state = inline.viewState()
        let full = RouteMapModel(points: track)
        full.restore(state)
        full.setSize(width: 393, height: 640)
        full.fitIfNeeded()
        XCTAssertEqual(full.zoom, state.zoom, "A restored view keeps its zoom through the first layout")
        XCTAssertEqual(full.metric, "speed")
        full.setSize(width: 640, height: 393)
        full.fitIfNeeded()
        let fresh = map(track, 640, 393)
        XCTAssertEqual(full.zoom, fresh.zoom, "A later size change fits the route again")
        XCTAssertNotEqual(full.zoom, state.zoom)
    }

    func testAntimeridianRouteFitsAcrossIt() {
        let track = [Self.point(-16.8, 179.9995, 0), Self.point(-16.8, -179.9995, 1)]
        let map = map(track, 344, 290)
        let a = map.screenX(track[0]), b = map.screenX(track[1])
        XCTAssert(abs(a - b) < 344, "The two fixes either side of 180° are drawn beside each other: \(a) \(b)")
        XCTAssert(a > 0 && a < 344 && b > 0 && b < 344)
    }

    func testColoursByMetric() {
        let track = [Self.point(Self.baseLat, Self.baseLon, 0, power: 0, speed: 0, grade: -12, accel: -2, elevation: 0),
                     Self.point(Self.baseLat, Self.baseLon + 0.0001, 1, power: 4000, speed: 10, grade: 12, accel: 2, elevation: 10),
                     Self.point(Self.baseLat, Self.baseLon + 0.0002, 2, power: nil, speed: nil, grade: 0, accel: nil, elevation: nil)]
        let map = RouteMapModel(points: track)
        XCTAssertEqual(map.color(0), 0x23499B, "No power is the low end")
        XCTAssertEqual(map.color(2), 0x808080, "Missing power is grey")
        XCTAssertTrue(map.missing(2))
        map.metric = "grade"
        XCTAssertEqual(map.color(0), 0x0072B2); XCTAssertEqual(map.color(1), 0xD55E00); XCTAssertEqual(map.color(2), 0xE2E2E2)
        XCTAssertFalse(map.missing(2))
        map.metric = "accel"
        XCTAssertEqual(map.color(0), 0x0072B2); XCTAssertTrue(map.missing(2))
        map.metric = "elevation"
        XCTAssertEqual(map.color(0), 0x23499B); XCTAssertEqual(map.color(1), 0xFFD246)
        map.metric = "speed"
        XCTAssertEqual(map.color(0), 0x23499B, "A stop is the low end, not no-data"); XCTAssertTrue(map.missing(2))
    }

    func testDrawnNeverBridgesGapsOrSegments() {
        let track = [Self.point(Self.baseLat, Self.baseLon, 0), Self.point(Self.baseLat, Self.baseLon + 0.0001, 1),
                     Self.point(Self.baseLat, Self.baseLon + 0.0002, 2, gap: true),
                     Self.point(Self.baseLat, Self.baseLon + 0.0003, 3, gap: false, segment: 1)]
        let map = RouteMapModel(points: track)
        XCTAssertEqual([0, 1, 2, 3].map(map.drawn), [false, true, false, false])
    }

    func testPopupLegendAndReadoutWords() {
        let track = [Self.point(Self.baseLat, Self.baseLon, 0, power: 1250, speed: 5, scooter: 19.5, grade: 2.46, accel: -0.254, elevation: 3.7),
                     Self.point(Self.baseLat, Self.baseLon + 0.0001, 1, power: 640, speed: nil, scooter: 20, grade: nil, accel: nil, elevation: nil)]
        let map = RouteMapModel(points: track)
        var popup = RouteMapText.popup(map, 0, units: "mi")
        XCTAssertEqual(popup.primary, "1.25 kW")
        XCTAssertEqual(popup.rest, ["≈+2.5% grade", "11 mph"])
        map.metric = "speed"
        popup = RouteMapText.popup(map, 0, units: "dual")
        XCTAssertEqual(popup.primary, "12 mph / 20 km/h · scooter")
        XCTAssertEqual(popup.rest, ["1.25 kW", "GPS 11 mph / 18 km/h"])
        map.metric = "elevation"
        XCTAssertEqual(RouteMapText.popup(map, 0, units: "km").primary, "Elevation +4 m")
        XCTAssertEqual(RouteMapText.popup(map, 1, units: "mi").primary, "Elevation not measured")
        map.metric = "accel"
        XCTAssertEqual(RouteMapText.popup(map, 0, units: "km").primary, "-0.25 m/s² GPS accel")
        map.metric = "grade"
        XCTAssertEqual(RouteMapText.popup(map, 1, units: "km").primary, "Grade not measured")
        XCTAssertEqual(RouteMapText.popup(map, 1, units: "km").rest, ["640 W"])

        map.metric = "power"
        var legend = RouteMapText.legend(map, units: "mi")
        XCTAssertEqual(legend.labels, ["0", "1,500 W"])
        XCTAssertEqual(legend.description, "Power magnitude · blue 0 → yellow 1,500 W · gray: missing")
        map.metric = "accel"
        legend = RouteMapText.legend(map, units: "mi")
        XCTAssertEqual(legend.labels, ["\u{2212}2", "0", "+2 m/s²"])
        map.metric = "speed"
        legend = RouteMapText.legend(map, units: "km")
        XCTAssertEqual(legend.title, "Speed · scooter"); XCTAssertEqual(legend.shortTitle, "Speed")

        let cells = RouteMapText.readout(track[0], units: "km")
        XCTAssertEqual(cells.map(\.value), ["0s", "18.0 km/h", "19.5 km/h", "1250 W", "—", "≈+2.5%", "-0.25 m/s²", "—"])
        XCTAssertEqual(cells[4].spoken, "Battery, not measured")
        XCTAssertEqual(cells[1].spoken, "GPS, 18.0 km/h, accuracy ±2 m")
        XCTAssertEqual(RouteMapText.signed(-0.0, 0), "-0")
        XCTAssertEqual(RouteMapText.grouped(1234567.5, 0), "1,234,568")
    }

    /// The basemap's area: every route point sits where the visible area puts it, at every zoom the buttons reach.
    func testVisibleWorldPlacesThePointsWhereTheRouteDraws() {
        let track = Self.line()
        let m = map(track, 344, 300)
        for zoom in [4, 12, 17, 19] {
            m.restore(.init(zoom: Double(zoom), centerX: m.centerX, centerY: m.centerY, fitted: true, metric: m.metric, selected: -1))
            let v = m.visibleWorld()
            XCTAssertEqual(v.width / v.height, 344.0 / 300.0, accuracy: 1e-12)
            for p in [track[0], track[20], track[40]] {
                let x = (RouteMapModel.x(p.longitude) - v.x) / v.width * 344, y = (RouteMapModel.y(p.latitude) - v.y) / v.height * 300
                XCTAssertEqual(x, m.screenX(p), accuracy: 1e-6, "zoom \(zoom)")
                XCTAssertEqual(y, m.screenY(p), accuracy: 1e-6, "zoom \(zoom)")
            }
        }
    }
}
