// The summary maths of RideStore.java: a ride's journal rows replayed into its figures (distance, time, averages,
// energy drawn and returned, coverage, how it ended) and its points. The journal file and its CSV are RideJournal and
// RideLibrary; the caches (RideSummaryStore) and the exports aren't ported. RideRow mirrors the journal's events, with a
// committed BEGIN/SENSOR/COMMIT frame as one `sample` row.

public enum RideStore {
    public static let maxSensorAgeMs: Int64 = 3000
    public static let maxIntegrationIntervalMs: Int64 = 3000
    public static let kmPerMile = 1.609344
    public static let maxTrendPoints = 600
    public static let minEfficiencyDistanceKm = 0.2
    public static let minEfficiencyCoverage = 0.8
    public static let stopAutoParked = "AUTO_PARKED_DISCONNECT"
    public static let stopAutoQuiet = "AUTO_QUIET_DISCONNECT"
    public static let stopAutoNoMotion = "automatic_no_motion"
    public static let stopCharging = "automatic_charging"
    public static let minKeepKm = 0.01 * kmPerMile
    public static let minKeepMs: Int64 = 20_000
    /// The scooter id the iPhone's simulated rides are recorded under (iPhone-only, owner Dec 9 2026: App Review sees
    /// background location without a scooter). Saved scooters' ids are UUIDs, so it is never one of theirs. Such a ride is
    /// an isolated, marked record: listed, but never in the totals or any estimate, and never moved onto a real scooter
    /// by a restore (simulated(_:)).
    public static let simulationScooterId = "simulation"
    /// A simulated ride's scooter id (simulationScooterId).
    public static func simulated(_ scooterId: String?) -> Bool { scooterId == simulationScooterId }
    static let maxStopDetails = 80
    /// The disconnect code a switched-off end saves in place of a native one.
    static let switchedOffCode = -2
    /// The journal's warning code reading (Telemetry's warning_code, the home report's byte 0); 0 is no warning.
    static let warningKey = "warning_code"
    /// A code that clears and comes back sooner than this is one occurrence (a flicker), not two.
    static let warningMergeMs: Int64 = 1000
    /// At most this many occurrences are kept per ride; the rest are only counted (Summary.warningCodesOmitted).
    public static let maxWarningCodes = 100

    /// One stretch of a warning code the scooter reported during a ride (RideStore.WarningCode, Android #992): riding
    /// mode's "Code N" chip, derived from the journal's own warning_code readings, so every ride recorded since that
    /// reading existed has them and no new rows are written. Volt doesn't know what the numbers mean.
    public struct WarningCode: Equatable, Sendable {
        /// The number the scooter sent, 1 to 255.
        public let code: Int
        /// When the first reading of it was taken (wall clock).
        public let startWallMs: Int64
        /// Until the first reading of another value (0 or another code); after a link gap, a reboot or a recovered
        /// recording, until Volt last saw it (at most maxSensorAgeMs past its last reading); when its readings go stale
        /// (older than maxSensorAgeMs) while the link stays, until its last fresh reading. With `toEnd`, from the first to
        /// the last reading of it.
        public let durationMs: Int64
        /// It was still showing when the recording stopped (or, for a recording in progress, it is showing now).
        public let toEnd: Bool
        public init(code: Int, startWallMs: Int64, durationMs: Int64, toEnd: Bool) {
            self.code = code; self.startWallMs = startWallMs; self.durationMs = Swift.max(0, durationMs); self.toEnd = toEnd
        }
    }

    public enum CurrentDirection: String, Sendable { case UNCONFIRMED, POSITIVE_IS_DRAW, NEGATIVE_IS_DRAW
        /// RideStore.direction: anything unknown is UNCONFIRMED.
        public init(journal value: String) { self = CurrentDirection(rawValue: value) ?? .UNCONFIRMED }
    }

    /// One reading in a committed frame (RideStore.Sample): only what the maths reads.
    public struct Sample: Equatable, Sendable {
        public let number: Double?
        public let sourceCmd: Int
        public let updatedMonoMs: Int64
        public init(number: Double?, sourceCmd: Int = -1, updatedMonoMs: Int64) {
            self.number = RideJava.finite(number) ? number : nil; self.sourceCmd = sourceCmd; self.updatedMonoMs = updatedMonoMs
        }
    }

    /// The journal's events.
    public enum Row: Sendable {
        case start(wallMs: Int64, monoMs: Int64, scooterId: String, label: String, direction: String)
        /// A committed frame; `frame` is its number (COMMIT's frame column), which the FAST rows after it name.
        case sample(wallMs: Int64, monoMs: Int64, values: [String: Sample], frame: String = "")
        /// A FAST row read right after a COMMIT (RowReader's placement; RideStore+Fast.swift): its frame, key, value,
        /// command and clocks. Accumulator.fast decides whether it counts.
        case fast(frame: String, key: String, value: Double, command: Int, monoMs: Int64, updatedMs: Int64)
        /// A GAP row. `switchedOff`: the switch-off verdict's own gap (the service's markGapSwitchedOff right after its
        /// markGap, whose reason is "Scooter switched off"), which never breaks the short-ride rule's coverage. Android's
        /// journal replay doesn't read that mark back (only its live recording has it); this replay keeps it, so a
        /// replayed ride gets the live recording's keep verdict.
        case gap(wallMs: Int64, monoMs: Int64, switchedOff: Bool = false)
        case heartbeat(wallMs: Int64, monoMs: Int64)
        case recover
        case stop(wallMs: Int64, monoMs: Int64, details: String)
        case direction(String)
        case note(String)
        case rename(String)
        case charge(String)
    }

    public struct Point: Equatable, Sendable {
        public let wallMs, monotonicMs, elapsedMs: Int64
        public let segment: Int
        /// Cumulative speed coverage at this point.
        let speedCoverageMs: Int64
        public let voltageV, powerW, speedKmh, batteryPercent, odometerKm, chargingState: Double?
        /// The battery's temperature in °C (the journal's temperature_c, fresh and in range as the summary's minimum and
        /// maximum take it), or nil. A replay carries it; the saved index's preview doesn't (its layout is shared with
        /// Android): RideLibrary.trendWithTemperatures replays such a ride (#969).
        public var temperatureC: Double? = nil
        /// The live readings (LIVE_* bits) missing on points a preview thinned away just before this one (#969 round 3,
        /// Android #987): the live line breaks here as it would have there (RideChartData.live; keepThinned). In memory
        /// only: the saved index keeps none, and a point that kept every one is 0.
        var thinnedMissing = 0
        static let LIVE_VOLTAGE = 1, LIVE_POWER = 2, LIVE_SPEED = 4, LIVE_BATTERY = 8

