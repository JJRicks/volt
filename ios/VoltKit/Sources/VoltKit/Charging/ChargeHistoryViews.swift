// Ports of the charge history's Android-free logic: ChargeEstimateHistory.java (saved predictions against the observed
// finish on one elapsed-time axis), ChargeChartData.java (a saved recording as the shared chart's series),
// ChargeHistoryBars.java (Battery & charging's HISTORY card) and ChargeTraceDetail.java (the chart cursor's estimate
// line on the narrow-label ladder). Pure: the screens hand in a recording (ChargeLibrary.recording / history) and
// measured widths, and draw what comes back. ios/Parity/charging-views-v1.json holds Java's answers.
import Foundation

// MARK: - ChargeEstimateHistory

/// Saved predictions and observed completion on a stable elapsed-time axis. No estimation here.
public enum ChargeEstimateHistory {
    public typealias Store = ChargeSessionStore

    public struct Point: Sendable {
        public let elapsedMinutes: Double
        public let wallMs: Int64
        public let remainingMinutes, actualRemainingMinutes: Double?
        public let predictedFinishWallMs, actualFinishWallMs: Int64?
        /// The prediction line breaks before this point; actualGap: the recording itself does.
        public let gap, actualGap: Bool
        public let estimate: Store.Estimate?
    }

    /// The full-charge comparison ends at the observed displayed 100%, not a guessed balancing or charger shutoff time.
    /// A lower configured cutoff is never compared against 100%. Every original sample is retained; missing estimates
    /// and recovery gaps break the trace.
    public static func build(_ session: Store.HistorySession?, toLimit: Bool) -> [Point] {
        guard let session else { return [] }
        var result: [Point] = []
        var previousMono: Int64 = 0
        var previousRemaining: Double?, previousTarget: Double?
        var previousVersion: String?
        var skipped = false
        for sample in session.points {
            if sample.mono < session.startedMono || sample.mono &- session.startedMono > Store.MAX_SESSION_MS || sample.mono <= previousMono {
                skipped = true; continue
            }
            let saved = sample.estimate
            let remaining: Double? = saved == nil ? nil : toLimit ? saved!.remainingMinutesToLimit : saved!.remainingMinutesToFull
            let version = saved?.version
            let target = saved?.targetPercent
            let wall = session.clockAt(sample.mono)
            var predicted: Int64?
            if let remaining, remaining <= Double(Int64.max &- wall) / 60000 {
                let duration = ChargeViewJava.round(remaining * 60000)
                if duration >= 0 && duration <= Int64.max &- wall { predicted = wall + duration }
            }
            var actualFinish = session.observedCompleteWall
            if toLimit && (target == nil || target! != 100) { actualFinish = nil }
            var actual: Double?
            if actualFinish != nil, let complete = session.observedCompleteMono { actual = Double(complete &- sample.mono) / 60000 }
            let actualGap = sample.gap || previousMono == 0 || skipped || sample.mono &- previousMono > Store.MAX_GAP_MS
            let gap = actualGap || previousRemaining == nil || version != previousVersion || (toLimit && target != previousTarget)
            result.append(Point(elapsedMinutes: Double(sample.mono &- session.startedMono) / 60000, wallMs: wall, remainingMinutes: remaining,
                                actualRemainingMinutes: actual, predictedFinishWallMs: predicted, actualFinishWallMs: actualFinish,
                                gap: gap, actualGap: actualGap, estimate: saved))
            previousMono = sample.mono; previousRemaining = remaining; previousTarget = target; previousVersion = version; skipped = false
        }
        return result
    }
}

// MARK: - ChargeChartData

