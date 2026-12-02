// Port of LiveRangeEstimator.java: riding mode's "range at this pace": battery energy left divided by the energy per km
// of the last half minute or so ridden at the rider's cruising speed. It reacts within seconds to a climb or a faster
// pace and holds through stops, coasting and slowdowns. In memory only.
import Foundation

public final class LiveRangeEstimator {
    /// Tunables (docs/validation/live-range.md#tuning).
    public struct Params: Sendable {
        public var rateTauS = 16.0
        public var riseTauS = 3.0, relaxTauS = 20.0
        public var priorS = 20.0
        public var speedTauS = 4.0, cruiseRiseTauS = 8.0, cruiseFallTauS = 90.0, cruiseSlowTauS = 300.0
        public var paceShare = 0.6, minPaceKmh = 8.0, movingKmh = 2.0
        public var coastShare = 0.25
        public var floorFactor = 0.5, ceilingFactor = 3.0
        public var settleS = 30.0, settleShare = 0.5
        public var maxIntervalMs: Int64 = 12000, staleMs: Int64 = 15000, holdAfterMs: Int64 = 5000, resetAfterMs: Int64 = 600000
        public init() {}
    }
    static let priorSpeedKmh = 20.0

    /// Battery energy table and starting energy per km, from the learned range model.
    public struct Prior {
        let whPerKm: Double?
        let table: ((Double) -> Double?)?
        let lowestSeenPercent: Int?
        /// DISTANCE model only: its remaining km, shown as an approximate fallback.
        let distance: LearnedRangeEstimate.Result?
        let learned: ((Double?) -> Double?)?

        /// Nil when the learned model has no ready result.
        public static func of(_ r: LearnedRangeEstimate.Result?) -> Prior? {
            guard let r, r.status == .READY else { return nil }
            if r.model == .ENERGY, let whPerKm = r.whPerKm, whPerKm > 0 {
                return Prior(whPerKm: whPerKm, table: { r.energyLeftWh($0) }, lowestSeenPercent: r.lowestSeenPercent, distance: nil,
                             learned: { r.remainingKm($0) })
            }
            return Prior(whPerKm: nil, table: nil, lowestSeenPercent: nil, distance: r, learned: { r.remainingKm($0) })
        }

        /// A linear battery of fullWh at whPerKm: tests, replays and simulation.
        public static func synthetic(whPerKm: Double, fullWh: Double, lowestSeen: Int?) -> Prior {
            Prior(whPerKm: whPerKm, table: { p in p >= 0 && p <= 100 ? fullWh * p / 100 : nil }, lowestSeenPercent: lowestSeen, distance: nil,
                  learned: { p in
                      guard let p, p.isFinite, p >= 0, p <= 100 else { return nil }
                      return fullWh * p / 100 / whPerKm
                  })
        }

        /// Volt's learned remaining km at a battery reading; nil without one.
        public func learnedKm(_ percent: Double?) -> Double? {
            guard let percent, let learned, let km = learned(percent), km.isFinite, km >= 0 else { return nil }
            return km
        }
        var energy: Bool { table != nil }
        func energyAt(_ percent: Double) -> Double? { table!(Swift.max(0, Swift.min(100, percent))) }
    }

    public struct Snapshot: Sendable {
        public let monoMs: Int64
        public let available, charging, energyModel: Bool
        public let rawKm, energyLeftWh, rateWhPerKm, cruiseKmh, batteryPercent: Double?
        public let liveShare, movingKm: Double
        public let atPaceMs: Int64
        public let held, settling, belowSeen, stale: Bool
    }

    public let params: Params
    private var prior: Prior?
    private var level: Int?, energyLeft: Double?, socReading: Double?
    private var fadedWh = 0.0, fadedKm = 0.0, priorKm = 0.0, rate = 0.0, atPaceMs: Int64 = 0
    private var smoothKmh = Double.nan, cruiseKmh = 0.0, movingKm = 0.0, speedKm = 0.0
    private var odoStart: Double?, odoNow: Double?
    private var last: Int64 = -1, lastPaceMs: Int64 = -1, lastSocMs: Int64 = -1, lastPowerMs: Int64 = -1
    private var lastSpeed: Double?, lastPower: Double?
    private var charging = false

    public init(params: Params = Params()) { self.params = params; reset(nil) }

    /// New prior (profile change, new learned result) or a fresh start; forgets this ride.
    public func reset(_ prior: Prior?) { self.prior = prior; clearRide() }

