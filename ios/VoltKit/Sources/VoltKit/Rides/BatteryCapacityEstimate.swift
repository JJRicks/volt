// Port of BatteryCapacityEstimate.java: Usable ride energy, the battery-side energy recorded rides drew per full battery
// gauge (100 percentage points), plus the charge per gauge and a 90% range. Never a pack-health test: the gauge's 0-100%
// window is set by the battery controller, and voltage window, load, cold and gauge calibration all affect the result
// even with verified current direction. No missing energy is invented.
//
// Golden cases: ios/Parity/capacity-v1.json (tests/ParityExportCapacity.java). Sums run in the Java's order, so every
// figure from + - * / is exact; the 90% ranges pass through sqrt.
import Foundation

public enum BatteryCapacityEstimate {
    public static let DEFAULT_WINDOW_DAYS = 90
    public static let MIN_RIDE_DROP = 5.0, MIN_TOTAL_DROP = 60.0, MIN_COVERAGE = 0.95
    /// A single estimate needs this many rides in one evidence group; fewer rides vary by +-15%.
    public static let MIN_RIDES = 6
    /// Rides further than this from the median energy per gauge point (plus one point of rounding) are set aside: the
    /// gauge corrected itself during the ride. Needs OUTLIER_MIN_RIDES to judge.
    public static let OUTLIER_TOLERANCE = 0.25
    public static let OUTLIER_MIN_RIDES = 5
    static let GAUGE_JUMP = "battery gauge jumped during the ride"
    static let DAY: Int64 = 86_400_000, ENDPOINT_TOLERANCE_MS: Int64 = 3000, MAX_POINT_STEP_MS: Int64 = 30_000

    /// A ride as the estimate reads it: its summary and its analysis points (the trend's 600).
    public struct Ride: Sendable {
        public let summary: RideStore.Summary
        public let points: [RideStore.Point]
        public init(summary: RideStore.Summary, points: [RideStore.Point]) { self.summary = summary; self.points = points }
    }

    /// Charge accepted from a charge's first percentage change to displayed 100%, pooled.
    public struct ChargeEvidence: Equatable, Sendable {
        public let ah, points: Double
        public let sessions: Int
        public init(ah: Double, points: Double, sessions: Int) { self.ah = ah; self.points = points; self.sessions = sessions }
    }

    public struct Result: Sendable {
        /// The short UI state; measured evidence below supplies the details on tap.
        public let profileId, label: String
        /// Non-nil when analysis could not complete; distinct from completed, insufficient evidence.
        public let unavailableReason: String?
        /// Short (four words or fewer) most common rejection reason in English, or nil when none.
        public let reason: String?
        /// The same reason's catalog key, for display; nil when reason is.
        public let reasonKey: String?
        /// Battery points in the larger evidence group, toward MIN_TOTAL_DROP.
        public let progressPoints: Double
        public let estimatedUsableWh, estimatedLowWh, estimatedHighWh, throughputEquivalentWh, throughputLowWh, throughputHighWh: Double?
        /// Battery charge drawn per full gauge (Ah per 100 points), with its 90% range.
        public let ahPerGauge, ahPerGaugeLow, ahPerGaugeHigh: Double?
        /// Independent check: charge accepted per full gauge in completed charges.
        public let chargingAhPerGauge, percentOfAdvertised, throughputPercentOfAdvertised, advertisedWh: Double?
        public let minimumTemperatureC, maximumTemperatureC: Double?
        public let qualifiedRides, proxyRides, rejectedRides, windowDays, chargingSessions: Int
        public let batteryDropPoints, energyWh, proxyBatteryDropPoints, proxyEnergyWh, electricalCoverage: Double
        public let includesActive: Bool
        public let computedWallMs: Int64
        /// Each rejection reason (English, as data) and its count, in the order first met.
        public let rejectionReasons: [(String, Int)]

