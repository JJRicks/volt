// Apple's map under the ride maps (RouteMapStack, RouteBasemap, MapSettingsModel): nothing of MapKit's is made before
// the rider agrees (a restored "on" without the iPhone's consent included), and only the basemap's file uses MapKit;
// the map shows exactly the route's area at the zooms the buttons reach; Apple's logo and Legal link stay clear of the
// route and the buttons; the shared style as Android's MapStyleValidation checks it for the ride maps; full screen's
// Close keeps the inspected point; and the route's drawing cost on long rides. Synthetic routes only (Hagley Park).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class RouteBasemapAppTests: XCTestCase {
    private static let lat = -43.5310, lon = 172.6205
    private var suites: [String] = []

    override func tearDown() {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        super.tearDown()
    }

    private func defaults() -> UserDefaults {
        let name = "volt-basemap-test-" + UUID().uuidString
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func point(_ i: Int, lat: Double, lon: Double, power: Double? = 400) -> PhoneTrack.Point {
        PhoneTrack.Point(elapsedMs: Int64(i) * 1000, latitude: lat, longitude: lon, speedMps: 5, relativeAltitudeM: Double(i) / 10,
                         gradePercent: 1.5, gpsAccelerationMps2: 0.1, powerW: power, batteryPercent: 80, scooterSpeedKmh: 18)
    }

    /// A loop round the park, one fix a second for `seconds`, power wandering so the colour changes along it.
    private func loop(_ seconds: Int) -> [PhoneTrack.Point] {
        let metresPerLat = 111_195.0, metresPerLon = 111_195.0 * cos(Self.lat * Double.pi / 180)
        return (0..<seconds).map { t in
            let angle = 1.75 * Double.pi * Double(t) / Double(seconds) * Double(max(1, seconds / 840))
            let north: Double = 330 * sin(angle), east: Double = 600 * cos(angle)
            let watts: Double = (420 + 380 * sin(Double(t) / 29)).rounded()
            return point(t, lat: Self.lat + north / metresPerLat, lon: Self.lon + east / metresPerLon, power: watts)
        }
    }

    private func line(_ count: Int = 40) -> [PhoneTrack.Point] {
        (0..<count).map { point($0, lat: Self.lat, lon: Self.lon + Double($0) * 0.0001) }
    }

    /// A stack in a window, laid out at the size.
    private func stack(_ points: [PhoneTrack.Point], width: CGFloat = 344, height: CGFloat = 300, on: Bool, dark: Bool = false) -> (RouteMapStack, UIWindow) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        let view = RouteMapStack(model: RouteMapModel(points: points))
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        view.show(basemap: on, dark: dark)
        view.layoutIfNeeded()
        return (view, window)
    }

    // MARK: - consent first

    func testNoMapKitBeforeTheRiderAgrees() {
        let d = defaults()
        let store = UserDefaultsPrefStorage(d)
        // As an Android backup brings them: Android's map on and agreed to, the iPhone's switch on without its consent.
        _ = store.set(.boolean(true), "app_settings", "map_basemap_enabled")
        _ = store.set(.boolean(true), "app_settings", "map_basemap_explained")
        _ = store.set(.boolean(true), "app_settings", AppleMaps.enabledKey)
        _ = store.set(.boolean(true), "app_settings", "just_back_basemap")
        let maps = MapSettingsModel(d)
        XCTAssertFalse(maps.rideMapsOn)
        let before = RouteBasemap.made
        let (view, _) = stack(line(), on: maps.rideMapsOn)
        view.canvas.setNeedsDisplay(); view.canvas.layer.displayIfNeeded()
        XCTAssertNil(view.basemap)
        XCTAssertEqual(RouteBasemap.made, before, "no MKMapView before the consent")
        XCTAssertTrue(maps.setRideMaps(true), "turning it on asks first")
        view.show(basemap: maps.rideMapsOn, dark: false)
        XCTAssertEqual(RouteBasemap.made, before, "still none while the consent step is open")
        maps.approve()
        XCTAssertTrue(maps.rideMapsOn)
        view.show(basemap: maps.rideMapsOn, dark: false)
        XCTAssertEqual(RouteBasemap.made, before + 1)
        XCTAssertNotNil(view.basemap?.view.superview)
        XCTAssertFalse(maps.setRideMaps(false))
        view.show(basemap: maps.rideMapsOn, dark: false)
        XCTAssertNil(view.basemap)
        XCTAssertEqual(view.subviews.count, 1, "Apple's map leaves the view tree when off")
        XCTAssertFalse(view.canvas.basemap)
        // Android's keys as they came; the iPhone wrote only its own.
        XCTAssertEqual(store.value("app_settings", "map_basemap_enabled", as: .boolean), .boolean(true))
        XCTAssertNil(store.value("app_settings", "map_tile_url", as: .string))
        XCTAssertNil(store.value("app_settings", MapStyle.KEY, as: .string), "showing the maps saves no pick")
    }

    func testOnlyTheBasemapFileUsesMapKit() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let ios = tests.deletingLastPathComponent().deletingLastPathComponent()
        var users: [String] = []
        for folder in ["App/Sources", "App/Live", "VoltKit/Sources"] {
            let root = ios.appendingPathComponent(folder)
            guard let walker = FileManager.default.enumerator(atPath: root.path) else { continue }
            for case let path as String in walker where path.hasSuffix(".swift") {
                let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
                if text.range(of: #"(?m)^\s*(@preconcurrency\s+)?import\s+(MapKit|_MapKit_SwiftUI)"#, options: .regularExpression) != nil {
                    users.append(folder + "/" + path)
                }
            }
        }
        XCTAssertEqual(users, ["App/Sources/Views/Rides/RouteBasemap.swift"])
    }

    // MARK: - alignment

    func testAppleMapShowsTheRoutesAreaAtEveryZoom() {
        let points = line()
        let (view, window) = stack(points, on: true)
        _ = window
        let model = view.canvas.model
        model.fitIfNeeded()
        var worst = 0.0
        for zoom in [4.0, 12, 17, 19] {
            model.restore(.init(zoom: zoom, centerX: model.centerX, centerY: model.centerY, fitted: true, metric: model.metric, selected: -1))
            view.canvas.setNeedsDisplay(); view.canvas.layer.displayIfNeeded()
            for p in [points[0], points[20], points[39]] {
                guard let at = view.mapPoint(latitude: p.latitude, longitude: p.longitude) else { return XCTFail("no basemap") }
                let dx = abs(Double(at.x) - model.screenX(p)), dy = abs(Double(at.y) - model.screenY(p))
                worst = max(worst, dx, dy)
                XCTAssertLessThanOrEqual(dx, 0.5, "x at zoom \(zoom)")
                XCTAssertLessThanOrEqual(dy, 0.5, "y at zoom \(zoom)")
            }
        }
        print("ROUTE-BASEMAP alignment worst \(worst) pt")
    }

    // MARK: - Apple's logo and Legal link

    func testLogoAndLegalStayClearOfTheRouteAndTheButtons() {
        for width in [344.0, 375.0, 440.0] as [CGFloat] {
            let (view, window) = stack(line(), width: width, on: true)
            _ = window
            let clear = view.canvas.keepClear
            XCTAssertFalse(clear.isEmpty, "found at \(width)")
            for r in clear {
                let inside = r.intersection(view.bounds)
                XCTAssertFalse(inside.isEmpty, "on the map at \(width): \(r)")
                XCTAssertLessThanOrEqual(inside.maxX, width - RouteMapCanvas.PopupLayout.controls + 4, "clear of the buttons at \(width): \(r)")
                XCTAssertGreaterThan(inside.minY, 38, "clear of the scale chip at \(width): \(r)")
                XCTAssertFalse(view.canvas.point(inside: CGPoint(x: inside.midX, y: inside.midY), with: nil), "their touches go to them")
            }
            XCTAssertTrue(view.canvas.point(inside: CGPoint(x: width / 2, y: 150), with: nil), "the route keeps its touches")
            print("ROUTE-BASEMAP attribution at \(width): \(clear)")
        }
    }

    // MARK: - style (Android's MapStyleValidation, for the ride maps)

    func testTheStyleFollowsThePickOrTheTheme() {
        let d = defaults()
        let store = UserDefaultsPrefStorage(d)
        _ = store.set(.boolean(true), "app_settings", AppleMaps.enabledKey)
        _ = store.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        let inline = MapSettingsModel(d), full = MapSettingsModel(d)
        // Never picked: the theme's, both ways, and nothing saved.
        XCTAssertTrue(inline.dark(.dark)); XCTAssertFalse(inline.dark(.light))
        XCTAssertNil(store.value("app_settings", MapStyle.KEY, as: .string))
        // Dark theme, flipped on the full-screen map: light saved, and the inline map follows.
        full.setDark(false)
        XCTAssertEqual(store.value("app_settings", MapStyle.KEY, as: .string), .string("light"))
        inline.refresh()
        XCTAssertFalse(inline.dark(.dark), "the inline map under the full-screen one follows the flip")
        // The light pick holds in the light theme; flipped there to dark, dark in the light theme.
        XCTAssertFalse(inline.dark(.light))
        inline.setDark(true)
        XCTAssertTrue(full.settings.dark(darkTheme: false))
        // Removed: the theme again.
        _ = store.set(nil, "app_settings", MapStyle.KEY)
        inline.refresh()
        XCTAssertFalse(inline.dark(.light)); XCTAssertTrue(inline.dark(.dark))
    }

    func testADarkMapDrawsWhiteCasingInTheLightThemeAndBasemapOffFollowsTheTheme() {
        let points = line()
        let (view, window) = stack(points, on: true, dark: true)
        window.overrideUserInterfaceStyle = .light
        let model = view.canvas.model
        model.fitIfNeeded()
        let a = model.points[3]
        let x = model.screenX(a), y = model.screenY(a)
        // Above the 4 pt line, inside the 7 pt casing: the brightest and darkest of the rows there.
        let rows = (Int(y - 4)...Int(y - 2)).map { pixel(view.canvas, CGPoint(x: x, y: Double($0))) }.map { $0.r + $0.g + $0.b }
        XCTAssertGreaterThan(rows.max() ?? 0, 3 * 230, "white casing on a dark map in the light theme: \(rows)")
        view.show(basemap: false, dark: true)
        let plain = (Int(y - 4)...Int(y - 2)).map { pixel(view.canvas, CGPoint(x: x, y: Double($0))) }.map { $0.r + $0.g + $0.b }
        XCTAssertLessThan(plain.min() ?? 999, 3 * 80, "without the basemap the light theme's dark casing: \(plain)")
        let paper = pixel(view.canvas, CGPoint(x: 20, y: 281))
        XCTAssertEqual(paper.r, 0xEC, "the light theme's paper without the basemap")
    }

    /// #800 r1: the summary and Dark map follow the iPhone's ride map only; Android's Just back switch, restored and
    /// with Apple's consent given, changes neither (the iPhone has no Home map yet).
    func testTheSummaryAndDarkMapFollowOnlyTheRideMap() {
        let d = defaults()
        let store = UserDefaultsPrefStorage(d)
        let maps = MapSettingsModel(d)
        XCTAssertFalse(maps.darkMapShown)
        XCTAssertEqual(maps.summary, L.off)
        _ = store.set(.boolean(true), "app_settings", "just_back_basemap")
        _ = store.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        maps.refresh()
        XCTAssertFalse(maps.darkMapShown, "Android's card switch shows no Dark map here")
        XCTAssertEqual(maps.summary, L.off, "nor a Home map in the summary")
        XCTAssertEqual(maps.setRideMaps(true), false, "consent already given: on at once")
        XCTAssertTrue(maps.darkMapShown)
        XCTAssertEqual(maps.summary, "Apple Maps")
        XCTAssertEqual(maps.setRideMaps(false), false)
        XCTAssertFalse(maps.darkMapShown, "Online map Off hides Dark map")
        XCTAssertEqual(maps.summary, L.off)
    }

    // MARK: - full screen's Close (#793 review)

    func testCloseKeepsTheInspectedPoint() {
        let points = line()
        let full = RouteMapController(points: points)
        full.model.setSize(width: 344, height: 300)
        full.model.fitIfNeeded()
        let p = points[10]
        let at = RouteMapModel.Pointer(id: 0, x: full.model.screenX(p), y: full.model.screenY(p))
        full.model.down(at); full.model.up(at)
        XCTAssertEqual(full.model.selected, 10)
        full.frameOnScreen = CGRect(x: 0, y: 60, width: 344, height: 300)
        let close = CGRect(x: 290, y: 4, width: 48, height: 48)
        full.keepFrames = [close]
        full.tapped(at: CGPoint(x: close.midX, y: close.midY))
        XCTAssertEqual(full.model.selected, 10, "Close keeps the point")
        let inline = RouteMapController(points: points)
        inline.copyView(from: full)
        XCTAssertEqual(inline.model.selected, 10, "and the inline map gets it back")
        full.tapped(at: CGPoint(x: 100, y: 500))
        XCTAssertEqual(full.model.selected, -1, "any other tap outside the map still clears it")
    }

    // MARK: - drawing cost (#793 review)

    /// A scrub's work, not its time (#793 review; the CI timing comparison flaked): while a point is inspected the route is
    /// drawn once into the kept image and every scrub frame after that draws only the point and its popup, while a frame
    /// with nothing inspected (and a pan) draws the whole route each time. The times are printed, and checked only
    /// against a ceiling loose enough for a slow shared runner.
    func testLongRidesDrawQuickly() {
        for (name, seconds) in [("1 h", 3600), ("2 h", 7200)] {
            let (view, window) = stack(loop(seconds), on: false)
            _ = window
            let canvas = view.canvas, model = canvas.model
            model.fitIfNeeded()
            let format = UIGraphicsImageRendererFormat(for: canvas.traitCollection)
            format.scale = 3
            let renderer = UIGraphicsImageRenderer(size: canvas.bounds.size, format: format)
            func frame() -> Double {
                let start = CACurrentMediaTime()
                _ = renderer.image { canvas.draw(canvas.bounds) ; _ = $0 }
                return (CACurrentMediaTime() - start) * 1000
            }
            _ = frame()
            var draws = canvas.routeDrawCount
            let full = (0..<10).map { _ in frame() }.sorted()[5]
            XCTAssertEqual(canvas.routeDrawCount, draws + 10, "\(name): nothing inspected, every frame draws the route")
            // Panning: a new view each frame, the route drawn each time.
            var pan: [Double] = []
            draws = canvas.routeDrawCount
            for i in 0..<10 {
                model.restore(.init(zoom: model.zoom, centerX: model.centerX + Double(i) * 1e-7, centerY: model.centerY, fitted: true, metric: model.metric, selected: -1))
                pan.append(frame())
            }
            XCTAssertEqual(canvas.routeDrawCount, draws + 10, "\(name): each pan frame draws the route")
            // Scrubbing: a point inspected, moving along the route; the route itself kept.
            let p0 = model.points[seconds / 4]
            let down = RouteMapModel.Pointer(id: 0, x: model.screenX(p0), y: model.screenY(p0))
            XCTAssertTrue(model.down(down))
            draws = canvas.routeDrawCount
            _ = frame()
            XCTAssertEqual(canvas.routeDrawCount, draws + 1, "\(name): the first inspected frame draws the route once, into the kept image")
            draws = canvas.routeDrawCount
            var scrub: [Double] = []
            var inspected: Set<Int> = []
            for i in 1...10 {
                let p = model.points[seconds / 4 + i * 3]
                model.move([RouteMapModel.Pointer(id: 0, x: model.screenX(p), y: model.screenY(p))])
                inspected.insert(model.selected)
                scrub.append(frame())
            }
            XCTAssertGreaterThan(inspected.count, 1, "\(name): the scrub moved the inspected point")
            XCTAssertEqual(canvas.routeDrawCount, draws, "\(name): a scrub redraws only the point and its popup, never the route")
            model.up(down)
            let median: ([Double]) -> Double = { $0.sorted()[$0.count / 2] }
            print(String(format: "ROUTE-PERF %@ (%d fixes): full %.1f ms, pan %.1f ms, scrub %.1f ms (medians, 3x)", name, seconds, full, median(pan), median(scrub)))
            // A ceiling only: a 3x frame of a long ride well under half a second, even on a busy shared runner (~30 ms there).
            for (what, ms) in [("full", full), ("pan", median(pan)), ("scrub", median(scrub))] {
                XCTAssertLessThan(ms, 500, "\(name) \(what) frame")
            }
        }
    }

    // MARK: - helpers

    private func pixel(_ canvas: RouteMapCanvas, _ at: CGPoint) -> (r: Int, g: Int, b: Int) {
        let format = UIGraphicsImageRendererFormat(for: canvas.traitCollection)
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: canvas.bounds.size, format: format).image { _ in canvas.draw(canvas.bounds) }
        guard let cg = image.cgImage else { return (0, 0, 0) }
        var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        let x = Int(at.x), y = Int(at.y)
        guard x >= 0, y >= 0, x < cg.width, y < cg.height else { XCTFail("\(at) is off the map"); return (0, 0, 0) }
        let i = (y * cg.width + x) * 4
        return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
    }
}
