// Port of RidingValues.java: riding mode's live values, derived from Telemetry readings (a number and when it was
// measured). No clock of its own: every call takes the monotonic time. It tracks each reading's interval (an EMA of the
// gaps between new samples), staleness, the 30 s efficiency with the recording rules' 80 % coverage gate, ride energy,
// peak draw and regen, the power scale, a 120 s trace buffer and recording time. Nothing here extrapolates past the
// latest real reading or invents a zero. The arithmetic is the Java's, in its order and types, so results are equal.
//
// Names: Java's RidingValues.Range is RangeReading here (Swift's Range), and RangeSource is a closure.

public final class RidingValues {
    public static let RIDE_NOMINAL_MS: Int64 = 1000
    public static let RECORDING_ELECTRICAL_MS: Int64 = 2000
    public static let MIN_INTERVAL_MS: Int64 = 250, MAX_INTERVAL_MS: Int64 = 30000
    public static let EMA_ALPHA = 0.25
    public static let STALE_INTERVALS: Int64 = 3
    public static let SPEED_GONE_MS: Int64 = 6000
    public static let BATTERY_AMBER_BELOW = 30.0, BATTERY_RED_BELOW = 15.0
    public static let EFFICIENCY_WINDOW_MS: Int64 = 30000
    public static let EFFICIENCY_COVERAGE = 0.8
    public static let EFFICIENCY_MIN_KM = 0.02
    public static let TRACE_KEEP_MS: Int64 = 120_000
    public static let GAP_INTERVALS = 3
    public static let MIN_GAP_MS: Int64 = 3000
    public static let INFERRED_DRAW_MIN_W = 1200.0
    public static let INFERRED_DRAW_REGEN_FACTOR = 1.5

    public static let SPEED_KEY = "speed_kmh", POWER_KEY = "power_w", SIGN_KEY = "current_sign_state",
        TRIP_MINUTES_KEY = "trip_minutes", TRIP_KM_KEY = "trip_km", MAX_SPEED_KEY = "maximum_speed_kmh",
        BATTERY_KEY = "battery_percent", SCOOTER_RANGE_KEY = "remaining_range_km"
    static let RIDE_KEYS: Set<String> = [SPEED_KEY, "trip_km", TRIP_MINUTES_KEY, "maximum_speed_kmh", "average_speed_kmh", "odometer_km"]
    static let ELECTRICAL_KEYS: Set<String> = [POWER_KEY, "voltage_v", "current_a", "temperature_c"]
    /// Every reading riding mode uses. Others are ignored.
    public static let KEYS: Set<String> = RIDE_KEYS.union(ELECTRICAL_KEYS)
        .union([BATTERY_KEY, SCOOTER_RANGE_KEY, "driving_mode", SIGN_KEY, "warning_code"])
    public static let EXPANDED_RIDE_REPORT = 0x92
    static let INFERENCE_SPEED_MAX_AGE_MS: Int64 = 3000

    public enum Band: Int, Sendable, Comparable {
        case GREEN, AMBER, RED
        public static func < (a: Band, b: Band) -> Bool { a.rawValue < b.rawValue }
    }

    /// How a power reading's direction is known (see RidingValues.java); raw values are Java's ordinals.
    public enum Direction: Int, Sendable, CaseIterable {
        case DRAW, REGEN, UNKNOWN, DRAW_INFERRED, REGEN_INFERRED
        public var unsigned: Bool { self == .UNKNOWN || self == .DRAW_INFERRED || self == .REGEN_INFERRED }
        public var knownOrInferred: Bool { self != .UNKNOWN && self != .REGEN_INFERRED }
        public var regen: Bool { self == .REGEN || self == .REGEN_INFERRED }
    }

    /// One reading as riding mode sees it.
    public struct Reading: Sendable, Equatable {
        public let value: Double
        public let updatedMs, intervalMs, ageMs: Int64
        public let sourceCmd: Int
        public let stale: Bool
        init(_ value: Double, _ updatedMs: Int64, _ intervalMs: Int64, _ ageMs: Int64, _ sourceCmd: Int) {
            self.value = value; self.updatedMs = updatedMs; self.intervalMs = intervalMs; self.ageMs = ageMs; self.sourceCmd = sourceCmd
            stale = ageMs > RidingValues.STALE_INTERVALS * intervalMs
        }
    }

    /// Speed: nil kmh once it's gone, with the last value kept for "last 18.4".
    public struct Speed: Sendable, Equatable {
        public let kmh, lastKmh: Double?
        /// True only for the expanded ride report (0x92); 0x91 sends whole units.
        public let tenths: Bool
        public let stale: Bool
    }

    /// Power for the bar: nil watts when stale.
    public struct Power: Sendable, Equatable {
        public let watts: Double?
        public let countedWatts: Double?
        public let direction: Direction
        public let peakDrawW, peakRegenW, peakInferredRegenW: Double
    }

    public struct Efficiency: Sendable, Equatable {
        public let whPerKm: Double?
        public let coverage: Double
        public let directionConfirmed, directionKnownOrInferred: Bool
    }

