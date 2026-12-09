// The dock turning into its All sheet (SheetMorph.java, the owner's request of Nov 15: "it should move the actual
// dock"): a container transform. One surface is the dock at rest and the open sheet at the other end; the iPhone draws it
// from these numbers on every frame of a pull, a drag or a settle.
//
// Progress comes from the sheet's own spring position (SheetSpring's offset, points below open): 0 is the dock, 1 is
// open, above 1 the bounce or the rubber band past open. On the way the surface's top edge is the sheet's top, 1:1 with
// the finger and the spring; its sides, bottom, corner radii, fill, outline and shadow ease from the dock's to the open
// sheet's along Motion.STANDARD of the progress (past open they stay the sheet's, the bottom riding up with the bounce);
// the dock's buttons fade out where they are by BUTTONS_GONE, and the sheet's handle, title and list fade in from
// CONTENT_FROM to open, settling up by LIFT_PT as they come, so the two never show at once.

import Foundation

public enum SheetMorph {
    /// The dock's buttons are gone by here (progress).
    public static let BUTTONS_GONE = 0.25
    /// The sheet's content starts to show here (progress), and is fully shown at open.
    public static let CONTENT_FROM = 0.35
    /// The sheet's content arrives this far (pt) below its place and settles up into it.
    public static let LIFT_PT = 8.0
    /// The sheet's rows take touches (and VoiceOver) from this content opacity, or once open (DragSheet.READABLE).
    public static let READABLE = 0.5

    /// A surface: its edges, its corner radii (top left, top right, bottom right, bottom left), fill and outline colours
    /// (ARGB), outline width and shadow strength (Android's elevation; the iPhone scales its dock's shadow by it).
    public struct Box: Equatable, Sendable {
        public var left: Double, top: Double, right: Double, bottom: Double
        public var radii: [Double]
        public var fill: UInt32, stroke: UInt32
        public var strokeWidth: Double, elevation: Double

        public init(left: Double, top: Double, right: Double, bottom: Double, radii: [Double], fill: UInt32, stroke: UInt32,
                    strokeWidth: Double, elevation: Double) {
            precondition(radii.count == 4, "four corner radii")
            self.left = left; self.top = top; self.right = right; self.bottom = bottom
            self.radii = radii; self.fill = fill; self.stroke = stroke; self.strokeWidth = strokeWidth; self.elevation = elevation
        }

        public var width: Double { right - left }
        public var height: Double { bottom - top }

        /// The same surface moved down by dy.
        public func shifted(_ dy: Double) -> Box {
            Box(left: left, top: top + dy, right: right, bottom: bottom + dy, radii: radii, fill: fill, stroke: stroke,
                strokeWidth: strokeWidth, elevation: elevation)
        }
    }

    /// How far from the dock (0) to open (1) a sheet offset below open is, over travel (the dock's top less open's).
    public static func progress(_ offset: Double, travel: Double) -> Double {
        guard travel > 0 else { return 1 }
        return 1 - offset / travel
    }

    /// The surface at offset (travel at the dock, negative past open), between the dock's surface and the open sheet's.
    /// travel is dock.top - open.top, so the top edge runs 1:1 from one to the other.
    public static func at(dock: Box, open: Box, offset: Double, travel: Double) -> Box {
        let p = progress(offset, travel: travel)
        let e = ease(p)
        let past: Double = min(0, offset)
        var radii = [Double](repeating: 0, count: 4)
        for i in 0..<4 { radii[i] = lerp(dock.radii[i], open.radii[i], e) }
        let top: Double = offset >= travel ? dock.top : open.top + offset
        let bottom: Double = lerp(dock.bottom, open.bottom, e) + past
        return Box(left: lerp(dock.left, open.left, e), top: top, right: lerp(dock.right, open.right, e), bottom: bottom,
                   radii: radii, fill: mix(dock.fill, open.fill, e), stroke: mix(dock.stroke, open.stroke, e),
                   strokeWidth: lerp(dock.strokeWidth, open.strokeWidth, e), elevation: lerp(dock.elevation, open.elevation, e))
    }

    /// The dock's buttons' opacity at progress p: 1 at the dock, fading out (ease-in) to 0 at BUTTONS_GONE.
    public static func buttons(_ p: Double) -> Double {
        if p <= 0 { return 1 }
        if p >= BUTTONS_GONE { return 0 }
        return 1 - FADE_OUT.at(p / BUTTONS_GONE)
    }

    /// The sheet's content's opacity at progress p: 0 up to CONTENT_FROM, then easing in (ease-out) to 1 at open.
    public static func content(_ p: Double) -> Double {
        if p <= CONTENT_FROM { return 0 }
        if p >= 1 { return 1 }
        return FADE_IN.at((p - CONTENT_FROM) / (1 - CONTENT_FROM))
    }

    /// How far below its place the sheet's content shows at progress p: lift up to CONTENT_FROM, 0 at open and past it.
    public static func lift(_ p: Double, lift: Double) -> Double {
        if p >= 1 { return 0 }
        if p <= CONTENT_FROM { return lift }
        return lift * (1 - STANDARD.at((p - CONTENT_FROM) / (1 - CONTENT_FROM)))
    }

    /// The shape's easing of progress p (clamped to 0..1): Motion.STANDARD's curve.
    public static func ease(_ p: Double) -> Double {
        if !(p > 0) { return 0 }
        if p >= 1 { return 1 }
        return STANDARD.at(p)
    }

    public static func lerp(_ from: Double, _ to: Double, _ t: Double) -> Double {
        t <= 0 ? from : t >= 1 ? to : from + (to - from) * t
    }

    /// from blended toward to by t (0..1), each ARGB channel.
    public static func mix(_ from: UInt32, _ to: UInt32, _ t: Double) -> UInt32 {
        if t <= 0 { return from }
        if t >= 1 { return to }
        var out: UInt32 = 0
        for shift: UInt32 in [0, 8, 16, 24] {
            let a = Double((from >> shift) & 255), b = Double((to >> shift) & 255)
            let channel = UInt32(Int((a + (b - a) * t).rounded(.toNearestOrAwayFromZero)) & 255)
            out |= channel << shift
        }
        return out
    }

    /// Motion.STANDARD (.2, 0, 0, 1); the fades' ease-in (.4, 0, 1, 1) and ease-out (0, 0, .2, 1), Motion's FADE_OUT and FADE_IN.
    public static let STANDARD = MotionCurve.standard, FADE_OUT = MotionCurve(0.4, 0, 1, 1), FADE_IN = MotionCurve(0, 0, 0.2, 1)

    /// One frame of the morph: the surface, the dock's buttons' and the sheet's content's opacities, how far the content
    /// shows below its open place (the offset plus its lift), and how much of the sheet shows (the dim's share).
    public struct Frame: Equatable, Sendable {
        public var box: Box
        public var buttons: Double, content: Double, panelY: Double, showing: Double
    }

    /// The frame at offset: the dock exactly until the travel is known, then the morph.
    public static func frame(dock: Box, open: Box?, offset: Double, travel: Double, lift liftPt: Double) -> Frame {
        guard let open, travel > 0 else { return Frame(box: dock, buttons: 1, content: 0, panelY: 100_000, showing: 0) }
        let p = progress(offset, travel: travel)
        return Frame(box: at(dock: dock, open: open, offset: offset, travel: travel), buttons: buttons(p), content: content(p),
                     panelY: offset + lift(p, lift: liftPt), showing: max(0, min(1, p)))
    }
}
