// RouteMapView.java without its drawing: the ride map's view (Web Mercator zoom and centre, the fit), its colours by
// metric, what is drawn and what is dashed as missing, the hit test along the drawn line, and the touch handling (scrub
// along the route, pan, pinch, tap). The app's RouteMapCanvas draws from it and forwards its touches to it, so the
// rules here are the ones RouteGestureValidation checks on Android (RouteMapGestureTests replays its checks).
//
// Sizes are points, as Android's are dp (ui.dp(n) is n here); touch positions are the view's own. Nothing here touches
// the network: the route draws without any map.

import Foundation

public final class RouteMapModel {
    /// One finger or pen on the map: its id (Android's pointer id) and position in the view.
    public struct Pointer: Equatable, Sendable {
        public let id: Int
        public let x: Double, y: Double
        public init(id: Int, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }
    }

    /// The view kept across opening and closing the full-screen map (RouteMapView.ViewState).
    public struct ViewState: Equatable, Sendable {
        public let zoom, centerX, centerY: Double
        public let fitted: Bool
        public let metric: String
        public let selected: Int
        public init(zoom: Double, centerX: Double, centerY: Double, fitted: Bool, metric: String, selected: Int) {
            self.zoom = zoom; self.centerX = centerX; self.centerY = centerY; self.fitted = fitted; self.metric = metric; self.selected = selected
        }
    }

    /// The route colourings, as the Route color selector orders them (RidesScreen.ROUTE_METRICS).
    public static let metrics = ["power", "speed", "grade", "accel", "elevation"]
    /// Web Mercator's latitude limit.
    static let maxLatitude = 85.05112878
    /// A drawn tile's size at zoom 0 (ui.dp(256)).
    public static let tile = 256.0
    /// The touch slop (ViewConfiguration's scaled touch slop: 8 dp).
    public static let defaultTouchSlop = 8.0

    public let points: [PhoneTrack.Point]
    /// Computed once per ride so inline, expanded, panned and zoomed views share colours.
    public let speedScale: RouteSpeedScale
    public let powerTopW: Double
    public private(set) var elevationLow = Double.infinity, elevationHigh = -Double.infinity

    public private(set) var selected = -1
    public private(set) var zoom = 15.0
    public private(set) var centerX = 0.0, centerY = 0.0
    public private(set) var fitted = false
    public private(set) var width = 0.0, height = 0.0
    /// The colouring: one of `metrics`.
    public var metric = "power" { didSet { changed?() } }
    public var touchSlop = RouteMapModel.defaultTouchSlop
    /// True while a touch that started on the map is held: the page must not scroll (requestDisallowInterceptTouchEvent).
    public private(set) var claimsTouch = false
    public private(set) var closed = false

    /// Told the inspected point, nil when there is none (RidesScreen.pointReadout).
    public var selection: ((PhoneTrack.Point?) -> Void)?
    /// Told whenever the map needs drawing again (invalidate).
    public var changed: (() -> Void)?

    var activePointer = -1
    var lastX = 0.0, lastY = 0.0, downX = 0.0, downY = 0.0
    var focusX = 0.0, focusY = 0.0, span = 0.0, lastFocusX = 0.0, lastFocusY = 0.0, lastSpan = 0.0
    var dragged = false, multiplePointers = false, scrubbingRoute = false
    var scrubPosition = Double.nan
    private var preserveViewportOnFirstSize = false

    public init(points: [PhoneTrack.Point]) {
        self.points = points
        for p in points { if let a = p.relativeAltitudeM { elevationLow = Swift.min(elevationLow, a); elevationHigh = Swift.max(elevationHigh, a) } }
        speedScale = RouteSpeedScale.of(points)
        powerTopW = RouteSpeedScale.powerTopWatts(points)
    }

    // MARK: view state

    /// Selection exists only while the rider is inspecting the route.
    public func clearSelection() {
        if selected < 0 { return }
        selected = -1
        selection?(nil)
        changed?()
    }

    public func viewState() -> ViewState { ViewState(zoom: zoom, centerX: centerX, centerY: centerY, fitted: fitted, metric: metric, selected: selected) }

