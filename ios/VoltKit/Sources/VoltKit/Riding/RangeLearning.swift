// Port of RangeLearning.java: Range at this pace while Volt is still learning a scooter (owner, Dec 7 2026). Riding mode
// keeps the name, greys the reading and puts a blue "?" at the name's upper right, instead of standing in the scooter's
// own range. A tap, while stopped, says what's still missing against LearnedRangeEstimate's thresholds. Pure: why the
// "?" shows, the shortfall, when its rings pulse and its tap opens, and the sheet's lines (RidingScreen.learningLines).

public enum RangeLearning {
    /// Battery points each recorded ride uses that the gauge never counts: its first, partial point.
    public static let UNCOUNTED_PER_RIDE = 1

    /// app_settings: the rider has tapped the "?" once, so its rings stop for good (backed up: PrefsRegistry).
    public static let SEEN_KEY = PrefsRegistry.App.ridingRangeLearningSeen.name

    public enum Why: String, Sendable, Equatable {
        /// No "?": another content, or Range at this pace runs on the live energy model (or its answer is on the way).
        case NONE
        /// Volt is still learning this scooter: the sheet counts what's missing.
        case LEARNING
        /// The scooter reports no power, so the energy model never comes: the sheet says why, with no countdown.
        case NO_POWER
    }

    /// The sheet's countdown sentence.
    public enum Line: String, Sendable, Equatable { case NONE, RIDES_AND_BATTERY, RIDES, BATTERY, DISTANCE }

    /// The energy model's own counts from a learned result: rides with power readings, gauge points counted, their km.
    public struct Progress: Sendable, Equatable {
        /// False when the result couldn't be worked out (unreadable rides, no storage): no countdown then.
        public let readable: Bool
        public let rides, batteryPoints, olderRides: Int
        public let km: Double

        public init(readable: Bool, rides: Int, batteryPoints: Int, km: Double, olderRides: Int) {
            self.readable = readable; self.rides = rides; self.batteryPoints = batteryPoints; self.km = km; self.olderRides = olderRides
        }

        /// Nil for no result. A result beside an unreadable journal isn't readable either, even when Volt's distance
        /// model is ready (council 2.0.8 P3): the ride that couldn't be read might have counted, so no exact countdown.
        public static func of(_ r: LearnedRangeEstimate.Result?) -> Progress? {
            guard let r else { return nil }
            let readable = r.status != .UNAVAILABLE && r.unreadableRides == 0
            return Progress(readable: readable, rides: r.energyRides, batteryPoints: r.gaugePoints, km: r.energyKm,
                            olderRides: r.olderRides)
        }

        /// A recorded ride had power readings, so this scooter reports power.
        public var powerEvidence: Bool { rides > 0 || batteryPoints > 0 }
    }

    /// What's left: the sentence, and its numbers (km only when distance alone is short).
    public struct Gap: Sendable, Equatable {
        public let line: Line
        public let rides, batteryPoints: Int
        public let km: Double
        /// Rides older than the 90-day window exist and no longer count.
        public let olderRides: Bool
    }

    /// Why Range at this pace carries the "?". `paceModel`: RidingSession.paceModel (the live energy model runs, or its
    /// answer hasn't come yet); `powerSeen`: this riding mode has had a power reading; `powerMissing`: battery readings
    /// have kept coming for a while with no power reading among them (RidingSession.powerMissing), so the scooter has
    /// none; never on the first battery reading.
    public static func why(_ content: String?, paceModel: Bool, progress: Progress?, powerSeen: Bool, powerMissing: Bool) -> Why {
        if content != RidingLayout.RANGE_AT_PACE || paceModel { return .NONE }
        let power = powerSeen || progress?.powerEvidence == true
        return !power && powerMissing ? .NO_POWER : .LEARNING
    }

    /// How long battery readings come without a power reading before riding mode says the scooter has none: at least
    /// 5 s, and three of the electrical report's intervals when it's polled slower (a battery reading can land a second
    /// or more before the first power reading on a scooter that has them; council 2.0.8 P3).
    public static let NO_POWER_WAIT_MS: Int64 = 5000
    public static func noPowerWaitMs(_ electricalIntervalMs: Int64) -> Int64 {
        Swift.max(NO_POWER_WAIT_MS, RidingValues.STALE_INTERVALS * Swift.max(0, electricalIntervalMs))
    }