        /// The LIVE_* bit of a live chart key (RideChartData.live's: power for anything else).
        static func liveBit(_ key: String) -> Int {
            key == "voltage_v" ? LIVE_VOLTAGE : key == "speed_kmh" ? LIVE_SPEED : key == "battery_percent" ? LIVE_BATTERY : LIVE_POWER
        }
        /// True when a point thinned away just before this one was missing key's live reading.
        func missedBefore(_ key: String) -> Bool { thinnedMissing & Point.liveBit(key) != 0 }
        /// The live readings this point misses (nil or not finite), with those its thinned-away neighbours missed.
        var missingLive: Int {
            var bits = thinnedMissing
            if Point.absent(voltageV) { bits |= Point.LIVE_VOLTAGE }
            if Point.absent(powerW) { bits |= Point.LIVE_POWER }
            if Point.absent(speedKmh) { bits |= Point.LIVE_SPEED }
            if Point.absent(batteryPercent) { bits |= Point.LIVE_BATTERY }
            return bits
        }
        private static func absent(_ value: Double?) -> Bool { value == nil || !value!.isFinite }
        /// This point, also missing missing's readings before it, with temperature as its battery temperature.
        func thinned(_ missing: Int, _ temperature: Double?) -> Point {
            var p = self
            p.temperatureC = temperature
            p.thinnedMissing = thinnedMissing | missing
            return p
        }
    }

    /// RideStore.trendPoints: the kept points plus the latest one when the stride left it out, spread over at most
    /// maxPoints (and 600). What the spreading and the stride drop is kept (keepThinned): their missing live readings
    /// break the live line at the kept point after them, and a battery temperature moves to a kept neighbour (#987).
    static func trendPoints(_ a: Accumulator, _ maxPoints: Int) -> [Point] {
        guard maxPoints > 0 else { return [] }
        var source = a.points
        // The latest sample, when the stride skipped it, takes what the samples skipped before it held.
        if let last = a.lastPoint, source.isEmpty || source[source.count - 1] != last {
            let kept = keepThinned(&source, source.count - 1, last, a.thinnedMissing, a.thinnedWarm)
            source.append(kept)
        }
        var result: [Point] = []
        let count = Swift.min(Swift.min(maxPoints, maxTrendPoints), source.count)
        var taken = -1
        for i in 0..<count {
            let index = count <= 1 ? source.count - 1 : Int(Int64(i) * Int64(source.count - 1) / Int64(count - 1))
            var missing = 0
            var warm: Point?
            var skipped = taken + 1
            while skipped < index {
                let dropped = source[skipped]
                missing |= dropped.missingLive
                if dropped.temperatureC != nil { warm = dropped }
                skipped += 1
            }
            let kept = keepThinned(&result, result.count - 1, source[index], missing, warm)
            result.append(kept)
            taken = index
        }
        return result
    }

    /// What a preview keeps of the points it thins away (#969 round 3, Android #987): next, the kept point after them,
    /// takes their missing live readings (Point.thinnedMissing), so the live line still breaks there, and, with no
    /// battery temperature of its own, the latest one among them (warm) from its own recorded stretch, so a ride with only
    /// a few temperatures keeps them. A temperature from before a recorded gap goes to the kept point before them instead
    /// (kept's previous index, -1 for none), if that one has none. Returns next as kept.
    static func keepThinned(_ kept: inout [Point], _ previous: Int, _ next: Point, _ missing: Int, _ warm: Point?) -> Point {
        var temperature = next.temperatureC
        if let warm {
            if warm.segment == next.segment {
                if temperature == nil { temperature = warm.temperatureC }
            } else if previous >= 0 {
                let before = kept[previous]
                if before.temperatureC == nil && before.segment == warm.segment { kept[previous] = before.thinned(0, warm.temperatureC) }
            }
        }
        let left = missing & ~next.missingLive
        return left == 0 && temperature == next.temperatureC ? next : next.thinned(left, temperature)
    }

    // ---------------------------------------------------------------- stop reasons

    /// The stop reason for an automatic end whose countdown a switch-off started.
    public static func switchedOffStopReason() -> String { quietStopReason(disconnectCode: switchedOffCode, phoneBluetoothOff: false) }
    static func isSwitchedOffStop(_ details: String?) -> Bool { isQuietStop(details) && disconnectCode(stopParameters(details)) == switchedOffCode }
    /// The stop reason for a went-quiet end; the stop adds the last reading itself (quietDetails).
    public static func quietStopReason(disconnectCode: Int, phoneBluetoothOff: Bool) -> String {
        stopAutoQuiet + ";code=" + String(disconnectCode) + (phoneBluetoothOff ? ";phone_bt=off" : "")
    }
    static func isQuietStop(_ details: String?) -> Bool {
        guard let details else { return false }
        return details == stopAutoQuiet || details.hasPrefix(stopAutoQuiet + ";")
    }
    /// The STOP row's details for a stop reason (RideStore.stop): the automatic tokens as they are, a went-quiet reason with
    /// its last reading (`lastReadingMono`, -1 for none), anything else "" (the rider's stop).
    public static func stopDetails(reason: String?, lastReadingMono: Int64) -> String {
        if reason == stopAutoParked || reason == stopAutoNoMotion || reason == stopCharging { return reason! }
        return isQuietStop(reason) ? quietDetails(reason, lastReadingMono) : ""
    }
    static func quietDetails(_ reason: String?, _ lastReadingMono: Int64) -> String {
        let params = stopParameters(reason)
        let details = stopAutoQuiet + ";last=" + String(lastReadingMono) + ";code=" + String(disconnectCode(params))
            + (params["phone_bt"] == "off" ? ";phone_bt=off" : "")
        return details.utf16.count <= maxStopDetails ? details : stopAutoQuiet
    }
    static func disconnectCode(_ params: [String: String]) -> Int {
        let code = RideJava.parseLong(params["code"]) ?? -1
        return code < Int64(Int32.min) || code > Int64(Int32.max) ? -1 : Int(code)
    }
    static func stopParameters(_ details: String?) -> [String: String] {
        var params: [String: String] = [:]
        guard let details else { return params }
        let parts = details.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        for part in parts.dropFirst() {
            guard let eq = part.firstIndex(of: "="), eq > part.startIndex else { continue }
            let key = String(part[..<eq])
            if params[key] == nil { params[key] = String(part[part.index(after: eq)...]) }
        }
        return params
    }

