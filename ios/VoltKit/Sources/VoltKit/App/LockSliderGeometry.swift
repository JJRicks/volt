// The lock bar's slide, ported from Volt's LockSliderGeometry.java and MainActivity.LockControl's touch rule: a
// horizontal thumb whose travel stays even in a tall bar. Positions run from 0 (unlocked, the start edge) to 1 (locked,
// the end edge). A release sets the side the finger ends on (past the bar's middle: locked); anything else snaps back.
// Parity: ios/Parity/controls-ui-v1.json ("slider"). Only + − × ÷ and min/max, in Float as the Java computes them, so they match exactly.

public struct LockSliderGeometry: Equatable, Sendable {
    public let diameter, radius, firstCenter, travel: Float
    public let rightToLeft: Bool
    private let width: Float

    /// Android's lock bar: maximumDiameter 58 dp, inset 5 dp.
    public static let maximumDiameter: Float = 58, inset: Float = 5

    public init(width: Float, height: Float, maximumDiameter: Float = LockSliderGeometry.maximumDiameter,
                inset: Float = LockSliderGeometry.inset, rightToLeft: Bool = false) {
        diameter = Swift.max(0, Swift.min(Swift.min(height, maximumDiameter), width / 2))
        radius = Swift.max(0, diameter / 2 - inset)
        firstCenter = diameter / 2
        travel = Swift.max(0, width - diameter)
        self.width = width
        self.rightToLeft = rightToLeft
    }

    /// The thumb's centre, as an x coordinate from the bar's left edge.
    public func centerFor(_ position: Float) -> Float {
        let fromStart = firstCenter + travel * Swift.max(0, Swift.min(1, position))
        return rightToLeft ? width - fromStart : fromStart
    }

    /// The position a touch at x (from the bar's left edge) points at.
    public func positionFor(_ x: Float) -> Float {
        let fromStart = rightToLeft ? width - x : x
        return Swift.max(0, Swift.min(1, (fromStart - firstCenter) / Swift.max(1, travel)))
    }

    /// LockControl's release: the locked side when the finger lifts past the bar's middle (left to right layouts).
    public static func releaseLocks(x: Float, width: Float) -> Bool { x > width / 2 }
}

/// What the lock bar asks for, by gesture, as Android's LockControl: a tap anywhere asks for the other side
/// (performClick → apply(!shown)); a slide asks for the side the finger is released on, and only when that's the other
/// side (else the knob snaps back). Both then go through the same request (ControlPanel.lock: the gate and readback),
/// and neither asks for anything while a change waits, as LockTapQueue's one tap at a time.
public enum LockBarGesture {
    /// A tap: the other side, or nil when nothing may be asked now.
    public static func tap(_ bar: ControlPanel.LockBar) -> Bool? { bar.target }
    /// A slide released at x on a bar this wide: the other side when released past the middle toward it, else nil.
    public static func release(_ bar: ControlPanel.LockBar, x: Float, width: Float) -> Bool? {
        guard let target = bar.target else { return nil }
        return LockSliderGeometry.releaseLocks(x: x, width: width) == target ? target : nil
    }
    /// A drag gesture's end, judged from that gesture alone (nothing carries over from an earlier or cancelled one):
    /// a slide only if it went past the touch slop and more sideways than up or down (else it was a scroll, and asks
    /// for nothing), then release's rule.
    public static func dragEnd(_ bar: ControlPanel.LockBar, dx: Float, dy: Float, x: Float, width: Float) -> Bool? {
        dragEnd(bar, slid: false, dx: dx, dy: dy, x: x, width: width)
    }
    /// The same, for a gesture already known to have become a slide at some point (slid): Android's ACTION_UP applies
    /// any gesture whose dragging flag was set (apply(previewX > width/2)), so a slide that curves up or down before
    /// the finger lifts still asks for the side it ends on, rather than snapping back.
    public static func dragEnd(_ bar: ControlPanel.LockBar, slid: Bool, dx: Float, dy: Float, x: Float, width: Float) -> Bool? {
        if slid || becomesSlide(bar, dx: dx, dy: dy) { return release(bar, x: x, width: width) }
        return nil
    }
    /// Whether this point of a gesture makes it a slide (LockControl's ACTION_MOVE: past the touch slop and more
    /// sideways than up or down, while a tap may ask for something). Once true, it stays a slide until it ends.
    public static func becomesSlide(_ bar: ControlPanel.LockBar, dx: Float, dy: Float) -> Bool {
        var drag = LockDrag()
        drag.move(dx: dx, dy: dy, x: 0, geometry: LockSliderGeometry(width: 1, height: 0), bar: bar)
        return drag.dragging
    }
}

/// Whether the gesture in progress became a slide, for its release (Android's sticky dragging flag, read at ACTION_UP).
/// It only mirrors that gesture's own GestureState (LockDrag): the view calls follow on every change of it, so the
/// reset SwiftUI applies at the gesture's end or cancel clears it too, and nothing outlives the gesture.
public struct LockSlideMemory: Equatable, Sendable {
    public private(set) var slid = false
    public init() {}
    /// The gesture's state changed (a reset to LockDrag() at its end or a cancel forgets the slide).
    public mutating func follow(_ drag: LockDrag) { slid = drag.dragging }
    /// The release: a slide if the gesture's state says so now or did until its reset (whichever SwiftUI delivers
    /// first), else judged from the release alone (LockBarGesture.dragEnd).
    public func release(_ bar: ControlPanel.LockBar, live: LockDrag, dx: Float, dy: Float, x: Float, width: Float) -> Bool? {
        LockBarGesture.dragEnd(bar, slid: slid || live.dragging, dx: dx, dy: dy, x: x, width: width)
    }
}

/// One lock-bar gesture's drag, as LockControl.onTouchEvent's ACTION_MOVE: past the touch slop and more horizontal than
/// vertical, it becomes a slide and the knob follows the finger. A new value for every gesture (the view keeps it in
/// SwiftUI's GestureState, which an end or a cancel resets: Android's ACTION_CANCEL → settle), so the sideways rule is
/// judged afresh each time.
public struct LockDrag: Equatable, Sendable {
    /// Android's ViewConfiguration touch slop (8 dp).
    public static let touchSlop: Float = 8
    /// The knob's position while this gesture is a slide; nil until it is one (and for a scroll).
    public private(set) var position: Float?
    public init() {}
    public var dragging: Bool { position != nil }

    public mutating func move(dx: Float, dy: Float, x: Float, geometry: LockSliderGeometry, bar: ControlPanel.LockBar) {
        if position == nil {
            guard bar.target != nil, abs(dx) > LockDrag.touchSlop, abs(dx) > abs(dy) else { return }
        }
        position = geometry.positionFor(x)
    }
}
