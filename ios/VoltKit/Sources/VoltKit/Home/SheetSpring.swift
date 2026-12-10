// How Widgets Home's All sheet moves once a finger lets go (SheetSpring.java, the owner's request on the dock, Nov 15):
// the damped spring it settles with, the decision whether it opens or closes, and the rubber band past fully open. The
// numbers are Android's, in points where Android has dp (1 pt for 1 dp, as everywhere in the port).
//
// Positions are the sheet's offset in points below fully open: 0 is open, travel (how far the sheet's top moves between
// the dock and open) is closed, and a negative offset is past open (the bounce, or a drag upward). Velocities are pt/s,
// positive downward (closing). Times are seconds of the spring's own clock; the iPhone runs that clock on the display's
// frames, and with Reduce Motion on every settle jumps to its end (as Android's with its animations off).

import Foundation

public enum SheetSpring {
    /// Opening: a little under critical damping (0.75), so a sheet released from rest passes open once by about 3% of the
    /// way it still had to go and comes back with a second ripple of under 0.1%. 18 rad/s: open in about 0.2 s, the
    /// bounce's peak at about 0.25 s, at rest (within half a point) at about 0.5 s.
    public static let OPEN_DAMPING = 0.75, OPEN_STIFFNESS = 18.0
    /// Closing and snapping back: critically damped (no bounce), aimed past closed by 5% of the way it has to go, so it
    /// arrives in a finite time; from rest every close takes about 0.3 s.
    public static let CLOSE_DAMPING = 1.0, CLOSE_STIFFNESS = 16.0, CLOSE_PAST = 0.05
    /// The commit point ("V1"): a quarter of the travel from where the drag started (closed or open).
    public static let COMMIT = 0.25
    /// A fling: this fast (pt/s) toward open or closed decides alone, wherever the sheet is.
    public static let FLING_PT = 700.0
    /// Android's minimum fling speed (ViewConfiguration: 50 dp/s) and touch slop (8 dp), in points.
    public static let MIN_FLING_PT = 50.0, SLOP_PT = 8.0
    /// A quick flick: a gesture this short (ms, finger down to up) still moving toward open or closed at least at the
    /// minimum fling speed decides too, so a flick that lifts right after the swipe is recognised still opens the sheet.
    public static let QUICK_MS: Int64 = 250
    /// The most the sheet ever goes past open (pt): the bounce and the rubber band.
    public static let CAP_PT = 18.0
    /// Past open, a drag moves the sheet about a third as far as the finger (then less, toward the cap).
    public static let BAND = 1.0 / 3
    /// At rest: the spring has settled when it stays within this (pt) of its end.
    public static let REST_PT = 0.5
    /// The longest a settle runs (s), whatever it is handed.
    public static let LONGEST = 1.2

    /// A damped spring (damping ratio 0 < damping <= 1, natural frequency stiffness in rad/s) from x0 and v0 toward 0.
    public struct Spring: Equatable, Sendable {
        public let damping: Double, stiffness: Double

        /// Nil for an overdamped spring or one without stiffness (Android throws).
        public init?(damping: Double, stiffness: Double) {
            guard damping > 0, damping <= 1, stiffness > 0 else { return nil }
            self.damping = damping
            self.stiffness = stiffness
        }

        /// The position t seconds after starting at x0 with velocity v0 (the rest position is 0).
        public func position(_ x0: Double, _ v0: Double, _ t: Double) -> Double {
            let w = stiffness
            let decay: Double = exp(-damping * w * t)
            if damping >= 1 { return (x0 + (v0 + w * x0) * t) * decay }
            let wd: Double = w * (1 - damping * damping).squareRoot()
            let b: Double = (v0 + damping * w * x0) / wd
            return decay * (x0 * cos(wd * t) + b * sin(wd * t))
        }

        /// The velocity at t.
        public func velocity(_ x0: Double, _ v0: Double, _ t: Double) -> Double {
            let w = stiffness
            let decay: Double = exp(-damping * w * t)
            if damping >= 1 {
                let c: Double = v0 + w * x0
                return (c - w * (x0 + c * t)) * decay
            }
            let wd: Double = w * (1 - damping * damping).squareRoot()
            let b: Double = (v0 + damping * w * x0) / wd
            let c: Double = cos(wd * t), s: Double = sin(wd * t)
            let along: Double = -damping * w * (x0 * c + b * s)
            return decay * (along + wd * (b * c - x0 * s))
        }