    // ---------------------------------------------------------------- replay

    /// Replays a journal's rows (RideStore.read): nil without a START row. `keepAllPoints` keeps every point (fullTrend),
    /// otherwise the decimated preview; `inspector` sees every committed point as learned range's validation does.
    public static func replay(_ rows: [Row], id: String, keepAllPoints: Bool = false,
                              inspector: LearnedRangeEstimate.Inspector? = nil) -> Accumulator? {
        var a: Accumulator?
        for row in rows {
            guard let current = a else {
                if case let .start(wall, mono, scooterId, label, direction) = row {
                    let started = Accumulator(id: id, scooterId: scooterId, label: label, wall: wall, mono: mono)
                    started.keepAllPoints = keepAllPoints
                    started.rangeInspector = inspector
                    started.direction = CurrentDirection(journal: direction)
                    a = started
                }
                continue
            }
            current.apply(row)
        }
        return a
    }

    /// A ride's summary from its rows; nil without a START row.
    public static func summary(_ rows: [Row], id: String) -> Summary? { replay(rows, id: id).map { Summary($0) } }

    // ---------------------------------------------------------------- the accumulator

    /// RideStore.Accumulator: the running sums one journal replay builds.
    public final class Accumulator {
        let id, scooterId: String
        var label: String
        var notes = ""
        let startWall, startMono: Int64
        var lastWall: Int64, lastMono: Int64, elapsed: Int64 = 0, electricalMs: Int64 = 0, speedMs: Int64 = 0, movingMs: Int64 = 0, stationaryMs: Int64 = 0
        var samples: Int64 = 0, gaps: Int64 = 0, clockDiscontinuities: Int64 = 0, directionChanges: Int64 = 0, confirmedMs: Int64 = 0,
            unconfirmedMs: Int64 = 0, pointStride: Int64 = 1
        var movingElectricalMs: Int64 = 0, stationaryElectricalMs: Int64 = 0, unknownMotionElectricalMs: Int64 = 0
        public internal(set) var stopped = false
        var recovered = false, odometerReset = false
        var chargeExemption: String?
        // The keep rule's facts (RideStore.kept, covered).
        var odoReadings = 0
        var firstSpeed: Int64 = -1, lastSpeed: Int64 = -1, speedAtMotion: Int64 = -1
        var firstSpeedKmh = 0.0, lastSpeedKmh = 0.0
        var speedSkipped = false, skippedAtMotion = false
        var lastSpeedMeasured: Int64 = -1
        var gapOpen = false, openGapSwitchedOff = false, gapReconnected = false
        var stopReason = ""
        var readingWall: Int64 = 0, readingMono: Int64 = 0, readingElapsed: Int64 = -1, readingGaps: Int64 = 0
        var motionWall: Int64 = 0, motionElapsed: Int64 = -1, motionGaps: Int64 = 0, motionPush: Int64 = -1
        var previousTrip: Double?
        var direction = CurrentDirection.UNCONFIRMED
        var startSoc, endSoc, startVoltage, minVoltage, maxVoltage, minTemperature, maxTemperature: Double?
        var startOdo, endOdo, maxSpeed, peakPower, maxCurrent: Double?
        var previousPower, previousSpeed: Double?
        var currentSign = PowerSign()
        var heldMs: Int64 = 0
        var heldDrawWh = 0.0, heldRegeneratedWh = 0.0
        var previousSignUnknown = false
        var lastPoint: Point?
        /// What the samples the stride skipped since the last kept point held (keepThinned): missing live readings, the
        /// latest temperature.
        var thinnedMissing = 0
        var thinnedWarm: Point?
        var throughputWh = 0.0, drawWh = 0.0, regeneratedWh = 0.0, speedDistance = 0.0, movingDistance = 0.0
        var movingThroughputWh = 0.0, stationaryThroughputWh = 0.0, unknownMotionThroughputWh = 0.0
        public internal(set) var points: [Point] = []
        var keepAllPoints = false
        var rangeInspector: LearnedRangeEstimate.Inspector?
        /// Warning codes (WarningCode): false for a state from the saved index, which keeps none (RideSummaryCodec).
        var warningsKnown = true
        var warnings: [WarningCode] = []
        var warningsOmitted: Int64 = 0
        /// The code showing now (0 for none), its first and last reading, and the last reading taken (its sensor clock).
        var warningCode = 0
        var warningStart: Int64 = 0, warningSeen: Int64 = 0, warningReading = Int64.min
        /// The newest listed occurrence ended at a reading of another value (so a flicker may join it again).
        var warningClosedByReading = false
        /// FAST rows (RideStore+Fast.swift, Accumulator.fast): the last committed frame's number, clocks, elapsed time and
        /// segment; whether nothing but FAST rows came since its COMMIT; the mono of its segment's first frame and the gap
        /// count after it (nextSegmentStartMono and accept() agree on where a segment starts); a FAST voltage waiting for
        /// its current.
        var fastFrame = "", fastOpen = false
        var frameMono: Int64 = 0, frameElapsed: Int64 = 0, segmentStartMono: Int64 = 0, frameGaps: Int64 = -1
        var frameSegment = 0
        var fastVoltageMono = Int64.min, fastVoltageValue = 0.0
        /// Full detail only (keepAllPoints): each point's speed and voltage reading clocks (Int64.min for none), and the
        /// FAST lines (RideStore.Detail).
        var speedReads: [Int64] = [], electricalReads: [Int64] = []
        var fastSpeedLine = FastLine(), fastVoltageLine = FastLine(), fastPowerLine = FastLine()

        init(id: String, scooterId: String, label: String, wall: Int64, mono: Int64) {
            self.id = id; self.scooterId = scooterId; self.label = label
            startWall = wall; lastWall = wall; startMono = mono; lastMono = mono
            lastWallKnown = wall != 0
        }
        /// An unset START (0: RideJournal.replayStartWall) gives no previous wall time: the first row that has one does
        /// (#867 r2), so a reboot's wall-time coverage is never measured from 1970.
        private var lastWallKnown = true
        /// A reboot (the monotonic clock went back) with no previous wall time to measure it by: the elapsed time is
        /// missing an interval of unknown length, so the keep rule never calls this ride too short (#895 r1).
        public private(set) var unknownInterval = false

