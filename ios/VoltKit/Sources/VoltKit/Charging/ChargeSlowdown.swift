// Port of ChargeSlowdown.java: "Charging slowed" on the UT5 MAX (ut5-fast-thermal-v10). The charge's current well
// below the level the battery's BMS gives a healthy charge; the battery temperature names why. One profile's charge;
// nothing is persisted. See the Java for the evidence behind every constant.
import Foundation

public final class ChargeSlowdown {
    /// Why charging is slowed.
    public enum Cause: String, Sendable { case cold = "COLD", hot = "HOT", plain = "PLAIN" }

    /// An immutable view for the estimate and the charging status.
    public struct State: Sendable {
        /// Not slowed, nothing known: no charge watched, another scooter, simulation, or stale readings.
        public static let NONE = State(false, nil, nil, false)
        public let slowed: Bool
        /// Why, while slowed; nil otherwise.
        public let cause: Cause?
        /// The latest fresh battery temperature (C) of the watched charge, or nil.
        public let batteryTempC: Double?
        /// This charge was slowed while the battery sat in the BMS's cold band: Charge done by allows COLD_TAIL_MINUTES more.
        public let coldTail: Bool
        /// How fast the cold estimate's battery warms (C a minute).
        public let warmRate: Double

        init(_ slowed: Bool, _ cause: Cause?, _ batteryTempC: Double?, _ coldTail: Bool, _ warmRate: Double = ChargeSlowdown.WARM_SHOWN) {
            self.slowed = slowed; self.cause = slowed ? cause : nil; self.batteryTempC = batteryTempC; self.coldTail = coldTail
            self.warmRate = warmRate
        }
    }

    static let FULL_AMPS = 10.05, STEP_AMPS = 8.0, STEP_SOC = 80.0
    static let STEP_END_SOC = 85.0
    static let SHOW = 0.90, CLEAR = 0.95
    static let CV_MARGIN = 0.15, CV_EDGE_V = FastChargeTaper.CV_SET - 0.15
    static let LIMIT_MARGIN = 2.0
    static let HOLD_MS: Int64 = 20_000, START_MS: Int64 = 20_000, CLEAR_MS: Int64 = 60_000, GAP_MS: Int64 = 30_000
    static let SOFT_START_MS: Int64 = 90_000
    static let HOT_START_MS: Int64 = 70_000
    static let RISE_STEP_AMPS = 0.3
    static let RISE_MS: Int64 = 30_000
    static let STANDARD_LOW_AMPS = 1.9
    static let ANY_SHOW_AMPS = 1.6, ANY_CLEAR_AMPS = 1.7
    static let STOCK_CV_EDGE_V = Ut5MaxStockChargeReference.FINISH_CV_SET - 0.15, STOCK_CV_DROP = Ut5MaxStockChargeReference.FINISH_CV_DROP
    static let MAX_SILENCE_MS = FastChargeTaper.MAX_SILENCE_MS
    static let COLD_NAME_C = 21.0, HOT_NAME_C = 35.0
    static let COLD_LOW_C = 15.0, COLD_FULL_C = 20.0, COLDEST_AMPS = 5.5, COOL_AMPS = 8.5
    static let WARM_SHOWN = 0.25, WARM_PLAN = 0.15
    static let WARM_MEASURE_MINUTES = 10
    static let WARM_FLOOR = 0.10
    static let COLD_TAIL_MINUTES = 6.0
    static let PACK_OHMS = 0.10

    private var profile: String?
    private var on = false, coldSeen = false
    private var knownCharger: ChargeSessionStore.Charger?
    private var fastRule = false
    private var cause: Cause?
    private var temperature: Double?
    private var start: Int64 = 0, since: Int64 = -1, last: Int64 = 0
    private var holdAmps = Double.nan
    private var lowFast: Int64 = 0, lowAny: Int64 = 0
    private var lowFastAmps = Double.nan
    private var warmFirst: Int64 = -1, warmMinute: Int64 = 0
    private var minuteSum = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
    private var minuteCount = 0, minutes = 0