    /// Takes a view back (viewState, of this route): kept through the first layout when the map has no size yet.
    public func restore(_ state: ViewState?) {
        guard let state else { return }
        zoom = state.zoom; centerX = state.centerX; centerY = state.centerY; fitted = state.fitted
        metric = state.metric
        selected = state.selected < points.count ? state.selected : -1
        preserveViewportOnFirstSize = width == 0 || height == 0
        selection?(selected >= 0 && selected < points.count ? points[selected] : nil)
        changed?()
    }

    public func zoomBy(_ delta: Int) {
        zoom = Swift.max(2, Swift.min(19, zoom + Double(delta)))
        changed?()
    }

    public func fitRoute() {
        fitted = false
        changed?()
    }

    public func close() {
        endGesture()
        closed = true
    }

    /// onSizeChanged: a new size fits the route again, unless a restored view is waiting for its first size.
    public func setSize(width: Double, height: Double) {
        if width == self.width && height == self.height { return }
        self.width = width; self.height = height
        if !preserveViewportOnFirstSize { fitted = false }
        preserveViewportOnFirstSize = false
    }

    // MARK: projection

    public static func x(_ longitude: Double) -> Double { (longitude + 180) / 360 }

    public static func y(_ latitude: Double) -> Double {
        let lat = (Swift.max(-maxLatitude, Swift.min(maxLatitude, latitude))) * Double.pi / 180
        return (1 - log(tan(lat) + 1 / cos(lat)) / Double.pi) / 2
    }

    func dx(_ px: Double) -> Double {
        var d = px - centerX
        if d > 0.5 { d -= 1 }
        if d < -0.5 { d += 1 }
        return d
    }

    public func screenX(_ p: PhoneTrack.Point) -> Double { width / 2 + dx(Self.x(p.longitude)) * world() }
    public func screenY(_ p: PhoneTrack.Point) -> Double { height / 2 + (Self.y(p.latitude) - centerY) * world() }
    public func world() -> Double { Self.tile * pow(2, zoom) }

    /// The view's area of the world, as fractions of its width and height (Web Mercator, 0 at the top left): what a
    /// basemap under the route must show (the iPhone's Apple map, MKMapRect at MKMapSize.world's scale). x may run
    /// below 0 or past 1 near the 180th meridian, as the route's own x does.
    public func visibleWorld() -> (x: Double, y: Double, width: Double, height: Double) {
        let w = world()
        return (centerX - width / 2 / w, centerY - height / 2 / w, width / w, height / w)
    }

    /// Fits the route when the view has no fit yet (the first draw, a new size, Fit).
    public func fitIfNeeded() { if !fitted { fit() } }

    func fit() {
        fitted = true
        guard let first = points.first else { return }
        let anchor = Self.x(first.longitude)
        var minx = anchor, maxx = anchor, miny = Self.y(first.latitude), maxy = miny
        for p in points {
            var px = Self.x(p.longitude)
            if px - anchor > 0.5 { px -= 1 }
            if px - anchor < -0.5 { px += 1 }
            minx = Swift.min(minx, px); maxx = Swift.max(maxx, px)
            let py = Self.y(p.latitude)
            miny = Swift.min(miny, py); maxy = Swift.max(maxy, py)
        }
        centerX = (minx + maxx) / 2
        centerX -= centerX.rounded(.down)
        centerY = (miny + maxy) / 2
        let across: Double = Swift.max(70, width - 70) / Swift.max(0.0000001, maxx - minx)
        let down: Double = Swift.max(70, height - 70) / Swift.max(0.0000001, maxy - miny)
        let scale = Swift.min(across, down)
        let exact: Double = (log(scale / Self.tile) / log(2)).rounded(.down)
        zoom = Swift.max(2, Swift.min(18, Double(RideJava.intCast(exact))))
    }

    // MARK: what is drawn

    /// Whether the line from point i-1 to point i is drawn: never across a GPS gap or between segments.
    public func drawn(_ i: Int) -> Bool {
        guard i >= 1 && i < points.count else { return false }
        let a = points[i - 1], b = points[i]
        return !(b.gapBefore || b.segment != a.segment)
    }