    /// A range reading: km (nil when unavailable), how sure (0 to 1) and which estimator (RidingValues.Range).
    public struct RangeReading: Sendable, Equatable {
        public static let PACE = "pace", SCOOTER = "scooter", VOLT = "volt", PLACEHOLDER = "placeholder"
        public let km: Double?
        public let confidence: Double
        public let source: String
        public init(_ km: Double?, _ confidence: Double, _ source: String) {
            self.km = km; self.confidence = Swift.max(0, Swift.min(1, confidence)); self.source = source
        }
    }
    public typealias RangeSource = (Int64) -> RangeReading
    public static let PACE_PLACEHOLDER: RangeSource = { _ in RangeReading(nil, 0, RangeReading.PLACEHOLDER) }

    public struct TracePoint: Sendable, Equatable {
        public let t: Int64
        public let value: Double
        public let gapBefore, directionUnknown, directionUnconfirmed: Bool
    }

    /// The power bar's scale: 1,000 W draw to start, growing to the observed peak rounded up to 250 W. Regen has its own.
    public final class PowerScale {
        public static let DRAW_START_W = 1000.0, REGEN_START_W = 500.0, STEP_W = 250.0
        public static let DRAW_CAP_W = 6000.0, REGEN_CAP_W = 3000.0
        public internal(set) var drawW = DRAW_START_W, regenW = REGEN_START_W
        public init() {}
        public init(drawW: Double, regenW: Double) {
            self.drawW = PowerScale.clamp(drawW, PowerScale.DRAW_START_W, PowerScale.DRAW_CAP_W)
            self.regenW = PowerScale.clamp(regenW, PowerScale.REGEN_START_W, PowerScale.REGEN_CAP_W)
        }
        static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { !v.isFinite ? lo : Swift.max(lo, Swift.min(hi, v)) }
        /// Grows the scale for this reading; true when it changed and should be saved.
        @discardableResult
        public func observe(_ watts: Double, _ direction: Direction) -> Bool {
            if !watts.isFinite { return false }
            let magnitude = Swift.abs(watts)
            if direction == .REGEN {
                if magnitude <= regenW || magnitude > PowerScale.REGEN_CAP_W { return false }
                regenW = Swift.min(PowerScale.REGEN_CAP_W, (magnitude / PowerScale.STEP_W).rounded(.up) * PowerScale.STEP_W)
            } else {
                if magnitude <= drawW || magnitude > PowerScale.DRAW_CAP_W { return false }
                drawW = Swift.min(PowerScale.DRAW_CAP_W, (magnitude / PowerScale.STEP_W).rounded(.up) * PowerScale.STEP_W)
            }
            return true
        }
    }

    private final class Track {
        var value = 0.0
        var updatedMs: Int64 = -1
        var sourceCmd = -1
        var intervalMs = 0.0
        var nominalMs: Int64 = 0
    }
    private struct SpeedSample { let t: Int64; let gap: Bool; var kmh: Double }
    private struct PowerSample { let t: Int64; let gap: Bool; var watts: Double; var direction: Direction }

    private var tracks: [String: Track] = [:]
    private var rideNominalMs = RIDE_NOMINAL_MS, electricalNominalMs = RECORDING_ELECTRICAL_MS
    private var speedSamples: [SpeedSample] = [], powerSamples: [PowerSample] = []
    public let scale: PowerScale
    private var scaleChanged = false, simulated = false
    private var sign = PowerSign()
    private var rideEnergy = 0.0, unconfirmedEnergy = 0.0, inferredDraw = 0.0, peakDrawW = 0.0, peakRegenW = 0.0, peakInferredRegenW = 0.0
    private let inference = RegenInference.Live()
    private static let NO_LINK_YET = Int.min
    private var inferenceSegment = 0, linkGeneration = NO_LINK_YET
    private var inferenceFloorMs: Int64 = -1
    private var lastSegmentWh = 0.0, lastSegmentUnconfirmedWh = 0.0, lastSegmentInferredWh = 0.0
    private var peakDrawBeforeW = 0.0, peakRegenBeforeW = 0.0, peakInferredRegenBeforeW = 0.0, scaleDrawBeforeW = 0.0, scaleRegenBeforeW = 0.0
    private var lastSegmentPreviousW = 0.0
    private var lastSegmentPreviousDirection = Direction.UNKNOWN
    private var lastSegmentPreviousMs: Int64 = -1
    private var lastSpeedKmh: Double?
    private var lastSpeedTenths = false
    /// Faster live readings (FastSpeedReads): the newest 0x71 speed and its time, for what riding mode shows only; -1 for none.
    private var fastKmh = Double.nan
    private var fastMs: Int64 = -1
    private var fastIntervalMs = Double(RidingValues.FAST_NOMINAL_MS)
    private var recordingStartMs: Int64?
    private var ranges: [String: RangeSource] = [:]

    public convenience init() { self.init(PowerScale()) }
    public init(_ scale: PowerScale) {
        self.scale = scale
        ranges[RidingLayout.RANGE_AT_PACE] = RidingValues.PACE_PLACEHOLDER
        ranges[RidingLayout.RANGE_SCOOTER] = { [unowned self] now in
            let r = self.reading(RidingValues.SCOOTER_RANGE_KEY, now)
            return RangeReading(r?.value, r == nil || r!.stale ? 0 : 1, RangeReading.SCOOTER)
        }
        ranges[RidingLayout.RANGE_VOLT] = { _ in RangeReading(nil, 0, RangeReading.VOLT) }
    }

