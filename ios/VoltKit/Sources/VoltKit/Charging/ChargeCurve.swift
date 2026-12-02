// Port of ChargeSessionStore.Curve and ChargeSessionStore.FinishingCurve (the learned charge curve's queries), and of
// ChargeTaperMatcher. A curve is built from per-recording evidence (Evidence: each percent's minutes and power, and a
// complete finish). Turning saved recordings into that evidence (Session.evidence, FinishingCurve.from) is storage and
// is not ported; the parity cases give the evidence Java built.
import Foundation

extension ChargeSessionStore {
    /// One reading of a complete finish recording, as FinishingCurve uses it.
    public struct FinishPoint: Sendable {
        public let mono: Int64
        public let soc, power, voltage: Double
        public init(mono: Int64, soc: Double, power: Double, voltage: Double) {
            self.mono = mono; self.soc = soc; self.power = power; self.voltage = voltage
        }
    }

    /// What one qualified recording teaches: minutes and power for each 1% bin (NaN where it has none), its complete
    /// finish if it has one; the percents it measured outside the learning temperatures and the scooter's own jump
    /// ({from, to}), which feed only the curve's chart summary (Curve.summary).
    public struct Evidence: Sendable {
        public var minutes: [Double]
        public var watts: [Double]
        public var finishing: FinishingCurve?
        public var outsideTemperature = [Bool](repeating: false, count: 100)
        public var jump: [Int]?
        /// Nil unless both arrays hold the 100 one-percent bins.
        public init?(minutes: [Double], watts: [Double], finishing: FinishingCurve?) {
            guard minutes.count == 100, watts.count == 100 else { return nil }
            self.minutes = minutes; self.watts = watts; self.finishing = finishing
        }
    }

    /// A complete terminal trajectory, not an inferred battery capacity (see the Java).
    public struct FinishingCurve: Sendable {
        static let FLAT_VOLT_TOLERANCE = 0.35
        public let points: [FinishPoint]
        private let reach: [Double]

        /// ChargeSessionStore.MAX_GAP_MS: the longest step between two readings a finish keeps.
        public static let MAX_GAP_MS: Int64 = 25_000

        /// A restored finish (a backup, saved state): nil for damaged data. The points must be a finish
        /// FinishingCurve.from could have kept: every step passes its rules (continues), at least 61 readings over ten
        /// or more levels and ten minutes, from 0% or above, ending at 100%, with finite power and voltage. Reading times only move on, by
        /// at most MAX_GAP_MS, so no time arithmetic here or in the queries can overflow.
        public init?(points: [FinishPoint]) {
            guard points.count >= Self.MIN_POINTS, let first = points.first, let last = points.last, last.soc == 100,
                  first.soc.isFinite, first.soc >= 0, 100 - first.soc >= 10,
                  points.allSatisfy({ $0.power.isFinite && $0.voltage.isFinite }) else { return nil }
            for i in 1..<points.count where !Self.continues(points[i - 1], points[i]) { return nil }
            guard last.mono - first.mono >= Self.MIN_SPAN_MS else { return nil }
            self.init(checked: points)
        }

        /// Java's constructor, for points already checked.
        private init(checked points: [FinishPoint]) {
            self.points = points
            let first = points[0]
            var reach = [Double](repeating: .nan, count: 101)
            var level = chInt(first.soc.rounded(.up))
            for point in points {
                while level <= 100 && point.soc >= Double(level) { reach[level] = Double(point.mono - first.mono) / 60000; level += 1 }
            }
            self.reach = reach
        }

        static let MIN_POINTS = 61
        static let MIN_SPAN_MS: Int64 = 600_000

        /// One step of a finish as FinishingCurve.from keeps it: the time moves on by at most MAX_GAP_MS; the level is
        /// whole, never falls and rises by at most one, from below 100%; power at least 1 W, until 100%. (The recording's
        /// gap marks, wall clock and temperatures, which from also checks, are not part of a FinishPoint.) A step whose
        /// time difference overflows is a break here, where Java's long arithmetic would wrap.
        static func continues(_ before: FinishPoint, _ point: FinishPoint) -> Bool {
            let (step, overflow) = point.mono.subtractingReportingOverflow(before.mono)
            return !(overflow || point.mono <= before.mono || step > MAX_GAP_MS
                     || point.soc < before.soc || point.soc - before.soc > 1
                     || point.soc != point.soc.rounded(.down) || before.soc != before.soc.rounded(.down)
                     || before.soc >= 100 || before.power < 1
                     || (point.soc < 100 && point.power < 1))
        }

