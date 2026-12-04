// The charge chart's touches, as Android's RideChartView.onTouchEvent reads them: a finger landing on the plot
// inspects there, and a sideways drag on it follows the finger; a sideways drag that starts under the plot, on the time
// axis, pans the span; two fingers pan, and pinch to zoom about their middle; a double tap fits the whole charge; a
// mostly vertical one-finger drag is left to the page's scroll view. UIKit's recognizers, because SwiftUI's gestures
// can't follow two fingers' middle on iOS 17. The chart's own recognizers work together; none of them runs alongside
// the page's scrolling (Android's requestDisallowInterceptTouchEvent on down), except the landing press, which only
// reads where a finger came down.
// The page's pan isn't made to wait for the two-finger recognizers: they stay possible while one finger is down, so a
// one-finger vertical drag that starts on the chart could then never scroll the page. A staggered two-finger start that
// begins as a vertical drag can still scroll it.

import SwiftUI
import UIKit

struct ChartTouchSurface: UIViewRepresentable {
    /// The plot's frame in this view's space (the time axis is under it).
    var plot: CGRect
    /// The finger's x in this view's space.
    var inspect: (CGFloat) -> Void
    /// A fraction of the plot's width (positive: the finger moved right).
    var pan: (Double) -> Void
    /// The zoom amount (over 1 zooms in) and its focus as a fraction of the plot's width.
    var pinch: (Double, Double) -> Void
    /// A double tap: the whole charge (RideChartView.reset).
    var fit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let c = context.coordinator
        let view = UIView()
        view.backgroundColor = .clear
        // A press of no duration: begins the moment a finger lands (Android's ACTION_DOWN), even inside the page's scroll
        // view, which holds back touchesBegan for a moment.
        let land = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.land(_:)))
        land.minimumPressDuration = 0; land.cancelsTouchesInView = false; land.delaysTouchesBegan = false; land.delegate = c
        c.landing = land
        let one = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.one(_:)))
        one.minimumNumberOfTouches = 1; one.maximumNumberOfTouches = 1; one.delegate = c
        let two = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.two(_:)))
        two.minimumNumberOfTouches = 2; two.maximumNumberOfTouches = 2; two.delegate = c
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        pinch.delegate = c
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.double(_:)))
        double.numberOfTapsRequired = 2; double.delegate = c
        for g in [land, one, two, pinch, double] as [UIGestureRecognizer] { view.addGestureRecognizer(g) }
        c.single = one
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ChartTouchSurface
        weak var single: UIPanGestureRecognizer?
        weak var landing: UILongPressGestureRecognizer?
        /// The landing touch's tap count (a double tap's second landing fits instead of inspecting).
        private var taps = 1
        private var panningTime = false
        private var lastX: CGFloat = 0
        private var lastMiddle: CGFloat = 0

        init(_ parent: ChartTouchSurface) { self.parent = parent }

        /// Where a single-finger drag that starts at `y` goes: under the plot (the time axis) pans.
        static func pansTime(startY y: CGFloat, plot: CGRect) -> Bool { y >= plot.maxY }
        /// A drag of `dx` points as a fraction of the plot's width.
        static func fraction(_ dx: CGFloat, plotWidth: CGFloat) -> Double { Double(dx / max(1, plotWidth)) }
        /// A point's x as a fraction of the plot's width, kept inside it.
        static func focus(_ x: CGFloat, plot: CGRect) -> Double { Double(min(1, max(0, (x - plot.minX) / max(1, plot.width)))) }

        @objc func one(_ g: UIPanGestureRecognizer) {
            let p = g.location(in: g.view)
            switch g.state {
            case .began:
                // The drag began a few points from where the finger came down: its start decides the axis, and the
                // move so far counts (lastX starts at the drag's start).
                let start = CGPoint(x: p.x - g.translation(in: g.view).x, y: p.y - g.translation(in: g.view).y)
                panningTime = Self.pansTime(startY: start.y, plot: parent.plot)
                lastX = start.x
                if panningTime { parent.pan(Self.fraction(p.x - lastX, plotWidth: parent.plot.width)) } else { parent.inspect(p.x) }
                lastX = p.x
            case .changed:
                if panningTime { parent.pan(Self.fraction(p.x - lastX, plotWidth: parent.plot.width)) } else { parent.inspect(p.x) }
                lastX = p.x
            default: break
            }
        }

        @objc func two(_ g: UIPanGestureRecognizer) {
            guard g.numberOfTouches == 2, let view = g.view else { return }
            let middle = (g.location(ofTouch: 0, in: view).x + g.location(ofTouch: 1, in: view).x) / 2
            switch g.state {
            case .began: lastMiddle = middle
            case .changed:
                parent.pan(Self.fraction(middle - lastMiddle, plotWidth: parent.plot.width))
                lastMiddle = middle
            default: break
            }
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            guard g.state == .changed, g.scale > 0 else { return }
            parent.pinch(Double(g.scale), Self.focus(g.location(in: g.view).x, plot: parent.plot))
            g.scale = 1
        }

        /// A finger landing on the plot inspects there at once (Android's ACTION_DOWN); a double tap's second landing
        /// doesn't, as the double tap fits instead (onDoubleTap's suppressSingle).
        func landed(_ p: CGPoint, taps: Int) {
            if Self.inspectsOnLanding(p, taps: taps, plot: parent.plot) { parent.inspect(p.x) }
        }

        static func inspectsOnLanding(_ p: CGPoint, taps: Int, plot: CGRect) -> Bool { taps < 2 && !pansTime(startY: p.y, plot: plot) }

        @objc func land(_ g: UILongPressGestureRecognizer) {
            if g.state == .began, g.numberOfTouches == 1 { landed(g.location(in: g.view), taps: taps) }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if g === landing { taps = touch.tapCount }
            return true
        }

        @objc func double(_ g: UITapGestureRecognizer) { if g.state == .ended { parent.fit() } }

        /// A single-finger drag starts only when it's more sideways than up or down, so the page still scrolls.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === single, let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        /// Two fingers pan and pinch together; nothing of the chart's runs alongside another view's recognizer (the page's
        /// scrolling), so a pinch never also scrolls the page.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // The landing press only reads where a finger came down: it never holds anything else back.
            if g === landing || other === landing { return true }
            return Self.together(g, other, single: single)
        }

        static func together(_ g: UIGestureRecognizer, _ other: UIGestureRecognizer, single: UIGestureRecognizer?) -> Bool {
            g.view != nil && other.view === g.view && g !== single && other !== single
        }
    }
}