    /// Expected intervals: the ride push, and the battery read. A change restarts the measured interval of the affected readings.
    public func setNominalIntervals(rideMs: Int64, electricalMs: Int64) {
        rideNominalMs = Swift.max(RidingValues.MIN_INTERVAL_MS, rideMs)
        electricalNominalMs = Swift.max(RidingValues.MIN_INTERVAL_MS, electricalMs)
        for (key, track) in tracks {
            let n = nominal(key)
            if track.nominalMs != n { track.nominalMs = n; track.intervalMs = Double(n) }
        }
    }
    private func nominal(_ key: String) -> Int64 {
        RidingValues.RIDE_KEYS.contains(key) ? rideNominalMs : RidingValues.ELECTRICAL_KEYS.contains(key) ? electricalNominalMs
            : Swift.max(rideNominalMs, electricalNominalMs)
    }

    /// Plugs in a range estimator for RANGE_AT_PACE or RANGE_VOLT (or replaces the scooter's).
    public func setRangeSource(_ contentId: String, _ source: RangeSource?) {
        guard let source else { return }
        if contentId == RidingLayout.RANGE_AT_PACE || contentId == RidingLayout.RANGE_SCOOTER || contentId == RidingLayout.RANGE_VOLT {
            ranges[contentId] = source
        }
    }
    /// The reading a range spot shows, or nil for a content that isn't a range.
    public func range(_ contentId: String, _ nowMs: Int64) -> RangeReading? { ranges[contentId].map { $0(nowMs) } }

    /// The connection the next snapshot comes from, and when that connection began.
    public func setLinkGeneration(_ generation: Int, connectionStartMs: Int64) {
        if linkGeneration != RidingValues.NO_LINK_YET && generation != linkGeneration {
            inferenceSegment += 1; inferenceFloorMs = Swift.max(inferenceFloorMs, connectionStartMs)
        }
        linkGeneration = generation
    }

    /// Feeds every reading in a Telemetry snapshot: the sign first, power last.
    public func update(_ metrics: [Metric]) {
        for pass in 0..<3 {
            for m in metrics {
                guard let value = m.numericValue, m.updatedMs >= 0, RidingValues.KEYS.contains(m.key) else { continue }
                let want = m.key == RidingValues.SIGN_KEY ? 0 : m.key == RidingValues.POWER_KEY ? 2 : 1
                if pass == want { sample(m.key, value, m.sourceCmd, m.updatedMs) }
            }
        }
    }

    /// One reading. Older than the last for its key is ignored; the same time is a correction.
    public func sample(_ key: String, _ value: Double, _ sourceCmd: Int, _ updatedMs: Int64) {
        if !RidingValues.KEYS.contains(key) || !value.isFinite || updatedMs < 0 { return }
        if key == RidingValues.SIGN_KEY { sign.signState(value) }
        else if key == RidingValues.POWER_KEY || key == "current_a" { sign.current(value) }
        let t: Track
        if let existing = tracks[key] {
            t = existing
            if updatedMs < t.updatedMs { return }
            if updatedMs == t.updatedMs { correct(key, value, t); return }
        } else {
            t = Track(); t.nominalMs = nominal(key); t.intervalMs = Double(t.nominalMs); tracks[key] = t
        }
        let previous = t.updatedMs
        if previous >= 0 {
            let gap = updatedMs - previous
            let limit = Double(RidingValues.GAP_INTERVALS) * Swift.max(t.intervalMs, Double(t.nominalMs))
            if Double(gap) <= limit {
                let ema = t.intervalMs * (1 - RidingValues.EMA_ALPHA) + Double(gap) * RidingValues.EMA_ALPHA
                t.intervalMs = RidingValues.clampInterval(ema)
            }
        }
        t.value = value; t.updatedMs = updatedMs; t.sourceCmd = sourceCmd
        if key == RidingValues.SPEED_KEY {
            lastSpeedKmh = value; lastSpeedTenths = sourceCmd == RidingValues.EXPANDED_RIDE_REPORT
            let gap = !speedSamples.isEmpty && updatedMs - speedSamples.last!.t > RidingValues.gapMs(t)
            speedSamples.append(SpeedSample(t: updatedMs, gap: gap, kmh: value))
            while let first = speedSamples.first, updatedMs - first.t > RidingValues.TRACE_KEEP_MS { speedSamples.removeFirst() }
        } else if key == RidingValues.POWER_KEY {
            powerSample(value, updatedMs, previous, t)
        }
    }
    public static func clampInterval(_ ms: Double) -> Double {
        Swift.max(Double(MIN_INTERVAL_MS), Swift.min(Double(MAX_INTERVAL_MS), ms))
    }
    private static func gapMs(_ t: Track) -> Int64 {
        let allowance = Double(GAP_INTERVALS) * Swift.max(t.intervalMs, Double(t.nominalMs))
        return Swift.max(MIN_GAP_MS, Int64(allowance))
    }