/// Recorded charge values adapted to the shared ride chart (RideChartData.Series), without running an estimator.
public enum ChargeChartData {
    public typealias Store = ChargeSessionStore
    public static let POWER = "power_w", BATTERY = "battery_percent", FINISH = "estimated_finish", COUNTDOWN = "estimated_countdown"
    public static let VOLTAGE = "voltage_v", CURRENT = "current_a", TEMPERATURE = "temperature_c"
    public static let LIMIT_FINISH = "limit_finish", LIMIT_COUNTDOWN = "limit_countdown", LIMIT = "charge_limit"
    public static let OBSERVED_FINISH = "observed_finish", OBSERVED_COUNTDOWN = "observed_countdown"
    static let KEYS = [POWER, BATTERY, FINISH, COUNTDOWN, VOLTAGE, CURRENT, TEMPERATURE, LIMIT_FINISH, LIMIT_COUNTDOWN, LIMIT,
                       OBSERVED_FINISH, OBSERVED_COUNTDOWN]
    /// Java's LABELS: the English names a series keeps (Series.label).
    static let LABELS = ["Power", "Battery %", "Est. finish time", "Est. countdown time", "Voltage", "Current", "Temperature",
                         "Est. finish at limit", "Est. countdown to limit", "Charge limit", "Observed finish", "Actual countdown"]
    /// The legend's catalog keys, by index (Java's LABEL_IDS).
    static let LABEL_KEYS = ["readings_chart_power", "readings_chart_battery", "readings_chart_est_finish", "readings_chart_est_countdown",
                             "readings_chart_voltage", "readings_chart_current", "readings_chart_temperature", "readings_chart_est_finish_limit",
                             "readings_chart_est_countdown_limit", "readings_chart_charge_limit", "readings_chart_observed_finish",
                             "readings_chart_actual_countdown"]
    static let COLORS: [UInt32] = [0xffe69f00, 0xfff0e442, 0xff009e73, 0xff56b4e9, 0xffcc79a7, 0xffd55e00, 0xff999999, 0xff87c89e,
                                   0xff9582d0, 0xffb99c39, 0xff0072b2, 0xffe5a6be]
    /// UnitCode's data spellings the chart uses.
    public static let UNIT_TIME = "Time", UNIT_MINUTE = "min"

    /// One charge chart series: the shared chart's series with its legend name.
    public struct Series {
        public let chart: RideChartData.Series
        /// Java's English label, and the catalog key the legend shows (in the current language: `legend`).
        public let label, labelKey: String
        public var key: String { chart.key }
        public var legend: String { TextCatalog.string(labelKey) }
    }

    /// The series the chart starts with.
    public static func defaults() -> [String] { [POWER, BATTERY, FINISH, COUNTDOWN, OBSERVED_FINISH] }

    /// Sample times are elapsed milliseconds. "Time" values are epoch milliseconds on the recording's stable wall-clock
    /// anchor. The first seven series always exist, including unavailable saved estimates in old recordings. Cutoff
    /// comparisons exist only when a lower target was recorded; observed comparisons require a witnessed 100% endpoint.
    public static func build(_ session: Store.HistorySession?, fahrenheit: Bool) -> [Series] {
        guard let session else { return [] }
        let full = ChargeEstimateHistory.build(session, toLimit: false)
        let limit = ChargeEstimateHistory.build(session, toLimit: true)
        var values = [[RideChartData.Value]](repeating: [], count: KEYS.count)
        var previousMono: Int64 = 0
        var position = 0, physicalSegment = 0, fullSegment = 0, limitSegment = 0, targetSegment = 0
        var previousTarget: Double?
        var lowerTarget = false
        func add(_ index: Int, _ time: Int64, _ value: Double?, _ segment: Int) {
            let kept: Double? = value != nil && value!.isFinite ? value : nil
            values[index].append(RideChartData.Value(time: time, value: kept, segment: segment))
        }
        func number(_ value: Int64?) -> Double? { value.map { Double($0) } }
        for sample in session.points {
            // Match the estimator-history clock filtering so all categories share a timeline.
            if sample.mono < session.startedMono || sample.mono &- session.startedMono > Store.MAX_SESSION_MS || sample.mono <= previousMono { continue }
            let prediction = full[position], cutoff = limit[position]
            position += 1
            let elapsed = sample.mono &- session.startedMono
            let target = sample.estimate?.targetPercent
            if prediction.actualGap { physicalSegment += 1 }
            if prediction.gap { fullSegment += 1 }
            if cutoff.gap { limitSegment += 1 }
            if prediction.actualGap || target != previousTarget { targetSegment += 1 }
            if let target, target < 100 { lowerTarget = true }
            add(0, elapsed, sample.power, physicalSegment)
            add(1, elapsed, sample.batteryPercent, physicalSegment)
            add(2, elapsed, number(prediction.predictedFinishWallMs), fullSegment)
            add(3, elapsed, prediction.remainingMinutes, fullSegment)
            add(4, elapsed, sample.voltage, physicalSegment)
            add(5, elapsed, sample.current, physicalSegment)
            add(6, elapsed, sample.temperature.map { DisplayTemperature.fromCelsius($0, fahrenheit ? "f" : "c") }, physicalSegment)
            add(7, elapsed, number(cutoff.predictedFinishWallMs), limitSegment)
            add(8, elapsed, cutoff.remainingMinutes, limitSegment)
            add(9, elapsed, target, targetSegment)
            add(10, elapsed, number(prediction.actualFinishWallMs), physicalSegment)
            add(11, elapsed, prediction.actualRemainingMinutes, physicalSegment)
            previousMono = sample.mono; previousTarget = target
        }
        // Estimated and observed versions of one quantity must share a scale to be comparable.
        let finishScale = range(FINISH, UNIT_TIME, values[2], values[10])
        let countdownScale = range(COUNTDOWN, UNIT_MINUTE, values[3], values[11])
        var result: [Series] = []
        for i in KEYS.indices {
            if i >= 7 && i <= 9 && !lowerTarget { continue }
            if i >= 10 && session.observedCompleteMono == nil { continue }
            let unit = unitOf(i, fahrenheit: fahrenheit)
            let scale = i == 2 || i == 10 ? finishScale : i == 3 || i == 11 ? countdownScale : range(KEYS[i], unit, values[i], [])
            let chart = RideChartData.Series(key: KEYS[i], unit: unit, color: COLORS[i], index: i, values: values[i], scale: scale)
            result.append(Series(chart: chart, label: LABELS[i], labelKey: LABEL_KEYS[i]))
        }
        return result
    }

