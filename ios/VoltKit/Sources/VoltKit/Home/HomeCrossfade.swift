// Home's moment changes (CleanHomeScreen.show) and Android's motion curves (Motion.java). Any change between two of
// Clean Home's top-area moments, other than parked to charging and back, crossfades at Motion.CROSSFADE_MS (220 ms) on
// Motion's even fade curve FADE (PathInterpolator .4, 0, .6, 1): the moment arriving fades in from 0, the one leaving
// fades out from where it is, and any third one (a crossfade cut short) goes at once. Home's first show, and every change
// with animations off (Reduce Motion on the iPhone, Android's animator scale of 0), are instant. Parked to charging and
// back is "Plug in" (ChargeTransition), not a crossfade.
//
// Pure: the view gives it the times (ms on a steady clock, never the wall clock: a clock set back must not replay a
// finished crossfade, #776 r2) and reads the opacities.

import Foundation

/// Motion.java's curves: a cubic Bézier from (0, 0) to (1, 1) through two control points, as Android's PathInterpolator.
public struct MotionCurve: Equatable, Sendable {
    public let x1: Double, y1: Double, x2: Double, y2: Double
    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2 }

    /// Motion.STANDARD: a quick start that settles gently (.2, 0, 0, 1).
    public static let standard = MotionCurve(0.2, 0, 0, 1)
    /// Motion.FADE: even, gentle at both ends, for opacity (.4, 0, .6, 1).
    public static let fade = MotionCurve(0.4, 0, 0.6, 1)

    /// The eased value at time share t (0 to 1; outside, clamped).
    public func at(_ t: Double) -> Double {
        if !(t > 0) { return 0 }
        if t >= 1 { return 1 }
        // The curve's parameter u whose x is t (x is increasing in u for these curves): bisection, then the curve's y.
        var lo = 0.0, hi = 1.0, u = t
        for _ in 0..<48 {
            let x: Double = MotionCurve.bezier(u, x1, x2)
            if abs(x - t) < 1e-12 { break }
            if x < t { lo = u } else { hi = u }
            u = (lo + hi) / 2
        }
        return MotionCurve.bezier(u, y1, y2)
    }

    /// One coordinate of the curve at u, from 0 through p1 and p2 to 1.
    static func bezier(_ u: Double, _ p1: Double, _ p2: Double) -> Double {
        let v: Double = 1 - u
        let a: Double = 3 * v * v * u * p1
        let b: Double = 3 * v * u * u * p2
        return a + b + u * u * u
    }
}

/// Motion.java's durations (ms).
public enum MotionTiming {
    public static let EXIT_MS: Int64 = 150, ENTER_MS: Int64 = 260, CHANGE_MS: Int64 = 220, CROSSFADE_MS: Int64 = 220, PAGE_MS: Int64 = 280
}

/// One top area's crossfades over time (CleanHomeScreen.show and endCrossfade).
public struct HomeCrossfade: Equatable, Sendable {
    /// The moment shown (arriving, or at rest); nil before Home's first show.
    public private(set) var shown: HomeMoment.Moment?
    /// The moment fading out, while a crossfade runs.
    public private(set) var leaving: HomeMoment.Moment?
    /// When the crossfade began (ms), and the leaving moment's opacity then (a crossfade cut short leaves it part way).
    public private(set) var startMs: Int64 = 0
    public private(set) var leavingFrom: Double = 1

    public init() {}

    /// Whether a change from `previous` to `next` crossfades: neither Home's first show, nor parked to charging or back
    /// (Plug in's), nor with animations off.
    public static func crossfades(_ previous: HomeMoment.Moment?, _ next: HomeMoment.Moment, motion: Bool) -> Bool {
        guard let previous, previous != next, motion else { return false }
        return !plugIn(previous, next)
    }

    /// Parked to charging or back: ChargeTransition's change, never a crossfade.
    public static func plugIn(_ a: HomeMoment.Moment, _ b: HomeMoment.Moment) -> Bool {
        (a == .parked && b == .charging) || (a == .charging && b == .parked)
    }

    /// The top area shows `next` now (every draw passes it; only a change does anything).
    public mutating func show(_ next: HomeMoment.Moment, nowMs: Int64, motion: Bool) {
        guard next != shown else { return }
        let previous = shown
        // endCrossfade: a crossfade under way ends where it is; the moment that was arriving is the one leaving now.
        let from: Double = previous.map { opacity($0, nowMs: nowMs) } ?? 1
        shown = next
        if HomeCrossfade.crossfades(previous, next, motion: motion) {
            leaving = previous
            leavingFrom = from
            startMs = nowMs
        } else {
            leaving = nil
        }
    }

    /// A crossfade that has ended lets its leaving moment go (#776 r2): nothing can bring it back.
    public mutating func finish(_ nowMs: Int64) {
        if leaving != nil && progress(nowMs) >= 1 { leaving = nil }
    }

    /// The crossfade's progress at nowMs, 0 to 1 (1 at rest).
    public func progress(_ nowMs: Int64) -> Double {
        guard leaving != nil else { return 1 }
        let t = Double(nowMs - startMs) / Double(MotionTiming.CROSSFADE_MS)
        return Swift.max(0, Swift.min(1, t))
    }

    /// Whether a crossfade is still running at nowMs (the top area takes no touches meanwhile).
    public func running(_ nowMs: Int64) -> Bool { leaving != nil && progress(nowMs) < 1 }

    /// A moment's opacity at nowMs: the one shown fades in on FADE, the one leaving fades out on it from where it was,
    /// any other is gone.
    public func opacity(_ moment: HomeMoment.Moment, nowMs: Int64) -> Double {
        let p = progress(nowMs)
        if moment == shown { return leaving == nil ? 1 : MotionCurve.fade.at(p) }
        if moment == leaving && p < 1 { return leavingFrom * (1 - MotionCurve.fade.at(p)) }
        return 0
    }

    /// The moment leaving, while it still shows at nowMs.
    public func leavingNow(_ nowMs: Int64) -> HomeMoment.Moment? { running(nowMs) ? leaving : nil }
}