    private func correct(_ key: String, _ value: Double, _ t: Track) {
        if key == RidingValues.POWER_KEY {
            guard let last = powerSamples.last, last.t == t.updatedMs else { return }
            let now = signDirection(value)
            if now == .UNKNOWN || (value == last.watts && now == last.direction) { return }
            t.value = value
            powerSamples[powerSamples.count - 1].watts = value
            powerSamples[powerSamples.count - 1].direction = now
            rideEnergy -= lastSegmentWh
            unconfirmedEnergy -= lastSegmentUnconfirmedWh
            inferredDraw -= lastSegmentInferredWh
            peakDrawW = peakDrawBeforeW; peakRegenW = peakRegenBeforeW; peakInferredRegenW = peakInferredRegenBeforeW
            let drawW = scale.drawW, regenW = scale.regenW
            scale.drawW = scaleDrawBeforeW; scale.regenW = scaleRegenBeforeW
            applyPower(value, now, t.updatedMs, lastSegmentPreviousMs, lastSegmentPreviousW, lastSegmentPreviousDirection)
            if scale.drawW != drawW || scale.regenW != regenW { scaleChanged = true }
            return
        }
        if value == t.value { return }
        t.value = value
        if key == RidingValues.SPEED_KEY {
            lastSpeedKmh = value
            if let last = speedSamples.last, last.t == t.updatedMs { speedSamples[speedSamples.count - 1].kmh = value }
        }
    }

    private func inferenceLabel(_ watts: Double, _ updatedMs: Int64) -> RegenInference.Label {
        var volts = Double.nan
        if let voltage = tracks["voltage_v"], !(voltage.updatedMs <= inferenceFloorMs || voltage.updatedMs < 0 || voltage.updatedMs > updatedMs) {
            volts = voltage.value
        }
        return inference.accept(RegenInference.Sample(timeMs: updatedMs, watts: watts, volts: volts, speedKmh: speedAtOrBefore(updatedMs),
                                                      segment: inferenceSegment))
    }

    private func speedAtOrBefore(_ updatedMs: Int64) -> Double {
        for s in speedSamples.reversed() where s.t <= updatedMs {
            return s.t <= inferenceFloorMs || updatedMs - s.t > RidingValues.INFERENCE_SPEED_MAX_AGE_MS ? .nan : s.kmh
        }
        return .nan
    }

    private func powerSample(_ watts: Double, _ updatedMs: Int64, _ previousMs: Int64, _ t: Track) {
        var direction = signDirection(watts)
        if direction == .UNKNOWN && Swift.abs(watts) >= inferredDrawThresholdW() && Swift.abs(watts) <= PowerScale.DRAW_CAP_W {
            direction = .DRAW_INFERRED
        }
        if direction == .UNKNOWN || direction == .DRAW_INFERRED {
            let label = inferenceLabel(watts, updatedMs)
            if direction == .UNKNOWN && label == .REGEN { direction = .REGEN_INFERRED }
        }
        let gapLimit = RidingValues.gapMs(t)
        let joined = !powerSamples.isEmpty && previousMs >= 0 && updatedMs - previousMs > 0 && updatedMs - previousMs <= gapLimit
        let previousW = powerSamples.last?.watts ?? 0
        let previousDirection = self.direction()
        let gap = !powerSamples.isEmpty && updatedMs - powerSamples.last!.t > gapLimit
        powerSamples.append(PowerSample(t: updatedMs, gap: gap, watts: watts, direction: direction))
        while let first = powerSamples.first, updatedMs - first.t > RidingValues.TRACE_KEEP_MS { powerSamples.removeFirst() }
        peakDrawBeforeW = peakDrawW; peakRegenBeforeW = peakRegenW; peakInferredRegenBeforeW = peakInferredRegenW
        scaleDrawBeforeW = scale.drawW; scaleRegenBeforeW = scale.regenW
        lastSegmentPreviousW = previousW
        lastSegmentPreviousDirection = previousDirection
        applyPower(watts, direction, updatedMs, joined ? previousMs : -1, previousW, previousDirection)
    }

    /// The inferred-draw threshold right now: 1,200 W, or 1.5 x the strongest confirmed regen when that's higher.
    public func inferredDrawThresholdW() -> Double {
        Swift.max(RidingValues.INFERRED_DRAW_MIN_W, RidingValues.INFERRED_DRAW_REGEN_FACTOR * peakRegenW)
    }

    static func counted(_ watts: Double, _ direction: Direction) -> Double { direction.unsigned ? Swift.abs(watts) : watts }
    static func shown(_ watts: Double, _ direction: Direction) -> Double {
        direction == .REGEN_INFERRED ? -Swift.abs(watts) : counted(watts, direction)
    }

    private func applyPower(_ watts: Double, _ measured: Direction, _ updatedMs: Int64, _ previousMs: Int64, _ previousW: Double,
                            _ previousMeasured: Direction) {
        lastSegmentPreviousMs = previousMs
        let shownDirection = measured
        let direction: Direction = measured == .REGEN_INFERRED ? .UNKNOWN : measured
        let previousDirection: Direction = previousMeasured == .REGEN_INFERRED ? .UNKNOWN : previousMeasured
        let anyInferred = direction == .DRAW_INFERRED || previousDirection == .DRAW_INFERRED
        let anyRegen = direction == .REGEN || previousDirection == .REGEN
        let unknown = direction == .UNKNOWN || previousDirection == .UNKNOWN || anyInferred && anyRegen
        let inferred = !unknown && anyInferred
        let average: Double
        if unknown { average = (Swift.abs(previousW) + Swift.abs(watts)) / 2 }
        else { average = (RidingValues.counted(previousW, previousDirection) + RidingValues.counted(watts, direction)) / 2 }
        lastSegmentWh = previousMs < 0 ? 0 : average * Double(updatedMs - previousMs) / 3_600_000.0
        lastSegmentUnconfirmedWh = unknown ? lastSegmentWh : 0
        lastSegmentInferredWh = inferred ? lastSegmentWh : 0
        rideEnergy += lastSegmentWh
        unconfirmedEnergy += lastSegmentUnconfirmedWh
        inferredDraw += lastSegmentInferredWh
        if direction == .REGEN && -watts <= PowerScale.REGEN_CAP_W { peakRegenW = Swift.max(peakRegenW, -watts) }
        else if direction == .DRAW && watts <= PowerScale.DRAW_CAP_W { peakDrawW = Swift.max(peakDrawW, watts) }
        else if direction == .DRAW_INFERRED && Swift.abs(watts) <= PowerScale.DRAW_CAP_W { peakDrawW = Swift.max(peakDrawW, Swift.abs(watts)) }
        if shownDirection == .REGEN_INFERRED {
            peakInferredRegenW = Swift.max(peakInferredRegenW, Swift.min(PowerScale.REGEN_CAP_W, Swift.abs(watts)))
        }
        if scale.observe(watts, shownDirection.regen ? .REGEN : .DRAW) { scaleChanged = true }
    }