    private func clearRide() {
        level = nil; energyLeft = nil; socReading = nil; atPaceMs = 0
        let r0 = prior.map { $0.energy ? $0.whPerKm! : 0 } ?? 0
        priorKm = Self.priorSpeedKmh * params.priorS / 3600; fadedKm = priorKm; fadedWh = r0 * priorKm; rate = r0
        smoothKmh = .nan; cruiseKmh = 0; movingKm = 0; speedKm = 0; odoStart = nil; odoNow = nil
        last = -1; lastPaceMs = -1; lastSocMs = -1; lastPowerMs = -1; lastSpeed = nil; lastPower = nil
    }

    /// One telemetry update. Power is signed, positive = draw; any reading may be missing.
    public func accept(monoMs: Int64, speedKmh: Double?, powerW: Double?, socPercent: Double?, odometerKm: Double?, charging: Bool) {
        if charging { clearRide(); self.charging = true; return }
        self.charging = false
        if last >= 0 && (monoMs - last > params.resetAfterMs || monoMs < last) { clearRide() }
        let v: Double? = RideJava.finite(speedKmh) && speedKmh! >= 0 ? speedKmh : nil
        let p: Double? = RideJava.finite(powerW) ? powerW : nil
        let ok = last >= 0 && monoMs > last && monoMs - last <= params.maxIntervalMs
        let dt = ok ? Double(monoMs - last) / 1000.0 : 0
        if let odometerKm, odometerKm.isFinite {
            if odoStart == nil || odometerKm < odoStart! { odoStart = odometerKm }
            odoNow = odometerKm
        }
        let dWh = ok && p != nil && lastPower != nil ? (lastPower! + p!) / 2 * dt / 3600 : .nan
        let dKmRaw = ok && v != nil && lastSpeed != nil ? (lastSpeed! + v!) / 2 * dt / 3600 : .nan
        if !dKmRaw.isNaN { speedKm += dKmRaw }
        let scale = odoStart != nil && odoNow! - odoStart! >= 1 && speedKm > 0 ? Self.clamp((odoNow! - odoStart!) / speedKm, 0.75, 1.25) : 1
        let dKm = dKmRaw * scale
        let gate = Swift.max(params.minPaceKmh, params.paceShare * cruiseKmh)
        var atPace = false
        if !dWh.isNaN && !dKm.isNaN, let prior, prior.energy {
            atPace = RideJava.min(v!, lastSpeed!) >= gate && dWh >= params.coastShare * prior.whPerKm! * dKm
        }
        if let v {
            smoothKmh = smoothKmh.isNaN || !ok ? v : smoothKmh + (v - smoothKmh) * Self.fade(dt, params.speedTauS)
            if ok && v >= params.movingKmh && smoothKmh >= params.movingKmh {
                cruiseKmh += (smoothKmh - cruiseKmh) * Self.fade(dt, smoothKmh > cruiseKmh ? params.cruiseRiseTauS
                    : smoothKmh >= gate ? params.cruiseFallTauS : params.cruiseSlowTauS)
            }
            if ok && !dKm.isNaN && RideJava.min(v, lastSpeed!) >= params.movingKmh { movingKm += dKm }
        }
        if let prior, prior.energy {
            if atPace {
                let f = exp(-dt / params.rateTauS)
                fadedWh = fadedWh * f + dWh; fadedKm = fadedKm * f + dKm; priorKm *= f
                atPaceMs += monoMs - last; lastPaceMs = monoMs
                let r0 = prior.whPerKm!, live = Self.clamp(fadedWh / fadedKm, params.floorFactor * r0, params.ceilingFactor * r0)
                rate += (live - rate) * Self.fade(dt, live > rate ? params.riseTauS : params.relaxTauS)
            }
            battery(socPercent, dWh, monoMs, prior)
        } else if let socPercent, socPercent.isFinite, socPercent >= 0, socPercent <= 100 { socReading = socPercent; lastSocMs = monoMs }
        if p != nil { lastPowerMs = monoMs }
        lastSpeed = v; lastPower = p; last = monoMs
    }

    /// Energy left between gauge steps (see the Java).
    private func battery(_ soc: Double?, _ dWh: Double, _ monoMs: Int64, _ prior: Prior) {
        if let left = energyLeft, !dWh.isNaN, let level {
            energyLeft = Self.clamp(left - dWh, prior.energyAt(Double(level) - 0.5), prior.energyAt(Double(level) + 0.5))
        }
        guard let soc, soc.isFinite, soc >= 0, soc <= 100 else { return }
        let s = Int(RideJava.round(soc)); socReading = soc; lastSocMs = monoMs
        if level == nil || s > level! || s < level! - 1 { energyLeft = prior.energyAt(Double(s)) }
        else if s == level! - 1 { energyLeft = prior.energyAt(Double(s) + 0.5) }
        level = s
    }