    /// Whether point i lacks the colouring's value: its stretch joins the dashed grey path.
    public func missing(_ i: Int) -> Bool {
        let b = points[i]
        switch metric {
        case "speed": return speedScale.kmh(i) == nil
        case "grade": return b.gradePercent == nil
        case "accel": return b.gpsAccelerationMps2 == nil
        case "elevation": return b.relativeAltitudeM == nil
        default: return b.powerW == nil
        }
    }

    /// The colour (opaque RGB) of the stretch ending at point index: blue → yellow for power, speed and elevation,
    /// blue → neutral → orange for grade and acceleration, grey without a value.
    public func color(_ index: Int) -> UInt32 {
        if metric == "speed" { return speedScale.color(index: index) & 0xffffff }
        let p = points[index]
        let value: Double? = metric == "grade" ? p.gradePercent : metric == "accel" ? p.gpsAccelerationMps2
            : metric == "elevation" ? p.relativeAltitudeM : p.powerW
        guard let value else { return 0x808080 }
        let low = RouteSpeedScale.LOW & 0xffffff, high = RouteSpeedScale.HIGH & 0xffffff
        if metric == "power" { return Self.blend(low, high, RideJava.min(1, abs(value) / powerTopW)) }
        if metric == "elevation" {
            let f: Double = elevationHigh > elevationLow ? (value - elevationLow) / (elevationHigh - elevationLow) : 0.5
            return Self.blend(low, high, f)
        }
        let bound: Double = metric == "grade" ? 12 : 2
        let far: UInt32 = value < 0 ? 0x0072B2 : 0xD55E00
        return Self.blend(0xE2E2E2, far, RideJava.min(1, abs(value) / bound))
    }