    /// The latest reading of a key, with its interval and staleness, or nil before the first.
    public func reading(_ key: String, _ nowMs: Int64) -> Reading? {
        guard let t = tracks[key], t.updatedMs >= 0 else { return nil }
        return Reading(t.value, t.updatedMs, RidingValues.round(t.intervalMs), Swift.max(0, nowMs - t.updatedMs), t.sourceCmd)
    }
    /// Java's Math.round(double).
    /// Java's Math.round(double): floor(x + 0.5), with NaN as 0 and anything past Long's range clamped to it.
    public static func round(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        let r: Double = (x + 0.5).rounded(.down)
        if r >= 9_223_372_036_854_775_807.0 { return Int64.max }
        if r <= -9_223_372_036_854_775_808.0 { return Int64.min }
        return Int64(r)
    }
    /// The measured interval of a key, or its nominal before any reading.
    public func intervalMs(_ key: String) -> Int64 { tracks[key].map { RidingValues.round($0.intervalMs) } ?? nominal(key) }

    public func speed(_ nowMs: Int64) -> Speed {
        guard let r = reading(RidingValues.SPEED_KEY, nowMs) else { return Speed(kmh: nil, lastKmh: nil, tenths: false, stale: true) }
        let gone = r.ageMs > RidingValues.SPEED_GONE_MS
        return Speed(kmh: gone ? nil : r.value, lastKmh: lastSpeedKmh, tenths: lastSpeedTenths, stale: r.stale || gone)
    }

    // MARK: Faster live readings (FastSpeedReads; RidingValues.java, #996 r5)

    /// A faster 0x71 speed newer than this many ms is no longer shown over the push (FastSpeedReads).
    public static let FAST_SPEED_FRESH_MS: Int64 = 1500
    /// The faster reads' pace (FastSpeedReads.PERIOD_MS) before any gap is measured, and their opcode.
    public static let FAST_NOMINAL_MS: Int64 = 300
    public static let FAST_SPEED_CMD = 0x71

    /// The newest faster speed (Session.fastSpeedKmh/fastSpeedMs), or nil to drop it. It never enters a track: speed(),
    /// the range estimate, efficiency, inference and the trace stay on the pushed speed; only shownSpeed(),
    /// shownSpeedReading() (the pace Halo's ring glides at) and shownMaxKmh() use it.
    public func fastSpeed(_ kmh: Double?, _ updatedMs: Int64) {
        guard let kmh, kmh.isFinite, updatedMs >= 0 else { fastKmh = .nan; fastMs = -1; return }
        if updatedMs <= fastMs { return }
        if fastMs >= 0 && updatedMs - fastMs <= 3 * RidingValues.FAST_NOMINAL_MS {
            let ema: Double = fastIntervalMs * (1 - RidingValues.EMA_ALPHA) + Double(updatedMs - fastMs) * RidingValues.EMA_ALPHA
            fastIntervalMs = RidingValues.clampInterval(ema)
        }
        fastKmh = kmh; fastMs = updatedMs
    }
    /// True while a faster speed is recent.
    private func fastActive(_ nowMs: Int64) -> Bool { fastMs >= 0 && nowMs >= fastMs && nowMs - fastMs <= RidingValues.FAST_SPEED_FRESH_MS }
    /// True when the faster speed is newer than the push and recent: it is the one shown.
    private func fastShown(_ nowMs: Int64) -> Bool {
        guard fastActive(nowMs) else { return false }
        guard let t = tracks[RidingValues.SPEED_KEY] else { return true }
        return t.updatedMs < fastMs
    }

    /// When this riding session opened (RidingSession): a faster speed that landed before it is never held as Max; -1 for
    /// no line.
    private var openedMs: Int64 = -1
    /// The last speed shownSpeed() gave a value for: what "last 18.4" says once the speed is gone. Nil before one.
    private var lastShownKmh: Double?

    /// The riding session opened at this time: a faster speed that landed before it (the session just closed) is never
    /// held as Max, as FastSpeedReads.top keeps it out of the session's Max (review of #1015, F02). It may still show as
    /// the current speed while fresh, as a push from then does (review of #1027, F06).
    public func opened(_ openedMs: Int64) { self.openedMs = openedMs }