    public func snapshot(_ nowMonoMs: Int64) -> Snapshot {
        let available = !charging && socReading != nil
        let energy = prior?.energy ?? false
        var raw: Double?, left: Double?, r: Double?
        if available && energy, let energyLeft, rate > 0 { left = RideJava.max(0, energyLeft); r = rate; raw = left! / rate }
        else if available, let prior, !energy { raw = prior.distance!.remainingKm(socReading) }
        let share = fadedKm > 0 ? Self.clamp(1 - priorKm / fadedKm, 0, 1) : 0
        let held = lastPaceMs < 0 || nowMonoMs - lastPaceMs > params.holdAfterMs
        let settling = Double(atPaceMs) < params.settleS * 1000 || share < params.settleShare
        let below = energy && level != nil && prior!.lowestSeenPercent != nil && level! < prior!.lowestSeenPercent!
        let stale = lastSocMs < 0 || nowMonoMs - lastSocMs > params.staleMs
            || energy && (lastPowerMs < 0 || nowMonoMs - lastPowerMs > params.staleMs)
        return Snapshot(monoMs: nowMonoMs, available: available, charging: charging, energyModel: energy, rawKm: raw, energyLeftWh: left,
                        rateWhPerKm: r, cruiseKmh: cruiseKmh > 0 ? cruiseKmh : nil, batteryPercent: socReading, liveShare: share,
                        movingKm: movingKm, atPaceMs: atPaceMs, held: held, settling: settling, belowSeen: below, stale: stale)
    }

    private static func fade(_ dt: Double, _ tau: Double) -> Double { tau <= 0 ? 1 : 1 - exp(-dt / tau) }
    private static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { RideJava.max(lo, RideJava.min(hi, x)) }
    private static func clamp(_ x: Double, _ lo: Double?, _ hi: Double?) -> Double { RideJava.max(lo ?? x, RideJava.min(hi ?? x, x)) }
}

/// Port of RangeReadout.java: what riding mode's live range shows, the state and a calm number in the rider's unit.
/// Smoothing, hysteresis on the last digit and limits on how fast it may move live here; no text.
public final class RangeReadout {
    public enum State: String, Sendable { case HIDDEN, NO_HISTORY, SETTLING, LIVE, LOW, ALMOST_EMPTY }
    public static let kmPerMi = 1.609344
    /// An amber approximate number down to 2%, then "Almost empty".
    public static let lowPercent = 5.0, emptyPercent = 2.0

    public struct Params: Sendable {
        public var smoothTauS = 6.0
        public var hysteresisSteps = 1.0
        public var fallStepsPerS = 0.5, fallSharePerS = 0.03, riseStepsPerS = 0.25, riseSharePerS = 0.01
        public var burstS = 3.0
        public init() {}
    }

    public struct Value: Sendable {
        public let state: State
        /// The number to show in the primary unit (mi for "mi" and "dual", km for "km"); nil when none.
        public let primary: Double?
        /// In "dual" mode, the same distance in km at the same precision.
        public let secondaryKm: Double?
        public let primaryIsKm: Bool
        public let decimals: Int
        public let approx, amber, held, stale: Bool
        /// Not ridden at pace long enough yet: riding mode shows a dash.
        public let settling: Bool
        init(_ state: State, _ primary: Double?, _ secondaryKm: Double?, _ primaryIsKm: Bool, _ decimals: Int, _ approx: Bool, _ amber: Bool,
             _ held: Bool, _ stale: Bool, _ settling: Bool = false) {
            self.state = state; self.primary = primary; self.secondaryKm = secondaryKm; self.primaryIsKm = primaryIsKm
            self.decimals = decimals; self.approx = approx; self.amber = amber; self.held = held; self.stale = stale; self.settling = settling
        }
    }

    public let params: Params
    private var smoothKm = Double.nan, shown = Double.nan, step = 0.0, fallBudget = 0.0, riseBudget = 0.0
    private var lastMs: Int64 = -1
    private var lastState: State?
    private var lastKm = false
    private var lastSettling = false
    private var lastUnits: String?, lastTenths = false
    private var frozenKm = Double.nan
    private var lastValue: Value?

    public init(params: Params = Params()) { self.params = params }

