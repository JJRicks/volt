// Port of ChargeCurrentAverage.java (iavg-v1): the charging current every time estimate divides by, the time-weighted
// mean of the last minute of one charge's readings; a real change (a step of STEP_A and STEP_FRACTION) starts it again.
import Foundation

public final class ChargeCurrentAverage {
    public static let WINDOW_MS: Int64 = 60_000
    public static let STEP_A = 0.1, STEP_FRACTION = 0.05
    static let CAPACITY = 64

    private var profile: String?
    private var times = [Int64](repeating: 0, count: ChargeCurrentAverage.CAPACITY)
    private var amps = [Double](repeating: 0, count: ChargeCurrentAverage.CAPACITY)
    private var first = 0, count = 0

    public init() {}

    public func reset() { profile = nil; first = 0; count = 0 }

    /// One battery read (see the Java): a reading already held (same frameMs) changes nothing.
    public func observe(_ profile: String?, _ charging: Bool?, _ current: Double?, _ frameMs: Int64) {
        guard let profile, !profile.isEmpty, let charging else { return }
        if profile != self.profile { reset(); self.profile = profile }
        if !charging { first = 0; count = 0; return }
        guard let current, current.isFinite, frameMs > 0 else { return }
        let value = abs(current)
        if count > 0 {
            let newest = times[index(count - 1)]
            if frameMs == newest { return }
            if frameMs < newest || frameMs - newest > Self.WINDOW_MS { first = 0; count = 0 }
        }
        if count > 0 {
            let mean = self.mean()
            if abs(value - mean) >= Self.STEP_A && abs(value - mean) >= Self.STEP_FRACTION * mean { first = 0; count = 0 }
        }
        if count == Self.CAPACITY { first = index(1); count -= 1 }
        times[index(count)] = frameMs
        amps[index(count)] = value
        count += 1
        while count > 2 && frameMs - times[index(1)] >= Self.WINDOW_MS { first = index(1); count -= 1 }
    }

    /// The current an estimate uses for this reading: the mean where this is the newest reading held, else current itself.
    public func steady(_ profile: String?, _ current: ChargingEstimate.Value?, _ nowMs: Int64) -> ChargingEstimate.Value? {
        guard let current, let number = current.number, current.fresh, number.isFinite, count > 0,
              let profile, profile == self.profile else { return current }
        let newest = index(count - 1)
        if abs(number) != amps[newest] || nowMs < times[newest] || nowMs - times[newest] > Self.WINDOW_MS { return current }
        return ChargingEstimate.Value(Double(signOf: number, magnitudeOf: mean()), true, current.observedMs)
    }

    /// How many readings the mean holds now (tests and diagnostics).
    func held() -> Int { count }

    private func mean() -> Double {
        let last = index(count - 1)
        if count == 1 { return amps[last] }
        let end = times[last], start = max(times[first], end - Self.WINDOW_MS)
        var area = 0.0
        for i in 1..<count {
            var t0 = times[index(i - 1)]
            let t1 = times[index(i)]
            var a0 = amps[index(i - 1)]
            let a1 = amps[index(i)]
            if t1 <= start { continue }
            if t0 < start { a0 += (a1 - a0) * Double(start - t0) / Double(t1 - t0); t0 = start }
            area += Double(t1 - t0) * (a0 + a1) / 2
        }
        return end > start ? area / Double(end - start) : amps[last]
    }

    private func index(_ i: Int) -> Int { (first + i) % Self.CAPACITY }
}
