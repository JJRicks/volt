// Port of LearnedRangeEstimate.java: the local range forecast from this phone's recorded rides (not a battery-health
// measurement). With recorded power it splits the forecast into battery energy left at the current gauge reading and
// energy per km ridden (ENERGY); otherwise it keeps the distance-per-gauge-point ratio (DISTANCE).
import Foundation

public enum LearnedRangeEstimate {
    public static let windowDays = 90, minRides = 3, bands = 10
    public static let minBatteryPoints = 20.0, minDistanceKm = 3.0
    static let bandPriorPoints = 8.0
    static let minBandPoints = 3
    static let unseenFloor = 0.9
    static let stretchKm = 6.0, likelyTail = 0.05
    static let minStretches = 8
    static let minElectricalCoverage = 0.95
    private static let day: Int64 = 86400000, endpointMs: Int64 = 3000
    static let parkedTailMs: Int64 = 60000
    static let quietTailMs: Int64 = RideAutoStopPolicy.quietLongMs + 30000

    /// Compact evidence from a full, completed journal.
    public struct Evidence: Sendable {
        /// Nil for a ride whose journal gave no summary (unfinished or unreadable): rejected, and skipped by calculate.
        public let summary: RideStore.Summary?
        /// Why the ride can't count for the DISTANCE model; nil when it can.
        public let rejection: String?
        /// Net energy for its odometer distance, corrected for missing power samples; nil when unusable.
        public let rideWh: Double?
        public let bandWh: [Double]
        public let bandPoints: [Int]
        public var gaugePoints: Int { bandPoints.reduce(0, +) }
    }

    public enum Status: String, Sendable { case READY, INSUFFICIENT, UNAVAILABLE }
    public enum Model: String, Sendable { case ENERGY, DISTANCE }

    public struct Result: Sendable {
        public let status: Status
        public let model: Model
        public let profileId: String
        public let reason: String?
        public let rides, rejectedRides, unreadableRides, energyRides, gaugePoints: Int
        public let distanceKm, batteryPoints, energyKm: Double
        /// Rides past the 90-day window: kept on the phone, no longer counted (riding mode's still-learning sheet says so).
        public let olderRides: Int
        public let fullRangeKm, minimumTemperatureC, maximumTemperatureC, minimumBatteryPercent, maximumBatteryPercent, whPerKm,
                   likelyLowFactor, likelyHighFactor: Double?
        public let computedWallMs: Int64
        /// Battery energy left at each whole gauge reading 0...100 (ENERGY only).
        private let remainingWh: [Double]?
        private let lowestSeen: Int?

        init(profile: String?, problem: String?, count: Int, rejected: Int, unreadable: Int, km: Double, points: Double,
             lowTemp: Double?, highTemp: Double?, lowSoc: Double?, highSoc: Double?, now: Int64, energyCount: Int,
             energyDistance: Double, counted: Int, remaining: [Double]?, perKm: Double?, lowFactor: Double?, highFactor: Double?,
             lowestSeenReading: Int?, older: Int = 0) {
            olderRides = older
            profileId = profile ?? ""; rides = count; rejectedRides = rejected; unreadableRides = unreadable
            distanceKm = km; batteryPoints = points; minimumTemperatureC = lowTemp
            maximumTemperatureC = highTemp; minimumBatteryPercent = lowSoc
            maximumBatteryPercent = highSoc; computedWallMs = now
            energyRides = energyCount; energyKm = energyDistance; gaugePoints = counted
            let energy = problem == nil && remaining != nil && perKm != nil && perKm! > 0
            let enough = count >= LearnedRangeEstimate.minRides && points >= LearnedRangeEstimate.minBatteryPoints
                && km >= LearnedRangeEstimate.minDistanceKm
            model = energy ? .ENERGY : .DISTANCE
            remainingWh = energy ? remaining : nil; whPerKm = energy ? perKm : nil
            lowestSeen = energy ? lowestSeenReading : nil
            likelyLowFactor = energy ? lowFactor : nil; likelyHighFactor = energy ? highFactor : nil
            if energy { fullRangeKm = remaining![100] / perKm! }
            else if problem == nil && enough && (km * 100 / points).isFinite { fullRangeKm = km * 100 / points }
            else { fullRangeKm = nil }
            status = problem != nil ? .UNAVAILABLE : fullRangeKm != nil ? .READY : .INSUFFICIENT
            reason = problem != nil ? problem : fullRangeKm != nil ? nil : "More recorded riding needed"
        }