        /// Port of FinishingCurve.from(session) for a COMPLETE recording's readings (normalTemperatures false): the
        /// finish after the last break, starting at the first observed rise, or nil when what is left is too short.
        public static func from(points: [FinishPoint]) -> FinishingCurve? {
            if points.count < MIN_POINTS || points[points.count - 1].soc != 100 { return nil }
            var start = -1
            for i in 1..<points.count {
                let before = points[i - 1], point = points[i]
                if !continues(before, point) { start = -1; continue }
                if start < 0 && point.soc > before.soc { start = i }
            }
            // A level below 0% would index the reach table below its start (Java's from would throw there); refuse it.
            if start < 0 || points.count - start < MIN_POINTS || 100 - points[start].soc < 10 || !(points[start].soc >= 0) { return nil }
            let (span, overflow) = points[points.count - 1].mono.subtractingReportingOverflow(points[start].mono)
            if overflow || span < MIN_SPAN_MS { return nil }
            return FinishingCurve(checked: Array(points[start...]))
        }

        /// The recording's own minutes from its start to its first reading at target or above; nil below its start.
        func minutesFromStart(_ target: Double) -> Double? {
            if !(target >= points[0].soc) || target > 100 { return nil }
            let minutes = reach[chInt(target.rounded(.up))]
            return minutes.isFinite ? minutes : nil
        }

        func estimate(_ soc: Double, _ liveWatts: Double, _ liveVolts: Double?) -> Double? {
            if soc != soc.rounded(.down) || soc < points[0].soc || soc >= 100 { return nil }
            var stage: [FinishPoint] = []
            var next: FinishPoint?
            for point in points {
                if point.soc == soc { stage.append(point) }
                else if !stage.isEmpty { next = point; break }
            }
            guard stage.count >= 2, let next else { return nil }
            var low = Double.infinity, high = 0.0, runningLow = Double.infinity
            for point in stage {
                if point.power > runningLow + chMax(5, runningLow * 0.1) { return nil }
                runningLow = chMin(runningLow, point.power)
                low = chMin(low, point.power); high = chMax(high, point.power)
            }
            if liveWatts < low * 0.85 || liveWatts > high * 1.15 { return nil }
            let at: Double
            if low > high * 0.8 {
                if next.mono - stage[0].mono > 600000 { return nil }
                if let liveVolts {
                    var lowVolts = Double.infinity, highVolts = 0.0
                    for point in stage { lowVolts = chMin(lowVolts, point.voltage); highVolts = chMax(highVolts, point.voltage) }
                    if liveVolts < lowVolts - Self.FLAT_VOLT_TOLERANCE || liveVolts > highVolts + Self.FLAT_VOLT_TOLERANCE { return nil }
                }
                at = Double(stage[0].mono &+ next.mono) / 2 // Java's long sum, which wraps rather than traps
            } else if let liveVolts {
                let finish = points[points.count - 1].mono
                let samples = stage.map { [$0.power, $0.voltage, Double(finish - $0.mono) / 60000] }
                return ChargeTaperMatcher.estimate(liveWatts, liveVolts, samples)
            } else {
                var closest = Double.infinity
                for point in stage { closest = chMin(closest, abs(point.power - liveWatts)) }
                let tolerance = chMax(1.5, liveWatts * 0.02)
                var sum = 0.0, count = 0
                var first: Int64 = 0, last: Int64 = 0
                for point in stage where abs(point.power - liveWatts) <= closest + tolerance {
                    if count == 0 { first = point.mono }
                    last = point.mono; sum += Double(point.mono); count += 1
                }
                if count == 0 || last - first > 600000 { return nil }
                at = sum / Double(count)
            }
            return chMax(0, (Double(points[points.count - 1].mono) - at) / 60000)
        }
    }

    /// One profile's learned curve for one charger family (Java's Curve).
    public final class Curve {
        public enum PowerMatch: String, Sendable { case match = "MATCH", different = "DIFFERENT", unknown = "UNKNOWN" }
        public let profile: String
        public let charger: Charger
        public let qualifiedSessions: Int
        private var minutes = [Double](repeating: .nan, count: 100), watts = [Double](repeating: .nan, count: 100)
        private var counts = [Int](repeating: 0, count: 100)
        private var sources = [UInt64](repeating: 0, count: 100)
        private var singleWatts = [Bool](repeating: false, count: 100)
        private var finishing: [FinishingCurve] = []
        private var finishingSource: [UInt64] = []
        private var familyWattsBins = [Double](repeating: .nan, count: 100)
        /// Summary only: recordings with minutes at each percent (agreeing or not), those measured outside the learning
        /// temperatures, and each recording's jump.
        private var covering = [Int](repeating: 0, count: 100), outsideTemperature = [Int](repeating: 0, count: 100)
        private var jumps: [[Int]] = []

