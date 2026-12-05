// RouteMapView's drawing, line for line, on a UIKit view: the paper and its 40 pt grid, the route's casing and coloured
// line (a missing value's stretches joined into one dashed grey path), the S and E markers, the inspected point and its
// popup (RoutePopupPlacement), the scale chip, and "No GPS route recorded". Its touches go to RouteMapModel through one
// gesture recogniser that the page's scroller waits for, so a touch that starts on the map never scrolls the page
// (Android's requestDisallowInterceptTouchEvent on every touch down).
//
// With Apple's map under it (RouteMapStack, RouteBasemap) the canvas is clear where Android draws its paper and grid,
// its casing follows the map's style, and it keeps clear of Apple's logo and Legal link. Drawing is batched (one casing
// path, one path per run of a colour, nothing off screen) and, while a point is inspected, the route is kept as an image
// so a scrub redraws only the point and its popup (#793 review: about 3,600 fixes cost ~21 ms a frame unbatched).

import SwiftUI
import UIKit
import VoltKit

final class RouteMapCanvas: UIView {
    let model: RouteMapModel
    /// The rider's distance units ("mi", "km", "dual"), for the scale chip and the popup.
    var units = "mi" { didSet { if units != oldValue { setNeedsDisplay() } } }
    private let touches = RouteTouchRecognizer()
    /// Runs before each draw (RouteMapStack sets Apple's map to the route's area).
    var beforeDraw: (() -> Void)?
    /// Whether Apple's map is under the canvas, and drawn dark (MapStyle).
    private(set) var basemap = false, mapDark = false
    /// Apple's logo and Legal link, in this view's points: drawn around, their touches let through.
    var keepClear: [CGRect] = [] { didSet { if keepClear != oldValue { setNeedsDisplay() } } }
    /// The route, markers included, while a point is inspected: a scrub redraws only the point and its popup.
    private var routeImage: (key: RouteKey, image: CGImage)?
    /// Tests: how many times the route itself has been drawn (drawRoute), to check a scrub's work rather than its time.
    private(set) var routeDrawCount = 0

    init(model: RouteMapModel) {
        self.model = model
        super.init(frame: .zero)
        isOpaque = true
        backgroundColor = nil
        contentMode = .redraw
        isMultipleTouchEnabled = true
        touches.model = model
        touches.delegate = touches
        addGestureRecognizer(touches)
        isAccessibilityElement = true
        accessibilityLabel = TextCatalog.string("maps_route_description")
        accessibilityIdentifier = "route-map"
        // Light or dark, contrast and text size change the drawing's colours and sizes: drawn again (UIKit's trait
        // registration; traitCollectionDidChange is deprecated from iOS 17).
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [UITraitPreferredContentSizeCategory.self]) {
            (canvas: RouteMapCanvas, _: UITraitCollection) in canvas.setNeedsDisplay()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setBasemap(_ on: Bool, dark: Bool) {
        guard on != basemap || dark != mapDark else { return }
        basemap = on; mapDark = dark
        isOpaque = !on
        setNeedsDisplay()
    }

    /// Touches on Apple's logo or Legal link go to them; every other touch is the route's.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        return !keepClear.contains { $0.contains(point) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        model.setSize(width: Double(bounds.width), height: Double(bounds.height))
    }

    // MARK: colours (Ui.java and RouteMapView's constants)

    private var dark: Bool { traitCollection.userInterfaceStyle == .dark }
    private func color(_ light: UInt32, _ dark: UInt32) -> UIColor { UIColor(hex: self.dark ? dark : light) }
    private var raised: UIColor { color(0xECECE8, 0x2A2B28) }
    private var outline: UIColor { color(0xDADAD5, 0x3A3B37) }
    private var muted: UIColor { color(0x62645E, 0x9A9C95) }
    private var accent: UIColor { color(0xD3252A, 0xE32B2F) }
    /// Volt's map plate: near-black with light text in both themes, so it reads on any map (RouteMapView.paper / ink).
    private var plate: UIColor { color(0x161716, 0x111211) }
    private var ink: UIColor { color(0xFFFFFF, 0xF4F5F0) }
    /// The paper is the map style's with a basemap, else the theme's (RouteMapView.darkPaper).
    private var darkPaper: Bool { basemap ? mapDark : dark }
    /// The casing keeps every ramp value visible: white on dark paper, near-black on light.
    private var casing: UIColor { darkPaper ? .white : UIColor(hex: 0x20242C) }