        /// A live recording (the future recorder): starts as a START row would.
        public convenience init(id: String, scooterId: String, label: String, wallMs: Int64, monoMs: Int64, direction: CurrentDirection) {
            self.init(id: id, scooterId: RideJava.trim(scooterId, 160), label: RideJava.trim(label, 200), wall: wallMs, mono: monoMs)
            self.direction = direction
        }

        /// Takes one journal row, as the replay does: live recording and replay share this path.
        public func apply(_ row: Row) {
            if case let .rename(label) = row { self.label = RideJava.trim(label, 200); return }
            if stopped { return }
            switch row {
            case let .sample(wall, mono, values, frame): accept(wall, mono, values); committed(frame)
            case let .fast(frame, key, value, command, mono, updated): fast(frame, key, value, command, mono, updated)
            case let .gap(wall, mono, switchedOff): gap(wall, mono); if switchedOff { markGapSwitchedOff() }
            case let .heartbeat(wall, mono): heartbeat(wall, mono)
            case .recover: recover()
            case let .stop(wall, mono, details): stop(wall, mono); stopReason = RideJava.trim(details, RideStore.maxStopDetails)
            case let .note(text): notes = text
            case let .charge(text): chargeExemption = RideJava.trim(text, 40)
            case let .direction(value):
                let changed = CurrentDirection(journal: value)
                if changed != direction && samples > 0 { directionChanges += 1 }
                direction = changed; breakAnchor()
            case .start, .rename: break
            }
        }

        func linkGap() -> Bool { gapReconnected || gapOpen && !openGapSwitchedOff }
        func gapBegins() { if firstSpeed >= 0 && !gapOpen { gapOpen = true; openGapSwitchedOff = false } }
        /// The open gap is the switch-off the off verdict judges (RideStore.markGapSwitchedOff): it never breaks coverage
        /// while nothing follows it. A live recorder calls it right after the verdict's gap; a replay gets it from the
        /// gap row's `switchedOff`.
        public func markGapSwitchedOff() { if gapOpen { openGapSwitchedOff = true } }
        func breakAnchor() { previousPower = nil; previousSpeed = nil }
        /// A recovery or a new gap is never the switch-off verdict's own drop: it clears that mark (#690 review r2), and a
        /// switch-off gap sets it again right after (markGapSwitchedOff).
        func recover() { recovered = true; gaps += 1; breakAnchor(); openGapSwitchedOff = false; gapBegins(); warningLost(warningSeen); closeFast() }
        @discardableResult func advance(_ wall: Int64, _ mono: Int64) -> Int64 {
            // Java's long arithmetic wraps; so does this (&-, &+), so a damaged journal's extreme clocks never trap.
            var dt = mono >= lastMono ? mono &- lastMono : 0
            if mono < lastMono { clockDiscontinuities &+= 1; gaps &+= 1; breakAnchor(); gapBegins(); warningLost(warningSeen) }
            // On a reboot use wall time only for the missing coverage, never for energy.
            if mono < lastMono && lastWallKnown && wall > lastWall { dt = wall &- lastWall }
            if mono < lastMono && !lastWallKnown { unknownInterval = true }
            elapsed &+= dt; lastWall = wall; lastWallKnown = true; lastMono = mono; return dt
        }
        func gap(_ wall: Int64, _ mono: Int64) {
            advance(wall, mono); gaps += 1; breakAnchor(); openGapSwitchedOff = false; gapBegins(); closeFast()
            // Volt can't see past a link gap: a code showing then lasted until the gap, at most a reading's age past its last one.
            let seenLimit: Int64 = warningSeen &+ RideStore.maxSensorAgeMs
            warningLost(Swift.max(warningSeen, Swift.min(wall, seenLimit)))
        }
        /// A reading of the warning code taken at wall time `taken`: opens, extends or ends an occurrence.
        func warning(_ value: Double, _ taken: Int64) {
            guard value >= 0, value <= 255, value == value.rounded(.toNearestOrEven) else { return }
            let code = Int(value)
            var at = taken
            if warningCode != 0 { at = Swift.max(at, warningSeen) }
            if code == warningCode { if code != 0 { warningSeen = at }; return }
            if warningCode != 0 {
                // Only a listed occurrence may take a flicker back (past maxWarningCodes it was only counted).
                let ended = WarningCode(code: warningCode, startWallMs: warningStart, durationMs: at &- warningStart, toEnd: false)
                warningClosedByReading = listWarning(ended)
                warningCode = 0
            }
            if code == 0 { return }
            if warningClosedByReading, let last = warnings.last, last.code == code,
               at &- (last.startWallMs &+ last.durationMs) < RideStore.warningMergeMs {
                // A flicker: the same code back within a second of clearing continues its occurrence.
                warnings.removeLast(); warningStart = last.startWallMs
            } else { warningStart = at }
            warningCode = code; warningSeen = at
        }
        /// The link, clock or recording broke, or the code's readings went stale, while a code showed: its occurrence
        /// ends at `end`.
        func warningLost(_ end: Int64) {
            guard warningCode != 0 else { return }
            listWarning(WarningCode(code: warningCode, startWallMs: warningStart, durationMs: end &- warningStart, toEnd: false))
            warningCode = 0; warningClosedByReading = false
        }
        /// Lists an ended occurrence, or past maxWarningCodes counts it; true when it was listed.
        @discardableResult private func listWarning(_ code: WarningCode) -> Bool {
            warningClosedByReading = false
            if warnings.count < RideStore.maxWarningCodes { warnings.append(code); return true }
            warningsOmitted &+= 1
            return false
        }
        /// The listed occurrences, and the one still showing (to the end).
        func warningCodes() -> [WarningCode] {
            var all = warnings
            if warningCode != 0 && all.count < RideStore.maxWarningCodes {
                all.append(WarningCode(code: warningCode, startWallMs: warningStart, durationMs: warningSeen &- warningStart, toEnd: true))
            }
            return all
        }
        func heartbeat(_ wall: Int64, _ mono: Int64) { advance(wall, mono); breakAnchor(); closeFast() }
        func stop(_ wall: Int64, _ mono: Int64) { advance(wall, mono); stopped = true; breakAnchor(); closeFast() }