        /// Missing or invalid battery readings stay nil, never zero.
        public func remainingKm(_ batteryPercent: Double?) -> Double? {
            guard let fullRangeKm, let batteryPercent, LearnedRangeEstimate.soc(batteryPercent) else { return nil }
            guard let remainingWh else { return fullRangeKm * batteryPercent / 100 }
            return LearnedRangeEstimate.energy(remainingWh, batteryPercent) / whPerKm!
        }
        public func likelyLowKm(_ batteryPercent: Double?) -> Double? {
            guard let likelyLowFactor, let km = remainingKm(batteryPercent) else { return nil }
            return km * likelyLowFactor
        }
        public func likelyHighKm(_ batteryPercent: Double?) -> Double? {
            guard let likelyHighFactor, let km = remainingKm(batteryPercent) else { return nil }
            return km * likelyHighFactor
        }
        /// Battery energy left at a gauge reading (ENERGY only); nil otherwise.
        public func energyLeftWh(_ percent: Double) -> Double? {
            guard let remainingWh, LearnedRangeEstimate.soc(percent) else { return nil }
            return LearnedRangeEstimate.energy(remainingWh, percent)
        }
        /// Lowest gauge reading in a band with its own energy evidence (ENERGY only).
        public var lowestSeenPercent: Int? { lowestSeen }
    }

    public static func unavailable(profile: String?, reason: String, now: Int64) -> Result {
        Result(profile: profile, problem: reason, count: 0, rejected: 0, unreadable: 0, km: 0, points: 0, lowTemp: nil, highTemp: nil,
               lowSoc: nil, highSoc: nil, now: now, energyCount: 0, energyDistance: 0, counted: 0, remaining: nil, perKm: nil,
               lowFactor: nil, highFactor: nil, lowestSeenReading: nil)
    }

    public static func inspect(_ summary: RideStore.Summary?, _ fullPoints: [RideStore.Point]?) -> Evidence {
        let inspector = Inspector()
        for point in fullPoints ?? [] { inspector.accept(point) }
        return inspector.finish(summary)
    }

    /// A ride's evidence straight from its journal rows: summary and every point in one replay.
    public static func inspect(rows: [RideStore.Row], id: String) -> Evidence? {
        let inspector = Inspector()
        guard let replay = RideStore.replay(rows, id: id, inspector: inspector) else { return nil }
        return inspector.finish(RideStore.Summary(replay))
    }