    /// The speed riding mode shows: speed(), or a newer faster speed (in tenths, live) while Faster live readings runs.
    /// Once the speed is gone, its last value is the last one this gave: the faster speed when that was still on screen
    /// (pushes stalled while the answers went on, then the link went), else the latest push (review of #1019, F04).
    public func shownSpeed(_ nowMs: Int64) -> Speed {
        let shown = fastShown(nowMs) ? Speed(kmh: fastKmh, lastKmh: fastKmh, tenths: true, stale: false) : speed(nowMs)
        if let kmh = shown.kmh { lastShownKmh = kmh }
        else if let last = lastShownKmh { return Speed(kmh: nil, lastKmh: last, tenths: shown.tenths, stale: shown.stale) }
        return shown
    }
    /// The reading the speed gauge glides to (GaugeSmoother): reading(SPEED_KEY), or the newer faster one, at the faster pace.
    public func shownSpeedReading(_ nowMs: Int64) -> Reading? {
        let interval = RidingValues.round(fastIntervalMs)
        if fastShown(nowMs) { return Reading(fastKmh, fastMs, interval, Swift.max(0, nowMs - fastMs), RidingValues.FAST_SPEED_CMD) }
        let pushed = reading(RidingValues.SPEED_KEY, nowMs)
        guard let p = pushed, fastActive(nowMs) else { return pushed }
        return Reading(p.value, p.updatedMs, Swift.min(p.intervalMs, interval), p.ageMs, p.sourceCmd)
    }

    /// The speed riding mode's stillness gates judge (Lock and the other stopped controls showing, and a lock tap's wait
    /// for a complete stop): the push's live speed, or a fresh faster speed (FAST_SPEED_FRESH_MS) above it, so either one
    /// saying moving counts as moving. A faster 0 never makes a missing push a stop: nil stays nil. The 0x71 answers'
    /// moving evidence (FastSpeedReads.movingKmh) raises it too while fresh: it only ever adds moving.
    public static func gateKmh(_ pushKmh: Double?, _ fastKmh: Double?, _ fastMs: Int64, _ movingKmh: Double?, _ movingMs: Int64,
                               _ nowMs: Int64) -> Double? {
        var kmh = pushKmh
        if let fast = fastKmh, fresh(fast, fastMs, nowMs), fast > 0 { kmh = kmh.map { Swift.max($0, fast) } ?? fast }
        if let now = kmh, let moving = movingKmh, fresh(moving, movingMs, nowMs), moving > 0 { kmh = Swift.max(now, moving) }
        return kmh
    }
    private static func fresh(_ kmh: Double, _ ms: Int64, _ nowMs: Int64) -> Bool {
        kmh.isFinite && ms >= 0 && nowMs >= ms && nowMs - ms <= FAST_SPEED_FRESH_MS
    }
    /// The highest faster speed Max has shown since the push it was shown over (shownPeakPushMs); NaN for none.
    private var shownPeakKmh = Double.nan
    private var shownPeakPushMs: Int64 = -1
    /// The Max riding mode shows: the session's (pushes, and faster speeds a later push agreed with: FastSpeedReads.top),
    /// or the highest faster speed shown since the latest push when that is higher, so Max is never below the speed shown
    /// and never goes down between pushes: a lower, zero or unsure answer after a new top keeps it (Android #1015). That
    /// peak is never kept past the next push: one that agrees put it into the session's Max (top), and one that disagrees
    /// takes Max back to the session's. A faster speed under the session Max's moving line (RidingSpeed.MOVING_KMH) is
    /// never held, as the session's Max never takes one (review of #1015, F03), nor one that landed before this riding
    /// session opened (F02).
    public func shownMaxKmh(_ sessionMaxKmh: Double?, _ nowMs: Int64) -> Double? {
        let pushMs: Int64 = tracks[RidingValues.SPEED_KEY]?.updatedMs ?? -1
        // No push yet on a rebuilt screen keeps the peak it was handed (heldMax): only a different push ends it.
        if pushMs >= 0 && pushMs != shownPeakPushMs { shownPeakKmh = .nan; shownPeakPushMs = pushMs }
        guard let sessionMax = sessionMaxKmh else { return nil }
        if fastShown(nowMs) && fastMs >= openedMs && fastKmh >= RidingSpeed.MOVING_KMH && !(fastKmh <= shownPeakKmh) {
            shownPeakKmh = fastKmh
        }
        return shownPeakKmh > sessionMax ? shownPeakKmh : sessionMax
    }
    /// What the session that replaces this one carries on with: the held peak (shownMaxKmh) and the push it was shown
    /// over, and the last speed shown (shownSpeed's "last"), as [km/h, ms, km/h] with NaN for a part that's missing; nil
    /// for none.
    public func heldMax() -> [Double]? {
        if !shownPeakKmh.isFinite && lastShownKmh == nil { return nil }
        return [shownPeakKmh, Double(shownPeakPushMs), lastShownKmh ?? .nan]
    }
    /// A rebuilt riding screen carries on with the held peak the last one had (heldMax), until a push other than the one
    /// it was shown over (review of #1015, F01), and with its last speed shown (review of #1027, F04). Anything else
    /// (another shape, under the moving line, a later time, a negative speed) is ignored, each part on its own.
    public func heldMax(_ held: [Double]?, _ nowMs: Int64) {
        guard let held, held.count == 3 else { return }
        if held[0].isFinite && held[0] >= RidingSpeed.MOVING_KMH && held[1] <= Double(nowMs) {
            shownPeakKmh = held[0]
            shownPeakPushMs = RidingSpeed.javaLong(held[1])
        }
        if held[2].isFinite && held[2] >= 0 { lastShownKmh = held[2] }
    }
    /// Whether riding mode keeps looking for a newer faster speed between its once-a-second refreshes: only with Volt in
    /// front and while the latest faster speed is fresh.
    public static func watchFastSpeed(_ resumed: Bool, _ fastMs: Int64, _ nowMs: Int64) -> Bool {
        resumed && fastMs >= 0 && nowMs >= fastMs && nowMs - fastMs <= FAST_SPEED_FRESH_MS
    }