        func accept(_ wall: Int64, _ mono: Int64, _ m: [String: Sample]) {
            let previousMono = lastMono
            let dt = advance(wall, mono)
            if gapOpen { gapReconnected = true; gapOpen = false; openGapSwitchedOff = false }
            let sameClock = mono >= previousMono
            // Each new warning code reading once, at the time it was taken (its sample's age taken off).
            if let reading = RideStore.number(m, RideStore.warningKey, mono), let taken = m[RideStore.warningKey]?.updatedMonoMs {
                if taken != warningReading {
                    warningReading = taken
                    let age: Int64 = mono &- taken
                    warning(reading, Swift.max(startWall, wall &- age))
                }
            } else {
                // No fresh reading (the home reports stopped while the link stays): Volt can't see the code any more, so
                // its occurrence ends at its last fresh reading, not at a later value or the stop (#992 round 1, F02).
                warningLost(warningSeen)
            }
            var voltage = RideStore.number(m, "voltage_v", mono), current = RideStore.number(m, "current_a", mono)
            if let v = voltage, v <= 0 || v > 200 { voltage = nil }
            if let c = current, abs(c) > 500 { current = nil }
            let signPresentBefore = currentSign.present, signKnownBefore = currentSign.everKnown
            if let signSample = m["current_sign_state"], let number = signSample.number { currentSign.signState(number) }
            if let current { currentSign.current(current) }
            // Time before a first sign state belongs to it: a scooter that starts answering 254 was never confirmed.
            if !signPresentBefore && currentSign.latestUnknown {
                heldMs += confirmedMs; heldDrawWh += drawWh; heldRegeneratedWh += regeneratedWh
                confirmedMs = 0; drawWh = 0; regeneratedWh = 0
            }
            let signUnknown = currentSign.latestUnknown
            var power: Double?
            if let voltage, let current, let vs = m["voltage_v"], let cs = m["current_a"],
               vs.updatedMonoMs == cs.updatedMonoMs && vs.sourceCmd == cs.sourceCmd { power = voltage * current }
            var speed = RideStore.number(m, "speed_kmh", mono)
            if let s = speed, s < 0 || s > 200 { speed = nil }
            var soc = RideStore.number(m, "battery_percent", mono)
            if let s = soc, s < 0 || s > 100 { soc = nil }
            var odo = RideStore.number(m, "odometer_km", mono)
            if let o = odo, o < 0 { odo = nil }
            var temperature = RideStore.number(m, "temperature_c", mono)
            let moved = RideStore.motion(self, m, mono, odo)
            if let t = temperature, t < -60 || t > 150 { temperature = nil }
            if let soc { if startSoc == nil { startSoc = soc }; endSoc = soc }
            if let voltage {
                if startVoltage == nil { startVoltage = voltage }
                minVoltage = RideStore.min(minVoltage, voltage); maxVoltage = RideStore.max(maxVoltage, voltage)
            }
            if let temperature { minTemperature = RideStore.min(minTemperature, temperature); maxTemperature = RideStore.max(maxTemperature, temperature) }
            if odo != nil { odoReadings += 1 }
            if let odo {
                if startOdo == nil { startOdo = odo }
                if let endOdo, odo + 0.000001 < endOdo { odometerReset = true }
                endOdo = odo
            }
            if let speed { maxSpeed = RideStore.max(maxSpeed, speed) }
            if let power { peakPower = RideStore.max(peakPower, abs(power)) }
            if let current { maxCurrent = RideStore.max(maxCurrent, abs(current)) }
            let shortInterval = sameClock && dt > 0 && dt <= RideStore.maxIntegrationIntervalMs
            if shortInterval, let previousPower, let power {
                let energy = RideStore.segmentEnergy(previousPower, power, dt)
                let throughput = energy.0 + energy.1
                throughputWh += throughput; electricalMs += dt
                if previousSpeed == nil || speed == nil {
                    unknownMotionThroughputWh += throughput; unknownMotionElectricalMs += dt
                } else if (previousSpeed! + speed!) / 2 > 0.5 {
                    movingThroughputWh += throughput; movingElectricalMs += dt
                } else { stationaryThroughputWh += throughput; stationaryElectricalMs += dt }
                let draw = direction == .POSITIVE_IS_DRAW ? energy.0 : energy.1
                let regen = direction == .POSITIVE_IS_DRAW ? energy.1 : energy.0
                if direction == .UNCONFIRMED { unconfirmedMs += dt }
                else if previousSignUnknown || signUnknown {
                    // Into or out of an unknown state: the interval's energy mixes readings from it.
                    if signKnownBefore { unconfirmedMs += dt }
                    else { heldMs += dt; heldDrawWh += draw; heldRegeneratedWh += regen }
                } else { confirmedMs += dt; drawWh += draw; regeneratedWh += regen }
            }
            // A first 0 or 1 settles what was held: confirmed only if the value's own sign bit had shown a negative.
            if !signKnownBefore && currentSign.everKnown && heldMs > 0 {
                if currentSign.sawNegative { confirmedMs += heldMs; drawWh += heldDrawWh; regeneratedWh += heldRegeneratedWh }
                else { unconfirmedMs += heldMs }
                heldMs = 0; heldDrawWh = 0; heldRegeneratedWh = 0
            }
            previousSignUnknown = signUnknown
            if shortInterval, let previousSpeed, let speed {
                let distance = (previousSpeed + speed) / 2 * Double(dt) / 3600000.0
                speedDistance += distance; speedMs &+= dt
                if (previousSpeed + speed) / 2 > 0.5 { movingMs &+= dt; movingDistance += distance }
                else { stationaryMs &+= dt }
            }
            if let speed {
                if firstSpeed < 0 { firstSpeed = elapsed; firstSpeedKmh = speed }
                else if !(shortInterval && previousSpeed != nil) { speedSkipped = true }
                lastSpeed = elapsed; lastSpeedKmh = speed
                lastSpeedMeasured = Swift.max(firstSpeed, elapsed &- (mono &- m["speed_kmh"]!.updatedMonoMs))
            }
            if dt > RideStore.maxIntegrationIntervalMs && samples > 0 { gaps += 1 }
            previousPower = power; previousSpeed = speed; samples += 1
            let chargingState = RideStore.number(m, "charging_state", mono)
            if voltage != nil || current != nil || speed != nil || soc != nil || odo != nil || temperature != nil || chargingState != nil {
                readingWall = wall; readingMono = mono; readingElapsed = elapsed; readingGaps = gaps
            }
            if moved { motionWall = wall; motionElapsed = elapsed; motionGaps = gaps; speedAtMotion = lastSpeedMeasured; skippedAtMotion = speedSkipped }
            let point = Point(wallMs: wall, monotonicMs: mono, elapsedMs: elapsed, segment: Int(Swift.min(Int64(Int32.max), gaps)),
                              speedCoverageMs: speedMs, voltageV: voltage, powerW: power, speedKmh: speed, batteryPercent: soc,
                              odometerKm: odo, chargingState: chargingState, temperatureC: temperature)
            // FAST rows after this frame map onto its clocks (fast()); a new segment starts where accept() numbers one.
            closeFast()
            if frameGaps < 0 || gaps != frameGaps { segmentStartMono = mono }
            frameGaps = gaps; frameMono = mono; frameElapsed = elapsed; frameSegment = point.segment
            if keepAllPoints {
                speedReads.append(speed != nil ? m["speed_kmh"]!.updatedMonoMs : Int64.min)
                electricalReads.append(voltage != nil ? m["voltage_v"]!.updatedMonoMs : Int64.min)
            }
            lastPoint = point
            rangeInspector?.accept(point)
            if keepAllPoints { points.append(point) }
            else if (samples - 1) % pointStride == 0 {
                if points.count >= RideStore.maxTrendPoints {
                    // Halving: each dropped point's missing readings and temperature go to the kept ones beside it.
                    var i = points.count - 2
                    while i > 0 {
                        let dropped = points.remove(at: i)
                        let kept = RideStore.keepThinned(&points, i - 1, points[i], dropped.missingLive, dropped.temperatureC != nil ? dropped : nil)
                        points[i] = kept
                        i -= 2
                    }
                    pointStride *= 2
                }
                let kept = RideStore.keepThinned(&points, points.count - 1, point, thinnedMissing, thinnedWarm)
                lastPoint = kept
                thinnedMissing = 0
                thinnedWarm = nil
                points.append(kept)
            } else {
                thinnedMissing |= point.missingLive
                if point.temperatureC != nil { thinnedWarm = point }
            }
        }
    }