    /// Units: "mi", "km" or "dual" (anything else reads as "mi"); tenths: the riding layout's toggle.
    public func update(_ s: LiveRangeEstimator.Snapshot?, units: String, tenths: Bool) -> Value {
        let km = units == "km", dual = units == "dual"
        let unitsKey = km ? "km" : dual ? "dual" : "mi"
        guard let s, s.available else { clear(); return remember(unitsKey, tenths, Value(.HIDDEN, nil, nil, km, 0, false, false, false, false)) }
        let soc = s.batteryPercent!
        if soc < Self.emptyPercent { clear(); return remember(unitsKey, tenths, Value(.ALMOST_EMPTY, nil, nil, km, 0, false, true, s.held, s.stale)) }
        if s.stale, let previous = lastValue, previous.state != .HIDDEN, previous.state != .ALMOST_EMPTY {
            lastMs = s.monoMs
            let settling = previous.settling || s.energyModel && s.settling
            if s.energyModel && s.settling { lastSettling = true }
            if previous.primary != nil && !frozenKm.isNaN && (unitsKey != lastUnits || tenths != lastTenths) {
                let v = previous
                let target = frozenKm / (km ? 1 : Self.kmPerMi)
                let fine = tenths && (v.state == .LIVE || v.state == .LOW) && target < 99.5
                let q = fine ? 0.1 : 1, value = RideJava.max(0, Self.round(target, q))
                shown = value; step = q; lastKm = km
                _ = remember(unitsKey, tenths, Value(v.state, value == 0 ? 0 : value, dual ? Self.round(value * Self.kmPerMi, q) : nil, km, fine ? 1 : 0,
                                                     v.approx, v.amber, v.held, false, settling))
            }
            let v = lastValue!
            return Value(v.state, v.primary, v.secondaryKm, v.primaryIsKm, v.decimals, v.approx, v.amber, v.held, true, settling)
        }
        guard let rawKm = s.rawKm, rawKm.isFinite else {
            clear(); return remember(unitsKey, tenths, Value(.NO_HISTORY, nil, nil, km, 0, false, false, s.held, s.stale))
        }
        let state: State = !s.energyModel ? .NO_HISTORY : soc <= Self.lowPercent ? .LOW : s.settling && lastState != .LIVE ? .SETTLING : .LIVE
        let perUnit = km ? 1 : Self.kmPerMi
        let dt = lastMs < 0 || s.monoMs <= lastMs ? 0 : Double(s.monoMs - lastMs) / 1000.0
        lastMs = s.monoMs
        let raw = RideJava.max(0, rawKm)
        let handOver = s.energyModel && lastSettling && !s.settling
        lastSettling = s.energyModel && s.settling
        smoothKm = smoothKm.isNaN || handOver ? raw : smoothKm + (raw - smoothKm) * (1 - exp(-dt / params.smoothTauS))
        let target = smoothKm / perUnit
        let fine = tenths && (state == .LIVE || state == .LOW) && target < 99.5
        let q = fine ? 0.1 : 1
        if shown.isNaN || handOver || q != step || state != lastState || km != lastKm {
            shown = Self.round(target, q); fallBudget = 0; riseBudget = 0
        } else {
            let fallRate = RideJava.max(params.fallStepsPerS * q, params.fallSharePerS * shown)
            let riseRate = RideJava.max(params.riseStepsPerS * q, params.riseSharePerS * shown)
            fallBudget = RideJava.min(fallBudget + fallRate * dt, RideJava.max(q, fallRate * params.burstS))
            riseBudget = RideJava.min(riseBudget + riseRate * dt, RideJava.max(q, riseRate * params.burstS))
            let gap = target - shown
            if abs(gap) >= params.hysteresisSteps * q {
                let want = Self.round(target, q) - shown
                let budget = want < 0 ? fallBudget : riseBudget
                let move = RideJava.min(abs(want), (budget / q + 1e-9).rounded(.down) * q)
                if move > 0 {
                    shown = Self.round(shown + RideJava.signum(want) * move, q)
                    if want < 0 { fallBudget -= move } else { riseBudget -= move }
                }
            }
        }
        step = q; lastState = state; lastKm = km
        let value = RideJava.max(0, shown)
        frozenKm = value * perUnit
        let secondary: Double? = dual ? Self.round(value * Self.kmPerMi, q) : nil
        let approx = state != .LIVE || s.belowSeen
        return remember(unitsKey, tenths, Value(state, value == 0 ? 0 : value, secondary, km, fine ? 1 : 0, approx, state == .LOW, s.held, s.stale,
                                                s.energyModel && s.settling))
    }

    private func remember(_ units: String, _ tenths: Bool, _ v: Value) -> Value { lastValue = v; lastUnits = units; lastTenths = tenths; return v }
    private func clear() { smoothKm = .nan; shown = .nan; frozenKm = .nan; lastState = nil; lastMs = -1; lastSettling = false }
    /// Rounded to the step; never "-0.0".
    static func round(_ x: Double, _ q: Double) -> Double {
        var r = Double(RideJava.round(x / q)) * q
        r = Double(RideJava.round(r * 10)) / 10.0
        return r == 0 ? 0 : r
    }
}
