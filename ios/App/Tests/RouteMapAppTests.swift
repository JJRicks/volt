// The ride map on screen (RouteMapCanvas, RouteMapController, RideRouteMap's files rule): the page's scroller waits for
// the map's touches; the route is drawn in its colours, a missing stretch dashed grey, with the S and E markers; the
// popup keeps beside the button column and inside the map; Expand's copy and its return; a tap outside the map clears
// what it inspects; which rides reserve the map's place. Synthetic routes only (Hagley Park, Christchurch); nothing here
// loads a map or touches the network.

import UIKit
import XCTest
import VoltKit
@testable import Volt

final class RouteMapAppTests: XCTestCase {
    private static let lat = -43.5310, lon = 172.6205

    private func point(_ i: Int, lat: Double, lon: Double, power: Double? = 400, speed: Double? = 5) -> PhoneTrack.Point {
        PhoneTrack.Point(elapsedMs: Int64(i) * 1000, latitude: lat, longitude: lon, speedMps: speed, relativeAltitudeM: Double(i) / 10,
                         gradePercent: 1.5, gpsAccelerationMps2: 0.1, powerW: power, batteryPercent: 80, scooterSpeedKmh: 18)
    }

    /// A west-to-east line: power everywhere except a stretch in the middle.
    private func line(_ count: Int = 40) -> [PhoneTrack.Point] {
        (0..<count).map { i in point(i, lat: Self.lat, lon: Self.lon + Double(i) * 0.0001, power: (15..<25).contains(i) ? nil : 400) }
    }

    private func canvas(_ points: [PhoneTrack.Point], width: CGFloat = 344, height: CGFloat = 300, dark: Bool = false) -> RouteMapCanvas {
        let view = RouteMapCanvas(model: RouteMapModel(points: points))
        view.overrideUserInterfaceStyle = dark ? .dark : .light
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        view.layoutIfNeeded()
        return view
    }

    /// The view drawn into an RGBA bitmap at 1 pixel a point.
    private struct Shot {
        let bytes: [UInt8]
        let width: Int
        func pixel(_ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) {
            let i = (Int(y) * width + Int(x)) * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
    }