    /// Rule 3's motion, judged from the journal: a new speed or driving-status push (speed above 0 or status 1), or the
    /// odometer or trip above its previous fresh value. Called before endOdo moves.
    static func motion(_ a: Accumulator, _ m: [String: Sample], _ mono: Int64, _ odo: Double?) -> Bool {
        var moved = false
        let speed = number(m, "speed_kmh", mono), driving = number(m, "driving_status", mono)
        if let push = m[speed != nil ? "speed_kmh" : "driving_status"], speed != nil || driving != nil, push.updatedMonoMs != a.motionPush {
            a.motionPush = push.updatedMonoMs
            moved = (speed.map { $0 > 0 && $0 <= 200 } ?? false) || driving == 1
        }
        if let odo, let endOdo = a.endOdo, odo > endOdo + 0.000001 { moved = true }
        if let trip = number(m, "trip_km", mono), trip >= 0 {
            if let previous = a.previousTrip, trip > previous + 0.000001 { moved = true }
            a.previousTrip = trip
        }
        return moved
    }

    /// Energy between two power readings: (drawn on the positive side, on the negative side), split at the zero crossing.
    static func segmentEnergy(_ a: Double, _ b: Double, _ dt: Int64) -> (Double, Double) {
        let factor = Double(dt) / 3600000.0
        if a >= 0 && b >= 0 { return ((a + b) * factor / 2, 0) }
        if a <= 0 && b <= 0 { return (0, -(a + b) * factor / 2) }
        let magnitude = abs(a) + abs(b)
        let first = a * a / magnitude * factor / 2
        let second = b * b / magnitude * factor / 2
        return a > 0 ? (first, second) : (second, first)
    }

    /// A fresh reading: present, finite and at most maxSensorAgeMs old.
    static func number(_ m: [String: Sample], _ key: String, _ mono: Int64) -> Double? {
        guard let sample = m[key], let number = sample.number, sample.updatedMonoMs >= 0,
              mono >= sample.updatedMonoMs, mono - sample.updatedMonoMs <= maxSensorAgeMs else { return nil }
        return number
    }

    static func min(_ a: Double?, _ b: Double) -> Double { a.map { RideJava.min($0, b) } ?? b }
    static func max(_ a: Double?, _ b: Double) -> Double { a.map { RideJava.max($0, b) } ?? b }
    static func subtract(_ a: Double?, _ b: Double?) -> Double? {
        guard let a, let b else { return nil }
        return a - b
    }

    // ---------------------------------------------------------------- the keep rule (short rides)

    /// The phone's answer when its track couldn't be read in full: no evidence for a discard.
    public static let phoneTrackUnknown = Double.infinity

    /// The keep rule (RideStore.kept): a finished ride is discarded only on positive evidence that it is under 20 s or
    /// 0.01 mi. `phoneKm` is the phone track's distance (nil for none), asked only when it decides.
    public static func kept(_ s: Summary, covered: Bool, odometerReadings: Int, heldKm: Double, phoneKm: (() -> Double?)?) -> Bool {
        if covered {
            if s.shownElapsedMs < minKeepMs { return false }
            return measuredKm(s, odometerReadings: odometerReadings, heldKm: heldKm) + 1e-9 >= minKeepKm || phoneAtLeastMinimum(phoneKm)
        }
        return s.elapsedMs >= minKeepMs || phoneAtLeastMinimum(phoneKm)
    }
    private static func phoneAtLeastMinimum(_ phoneKm: (() -> Double?)?) -> Bool {
        guard let km = phoneKm?() else { return false }
        return km + 1e-9 >= minKeepKm
    }
    /// A covered ride's distance: the larger of the odometer's (two or more readings) and the speed's plus the held ends.
    static func measuredKm(_ s: Summary, odometerReadings: Int, heldKm: Double) -> Double {
        let odometer = odometerReadings >= 2 && s.distanceKm != nil ? s.distanceKm! : 0
        let speed = (s.speedIntegratedDistanceKm ?? 0) + heldKm
        return RideJava.max(odometer, speed)
    }
    /// How a ride ended, for coverage.
    enum EndKind { case quiet, atStop, afterWait }
    static func endKind(_ s: Summary) -> EndKind {
        if s.stopReason == stopAutoParked || s.stopReason == stopAutoQuiet && !s.stopSwitchedOff { return .quiet }
        return s.noMotionStop || s.stopSwitchedOff ? .afterWait : .atStop
    }
    /// Whether the speed integrator covered the whole window, start to end, with no interval it skipped.
    static func covered(_ end: EndKind, stopElapsed: Int64, firstSpeed: Int64, windowEnd: Int64, skipped: Bool) -> Bool {
        if end == .quiet || firstSpeed < 0 || firstSpeed > maxSensorAgeMs || windowEnd < firstSpeed || skipped { return false }
        return end == .afterWait || stopElapsed &- windowEnd <= maxSensorAgeMs
    }
    /// RideStore.stop with discardShort, for a stopped ride: whether it is too short to keep.
    public static func tooShort(_ a: Accumulator, phoneKm: (() -> Double?)?) -> Bool {
        // An elapsed time missing an interval of unknown length (an unset START, then a reboot) can't show the ride
        // was short: it is kept, never held for Undo or deleted (#895 r1; iPhone-only, as the unset START is).
        if a.unknownInterval { return false }
        let result = Summary(a), end = endKind(result)
        let atMotion = end == .afterWait && a.motionElapsed >= 0
        let skipped = a.linkGap() || (end != .afterWait ? a.speedSkipped : atMotion && a.skippedAtMotion)
        let covered = covered(end, stopElapsed: a.elapsed, firstSpeed: a.firstSpeed, windowEnd: atMotion ? a.speedAtMotion : a.lastSpeedMeasured,
                              skipped: skipped)
        let heldKm = a.firstSpeed < 0 ? 0
            : (a.firstSpeedKmh * Double(a.firstSpeed) + (end == .atStop ? a.lastSpeedKmh * Double(Swift.max(0, a.elapsed &- a.lastSpeed)) : 0)) / 3_600_000.0
        return !kept(result, covered: covered, odometerReadings: a.odoReadings, heldKm: heldKm, phoneKm: phoneKm)
    }