    /// `olderSkipped`: this scooter's rides past the 90-day window that the caller didn't read (RideLibrary.learnedRange
    /// skips them unread): added to olderRides only, never to what the estimate uses.
    public static func calculate(profile: String?, evidence: [Evidence], now: Int64, unreadable: Int = 0, olderSkipped: Int = 0) -> Result {
        var order: [String] = [], unique: [String: Evidence] = [:]
        for e in evidence {
            // A simulated ride (iPhone-only) never teaches a range, whatever profile is asked.
            guard let summary = e.summary, summary.scooterId == profile, !RideStore.simulated(summary.scooterId) else { continue }
            if let old = unique[summary.id] {
                if summary.sampleCount > old.summary!.sampleCount { unique[summary.id] = e }
            } else { order.append(summary.id); unique[summary.id] = e }
        }
        var count = 0, rejected = 0, energyCount = 0, older = Swift.max(0, olderSkipped)
        var km = 0.0, points = 0.0, energyKm = 0.0, energyWh = 0.0
        var lowTemp: Double?, highTemp: Double?, lowSoc: Double?, highSoc: Double?
        var bandWh = [Double](repeating: 0, count: bands), bandPoints = [Int](repeating: 0, count: bands)
        var riding: [Evidence] = []
        for id in order {
            let e = unique[id]!, s = e.summary!
            if s.endWallMs < now - Int64(windowDays) * day { older += 1; continue }
            if s.endWallMs > now + 300000 { rejected += 1; continue }
            for b in 0..<bands { bandWh[b] += e.bandWh[b]; bandPoints[b] += e.bandPoints[b] }
            if let rideWh = e.rideWh { energyCount += 1; energyKm += s.distanceKm!; energyWh += rideWh; riding.append(e) }
            if e.rejection != nil { rejected += 1; continue }
            count += 1; km += s.distanceKm!; points += s.batteryDropPercent!
            lowTemp = min(lowTemp, s.minimumTemperatureC); highTemp = max(highTemp, s.maximumTemperatureC)
            lowSoc = min(lowSoc, s.endBatteryPercent); highSoc = max(highSoc, s.startBatteryPercent)
        }
        let counted = bandPoints.reduce(0, +)
        let energy = Double(counted) >= minBatteryPoints && energyCount >= minRides && energyKm >= minDistanceKm && energyWh > 0
        let remaining = energy ? remainingWh(bandWh, bandPoints) : nil
        let perKm: Double? = energy ? energyWh / energyKm : nil
        var lowFactor: Double?, highFactor: Double?
        if energy {
            let stretches = stretches(riding, remaining!, perKm!)
            if stretches.count >= minStretches {
                lowFactor = Swift.min(1, quantile(stretches, likelyTail)); highFactor = Swift.max(1, quantile(stretches, 1 - likelyTail))
            }
        }
        let enough = energy || count >= minRides && points >= minBatteryPoints && km >= minDistanceKm
        let problem: String? = unreadable > 0 && !enough ? "Some recorded rides could not be read" : nil
        return Result(profile: profile, problem: problem, count: count, rejected: rejected, unreadable: unreadable, km: km, points: points,
                      lowTemp: lowTemp, highTemp: highTemp, lowSoc: lowSoc, highSoc: highSoc, now: now, energyCount: energyCount,
                      energyDistance: energyKm, counted: counted, remaining: remaining, perKm: perKm, lowFactor: lowFactor,
                      highFactor: highFactor, lowestSeenReading: energy ? lowestSeenReading(bandPoints) : nil, older: older)
    }

    /// Energy left at each whole reading; thin bands pulled toward the pooled value, bands below the lowest seen at
    /// unseenFloor of the smallest. A reading is the middle of its gauge point.
    static func remainingWh(_ bandWh: [Double], _ bandPoints: [Int]) -> [Double] {
        var total = 0.0, n = 0
        for b in 0..<bands { total += bandWh[b]; n += bandPoints[b] }
        let pooled = total / Double(n)
        var smallest = pooled, lowest = bands
        var band = [Double?](repeating: nil, count: bands)
        for b in 0..<bands where bandPoints[b] >= minBandPoints {
            let value = (bandWh[b] + bandPriorPoints * pooled) / (Double(bandPoints[b]) + bandPriorPoints)
            band[b] = value
            smallest = RideJava.min(smallest, value); lowest = Swift.min(lowest, b)
        }
        var point = [Double](repeating: 0, count: 101)
        for level in 1...100 {
            let b = Swift.min(bands - 1, (level - 1) / 10)
            if let value = band[b] { point[level] = value }
            else if b < lowest { point[level] = unseenFloor * smallest }
            else {
                var near: Double?, distance = bands
                for c in 0..<bands {
                    guard let value = band[c] else { continue }
                    if abs(c - b) < distance || abs(c - b) == distance && value < near! { near = value; distance = abs(c - b) }
                }
                point[level] = near!
            }
        }
        var remaining = [Double](repeating: 0, count: 101), below = 0.0
        for level in 1...100 { remaining[level] = below + point[level] / 2; below += point[level] }
        return remaining
    }

    private static func lowestSeenReading(_ bandPoints: [Int]) -> Int? {
        for b in 0..<bands where bandPoints[b] >= minBandPoints { return b * 10 + 1 }
        return nil
    }

