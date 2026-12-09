// Port of RidingSpeed.java: Max and Avg for one open riding mode, clock-free. Avg is time-weighted over the intervals the
// scooter was moving, each interval's speed the mean of its two ends; an interval only counts from opening on, and a gap
// in the readings is not moving time, nor is the time across a new connection.
import Foundation

public final class RidingSpeed: @unchecked Sendable {
    /// Max and Avg's moving line, km/h.
    public static let MOVING_KMH = 1.0
    static let STATE_LENGTH = 7
    public let openedMs: Int64
    private let lock = NSLock()
    private var seen = false
    private var topKmh = 0.0, movingMs = 0.0, movingKmhMs = 0.0, lastKmh = 0.0
    private var lastMs: Int64 = -1
    private var unanchored = false
    private var intervalMs = Double(RidingValues.RIDE_NOMINAL_MS)

    public init(openedMs: Int64) { self.openedMs = openedMs }

    /// Carries on from state(); saved is ignored unless it has that shape, and a time from a later boot is no baseline.
    public convenience init(openedMs: Int64, saved: [Double]?, nowMs: Int64) {
        self.init(openedMs: openedMs)
        guard let saved, saved.count == RidingSpeed.STATE_LENGTH else { return }
        seen = saved[0] != 0
        topKmh = saved[1]; movingMs = saved[2]; movingKmhMs = saved[3]
        lastMs = RidingSpeed.javaLong(saved[4])
        lastKmh = saved[5]; intervalMs = saved[6]
        if lastMs > nowMs { lastMs = -1 }
    }
    /// Java's (long) cast of a double: truncation, NaN to 0, saturating.
    static func javaLong(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        if x >= 9.223372036854775807e18 { return Int64.max }
        if x <= -9.223372036854775808e18 { return Int64.min }
        return Int64(x)
    }

    /// Saved without the last time once unanchored: a restored collector has no repeats to spot.
    public func state() -> [Double] {
        lock.lock(); defer { lock.unlock() }
        return [seen ? 1 : 0, topKmh, movingMs, movingKmhMs, unanchored ? -1 : Double(lastMs), lastKmh, intervalMs]
    }

    /// A new connection: Max and Avg stand, and the next reading starts a new interval however soon it comes.
    public func connectionReset() { lock.lock(); unanchored = lastMs >= 0; lock.unlock() }

    /// One speed reading and when it was measured.
    public func accept(_ kmh: Double, _ atMs: Int64) {
        lock.lock(); defer { lock.unlock() }
        if !kmh.isFinite || atMs < 0 || atMs <= lastMs { return }
        let previousMs = lastMs, previousKmh = lastKmh
        let first = previousMs < 0 || unanchored
        unanchored = false
        seen = true
        lastMs = atMs; lastKmh = kmh
        if kmh >= RidingSpeed.MOVING_KMH { topKmh = Swift.max(topKmh, kmh) }
        if first { return }
        let stepMs = atMs - previousMs
        let gapLimit = Double(RidingValues.GAP_INTERVALS) * intervalMs
        let joined = Double(stepMs) <= Swift.max(Double(RidingValues.MIN_GAP_MS), gapLimit)
        if Double(stepMs) <= gapLimit {
            let ema = intervalMs * (1 - RidingValues.EMA_ALPHA) + Double(stepMs) * RidingValues.EMA_ALPHA
            intervalMs = RidingValues.clampInterval(ema)
        }
        let startMs = Swift.max(previousMs, openedMs)
        if !joined || atMs <= startMs { return }
        let startKmh = previousKmh + (kmh - previousKmh) * Double(startMs - previousMs) / Double(stepMs)
        if startKmh < RidingSpeed.MOVING_KMH && kmh < RidingSpeed.MOVING_KMH { return }
        movingMs += Double(atMs - startMs)
        movingKmhMs += (startKmh + kmh) / 2 * Double(atMs - startMs)
    }

    /// A faster live reading a later push agreed with (FastSpeedReads.top): it raises Max only. Nothing else (the average,
    /// the moving time) takes it; before the first pushed reading it is ignored.
    public func top(_ kmh: Double) {
        lock.lock(); defer { lock.unlock() }
        if seen && kmh.isFinite && kmh >= RidingSpeed.MOVING_KMH { topKmh = Swift.max(topKmh, kmh) }
    }

    /// Top speed since opening: nil before the first speed reading, then 0 until something has moved.
    public func maxKmh() -> Double? { lock.lock(); defer { lock.unlock() }; return seen ? topKmh : nil }

    /// Moving average since opening (see the Java).
    public func averageKmh() -> Double? {
        lock.lock(); defer { lock.unlock() }
        if !seen { return nil }
        if movingMs > 0 { return movingKmhMs / movingMs }
        return topKmh > 0 ? nil : 0
    }
}
