// The Just back card's map (JustBackRoute, JustBackRouteLayout, JustBackMapHost; Android's JustBackBasemapTest and
// JustBackValidation for the card's map): its own iPhone switch behind the one consent, nothing of MapKit's before it;
// the switch only with a route that has a map area; the route fitted clear of the switch; the map under the outline at
// the area it's drawn over; Apple's logo and Legal link clear of the switch; Map settings' row and summary. Synthetic
// routes only (Hagley Park, Christchurch).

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
            let found = host.attributionFound
            XCTAssertFalse(found.isEmpty, "found at \(width)")
            for rect in found {
                XCTAssertFalse(rect.intersects(layout.corner), "clear of the switch at \(width): \(rect)")
                XCTAssertTrue(CGRect(origin: .zero, size: size).intersects(rect))
            }
            print("CARD-MAP attribution at \(width): \(found)")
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
        let before = RouteBasemap.made
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 361, height: 150))
        func show() {
            let panel = JustBackRoute(route: r.outline, area: r.area, panel: .gray, dark: false, defaults: d)
            window.rootViewController = UIHostingController(rootView: panel.frame(width: 361, height: 150))
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        show()
        XCTAssertEqual(RouteBasemap.made, before, "the iPhone's switch on, but no Apple consent: no MKMapView")
        _ = store.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        show()
        XCTAssertGreaterThan(RouteBasemap.made, before, "agreed: the card's map")
        let agreed = RouteBasemap.made
        _ = store.set(.boolean(false), "app_settings", AppleMaps.cardKey)
        show()
        XCTAssertEqual(RouteBasemap.made, agreed, "switched off: none made")
    }
}