        /// The curve Java's constructor builds from these recordings' evidence.
        public init(profile: String, charger: Charger, sessions: [Evidence]) {
            self.profile = profile; self.charger = charger; qualifiedSessions = sessions.count
            for session in sessions { if let jump = session.jump { jumps.append(jump) } }
            for session in sessions { for bin in 0..<100 where session.outsideTemperature[bin] { outsideTemperature[bin] += 1 } }
            for (i, session) in sessions.enumerated() {
                if let finish = session.finishing { finishing.append(finish); finishingSource.append(Self.bit(i)) }
            }
            for bin in 0..<100 {
                var values: [Double] = []
                var only = -1
                for i in 0..<sessions.count where sessions[i].minutes[bin].isFinite { values.append(sessions[i].minutes[bin]); only = i }
                covering[bin] = values.count
                if values.count == 1 {
                    let session = sessions[only]
                    minutes[bin] = values[0]; counts[bin] = 1; sources[bin] = Self.bit(only)
                    if session.watts[bin].isFinite && session.watts[bin] >= 1 { watts[bin] = session.watts[bin]; singleWatts[bin] = true }
                    continue
                }
                values.sort()
                if values.count < 2 { continue }
                let median = Self.median(values)
                if values.count == 2 && values[1] > values[0] * 2.5 { continue }
                var sum = 0.0
                var powers: [Double] = []
                var used: UInt64 = 0
                for i in 0..<sessions.count {
                    let session = sessions[i]
                    if session.minutes[bin] >= median * 0.4 && session.minutes[bin] <= median * 2.5 {
                        sum += session.minutes[bin]; counts[bin] += 1; used |= Self.bit(i)
                        if session.watts[bin].isFinite && session.watts[bin] >= 1 { powers.append(session.watts[bin]) }
                    }
                }
                if counts[bin] >= 2 { minutes[bin] = sum / Double(counts[bin]); sources[bin] = used }
                if powers.count >= 2 {
                    let center = Self.median(powers)
                    let compatible = powers.filter { $0 >= center * 0.75 && $0 <= center * 1.25 }
                    if compatible.count >= 2 { watts[bin] = Self.median(compatible) }
                }
            }
            familyWattsBins = Self.familyPowers(sessions)
        }

        /// A curve with the state Java's constructor left (per-percent minutes, power, counts, recordings as bits,
        /// single-recording power, family power, the finishes and their recordings): for a curve restored or replayed.
        /// Nil for damaged data (a bin array not 100 long, finishes and their recordings of different lengths, a negative
        /// count), so a restore drops the curve instead of stopping the app.
        public init?(profile: String, charger: Charger, qualifiedSessions: Int, minutes: [Double], watts: [Double], counts: [Int],
                     sources: [UInt64], singleWatts: [Bool], familyWatts: [Double], finishing: [FinishingCurve], finishingSource: [UInt64]) {
            guard [minutes.count, watts.count, counts.count, sources.count, singleWatts.count, familyWatts.count].allSatisfy({ $0 == 100 }),
                  finishing.count == finishingSource.count, qualifiedSessions >= 0, counts.allSatisfy({ $0 >= 0 }) else { return nil }
            self.profile = profile; self.charger = charger; self.qualifiedSessions = qualifiedSessions
            self.minutes = minutes; self.watts = watts; self.counts = counts; self.sources = sources; self.singleWatts = singleWatts
            self.familyWattsBins = familyWatts; self.finishing = finishing; self.finishingSource = finishingSource
        }

        static func familyPowers(_ sessions: [Evidence]) -> [Double] {
            var result = [Double](repeating: .nan, count: 100)
            for bin in 0..<100 {
                var powers: [Double] = []
                for session in sessions where session.watts[bin].isFinite && session.watts[bin] >= 1 { powers.append(session.watts[bin]) }
                if powers.isEmpty { continue }
                if powers.count == 1 { result[bin] = powers[0]; continue }
                let center = median(powers)
                let compatible = powers.filter { $0 >= center * 0.75 && $0 <= center * 1.25 }
                if compatible.count >= 2 { result[bin] = median(compatible) }
            }
            return result
        }

        /// Java's median sorts its list in place; the sorted copy here gives the same value.
        static func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            let middle = sorted.count / 2
            return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
        }

        private static func bit(_ index: Int) -> UInt64 { index < 64 ? UInt64(1) << UInt64(index) : 0 }