    // ---------------------------------------------------------------- the summary

    /// Immutable, unit-explicit values; nil means insufficient evidence (RideStore.Summary).
    public struct Summary: Sendable {
        public let id, scooterId, label, notes, currentDirection, energyInterpretation: String
        public let startMonotonicMs: Int64
        public let startWallMs, endWallMs, elapsedMs, electricalCoverageMs, skippedElectricalMs, speedCoverageMs, movingMs, stationaryMs: Int64
        public let sampleCount, gapCount, clockDiscontinuities, directionChanges: Int64
        public let active, recovered, odometerReset, directionConfirmed: Bool
        public let startBatteryPercent, endBatteryPercent, batteryDropPercent, startVoltageV, minimumVoltageV, maximumVoltageV,
                   observedVoltageDropV, minimumTemperatureC, maximumTemperatureC, startOdometerKm, endOdometerKm, distanceKm,
                   distanceMiles, speedIntegratedDistanceKm, averageSpeedKmh, movingAverageSpeedKmh, maximumSpeedKmh,
                   averageAbsolutePowerW, peakAbsolutePowerW, maximumAbsoluteCurrentA, measuredThroughputWh, drawWh, regeneratedWh,
                   returnedWh, netConsumptionWh, throughputWhPerKm, throughputWhPerMile, netWhPerKm, netWhPerMile: Double?
        public let electricalCoverage, speedCoverage: Double
        public let confirmedDirectionCoverageMs, unconfirmedDirectionCoverageMs: Int64
        /// For a ride whose current is unsigned (PowerSign), the energy as a magnitude; nil otherwise.
        public let unsignedDrawWh: Double?
        public var unsignedCurrent: Bool { unsignedDrawWh != nil }
        public let movingElectricalCoverageMs, stationaryElectricalCoverageMs, unknownMotionElectricalCoverageMs: Int64
        public let movingThroughputWh, stationaryThroughputWh, unknownMotionThroughputWh: Double?
        public let efficiencyStatus: String
        /// Nil while recording; "" for a rider's stop; otherwise a STOP token.
        public let stopReason: String?
        public let automaticStop, noMotionStop, chargingStop, stopSwitchedOff, stopEndsAtMotion: Bool
        public let shownEndWallMs, shownElapsedMs, shownGapCount: Int64
        /// When the scooter last gave a reading (wall ms), 0 before any: heartbeats and gaps don't move it. iPhone-only
        /// (the Live Activity's "last seen" after a relaunch).
        public let lastReadingWallMs: Int64
        public let stopLastReadingMonotonicMs: Int64
        public let stopDisconnectCode: Int
        public let stopPhoneBluetoothOff: Bool
        /// The warning codes the scooter reported, in time order (WarningCode); empty for a ride without any. Nil when
        /// this summary came from the saved index, which keeps none: RideLibrary.withWarningCodes replays it.
        public let warningCodes: [WarningCode]?
        /// Occurrences past maxWarningCodes, counted but not listed (0 when warningCodes is nil).
        public let warningCodesOmitted: Int64

