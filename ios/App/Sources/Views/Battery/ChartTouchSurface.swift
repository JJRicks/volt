// The charge chart's touches, as Android's RideChartView.onTouchEvent reads them: a touch or a sideways drag on the
// plot inspects (the cursor follows the finger); a sideways drag that starts under the plot, on the time axis, pans
// the span; two fingers pan, and pinch to zoom about their middle; a mostly vertical drag is left to the page's scroll
// view. UIKit's recognizers, because SwiftUI's gestures can't follow two fingers' middle on iOS 17.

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

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let c = context.coordinator
        let one = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.one(_:)))
        one.minimumNumberOfTouches = 1; one.maximumNumberOfTouches = 1; one.delegate = c
        let two = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.two(_:)))
        two.minimumNumberOfTouches = 2; two.maximumNumberOfTouches = 2; two.delegate = c
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        pinch.delegate = c
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        for g in [one, two, pinch, tap] as [UIGestureRecognizer] { view.addGestureRecognizer(g) }
        c.single = one
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ChartTouchSurface
        weak var single: UIPanGestureRecognizer?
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
                // The drag began a few points from where the finger came down: its start decides the axis.
                let start = CGPoint(x: p.x - g.translation(in: g.view).x, y: p.y - g.translation(in: g.view).y)
                panningTime = Self.pansTime(startY: start.y, plot: parent.plot)
                lastX = p.x
                if !panningTime { parent.inspect(p.x) }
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

        @objc func tap(_ g: UITapGestureRecognizer) {
            let p = g.location(in: g.view)
            if !Self.pansTime(startY: p.y, plot: parent.plot) { parent.inspect(p.x) }
        }

        /// A single-finger drag starts only when it's more sideways than up or down, so the page still scrolls.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === single, let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        /// Two fingers pan and pinch together.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g !== single && other !== single
        }
    }
}
