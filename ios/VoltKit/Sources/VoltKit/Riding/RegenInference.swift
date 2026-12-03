// Port of RegenInference.java's live, past-only inference (RegenInference.Live), which riding mode uses for a scooter
// whose current has no sign (PowerSign): a reading can only be regen while the scooter is slowing, and regen raises the
// voltage where draw lowers it. Display only. The whole-ride form (wholeRide) isn't ported yet: only charts of saved
// rides use it.

public enum RegenInference {
    public enum Label: Sendable { case DRAW, REGEN, UNKNOWN }

    /// Thresholds of the inference; the defaults are the ones the measurement was made with.
    public struct Params: Sendable {
        public var minAmps = 1.5, restAmps = 1.0, minSpeedKmh = 3.0, minDecelKmhPerS = 0.5, tau = 0.5
        public var afterDrawAmps = 8.0, afterDrawTau = 0.7
        public var afterDrawMs: Int64 = 2500
        public var marginV = 0.25, massKg = 200.0, kineticSlackW = 80.0, drawLimitW = 1200.0
        public var defaultOhms = 0.08, minOhms = 0.02, maxOhms = 0.35
        public var learnAmps = 8.0
        public var learnSamples = 5
        public var restWindowMs: Int64 = 60000
        public var restSamples = 3
        public var pastDecelMs: Int64 = 2500, aroundDecelMs: Int64 = 2600
        public var extend = true
        public var extendMs: Int64 = 1600
        public init() {}
    }

    /// One power reading: its magnitude, the voltage and speed measured with it, and its run (segment).
    public struct Sample: Sendable {
        public let timeMs: Int64
        public let watts, volts, speedKmh: Double
        public let segment: Int
        public init(timeMs: Int64, watts: Double, volts: Double, speedKmh: Double, segment: Int = 0) {
            self.timeMs = timeMs; self.watts = Swift.abs(watts); self.volts = volts; self.speedKmh = speedKmh; self.segment = segment
        }
        var usable: Bool { watts.isFinite && volts.isFinite && speedKmh.isFinite && volts > 0 && speedKmh >= 0 }
        var amps: Double { watts / volts }
    }

    /// The past-only inference for live riding mode: a reading is labelled once, when it arrives.
    public final class Live {
        private let p: Params
        private var recent: [Sample] = []
        private var low: [Sample] = []
        private var ohms: [Double] = []
        private var previous: Sample?
        private var previousLabel = Label.UNKNOWN

        public init(_ p: Params = Params()) { self.p = p }

        public func accept(_ s: Sample) -> Label {
            if !s.usable { return .UNKNOWN }
            let sameRun = previous != nil && previous!.segment == s.segment
            if !sameRun { recent.removeAll() }
            let keep = Swift.max(p.pastDecelMs, 5000)
            while let first = recent.first, s.timeMs - first.timeMs > keep { recent.removeFirst() }
            while let first = low.first, s.timeMs - first.timeMs > p.restWindowMs { low.removeFirst() }
            let rest = RegenInference.median(low, p.restSamples)
            let decel = pastDecel(s)
            if !rest.isNaN && s.amps >= p.learnAmps && decel < 0 && ohms.count < 400 { ohms.append((rest - s.volts) / s.amps) }
            var afterDraw = false
            if let previous, previousLabel == .DRAW, previous.amps >= p.afterDrawAmps, s.timeMs - previous.timeMs <= p.afterDrawMs { afterDraw = true }
            var label = RegenInference.decide(s, decel, rest, RegenInference.resistance(ohms, p), afterDraw, p)
            if p.extend, label == .UNKNOWN, previousLabel == .REGEN, sameRun, s.timeMs - previous!.timeMs <= p.extendMs,
               s.amps >= p.minAmps, decel > 0, RegenInference.withinLimits(s, decel, p) { label = .REGEN }
            previous = s; previousLabel = label
            recent.append(s)
            if s.amps < p.restAmps { low.append(s) }
            return label
        }

        private func pastDecel(_ s: Sample) -> Double {
            var anchor: Sample?
            for r in recent where s.timeMs - r.timeMs <= p.pastDecelMs { anchor = r; break }
            guard let anchor, s.timeMs > anchor.timeMs else { return 0 }
            return (anchor.speedKmh - s.speedKmh) * 1000.0 / Double(s.timeMs - anchor.timeMs)
        }
    }

    static func decide(_ s: Sample, _ decel: Double, _ rest: Double, _ ohms: Double, _ afterDraw: Bool, _ p: Params) -> Label {
        if s.watts >= p.drawLimitW { return .DRAW }
        let amps = s.amps
        if decel <= 0 && amps >= p.minAmps { return .DRAW }
        if amps < p.minAmps || s.speedKmh < p.minSpeedKmh || decel < p.minDecelKmhPerS { return .UNKNOWN }
        if s.watts > kineticLimitW(s, decel, p) { return .DRAW }
        if rest.isNaN { return .UNKNOWN }
        let swing = 2 * amps * ohms
        let above = s.volts - rest + amps * ohms
        let bar = afterDraw ? p.afterDrawTau : p.tau
        if above / swing >= bar && above >= p.marginV { return .REGEN }
        return above < 0 ? .DRAW : .UNKNOWN
    }

    static func kineticLimitW(_ s: Sample, _ decel: Double, _ p: Params) -> Double {
        let mps = s.speedKmh / 3.6, decelMps = decel / 3.6
        return p.massKg * mps * decelMps + p.kineticSlackW
    }

    static func withinLimits(_ s: Sample, _ decel: Double, _ p: Params) -> Bool {
        s.speedKmh >= p.minSpeedKmh && s.watts <= kineticLimitW(s, decel, p)
    }

    /// The median of the newest `count` voltages (Java: values.get(size / 2) of the sorted list); NaN for none.
    static func median(_ low: [Sample], _ count: Int) -> Double {
        if low.isEmpty { return .nan }
        let values = low.suffix(count).map(\.volts).sorted()
        return values[values.count / 2]
    }

    static func resistance(_ samples: [Double], _ p: Params) -> Double {
        if samples.count < p.learnSamples { return p.defaultOhms }
        let sorted = samples.sorted()
        return Swift.max(p.minOhms, Swift.min(p.maxOhms, sorted[sorted.count / 2]))
    }
}