        /// The family's saved power at this battery level (familyWatts), or nil where no session saved one.
        public func familyWatts(_ soc: Double) -> Double? {
            if !Self.between(soc, 0, 100) { return nil }
            let value = familyWattsBins[min(99, chInt(soc.rounded(.down)))]
            return value.isFinite ? value : nil
        }

        /// powerMatch's band against familyWatts: one recording is enough. For telling chargers apart only.
        public func familyPowerMatch(_ soc: Double, _ liveWatts: Double?) -> PowerMatch {
            guard let expected = familyWatts(soc), let liveWatts, liveWatts.isFinite, liveWatts >= 1 else { return .unknown }
            return liveWatts >= expected * 0.65 && liveWatts <= expected * 1.35 ? .match : .different
        }

        /// A plausibility check, not charger identification; missing local power fails closed.
        public func powerMatch(_ soc: Double, _ liveWatts: Double?, _ single: Bool = false) -> PowerMatch {
            guard Self.between(soc, 0, 100), let liveWatts, liveWatts.isFinite, liveWatts >= 1 else { return .unknown }
            let bin = min(99, chInt(soc.rounded(.down)))
            let expected = watts[bin]
            if !expected.isFinite || singleWatts[bin] && !single { return .unknown }
            return liveWatts >= expected * 0.65 && liveWatts <= expected * 1.35 ? .match : .different
        }

        /// Every remaining interval, including the final taper bin, needs two independent sessions.
        public func estimate(_ soc: Double, _ target: Double) -> Duration? {
            if !Self.between(soc, 0, 100) || !Self.between(target, 0, 100) || qualifiedSessions < 2 { return nil }
            if soc >= target { return Duration(0, qualifiedSessions) }
            var total = 0.0
            var supported = Int(Int32.max)
            var bin = chInt(soc.rounded(.down))
            let end = target.rounded(.up)
            while Double(bin) < end {
                if bin < 0 || bin >= 100 || !minutes[bin].isFinite || counts[bin] < 2 { return nil }
                let fraction = chMin(target, Double(bin + 1)) - chMax(soc, Double(bin))
                if fraction > 0 { total += fraction * minutes[bin]; supported = min(supported, counts[bin]) }
                bin += 1
            }
            return total.isFinite ? Duration(total, supported) : nil
        }

        /// Like estimate, with percents one recording covers counting provisionally.
        public func estimateProvisional(_ soc: Double, _ target: Double) -> Duration? {
            if !Self.between(soc, 0, 100) || !Self.between(target, 0, 100) || soc >= target || qualifiedSessions < 1 { return nil }
            if let robust = estimate(soc, target) { return robust }
            guard let span = span(soc, target) else { return nil }
            return Duration(span.total, span.used.nonzeroBitCount, true, span.single, .nan)
        }

        /// Per-percent times up to where a completed finish recording starts, then that recording's own time.
        public func estimateJoined(_ soc: Double, _ target: Double, _ single: Bool) -> Duration? {
            if !Self.between(soc, 0, 100) || !Self.between(target, 0, 100) || soc >= target { return nil }
            var values: [Double] = [], used: [UInt64] = [], singles: [Bool] = [], starts: [Double] = []
            for i in 0..<finishing.count {
                let curve = finishing[i]
                let start = curve.points[0].soc
                if !(start > soc && start < target) { continue }
                guard let span = span(soc, start) else { continue }
                if !single && span.single { continue }
                guard let tail = curve.minutesFromStart(target) else { continue }
                values.append(span.total + tail); used.append(span.used | finishingSource[i]); singles.append(span.single); starts.append(start)
            }
            if values.isEmpty { return nil }
            let sorted = values.sorted()
            if sorted.count == 2 && sorted[1] > sorted[0] * 2.5 { return nil }
            let center = Self.median(sorted)
            var sum = 0.0, count = 0
            var sourceBits: UInt64 = 0
            var anySingle = false
            var joinedAt = Double.nan
            for i in 0..<values.count {
                let value = values[i]
                if value >= center * 0.4 && value <= center * 2.5 {
                    sum += value; count += 1; sourceBits |= used[i]; anySingle = anySingle || singles[i]
                    if !(starts[i] >= joinedAt) { joinedAt = starts[i] }
                }
            }
            return count == 0 ? nil : Duration(sum / Double(count), max(1, sourceBits.nonzeroBitCount), true, anySingle, joinedAt)
        }