    /// Actual over forecast km for each run of consecutive rides, oldest first, that reaches stretchKm.
    private static func stretches(_ riding: [Evidence], _ remaining: [Double], _ perKm: Double) -> [Double] {
        var ordered = riding.filter {
            let s = $0.summary!
            guard let start = s.startBatteryPercent, let end = s.endBatteryPercent, soc(start), soc(end) else { return false }
            return start >= end
        }
        // Collections.sort is stable; so is this.
        ordered = ordered.enumerated().sorted { a, b in
            a.element.summary!.endWallMs != b.element.summary!.endWallMs ? a.element.summary!.endWallMs < b.element.summary!.endWallMs : a.offset < b.offset
        }.map { $0.element }
        var result: [Double] = []
        for i in ordered.indices {
            var km = 0.0, forecast = 0.0
            var j = i
            while j < ordered.count && km < stretchKm {
                let s = ordered[j].summary!; km += s.distanceKm!
                forecast += (energy(remaining, s.startBatteryPercent!) - energy(remaining, s.endBatteryPercent!)) / perKm
                j += 1
            }
            if km < stretchKm { break }
            if forecast > 0 { result.append(km / forecast) }
        }
        return result
    }

    static func energy(_ remaining: [Double], _ percent: Double) -> Double {
        let below = Int(percent.rounded(.down)), above = Int(percent.rounded(.up))
        return remaining[below] + (percent - Double(below)) * (remaining[above] - remaining[below])
    }

    private static func quantile(_ values: [Double], _ q: Double) -> Double {
        let sorted = values.sorted()
        let at = q * Double(sorted.count - 1), below = Int(at.rounded(.down))
        return below + 1 >= sorted.count ? sorted[below] : sorted[below] + (at - Double(below)) * (sorted[below + 1] - sorted[below])
    }

    /// O(1) validation state; every committed sample is checked.
    /// `end < start || Math.abs((end - start) - elapsed) > 5000` in Java's long arithmetic: the subtractions wrap, and
    /// Math.abs(Long.MIN_VALUE) stays negative, so never over 5000. Swift's own `-` and `abs` would trap instead (#867 r1).
    static func wallsDisagree(_ s: RideStore.Summary) -> Bool {
        if s.endWallMs < s.startWallMs { return true }
        let d = (s.endWallMs &- s.startWallMs) &- s.elapsedMs
        return d != Int64.min && (d < 0 ? 0 &- d : d) > 5000
    }

    public final class Inspector {
        private var first, last, complete, previousPoint: RideStore.Point?
        private var count: Int64 = 0, validSocSamples: Int64 = 0, previous: Int64 = -1, completeCount: Int64 = 0, completeValidSoc: Int64 = 0
        private var lowest = 0.0
        private var pointRejection: String?
        private var charged = false
        private var level = -1, levelEntered = false
        private var levelWh = 0.0, levelMs: Int64 = 0, levelPowerMs: Int64 = 0, lastSocMs: Int64 = 0
        private var bandWh = [Double](repeating: 0, count: LearnedRangeEstimate.bands)
        private var bandPoints = [Int](repeating: 0, count: LearnedRangeEstimate.bands)

        public init() {}

        func accept(_ p: RideStore.Point) {
            if first == nil { first = p; lowest = p.batteryPercent ?? .nan }
            last = p; count += 1
            gauge(p)
            previousPoint = p
            if let c = p.chargingState, c.isFinite, c != 0 { charged = true }
            if pointRejection != nil { return }
            if p.elapsedMs <= previous || p.segment != first!.segment { pointRejection = "Recording timeline changed"; return }
            previous = p.elapsedMs
            if let c = p.chargingState, c.isFinite, c != 0 { pointRejection = "Charging occurred during recording"; return }
            if let soc = p.batteryPercent, LearnedRangeEstimate.soc(soc) {
                validSocSamples += 1
                if soc > lowest + 1.000001 { pointRejection = "Battery gauge rose"; return }
                lowest = RideJava.min(lowest, soc)
            }
            if RideJava.finite(p.speedKmh), let soc = p.batteryPercent, LearnedRangeEstimate.soc(soc), RideJava.finite(p.odometerKm) {
                complete = p; completeCount = count; completeValidSoc = validSocSamples
            }
        }