        public init(_ a: Accumulator) {
            id = a.id; scooterId = a.scooterId; label = a.label; notes = a.notes
            warningCodes = a.warningsKnown ? a.warningCodes() : nil
            let openPastCap: Int64 = a.warningCode != 0 && a.warnings.count >= RideStore.maxWarningCodes ? 1 : 0
            warningCodesOmitted = a.warningsKnown ? a.warningsOmitted &+ openPastCap : 0
            currentDirection = a.direction.rawValue; startWallMs = a.startWall; startMonotonicMs = a.startMono
            endWallMs = a.lastWall; elapsedMs = a.elapsed
            electricalCoverageMs = a.electricalMs
            skippedElectricalMs = Swift.max(0, a.elapsed &- a.electricalMs)
            speedCoverageMs = a.speedMs; movingMs = a.movingMs
            stationaryMs = a.stationaryMs; sampleCount = a.samples
            gapCount = a.gaps; clockDiscontinuities = a.clockDiscontinuities; directionChanges = a.directionChanges
            active = !a.stopped; recovered = a.recovered; odometerReset = a.odometerReset
            let details: String? = a.stopped ? a.stopReason : nil
            let quiet = RideStore.isQuietStop(details)
            let params = quiet ? RideStore.stopParameters(details) : [:]
            stopReason = quiet ? RideStore.stopAutoQuiet : details
            noMotionStop = stopReason == RideStore.stopAutoNoMotion
            chargingStop = stopReason == RideStore.stopCharging
            automaticStop = quiet || stopReason == RideStore.stopAutoParked
            let last = RideJava.parseLong(params["last"]) ?? -1
            stopLastReadingMonotonicMs = last < -1 ? -1 : last
            stopDisconnectCode = RideStore.disconnectCode(params)
            stopPhoneBluetoothOff = params["phone_bt"] == "off"
            stopSwitchedOff = quiet && stopDisconnectCode == RideStore.switchedOffCode
            let trim = (automaticStop || noMotionStop) && a.readingElapsed >= 0 && a.readingElapsed <= a.elapsed
            let still = (noMotionStop || stopSwitchedOff) && a.motionElapsed >= 0 && a.motionElapsed <= a.elapsed
            stopEndsAtMotion = still
            shownEndWallMs = still ? a.motionWall : trim ? a.readingWall : a.lastWall
            shownElapsedMs = still ? a.motionElapsed : trim ? a.readingElapsed : a.elapsed
            shownGapCount = still ? a.motionGaps : trim ? a.readingGaps : a.gaps
            lastReadingWallMs = a.readingWall
            let signedHeld = a.currentSign.signedRide
            confirmedDirectionCoverageMs = a.confirmedMs + (signedHeld ? a.heldMs : 0)
            unconfirmedDirectionCoverageMs = a.unconfirmedMs + (signedHeld ? 0 : a.heldMs)
            movingElectricalCoverageMs = a.movingElectricalMs
            stationaryElectricalCoverageMs = a.stationaryElectricalMs
            unknownMotionElectricalCoverageMs = a.unknownMotionElectricalMs
            movingThroughputWh = a.movingElectricalMs == 0 ? nil : a.movingThroughputWh
            stationaryThroughputWh = a.stationaryElectricalMs == 0 ? nil : a.stationaryThroughputWh
            unknownMotionThroughputWh = a.unknownMotionElectricalMs == 0 ? nil : a.unknownMotionThroughputWh
            directionConfirmed = confirmedDirectionCoverageMs > 0 && unconfirmedDirectionCoverageMs == 0
            unsignedDrawWh = !signedHeld && a.heldMs > 0 && a.unconfirmedMs == 0 ? a.heldDrawWh - a.heldRegeneratedWh : nil
            startBatteryPercent = a.startSoc; endBatteryPercent = a.endSoc
            batteryDropPercent = RideStore.subtract(a.startSoc, a.endSoc)
            startVoltageV = a.startVoltage; minimumVoltageV = a.minVoltage
            maximumVoltageV = a.maxVoltage
            let voltageDrop = RideStore.subtract(a.startVoltage, a.minVoltage)
            observedVoltageDropV = voltageDrop.map { RideJava.max(0, $0) }
            minimumTemperatureC = a.minTemperature; maximumTemperatureC = a.maxTemperature
            startOdometerKm = a.startOdo; endOdometerKm = a.endOdo
            let odoDelta = RideStore.subtract(a.endOdo, a.startOdo)
            let distance: Double? = !a.odometerReset && odoDelta != nil && odoDelta! >= 0 ? odoDelta : nil
            distanceKm = distance
            distanceMiles = distance.map { $0 / RideStore.kmPerMile }
            speedIntegratedDistanceKm = a.speedMs == 0 ? nil : a.speedDistance
            averageSpeedKmh = a.speedMs == 0 ? nil : a.speedDistance * 3600000 / Double(a.speedMs)
            movingAverageSpeedKmh = a.movingMs == 0 ? nil : a.movingDistance * 3600000 / Double(a.movingMs)
            maximumSpeedKmh = a.maxSpeed
            averageAbsolutePowerW = a.electricalMs == 0 ? nil : a.throughputWh * 3600000 / Double(a.electricalMs)
            peakAbsolutePowerW = a.peakPower; maximumAbsoluteCurrentA = a.maxCurrent
            let throughput: Double? = a.electricalMs == 0 ? nil : a.throughputWh
            measuredThroughputWh = throughput
            let confirmedDrawWh = a.drawWh + (signedHeld ? a.heldDrawWh : 0), confirmedRegenWh = a.regeneratedWh + (signedHeld ? a.heldRegeneratedWh : 0)
            drawWh = confirmedDirectionCoverageMs == 0 ? nil : confirmedDrawWh
            regeneratedWh = confirmedDirectionCoverageMs == 0 ? nil : confirmedRegenWh
            returnedWh = regeneratedWh
            let net: Double? = directionConfirmed ? confirmedDrawWh - confirmedRegenWh : nil
            netConsumptionWh = net
            energyInterpretation = !directionConfirmed
                ? "Absolute measured electrical throughput. Current direction is not confirmed for the full recording."
                : "Configured current direction. Battery input can include charger input; it is not proof of regenerative braking."
            electricalCoverage = a.elapsed == 0 ? 0 : Swift.min(1, Double(a.electricalMs) / Double(a.elapsed))
            speedCoverage = a.elapsed == 0 ? 0 : Swift.min(1, Double(a.speedMs) / Double(a.elapsed))
            let adequateDistance = distance != nil && distance! + 1e-9 >= RideStore.minEfficiencyDistanceKm
            let adequateCoverage = electricalCoverage >= RideStore.minEfficiencyCoverage
            let perKm: Double? = adequateDistance && adequateCoverage && throughput != nil ? throughput! / distance! : nil
            throughputWhPerKm = perKm
            throughputWhPerMile = perKm.map { $0 * RideStore.kmPerMile }
            let netPerKm: Double? = adequateDistance && adequateCoverage && net != nil ? net! / distance! : nil
            netWhPerKm = netPerKm
            netWhPerMile = netPerKm.map { $0 * RideStore.kmPerMile }
            efficiencyStatus = odometerReset ? "Odometer changed backwards; distance unavailable"
                : !adequateDistance ? "Record at least 0.2 km of odometer distance"
                : !adequateCoverage ? "Electrical coverage below 80%; efficiency unavailable"
                : !directionConfirmed ? "Measured throughput per distance; current direction unconfirmed"
                : "Measured net energy per distance; coverage is reported separately"
        }

        /// The stop reason as the analysis JSON names it (Summary.fields "stopReason").
        public var stopReasonName: String? {
            guard let stopReason else { return nil }
            return stopReason == RideStore.stopAutoQuiet ? "automatic_quiet_disconnect"
                : automaticStop ? "automatic_parked_disconnect" : stopReason.isEmpty ? "rider" : stopReason
        }
        /// Whether Volt ended it by itself (parked, went quiet, no motion or charging) rather than the rider.
        public var endedByItself: Bool { automaticStop || noMotionStop || chargingStop }
    }
}
