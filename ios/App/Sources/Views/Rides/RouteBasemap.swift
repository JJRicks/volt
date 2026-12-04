// Apple's map under a ride map's route (RouteMapView's tiles; IOS-ANDROID-DIFFERENCES.md, Maps): an MKMapView the
// rider can't move, shown only while the online map is on and agreed to, and kept on the route's own view: every draw
// of the route first sets the map to the exact area the route draws (RouteMapModel.visibleWorld, Web Mercator as
// MKMapRect is). The route's touches stay the canvas's; only Apple's logo and Legal link take their own, and the canvas
// keeps clear of them (draws around them, lets their touches through), as Android's attribution chip sits over the
// route. Its loading failures become Android's status line words.
//
// The Just back card's map (JustBackMapLayer) is the same still MKMapView under the card's route outline, set to the
// area the outline is drawn over (JustBackBasemap.visible), shown once MapKit has drawn it.
//
// The only file that uses MapKit (RouteBasemapAppTests checks): nothing here is made before the rider agrees, and
// RouteMapStack and the card drop the map from the view tree when their switch turns off.

import MapKit
import SwiftUI
import UIKit
import VoltKit

/// The route's canvas over Apple's map, when there is one.
final class RouteMapStack: UIView {
    let canvas: RouteMapCanvas
    private(set) var basemap: RouteBasemap?
    /// The map's status line (Android's mapStatus): empty while loading or loaded, else why it can't show.
    var status: ((String) -> Void)?

    init(model: RouteMapModel) {
        canvas = RouteMapCanvas(model: model)
        super.init(frame: .zero)
        addSubview(canvas)
        canvas.beforeDraw = { [weak self] in self?.syncMap() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Turns Apple's map on or off and sets its style. Off removes it (no MapKit object stays alive).
    func show(basemap on: Bool, dark: Bool) {
        if on && basemap == nil {
            let made = RouteBasemap()
            made.status = { [weak self] in self?.status?($0) }
            insertSubview(made.view, belowSubview: canvas)
            basemap = made
            setNeedsLayout()
        } else if !on, let basemap {
            basemap.view.delegate = nil
            basemap.view.removeFromSuperview()
            self.basemap = nil
            status?("")
        }
        basemap?.view.overrideUserInterfaceStyle = dark ? .dark : .light
        canvas.setBasemap(on, dark: dark)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds
        canvas.layoutIfNeeded()
        guard let basemap else { canvas.keepClear = []; return }
        basemap.view.frame = bounds
        // Apple's logo and Legal link sit inside the map's layout margins: clear of the zoom buttons' column on the
        // right (RouteMapCanvas.PopupLayout.controls) and of the rounded corners.
        basemap.view.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: RouteMapCanvas.PopupLayout.controls)
        basemap.view.layoutIfNeeded()
        syncMap()
        canvas.keepClear = basemap.attribution(in: canvas)
    }

    /// Sets Apple's map to the route's area (before every draw of the route).
    private func syncMap() {
        guard let basemap, canvas.model.width > 0 else { return }
        canvas.model.fitIfNeeded()
        basemap.show(canvas.model.visibleWorld())
    }

    #if DEBUG
    /// Tests: where Apple's map puts a place, in the canvas's points.
    func mapPoint(latitude: Double, longitude: Double) -> CGPoint? {
        guard let basemap else { return nil }
        return basemap.view.convert(CLLocationCoordinate2D(latitude: latitude, longitude: longitude), toPointTo: canvas)
    }
    #endif
}

/// One MKMapView, still and plain: no scrolling, zooming, compass, scale, points of interest or the rider's location.
/// Its accessibility stays MapKit's, so VoiceOver reaches the Legal link too.
final class RouteBasemap: NSObject, MKMapViewDelegate {
    #if DEBUG
    /// How many have been made (tests: none before the rider agrees).
    nonisolated(unsafe) static var made = 0
    #endif
    let view = MKMapView(frame: .zero)
    var status: ((String) -> Void)?
    /// Whether MapKit has drawn the map (the card fades it in only then, as Android's tiles on arrival).
    var rendered: ((Bool) -> Void)?

    override init() {
        super.init()
        #if DEBUG
        Self.made += 1
        #endif
        view.isScrollEnabled = false
        view.isZoomEnabled = false
        view.isRotateEnabled = false
        view.isPitchEnabled = false
        view.showsCompass = false
        view.showsScale = false
        view.showsUserLocation = false
        view.pointOfInterestFilter = .excludingAll
        view.selectableMapFeatures = []
        view.delegate = self
    }