    public init() {}

    public func reset() { profile = nil; clearCharge() }

    /// The healthy current at this displayed battery level.
    static func expectedAmps(_ soc: Double) -> Double { soc < STEP_SOC ? FULL_AMPS : STEP_AMPS }

    static let COLD_LEVEL_BAND = 0.10

    /// A BMS cold level explains this live current, and that level lies below the expected current.
    static func coldExplains(_ temperatureC: Double?, _ amps: Double, _ expected: Double) -> Bool {
        guard let temperatureC, temperatureC.isFinite, temperatureC < COLD_FULL_C, amps.isFinite else { return false }
        let level = temperatureC < COLD_LOW_C ? COLDEST_AMPS : COOL_AMPS
        if near(amps, level) { return level < expected }
        return temperatureC < COLD_LOW_C + 1 && near(amps, COLDEST_AMPS) && COLDEST_AMPS < expected
    }

    private static func near(_ amps: Double, _ level: Double) -> Bool { abs(amps - level) <= COLD_LEVEL_BAND * level }

    static func cause(_ temperatureC: Double?) -> Cause {
        guard let temperatureC, temperatureC.isFinite else { return .plain }
        return temperatureC <= COLD_NAME_C ? .cold : temperatureC >= HOT_NAME_C ? .hot : .plain
    }

    /// One reading (see the Java). limit nil counts as 100; sampleMs is the paired reading's monotonic time.
    public func observe(_ profile: String?, _ productId: Int, _ ratedAh: Double?, _ charger: ChargeSessionStore.Charger?, _ charging: Bool?,
                        _ soc: Double?, _ volts: Double?, _ amps: Double?, _ temperatureC: Double?, _ limit: Double?, _ sampleMs: Int64) {
        guard let profile, !profile.isEmpty, let charging else { return }
        if profile != self.profile { reset(); self.profile = profile }
        if !charging { clearCharge(); return }
        guard let soc, let volts, let amps, soc.isFinite, volts.isFinite, amps.isFinite, sampleMs > 0 else { return }
        if sampleMs == last { return }
        if last > 0 && (sampleMs < last || sampleMs - last > Self.MAX_SILENCE_MS) { clearCharge() }
        if productId != Ut5MaxFastChargeReference.PRODUCT_ID || ratedAh == nil || !FastChargeTaper.calibratedPack(ratedAh!) {
            on = false; since = -1; last = 0; temperature = nil; warmFirst = -1; knownCharger = nil; holdAmps = .nan
            lowFast = 0; lowAny = 0; lowFastAmps = .nan
            return
        }
        if last == 0 || sampleMs - last >= Self.GAP_MS { start = sampleMs; since = -1 }
        if let charger, let known = knownCharger, charger != known { on = false; since = -1; start = sampleMs; warmFirst = -1 }
        if let charger { knownCharger = charger }
        let fast = charger == .highSpeed
        if fast != fastRule { fastRule = fast; since = -1 }
        last = sampleMs
        temperature = temperatureC != nil && temperatureC!.isFinite ? temperatureC : nil
        if let temperature { warming(temperature, sampleMs) }
        let current = abs(amps), expected = Self.expectedAmps(soc)
        let hot = temperature != nil && temperature! >= Self.HOT_NAME_C
        let early = sampleMs - start < (hot ? Self.HOT_START_MS : Self.SOFT_START_MS)
        let cutoff = limit != nil && limit!.isFinite && limit! > 0 && limit! <= 100 ? limit! : 100
        let eligible = volts + FastChargeTaper.CV_DROP * current < Self.CV_EDGE_V && soc < cutoff - Self.LIMIT_MARGIN
            && sampleMs - start >= Self.START_MS
            && (fast || volts + Self.STOCK_CV_DROP * current < Self.STOCK_CV_EDGE_V)
        if !eligible { on = false; since = -1 }
        else {
            let want = fast ? (on ? current / expected < Self.CLEAR : current / expected < Self.SHOW)
                : (on ? current < Self.ANY_CLEAR_AMPS : current < Self.ANY_SHOW_AMPS)
            if on && Self.risen(charger, current, expected, lowFast > 0 && lowFastAmps < Self.SHOW * expected ? lowFast : 0, lowAny, sampleMs) {
                on = false; since = -1
            } else if want == on { since = -1 }
            else {
                if since < 0 || want && current >= holdAmps + Self.RISE_STEP_AMPS { since = sampleMs; holdAmps = current }
                if sampleMs - since >= (want ? Self.HOLD_MS : Self.CLEAR_MS) && !(want && early) {
                    on = want; since = -1
                    if on { cause = Self.cause(temperature) }
                }
            }
        }
        if current < Self.SHOW * expected { lowFast = sampleMs; lowFastAmps = current }
        if current < Self.ANY_SHOW_AMPS || on && current < Self.ANY_CLEAR_AMPS { lowAny = sampleMs }
        if on && cause == .plain { cause = Self.cause(temperature) }
        if on, let temperature, temperature < Self.COLD_FULL_C { coldSeen = true }
    }