    /// RouteMapView.blend: each channel moved `fraction` of the way, truncated (not clipped).
    static func blend(_ a: UInt32, _ b: UInt32, _ fraction: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
            return UInt32(truncatingIfNeeded: RideJava.intCast(x + (y - x) * fraction)) & 255
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    /// The scale chip's metres for its 80 pt bar at the map's centre latitude.
    public func scaleMeters() -> Double {
        let latitude: Double = atan(sinh(Double.pi * (1 - 2 * centerY)))
        return cos(latitude) * 40075016.686 / world() * 80
    }

    // MARK: touches (RouteMapView.onTouchEvent)

    /// The first finger down. False when the map takes no touches (closed, or no route).
    @discardableResult
    public func down(_ p: Pointer) -> Bool {
        guard !closed, !points.isEmpty else { return false }
        fitIfNeeded()
        activePointer = p.id
        lastX = p.x; downX = p.x; lastY = p.y; downY = p.y
        dragged = false; multiplePointers = false
        lastSpan = 0
        let hit = nearestRoute(downX, downY, 18, .nan)
        scrubbingRoute = hit != nil
        scrubPosition = .nan
        if scrubbingRoute { selectRouteHit(hit) }
        claimsTouch = true
        return true
    }

    /// Another finger down: `pointers` are every finger now on the map, the new one included.
    public func pointerDown(_ pointers: [Pointer]) {
        guard !closed, !points.isEmpty else { return }
        fitIfNeeded()
        multiplePointers = true
        // A deliberate second finger takes over for zoom/pan until every finger lifts.
        scrubbingRoute = false
        rebase(pointers, excluded: -1)
    }

    /// A finger up while others stay: `pointers` still holds it, at `index`.
    public func pointerUp(_ pointers: [Pointer], index: Int) {
        guard !closed, !points.isEmpty else { return }
        fitIfNeeded()
        multiplePointers = true
        rebase(pointers, excluded: index)
    }

    /// Fingers moved: every finger on the map.
    public func move(_ pointers: [Pointer]) {
        guard !closed, !points.isEmpty, !pointers.isEmpty else { return }
        fitIfNeeded()
        if pointers.count > 1 {
            multiplePointers = true
            measureFocus(pointers, excluded: -1)
            let oldWorld = world()
            let anchorX: Double = centerX + (lastFocusX - width / 2) / oldWorld
            let anchorY: Double = centerY + (lastFocusY - height / 2) / oldWorld
            // Avoid unstable scale factors when fingers meet; panning still works.
            if lastSpan >= 8 && span >= 8 {
                let step: Double = log(span / lastSpan) / log(2)
                zoom = Swift.max(2, Swift.min(19, zoom + step))
            }
            let newWorld = world()
            centerX = anchorX - (focusX - width / 2) / newWorld
            centerY = anchorY - (focusY - height / 2) / newWorld
            lastFocusX = focusX; lastFocusY = focusY; lastSpan = span
            dragged = true
        } else {
            guard let p = pointers.first(where: { $0.id == activePointer }) else { rebase(pointers, excluded: -1); return }
            if scrubbingRoute {
                dragged = dragged || hypot(p.x - downX, p.y - downY) > touchSlop
                selectRouteHit(nearestRoute(p.x, p.y, .infinity, scrubPosition))
                lastX = p.x; lastY = p.y
                return
            }
            if !dragged && !multiplePointers && hypot(p.x - downX, p.y - downY) <= touchSlop { return }
            centerX -= (p.x - lastX) / world(); centerY -= (p.y - lastY) / world()
            lastX = p.x; lastY = p.y; dragged = true
        }
        centerX -= centerX.rounded(.down)
        centerY = Swift.max(0, Swift.min(1, centerY))
        changed?()
    }

    /// The last finger up.
    public func up(_ p: Pointer) {
        guard !closed, !points.isEmpty else { return }
        fitIfNeeded()
        if scrubbingRoute { selectRouteHit(nearestRoute(p.x, p.y, .infinity, scrubPosition)) }
        if !multiplePointers && !dragged && hypot(p.x - downX, p.y - downY) <= touchSlop {
            if !scrubbingRoute {
                selected = hitRoute(p.x, p.y)
                selection?(selected >= 0 ? points[selected] : nil)
            }
            changed?()
        }
        endGesture()
    }

    /// The touch was taken away (the system, the page).
    public func cancel() { endGesture() }

    /// Hits the drawn line, not an arbitrarily distant GPS fix; gaps never form selectable bridges.
    func hitRoute(_ x: Double, _ y: Double) -> Int { nearestRoute(x, y, 18, .nan)?.index ?? -1 }

    private func selectRouteHit(_ hit: RouteHit?) {
        guard let hit else { return }
        scrubPosition = hit.position
        if selected == hit.index { return }
        selected = hit.index
        selection?(points[selected])
        changed?()
    }

    struct RouteHit {
        let index: Int
        let position, distance: Double
        let segment: Int
    }

    /// Once captured, inspection follows the nearest drawn segment even outside its hit target.
    func nearestRoute(_ tapX: Double, _ tapY: Double, _ limit: Double, _ previousPosition: Double) -> RouteHit? {
        var hit: RouteHit?
        var previousFirst: RouteHit?, previousSecond: RouteHit?
        if points.count > 1 {
            for i in 1..<points.count where drawn(i) {
                let a = points[i - 1], b = points[i]
                let ax = screenX(a), ay = screenY(a), bx = screenX(b), by = screenY(b)
                let vx = bx - ax, vy = by - ay
                let lengthSquared: Double = vx * vx + vy * vy
                let along: Double = ((tapX - ax) * vx + (tapY - ay) * vy) / lengthSquared
                let fraction: Double = lengthSquared == 0 ? 0 : Swift.max(0, Swift.min(1, along))
                let distance = hypot(tapX - ax - fraction * vx, tapY - ay - fraction * vy)
                let position = Double(i - 1) + fraction
                let nearer = distance <= limit && betterHit(distance, position, hit, previousPosition)
                let previousSegment = Double(i - 1) <= previousPosition && previousPosition <= Double(i)
                if nearer || previousSegment {
                    let candidate = RouteHit(index: fraction <= 0.5 ? i - 1 : i, position: position, distance: distance, segment: i - 1)
                    if nearer { hit = candidate }
                    if previousSegment {
                        if previousFirst == nil { previousFirst = candidate } else { previousSecond = candidate }
                    }
                }
            }
        }
        // Start/end markers are visible even on a single-fix route or beside a GPS gap.
        for i in [0, points.count - 1] where i >= 0 && i < points.count {
            let distance = hypot(screenX(points[i]) - tapX, screenY(points[i]) - tapY)
            if distance <= limit && betterHit(distance, Double(i), hit, previousPosition) {
                hit = RouteHit(index: i, position: Double(i), distance: distance, segment: -1)
            }
        }
        guard let found = hit, let first = previousFirst, found.segment >= 0 else { return hit }
        let previousLast = previousSecond?.segment ?? first.segment
        // Moving along the same part of the route stays exact, without a sticky trailing reading.
        if found.segment >= first.segment - 1 && found.segment <= previousLast + 1 { return found }
        // At a crossing, allow a little finger wobble before changing to another pass. The band stays anchored to the
        // globally nearest distance; successive candidates cannot widen it.
        let continuityLimit = Swift.min(limit, found.distance + 3)
        var retained: RouteHit? = first.distance <= continuityLimit ? first : nil
        if let second = previousSecond, second.distance <= continuityLimit,
           retained == nil || abs(second.position - previousPosition) < abs(retained!.position - previousPosition) {
            retained = second
        }
        return retained ?? found
    }

    private func betterHit(_ distance: Double, _ position: Double, _ best: RouteHit?, _ previousPosition: Double) -> Bool {
        guard let best else { return true }
        // Exact distance ties prefer the current chronological pass.
        if !previousPosition.isNaN && distance == best.distance {
            return abs(position - previousPosition) < abs(best.position - previousPosition)
        }
        return distance <= best.distance
    }

    /// Seeds a new finger set without reading a finger arriving or leaving as map movement.
    private func rebase(_ pointers: [Pointer], excluded: Int) {
        measureFocus(pointers, excluded: excluded)
        lastFocusX = focusX; lastFocusY = focusY; lastSpan = span
        for (i, p) in pointers.enumerated() where i != excluded {
            activePointer = p.id; lastX = p.x; lastY = p.y
            break
        }
    }

    private func measureFocus(_ pointers: [Pointer], excluded: Int) {
        let count = Double(pointers.count - (excluded >= 0 ? 1 : 0))
        guard count > 0 else { return }
        var sx = 0.0, sy = 0.0, variance = 0.0
        for (i, p) in pointers.enumerated() where i != excluded { sx += p.x; sy += p.y }
        focusX = sx / count; focusY = sy / count
        for (i, p) in pointers.enumerated() where i != excluded {
            let dx = p.x - focusX, dy = p.y - focusY
            variance += dx * dx + dy * dy
        }
        span = 2 * (variance / count).squareRoot()
    }

    private func endGesture() {
        activePointer = -1; lastSpan = 0; scrubbingRoute = false; scrubPosition = .nan
        claimsTouch = false
    }
}

extension PhoneTrack.Point {
    /// A route point made without a phone journal: the app's tests draw synthetic routes with it. Times are the ride's
    /// elapsed milliseconds; what isn't given wasn't measured.
    public init(elapsedMs: Int64, latitude: Double, longitude: Double, accuracyM: Double = 3, segment: Int = 0, gapBefore: Bool = false,
                speedMps: Double? = nil, relativeAltitudeM: Double? = nil, gradePercent: Double? = nil,
                gpsAccelerationMps2: Double? = nil, scooterAccelerationMps2: Double? = nil, powerW: Double? = nil,
                batteryPercent: Double? = nil, scooterSpeedKmh: Double? = nil) {
        self.init(monoMs: elapsedMs, wallMs: elapsedMs, elapsedMs: elapsedMs, latitude: latitude, longitude: longitude,
                  accuracyM: accuracyM, segment: segment, gapBefore: gapBefore, speedMps: speedMps,
                  speedAccuracyMps: nil, altitudeM: nil, verticalAccuracyM: nil, relativeAltitudeM: relativeAltitudeM,
                  gradePercent: gradePercent, gpsAccelerationMps2: gpsAccelerationMps2, scooterAccelerationMps2: scooterAccelerationMps2,
                  powerW: powerW, batteryPercent: batteryPercent, scooterSpeedKmh: scooterSpeedKmh, elevationSource: "",
                  distanceSoFarMeters: 0)
    }
}