        /// The time after which the position stays within tolerance of rest (0 when it starts there), at most LONGEST.
        public func settle(_ x0: Double, _ v0: Double, _ tolerance: Double) -> Double {
            let w = stiffness
            if damping < 1 {
                // The envelope: the position never exceeds it, and it only shrinks.
                let wd: Double = w * (1 - damping * damping).squareRoot()
                let b: Double = (v0 + damping * w * x0) / wd
                let amplitude: Double = (x0 * x0 + b * b).squareRoot()
                return amplitude <= tolerance ? 0 : min(LONGEST, log(amplitude / tolerance) / (damping * w))
            }
            // Critically damped: |x| <= (|x0| + |v0 + w x0| t) e^-wt, which rises at most once and then only falls.
            let c: Double = abs(v0 + w * x0), a: Double = abs(x0)
            var last = 0.0, t = 0.0
            while t <= LONGEST {
                if (a + c * t) * exp(-w * t) > tolerance { last = t + 0.001 }
                t += 0.001
            }
            return min(LONGEST, last)
        }
    }

    public static let OPENING = Spring(damping: OPEN_DAMPING, stiffness: OPEN_STIFFNESS)!
    public static let CLOSING = Spring(damping: CLOSE_DAMPING, stiffness: CLOSE_STIFFNESS)!

    /// The release decision: true opens the sheet. startedOpen: the drag began on the open sheet (else it pulled the
    /// sheet up from the dock). offset and travel: where the sheet is and its full travel. velocity: the finger's,
    /// downward positive. gestureMs: finger down to up (-1: settled by position, a cancel). A fling decides first, then a
    /// quick flick, then the position: from the dock it opens once a quarter shows; from open it closes once it went a
    /// quarter of the way down.
    public static func opens(startedOpen: Bool, offset: Double, travel: Double, velocity: Double, fling: Double,
                             minFling: Double, gestureMs: Int64) -> Bool {
        if velocity <= -fling { return true }
        if velocity >= fling { return false }
        if gestureMs >= 0 && gestureMs <= QUICK_MS {
            if velocity <= -minFling { return true }
            if velocity >= minFling { return false }
        }
        guard travel > 0 else { return startedOpen }
        let shown: Double = 1 - offset / travel
        return startedOpen ? shown > 1 - COMMIT : shown >= COMMIT
    }

    /// The release decision for a sheet a finger caught while it settled: true opens it. closing: it was settling closed
    /// when caught (else open). caughtAt: its offset then; offset: where it is now; moved: how far the finger went toward
    /// open since the catch (up positive), before the rubber band. A fling or a quick flick decides first; otherwise the
    /// settle it was on carries on unless the finger moved against it by a quarter of the travel, or took the sheet all
    /// the way to the other end (only when the catch began short of that end), so a plain tap changes nothing.
    public static func caughtOpens(closing: Bool, caughtAt: Double, offset: Double, moved: Double, travel: Double,
                                   velocity: Double, fling: Double, minFling: Double, gestureMs: Int64) -> Bool {
        if velocity <= -fling { return true }
        if velocity >= fling { return false }
        if gestureMs >= 0 && gestureMs <= QUICK_MS {
            if velocity <= -minFling { return true }
            if velocity >= minFling { return false }
        }
        guard travel > 0 else { return !closing }
        let up: Double = moved / travel
        if closing { return up >= COMMIT || (offset <= 0 && caughtAt > 0) }
        return -up < COMMIT && (offset < travel || caughtAt >= travel)
    }

    // MARK: Past open: the rubber band while dragging, the soft limit on the bounce

    /// Where the sheet shows for a drag whose finger would put it at raw: 1:1 between open and closed, never below closed,
    /// and past open a third of the finger's travel, easing toward cap (never past it).
    public static func dragged(_ raw: Double, travel: Double, cap: Double) -> Double {
        if raw >= 0 { return min(raw, max(0, travel)) }
        return -cap * tanh(-raw * BAND / cap)
    }

    /// The finger position (raw) that shows the sheet at offset: dragged's inverse, so a drag starts where a settle was.
    public static func undragged(_ offset: Double, cap: Double) -> Double {
        if offset >= 0 { return offset }
        return -atanh(min(-offset / cap, 0.999)) * cap / BAND
    }

