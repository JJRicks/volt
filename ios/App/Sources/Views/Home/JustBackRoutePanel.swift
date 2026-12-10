// Just back's route panel (JustBackView.RouteView), with its map (owner, Nov 19 2026): the card colour with a faint dot
// grid every 14, 12 in from the edges; the route's outline fitted inside an inset of up to 18, a 4 pt accent line with
// round joins, a green start dot and a white end dot (the text colour on the light panel), each ringed in the panel's
// colour; with no route, the route icon.
//
// With a route that has a map area, the round basemap switch (Basemap) sits in the panel's bottom corner on the end side,
// and the route is fitted clear of it: where the usual fit reaches under its 48 pt target, the route is fitted again
// in the room beside it (JustBackBasemap.touches). Switched on (Map on Home's last ride: the iPhone's own key,
// AppleMaps.cardKey, after the one consent the ride maps share), Apple's map lies under the route at the area the
// outline is drawn over (JustBackBasemap.visible), dark with the shared map style, fading in once MapKit has drawn it,
// with a dark casing under the route. Apple's logo and Legal link take the other bottom corner, where Android draws its
// credit; once the map shows, the route keeps clear of them and a tap there is theirs. Decorative for VoiceOver, apart
// from the switch and, once the map shows, Apple's Legal link.

import SwiftUI
import VoltKit

struct JustBackRoute: View {
    let route: [Float]?
    /// The outline's fixes' Web Mercator box (RouteThumb's area), nil without one.
    var area: [Double]? = nil
    let panel: Color
    let dark: Bool
    var defaults: UserDefaults = .standard
    /// Apple's logo and Legal link, in the panel's points, for the card's taps.
    var keepClear: ([CGRect]) -> Void = { _ in }
    @StateObject private var maps: MapSettingsModel
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var size: CGSize = .zero
    @State private var drawn = false
    @State private var clear: [CGRect] = []
    @State private var asking = false

    static let gridStep: CGFloat = 14, gridInset: CGFloat = 12, ring: CGFloat = 7
    /// JustBackView.CASING: the route's casing over a map.
    static let casing = Color(UIColor(hex: 0x20242C))
    /// JustBackView.TILE_FADE_MS.
    static let fade = 0.4

    init(route: [Float]?, area: [Double]? = nil, panel: Color, dark: Bool, defaults: UserDefaults = .standard,
         keepClear: @escaping ([CGRect]) -> Void = { _ in }) {
        self.route = route; self.area = area; self.panel = panel; self.dark = dark; self.defaults = defaults; self.keepClear = keepClear
        _maps = StateObject(wrappedValue: MapSettingsModel(defaults))
    }