    /// The shortfall against the energy model's thresholds: rides first, then battery used; distance only when it's the
    /// one thing left. No countdown without a readable result. The battery figure is what the rider must use, not what
    /// the model still has to count: each ride's first, partial point never counts, so each ride still needed adds that
    /// point back. With the rides already enough, battery alone is short and the rides it takes are estimated from the
    /// rider's own average ride (counted points per ride so far, never under 1), at least one (council 2.0.8 P3): three
    /// 4% rides count 9, so 11 more to count is 4 more such rides, about 15%.
    public static func gap(_ p: Progress?) -> Gap {
        guard let p, p.readable else { return Gap(line: .NONE, rides: 0, batteryPoints: 0, km: 0, olderRides: false) }
        let rides = Swift.max(0, LearnedRangeEstimate.minRides - p.rides)
        let short: Double = LearnedRangeEstimate.minBatteryPoints - Double(p.batteryPoints) - 1e-9
        let counted = Int(Swift.max(0, short.rounded(.up)))
        let perRide = rides > 0 ? rides : ridesFor(counted, p)
        let points = counted > 0 ? counted + perRide * UNCOUNTED_PER_RIDE : 0
        let km = Swift.max(0, LearnedRangeEstimate.minDistanceKm - p.km)
        let line: Line
        if rides > 0 && points > 0 { line = .RIDES_AND_BATTERY }
        else if rides > 0 { line = .RIDES }
        else if points > 0 { line = .BATTERY }
        else if km > 1e-9 { line = .DISTANCE }
        else { line = .NONE }
        return Gap(line: line, rides: rides, batteryPoints: points, km: line == .DISTANCE ? km : 0, olderRides: p.olderRides > 0)
    }

    /// The rides it takes to count this many more points at the rider's average ride so far (counted points per ride
    /// with power readings, taken as at least 1, so a history of tiny rides can't ask for an endless number), at least one.
    public static func ridesFor(_ counted: Int, _ p: Progress) -> Int {
        if counted <= 0 { return 0 }
        let average: Double = p.rides > 0 ? Swift.max(1, Double(p.batteryPoints) / Double(p.rides)) : 1
        let needed: Double = Double(counted) / average - 1e-9
        return Swift.max(1, Int(needed.rounded(.up)))
    }

    /// A distance left, in the rider's unit, rounded up to a tenth so it never reads 0.0.
    public static func tenthsUp(_ km: Double, _ units: String?) -> Double {
        let tenths: Double = RidingFocus.distance(km, units) * 10 - 1e-9
        return tenths.rounded(.up) / 10
    }

    /// The rings pulse until the first tap, only while stopped, never with animations off, and only while Volt is in
    /// sight: in front or visible but not active (the app switcher's card, Control Center or a notification over it),
    /// as Android follows the activity's start and stop rather than its resume (council 2.0.8 P3).
    public static func rings(_ why: Why, seen: Bool, stopped: Bool, motion: Bool, onScreen: Bool) -> Bool {
        why != .NONE && !seen && stopped && motion && onScreen
    }

    /// A tap opens the sheet only while stopped (the layout picker's gate) and below the sheet's close speed, so a tap
    /// just after setting off doesn't flash it open. `kmh`: the live speed, nil when disconnected or none has come.
    public static func opens(_ why: Why, stopped: Bool, kmh: Double?) -> Bool {
        why != .NONE && stopped && (kmh == nil || kmh! < RidingFrames.MENU_CLOSE_KMH)
    }

    /// The live speed at or past the sheet's close speed: riding off closes it (RidingScreen.refresh).
    public static func closes(kmh: Double?) -> Bool { kmh != nil && kmh! >= RidingFrames.MENU_CLOSE_KMH }

    /// The sheet's lines (RidingScreen.learningLines): why there's no Range at this pace yet, what's missing, and the
    /// 90-day window when rides aged out. NO_POWER: its one sentence. The second line, when LEARNING, is the countdown
    /// (drawn in the text colour; the rest muted).
    public static func lines(_ why: Why, _ progress: Progress?, units: String) -> [String] {
        if why == .NO_POWER { return [TextCatalog.string("riding_range_learning_no_power")] }
        var out = [TextCatalog.string("riding_range_learning_body")]
        let g = gap(progress)
        let battery = TextCatalog.string("fmt_percent", String(g.batteryPoints))
        switch g.line {
        case .RIDES_AND_BATTERY: out.append(TextCatalog.plural("riding_range_learning_rides_battery", g.rides, g.rides, battery))
        case .RIDES: out.append(TextCatalog.plural("riding_range_learning_rides", g.rides, g.rides))
        case .BATTERY: out.append(TextCatalog.string("riding_range_learning_battery", battery))
        case .DISTANCE:
            let figure = RidingShownFormat.quantity(RidingShownFormat.decimal(tenthsUp(g.km, units), 1), RidingShownFormat.distanceUnit(units))
            out.append(TextCatalog.string("riding_range_learning_distance", figure))
        case .NONE: break
        }
        let days = LearnedRangeEstimate.windowDays
        if g.olderRides { out.append(TextCatalog.plural("riding_range_learning_window", days, days)) }
        return out
    }
}
