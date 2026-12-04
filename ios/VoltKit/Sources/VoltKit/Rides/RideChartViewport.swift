// The full chart's view state (RideChartView.State and its gestures): the visible span of the ride's timeline, pinch
// zoom about a focus, pan, fit, and the inspected time stepping across real samples only. View state only: the
// recorded values are RideChartData's. Android's limits: the span never narrower than a second (or the whole ride, when
// shorter), never wider than the ride, always inside it.
import Foundation

public struct RideChartViewport: Equatable, Sendable {
    public private(set) var duration: Double
    public private(set) var from: Double
    public private(set) var to: Double
    /// The inspected time (a sample's own time once stepped), or NaN for none.
    public var inspectedTime: Double

    public init(duration: Double) {
        self.duration = Swift.max(1, duration); from = 0; to = self.duration; inspectedTime = .nan
    }
    /// RideChartView.State: restored as it was (then clamped to the ride).
    public init(duration: Double, from: Double, to: Double, inspectedTime: Double) {
        self.init(duration: duration)
        self.from = from; self.to = to; self.inspectedTime = inspectedTime
        clamp()
    }
    public static func == (a: RideChartViewport, b: RideChartViewport) -> Bool {
        a.duration == b.duration && a.from == b.from && a.to == b.to
            && (a.inspectedTime == b.inspectedTime || (a.inspectedTime.isNaN && b.inspectedTime.isNaN))
    }

    /// RideChartView.set: new data whose timeline ends at `end` (the full ride replacing its preview). A viewport not yet
    /// sized takes the whole ride; any other keeps its span, held inside the new timeline, so the ride's last samples
    /// can be panned to (#797 r1). The inspected time stays, held to the ride.
    public mutating func setDuration(_ end: Double) {
        let reset = duration <= 1
        duration = Swift.max(1, end)
        if reset { from = 0; to = duration } else { clamp() }
        if inspectedTime.isFinite { inspectedTime = Swift.min(inspectedTime, duration) }
    }

    /// Fit: the whole ride (a double tap, or Fit ride).
    public mutating func reset() { from = 0; to = duration }

    /// Pinch by `amount` (above 1 zooms in) about `fraction` of the plot's width (0 left, 1 right).
    public mutating func zoom(_ amount: Double, focus fraction: Double) {
        guard amount > 0, amount.isFinite else { return }
        let f = Swift.max(0, Swift.min(1, fraction))
        let anchor = from + f * (to - from)
        let range = Swift.max(Swift.min(duration, 1000), Swift.min(duration, (to - from) / amount))
        from = anchor - range * f; to = from + range
        clamp()
    }
    /// The zoom buttons and VoiceOver's actions: about the middle.
    public mutating func zoomBy(_ amount: Double) { zoom(amount, focus: 0.5) }

    /// A drag of `fraction` of the plot's width (positive: the finger moved right, earlier time comes in).
    public mutating func pan(_ fraction: Double) {
        let delta = -fraction * (to - from)
        from += delta; to += delta
        clamp()
    }

    private mutating func clamp() {
        let range = Swift.min(duration, Swift.max(1, to - from))
        from = Swift.max(0, Swift.min(from, duration - range))
        to = from + range
    }

    /// A touch at `fraction` of the plot's width inspects that time (the readout then shows each series' nearest real
    /// sample at or before it, RideChartData.sampleAt).
    public mutating func inspect(at fraction: Double) {
        inspectedTime = from + Swift.max(0, Swift.min(1, fraction)) * (to - from)
    }

    /// The next (or previous) time any of the series has a real sample: missing values and repeated times never trap
    /// it, and a gap is never interpolated. Moves the span to keep it in view. False when there is none.
    @discardableResult
    public mutating func step(forward: Bool, _ series: [RideChartData.Series]) -> Bool {
        let anchor = inspectedTime.isFinite ? inspectedTime : (forward ? -Double.infinity : Double.infinity)
        var result = Double.nan
        for s in series {
            for v in s.values {
                guard v.time >= 0, let value = v.value, value.isFinite else { continue }
                let t = Double(v.time)
                if forward ? t <= anchor : t >= anchor { continue }
                if !result.isFinite || (forward ? t < result : t > result) { result = t }
            }
        }
        guard result.isFinite else { return false }
        inspectedTime = result
        if result < from || result > to {
            let range = to - from
            from = result - range / 2; to = from + range
            clamp()
        }
        return true
    }
}