        /// (minutes, recordings as bits, whether some percent rests on one recording); nil at the first uncovered percent.
        private func span(_ soc: Double, _ target: Double) -> (total: Double, used: UInt64, single: Bool)? {
            var total = 0.0
            var used: UInt64 = 0
            var single = false
            var bin = chInt(soc.rounded(.down))
            let end = target.rounded(.up)
            while Double(bin) < end {
                if bin < 0 || bin >= 100 || !minutes[bin].isFinite || counts[bin] < 1 { return nil }
                let fraction = chMin(target, Double(bin + 1)) - chMax(soc, Double(bin))
                if fraction > 0 { total += fraction * minutes[bin]; used |= sources[bin]; single = single || counts[bin] < 2 }
                bin += 1
            }
            return total.isFinite ? (total, used, single) : nil
        }

        /// Complete observed finishes can provide a provisional estimate after just one charge.
        public func estimateFinishing(_ soc: Double, _ liveWatts: Double?, _ liveVolts: Double? = nil) -> Duration? {
            guard Self.between(soc, 0, 100), let liveWatts, liveWatts.isFinite, liveWatts >= 1 else { return nil }
            if let liveVolts, !liveVolts.isFinite || liveVolts <= 0 { return nil }
            var estimates: [Double] = []
            for curve in finishing { if let value = curve.estimate(soc, liveWatts, liveVolts) { estimates.append(value) } }
            if estimates.isEmpty { return nil }
            estimates.sort()
            if estimates.count == 2 && estimates[1] > estimates[0] * 2.5 { return nil }
            let center = Self.median(estimates)
            var sum = 0.0, count = 0
            for value in estimates where value >= center * 0.4 && value <= center * 2.5 { sum += value; count += 1 }
            return count == 0 ? nil : Duration(sum / Double(count), count)
        }

        public func hasFinishingCoverage(_ soc: Double) -> Bool {
            for curve in finishing where soc >= curve.points[0].soc && soc < 100 { return true }
            return false
        }

        /// For summary() (ChargeSummary.swift): where each finish starts, lowest first.
        func finishStarts() -> [Double] { finishing.map { $0.points[0].soc }.sorted() }
        func summaryJumps() -> [[Int]] { jumps }
        func summaryState() -> (minutes: [Double], watts: [Double], counts: [Int], covering: [Int], outsideTemperature: [Int]) {
            (minutes, watts, counts, covering, outsideTemperature)
        }

        static func between(_ value: Double, _ low: Double, _ high: Double) -> Bool { value.isFinite && value >= low && value <= high }
    }
}

/// Port of ChargeTaperMatcher.java: locate an observed taper stage using paired live voltage and compatible power.
enum ChargeTaperMatcher {
    static let POWER_TOLERANCE = 0.15
    static let VOLTAGE_NEIGHBORHOOD = 0.01
    static let MAX_VOLTAGE_DISTANCE = 0.10
    static let MAX_AMBIGUOUS_MINUTES = 10.0

    /// Rows are battery-side watts, volts, and observed minutes to displayed 100%.
    static func estimate(_ liveWatts: Double, _ liveVolts: Double, _ stage: [[Double]]?, _ powerTolerance: Double = POWER_TOLERANCE) -> Double? {
        guard liveWatts.isFinite, liveWatts >= 1, liveVolts.isFinite, liveVolts > 0, let stage, stage.count >= 2,
              powerTolerance.isFinite, powerTolerance >= 0, powerTolerance <= 0.20 else { return nil }
        var closest = Double.infinity
        for point in stage {
            if point.count != 3 || !point[0].isFinite || point[0] < 1 || !point[1].isFinite || point[1] <= 0
                || !point[2].isFinite || point[2] < 0 { return nil }
            if compatible(liveWatts, point[0], powerTolerance) { closest = chMin(closest, abs(point[1] - liveVolts)) }
        }
        if closest > MAX_VOLTAGE_DISTANCE + 1e-9 { return nil }
        var sum = 0.0, low = Double.infinity, high = 0.0
        var count = 0
        for point in stage where compatible(liveWatts, point[0], powerTolerance)
            && abs(point[1] - liveVolts) <= closest + VOLTAGE_NEIGHBORHOOD + 1e-9 {
            sum += point[2]; low = chMin(low, point[2]); high = chMax(high, point[2]); count += 1
        }
        if count == 0 || high - low > MAX_AMBIGUOUS_MINUTES { return nil }
        let result = sum / Double(count)
        return result.isFinite ? result : nil
    }

    private static func compatible(_ liveWatts: Double, _ observedWatts: Double, _ tolerance: Double) -> Bool {
        liveWatts >= observedWatts * (1 - tolerance) && liveWatts <= observedWatts * (1 + tolerance)
    }
}
