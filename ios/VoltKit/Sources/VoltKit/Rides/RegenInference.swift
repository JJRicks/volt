// Port of RegenInference.java's whole-ride labelling: on a scooter whose current has no sign (the GT3 Max), which
// samples were braking (regen), from the voltage against the battery's resting voltage and the slowing that braking
// needs. The ride chart plots those below zero and marks Power's direction as unconfirmed (RideChartData.build with
// inferRegen). Stored values never change. Golden cases: ride-history-v1.json "regen" and each ride's "power".
import Foundation

enum RegenInference {
    enum Label: String { case DRAW, REGEN, UNKNOWN }

    struct Params {
        var minAmps = 1.5, restAmps = 1.0, minSpeedKmh = 3.0, minDecelKmhPerS = 0.5, tau = 0.5
        var afterDrawAmps = 8.0, afterDrawTau = 0.7
        var afterDrawMs: Int64 = 2_500
        var marginV = 0.25, massKg = 200.0, kineticSlackW = 80.0, drawLimitW = 1200.0
        var defaultOhms = 0.08, minOhms = 0.02, maxOhms = 0.35
        var learnAmps = 8.0
        var learnSamples = 5
        var restWindowMs: Int64 = 60_000
        var restSamples = 3
        var pastDecelMs: Int64 = 2_500, aroundDecelMs: Int64 = 2_600
        var extend = true
        var extendMs: Int64 = 1_600
    }

    struct Sample {
        let timeMs: Int64
        let watts, volts, speedKmh: Double
        let segment: Int
        init(timeMs: Int64, watts: Double, volts: Double, speedKmh: Double, segment: Int = 0) {
            self.timeMs = timeMs; self.watts = abs(watts); self.volts = volts; self.speedKmh = speedKmh; self.segment = segment
        }
        var usable: Bool { watts.isFinite && volts.isFinite && speedKmh.isFinite && volts > 0 && speedKmh >= 0 }
        var amps: Double { watts / volts }
    }

    static func wholeRide(_ samples: [Sample], _ p: Params = Params()) -> [Label] {
        let n = samples.count
        var labels = [Label](repeating: .UNKNOWN, count: n)
        let before = restSeries(samples, p, 1), after = restSeries(samples, p, -1)
        let beforeAt = restTimes(samples, p, 1), afterAt = restTimes(samples, p, -1)
        var rest = [Double](repeating: .nan, count: n)
        for i in 0..<n { rest[i] = interpolate(before[i], beforeAt[i], after[i], afterAt[i], samples[i].timeMs) }
        var ohms: [Double] = []
        for i in 0..<n {
            let s = samples[i]
            if !s.usable || rest[i].isNaN || s.amps < p.learnAmps { continue }
            if decel(samples, i, p.aroundDecelMs, p.aroundDecelMs) >= 0 { continue }
            ohms.append((rest[i] - s.volts) / s.amps)
        }
        let r = resistance(ohms, p)
        for i in 0..<n {
            let s = samples[i]
            if s.usable {
                let slowing = decel(samples, i, p.aroundDecelMs, p.aroundDecelMs)
                labels[i] = decide(s, slowing, rest[i], r, afterDraw(samples, labels, i, p), p)
            }
        }
        if p.extend { extend(samples, &labels, p) }
        return labels
    }

    private static func extend(_ samples: [Sample], _ labels: inout [Label], _ p: Params) {
        let seed = labels.map { $0 == .REGEN }
        for i in labels.indices {
            let s = samples[i]
            if labels[i] != .UNKNOWN || !s.usable || s.amps < p.minAmps { continue }
            let d = decel(samples, i, p.aroundDecelMs, p.aroundDecelMs)
            if d <= 0 || !withinLimits(s, d, p) { continue }
            var near = false
            if i > 0 && seed[i - 1] && samples[i - 1].segment == s.segment && s.timeMs &- samples[i - 1].timeMs <= p.extendMs { near = true }
            if i + 1 < labels.count && seed[i + 1] && samples[i + 1].segment == s.segment && samples[i + 1].timeMs &- s.timeMs <= p.extendMs { near = true }
            if near { labels[i] = .REGEN }
        }
    }

    private static func afterDraw(_ samples: [Sample], _ labels: [Label], _ i: Int, _ p: Params) -> Bool {
        if i == 0 || labels[i - 1] != .DRAW { return false }
        let prior = samples[i - 1]
        return prior.amps >= p.afterDrawAmps && samples[i].timeMs &- prior.timeMs <= p.afterDrawMs
    }