    private func image(_ view: UIView) -> Shot {
        let w = Int(view.bounds.width), h = Int(view.bounds.height)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: 0, y: CGFloat(h))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            view.draw(view.bounds)
            UIGraphicsPopContext()
        }
        return Shot(bytes: bytes, width: w)
    }

    private func pixel(_ shot: Shot, _ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) { shot.pixel(x, y) }

    // MARK: touches

    func testThePageScrollerWaitsForTheMap() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        let map = canvas(line())
        scroll.addSubview(map)
        guard let touches = map.gestureRecognizers?.first(where: { $0 is RouteTouchRecognizer }) as? RouteTouchRecognizer else {
            return XCTFail("The map has its touch recogniser")
        }
        XCTAssertTrue(touches.gestureRecognizer(touches, shouldBeRequiredToFailBy: scroll.panGestureRecognizer),
                      "A scroll that starts on the map waits for the map (requestDisallowInterceptTouchEvent)")
        XCTAssertFalse(touches.cancelsTouchesInView)
        let tap = UITapGestureRecognizer()
        map.addGestureRecognizer(tap)
        XCTAssertFalse(touches.gestureRecognizer(touches, shouldBeRequiredToFailBy: tap), "Only a scroller's pan waits")
    }

    // MARK: drawing

    func testTheRouteIsDrawnInItsColoursWithMissingStretchesDashed() {
        for dark in [false, true] {
            let view = canvas(line(), dark: dark)
            let model = view.model
            let shot = image(view)
            // A powered stretch: the 4 pt line in power's colour at 400 W of a 1,000 W top.
            let a = CGPoint(x: model.screenX(model.points[5]), y: model.screenY(model.points[5]))
            let b = CGPoint(x: model.screenX(model.points[6]), y: model.screenY(model.points[6]))
            let mid = pixel(shot, (a.x + b.x) / 2, (a.y + b.y) / 2)
            let want = model.color(6)
            XCTAssertEqual(mid.r, Int(want >> 16 & 255), accuracy: 3, "dark \(dark): the line's red")
            XCTAssertEqual(mid.g, Int(want >> 8 & 255), accuracy: 3)
            XCTAssertEqual(mid.b, Int(want & 255), accuracy: 3)
            // The missing stretch (no power at points 15...24) is grey 128 along its dashes somewhere.
            var grey = 0
            let from = model.screenX(model.points[15]), to = model.screenX(model.points[24]), y = model.screenY(model.points[20])
            var x = from
            while x < to {
                let p = pixel(shot, x, y)
                if abs(p.r - 128) < 4 && abs(p.g - 128) < 4 && abs(p.b - 128) < 4 { grey += 1 }
                x += 1
            }
            XCTAssertGreaterThan(grey, 10, "dark \(dark): a missing stretch is dashed grey")
            XCTAssertLessThan(Double(grey), Double(to - from) * 0.8, "dark \(dark): with gaps in the dashes")
        }
    }

    func testAnEmptyRouteSaysSoAndTakesNoTouches() {
        let view = canvas([])
        _ = image(view)
        XCTAssertFalse(view.model.down(.init(id: 0, x: 100, y: 100)))
    }

    // MARK: the popup

    func testThePopupStaysBesideTheButtonsAndInsideTheMap() {
        let points = line()
        for (width, height) in [(CGFloat(344), CGFloat(300)), (393, 640), (440, 300)] {
            let view = canvas(points, width: width, height: height)
            for metric in RouteMapModel.metrics {
                view.model.metric = metric
                for i in [0, 10, 20, 39] {
                    let layout = view.popupLayout(i)
                    XCTAssertGreaterThanOrEqual(layout.box.minX, 8, "\(metric) \(i): inside the left edge")
                    XCTAssertLessThanOrEqual(layout.box.maxX, width - RouteMapCanvas.PopupLayout.controls + 0.001, "\(metric) \(i): beside the buttons")
                    XCTAssertGreaterThanOrEqual(layout.box.minY, 8)
                    XCTAssertLessThanOrEqual(layout.box.maxY, height - 8 + 0.001)
                    XCTAssertFalse(layout.primary.isEmpty)
                }
            }
        }
    }

    func testANarrowMapBreaksTheContextLineAtItsJoins() {
        // Speed coloured: power, then GPS speed as context; at 344 pt with the largest text they don't fit one line.
        VoltTextScale.factor = 1.3
        defer { VoltTextScale.factor = 1 }
        let view = canvas(line(), width: 240, height: 420)
        view.overrideUserInterfaceStyle = .light
        view.model.metric = "speed"
        let layout = view.popupLayout(20)
        let joined = RouteMapText.popup(view.model, 20, units: "dual").rest
        XCTAssertFalse(layout.lines.isEmpty)
        for line in layout.lines {
            XCTAssertFalse(line.hasPrefix(" · ") || line.hasSuffix(" · "), "A break falls at a join, never inside a value")
            XCTAssertTrue(joined.contains(where: { line.contains($0) }) || layout.lines.count == 1)
        }
    }

    // MARK: full screen and taps

    func testExpandCopiesTheViewAndClosingBringsItBack() {
        let inline = RouteMapController(points: line())
        inline.model.setSize(width: 344, height: 300)
        inline.model.fitIfNeeded()
        inline.choose("grade")
        let p = RouteMapModel.Pointer(id: 0, x: inline.model.screenX(inline.model.points[12]), y: inline.model.screenY(inline.model.points[12]))
        inline.model.down(p); inline.model.up(p)
        XCTAssertEqual(inline.selected?.elapsedMs, 12_000)
        let full = RouteMapController(points: inline.model.points)
        full.copyView(from: inline)
        XCTAssertEqual(full.metric, "grade")
        XCTAssertEqual(full.selected?.elapsedMs, 12_000, "The full-screen map shows the same inspected point")
        full.model.setSize(width: 393, height: 560)
        full.choose("speed")
        full.model.zoomBy(2)
        inline.copyView(from: full)
        XCTAssertEqual(inline.metric, "speed", "Closing full screen keeps its colouring")
        XCTAssertEqual(inline.model.zoom, full.model.zoom)
    }

    func testATapOutsideTheMapClearsItsInspection() {
        let map = RouteMapController(points: line())
        map.model.setSize(width: 344, height: 300)
        map.model.fitIfNeeded()
        map.frameOnScreen = CGRect(x: 16, y: 120, width: 344, height: 300)
        let p = RouteMapModel.Pointer(id: 0, x: map.model.screenX(map.model.points[3]), y: map.model.screenY(map.model.points[3]))
        map.model.down(p); map.model.up(p)
        RouteMapTaps.shared.add(map)
        defer { RouteMapTaps.shared.remove(map) }
        RouteMapTaps.shared.tapped(at: CGPoint(x: 100, y: 200))
        XCTAssertNotNil(map.selected, "A tap on the map itself is the map's")
        RouteMapTaps.shared.tapped(at: CGPoint(x: 100, y: 600))
        XCTAssertNil(map.selected, "A tap elsewhere on the page clears the reading")
    }

    // MARK: which rides reserve the map's place

    func testOnlyRidesWithPhoneFilesReserveTheMap() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("route-map-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "route-map-tests-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        let rides = model.rides
        try FileManager.default.createDirectory(at: rides.phoneDirectory, withIntermediateDirectories: true)
        XCTAssertFalse(rides.hasPhoneFiles("a"))
        try Data().write(to: rides.phoneDirectory.appendingPathComponent("a-motion.csv"))
        XCTAssertTrue(rides.hasPhoneFiles("a"), "A motion file alone reserves the place while it loads")
        XCTAssertFalse(rides.hasPhoneJournal("a"), "but without a journal there is nothing to call unavailable")
        try Data().write(to: rides.phoneDirectory.appendingPathComponent("a-phone.csv"))
        XCTAssertTrue(rides.hasPhoneJournal("a"))
    }
}