    static func unitOf(_ i: Int, fahrenheit: Bool) -> String {
        switch i {
        case 0: return "W"
        case 1, 9: return "%"
        case 2, 7, 10: return UNIT_TIME
        case 3, 8, 11: return UNIT_MINUTE
        case 4: return "V"
        case 5: return "A"
        default: return fahrenheit ? "°F" : "°C"
        }
    }

    /// The scale of a series (and its observed twin). Goes through ChartScale.range (log10 and pow for minutes).
    static func range(_ key: String, _ unit: String, _ first: [RideChartData.Value], _ second: [RideChartData.Value]) -> ChartScale.Range {
        var low = Double.infinity, high = -Double.infinity
        for list in [first, second] {
            for value in list { if let v = value.value, v.isFinite { low = chMin(low, v); high = chMax(high, v) } }
        }
        if !low.isFinite { low = 0; high = unit == UNIT_TIME ? 60000 : 1 }
        if unit == UNIT_TIME {
            // Constant finish times still need useful clock labels rather than millisecond ticks.
            let center = low / 2 + high / 2
            let half = chMax(30000, high / 2 - low / 2)
            return ChartScale.range(metric: key, unit: unit, absolute: false, low: center - half, high: center + half)
        }
        if unit == UNIT_MINUTE { return ChartScale.range(metric: key, unit: unit, absolute: true, low: 0, high: chMax(1, high)) }
        return ChartScale.range(metric: key, unit: unit, absolute: unit == "%", low: low, high: high)
    }
}

// MARK: - ChargeHistoryBars

/// Battery & charging's HISTORY card: the recent charges as a row of small bars, newest on the right, and the last
/// charge's summary line under them. Each bar is one saved recording, its fill the battery points it gained over 0-100.
public enum ChargeHistoryBars {
    public static let GAP_DP = 12, MIN_BAR_DP = 28
    public static let MIN_BARS = 4, MAX_BARS = 12
    public static let MIN_FILL = 0.06
    public static let TRACK_DP = 50
    /// The Layout Plan's seven bars: the card keeps this many slots while there are fewer charges.
    public static let PLAN_BARS = 7

    /// One saved charge: the first and last battery percent it recorded, and how long it ran.
    public struct Charge: Equatable, Sendable {
        public let from, to: Double
        public let ms: Int64
        public init(from: Double, to: Double, ms: Int64) { self.from = from; self.to = to; self.ms = Swift.max(0, ms) }
        /// Points gained, 0 when the recording ended lower or has no battery samples.
        public func gained() -> Double { from.isFinite && to.isFinite ? chMax(0, to - from) : 0 }
        public func measured() -> Bool { from.isFinite && to.isFinite }
    }

    /// A recording's charge from its summary (a light HistorySession is enough), or nil for none.
    public static func of(_ session: ChargeSessionStore.HistorySession?) -> Charge? {
        guard let session else { return nil }
        return Charge(from: session.firstPercent, to: session.lastPercent, ms: session.lastSampleMono &- session.startedMono)
    }

    /// How many bars a card with this much room inside its padding shows (dp).
    public static func maxBars(_ innerWidthDp: Float) -> Int {
        if !(innerWidthDp > 0) { return MIN_BARS }
        let fit = ChargeViewJava.int(Double(((innerWidthDp + Float(GAP_DP)) / Float(MIN_BAR_DP + GAP_DP))).rounded(.down))
        return Swift.max(MIN_BARS, Swift.min(MAX_BARS, fit))
    }

    /// How many slots the card draws: one per charge, at least PLAN_BARS, at most what fits.
    public static func slots(_ innerWidthDp: Float, _ charges: Int) -> Int { Swift.min(maxBars(innerWidthDp), Swift.max(PLAN_BARS, charges)) }