    /// A faster 0x72 power newer than this many ms is no longer shown over the push (FastPowerReads).
    public static let FAST_POWER_FRESH_MS: Int64 = 1500
    /// The faster power's pace (FastPowerReads.PERIOD_MS) before any gap is measured, and its opcode.
    public static let FAST_POWER_NOMINAL_MS: Int64 = 350
    public static let FAST_POWER_CMD = 0x72
    /// Faster live power (FastPowerReads): the newest 0x72 power (W, regen negative) and its time, for what riding mode
    /// shows only; -1 for none.
    private var fastW = Double.nan
    private var fastWMs: Int64 = -1
    private var fastPowerIntervalMs = Double(RidingValues.FAST_POWER_NOMINAL_MS)

    /// The newest faster power (Session.fastPowerW/fastPowerMs), or nil to drop it. It never enters a track: power(),
    /// energy, peaks, the scale, inference and the trace stay on the push; only shownPower() and shownPowerReading() (the
    /// pace the power bar glides at) use it.
    public func fastPower(_ watts: Double?, _ updatedMs: Int64) {
        guard let watts, watts.isFinite, updatedMs >= 0 else { fastW = .nan; fastWMs = -1; return }
        if updatedMs <= fastWMs { return }
        if fastWMs >= 0 && updatedMs - fastWMs <= 3 * RidingValues.FAST_POWER_NOMINAL_MS {
            let ema: Double = fastPowerIntervalMs * (1 - RidingValues.EMA_ALPHA) + Double(updatedMs - fastWMs) * RidingValues.EMA_ALPHA
            fastPowerIntervalMs = RidingValues.clampInterval(ema)
        }
        fastW = watts; fastWMs = updatedMs
    }
    /// True when the faster power is the one shown: recent, newer than the push's power, and read under a known sign
    /// (PowerSign.signedNow). An unsigned current's direction is a judgement on the push's reading (inference), never made
    /// here, so the push stays.
    private func fastPowerShown(_ nowMs: Int64) -> Bool {
        guard fastWMs >= 0, nowMs >= fastWMs, nowMs - fastWMs <= RidingValues.FAST_POWER_FRESH_MS else { return false }
        guard let t = tracks[RidingValues.POWER_KEY], t.updatedMs >= 0, t.updatedMs < fastWMs else { return false }
        return signDirection(fastW) != .UNKNOWN
    }
    /// The power riding mode's readout, ring and tile show: power(), or a newer faster power while Faster live readings runs.
    public func shownPower(_ nowMs: Int64) -> Power {
        if !fastPowerShown(nowMs) { return power(nowMs) }
        return Power(watts: fastW, countedWatts: fastW, direction: signDirection(fastW), peakDrawW: peakDrawW, peakRegenW: peakRegenW,
                     peakInferredRegenW: peakInferredRegenW)
    }

    /// The reading the power bar glides to (GaugeSmoother): reading(POWER_KEY), or the newer faster one, at the faster pace.
    public func shownPowerReading(_ nowMs: Int64) -> Reading? {
        let pushed = reading(RidingValues.POWER_KEY, nowMs)
        if fastPowerShown(nowMs) {
            return Reading(fastW, fastWMs, RidingValues.round(fastPowerIntervalMs), Swift.max(0, nowMs - fastWMs), RidingValues.FAST_POWER_CMD)
        }
        return pushed
    }

    private func signDirection(_ watts: Double) -> Direction { !sign.signedNow ? .UNKNOWN : watts < 0 ? .REGEN : .DRAW }

    /// The direction of the latest power reading, as stored when it was measured (or corrected).
    public func direction() -> Direction { powerSamples.last?.direction ?? .UNKNOWN }
    /// The direction a new power reading would be read under.
    public func signState() -> Direction { signDirection(0) }

    public func power(_ nowMs: Int64) -> Power {
        let r = reading(RidingValues.POWER_KEY, nowMs)
        let d = direction()
        let live = r != nil && !r!.stale
        return Power(watts: live ? RidingValues.shown(r!.value, d) : nil, countedWatts: live ? RidingValues.counted(r!.value, d) : nil,
                     direction: d, peakDrawW: peakDrawW, peakRegenW: peakRegenW, peakInferredRegenW: peakInferredRegenW)
    }

    /// True once since the last call when the scale grew, so its owner saves it. Never while the readings are simulated.
    public func takeScaleChanged() -> Bool { let changed = scaleChanged && !simulated; scaleChanged = false; return changed }

    /// Whether the readings come from the developer simulator; called before each feed (see the Java).
    public func followSimulation(_ simulating: Bool, saved: () -> PowerScale) {
        if simulating == simulated { return }
        simulated = simulating
        let real = saved()
        scale.drawW = real.drawW; scaleDrawBeforeW = real.drawW
        scale.regenW = real.regenW; scaleRegenBeforeW = real.regenW
        scaleChanged = false
    }