    /// How fast the sheet moves for a finger at raw moving at 1 pt/s: 1 on the way, under a third past open.
    public static func dragSlope(_ raw: Double, cap: Double) -> Double {
        if raw >= 0 { return 1 }
        let t: Double = tanh(-raw * BAND / cap)
        return BAND * (1 - t * t)
    }

    /// The bounce's soft limit: a spring position past open (negative) shows eased toward cap, with no kink at open.
    public static func capped(_ x: Double, cap: Double) -> Double { x >= 0 ? x : cap * tanh(x / cap) }

    // MARK: A settle

    /// One settle after a release (or a tap): the sheet's offset over time, to open or to closed.
    public struct Plan: Equatable, Sendable {
        public let open: Bool
        let spring: Spring
        /// The spring's own start (opening: before the soft limit) and target.
        let x0: Double, v0: Double, target: Double, travel: Double, cap: Double
        /// How long it runs (s). Closing: until the sheet is wholly at closed.
        public let seconds: Double

        /// To open from offset (past open when negative) moving at velocity, with the travel, the bounce's cap and the
        /// rest tolerance. The hand-off keeps both the position and the velocity.
        public static func open(offset: Double, velocity: Double, travel: Double, cap: Double, tolerance: Double) -> Plan {
            var x0 = offset, v0 = velocity
            if offset < 0 {
                // Undo the soft limit, so the spring starts where the sheet shows and as fast as it moves.
                let c: Double = min(-offset / cap, 0.999)
                x0 = -atanh(c) * cap
                v0 = velocity / (1 - c * c)
            }
            let spring = opening(x0, v0, cap)
            return Plan(open: true, spring: spring, x0: x0, v0: v0, target: 0, travel: travel, cap: cap,
                        seconds: spring.settle(x0, v0, tolerance))
        }

        /// The opening spring for this start: OPENING, unless the finger flung it so hard that it would pass open by more
        /// than twice the cap; then just enough more damping (up to critical) to keep it there.
        static func opening(_ x0: Double, _ v0: Double, _ cap: Double) -> Spring {
            var damping = OPEN_DAMPING
            while damping < 1 {
                let spring = damping == OPEN_DAMPING ? OPENING : Spring(damping: damping, stiffness: OPEN_STIFFNESS)!
                var past = 0.0, t = 0.0
                while t <= LONGEST {
                    past = min(past, spring.position(x0, v0, t))
                    t += 0.002
                }
                if past >= -2 * cap { return spring }
                damping += 0.025
            }
            return Spring(damping: 1, stiffness: OPEN_STIFFNESS)!
        }

        /// To closed from offset moving at velocity: critically damped toward a little past closed, ending once there.
        public static func close(offset: Double, velocity: Double, travel: Double) -> Plan {
            let target: Double = max(0, travel) + max(1, CLOSE_PAST * (travel - offset))
            let x0: Double = offset - target
            var seconds = LONGEST
            if offset >= travel {
                seconds = 0
            } else {
                var t = 0.001
                while t <= LONGEST {
                    if CLOSING.position(x0, velocity, t) + target >= travel { seconds = t; break }
                    t += 0.001
                }
            }
            return Plan(open: false, spring: CLOSING, x0: x0, v0: velocity, target: target, travel: travel,
                        cap: max(0, travel), seconds: seconds)
        }

        /// The sheet's offset t seconds in (at the end: exactly open, or closed).
        public func offset(_ t: Double) -> Double {
            if t >= seconds { return open ? 0 : travel }
            if open { return SheetSpring.capped(spring.position(x0, v0, t), cap: cap) }
            return target + spring.position(x0, v0, t)
        }

        /// The sheet's velocity at t (pt/s downward), for a hand-off when the settle is restarted.
        public func velocity(_ t: Double) -> Double {
            if t >= seconds { return 0 }
            if !open { return spring.velocity(x0, v0, t) }
            let x: Double = spring.position(x0, v0, t), v: Double = spring.velocity(x0, v0, t)
            if x >= 0 { return v }
            let c: Double = tanh(x / cap)
            return v * (1 - c * c)
        }

        public var millis: Int64 { Int64((seconds * 1000).rounded()) }
    }
}
