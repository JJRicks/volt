// GaugeSmoother.java: riding mode's power bar and Halo's ring glide to each new reading.

import Foundation

/// Glides a bar, ring or trace end to each new reading with a critically damped spring, tuned to the reading's interval so
/// the motion is done before the next reading lands (riding-mode plan, "Smoothing to the polling rate").
///
/// It never overshoots and never extrapolates: the shown value always moves toward the latest real reading and stops
/// there. A retarget against the current motion starts from rest; a retarget along it keeps the speed, so a rising reading
/// doesn't stutter. The value is a closed-form function of time, so the frame rate doesn't change the motion.
public final class GaugeSmoother {
    /// The motion reaches 95 % of a step at this fraction of the source's interval.
    public static let SETTLE_FRACTION = 0.6
    /// (1 + x) e^-x = 0.05 for a critically damped spring from rest.
    private static let SETTLE_X = 4.7439
    /// A reading interval is never treated as shorter than this.
    public static let MIN_INTERVAL_MS: Int64 = 100

    private var isStarted = false
    private var x0 = 0.0, v0 = 0.0, goal = 0.0, rate = 0.0
    private var t0: Int64 = 0
    /// Time after t0 at which the curve reaches the target, or +infinity when it never crosses.
    private var crossS = Double.infinity

    public init() {}

    /// Spring rate (per second) for a source that updates every intervalMs.
    public static func omega(_ intervalMs: Int64) -> Double {
        let seconds: Double = SETTLE_FRACTION * Double(Swift.max(MIN_INTERVAL_MS, intervalMs)) / 1000.0
        return SETTLE_X / seconds
    }

    public var started: Bool { isStarted }
    public var target: Double { goal }

    /// Jumps to a value with no motion, for the first reading or after a reset.
    public func snap(_ value: Double, _ nowMs: Int64) {
        isStarted = true
        x0 = value; goal = value; v0 = 0; t0 = nowMs; crossS = .infinity
        rate = GaugeSmoother.omega(1000)
    }

    /// A new real reading. The first one snaps.
    public func setTarget(_ value: Double, _ intervalMs: Int64, _ nowMs: Int64) {
        if !value.isFinite { return }
        if !isStarted { snap(value, nowMs); return }
        let x = self.value(nowMs)
        var v = velocity(nowMs)
        let d = x - value
        // Moving away from the new reading would carry the gauge past where it has ever been asked to be.
        if d == 0 || v * d > 0 { v = 0 }
        x0 = x; v0 = v; goal = value; t0 = nowMs; rate = GaugeSmoother.omega(intervalMs)
        // e(t) = (d + c t) e^(-omega t) crosses zero at t = -d / c when that is in the future.
        let c: Double = v0 + rate * d
        crossS = c != 0 && -d / c > 0 ? -d / c : .infinity
        if d == 0 { crossS = 0 }
    }

    /// Follows a reading that can change sign and be corrected in place, such as power (Telemetry re-signs the latest
    /// current after a 0x79 reply but keeps its measurement time). A new reading glides there, and so does a correction of
    /// the latest one, so the gauge never keeps a sign the reading no longer has. A change of sign restarts from zero: the
    /// shown sign is always the latest reading's, and smoothing never shows draw while the reading is regen, or the other
    /// way round.
    ///
    /// - Parameter newReading: true for a new measurement; false for the latest one again, possibly corrected
    public func follow(_ value: Double, _ intervalMs: Int64, _ newReading: Bool, _ nowMs: Int64) {
        if !value.isFinite { return }
        if !isStarted { snap(value, nowMs); return }
        if !newReading && value == goal { return }
        if value * self.value(nowMs) < 0 { snap(0, nowMs) }
        setTarget(value, intervalMs, nowMs)
    }

    /// The value to draw at this time.
    public func value(_ nowMs: Int64) -> Double {
        if !isStarted { return .nan }
        let t: Double = Swift.max(0, Double(nowMs - t0) / 1000.0)
        if t >= crossS { return goal }
        let d: Double = x0 - goal
        let c: Double = v0 + rate * d
        return goal + (d + c * t) * exp(-rate * t)
    }

    /// Units per second at this time.
    public func velocity(_ nowMs: Int64) -> Double {
        if !isStarted { return 0 }
        let t: Double = Swift.max(0, Double(nowMs - t0) / 1000.0)
        if t >= crossS { return 0 }
        let d: Double = x0 - goal
        let c: Double = v0 + rate * d
        return (c - rate * (d + c * t)) * exp(-rate * t)
    }

    /// True once the remaining motion is below tolerance, so the view can stop animating.
    public func settled(_ nowMs: Int64, _ tolerance: Double) -> Bool {
        if !isStarted { return true }
        return Swift.abs(value(nowMs) - goal) <= tolerance && Swift.abs(velocity(nowMs)) <= tolerance * rate
    }
}