    // MARK: text sizes (sp grows with the text size, capped where Android caps it)

    private func sp(_ size: CGFloat) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: size * VoltTextScale.factor(for: .body), compatibleWith: traitCollection)
    }
    private func font(_ weight: Saira.Weight, _ size: CGFloat) -> UIFont { UIFont(name: weight.rawValue, size: size) ?? .systemFont(ofSize: size) }

    // MARK: drawing (RouteMapView.onDraw)

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        model.fitIfNeeded()
        beforeDraw?()
        let width = bounds.width, height = bounds.height
        if basemap {
            // Apple's map shows through; its logo and Legal link stay clear of everything drawn here.
            context.clear(bounds)
            if !keepClear.isEmpty {
                let clip = CGMutablePath()
                clip.addRect(bounds)
                for r in keepClear { clip.addRect(r) }
                context.addPath(clip)
                context.clip(using: .evenOdd)
            }
        } else {
            raised.setFill()
            context.fill(bounds)
            context.setStrokeColor(outline.cgColor)
            context.setLineWidth(1)
            var x: CGFloat = 0
            while x < width { context.move(to: CGPoint(x: x + 0.5, y: 0)); context.addLine(to: CGPoint(x: x + 0.5, y: height)); x += 40 }
            var y: CGFloat = 0
            while y < height { context.move(to: CGPoint(x: 0, y: y + 0.5)); context.addLine(to: CGPoint(x: width, y: y + 0.5)); y += 40 }
            context.strokePath()
        }
        if let first = model.points.first, let last = model.points.last {
            drawRouteAndMarkers(context, first, last)
            if model.selected >= 0 && model.selected < model.points.count {
                let chosen = model.points[model.selected]
                let center = point(chosen)
                context.setFillColor(UIColor.white.cgColor)
                context.fillEllipse(in: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14))
                context.setStrokeColor(accent.cgColor)
                context.setLineWidth(3)
                context.strokeEllipse(in: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                drawPopup(context, model.selected)
            }
        } else {
            let text = TextCatalog.string("maps_route_no_gps") as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: font(.regular, sp(14)), .foregroundColor: muted]
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (width - size.width) / 2, y: height / 2 - font(.regular, sp(14)).ascender), withAttributes: attributes)
        }
        drawScale(context)
    }

    private func point(_ p: PhoneTrack.Point) -> CGPoint { CGPoint(x: model.screenX(p), y: model.screenY(p)) }

    /// What the route's drawing depends on: an inspected point's scrub keeps all of it.
    struct RouteKey: Equatable {
        let zoom, centerX, centerY: Double
        let size: CGSize
        let scale: CGFloat
        let metric: String
        let darkPaper: Bool
        let clear: [CGRect]
    }

    /// The route and its S and E markers: drawn straight in, or (while a point is inspected) from the kept image,
    /// made again only when the view, colouring or style changes.
    private func drawRouteAndMarkers(_ context: CGContext, _ first: PhoneTrack.Point, _ last: PhoneTrack.Point) {
        let draw: (CGContext) -> Void = { c in
            self.drawRoute(c)
            self.marker(c, first, TextCatalog.string("maps_route_marker_start"), start: true)
            self.marker(c, last, TextCatalog.string("maps_route_marker_end"), start: false)
        }
        guard model.selected >= 0 else { routeImage = nil; draw(context); return }
        let scale = window?.screen.scale ?? traitCollection.displayScale
        let key = RouteKey(zoom: model.zoom, centerX: model.centerX, centerY: model.centerY, size: bounds.size, scale: scale,
                           metric: model.metric, darkPaper: darkPaper, clear: keepClear)
        if routeImage?.key != key {
            let format = UIGraphicsImageRendererFormat(for: traitCollection)
            format.opaque = false
            format.scale = scale
            let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { draw($0.cgContext) }
            routeImage = image.cgImage.map { (key, $0) }
        }
        guard let image = routeImage?.image else { draw(context); return }
        // UIKit's context is flipped; CGContext.draw puts an image's origin at the bottom left.
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: bounds.size))
        context.restoreGState()
    }

    /// Two passes: the 7 pt casing, then the 4 pt coloured line; a missing value's stretches join one dashed path.
    /// Batched (#793 review): the casing is one path, each run of one colour one path (round joins keep the per-segment
    /// look), fixes under a stroke's width apart merged, and a segment wholly off screen skipped.
    func drawRoute(_ context: CGContext) {
        routeDrawCount += 1
        let points = model.points
        guard points.count > 1 else { return }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let visible = bounds.insetBy(dx: -8, dy: -8)
        var shown: [Bool] = Array(repeating: false, count: points.count)
        let screen: [CGPoint] = points.map { point($0) }
        func far(_ a: CGPoint, _ b: CGPoint, _ d: CGFloat) -> Bool { (a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) >= d * d }
        // The casing: one path; a fix within 0.75 pt of the last one kept adds nothing a stroke 7 pt wide could show.
        let casingPath = CGMutablePath()
        var casingEnd = -1, casingLast = CGPoint.zero
        for i in 1..<points.count where model.drawn(i) {
            let a = screen[i - 1], b = screen[i]
            if max(a.x, b.x) < visible.minX || min(a.x, b.x) > visible.maxX || max(a.y, b.y) < visible.minY || min(a.y, b.y) > visible.maxY { continue }
            shown[i] = true
            if casingEnd != i - 1 {
                // A break: the last stretch keeps its own end.
                if casingEnd >= 0 && casingLast != screen[casingEnd] { casingPath.addLine(to: screen[casingEnd]) }
                casingPath.move(to: a); casingLast = a
            }
            if far(casingLast, b, 0.75) { casingPath.addLine(to: b); casingLast = b }
            casingEnd = i
        }
        if casingEnd >= 0 && casingLast != screen[casingEnd] { casingPath.addLine(to: screen[casingEnd]) }
        context.setStrokeColor(casing.cgColor)
        context.setLineWidth(7)
        context.addPath(casingPath)
        context.strokePath()
        let missing = CGMutablePath()
        var missingEnd = -1
        context.setLineWidth(4)
        // The coloured line: consecutive fixes closer than 1.5 pt merge into one stroke in the later fix's colour (what
        // drawing each in turn leaves showing at that size), and consecutive strokes of one colour share a path.
        var run = CGMutablePath(), runColor: UInt32 = 0, runLast: CGPoint?
        func flush() {
            guard runLast != nil else { return }
            context.setStrokeColor(UIColor(hex: runColor).cgColor)
            context.addPath(run)
            context.strokePath()
            run = CGMutablePath()
            runLast = nil
        }
        func add(_ a: CGPoint, _ b: CGPoint, _ color: UInt32) {
            if runLast != nil && color != runColor { flush() }
            if runLast != a { run.move(to: a) }
            run.addLine(to: b)
            runColor = color; runLast = b
        }
        var pendingA: CGPoint?, pendingB = CGPoint.zero, pendingColor: UInt32 = 0, pendingEnd = -1
        func emit() {
            guard let a = pendingA else { return }
            add(a, pendingB, pendingColor)
            pendingA = nil
        }
        for i in 1..<points.count where shown[i] {
            let a = screen[i - 1], b = screen[i]
            if model.missing(i) {
                if missingEnd != i - 1 { missing.move(to: a) }
                missing.addLine(to: b)
                missingEnd = i
                continue
            }
            let color = model.color(i)
            if let start = pendingA, pendingEnd == i - 1, !far(start, pendingB, 1.5) {
                pendingB = b; pendingColor = color; pendingEnd = i
                continue
            }
            emit()
            pendingA = a; pendingB = b; pendingColor = color; pendingEnd = i
        }
        emit()
        flush()
        if missingEnd >= 0 {
            // Butt caps keep the gaps open; round caps would close a 5 pt gap on a 4 pt line.
            context.saveGState()
            context.setStrokeColor(UIColor(hex: 0x808080).cgColor)
            context.setLineWidth(4)
            context.setLineCap(.butt)
            context.setLineDash(phase: 0, lengths: [4, 5])
            context.addPath(missing)
            context.strokePath()
            context.restoreGState()
        }
    }

    /// The S and E discs: 10 pt with an 8 pt inner disc, the start dark on white, the end white on dark.
    private func marker(_ context: CGContext, _ p: PhoneTrack.Point, _ label: String, start: Bool) {
        let c = point(p)
        let outer: UIColor = start ? plate : .white, inner: UIColor = start ? .white : plate
        context.setFillColor(outer.cgColor)
        context.fillEllipse(in: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20))
        context.setFillColor(inner.cgColor)
        context.fillEllipse(in: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16))
        let f = font(.bold, 10)
        let attributes: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: outer]
        let text = label as NSString
        let size = text.size(withAttributes: attributes)
        // Android's baseline sits 3.5 dp below the centre.
        text.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y + 3.5 - f.ascender), withAttributes: attributes)
    }

    /// The scale chip, top left (the bottom left belongs to a map's attribution): its text and an 80 pt bar.
    private func drawScale(_ context: CGContext) {
        let chip = CGRect(x: 8, y: 8, width: 96, height: 30)
        context.setFillColor(plate.withAlphaComponent(205 / 255).cgColor)
        context.addPath(UIBezierPath(roundedRect: chip, cornerRadius: 8).cgPath)
        context.fillPath()
        let f = font(.medium, min(sp(10), 14))
        let text = RouteMapText.scale(model, units: units) as NSString
        text.draw(at: CGPoint(x: 16, y: 23 - f.ascender), withAttributes: [.font: f, .foregroundColor: ink])
        context.setStrokeColor(ink.cgColor)
        context.setLineWidth(1.5)
        context.setLineCap(.butt)
        context.move(to: CGPoint(x: 16, y: 30)); context.addLine(to: CGPoint(x: 96, y: 30))
        context.strokePath()
    }

    /// Where the popup goes and what it holds: its box, the colouring's value and the context lines.
    struct PopupLayout {
        let primary: String
        let lines: [String]
        let box: CGRect
        let big: UIFont, small: UIFont
        static let padX: CGFloat = 10, padY: CGFloat = 7
        /// The zoom and fit buttons' column at the right edge, which the popup stays beside.
        static let controls: CGFloat = 60
    }

    /// The popup beside the inspected point (RouteMapView.drawTooltip): the colouring's value, then the context line,
    /// broken at its joins onto more lines only when the taller popup still fits and keeps clear of the point.
    func popupLayout(_ index: Int) -> PopupLayout {
        let text = RouteMapText.popup(model, index, units: units)
        let rest = text.rest, joiner = RouteMapText.joiner
        let secondary = rest.joined(separator: joiner)
        let big = font(.bold, min(sp(14), 20)), small = font(.regular, min(sp(10.5), 15))
        let padX = PopupLayout.padX, padY = PopupLayout.padY, gap: CGFloat = secondary.isEmpty ? 0 : 3
        let h1: CGFloat = big.ascender - big.descender
        let h2: CGFloat = secondary.isEmpty ? 0 : small.ascender - small.descender
        let controls = PopupLayout.controls
        let width = bounds.width, height = bounds.height
        let maxWidth: CGFloat = max(60, width - 8 - controls)
        func measure(_ s: String, _ f: UIFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
        var lines: [String] = secondary.isEmpty ? [] : [secondary]
        if rest.count > 1 && measure(secondary, small) > maxWidth - 2 * padX {
            var wrapped: [String] = []
            var start = 0
            for end in 1...rest.count {
                if end == rest.count || measure(rest[start...end].joined(separator: joiner), small) > maxWidth - 2 * padX {
                    wrapped.append(rest[start..<end].joined(separator: joiner))
                    start = end
                }
            }
            let wrappedHeight: CGFloat = h1 + gap + h2 * CGFloat(wrapped.count) + 2 * padY
            let py = Float(model.screenY(model.points[index]))
            if wrappedHeight <= height - 16 && RoutePopupPlacement.clearOfPoint(py, Float(wrappedHeight), Float(height), 16, 44, 8) {
                lines = wrapped
            }
        }
        let secondaryWidth = lines.map { measure($0, small) }.max() ?? 0
        let boxWidth: CGFloat = min(maxWidth, max(measure(text.primary, big), secondaryWidth) + 2 * padX)
        let boxHeight: CGFloat = h1 + gap + h2 * CGFloat(lines.count) + 2 * padY
        let c = point(model.points[index])
        let left: CGFloat = max(8, min(width - controls - boxWidth, c.x - boxWidth / 2))
        let top = CGFloat(RoutePopupPlacement.top(Float(c.y), Float(boxHeight), Float(height), 16, 44, 8))
        return PopupLayout(primary: text.primary, lines: lines, box: CGRect(x: left, y: top, width: boxWidth, height: boxHeight),
                           big: big, small: small)
    }

    private func drawPopup(_ context: CGContext, _ index: Int) {
        let layout = popupLayout(index)
        let box = layout.box, big = layout.big, small = layout.small
        context.setFillColor(plate.cgColor)
        context.addPath(UIBezierPath(roundedRect: box, cornerRadius: 10).cgPath)
        context.fillPath()
        if dark {
            context.setStrokeColor(outline.cgColor)
            context.setLineWidth(1)
            context.addPath(UIBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 10).cgPath)
            context.strokePath()
        }
        let padX = PopupLayout.padX, padY = PopupLayout.padY
        let textWidth = box.width - 2 * padX
        let h1: CGFloat = big.ascender - big.descender, h2: CGFloat = small.ascender - small.descender
        let gap: CGFloat = layout.lines.isEmpty ? 0 : 3
        draw(layout.primary, big, ink, x: box.minX + padX, baseline: box.minY + padY + big.ascender, width: textWidth)
        for (i, line) in layout.lines.enumerated() {
            let baseline: CGFloat = box.minY + padY + h1 + gap + h2 * CGFloat(i) + small.ascender
            draw(line, small, ink.withAlphaComponent(185 / 255), x: box.minX + padX, baseline: baseline, width: textWidth)
        }
    }

    /// One line at a baseline, cut with an ellipsis when wider than `width` (TextUtils.ellipsize END).
    private func draw(_ text: String, _ font: UIFont, _ color: UIColor, x: CGFloat, baseline: CGFloat, width: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        let rect = CGRect(x: x, y: baseline - font.ascender, width: max(0, width), height: font.lineHeight + 2)
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes, context: nil)
    }
}

