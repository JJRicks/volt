// The Just back card's map (JustBackRoute, JustBackRouteLayout, JustBackMapHost; Android's JustBackBasemapTest and
// JustBackValidation for the card's map): its own iPhone switch behind the one consent, nothing of MapKit's before it;
// the switch only with a route that has a map area; the route fitted clear of the switch; the map under the outline at
// the area it's drawn over; Apple's logo and Legal link clear of the switch; Map settings' row and summary. Synthetic
// routes only (Hagley Park, Christchurch; a loop over open sea on the 180th meridian).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class JustBackMapAppTests: XCTestCase {
    private static let lat = -43.5310, lon = 172.6205
    private var suites: [String] = []

    override func tearDown() {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        super.tearDown()
    }

    private func defaults() -> UserDefaults {
        let name = "volt-card-map-test-" + UUID().uuidString
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    /// A loop's journal, its outline and area as Home reads them (RouteThumb), and its fixes.
    private func loop(_ fixes: Int = 600, east: Double = 600, north: Double = 330) -> (outline: [Float], area: [Double], lats: [Double], lons: [Double]) {
        let metresPerLat = 111_195.0, metresPerLon = 111_195.0 * cos(Self.lat * Double.pi / 180)
        var csv = "", lats: [Double] = [], lons: [Double] = []
        for t in 0..<fixes {
            let angle = 1.75 * Double.pi * Double(t) / Double(fixes)
            let la = Self.lat + north * sin(angle) / metresPerLat, lo = Self.lon + east * cos(angle) / metresPerLon
            csv += "GPS,\(t),\(t),\(la),\(lo),4.0\n"
            lats.append(la); lons.append(lo)
        }
        var area: [Double]?
        let outline = RouteThumb.outline(csv, area: &area)
        return (outline, area!, lats, lons)
    }

    // MARK: - the switch and the fit

    func testTheSwitchNeedsARouteWithAnAreaAndRoom() {
        let r = loop()
        let size = CGSize(width: 361, height: 150)
        XCTAssertTrue(JustBackRouteLayout(route: r.outline, area: r.area, size: size, switchOnRight: true).switchShown)
        XCTAssertFalse(JustBackRouteLayout(route: r.outline, area: nil, size: size, switchOnRight: true).switchShown, "no area: no map to switch")
        XCTAssertFalse(JustBackRouteLayout(route: nil, area: r.area, size: size, switchOnRight: true).switchShown, "no route")
        XCTAssertFalse(JustBackRouteLayout(route: r.outline, area: r.area, size: CGSize(width: 361, height: 40), switchOnRight: true).switchShown,
                       "a panel too short to draw")
        let left = JustBackRouteLayout(route: r.outline, area: r.area, size: size, switchOnRight: false)
        XCTAssertEqual(left.corner.minX, 0, "right to left: the switch takes the bottom left")
    }

    func testTheRouteIsFittedClearOfTheSwitch() {
        // A route reaching into the panel's bottom right: a long, shallow diagonal from the top left, as wide as the panel.
        var csv = ""
        for t in 0..<200 {
            let la = Self.lat - Double(t) * 0.00002, lo = Self.lon + Double(t) * 0.0001
            csv += "GPS,\(t),\(t),\(la),\(lo),4.0\n"
        }
        var area: [Double]?
        let outline = RouteThumb.outline(csv, area: &area)
        let size = CGSize(width: 361, height: 150)
        let plain = JustBackRouteLayout(route: outline, area: nil, size: size, switchOnRight: true)
        let corner = [Float(size.width - 48), Float(size.height - 48), Float(size.width), Float(size.height)]
        XCTAssertTrue(JustBackBasemap.touches(outline, plain.ox, plain.oy, plain.scale, corner, 7), "the usual fit reaches under the switch")
        let clear = JustBackRouteLayout(route: outline, area: area, size: size, switchOnRight: true)
        XCTAssertFalse(JustBackBasemap.touches(outline, clear.ox, clear.oy, clear.scale, corner, 7), "fitted again beside it")
        XCTAssertLessThan(clear.scale, plain.scale)
    }

    // MARK: - the map under the outline

    private func host(_ r: (outline: [Float], area: [Double], lats: [Double], lons: [Double]), size: CGSize) -> (JustBackMapHost, JustBackRouteLayout, UIWindow) {
        let layout = JustBackRouteLayout(route: r.outline, area: r.area, size: size, switchOnRight: true)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let host = JustBackMapHost(frame: window.bounds)
        host.area = layout.visible!
        window.addSubview(host)
        window.isHidden = false
        host.layoutIfNeeded()
        return (host, layout, window)
    }

    func testTheMapLiesUnderTheOutline() {
        // Android's own measure: the outline's projection and the map's agree to well under 1% of the route's size.
        for (east, north) in [(600.0, 330.0), (2400.0, 300.0), (150.0, 900.0)] {
            let r = loop(east: east, north: north)
            let size = CGSize(width: 361, height: 150)
            let (host, layout, window) = self.host(r, size: size)
            _ = window
            let drawn = max(CGFloat(r.outline[0] * layout.scale), CGFloat(r.outline[1] * layout.scale))
            let count = (r.outline.count - 2) / 2
            var worst: CGFloat = 0
            for i in [0, count / 3, 2 * count / 3, count - 1] {
                let index = count <= 1 ? 0 : Int(Int64(i) * Int64(r.lats.count - 1) / Int64(count - 1))
                let onMap = host.mapPoint(latitude: r.lats[index], longitude: r.lons[index])
                let onOutline = layout.point(r.outline, i)
                worst = max(worst, hypot(onMap.x - onOutline.x, onMap.y - onOutline.y))
            }
            XCTAssertLessThan(worst, max(1, drawn * 0.01), "\(east)×\(north) m: \(worst) pt off on a \(drawn) pt route")
            print("CARD-MAP \(east)x\(north) m: worst \(worst) pt on a \(drawn) pt route")
        }
    }

    /// A ride across the 180th meridian (synthetic, over open sea) lies over its own part of the map, not a world away.
    func testARideAcrossTheMeridianLiesUnderItsOutline() {
        var csv = "", lats: [Double] = [], lons: [Double] = []
        for t in 0..<400 {
            let angle = 1.75 * Double.pi * Double(t) / 400
            let la = -20.0 + 0.003 * sin(angle)
            var lo = 180.0 + 0.006 * cos(angle)
            if lo > 180 { lo -= 360 }
            csv += "GPS,\(t),\(t),\(la),\(lo),4.0\n"
            lats.append(la); lons.append(lo)
        }
        var area: [Double]?
        let outline = RouteThumb.outline(csv, area: &area)
        let size = CGSize(width: 361, height: 150)
        let (host, layout, window) = self.host((outline, area!, lats, lons), size: size)
        _ = window
        let drawn = max(CGFloat(outline[0] * layout.scale), CGFloat(outline[1] * layout.scale))
        let count = (outline.count - 2) / 2
        var worst: CGFloat = 0
        for i in [0, count / 4, count / 2, 3 * count / 4, count - 1] {
            let index = Int(Int64(i) * Int64(lats.count - 1) / Int64(count - 1))
            let onMap = host.mapPoint(latitude: lats[index], longitude: lons[index])
            let onOutline = layout.point(outline, i)
            worst = max(worst, hypot(onMap.x - onOutline.x, onMap.y - onOutline.y))
        }
        print("CARD-MAP across the meridian: worst \(worst) pt on a \(drawn) pt route, area \(area!)")
        XCTAssertLessThan(worst, max(1, drawn * 0.01))
    }

    func testAMapTooCloseForAnythingReadableIsNotShown() {
        let r = loop(40, east: 2, north: 1)
        let layout = JustBackRouteLayout(route: r.outline, area: r.area, size: CGSize(width: 361, height: 150), switchOnRight: true)
        XCTAssertNil(layout.visible, "a route a couple of metres across draws no map (tileZoom -1)")
    }

    func testLogoAndLegalStayClearOfTheSwitch() {
        let r = loop()
        for width in [343.0, 361.0, 408.0] as [CGFloat] {
            let size = CGSize(width: width, height: 150)
            let (host, layout, window) = self.host(r, size: size)
            _ = window
            host.markDrawn()
            let found = host.attributionFound
            XCTAssertFalse(found.isEmpty, "found at \(width)")
            for rect in found {
                XCTAssertFalse(rect.intersects(layout.corner), "clear of the switch at \(width): \(rect)")
                XCTAssertTrue(CGRect(origin: .zero, size: size).intersects(rect))
            }
            print("CARD-MAP attribution at \(width): \(found)")
        }
    }

    // MARK: - touches and VoiceOver

    /// Runs the main loop until `done` holds, or `seconds` pass: a slow shared runner gets the time, a fast one doesn't wait.
    /// Returns whether it held.
    @discardableResult
    private func settle(_ seconds: TimeInterval = 5, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return true
    }

    private func within(_ view: UIView?, _ ancestor: UIView) -> Bool {
        var v = view
        while let current = v { if current === ancestor { return true }; v = current.superview }
        return false
    }

    /// Until MapKit has drawn the map (offline, say) the card shows none of it: no credit kept clear, no touches, nothing
    /// for VoiceOver. Once drawn, only the logo and Legal link take touches and VoiceOver reaches the Legal link.
    func testTheMapsCreditCountsOnlyOnceDrawn() throws {
        let r = loop()
        let size = CGSize(width: 361, height: 150)
        let (host, layout, window) = self.host(r, size: size)
        _ = window
        let places = host.attributionPlaces
        XCTAssertFalse(places.isEmpty)
        XCTAssertEqual(host.attributionFound, [], "not drawn: nothing reported, so the card takes taps in that corner")
        let link = try XCTUnwrap(host.basemap.creditViews().first { String(describing: type(of: $0)).lowercased().contains("attribution") })
        let legal = host.convert(CGPoint(x: link.bounds.midX, y: link.bounds.midY), from: link)
        XCTAssertNil(host.hitTest(legal, with: nil), "not drawn: the corner is the card's")
        XCTAssertEqual(host.accessibilityElements?.count ?? 0, 0, "not drawn: nothing for VoiceOver")

        host.markDrawn()
        XCTAssertEqual(host.attributionFound, places)
        XCTAssertTrue(within(host.hitTest(legal, with: nil), host.basemap.view), "drawn: the Legal link takes its tap")
        let onRoute = layout.point(r.outline, 5)
        XCTAssertNil(host.hitTest(onRoute, with: nil), "the drawn map under the route: the card's")
        // MapKit's own Legal link view (MKAttributionLabel): MapKit's accessibility makes it VoiceOver's Legal link, as
        // on the ride maps; the map itself (roads, place names) stays out of the card.
        let elements = (host.accessibilityElements ?? []).compactMap { $0 as? UIView }
        let names = elements.map { String(describing: type(of: $0)) }
        XCTAssertTrue(names.contains { $0.lowercased().contains("attribution") }, "VoiceOver reaches the Legal link: \(names)")
        XCTAssertFalse(elements.contains { $0 === host.basemap.view }, "not the map itself")
    }

    /// A tap on the card's drawn map reaches the card (which opens the ride), not MapKit: the window's hit test, as
    /// UIKit delivers a touch, on the panel as Home shows it. The map fades in once drawn (JustBackRoute.fade), and UIKit
    /// skips a view that is still nearly transparent, so the checks wait (up to 5 s) for the Legal link to take its own
    /// tap, rather than a fixed time that a slow shared runner overran; the map's points are checked after that, while it
    /// is fully shown, so they can't pass merely because the map was still faded out.
    func testATapOnTheDrawnMapReachesTheCard() throws {
        let r = loop()
        let d = defaults()
        let store = UserDefaultsPrefStorage(d)
        _ = store.set(.boolean(true), "app_settings", AppleMaps.cardKey)
        _ = store.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        let size = CGSize(width: 361, height: 150)
        // A window on the app's scene, so SwiftUI runs the map's fade-in as on Home.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: size.width, height: size.height + 200))
        defer { window.isHidden = true }
        let panel = JustBackRoute(route: r.outline, area: r.area, panel: .gray, dark: false, defaults: d)
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onTapGesture { }
        window.rootViewController = UIHostingController(rootView: panel)
        window.isHidden = false
        window.layoutIfNeeded()
        func find(_ v: UIView) -> JustBackMapHost? {
            if let h = v as? JustBackMapHost { return h }
            for sub in v.subviews { if let h = find(sub) { return h } }
            return nil
        }
        var found: JustBackMapHost?
        settle { found = find(window); return found != nil }
        let host = try XCTUnwrap(found, "the card's map is in the panel")
        host.markDrawn()
        // The Legal link, from MapKit's own view wherever it lays it out, once it takes its tap: the map faded in and
        // its credit reported.
        func legalPoint() -> CGPoint? {
            guard let link = host.basemap.creditViews().first(where: { String(describing: type(of: $0)).lowercased().contains("attribution") }),
                  link.window != nil else { return nil }
            return link.convert(CGPoint(x: link.bounds.midX, y: link.bounds.midY), to: window)
        }
        var onLegal: CGPoint?
        let settled = settle {
            onLegal = legalPoint()
            return onLegal.map { within(window.hitTest($0, with: nil), host.basemap.view) } ?? false
        }
        XCTAssertNotNil(onLegal, "the Legal link is MapKit's own view")
        XCTAssertTrue(settled, "the Legal link's own tap (at \(String(describing: onLegal)): \(String(describing: onLegal.map { window.hitTest($0, with: nil) })))")
        XCTAssertFalse(host.attributionFound.isEmpty, "drawn: its credit reported")
        let layout = JustBackRouteLayout(route: r.outline, area: r.area, size: size, switchOnRight: true)
        for i in [3, 20, 40] {
            let point = host.convert(layout.point(r.outline, i), to: window)
            let hit = window.hitTest(point, with: nil)
            XCTAssertNotNil(hit)
            XCTAssertFalse(within(hit, host), "fix \(i) at \(point): the card's touch, not MapKit's (\(String(describing: hit)))")
        }
    }

    // MARK: - the switch's settings

    func testTheCardsSwitchAsksFirstAndShowsInMapSettings() {
        let d = defaults()
        let store = UserDefaultsPrefStorage(d)
        _ = store.set(.boolean(true), "app_settings", "just_back_basemap")
        let maps = MapSettingsModel(d)
        XCTAssertFalse(maps.cardOn, "Android's switch is Android's")
        XCTAssertTrue(maps.setCard(true), "asks first")
        XCTAssertFalse(maps.cardOn)
        maps.approveCard()
        XCTAssertTrue(maps.cardOn)
        XCTAssertFalse(maps.rideMapsOn)
        XCTAssertEqual(maps.summary, "Apple Maps · " + L.mapsLastRide)
        XCTAssertTrue(maps.darkMapShown, "Dark map shows with the card's map on")
        XCTAssertFalse(maps.setRideMaps(true), "one consent: the ride maps turn on at once")
        XCTAssertEqual(maps.summary, "Apple Maps")
        _ = maps.setRideMaps(false)
        XCTAssertFalse(maps.setCard(false))
        XCTAssertFalse(maps.darkMapShown)
        XCTAssertEqual(maps.summary, L.off)
        XCTAssertNil(store.value("app_settings", "map_basemap_enabled", as: .boolean))
        XCTAssertEqual(store.value("app_settings", "just_back_basemap", as: .boolean), .boolean(true), "Android's key as it came")
    }

    // MARK: - no MapKit before the consent

    func testNoMapKitOnTheCardBeforeTheRiderAgrees() {
        let r = loop()
        let d = defaults()
        let store = UserDefaultsPrefStorage(d)
        _ = store.set(.boolean(true), "app_settings", AppleMaps.cardKey)
        _ = store.set(.boolean(true), "app_settings", "just_back_basemap")
        _ = store.set(.boolean(true), "app_settings", "map_basemap_explained")
        // A twin under the panel, the same route with the switch on and the consent given, lays out in the same pass and
        // so makes its map then: "no map" is checked once the twin's has come (up to 5 s, a slow shared runner), the panel
        // laid out, rather than after a fixed time a slow runner could overrun.
        let agreedDefaults = defaults()
        let agreedStore = UserDefaultsPrefStorage(agreedDefaults)
        _ = agreedStore.set(.boolean(true), "app_settings", AppleMaps.cardKey)
        _ = agreedStore.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 361, height: 300))
        defer { window.isHidden = true }
        // Each map is counted for its own panel, by where it sits (the checked panel on top, the twin under it), so the
        // twin's map can't stand in for the panel's (#904 r1); the maps made in all must match the ones found.
        func hosts(_ v: UIView) -> [JustBackMapHost] {
            if let h = v as? JustBackMapHost { return [h] }
            return v.subviews.flatMap(hosts)
        }
        func found() -> (panel: Int, twin: Int) {
            let mids = hosts(window).map { $0.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: window).y }
            return (mids.filter { $0 < 150 }.count, mids.filter { $0 >= 150 }.count)
        }
        /// The maps found in each panel once laid out (the twin's has come); nil if it never did.
        func maps(expectingMap: Bool) -> (panel: Int, twin: Int, made: Int)? {
            let before = RouteBasemap.made
            let panel = JustBackRoute(route: r.outline, area: r.area, panel: .gray, dark: false, defaults: d)
            let twin = JustBackRoute(route: r.outline, area: r.area, panel: .gray, dark: false, defaults: agreedDefaults)
            window.rootViewController = UIHostingController(rootView: VStack(spacing: 0) {
                panel.frame(width: 361, height: 150)
                twin.frame(width: 361, height: 150)
            })
            window.isHidden = false
            window.layoutIfNeeded()
            guard settle(5, { let f = found(); return f.twin >= 1 && (!expectingMap || f.panel >= 1) }) else { return nil }
            let f = found()
            return (f.panel, f.twin, RouteBasemap.made - before)
        }
        let unasked = maps(expectingMap: false)
        XCTAssertEqual(unasked?.panel, 0, "the iPhone's switch on, but no Apple consent: no MKMapView")
        XCTAssertEqual(unasked?.twin, 1)
        XCTAssertEqual(unasked?.made, 1, "the twin's only")
        _ = store.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        let agreed = maps(expectingMap: true)
        XCTAssertEqual(agreed?.panel, 1, "agreed: the card's map")
        XCTAssertEqual(agreed?.twin, 1)
        XCTAssertEqual(agreed?.made, 2)
        _ = store.set(.boolean(false), "app_settings", AppleMaps.cardKey)
        let off = maps(expectingMap: false)
        XCTAssertEqual(off?.panel, 0, "switched off: none made")
        XCTAssertEqual(off?.twin, 1)
        XCTAssertEqual(off?.made, 1, "the twin's only")
    }
}