        /// Energy per fully counted gauge point; any break discards the open point.
        private func gauge(_ p: RideStore.Point) {
            let q = previousPoint
            var broken = q == nil || p.segment != q!.segment || p.elapsedMs <= q!.elapsedMs
                || p.elapsedMs - q!.elapsedMs > RideStore.maxIntegrationIntervalMs || (p.chargingState.map { $0.isFinite && $0 != 0 } ?? false)
            if !broken && level >= 0, let q {
                let dt = p.elapsedMs - q.elapsedMs; levelMs += dt
                if let a = q.powerW, a.isFinite, let b = p.powerW, b.isFinite { levelWh += (a + b) / 2 * Double(dt) / 3600000.0; levelPowerMs += dt }
            }
            broken = broken || level >= 0 && p.elapsedMs - lastSocMs > RideStore.maxIntegrationIntervalMs
            if broken { level = -1; levelEntered = false }
            guard let soc = p.batteryPercent, LearnedRangeEstimate.soc(soc) else { return }
            lastSocMs = p.elapsedMs
            let now = Int((soc - 1e-9).rounded(.up))
            if level < 0 { level = now; levelEntered = false; levelWh = 0; levelMs = 0; levelPowerMs = 0; return }
            if now == level { return }
            if now == level - 1 && levelEntered && level >= 1 && levelMs > 0
                && Double(levelPowerMs) >= Double(levelMs) * LearnedRangeEstimate.minElectricalCoverage {
                let band = Swift.min(LearnedRangeEstimate.bands - 1, (level - 1) / 10)
                bandWh[band] += levelWh * Double(levelMs) / Double(levelPowerMs); bandPoints[band] += 1
            }
            levelEntered = now == level - 1; level = now; levelWh = 0; levelMs = 0; levelPowerMs = 0
        }

        func finish(_ summary: RideStore.Summary?) -> Evidence {
            let rejection = rejection(summary)
            let sign = summary?.currentDirection == "POSITIVE_IS_DRAW" ? 1.0 : summary?.currentDirection == "NEGATIVE_IS_DRAW" ? -1.0 : 0
            let signed = sign != 0 && summary != nil && summary!.directionChanges == 0 && !summary!.active
            var wh = [Double](repeating: 0, count: LearnedRangeEstimate.bands), n = [Int](repeating: 0, count: LearnedRangeEstimate.bands)
            if signed {
                for b in 0..<LearnedRangeEstimate.bands where bandPoints[b] > 0 && sign * bandWh[b] > 0 { wh[b] = sign * bandWh[b]; n[b] = bandPoints[b] }
            }
            return Evidence(summary: summary, rejection: rejection, rideWh: signed ? rideWh(summary!) : nil, bandWh: wh, bandPoints: n)
        }

        /// Energy for the odometer distance, independent of the gauge.
        private func rideWh(_ s: RideStore.Summary) -> Double? {
            guard let net = s.netConsumptionWh ?? s.unsignedDrawWh else { return nil }
            if s.recovered || s.clockDiscontinuities > 0 || s.odometerReset || charged || !LearnedRangeEstimate.positive(s.distanceKm) || s.distanceKm! < 0.2 { return nil }
            if LearnedRangeEstimate.wallsDisagree(s) { return nil }
            let elapsed = parkedTail(s) ? complete!.elapsedMs : s.elapsedMs
            if elapsed < 60000 || s.movingMs < 30000 || !LearnedRangeEstimate.positive(s.speedIntegratedDistanceKm)
                || abs(s.distanceKm! - s.speedIntegratedDistanceKm!) > Swift.max(0.3, s.distanceKm! * 0.25) { return nil }
            let electrical = Swift.min(1, Double(s.electricalCoverageMs) / Double(elapsed)), speed = Swift.min(1, Double(s.speedCoverageMs) / Double(elapsed))
            if electrical < LearnedRangeEstimate.minElectricalCoverage || speed < LearnedRangeEstimate.minElectricalCoverage || net <= 0 { return nil }
            return net / electrical
        }