/// The map's one touch handler: every touch on the map goes to RouteMapModel in Android's pointer terms (ids in the
/// order fingers arrive, the smallest free id first). It begins on the first touch, so the page's scroller, which is
/// made to wait for it, never starts a scroll from inside the map.
final class RouteTouchRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    weak var model: RouteMapModel?
    private var active: [(touch: UITouch, id: Int)] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
    }
    convenience init() { self.init(target: nil, action: nil) }

    private func pointers() -> [RouteMapModel.Pointer] {
        active.map { entry in
            let p = entry.touch.location(in: view)
            return RouteMapModel.Pointer(id: entry.id, x: Double(p.x), y: Double(p.y))
        }
    }

    private func freeId() -> Int {
        var id = 0
        while active.contains(where: { $0.id == id }) { id += 1 }
        return id
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let model else { state = .failed; return }
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            active.append((touch, freeId()))
            let all = pointers()
            if active.count == 1 {
                guard model.down(all[0]) else { active.removeAll(); state = .failed; return }
            } else {
                model.pointerDown(all)
            }
        }
        if state == .possible { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let model, !active.isEmpty else { return }
        model.move(pointers())
        if state == .began || state == .changed { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let model else { return }
        for touch in touches {
            guard let index = active.firstIndex(where: { $0.touch === touch }) else { continue }
            let all = pointers()
            if active.count == 1 {
                model.up(all[0])
            } else {
                model.pointerUp(all, index: index)
            }
            active.remove(at: index)
        }
        if active.isEmpty { state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        model?.cancel()
        active.removeAll()
        state = .cancelled
    }

    override func reset() {
        super.reset()
        if !active.isEmpty { model?.cancel() }
        active.removeAll()
    }

    // The page's scroller (any enclosing UIScrollView's pan) waits for this one, which only ends when every finger on
    // the map lifts: a touch that starts on the map is the map's.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        RouteTouchRecognizer.waits(other)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        !RouteTouchRecognizer.waits(other)
    }

    /// Whether another recogniser is a scroller's pan (or pinch), which must wait for the map.
    static func waits(_ other: UIGestureRecognizer) -> Bool {
        guard let scroll = other.view as? UIScrollView else { return false }
        return other === scroll.panGestureRecognizer || other === scroll.pinchGestureRecognizer
    }
}