    private static func decide(_ s: Sample, _ decel: Double, _ rest: Double, _ ohms: Double, _ afterDraw: Bool, _ p: Params) -> Label {
        if s.watts >= p.drawLimitW { return .DRAW }
        let amps = s.amps
        if decel <= 0 && amps >= p.minAmps { return .DRAW }
        if amps < p.minAmps || s.speedKmh < p.minSpeedKmh || decel < p.minDecelKmhPerS { return .UNKNOWN }
        if s.watts > kineticLimitW(s, decel, p) { return .DRAW }
        if rest.isNaN { return .UNKNOWN }
        let swing = 2 * amps * ohms
        let above: Double = s.volts - rest + amps * ohms
        let tau = afterDraw ? p.afterDrawTau : p.tau
        if above / swing >= tau && above >= p.marginV { return .REGEN }
        return above < 0 ? .DRAW : .UNKNOWN
    }

    private static func kineticLimitW(_ s: Sample, _ decel: Double, _ p: Params) -> Double {
        let speed: Double = s.speedKmh / 3.6, slowing: Double = decel / 3.6
        return p.massKg * speed * slowing + p.kineticSlackW
    }

    private static func withinLimits(_ s: Sample, _ decel: Double, _ p: Params) -> Bool {
        s.speedKmh >= p.minSpeedKmh && s.watts <= kineticLimitW(s, decel, p)
    }

    private static func decel(_ samples: [Sample], _ i: Int, _ pastMs: Int64, _ futureMs: Int64) -> Double {
        let s = samples[i]
        var first = s, last = s
        var j = i - 1
        while j >= 0 && samples[j].segment == s.segment && s.timeMs &- samples[j].timeMs <= pastMs {
            if samples[j].usable { first = samples[j] }
            j -= 1
        }
        j = i + 1
        while j < samples.count && samples[j].segment == s.segment && samples[j].timeMs &- s.timeMs <= futureMs {
            if samples[j].usable { last = samples[j] }
            j += 1
        }
        if last.timeMs <= first.timeMs { return 0 }
        return (first.speedKmh - last.speedKmh) * 1000.0 / Double(last.timeMs &- first.timeMs)
    }

    private static func restSeries(_ samples: [Sample], _ p: Params, _ direction: Int) -> [Double] {
        var rest = [Double](repeating: .nan, count: samples.count)
        var low: [Sample] = []
        var head = 0
        for k in samples.indices {
            let i = direction > 0 ? k : samples.count - 1 - k
            let s = samples[i]
            while head < low.count && javaAbs(s.timeMs &- low[head].timeMs) > p.restWindowMs { head += 1 }
            rest[i] = median(low[head...], p.restSamples)
            if s.usable && s.amps < p.restAmps { low.append(s) }
        }
        return rest
    }

    private static func restTimes(_ samples: [Sample], _ p: Params, _ direction: Int) -> [Int64] {
        var at = [Int64](repeating: .min, count: samples.count)
        var last = Int64.min
        for k in samples.indices {
            let i = direction > 0 ? k : samples.count - 1 - k
            let s = samples[i]
            if last != .min && javaAbs(s.timeMs &- last) > p.restWindowMs { last = .min }
            at[i] = last
            if s.usable && s.amps < p.restAmps { last = s.timeMs }
        }
        return at
    }

    private static func interpolate(_ a: Double, _ at: Int64, _ b: Double, _ bt: Int64, _ t: Int64) -> Double {
        let hasA = !a.isNaN && at != .min, hasB = !b.isNaN && bt != .min
        if hasA && hasB && bt > at { return a + (b - a) * Double(t &- at) / Double(bt &- at) }
        return hasA ? a : hasB ? b : .nan
    }

    /// The median of the last `count` voltages (the newest first, as Java's descendingIterator).
    private static func median(_ low: ArraySlice<Sample>, _ count: Int) -> Double {
        if low.isEmpty { return .nan }
        var values: [Double] = []
        for s in low.reversed() { if values.count >= count { break }; values.append(s.volts) }
        values.sort(by: javaLess)
        return values[values.count / 2]
    }

    private static func resistance(_ samples: [Double], _ p: Params) -> Double {
        if samples.count < p.learnSamples { return p.defaultOhms }
        let sorted = samples.sorted(by: javaLess)
        return RideJava.max(p.minOhms, RideJava.min(p.maxOhms, sorted[sorted.count / 2]))
    }

    /// Math.abs(long): Long.MIN_VALUE stays itself.
    private static func javaAbs(_ x: Int64) -> Int64 { x == .min ? .min : abs(x) }

    /// Double.compareTo's order: -0.0 before 0.0, NaN last.
    private static func javaLess(_ a: Double, _ b: Double) -> Bool {
        if a.isNaN { return false }
        if b.isNaN { return true }
        if a == b { return a.sign == .minus && b.sign == .plus }
        return a < b
    }
}