    /// The route's area: fractions of the world, scaled to MapKit's world.
    func show(_ area: (x: Double, y: Double, width: Double, height: Double)) {
        let world = MKMapSize.world.width
        let rect = MKMapRect(x: area.x * world, y: area.y * world, width: area.width * world, height: area.height * world)
        guard !rectsMatch(view.visibleMapRect, rect) else { return }
        // MapKit fits a rect inside the layout margins (which only place Apple's logo and Legal link here): padding them
        // back out makes the whole view show exactly the route's area.
        let m = view.layoutMargins
        view.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: -m.top, left: -m.left, bottom: -m.bottom, right: -m.right), animated: false)
    }

    private func rectsMatch(_ a: MKMapRect, _ b: MKMapRect) -> Bool {
        let tolerance = b.size.width * 1e-9
        return abs(a.origin.x - b.origin.x) < tolerance && abs(a.origin.y - b.origin.y) < tolerance
            && abs(a.size.width - b.size.width) < tolerance && abs(a.size.height - b.size.height) < tolerance
    }

    /// Apple's logo and Legal link, in another view's points: the map's own small views at its bottom (their class
    /// names name them), else the bottom strip inside the layout margins where MapKit puts them.
    func attribution(in other: UIView) -> [CGRect] {
        var found: [CGRect] = []
        func visit(_ v: UIView, _ depth: Int) {
            for sub in v.subviews where !sub.isHidden && sub.alpha > 0 {
                let name = String(describing: type(of: sub)).lowercased()
                if ["attribution", "logo", "legal"].contains(where: { name.contains($0) }) {
                    found.append(sub.convert(sub.bounds, to: other).insetBy(dx: -4, dy: -4))
                } else if depth < 4 {
                    visit(sub, depth + 1)
                }
            }
        }
        visit(view, 0)
        if !found.isEmpty { return found }
        let margins = view.layoutMargins, bounds = view.bounds
        let strip = CGRect(x: 0, y: bounds.height - margins.bottom - 28, width: bounds.width - margins.right, height: margins.bottom + 28)
        return [view.convert(strip, to: other)]
    }

    // MARK: MKMapViewDelegate

    func mapViewWillStartLoadingMap(_ mapView: MKMapView) { status?("") }
    func mapViewDidFinishLoadingMap(_ mapView: MKMapView) { status?("") }
    func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) { if fullyRendered { rendered?(true) } }
    func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: Error) {
        status?(Self.offline(error) ? L.mapsTilesOffline : L.mapsTilesUnavailable)
    }

    /// Whether a loading failure is the phone being offline (Android's "check connection" case).
    static func offline(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSURLErrorDomain {
            return [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
                    NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDataNotAllowed,
                    NSURLErrorInternationalRoamingOff].contains(e.code)
        }
        if let underlying = e.userInfo[NSUnderlyingErrorKey] as? Error { return offline(underlying) }
        return false
    }
}

// MARK: - The Just back card's map

/// The card's map, filling its route panel: Apple's logo and Legal link inside the margins, clear of the basemap switch's
/// corner. Reports where they are (the card's route keeps clear of them, a tap there isn't the card's) and when the map
/// is drawn.
struct JustBackMapLayer: UIViewRepresentable {
    /// The area to show (JustBackBasemap.visible), as fractions of the world.
    let area: (x: Double, y: Double, width: Double, height: Double)
    let dark: Bool
    /// Whether the switch's corner is on the right (left to right) or the left.
    let switchOnRight: Bool
    let attribution: ([CGRect]) -> Void
    let rendered: () -> Void

    func makeUIView(context: Context) -> JustBackMapHost { JustBackMapHost() }

    func updateUIView(_ host: JustBackMapHost, context: Context) {
        host.area = area
        host.switchOnRight = switchOnRight
        host.basemap.view.overrideUserInterfaceStyle = dark ? .dark : .light
        host.reportAttribution = attribution
        host.basemap.rendered = { done in if done { DispatchQueue.main.async { rendered() } } }
        host.setNeedsLayout()
    }

    static func dismantleUIView(_ host: JustBackMapHost, coordinator: ()) {
        host.basemap.view.delegate = nil
        host.basemap.rendered = nil
    }
}

final class JustBackMapHost: UIView {
    let basemap = RouteBasemap()
    var area: (x: Double, y: Double, width: Double, height: Double) = (0, 0, 0, 0)
    var switchOnRight = true
    var reportAttribution: (([CGRect]) -> Void)?
    private var reported: [CGRect] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(basemap.view)
        clipsToBounds = true
        layer.cornerRadius = 20
        layer.cornerCurve = .circular
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    #if DEBUG
    /// Tests: where Apple's map puts a place, in the panel's points.
    func mapPoint(latitude: Double, longitude: Double) -> CGPoint {
        basemap.view.convert(CLLocationCoordinate2D(latitude: latitude, longitude: longitude), toPointTo: self)
    }
    var attributionFound: [CGRect] { reported }
    #endif

    override func layoutSubviews() {
        super.layoutSubviews()
        basemap.view.frame = bounds
        // The switch's 48 pt target takes one bottom corner; Apple's logo and Legal link keep to the other.
        let side: CGFloat = 48 + 6
        basemap.view.layoutMargins = UIEdgeInsets(top: 6, left: switchOnRight ? 8 : side, bottom: 6, right: switchOnRight ? side : 8)
        basemap.view.layoutIfNeeded()
        if area.width > 0 { basemap.show(area) }
        let found = basemap.attribution(in: self)
        if found != reported {
            reported = found
            let report = reportAttribution
            DispatchQueue.main.async { report?(found) }
        }
    }
}