        /// A ride Volt ended after a parked or went-quiet Bluetooth loss: its tail holds no distance or battery use.
        private func parkedTail(_ s: RideStore.Summary) -> Bool {
            let allowed = s.stopReason == RideStore.stopAutoQuiet ? LearnedRangeEstimate.quietTailMs : LearnedRangeEstimate.parkedTailMs
            guard s.automaticStop, let complete, !s.recovered, s.clockDiscontinuities == 0 else { return false }
            return s.gapCount == Int64(complete.segment) + 1 && s.elapsedMs >= complete.elapsedMs && s.elapsedMs - complete.elapsedMs <= allowed
        }

        private func rejection(_ s: RideStore.Summary?) -> String? {
            guard let s, !s.active else { return "Recording is unfinished" }
            let tail = parkedTail(s)
            let endPoint = tail ? complete : last
            let elapsed = tail ? complete!.elapsedMs : s.elapsedMs, gaps = tail ? s.gapCount - 1 : s.gapCount
            let counted = tail ? completeCount : count, validSoc = tail ? completeValidSoc : validSocSamples
            let speedCoverage = !tail ? s.speedCoverage : elapsed <= 0 ? 0 : Swift.min(1, Double(complete!.speedCoverageMs) / Double(elapsed))
            if s.recovered || gaps > 0 || s.clockDiscontinuities > 0
                || LearnedRangeEstimate.wallsDisagree(s) { return "Recording has gaps or clock changes" }
            if s.odometerReset || !LearnedRangeEstimate.positive(s.distanceKm) { return "Odometer distance unavailable" }
            if !LearnedRangeEstimate.soc(s.startBatteryPercent) || !LearnedRangeEstimate.soc(s.endBatteryPercent)
                || s.batteryDropPercent == nil || s.batteryDropPercent! < 2 { return "Battery drop below two points" }
            if elapsed < 60000 || s.movingMs < 30000 || s.distanceKm! < 0.2 { return "Too little recorded movement" }
            if speedCoverage < 0.95 || !LearnedRangeEstimate.positive(s.speedIntegratedDistanceKm) { return "Movement coverage below 95%" }
            if abs(s.distanceKm! - s.speedIntegratedDistanceKm!) > Swift.max(0.3, s.distanceKm! * 0.25) { return "Distance readings disagree" }
            if count < 2 || count != s.sampleCount { return "Full ride samples unavailable" }
            let first = first!, end = endPoint!
            if first.elapsedMs < 0 || first.elapsedMs > LearnedRangeEstimate.endpointMs || end.elapsedMs > elapsed
                || elapsed - end.elapsedMs > LearnedRangeEstimate.endpointMs
                || !same(first.batteryPercent, s.startBatteryPercent) || !same(end.batteryPercent, s.endBatteryPercent)
                || !same(first.odometerKm, s.startOdometerKm) || !same(end.odometerKm, s.endOdometerKm) {
                return "Battery and distance endpoints missing"
            }
            if let pointRejection { return pointRejection }
            if Double(validSoc) < Double(counted) * 0.95 { return "Battery coverage below 95%" }
            return nil
        }

        private func same(_ a: Double?, _ b: Double?) -> Bool {
            guard let a, let b, a.isFinite, b.isFinite else { return false }
            return abs(a - b) < 0.000001
        }
    }

    static func positive(_ v: Double?) -> Bool { RideJava.finite(v) && v! > 0 }
    static func soc(_ v: Double?) -> Bool { RideJava.finite(v) && v! >= 0 && v! <= 100 }
    private static func min(_ a: Double?, _ b: Double?) -> Double? {
        guard let b, b.isFinite else { return a }
        return a.map { RideJava.min($0, b) } ?? b
    }
    private static func max(_ a: Double?, _ b: Double?) -> Double? {
        guard let b, b.isFinite else { return a }
        return a.map { RideJava.max($0, b) } ?? b
    }
}