    /// A rise to the charger's normal level, which clears at once.
    static func risen(_ charger: ChargeSessionStore.Charger?, _ current: Double, _ expected: Double, _ lowFast: Int64, _ lowAny: Int64,
                      _ sampleMs: Int64) -> Bool {
        let fast = current >= CLEAR * expected && lowFast > 0 && sampleMs - lowFast <= RISE_MS
        let standard = current >= STANDARD_LOW_AMPS && lowAny > 0 && sampleMs - lowAny <= RISE_MS
        if charger == .highSpeed { return fast }
        if charger == .stock { return standard }
        return fast || standard
    }

    /// The state for this profile's charge at nowMs: NONE for another profile, without a watched charge, and not slowed
    /// once the last reading is GAP_MS old.
    public func state(_ profile: String?, _ nowMs: Int64) -> State {
        guard let profile, profile == self.profile, last > 0 else { return State.NONE }
        let fresh = nowMs >= last && nowMs - last < Self.GAP_MS
        if !fresh { return coldSeen ? State(false, nil, nil, true) : State.NONE }
        return State(on, cause, temperature, coldSeen, warmRate())
    }

    private func warming(_ c: Double, _ ms: Int64) {
        if warmFirst < 0 || ms < warmFirst {
            warmFirst = ms; warmMinute = 0; minuteSum = 0; sx = 0; sy = 0; sxx = 0; sxy = 0; minuteCount = 0; minutes = 0
        }
        let minute = (ms - warmFirst) / 60_000
        if minute != warmMinute && minuteCount > 0 {
            let y = minuteSum / Double(minuteCount)
            sx += Double(warmMinute); sy += y; sxx += Double(warmMinute) * Double(warmMinute); sxy += Double(warmMinute) * y; minutes += 1
            minuteSum = 0; minuteCount = 0
        }
        warmMinute = minute; minuteSum += c; minuteCount += 1
    }

    /// The warming rate the cold estimate uses now (State.warmRate).
    func warmRate() -> Double {
        if minutes < Self.WARM_MEASURE_MINUTES { return Self.WARM_SHOWN }
        let m = Double(minutes)
        let slope = (m * sxy - sx * sy) / (m * sxx - sx * sx)
        return slope.isFinite ? chMax(Self.WARM_FLOOR, chMin(Self.WARM_SHOWN, slope)) : Self.WARM_SHOWN
    }

    private func clearCharge() {
        on = false; coldSeen = false; fastRule = false; cause = nil; temperature = nil; start = 0; last = 0; since = -1; warmFirst = -1
        knownCharger = nil; holdAmps = .nan; lowFast = 0; lowAny = 0; lowFastAmps = .nan
    }
}
