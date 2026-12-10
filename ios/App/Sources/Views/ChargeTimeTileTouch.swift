// The charging hero's time tile's touches, as DashboardScreen.ChargeTimeTile.onTouchEvent reads them: a tap switches
// the readings, a sideways drag moves the faces with the finger (an up or down one is left to the page's scroll), a
// fling or 40% of the way completes it on the lift, and a long press shows the tile's tooltip. UIKit's recognizers, as
// the charge chart's (ChartTouchSurface), so the page still scrolls through the tile.

import SwiftUI
import UIKit
import VoltKit

/// The tile's switch rules, apart from the view so they can be tested (ChargeTimeTile.travel, tapTravel, minFling).
enum ChargeTimeTileMotion {
    /// How far a drag goes to switch fully: half the faces' width, 24 to 96 pt; the faces follow the finger one to one.
    static func travel(_ width: CGFloat) -> CGFloat { max(24, min(96, width * 0.5)) }
    /// A tap's slide: a quarter of the width, 16 to 30 pt (the fade does the rest).
    static func tapTravel(_ width: CGFloat) -> CGFloat { max(16, min(30, width * 0.25)) }
    /// The least speed that counts as a fling (Android's max of the system's least and 300 dp/s).
    static let minFling: CGFloat = 300
    /// A lift's fling along screen x: its sign when fast enough, else 0.
    static func fling(_ velocityX: CGFloat) -> Int { abs(velocityX) >= minFling ? (velocityX > 0 ? 1 : -1) : 0 }
    /// A whole switch takes Motion.CHANGE_MS; the rest of a drag or a turn back takes its share, never under 45% of it.
    static func duration(from: Double, to: Double) -> Double { 0.22 * max(0.45, abs(to - from)) }
    /// Motion.STANDARD (PathInterpolator .2, 0, 0, 1).
    static func animation(from: Double, to: Double) -> Animation { .timingCurve(0.2, 0, 0, 1, duration: duration(from: from, to: to)) }
}

struct ChargeTimeTileTouchSurface: UIViewRepresentable {
    /// Whether the tile can switch now (two readings); a drag never starts otherwise.
    var switchable: Bool
    var tap: () -> Void
    /// The drag's sideways move since it began (pt), or nil when it began.
    var dragBegan: () -> Void
    var dragMoved: (CGFloat) -> Void
    /// The lift's sideways speed (pt/s); nil when the drag was cancelled.
    var dragEnded: (CGFloat?) -> Void
    /// A long press at this point; nil when the finger lifts.
    var press: (CGPoint?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let c = context.coordinator
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let long = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.long(_:)))
        long.delegate = c
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: long)
        tap.delegate = c
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        c.pan = pan
        for g in [long, tap, pan] as [UIGestureRecognizer] { view.addGestureRecognizer(g) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ChargeTimeTileTouchSurface
        weak var pan: UIPanGestureRecognizer?
        /// The translation when the drag began (about the touch slop): the faces move from there.
        private var start: CGFloat = 0

        init(_ parent: ChargeTimeTileTouchSurface) { self.parent = parent }

        @objc func tap(_ g: UITapGestureRecognizer) { if g.state == .ended { parent.tap() } }

        @objc func long(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began: parent.press(g.location(in: g.view))
            case .ended, .cancelled, .failed: parent.press(nil)
            default: break
            }
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let x = g.translation(in: g.view).x
            switch g.state {
            case .began:
                start = x
                parent.dragBegan()
                parent.dragMoved(0)
            case .changed: parent.dragMoved(x - start)
            case .ended: parent.dragEnded(g.velocity(in: g.view).x)
            case .cancelled, .failed: parent.dragEnded(nil)
            default: break
            }
        }

        /// A drag starts only sideways and only while the tile can switch, so an up or down move scrolls the page.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === pan, let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return parent.switchable && abs(v.x) > abs(v.y)
        }
    }
}