    var body: some View {
        let layout = JustBackRouteLayout(route: route, area: area, size: size, switchOnRight: direction == .leftToRight)
        let visible = maps.cardOn ? layout.visible : nil
        let shown = visible != nil && drawn
        ZStack {
            Canvas { context, size in
                guard size.height >= CGFloat(JustBackFit.MIN_ROUTE_DP) else { return }
                context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 20, style: .circular), with: .color(panel))
                var grid = Path()
                let dot: CGFloat = 1
                var y = JustBackRoute.gridInset
                while y <= size.height - JustBackRoute.gridInset + 0.5 {
                    var x = JustBackRoute.gridInset
                    while x <= size.width - JustBackRoute.gridInset + 0.5 {
                        grid.addEllipse(in: CGRect(x: x - dot, y: y - dot, width: 2 * dot, height: 2 * dot))
                        x += JustBackRoute.gridStep
                    }
                    y += JustBackRoute.gridStep
                }
                context.fill(grid, with: .color(VoltPalette.muted.opacity(70.0 / 255)))
            }
            if let visible {
                // Its touches and VoiceOver reach only Apple's Legal link (and logo), once drawn (JustBackMapHost).
                JustBackMapLayer(area: visible, dark: maps.dark(dark ? .dark : .light), switchOnRight: layout.switchOnRight,
                                 attribution: { clear = $0 }, rendered: { drawn = true })
                    .opacity(shown ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: JustBackRoute.fade), value: shown)
                    .transition(.opacity)
            }
            // The casing under the route over a map, fading with it.
            Canvas { context, _ in
                guard let line = layout.line else { return }
                context.clip(to: layout.clipped(clear), style: FillStyle(eoFill: true))
                context.stroke(line, with: .color(JustBackRoute.casing), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            }
            .opacity(shown ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: JustBackRoute.fade), value: shown)
            .allowsHitTesting(false)
            Canvas { context, _ in
                guard layout.drawsRoute, let start = layout.start, let end = layout.end else { return }
                if shown { context.clip(to: layout.clipped(clear), style: FillStyle(eoFill: true)) }
                if let line = layout.line {
                    context.stroke(line, with: .color(VoltPalette.accent), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                let together = hypot(end.x - start.x, end.y - start.y) < 10
                func disc(_ c: CGPoint, _ r: CGFloat, _ color: Color) {
                    context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
                }
                disc(start, JustBackRoute.ring, panel)
                disc(end, JustBackRoute.ring, panel)
                disc(end, 5, dark ? .white : VoltPalette.text)
                disc(start, together ? 3 : 5, VoltPalette.ok)
            }
            .allowsHitTesting(false)
            if route?.count ?? 0 < 4 {
                VoltLineIcon(key: "route", size: 22).foregroundStyle(VoltPalette.muted.opacity(140.0 / 255)).accessibilityHidden(true)
            }
            if layout.switchShown {
                JustBackBasemapSwitch(on: maps.cardOn, dark: dark) { asking = maps.setCard(!maps.cardOn) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onChange(of: maps.cardOn) { _, on in if !on { drawn = false; clear = [] } }
        // A map that goes (a route too small for one) is drawn afresh when one comes back.
        .onChange(of: visible != nil) { _, has in if !has { drawn = false; clear = [] } }
        // The card's taps keep off the logo and Legal link only while the map shows (not offline, not switched off).
        .onChange(of: shown ? clear : [], initial: true) { _, credit in keepClear(credit) }
        .mapConsent($asking) { maps.approveCard() }
        #if DEBUG
        .task {
            guard RouteMapRender.cardConsent else { return }
            RouteMapRender.cardConsent = false
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            asking = maps.setCard(true)
        }
        #endif
    }
}

/// RouteView.onDraw's geometry: the fit (clear of the switch), the outline's path and ends, the switch's corner, and the
/// map's area. Plain arithmetic, so tests check it.
struct JustBackRouteLayout {
    let switchShown: Bool
    let switchOnRight: Bool
    /// The switch's 48 pt target, in the panel's points.
    let corner: CGRect
    let drawsRoute: Bool
    /// The outline's origin and scale (points per outline unit).
    let ox: Float, oy: Float, scale: Float
    let line: Path?
    let start: CGPoint?, end: CGPoint?
    /// The map's area (JustBackBasemap.visible); nil when the route is too small for a map or has no area.
    let visible: (x: Double, y: Double, width: Double, height: Double)?
    let size: CGSize

    init(route: [Float]?, area: [Double]?, size: CGSize, switchOnRight: Bool) {
        self.size = size
        self.switchOnRight = switchOnRight
        let w = Float(size.width), h = Float(size.height)
        let hasRoute = (route?.count ?? 0) >= 4
        let tall = size.height >= CGFloat(JustBackFit.MIN_ROUTE_DP)
        switchShown = hasRoute && area != nil && tall
        corner = CGRect(x: switchOnRight ? size.width - 48 : 0, y: size.height - 48, width: 48, height: 48)
        var fit: (Float, Float, Float)?
        if let route, hasRoute, tall {
            let inset = min(18, h / 5)
            var left = inset, right = w - inset
            let top = inset, bottom = h - inset
            fit = Self.fitInto(route, left, top, right, bottom)
            if let f = fit, switchShown {
                let c = [Float(corner.minX), Float(corner.minY), Float(corner.maxX), Float(corner.maxY)]
                if JustBackBasemap.touches(route, f.0, f.1, f.2, c, Float(JustBackRoute.ring)) {
                    if c[0] >= w / 2 { right = min(right, c[0] - Float(JustBackRoute.ring + 1)) } else { left = max(left, c[2] + Float(JustBackRoute.ring + 1)) }
                    fit = Self.fitInto(route, left, top, right, bottom)
                }
            }
        }
        guard let route, let f = fit else {
            drawsRoute = false; ox = 0; oy = 0; scale = 0; line = nil; start = nil; end = nil; visible = nil
            return
        }
        drawsRoute = true
        let fx = f.0, fy = f.1, fs = f.2
        ox = fx; oy = fy; scale = fs
        func at(_ i: Int) -> CGPoint { CGPoint(x: CGFloat(fx + route[i] * fs), y: CGFloat(fy + route[i + 1] * fs)) }
        start = at(2)
        end = at(route.count - 2)
        if route.count > 4 && fs > 0 {
            var path = Path()
            path.move(to: at(2))
            var i = 4
            while i + 1 < route.count { path.addLine(to: at(i)); i += 2 }
            line = path
        } else {
            line = nil
        }
        visible = area.flatMap { JustBackBasemap.visible(outline: route, box: $0, ox: fx, oy: fy, scale: fs, width: Double(w), height: Double(h)) }
    }

    /// RouteView.fitInto: centred and as large as it goes; nil when the box has no room.
    static func fitInto(_ route: [Float], _ left: Float, _ top: Float, _ right: Float, _ bottom: Float) -> (Float, Float, Float)? {
        let w = right - left, h = bottom - top
        if w <= 0 || h <= 0 { return nil }
        var scale = min(w / max(1e-4, route[0]), h / max(1e-4, route[1]))
        if route[0] < 1e-4 && route[1] < 1e-4 { scale = 0 }
        return (left + (w - route[0] * scale) / 2, top + (h - route[1] * scale) / 2, scale)
    }

    /// The panel with Apple's logo and Legal link cut out (even-odd), for drawing the route around them.
    func clipped(_ clear: [CGRect]) -> Path {
        var path = Path(CGRect(origin: .zero, size: size))
        for r in clear { path.addRect(r) }
        return path
    }

    /// Where a route fix is drawn (tests).
    func point(_ route: [Float], _ i: Int) -> CGPoint { CGPoint(x: CGFloat(ox + route[2 + 2 * i] * scale), y: CGFloat(oy + route[3 + 2 * i] * scale)) }
}

/// RouteView's BasemapSwitch: a 30 pt disc in a 48 pt target, as the X's, holding a folded map; filled with the accent
/// while on, outlined while off. Spoken as a switch named Basemap with its state; its taps are its own.
struct JustBackBasemapSwitch: View {
    let on: Bool
    let dark: Bool
    let flip: () -> Void

    var body: some View {
        // Its name on a long press (BasemapSwitch's setTooltipText; parity A19).
        TooltipButton(tooltip: L.mapsBasemap, action: flip) {
            ZStack {
                Circle().fill(on ? VoltPalette.accent : dark ? VoltPalette.raised : VoltPalette.surface)
                    .overlay(Circle().strokeBorder(VoltPalette.outline, lineWidth: on ? 0 : 1))
                    .frame(width: CGFloat(JustBackFit.CLOSE_DISC_DP), height: CGFloat(JustBackFit.CLOSE_DISC_DP))
                VoltLineIcon(key: "map", size: 16).foregroundStyle(on ? Color.white : VoltPalette.muted)
            }
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltDisc(onAccent: on))
        .accessibilityLabel(L.mapsBasemap)
        .accessibilityValue(on ? L.on : L.off)
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("home-just-back-basemap")
    }
}