        /// The reason, as the card shows it (the current language).
        public var reasonText: String? { reasonKey.map { TextCatalog.string($0) } }

        /// label's catalog key and arguments (nil for an unavailable reason, which the caller already words).
        private let labelKey: String?
        private let labelArgs: [TextArg]
        /// The label as the card shows it, in the current language. label stays Java's English, which Android shows
        /// as it is (DashboardScreen's B5 deferral, its l10n baseline); the iPhone says the same words through
        /// ios_dashboard_capacity_label_*. An unavailable reason shows as the caller gave it.
        public var labelText: String {
            labelKey.map { TextCatalog.render($0, language: TextCatalog.language, args: labelArgs) } ?? label
        }

        fileprivate init(profileId: String?, advertisedWh: Double?, windowDays: Int, now: Int64, confirmed: Pool, proxy: Pool,
                         rejected: Counts, unavailable: String?, charging: ChargeEvidence?) {
            self.profileId = profileId ?? ""
            let advertised: Double? = BatteryCapacityEstimate.positive(advertisedWh) ? advertisedWh : nil
            self.advertisedWh = advertised
            self.windowDays = windowDays
            unavailableReason = unavailable
            computedWallMs = now
            qualifiedRides = confirmed.count
            proxyRides = proxy.count
            rejectedRides = rejected.items.reduce(0) { $0 + $1.1 }
            rejectionReasons = rejected.items
            batteryDropPoints = confirmed.drop
            energyWh = confirmed.energy
            proxyBatteryDropPoints = proxy.drop
            proxyEnergyWh = proxy.energy
            let usable: Double? = confirmed.enough() ? confirmed.energy * 100 / confirmed.drop : nil
            let throughput: Double? = proxy.enough() ? proxy.energy * 100 / proxy.drop : nil
            estimatedUsableWh = usable
            throughputEquivalentWh = throughput
            let energyRange: (Double, Double)? = usable != nil ? confirmed.range(useCharge: false) : nil
            let proxyRange: (Double, Double)? = throughput != nil ? proxy.range(useCharge: false) : nil
            estimatedLowWh = energyRange?.0
            estimatedHighWh = energyRange?.1
            throughputLowWh = proxyRange?.0
            throughputHighWh = proxyRange?.1
            let charged: Pool? = usable != nil ? confirmed : throughput != nil ? proxy : nil
            var perGauge: Double? = nil
            if let charged, charged.chargeDrop >= BatteryCapacityEstimate.MIN_TOTAL_DROP { perGauge = charged.charge * 100 / charged.chargeDrop }
            ahPerGauge = perGauge
            let ahRange: (Double, Double)? = perGauge == nil ? nil : charged?.range(useCharge: true)
            ahPerGaugeLow = ahRange?.0
            ahPerGaugeHigh = ahRange?.1
            if let charging, charging.points > 0 { chargingAhPerGauge = charging.ah * 100 / charging.points } else { chargingAhPerGauge = nil }
            chargingSessions = charging?.sessions ?? 0
            percentOfAdvertised = BatteryCapacityEstimate.ratio(usable, advertised)
            throughputPercentOfAdvertised = BatteryCapacityEstimate.ratio(throughput, advertised)
            let presented: Pool = usable != nil ? confirmed : throughput != nil ? proxy : confirmed.drop >= proxy.drop ? confirmed : proxy
            includesActive = presented.active
            electricalCoverage = presented.elapsed == 0 ? 0 : Double(presented.covered) / Double(presented.elapsed)
            minimumTemperatureC = presented.minTemperature
            maximumTemperatureC = presented.maxTemperature
            let progress: Double = Swift.max(confirmed.drop, proxy.drop)
            progressPoints = progress
            let common: String? = rejected.items.isEmpty ? nil : rejected.mostCommon()
            reason = common.flatMap { BatteryCapacityEstimate.shortReason($0) }
            reasonKey = common.flatMap { BatteryCapacityEstimate.shortReasonKey($0) }
            var key: String?, args: [TextArg] = []
            if let unavailable { label = unavailable }
            else if usable != nil { label = "Experimental estimate"; key = "ios_dashboard_capacity_label_estimate" }
            else if throughput != nil { label = "Proxy · not health"; key = "ios_dashboard_capacity_label_proxy" }
            else if confirmed.count + proxy.count > 0 {
                let larger: Pool = confirmed.drop >= proxy.drop ? confirmed : proxy
                if progress >= BatteryCapacityEstimate.MIN_TOTAL_DROP {
                    label = "\(larger.count) / \(BatteryCapacityEstimate.MIN_RIDES) rides"
                    key = "ios_dashboard_capacity_label_rides"
                    args = [.number(Int64(larger.count)), .number(Int64(BatteryCapacityEstimate.MIN_RIDES))]
                } else {
                    let points: Double = progress.rounded(.down), needed: Double = BatteryCapacityEstimate.MIN_TOTAL_DROP
                    label = String(format: "%.0f / %.0f pts", locale: Locale(identifier: "en_US_POSIX"), points, needed)
                    key = "ios_dashboard_capacity_label_points"
                    args = [.text(String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), points)),
                            .text(String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), needed))]
                }
            } else if !rejected.items.isEmpty { label = "No usable rides yet"; key = "ios_dashboard_capacity_label_no_usable" }
            else { label = "Record a longer ride"; key = "ios_dashboard_capacity_label_longer_ride" }
            labelKey = key; labelArgs = args
        }
    }

    /// Rejection reasons in the order first met (Java's LinkedHashMap).
    fileprivate struct Counts {
        var items: [(String, Int)] = []
        mutating func add(_ reason: String) {
            if let i = items.firstIndex(where: { $0.0 == reason }) { items[i].1 += 1 } else { items.append((reason, 1)) }
        }
        /// The first reason with the highest count ("insufficient data" with none).
        func mostCommon() -> String {
            var best = "insufficient data", count = 0
            for (reason, n) in items where n > count { best = reason; count = n }
            return best
        }
    }

    fileprivate struct Entry {
        let summary: RideStore.Summary
        let drop, energy: Double
        let charge: Double?
        init(_ summary: RideStore.Summary, _ energy: Double, _ charge: Double?) {
            self.summary = summary; drop = summary.batteryDropPercent ?? .nan; self.energy = energy; self.charge = charge
        }
    }

    fileprivate final class Pool {
        var entries: [Entry] = []
        var count = 0
        var drop = 0.0, energy = 0.0, charge = 0.0, chargeDrop = 0.0
        var elapsed: Int64 = 0, covered: Int64 = 0
        var active = false
        var minTemperature: Double?, maxTemperature: Double?

        func add(_ e: Entry) {
            let s = e.summary
            entries.append(e)
            count += 1
            drop += e.drop
            energy += e.energy
            if let c = e.charge { charge += c; chargeDrop += e.drop }
            elapsed += s.elapsedMs
            covered += s.electricalCoverageMs
            active = active || s.active
            minTemperature = BatteryCapacityEstimate.min(minTemperature, s.minimumTemperatureC)
            maxTemperature = BatteryCapacityEstimate.max(maxTemperature, s.maximumTemperatureC)
        }

        func enough() -> Bool { drop >= BatteryCapacityEstimate.MIN_TOTAL_DROP && count >= BatteryCapacityEstimate.MIN_RIDES }

        /// Jackknife (leave-one-ride-out) 90% range of the pooled per-gauge ratio. Wide when rides disagree; it reflects
        /// ride-to-ride spread, not unknown bias such as the gauge window.
        func range(useCharge: Bool) -> (Double, Double)? {
            let used: [Entry] = entries.filter { !useCharge || $0.charge != nil }
            let n = used.count
            var total = 0.0, points = 0.0
            for e in used { total += useCharge ? e.charge! : e.energy; points += e.drop }
            if n < 2 || !(points > 0) { return nil }
            let center: Double = total * 100 / points
            var mean = 0.0
            var leaveOut = [Double](repeating: 0, count: n)
            for i in 0..<n {
                let e = used[i]
                let rest: Double = points - e.drop
                if !(rest > 0) { return nil }
                let value: Double = useCharge ? e.charge! : e.energy
                leaveOut[i] = (total - value) * 100 / rest
                mean += leaveOut[i] / Double(n)
            }
            var variance = 0.0
            for value in leaveOut { variance += (value - mean) * (value - mean) }
            let spread: Double = variance * Double(n - 1) / Double(n)
            let half: Double = studentT90(n - 1) * spread.squareRoot()
            return (center - half, center + half)
        }
    }

    /// Two-sided 90% Student t critical values; conservative between listed degrees of freedom.
    static func studentT90(_ df: Int) -> Double {
        let dfs = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 15, 20, 30, 60]
        let ts = [6.314, 2.920, 2.353, 2.132, 2.015, 1.943, 1.895, 1.860, 1.833, 1.812, 1.782, 1.753, 1.725, 1.697, 1.671]
        if df < 1 { return ts[0] }
        for i in stride(from: dfs.count - 1, through: 0, by: -1) where df >= dfs[i] { return ts[i] }
        return ts[0]
    }

    public static func unavailable(profileId: String?, advertisedWh: Double?, windowDays: Int, reason: String, now: Int64) -> Result {
        Result(profileId: profileId, advertisedWh: advertisedWh, windowDays: boundedWindow(windowDays), now: now, confirmed: Pool(),
               proxy: Pool(), rejected: Counts(), unavailable: reason, charging: nil)
    }

    /// charging may be nil; it is shown beside, never mixed into, the ride-based estimate.
    public static func calculate(profileId: String?, rides: [Ride], advertisedWh: Double?, now: Int64,
                                 windowDays: Int = DEFAULT_WINDOW_DAYS, charging: ChargeEvidence? = nil) -> Result {
        let days = boundedWindow(windowDays)
        let confirmed = Pool(), proxy = Pool()
        var rejected = Counts()
        // One per recording (the newer of two snapshots), in the order first met.
        var order: [String] = []
        var unique: [String: Ride] = [:]
        for ride in rides {
            // A simulated ride (iPhone-only) is never energy evidence.
            guard let profileId, profileId == ride.summary.scooterId, !RideStore.simulated(profileId) else { continue }
            let id = ride.summary.id
            if let old = unique[id] {
                if newer(ride.summary, old.summary) { unique[id] = ride }
            } else { unique[id] = ride; order.append(id) }
        }
        var confirmedRides: [Entry] = [], proxyRides: [Entry] = []
        let since: Int64 = now - Int64(days) * DAY
        for id in order {
            guard let ride = unique[id] else { continue }
            let s = ride.summary
            if s.endWallMs < since { continue }
            if let reason = rejection(ride, now) { rejected.add(reason); continue }
            // A ride whose direction changed has no single sign for its points, so no charge figure.
            if s.directionConfirmed {
                let net: Double = s.netConsumptionWh ?? .nan
                let sign = drawSign(s)
                confirmedRides.append(Entry(s, net, sign == 0 ? nil : charge(ride, net, sign)))
            } else {
                let throughput: Double = s.measuredThroughputWh ?? .nan
                proxyRides.append(Entry(s, throughput, charge(ride, throughput, 0)))
            }
        }
        pool(confirmedRides, confirmed, &rejected)
        pool(proxyRides, proxy, &rejected)
        return Result(profileId: profileId, advertisedWh: advertisedWh, windowDays: days, now: now, confirmed: confirmed, proxy: proxy,
                      rejected: rejected, unavailable: nil, charging: charging)
    }

    /// Set aside rides whose energy per gauge point is far from the group's median.
    private static func pool(_ rides: [Entry], _ into: Pool, _ rejected: inout Counts) {
        var median = Double.nan
        if rides.count >= OUTLIER_MIN_RIDES {
            let ratios: [Double] = rides.map { $0.energy / $0.drop }.sorted()
            let n = ratios.count
            median = n % 2 == 1 ? ratios[n / 2] : (ratios[n / 2 - 1] + ratios[n / 2]) / 2
        }
        for e in rides {
            if median > 0 {
                let off: Double = abs(e.energy / e.drop - median) / median
                if off > OUTLIER_TOLERANCE + 1 / e.drop { rejected.add(GAUGE_JUMP); continue }
            }
            into.add(e)
        }
    }

    /// Battery charge (Ah) for the summary's energy: the analysis points supply the charge-weighted voltage, so charge
    /// stays consistent with the full-resolution journal energy. Points keep the scooter's sign: drawSign +1 or -1 turns
    /// draw positive and regeneration negative; 0 counts throughput both ways.
    static func charge(_ ride: Ride, _ energyWh: Double, _ drawSign: Int) -> Double? {
        var wh = 0.0, ah = 0.0
        var previous: RideStore.Point?
        for point in ride.points {
            if let p = previous, p.segment == point.segment, let power = p.powerW, power.isFinite, let volts = p.voltageV, volts.isFinite, volts > 0 {
                let step: Int64 = point.elapsedMs - p.elapsedMs
                if step > 0 && step <= MAX_POINT_STEP_MS {
                    let hours: Double = Double(step) / 3_600_000
                    let watts: Double = drawSign != 0 ? Double(drawSign) * power : abs(power)
                    wh += watts * hours
                    ah += watts / volts * hours
                }
            }
            previous = point
        }
        if !(wh > 0) || !(ah > 0) || !(energyWh > 0) { return nil }
        return energyWh * ah / wh
    }

    /// +1 or -1 for the recorded convention; 0 when unconfirmed or changed during the ride.
    static func drawSign(_ s: RideStore.Summary) -> Int {
        if s.directionChanges > 0 { return 0 }
        return s.currentDirection == "POSITIVE_IS_DRAW" ? 1 : s.currentDirection == "NEGATIVE_IS_DRAW" ? -1 : 0
    }

    private static func newer(_ next: RideStore.Summary, _ old: RideStore.Summary) -> Bool {
        if next.sampleCount != old.sampleCount { return next.sampleCount > old.sampleCount }
        if next.elapsedMs != old.elapsedMs { return next.elapsedMs > old.elapsedMs }
        return !next.active || old.active
    }

    private static func rejection(_ ride: Ride, _ now: Int64) -> String? {
        let s = ride.summary
        if s.endWallMs > now + 300_000 || s.endWallMs < s.startWallMs || s.clockDiscontinuities > 0 { return "recording clock changed" }
        if s.gapCount > 0 || s.recovered { return "recording has gaps or recovery" }
        if s.directionChanges > 0 { return "current direction changed during the ride" }
        if s.elapsedMs < 60_000 { return "record at least 1 minute" }
        guard finite(s.batteryDropPercent), validSoc(s.startBatteryPercent), validSoc(s.endBatteryPercent), let drop = s.batteryDropPercent else {
            return "battery end readings are missing"
        }
        if drop < MIN_RIDE_DROP { return "battery drop is below 5 percentage points" }
        if s.electricalCoverage < MIN_COVERAGE { return "electrical coverage is below 95%" }
        if s.movingMs < 30_000 { return "at least 30 seconds of measured movement is needed" }
        if !positive(s.measuredThroughputWh) { return "measured energy is unavailable" }
        if s.directionConfirmed && !positive(s.netConsumptionWh) { return "net measured energy is not positive" }
        guard ride.points.count >= 2, let first = ride.points.first, let last = ride.points.last else {
            return "endpoint power and battery readings are missing"
        }
        let misaligned = "power and battery readings do not align with both ride ends"
        if first.elapsedMs < 0 || first.elapsedMs > ENDPOINT_TOLERANCE_MS { return misaligned }
        let tail: Int64 = s.elapsedMs - last.elapsedMs
        if tail < 0 || tail > ENDPOINT_TOLERANCE_MS { return misaligned }
        if !finite(first.powerW) || !finite(last.powerW) || !validSoc(first.batteryPercent) || !validSoc(last.batteryPercent) { return misaligned }
        let firstSoc: Double = first.batteryPercent!, lastSoc: Double = last.batteryPercent!
        if abs(firstSoc - s.startBatteryPercent!) > 0.001 || abs(lastSoc - s.endBatteryPercent!) > 0.001 { return misaligned }
        var lowestSoc: Double = firstSoc
        var previousElapsed: Int64 = -1
        for point in ride.points {
            if point.elapsedMs < previousElapsed { return "recording clock changed" }
            previousElapsed = point.elapsedMs
            guard validSoc(point.batteryPercent), let soc = point.batteryPercent else { continue }
            if soc > lowestSoc + 1.000001 { return "battery gauge rebounded or rose while recording" }
            lowestSoc = Swift.min(lowestSoc, soc)
        }
        return nil
    }

    private static func boundedWindow(_ days: Int) -> Int { Swift.max(1, Swift.min(3650, days)) }
    private static func finite(_ v: Double?) -> Bool { v.map { $0.isFinite } ?? false }
    fileprivate static func positive(_ v: Double?) -> Bool { finite(v) && v! > 0 }
    private static func validSoc(_ v: Double?) -> Bool { finite(v) && v! >= 0 && v! <= 100 }
    fileprivate static func ratio(_ value: Double?, _ reference: Double?) -> Double? {
        guard let value, let reference else { return nil }
        return value / reference * 100
    }
    fileprivate static func min(_ a: Double?, _ b: Double?) -> Double? {
        guard finite(b), let b else { return a }
        guard let a else { return b }
        return Swift.min(a, b)
    }
    fileprivate static func max(_ a: Double?, _ b: Double?) -> Double? {
        guard finite(b), let b else { return a }
        guard let a else { return b }
        return Swift.max(a, b)
    }

    /// Four words or fewer for each rejection reason, in English: Result.reason, kept as data; the card shows the key's text.
    public static func shortReason(_ reason: String?) -> String? {
        shortReasonKey(reason).map { TextCatalog.render($0, language: "en") }
    }

    /// The catalog key of a rejection reason's short words, for the card's details.
    public static func shortReasonKey(_ reason: String?) -> String? {
        guard let reason else { return nil }
        switch reason {
        case "recording clock changed": return "charging_capacity_reason_clock"
        case "recording has gaps or recovery": return "charging_capacity_reason_gaps"
        case "current direction changed during the ride": return "charging_capacity_reason_direction"
        case "record at least 1 minute": return "charging_capacity_reason_short"
        case "battery end readings are missing": return "charging_capacity_reason_battery_ends"
        case "battery drop is below 5 percentage points": return "charging_capacity_reason_drop"
        case "electrical coverage is below 95%": return "charging_capacity_reason_coverage"
        case "at least 30 seconds of measured movement is needed": return "charging_capacity_reason_movement"
        case "measured energy is unavailable": return "charging_capacity_reason_no_energy"
        case "net measured energy is not positive": return "charging_capacity_reason_no_net_energy"
        case "endpoint power and battery readings are missing": return "charging_capacity_reason_end_readings"
        case "power and battery readings do not align with both ride ends": return "charging_capacity_reason_misaligned"
        case "battery gauge rebounded or rose while recording": return "charging_capacity_reason_gauge_rose"
        case GAUGE_JUMP: return "charging_capacity_reason_gauge_jumped"
        default: return "charging_capacity_reason_insufficient"
        }
    }
}