    /// Each bar's width (dp) once `count` bars share the room with GAP_DP between them.
    public static func barWidth(_ innerWidthDp: Float, _ count: Int) -> Float {
        if count <= 0 || !(innerWidthDp > 0) { return 0 }
        let room: Float = innerWidthDp - Float(GAP_DP * (count - 1))
        return ChargeViewJava.max(0, room / Float(count))
    }

    /// The bars' fills, oldest to newest, `slots` long; -1 for a slot with no charge, drawn as the track.
    public static func fills(_ newestFirst: [Charge?]?, _ slots: Int) -> [Double] {
        var out = [Double](repeating: -1, count: Swift.max(0, slots))
        guard let newestFirst, slots > 0 else { return out }
        var shown: [Charge] = []
        for c in newestFirst {
            if let c { shown.append(c) }
            if shown.count == slots { break }
        }
        shown.reverse()
        let start = slots - shown.count
        for (i, c) in shown.enumerated() { out[start + i] = chMax(MIN_FILL, chMin(1, c.gained() / 100)) }
        return out
    }

    /// What the HISTORY card's line under the bars says.
    public enum Line: String, Sendable {
        /// The last charge's span and duration: last(...) has one.
        case last = "LAST"
        /// "No saved charge recordings yet.": the read worked and there are none (or no scooter is chosen).
        case empty = "EMPTY"
        /// "No battery samples": recordings exist (drawn as bars), none with a battery sample.
        case noSamples = "NO_SAMPLES"
        /// "Could not load recordings.": the read failed, which is not "none".
        case failed = "FAILED"
    }

    public static func line(failed: Bool, _ newestFirst: [Charge?]?) -> Line {
        if failed { return .failed }
        if last(newestFirst) != nil { return .last }
        if let newestFirst { for c in newestFirst where c != nil { return .noSamples } }
        return .empty
    }

    /// The charge the summary line describes: the newest one with battery samples, or nil.
    public static func last(_ newestFirst: [Charge?]?) -> Charge? {
        guard let newestFirst else { return nil }
        for c in newestFirst { if let c, c.measured() { return c } }
        return nil
    }
}

// MARK: - ChargeTraceDetail

/// The charge chart's estimate detail under a cursor reading, kept inside its row's width on the narrow-label ladder:
/// the whole line with the full version on one line; else wrapped, when the version fits a line of its own; else the
/// version's first part; else no version. A shown version never breaks inside. Text is never shrunk.
public enum ChargeTraceDetail {
    public enum Rung: String, Sendable { case full = "FULL", wrapped = "WRAPPED", shortVersion = "SHORT_VERSION", noVersion = "NO_VERSION" }

    /// A word joiner: no line break after a hyphen.
    static let JOIN = "\u{2060}"

    /// The version's first dotted part, with "…" when there was more, its hyphens joined. Nil for no version.
    public static func shortVersion(_ version: String?) -> String? {
        guard let version else { return nil }
        let trimmed = javaTrim(version)
        if trimmed.isEmpty { return nil }
        let units = Array(trimmed.utf16)
        if let dot = units.firstIndex(of: 0x2E), dot > 0 {
            return joined(String(decoding: units[0..<dot], as: UTF16.self) + "\u{2026}")
        }
        return joined(trimmed)
    }

    /// The version with every hyphen joined to what follows.
    public static func joined(_ version: String) -> String { version.replacingOccurrences(of: "-", with: "-" + JOIN) }

    /// The version as a rung shows it, or nil.
    public static func shown(_ version: String?, _ rung: Rung) -> String? {
        guard let version, rung != .noVersion else { return nil }
        if rung == .shortVersion { return shortVersion(version) }
        return rung == .wrapped ? joined(version) : version
    }

    /// fullLine: the whole detail's width on one line; version: the full version's own width; shortVersion: the short
    /// version's width; NaN for either with none; room: the width the line may take.
    public static func pick(fullLine: Float, version: Float, shortVersion: Float, room: Float) -> Rung {
        if !(room > 0) { return .noVersion }
        if fullLine <= room { return .full }
        if version.isFinite && version <= room { return .wrapped }
        if shortVersion.isFinite && shortVersion <= room { return .shortVersion }
        return .noVersion
    }

    /// Java's String.trim: drops UTF-16 units at or below a space from both ends.
    static func javaTrim(_ s: String) -> String {
        let units = Array(s.utf16)
        var start = 0, end = units.count
        while start < end && units[start] <= 0x20 { start += 1 }
        while end > start && units[end - 1] <= 0x20 { end -= 1 }
        return String(decoding: units[start..<end], as: UTF16.self)
    }
}