    public static func band(_ percent: Double) -> Band { percent < BATTERY_RED_BELOW ? .RED : percent < BATTERY_AMBER_BELOW ? .AMBER : .GREEN }
    /// Battery band, or nil before the first reading.
    public func batteryBand(_ nowMs: Int64) -> Band? { reading(RidingValues.BATTERY_KEY, nowMs).map { RidingValues.band($0.value) } }

    public func rideEnergyWh() -> Double { rideEnergy }
    public func unconfirmedEnergyWh() -> Double { unconfirmedEnergy }
    public func inferredDrawWh() -> Double { inferredDraw }

    /// Wh per km over the last 30 s, where power and speed are both held, with the 80 % coverage gate.
    public func efficiency(_ nowMs: Int64) -> Efficiency {
        let from = nowMs - RidingValues.EFFICIENCY_WINDOW_MS
        guard let pt = tracks[RidingValues.POWER_KEY], let st = tracks[RidingValues.SPEED_KEY] else {
            return Efficiency(whPerKm: nil, coverage: 0, directionConfirmed: false, directionKnownOrInferred: false)
        }
        let power = RidingValues.held(powerSamples.map { ($0.t, $0.watts, Double($0.direction.rawValue)) }, from, nowMs, RidingValues.gapMs(pt))
        let speed = RidingValues.held(speedSamples.map { ($0.t, $0.kmh, -1.0) }, from, nowMs, RidingValues.gapMs(st))
        var energy = 0.0, distance = 0.0, covered = 0.0
        var confirmed = true, knownOrInferred = true
        var i = 0, j = 0
        while i < power.count && j < speed.count {
            let p = power[i], s = speed[j]
            let a = Swift.max(p.0, s.0), b = Swift.min(p.1, s.1)
            if b > a {
                let d = Direction(rawValue: Int(p.3))!
                energy += RidingValues.counted(p.2, d) * (b - a); distance += s.2 * (b - a); covered += b - a
                confirmed = confirmed && !d.unsigned
                knownOrInferred = knownOrInferred && d.knownOrInferred
            }
            if p.1 <= s.1 { i += 1 } else { j += 1 }
        }
        confirmed = confirmed && covered > 0
        knownOrInferred = knownOrInferred && covered > 0
        let coverage = covered / Double(RidingValues.EFFICIENCY_WINDOW_MS)
        let km = distance / 3_600_000.0, wh = energy / 3_600_000.0
        if coverage < RidingValues.EFFICIENCY_COVERAGE || km < RidingValues.EFFICIENCY_MIN_KM {
            return Efficiency(whPerKm: nil, coverage: coverage, directionConfirmed: confirmed, directionKnownOrInferred: knownOrInferred)
        }
        return Efficiency(whPerKm: wh / km, coverage: coverage, directionConfirmed: confirmed, directionKnownOrInferred: knownOrInferred)
    }

    /// The held stretches of a sample-and-hold signal inside [from, to], oldest first: (start, end, value, extra).
    private static func held(_ samples: [(Int64, Double, Double)], _ from: Int64, _ to: Int64, _ holdMs: Int64) -> [(Double, Double, Double, Double)] {
        var out: [(Double, Double, Double, Double)] = []
        for k in samples.indices {
            let previous = samples[k]
            let nextT = k + 1 < samples.count ? samples[k + 1].0 : to
            let end = Swift.min(nextT, previous.0 + holdMs)
            let a = Swift.max(from, previous.0), b = Swift.min(to, end)
            if b > a { out.append((Double(a), Double(b), previous.1, previous.2)) }
        }
        return out
    }

    /// Speed (km/h) points for the trace, oldest first, within the window.
    public func speedTrace(_ nowMs: Int64, _ windowMs: Int64) -> [TracePoint] {
        RidingValues.trace(speedSamples.map { ($0.t, $0.gap, $0.kmh, nil) }, nowMs, windowMs)
    }
    /// Power (W) points for the trace: each signed only when its own sample's direction was confirmed.
    public func powerTrace(_ nowMs: Int64, _ windowMs: Int64) -> [TracePoint] {
        RidingValues.trace(powerSamples.map { ($0.t, $0.gap, $0.watts, $0.direction) }, nowMs, windowMs)
    }
    private static func trace(_ samples: [(Int64, Bool, Double, Direction?)], _ nowMs: Int64, _ windowMs: Int64) -> [TracePoint] {
        var out: [TracePoint] = []
        var first = true
        for (t, gap, value, d) in samples {
            let v = d.map { shown(value, $0) } ?? value
            if t < nowMs - windowMs || t > nowMs { continue }
            out.append(TracePoint(t: t, value: v, gapBefore: !first && gap, directionUnknown: d == .UNKNOWN,
                                  directionUnconfirmed: d == .UNKNOWN || d == .REGEN_INFERRED))
            first = false
        }
        return out
    }

    /// Recording time is separate from ride time (RidingSession): a rider may record only part of a ride.
    public func setRecordingStart(_ startMs: Int64?) { recordingStartMs = startMs }
    public func recordingTimeMs(_ nowMs: Int64) -> Int64? { recordingStartMs.map { Swift.max(0, nowMs - $0) } }
}
