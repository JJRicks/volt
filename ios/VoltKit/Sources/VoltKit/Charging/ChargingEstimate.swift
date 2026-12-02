// Port of ChargingEstimate.java (finish-v13.stitch-v1.temps-v1.ucap-v1.match-v1.iavg-v1.plug-v1): fresh battery-side
// charging measurements, the UT5 MAX's bundled references and models, this scooter's own past charges, the learned
// usable capacity and the slow finish. The Java is the specification; every layer keeps its Java name and order, and
// the comments there explain each rule. Golden cases: ios/Parity/charging-v1.json.
import Foundation

public enum ChargingEstimate {
    /// Bump with the Java (docs/validation/charge-estimate-history.md); every recording sample stores it.
    public static let ESTIMATOR_VERSION = "finish-v13.stitch-v1.temps-v1.ucap-v1.match-v1.iavg-v1.plug-v1"
    public static let MINIMUM_ETA_CURRENT_A = 0.05
    /// Short UI label when measured current is too low for a time estimate (an id code compares).
    public static let LOW_CURRENT = "Low current"

    public typealias Store = ChargeSessionStore

    /// A reading whose freshness its caller already checked. Voltage and current must share one positive frame time.
    public struct Value: Sendable {
        public let number: Double?
        public let fresh: Bool
        public let observedMs: Int64
        public init(_ number: Double?, _ fresh: Bool, _ observedMs: Int64) {
            self.number = number; self.fresh = fresh; self.observedMs = observedMs
        }
    }

    public struct Result: Sendable {
        public let charging: Bool
        public let inputWatts, inputAmps: Double?
        public let remainingMinutesToLimit, remainingMinutesToFull, targetPercent: Double?
        /// Full diagnostic wording for tooltips and accessibility; label is the short UI state.
        public let status: String?
        public let labelMsg: ChargeLabel?
        public let learnedToLimit, learnedToFull: Bool
        public let referenceToLimit, referenceToFull: Bool
        public let referenceCharger: Store.Charger?
        public let learnedSessions: Int
        /// A paired-voltage stock reference takes priority over SOC-only personal bulk timing.
        public let stockVoltageToFull: Bool
        /// Minutes for Charge done by, before its separate safety buffer (see the Java).
        public let planningMinutesToLimit, planningMinutesToFull: Double?
        /// The standard-charger pack-voltage model supplied the bulk-stage estimate.
        public let stockPackModel: Bool
        /// Minutes a percent past charges took over the last LIMIT_RATE_SPAN percent to a limit below 100%, or nil.
        public let limitRate: Double?
        /// A learned time here rests on provisional evidence.
        public let provisional: Bool
        let provisionalNote: String?
        /// The time to 100% itself rests on provisional evidence.
        let provisionalFull: Bool
        let stockVoltageMatch: Ut5MaxStockVoltageReference.Match?

        /// The short UI state in English (Java's label).
        public var label: String? { labelMsg?.english }

        /// Java's widest constructor; every shorter one below fills its defaults the same way.
        init(_ charging: Bool, _ inputWatts: Double?, _ inputAmps: Double?, _ remainingMinutesToLimit: Double?, _ remainingMinutesToFull: Double?,
             _ targetPercent: Double?, _ label: ChargeLabel?, _ status: String?, _ learnedToLimit: Bool, _ learnedToFull: Bool, _ learnedSessions: Int,
             _ referenceToLimit: Bool, _ referenceToFull: Bool, _ referenceCharger: Store.Charger?, _ stockVoltageMatch: Ut5MaxStockVoltageReference.Match?,
             _ planningMinutesToLimit: Double?, _ planningMinutesToFull: Double?, _ stockPackModel: Bool, _ limitRate: Double?, _ provisional: Bool,
             _ provisionalNote: String?, _ provisionalFull: Bool) {
            self.provisional = provisional; self.provisionalNote = provisional ? provisionalNote : nil
            self.provisionalFull = provisional && provisionalFull
            self.limitRate = limitRate
            self.planningMinutesToLimit = planningMinutesToLimit; self.planningMinutesToFull = planningMinutesToFull
            self.stockPackModel = stockPackModel
            self.stockVoltageMatch = stockVoltageMatch
            self.stockVoltageToFull = stockVoltageMatch != nil
            self.labelMsg = label
            self.learnedToLimit = learnedToLimit; self.learnedToFull = learnedToFull; self.learnedSessions = learnedSessions
            self.referenceToLimit = referenceToLimit; self.referenceToFull = referenceToFull
            self.referenceCharger = referenceToLimit || referenceToFull ? referenceCharger : nil
            self.charging = charging
            self.inputWatts = inputWatts; self.inputAmps = inputAmps
            self.remainingMinutesToLimit = remainingMinutesToLimit; self.remainingMinutesToFull = remainingMinutesToFull
            self.targetPercent = targetPercent
            self.status = status
        }

        // Java's shorter constructors, by their argument counts.
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?) -> Result {
            r(c, w, a, lim, full, t, label, s, false, false, 0)
        }
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?,
                      _ lL: Bool, _ lF: Bool, _ n: Int) -> Result {
            r(c, w, a, lim, full, t, label, s, lL, lF, n, false, false)
        }
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?,
                      _ lL: Bool, _ lF: Bool, _ n: Int, _ rL: Bool, _ rF: Bool) -> Result {
            r(c, w, a, lim, full, t, label, s, lL, lF, n, rL, rF, rL || rF ? .stock : nil)
        }
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?,
                      _ lL: Bool, _ lF: Bool, _ n: Int, _ rL: Bool, _ rF: Bool, _ rc: Store.Charger?) -> Result {
            r(c, w, a, lim, full, t, label, s, lL, lF, n, rL, rF, rc, nil)
        }
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?,
                      _ lL: Bool, _ lF: Bool, _ n: Int, _ rL: Bool, _ rF: Bool, _ rc: Store.Charger?, _ m: Ut5MaxStockVoltageReference.Match?) -> Result {
            r(c, w, a, lim, full, t, label, s, lL, lF, n, rL, rF, rc, m, lim, full, false)
        }
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?,
                      _ lL: Bool, _ lF: Bool, _ n: Int, _ rL: Bool, _ rF: Bool, _ rc: Store.Charger?, _ m: Ut5MaxStockVoltageReference.Match?,
                      _ pL: Double?, _ pF: Double?, _ pack: Bool) -> Result {
            r(c, w, a, lim, full, t, label, s, lL, lF, n, rL, rF, rc, m, pL, pF, pack, nil)
        }
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?,
                      _ lL: Bool, _ lF: Bool, _ n: Int, _ rL: Bool, _ rF: Bool, _ rc: Store.Charger?, _ m: Ut5MaxStockVoltageReference.Match?,
                      _ pL: Double?, _ pF: Double?, _ pack: Bool, _ rate: Double?) -> Result {
            r(c, w, a, lim, full, t, label, s, lL, lF, n, rL, rF, rc, m, pL, pF, pack, rate, false, nil)
        }
        static func r(_ c: Bool, _ w: Double?, _ a: Double?, _ lim: Double?, _ full: Double?, _ t: Double?, _ label: ChargeLabel?, _ s: String?,
                      _ lL: Bool, _ lF: Bool, _ n: Int, _ rL: Bool, _ rF: Bool, _ rc: Store.Charger?, _ m: Ut5MaxStockVoltageReference.Match?,
                      _ pL: Double?, _ pF: Double?, _ pack: Bool, _ rate: Double?, _ prov: Bool, _ note: String?) -> Result {
            Result(c, w, a, lim, full, t, label, s, lL, lF, n, rL, rF, rc, m, pL, pF, pack, rate, prov, note, prov)
        }
    }

    /// Preserve exactly the result used at capture time, including unavailable predictions.
    public static func recordingSnapshot(_ result: Result?) -> Store.Estimate {
        guard let result else {
            return Store.Estimate(version: ESTIMATOR_VERSION, remainingMinutesToFull: nil, remainingMinutesToLimit: nil, targetPercent: nil,
                                  fullSource: nil, limitSource: nil, learnedSessions: 0)
        }
        return Store.Estimate(version: ESTIMATOR_VERSION, remainingMinutesToFull: result.remainingMinutesToFull,
                              remainingMinutesToLimit: result.remainingMinutesToLimit, targetPercent: result.targetPercent,
                              fullSource: result.learnedToFull ? .personal : result.referenceToFull ? referenceSource(result) : .currentRate,
                              limitSource: result.learnedToLimit ? .personal : result.referenceToLimit ? referenceSource(result) : .currentRate,
                              learnedSessions: result.learnedSessions)
    }

    private static func referenceSource(_ result: Result) -> Store.Source {
        result.referenceCharger == .highSpeed ? .fastReference : .stockReference
    }

    /// |V x I| and |I| only with a fresh active-charging state and paired electrical values; time at the current rate.
    public static func calculate(_ chargingState: Value?, _ voltageV: Value?, _ currentA: Value?, _ batteryPercent: Value?,
                                 _ ratedAh: Value?, _ chargeLimitPercent: Value?) -> Result {
        let target: Double? = valid(chargeLimitPercent) && chargeLimitPercent!.number! > 0 && chargeLimitPercent!.number! <= 100
            ? chargeLimitPercent!.number! : nil
        if !valid(chargingState) {
            return .r(false, nil, nil, nil, nil, target, ChargeLabel(.waitingData), "Waiting for a fresh charging state.")
        }
        if chargingState!.number! != 1 {
            return .r(false, nil, nil, nil, nil, target, ChargeLabel(.notCharging), "Not charging.")
        }
        if !valid(voltageV) || voltageV!.number! <= 0 || !valid(currentA) || voltageV!.observedMs <= 0
            || voltageV!.observedMs != currentA!.observedMs {
            return .r(true, nil, nil, nil, nil, target, ChargeLabel(.waitingReadings), "Waiting for paired voltage and current readings.")
        }
        let amps = abs(currentA!.number!)
        let watts = voltageV!.number! * amps
        if !watts.isFinite {
            return .r(true, nil, nil, nil, nil, target, ChargeLabel(.outOfRange), "Charging measurements are outside a usable range.")
        }
        if amps < MINIMUM_ETA_CURRENT_A {
            return .r(true, watts, amps, nil, nil, target, ChargeLabel(.lowCurrent), "Charging current is too low for a useful time estimate.")
        }
        if !valid(ratedAh) || ratedAh!.number! <= 0 {
            return .r(true, watts, amps, nil, nil, target, ChargeLabel(.capacityUnknown), "A fresh rated battery capacity is needed for a time estimate.")
        }
        if !valid(batteryPercent) || batteryPercent!.number! < 0 || batteryPercent!.number! > 100 {
            return .r(true, watts, amps, nil, nil, target, ChargeLabel(.waitingBattery), "Waiting for a fresh battery percentage.")
        }
        let rated = ratedAh!.number!, level = batteryPercent!.number!
        let full = minutes(rated, 100 - level, amps)
        let limit = target == nil ? nil : minutes(rated, target! - level, amps)
        if full == nil || (target != nil && limit == nil) {
            return .r(true, watts, amps, nil, nil, target, ChargeLabel(.noEstimate), "Charging time is outside a usable range.")
        }
        var status = "At the current rate; taper and balancing can lengthen charging."
        if target == nil { status += " Charge cutoff unknown; the 100% time assumes charging continues." }
        else if target! < 100 { status += " The 100% time assumes a higher charge limit." }
        return .r(true, watts, amps, limit, full, target, ChargeLabel(.currentRate), status)
    }

    /// The full composition (Java's longest forScooter). Every shorter Java overload passes nil or 0 for what it omits.
    public static func forScooter(_ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                  _ selectedCharger: Store.Charger?, _ personal: Store.Curve?,
                                  _ gate: ChargeReferenceGate? = nil, _ scope: String? = nil, _ frameMs: Int64 = 0, _ nowMs: Int64 = 0,
                                  _ progress: ChargeProgressTracker.Progress? = nil, _ taper: FastChargeTaper? = nil,
                                  _ slowdown: ChargeSlowdown.State? = nil) -> Result? {
        let shown = withoutSlowdown(baseline, soc, ratedAh, productId, selectedCharger, personal, gate, scope, frameMs, nowMs, progress, taper)
        guard let slowdown else { return shown }
        return withSlowdown(shown, baseline, soc, ratedAh, productId, selectedCharger, personal, scope, frameMs, nowMs, slowdown)
    }

    /// The v9 estimate: everything forScooter does without a slowdown state.
    private static func withoutSlowdown(_ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                        _ selectedCharger: Store.Charger?, _ personal: Store.Curve?,
                                        _ gate: ChargeReferenceGate?, _ scope: String?, _ frameMs: Int64, _ nowMs: Int64,
                                        _ progress: ChargeProgressTracker.Progress?, _ taper: FastChargeTaper?) -> Result? {
        guard let selectedCharger else { gate?.reset(); return baseline }
        let fast = selectedCharger == .highSpeed
        let prior = fast
            ? withFastTaper(withFastReference(baseline, soc, ratedAh, productId, gate, scope, frameMs, nowMs), baseline, soc, ratedAh, productId, taper)
            : withStockReference(baseline, soc, ratedAh, productId, selectedCharger, gate, scope, frameMs, nowMs)
        let pack = selectedCharger == .stock ? withStockPackModel(prior, baseline, soc, ratedAh, productId, progress) : nil
        if let pack { return pack }
        let v7 = withHistory(prior, baseline, soc, ratedAh, productId, selectedCharger, personal, gate, taper, nowMs)
        if fast, let taper, let baseline, baseline.charging, let amps = baseline.inputAmps, let watts = baseline.inputWatts,
           amps >= MINIMUM_ETA_CURRENT_A, productId == Ut5MaxFastChargeReference.PRODUCT_ID,
           valid(soc), valid(ratedAh), soc!.number! < 100,
           taper.ownTaper(watts / amps, amps, nowMs) {
            let own = withFastTaper(withoutFullReference(prior!, baseline), baseline, soc, ratedAh, productId, taper)
            if let own, own.referenceToFull { return withPersonalPlanning(withPersonalLimit(own, baseline, soc, selectedCharger, personal), v7!) }
        }
        return withCvPoint(v7, baseline, soc, ratedAh, productId, selectedCharger)
    }

    /// ut5-fast-cvpoint-v11: before the charger's voltage limit, FastChargeTaper.cvPoint ahead of the percentage table.
    private static func withCvPoint(_ r: Result?, _ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                    _ selectedCharger: Store.Charger?) -> Result? {
        guard selectedCharger == .highSpeed, productId == Ut5MaxFastChargeReference.PRODUCT_ID, let r, r.remainingMinutesToFull != nil,
              !r.learnedToFull, let baseline, baseline.charging, let amps = baseline.inputAmps, let watts = baseline.inputWatts,
              amps >= MINIMUM_ETA_CURRENT_A, valid(soc), valid(ratedAh) else { return r }
        guard let cv = FastChargeTaper.cvPoint(soc!.number!, watts / amps, amps, ratedAh!.number!) else { return r }
        let target = r.targetPercent
        var limit = r.remainingMinutesToLimit
        let personalLimit = target != nil && target! < 100 && r.learnedToLimit && limit != nil
        if personalLimit { limit = chMin(limit!, cv.full) }
        else if let target { limit = cv.minutesTo(target) }
        var status = "Experimental UT5 MAX high-speed estimate from pack voltage and charging current: constant current until the charger's voltage limit, "
            + "with the battery's step down at 80% when the limit comes later, then its observed taper. "
        if personalLimit { status += "Time to the limit uses personal history, up to the time to 100%. " }
        status += "Time to displayed 100%; balancing may continue." + cutoffNote(target)
        return .r(r.charging, r.inputWatts, r.inputAmps, limit, cv.full, target, personalLimit ? r.labelMsg : highSpeedReferenceLabel(), status,
                  personalLimit, false, personalLimit ? r.learnedSessions : 0, target != nil && !personalLimit, true, .highSpeed, nil,
                  limit, cv.full, false, personalLimit && same(limit, r.remainingMinutesToLimit) ? r.limitRate : nil)
    }

    /// ut5-fast-thermal-v10 (ChargeSlowdown), for a UT5 MAX fast charge only.
    private static func withSlowdown(_ shown: Result?, _ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                     _ selectedCharger: Store.Charger?, _ personal: Store.Curve?, _ scope: String?, _ frameMs: Int64, _ nowMs: Int64,
                                     _ slowdown: ChargeSlowdown.State) -> Result? {
        guard selectedCharger == .highSpeed, productId == Ut5MaxFastChargeReference.PRODUCT_ID, let shown, let shownFull = shown.remainingMinutesToFull,
              let baseline, baseline.charging, let amps = baseline.inputAmps, let watts = baseline.inputWatts,
              amps >= MINIMUM_ETA_CURRENT_A, valid(soc), valid(ratedAh), FastChargeTaper.calibratedPack(ratedAh!.number!) else { return shown }
        let volts = watts / amps, level = soc!.number!, rated = ratedAh!.number!
        let target = shown.targetPercent
        let toFull = target != nil && target! == 100
        if !slowdown.slowed {
            var r = shown
            if slowdown.coldTail, let planFull = r.planningMinutesToFull {
                let full = planFull + ChargeSlowdown.COLD_TAIL_MINUTES
                r = planned(r, toFull ? full : r.planningMinutesToLimit, full)
            }
            return withVoltagePlanning(r, level, volts, amps, rated)
        }
        let expected = ChargeSlowdown.expectedAmps(level), end = slowedBulkEnd(level, volts, amps, rated)
        let nominalVolts = volts + ChargeSlowdown.PACK_OHMS * (expected - amps)
        let rerun = withoutSlowdown(calculate(Value(1, true, 1), Value(nominalVolts, true, 1), Value(expected, true, 1), soc, ratedAh,
                                              Value(target, true, 1)), soc, ratedAh, productId, selectedCharger, personal, nil, scope, frameMs, nowMs, nil, nil)
        guard let rerun, let rerunFull = rerun.remainingMinutesToFull else { return shown }
        let historyFull = rerun.learnedToFull
        let voltage = historyFull ? nil : depthAwareMinutes(level, nominalVolts, expected, rated)
        let nominalFull = voltage ?? rerunFull
        let nominalLimit: Double? = rerun.remainingMinutesToLimit == nil || voltage == nil ? rerun.remainingMinutesToLimit
            : toFull ? nominalFull : chMin(nominalFull, rerun.remainingMinutesToLimit!)
        let historyLimit = nominalLimit != nil && (toFull ? historyFull : rerun.learnedToLimit)
        let cold = ChargeSlowdown.coldExplains(slowdown.batteryTempC, amps, expected)
        let temperature = cold ? slowdown.batteryTempC : nil
        let planWarm = chMin(ChargeSlowdown.WARM_PLAN, slowdown.warmRate)
        var fullShown = nominalFull + extraBulkMinutes(level, end, amps, expected, temperature, slowdown.warmRate, 0.5, rated)
        var fullPlan = chMax(fullShown, nominalFull + extraBulkMinutes(level, end, amps, expected, temperature, planWarm, 0, rated)
            + (slowdown.coldTail ? ChargeSlowdown.COLD_TAIL_MINUTES : 0))
        var limitShown = shown.remainingMinutesToLimit, limitPlan = shown.planningMinutesToLimit
        if let nominalLimit {
            let limitEnd = chMin(end, target!)
            limitShown = chMin(fullShown, nominalLimit + extraBulkMinutes(level, limitEnd, amps, expected, temperature, slowdown.warmRate, 0.5, rated))
            limitPlan = chMax(limitShown!, chMin(fullPlan,
                nominalLimit + extraBulkMinutes(level, limitEnd, amps, expected, temperature, planWarm, 0, rated)))
        }
        if !cold {
            fullShown = chMax(fullShown, shownFull)
            if limitShown != nil && shown.remainingMinutesToLimit != nil { limitShown = chMax(limitShown!, shown.remainingMinutesToLimit!) }
        }
        fullPlan = chMax(fullPlan, chMax(fullShown, shown.planningMinutesToFull ?? fullShown))
        if limitPlan != nil && limitShown != nil { limitPlan = chMax(limitPlan!, limitShown!) }
        if limitPlan != nil && shown.planningMinutesToLimit != nil { limitPlan = chMax(limitPlan!, shown.planningMinutesToLimit!) }
        let status = (shown.status ?? "") + (cold
            ? " Charging is slowed by a cold battery; the time assumes the current rises in steps as the battery warms."
            : " Charging is slowed; the time assumes the current stays this low to the end of the bulk stage.")
        let learned = historyFull || historyLimit
        return .r(shown.charging, shown.inputWatts, shown.inputAmps, limitShown, fullShown, target, learned ? rerun.labelMsg : highSpeedReferenceLabel(), status,
                  historyLimit, historyFull, learned ? rerun.learnedSessions : 0, limitShown != nil && !historyLimit, !historyFull, .highSpeed,
                  nil, limitPlan, fullPlan, false, nil)
    }

    /// Where the slowed estimate's bulk stage ends.
    private static func slowedBulkEnd(_ soc: Double, _ volts: Double, _ amps: Double, _ ratedAh: Double) -> Double {
        if soc < ChargeSlowdown.STEP_SOC { return ChargeSlowdown.STEP_SOC }
        guard let ah = FastChargeTaper.bulkAh(FastChargeTaper.CV_SET - FastChargeTaper.CV_DROP * amps - volts) else { return ChargeSlowdown.STEP_END_SOC }
        return chMin(100, soc + 100 * ah / ratedAh)
    }

    private static func highSpeedReferenceLabel() -> ChargeLabel { ChargeLabel(.highSpeedReference) }

    static let VOLTAGE_PLAN_SOC = 72.0, VOLTAGE_PLAN_AMPS = 9.0

    /// Charge done by plans the longer of the bundled reference's time to 100% and the voltage model, in the bulk stage.
    private static func withVoltagePlanning(_ r: Result, _ soc: Double, _ volts: Double, _ amps: Double, _ ratedAh: Double) -> Result {
        guard !r.learnedToFull, r.referenceToFull, soc < VOLTAGE_PLAN_SOC, amps >= VOLTAGE_PLAN_AMPS, let planFull = r.planningMinutesToFull else { return r }
        guard let voltage = depthAwareMinutes(soc, volts, amps, ratedAh), voltage > planFull else { return r }
        let toFull = r.targetPercent != nil && r.targetPercent! == 100
        return planned(r, toFull && r.planningMinutesToLimit != nil ? voltage : r.planningMinutesToLimit, voltage)
    }

    private static func depthAwareMinutes(_ soc: Double, _ volts: Double, _ amps: Double, _ ratedAh: Double) -> Double? {
        if let cv = FastChargeTaper.cvPoint(soc, volts, amps, ratedAh) { return cv.full }
        return FastChargeTaper.minutes(volts, amps, ratedAh, nil)
    }

    /// r with Charge done by's minutes replaced; everything shown is kept.
    private static func planned(_ r: Result, _ planningLimit: Double?, _ planningFull: Double?) -> Result {
        .r(r.charging, r.inputWatts, r.inputAmps, r.remainingMinutesToLimit, r.remainingMinutesToFull, r.targetPercent, r.labelMsg, r.status,
           r.learnedToLimit, r.learnedToFull, r.learnedSessions, r.referenceToLimit, r.referenceToFull, r.referenceCharger, r.stockVoltageMatch,
           planningLimit, planningFull, r.stockPackModel, r.limitRate)
    }

    static let MAX_BULK_MINUTES = 600.0

    /// Minutes beyond the expected current's time that charging from soc to endSoc takes at the current predicted for it.
    static func extraBulkMinutes(_ soc: Double, _ endSoc: Double, _ amps: Double, _ expected: Double, _ temperatureC: Double?,
                                 _ warm: Double, _ offset: Double, _ ratedAh: Double) -> Double {
        if !(endSoc > soc) || !(amps > 0) || !(expected > 0) { return 0 }
        let ah = ratedAh * (endSoc - soc) / 100, atExpected = ah / expected * 60
        guard let temperatureC, temperatureC.isFinite, temperatureC < ChargeSlowdown.COLD_FULL_C else {
            return chMin(MAX_BULK_MINUTES, ah / amps * 60) - atExpected
        }
        var temperature = temperatureC + offset, minutes = 0.0, left = ah
        let edges = [ChargeSlowdown.COLD_LOW_C, ChargeSlowdown.COLD_FULL_C], levels = [ChargeSlowdown.COLDEST_AMPS, ChargeSlowdown.COOL_AMPS]
        for i in 0..<edges.count {
            if temperature >= edges[i] { continue }
            let a = chMin(expected, chMax(amps, levels[i])), span = (edges[i] - temperature) / warm, delivered = a * span / 60
            if left <= delivered { return chMin(MAX_BULK_MINUTES, minutes + left / a * 60) - atExpected }
            left -= delivered; minutes += span; temperature = edges[i]
        }
        return chMin(MAX_BULK_MINUTES, minutes + left / expected * 60) - atExpected
    }

    /// The own taper's result with Charge done by's minutes no shorter than v7's personal time for the same reading.
    private static func withPersonalPlanning(_ shown: Result, _ v7: Result) -> Result {
        let limit = atLeast(shown.planningMinutesToLimit, v7.learnedToLimit ? v7.remainingMinutesToLimit : nil)
        let full = atLeast(shown.planningMinutesToFull, v7.learnedToFull ? v7.remainingMinutesToFull : nil)
        if same(limit, shown.planningMinutesToLimit) && same(full, shown.planningMinutesToFull) { return shown }
        return .r(shown.charging, shown.inputWatts, shown.inputAmps, shown.remainingMinutesToLimit, shown.remainingMinutesToFull,
                  shown.targetPercent, shown.labelMsg, shown.status, shown.learnedToLimit, shown.learnedToFull, shown.learnedSessions,
                  shown.referenceToLimit, shown.referenceToFull, shown.referenceCharger, shown.stockVoltageMatch, limit, full, shown.stockPackModel)
    }

    /// Minutes to a charge alert's level, never longer than the time to 100% shown beside it.
    public static func minutesToAlert(_ alert: Result?, _ shown: Result?) -> Double? {
        guard let alert, let alertLimit = alert.remainingMinutesToLimit else { return nil }
        guard let shown, let shownFull = shown.remainingMinutesToFull else { return alertLimit }
        return chMin(alertLimit, shownFull)
    }

    /// Minutes to 100% for the charging tile's reading beside a scooter's own limit (see the Java).
    public static func minutesToFullBesideLimit(_ shown: Result?, _ soc: Double?) -> Double? {
        guard let shown else { return nil }
        let full = shown.remainingMinutesToFull
        guard let carried = carriedToFull(shown, soc) else { return full }
        // Java: carried==null||!(carried>full)?full:carried, with a null full unboxed (never reached: carriedToFull needs it).
        return carried > full! ? carried : full
    }

    /// The status spoken with minutesToFullBesideLimit's reading.
    public static func statusBesideLimit(_ shown: Result?, _ soc: Double?) -> String? {
        guard let shown, let status = shown.status else { return shown?.status }
        let full = shown.remainingMinutesToFull
        guard let carried = carriedToFull(shown, soc), carried > full!, learnedRateToFull(shown, soc) != nil else { return status }
        return status.replacingOccurrences(of: FULL_AT_CURRENT_RATE, with: CARRIED_TO_FULL)
            .replacingOccurrences(of: REFERENCE_FOR_OTHER, with: CARRIED_TO_FULL)
    }

    private static func carriedToFull(_ shown: Result, _ soc: Double?) -> Double? {
        guard shown.remainingMinutesToFull != nil, let limit = shown.remainingMinutesToLimit, let target = shown.targetPercent,
              target > 0 && target < 100 else { return nil }
        return learnedRateToFull(shown, soc) ?? limit
    }

    private static func learnedRateToFull(_ shown: Result, _ soc: Double?) -> Double? {
        guard let rate = shown.limitRate, let limit = shown.remainingMinutesToLimit, let target = shown.targetPercent,
              let soc, soc.isFinite, soc >= 0, soc < target else { return nil }
        let minutes = limit + (100 - target) * rate
        return minutes.isFinite && minutes >= limit ? minutes : nil
    }

    /// The percent below a limit over which past charges' rate to it is taken (limitRate).
    static let LIMIT_RATE_SPAN = 5.0

    private static func limitRate(_ curve: Store.Curve?, _ target: Double?) -> Double? {
        guard let curve, let target, target > LIMIT_RATE_SPAN && target < 100 else { return nil }
        guard let span = curve.estimate(target - LIMIT_RATE_SPAN, target), span.minutes > 0, span.minutes.isFinite else { return nil }
        return span.minutes / LIMIT_RATE_SPAN
    }

    static let FULL_AT_CURRENT_RATE = "Time to 100% uses the current rate. "
    static let CARRIED_TO_FULL = "Time to 100% carries the time to the limit on at the rate past charges took over its last 5%. "
    static let REFERENCE_FOR_OTHER = "Experimental UT5 MAX charger reference covers the other target. "

    /// planned, or personal where both exist and personal is longer; an unavailable plan stays unavailable.
    private static func atLeast(_ planned: Double?, _ personal: Double?) -> Double? {
        guard let planned, let personal else { return planned }
        return chMax(planned, personal)
    }

    /// The v7 evidence choice after the bundled references: past charges, a held personal finish or prior.
    private static func withHistory(_ prior: Result?, _ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                    _ selectedCharger: Store.Charger, _ personal: Store.Curve?, _ gate: ChargeReferenceGate?,
                                    _ taper: FastChargeTaper?, _ nowMs: Int64) -> Result? {
        let fast = selectedCharger == .highSpeed
        guard let personal, personal.charger == selectedCharger else { return fast ? withHeldPersonal(prior, soc, taper, nowMs) : prior }
        let learned = withObservedCurve(baseline, soc, personal, provisionalAllowed(productId, selectedCharger))
        guard let learned, learned.learnedToFull || learned.learnedToLimit else { return fast ? withHeldPersonal(prior, soc, taper, nowMs) : prior }
        let prior = prior!, baseline = baseline!
        let planningWeight = prior.referenceToFull && selectedCharger == .stock && productId == Ut5MaxStockChargeReference.PRODUCT_ID
            && valid(soc) && valid(ratedAh) ? Ut5MaxStockChargeReference.bulkPlanningWeight(soc!.number!, ratedAh!.number!) : 0
        if prior.stockVoltageToFull || planningWeight > 0 {
            let stockFull = Ut5MaxStockChargeReference.estimate(soc!.number!, 100, ratedAh!.number!, baseline.inputAmps!, baseline.inputWatts!, gate != nil)
            var fallback = stockFull ?? prior.remainingMinutesToFull!
            let guardedHistory = learned.learnedToFull && learned.remainingMinutesToFull! < fallback && planningWeight > 0
            var historyContributes = learned.learnedToFull && (!guardedHistory || planningWeight < 1)
            if learned.learnedToFull {
                fallback = guardedHistory
                    ? learned.remainingMinutesToFull! + (fallback - learned.remainingMinutesToFull!) * planningWeight
                    : learned.remainingMinutesToFull!
            }
            let full = prior.stockVoltageMatch == nil ? fallback : prior.stockVoltageMatch!.blend(fallback)
            let personalFull = learned.learnedToFull && !guardedHistory && prior.stockVoltageMatch == nil
            historyContributes = historyContributes && (prior.stockVoltageMatch == nil || prior.stockVoltageMatch!.weight < 1)
            let stockLimit = prior.targetPercent == nil ? nil : Ut5MaxStockChargeReference.estimate(
                soc!.number!, prior.targetPercent!, ratedAh!.number!, baseline.inputAmps!, baseline.inputWatts!, gate != nil)
            let personalLimit = prior.targetPercent != nil && prior.targetPercent! < 100 && learned.learnedToLimit
            var limit = personalLimit ? learned.remainingMinutesToLimit : stockLimit == nil ? baseline.remainingMinutesToLimit : stockLimit
            if prior.targetPercent != nil && prior.targetPercent! == 100 { limit = full }
            else if let l = limit { limit = chMin(l, full) }
            let limitFromPersonal = prior.targetPercent != nil && prior.targetPercent! == 100 ? personalFull : personalLimit
            let referenceLimit = prior.targetPercent != nil && !limitFromPersonal
                && (prior.targetPercent! == 100 || prior.referenceToLimit || !same(limit, baseline.remainingMinutesToLimit))
            var status = personalLimit ? prior.status!.replacingOccurrences(of: "Time to the limit uses the current rate. ", with: "")
                + " Time to the limit uses personal history, bounded by time to full." : prior.status!
            if personalFull { status += " Time to full uses longer personal history." }
            else if historyContributes { status += " Near the reference boundary, full time blends with personal history." }
            if guardedHistory { status += " Uncertain bulk timing limits how much shorter percentage-only history can reduce full time." }
            let sessions = personalFull || personalLimit || historyContributes ? learned.learnedSessions : 0
            return .r(prior.charging, prior.inputWatts, prior.inputAmps, limit, full,
                      prior.targetPercent, personalFull ? learned.labelMsg : prior.labelMsg, status,
                      limitFromPersonal, personalFull, sessions, referenceLimit, !personalFull, .stock, prior.stockVoltageMatch)
        }
        let referenceFull = !learned.learnedToFull && prior.referenceToFull
        let referenceLimit = !learned.learnedToLimit && prior.referenceToLimit
        var status = learned.provisional ? learned.provisionalNote! : learned.learnedSessions == 1 ? "Provisional personal estimate from 1 completed charge. "
            : "Personal estimate from \(learned.learnedSessions) qualified charges. "
        if referenceFull || referenceLimit { status += REFERENCE_FOR_OTHER }
        if !learned.learnedToFull && !referenceFull { status += FULL_AT_CURRENT_RATE }
        if prior.targetPercent != nil && !learned.learnedToLimit && !referenceLimit { status += "Time to the limit uses the current rate. " }
        status += "Time to displayed 100%; balancing may continue."
        status += cutoffNote(prior.targetPercent)
        if learned.provisional { status += PLANS_LONGER }
        let rate = learned.learnedToLimit && !learned.learnedToFull ? limitRate(personal, prior.targetPercent) : nil
        let limit = learned.learnedToLimit ? learned.remainingMinutesToLimit : prior.remainingMinutesToLimit
        let planLimit = learned.learnedToLimit ? atLeast(learned.planningMinutesToLimit, learned.provisional ? prior.planningMinutesToLimit : nil) : limit
        let label = ChargeLabel(.pastCharges, count: learned.learnedSessions)
        if fast, let taper, learned.learnedToFull, !learned.provisionalFull {
            taper.rememberPersonal(learned.remainingMinutesToFull!, learned.learnedSessions, nowMs)
        } else if fast && !learned.learnedToFull {
            return withHeldPersonal(.r(prior.charging, prior.inputWatts, prior.inputAmps, limit, prior.remainingMinutesToFull,
                                       prior.targetPercent, label, status, learned.learnedToLimit, false, learned.learnedSessions,
                                       referenceLimit, referenceFull, prior.referenceCharger, nil, planLimit, prior.remainingMinutesToFull, false, rate,
                                       learned.provisional, learned.provisionalNote), soc, taper, nowMs)
        }
        let full = learned.learnedToFull ? learned.remainingMinutesToFull : prior.remainingMinutesToFull
        let planFull = learned.learnedToFull ? atLeast(learned.planningMinutesToFull, learned.provisionalFull ? prior.planningMinutesToFull : nil) : full
        return .r(prior.charging, prior.inputWatts, prior.inputAmps, limit, full,
                  prior.targetPercent, label, status, learned.learnedToLimit, learned.learnedToFull, learned.learnedSessions,
                  referenceLimit, referenceFull, prior.referenceCharger, nil, planLimit, planFull, false, rate, learned.provisional, learned.provisionalNote)
    }

    private static func withFastReference(_ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                          _ gate: ChargeReferenceGate?, _ scope: String?, _ frameMs: Int64, _ nowMs: Int64) -> Result? {
        guard let baseline, baseline.charging, let watts = baseline.inputWatts, let amps = baseline.inputAmps,
              baseline.remainingMinutesToFull != nil, productId == Ut5MaxFastChargeReference.PRODUCT_ID,
              valid(soc), valid(ratedAh) else { gate?.reset(); return baseline }
        let level = soc!.number!, rated = ratedAh!.number!
        let context: String? = scope == nil || scope!.isEmpty ? nil : "\(scope!):\(productId):HIGH_SPEED"
        if let gate, !gate.accepts(context, .highSpeed, level, watts, frameMs, nowMs) { return baseline }
        let full = Ut5MaxFastChargeReference.estimate(level, 100, rated, amps, watts, gate != nil)
        let limit = baseline.targetPercent == nil ? nil : Ut5MaxFastChargeReference.estimate(level, baseline.targetPercent!, rated, amps, watts, gate != nil)
        if full == nil && limit == nil { return baseline }
        var status = "Experimental UT5 MAX high-speed reference from one observed charge. "
        if level < 72 { status += "Bulk time uses rated Ah and live current, followed by the observed taper. " }
        if full == nil { status += "Time to 100% uses the current rate. " }
        if limit == nil && baseline.targetPercent != nil { status += "Time to the limit uses the current rate. " }
        status += "Time to displayed 100%; balancing may continue." + cutoffNote(baseline.targetPercent)
        return .r(baseline.charging, baseline.inputWatts, baseline.inputAmps,
                  limit ?? baseline.remainingMinutesToLimit, full ?? baseline.remainingMinutesToFull,
                  baseline.targetPercent, highSpeedReferenceLabel(), status, false, false, 0, limit != nil, full != nil, .highSpeed)
    }

    /// High-speed time from pack voltage and current where the SOC-indexed reference declined.
    private static func withFastTaper(_ prior: Result?, _ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                      _ taper: FastChargeTaper?) -> Result? {
        guard let prior, !prior.referenceToFull, let baseline, baseline.charging, let amps = baseline.inputAmps, let watts = baseline.inputWatts,
              baseline.remainingMinutesToFull != nil, amps >= MINIMUM_ETA_CURRENT_A, productId == Ut5MaxFastChargeReference.PRODUCT_ID,
              valid(soc), soc!.number! < 100, valid(ratedAh) else { return prior }
        let volts = watts / amps
        guard let full = FastChargeTaper.minutes(volts, amps, ratedAh!.number!, taper) else { return prior }
        let target = prior.targetPercent
        var limit = prior.remainingMinutesToLimit
        var referenceLimit = prior.referenceToLimit
        if target != nil && target! == 100 { limit = full; referenceLimit = true }
        else if let l = limit { limit = chMin(l, full) }
        var status = "Experimental UT5 MAX high-speed estimate from pack voltage and charging current: constant current until the charger's voltage limit, then its observed taper. "
        if target != nil && target! < 100 && !prior.referenceToLimit { status += "Time to the limit uses the current rate, up to the time to 100%. " }
        status += "Time to displayed 100%; balancing may continue." + cutoffNote(target)
        return .r(prior.charging, prior.inputWatts, prior.inputAmps, limit, full, target, highSpeedReferenceLabel(), status,
                  false, false, 0, referenceLimit, true, .highSpeed)
    }

    /// prior with its time to 100% returned to the live current rate.
    private static func withoutFullReference(_ prior: Result, _ baseline: Result) -> Result {
        .r(prior.charging, prior.inputWatts, prior.inputAmps, prior.remainingMinutesToLimit, baseline.remainingMinutesToFull,
           prior.targetPercent, prior.labelMsg, prior.status, false, false, 0, prior.referenceToLimit, false, prior.referenceCharger)
    }

    /// own (the charge's own taper to 100%) with past charges' time to a lower cutoff.
    private static func withPersonalLimit(_ own: Result, _ baseline: Result, _ soc: Value?, _ selectedCharger: Store.Charger,
                                          _ personal: Store.Curve?) -> Result {
        guard let target = own.targetPercent, target < 100, let personal, personal.charger == selectedCharger else { return own }
        guard let learned = withObservedCurve(baseline, soc, personal, provisionalAllowed(Ut5MaxFastChargeReference.PRODUCT_ID, selectedCharger)),
              learned.learnedToLimit, let learnedLimit = learned.remainingMinutesToLimit else { return own }
        let sessions = learned.learnedSessions
        let status = "Time to the limit uses personal history from \(sessions) completed high-speed charge" + (sessions == 1 ? "" : "s")
            + ", up to the time to 100%. Time to 100% uses pack voltage, charging current and this charge's own taper. "
            + "Time to displayed 100%; balancing may continue." + cutoffNote(own.targetPercent)
        return .r(own.charging, own.inputWatts, own.inputAmps, chMin(learnedLimit, own.remainingMinutesToFull!),
                  own.remainingMinutesToFull, own.targetPercent, learned.labelMsg, status,
                  true, false, sessions, false, true, .highSpeed)
    }

    /// A personal finish shown moments ago keeps counting down rather than jumping to a fallback.
    private static func withHeldPersonal(_ prior: Result?, _ soc: Value?, _ taper: FastChargeTaper?, _ nowMs: Int64) -> Result? {
        guard let taper, let prior, !prior.learnedToFull, prior.charging, prior.remainingMinutesToFull != nil,
              let amps = prior.inputAmps, amps >= MINIMUM_ETA_CURRENT_A, valid(soc), soc!.number! < 100,
              let held = taper.heldPersonal(nowMs) else { return prior }
        let sessions = held.sessions
        let toFull = prior.targetPercent != nil && prior.targetPercent! == 100
        let limit: Double? = toFull ? held.minutes : prior.remainingMinutesToLimit
        let personalLimit = toFull || prior.learnedToLimit
        let status = "Holding the personal finish estimate from \(sessions) completed high-speed charge" + (sessions == 1 ? "" : "s")
            + " while live power moves between saved charges. Time to displayed 100%; balancing may continue." + cutoffNote(prior.targetPercent)
        return .r(prior.charging, prior.inputWatts, prior.inputAmps, limit, held.minutes, prior.targetPercent,
                  ChargeLabel(.pastCharges, count: sessions), status, personalLimit, true, sessions,
                  !personalLimit && prior.referenceToLimit, false, prior.referenceCharger)
    }

    private static func withStockReference(_ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                           _ selectedCharger: Store.Charger, _ gate: ChargeReferenceGate?, _ scope: String?,
                                           _ frameMs: Int64, _ nowMs: Int64) -> Result? {
        guard let baseline, baseline.charging, let watts = baseline.inputWatts, let amps = baseline.inputAmps,
              baseline.remainingMinutesToFull != nil, productId == Ut5MaxStockChargeReference.PRODUCT_ID,
              valid(soc), valid(ratedAh) else { gate?.reset(); return baseline }
        let level = soc!.number!, rated = ratedAh!.number!
        let context: String? = scope == nil || scope!.isEmpty ? nil : "\(scope!):\(productId):\(selectedCharger.rawValue)"
        if let gate, !gate.accepts(context, level, watts, frameMs, nowMs) { return baseline }
        var full = Ut5MaxStockChargeReference.estimate(level, 100, rated, amps, watts, gate != nil)
        var limit = baseline.targetPercent == nil ? nil : Ut5MaxStockChargeReference.estimate(level, baseline.targetPercent!, rated, amps, watts, gate != nil)
        if full == nil && limit == nil { return baseline }
        let voltageMatch = full == nil ? nil : Ut5MaxStockVoltageReference.match(level, rated, amps, watts)
        if let voltageMatch {
            full = voltageMatch.blend(full!)
            if baseline.targetPercent != nil && baseline.targetPercent! == 100 { limit = full }
        }
        var status = "Experimental UT5 MAX stock-charger estimate based on observed charges; live power is compatible. "
        if voltageMatch != nil { status += "Bulk progress matches pack voltage and charging current. " }
        else if level < 89 { status += "Bulk time uses rated Ah and current charging rate. " }
        if Ut5MaxStockChargeReference.bulkPlanningWeight(level, rated) > 0 { status += "Uncertain full-charge timing includes up to ten extra minutes. " }
        if limit == nil && baseline.targetPercent != nil { status += "Time to the limit uses the current rate. " }
        status += "This does not identify the charger. Time to displayed 100%; balancing may continue."
        status += cutoffNote(baseline.targetPercent)
        var finalLimit = limit ?? baseline.remainingMinutesToLimit
        if baseline.targetPercent != nil && baseline.targetPercent! == 100 && full != nil { finalLimit = full }
        else if let f = full, let l = finalLimit, voltageMatch != nil || Ut5MaxStockChargeReference.bulkPlanningWeight(level, rated) > 0 {
            finalLimit = chMin(l, f)
        }
        let referenceLimit = limit != nil || !same(finalLimit, baseline.remainingMinutesToLimit)
        return .r(baseline.charging, baseline.inputWatts, baseline.inputAmps,
                  finalLimit, full ?? baseline.remainingMinutesToFull,
                  baseline.targetPercent, ChargeLabel(.stockReference), status, false, false, 0, referenceLimit, full != nil, .stock, voltageMatch)
    }

    /// Nil unless the admitted standard-charger reference covers this bulk-stage reading.
    private static func withStockPackModel(_ prior: Result?, _ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                           _ progress: ChargeProgressTracker.Progress?) -> Result? {
        // Java's prior==baseline is identity: a reference that declined returns baseline itself, which never has
        // referenceToFull (calculate never sets it), so the reference checks below already cover it.
        guard let prior, let baseline, prior.referenceToFull, prior.referenceCharger == .stock,
              productId == Ut5MaxStockPackModel.PRODUCT_ID, valid(soc), valid(ratedAh),
              soc!.number! < Ut5MaxStockPackModel.LAST_SOC, let amps = baseline.inputAmps, let watts = baseline.inputWatts,
              amps > 0 else { return nil }
        let volts = watts / amps
        let age = progress?.ageMinutes ?? 0, start = progress?.startSoc ?? .nan
        let level = soc!.number!, rated = ratedAh!.number!
        guard let full = Ut5MaxStockPackModel.estimate(level, 100, volts, amps, age, start, rated) else { return nil }
        let target = baseline.targetPercent
        var limit: Double?
        if let target {
            guard let cutoff = Ut5MaxStockPackModel.estimate(level, target, volts, amps, age, start, rated) else { return nil }
            limit = chMin(cutoff.display, full.display)
        }
        var status = "Experimental UT5 MAX stock-charger estimate from pack voltage, charging current and observed finishes. "
        if progress == nil || !progress!.startObserved && !progress!.ageInferred {
            status += "Charging start not seen, so it assumes charging just began until the current trend is known. "
        }
        status += "Charge done by adds its safety buffer to this estimate. This does not identify the charger. "
            + "Time to displayed 100%; balancing may continue." + cutoffNote(target)
        return .r(baseline.charging, baseline.inputWatts, baseline.inputAmps, limit, full.display, target,
                  ChargeLabel(.stockReference), status, false, false, 0, target != nil, true, .stock, nil,
                  limit, full.display, true)
    }

    /// Java's Double.equals on two boxed values: both nil, or the same bits (NaN equals NaN, 0.0 differs from -0.0).
    static func same(_ a: Double?, _ b: Double?) -> Bool {
        guard let a else { return b == nil }
        guard let b else { return false }
        if a.isNaN && b.isNaN { return true }
        return a.bitPattern == b.bitPattern
    }

    /// A status for a model with no charge limit at all: the unknown-cutoff sentence goes; the estimate stays.
    public static func knownFullCutoff(_ status: String?) -> String? {
        guard let status else { return nil }
        let regex = try! NSRegularExpression(pattern: " ?(?:Charge c|C)utoff unknown; (?:the )?100% (?:time )?assumes charging continues\\.")
        let replaced = regex.stringByReplacingMatches(in: status, range: NSRange(status.startIndex..., in: status), withTemplate: "")
        return javaTrim(replaced)
    }

    /// Java's String.trim: drop every character at or below U+0020 from both ends.
    static func javaTrim(_ s: String) -> String {
        let scalars = Array(s.unicodeScalars)
        var start = 0, end = scalars.count
        while start < end && scalars[start].value <= 0x20 { start += 1 }
        while end > start && scalars[end - 1].value <= 0x20 { end -= 1 }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars[start..<end])
        return String(out)
    }

    private static func cutoffNote(_ target: Double?) -> String {
        guard let target else { return " Cutoff unknown; 100% assumes charging continues." }
        return target < 100 ? " The 100% time assumes a higher charge limit." : ""
    }

    private static func usableTail(_ ratedPlan: Bool) -> String {
        let tail = " Ah per 100%); Charge done by plans with the rated capacity."
        return ratedPlan ? tail : String(tail[..<tail.firstIndex(of: ";")!]) + "."
    }

    /// usable-capacity-v1, a display-only last pass: rated-capacity current-rate times below BULK_LIMIT at the usable capacity.
    public static func withUsableCapacity(_ shown: Result?, _ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ learned: UsableCapacity.Learned?) -> Result? {
        guard let shown, let baseline, baseline.charging, let baseFull = baseline.remainingMinutesToFull, let amps = baseline.inputAmps,
              amps >= MINIMUM_ETA_CURRENT_A, valid(soc), valid(ratedAh), ratedAh!.number! > 0, soc!.number! < UsableCapacity.BULK_LIMIT else { return shown }
        let level = soc!.number!, rated = ratedAh!.number!
        guard let usable = UsableCapacity.usable(learned, rated) else { return shown }
        let fullRate = shown.remainingMinutesToFull != nil && same(shown.remainingMinutesToFull, baseFull)
        let limitRate = shown.remainingMinutesToLimit != nil && same(shown.remainingMinutesToLimit, baseline.remainingMinutesToLimit)
            && shown.targetPercent != nil && same(shown.targetPercent, baseline.targetPercent)
        let full = fullRate ? UsableCapacity.minutes(level, 100, amps, usable, rated) : shown.remainingMinutesToFull
        let limit = limitRate ? UsableCapacity.minutes(level, baseline.targetPercent!, amps, usable, rated) : shown.remainingMinutesToLimit
        if full == nil || limit == nil && shown.remainingMinutesToLimit != nil || !fullRate && !limitRate { return shown }
        let ratedPlan = same(shown.planningMinutesToFull, baseFull)
            && (shown.planningMinutesToLimit == nil || same(shown.planningMinutesToLimit, baseline.remainingMinutesToLimit))
        let learned = learned!
        let status = (shown.status ?? "") + " Below \(chRound(UsableCapacity.BULK_LIMIT))% the current rate uses the charge this battery's gauge took per percent in "
            + "\(learned.recordings) past charge" + (learned.recordings == 1 ? ", provisionally" : "s") + " ("
            + chJavaDouble(Double(chRound(usable * 10)) / 10.0) + usableTail(ratedPlan)
        return Result(shown.charging, shown.inputWatts, shown.inputAmps, limit, full, shown.targetPercent, shown.labelMsg, status,
                      shown.learnedToLimit, shown.learnedToFull, shown.learnedSessions, shown.referenceToLimit, shown.referenceToFull, shown.referenceCharger,
                      shown.stockVoltageMatch, shown.planningMinutesToLimit, shown.planningMinutesToFull, shown.stockPackModel, shown.limitRate,
                      shown.provisional, shown.provisionalNote, shown.provisionalFull)
    }

    /// finish-v13 (FinishAllowance), the last pass, on every model but the UT5 MAX (see the Java).
    public static func withFinishAllowance(_ shown: Result?, _ baseline: Result?, _ soc: Value?, _ ratedAh: Value?, _ productId: Int,
                                           _ charger: Store.Charger?, _ progress: ChargeProgressTracker.Progress?) -> Result? {
        guard let shown, let shownFull = shown.remainingMinutesToFull, !shown.referenceToFull, !shown.stockPackModel,
              !(shown.learnedToFull && !shown.provisionalFull),
              let baseline, baseline.charging, let amps = baseline.inputAmps, amps >= MINIMUM_ETA_CURRENT_A,
              let baseFull = baseline.remainingMinutesToFull, valid(soc), soc!.number! >= 0, soc!.number! < 100,
              valid(ratedAh), ratedAh!.number! > 0 else { return shown }
        let level = soc!.number!, rated = ratedAh!.number!
        let peak = progress?.peakAmps ?? .nan
        guard let shape = FinishAllowance.shape(productId, charger, rated, peak.isFinite && peak > amps ? peak : amps) else { return shown }
        let ownStart = progress != nil && (progress!.startObserved || progress!.startSoc.isFinite && progress!.startSoc < shape.from)
        let full = FinishAllowance.fullAmps(shape, amps, peak, ownStart)
        let sinceFull = progress != nil && peak.isFinite && full == peak ? progress!.lowMinutes : Double.nan
        let finish = FinishAllowance.minutes(shape, level, amps, full, progress?.levelMinutes ?? .nan, sinceFull)
        let above = minutes(rated, 100 - chMax(level, shape.from), amps)
        guard let finish, let above else { return shown }
        let target = shown.targetPercent
        if shown.learnedToFull {
            let without = chMax(0, baseFull - above) + finish
            let planFull = shown.planningMinutesToFull == nil ? nil : chMax(shown.planningMinutesToFull!, without)
            let planLimit = target != nil && target! == 100 && shown.planningMinutesToLimit != nil
                ? chMax(shown.planningMinutesToLimit!, without) : shown.planningMinutesToLimit
            if same(planFull, shown.planningMinutesToFull) && same(planLimit, shown.planningMinutesToLimit) { return shown }
            return Result(shown.charging, shown.inputWatts, shown.inputAmps, shown.remainingMinutesToLimit, shown.remainingMinutesToFull, target,
                          shown.labelMsg, shown.status, shown.learnedToLimit, true, shown.learnedSessions, shown.referenceToLimit, false, shown.referenceCharger,
                          shown.stockVoltageMatch, planLimit, planFull, false, shown.limitRate, shown.provisional, shown.provisionalNote, shown.provisionalFull)
        }
        let newFull = chMax(0, shownFull - above) + finish
        let planFull = shown.planningMinutesToFull == nil ? nil : chMax(0, shown.planningMinutesToFull! - above) + finish
        var limit = shown.remainingMinutesToLimit, planLimit = shown.planningMinutesToLimit
        if target != nil && target! == 100 { limit = newFull; planLimit = planFull }
        else if !shown.learnedToLimit && !shown.referenceToLimit {
            if let l = limit { limit = chMin(l, newFull) }
            if let pl = planLimit, let pf = planFull { planLimit = chMin(pl, pf) }
        }
        let status = (shown.status ?? "") + (shape.seed
            ? " Above \(chRound(shape.from))% the time to 100% allows for this model's slow finish on its standard charger, from a full charge recorded on one."
            : " Above \(chRound(shape.from))% the time to 100% allows for a slow finish, which no charge of this scooter has shown yet.")
        return Result(shown.charging, shown.inputWatts, shown.inputAmps, limit, newFull, target, shown.labelMsg, status,
                      shown.learnedToLimit, false, shown.learnedSessions, shown.referenceToLimit, false, shown.referenceCharger,
                      shown.stockVoltageMatch, planLimit, planFull, false, shown.limitRate, shown.provisional, shown.provisionalNote, false)
    }

    /// Learned curves may replace a usable current-rate estimate, never bypass its fresh paired-data gate.
    public static func withObservedCurve(_ baseline: Result?, _ soc: Value?, _ curve: Store.Curve?) -> Result? {
        withObservedCurve(baseline, soc, curve, false)
    }

    /// provisional: also use provisional evidence (stitched-estimate-v1) where today's evidence gives none.
    static func withObservedCurve(_ baseline: Result?, _ soc: Value?, _ curve: Store.Curve?, _ provisional: Bool) -> Result? {
        guard let baseline, baseline.charging, let watts = baseline.inputWatts, let baseFull = baseline.remainingMinutesToFull,
              valid(soc), soc!.number!.isFinite, soc!.number! >= 0, soc!.number! <= 100, let curve else { return baseline }
        let level = soc!.number!
        let volts: Double? = baseline.inputAmps == nil || baseline.inputAmps! <= 0 ? nil : watts / baseline.inputAmps!
        let finishing = curve.estimateFinishing(level, watts, volts)
        let power = curve.powerMatch(level, watts, provisional)
        let charger = curve.charger == .stock ? "stock" : "high-speed"
        if let finishing {
            var limit: Store.Duration? = baseline.targetPercent == nil ? nil : baseline.targetPercent! == 100
                ? finishing : power == .match ? curve.estimate(level, baseline.targetPercent!) : nil
            if provisional && limit == nil && baseline.targetPercent != nil && power == .match {
                limit = provisionalDuration(curve, level, baseline.targetPercent!)
            }
            let provisionalLimit = limit != nil && limit!.provisional
            var status = (finishing.sessions == 1 ? "Provisional finish estimate from 1 completed " : "Approximate finish estimate from \(finishing.sessions) completed ")
                + charger + " charge" + (finishing.sessions == 1 ? "" : "s")
                + "; matched battery level and charging power. Time to displayed 100%; balancing may continue."
            if baseline.targetPercent == nil { status += " Cutoff unknown; 100% assumes charging continues." }
            else if baseline.targetPercent! < 100 { status += " The 100% time assumes a higher charge limit." }
            if limit == nil && baseline.targetPercent != nil { status += " Time to the limit uses the current-rate estimate." }
            let note = provisionalLimit ? provisionalNote(limit!, charger, false) : nil
            if provisionalLimit { status += " " + javaTrim(note!) + PLANS_LONGER }
            let limitMinutes: Double? = limit == nil ? baseline.remainingMinutesToLimit
                : provisionalLimit ? chMin(limit!.minutes, finishing.minutes) : limit!.minutes
            return .r(baseline.charging, baseline.inputWatts, baseline.inputAmps,
                      limitMinutes, finishing.minutes, baseline.targetPercent,
                      ChargeLabel(.pastCharges, count: finishing.sessions), status, limit != nil, true, finishing.sessions,
                      false, false, nil, nil, provisionalLimit ? atLeast(limitMinutes, baseline.remainingMinutesToLimit) : limitMinutes, finishing.minutes, false, nil)
                .withProvisional(provisionalLimit, note, false)
        }
        if power != .match {
            let reason = power == .different
                ? "Live power differs from the selected charger's saved charges at this battery level. "
                : "Saved charges lack consistent power at this battery level. "
            return .r(baseline.charging, baseline.inputWatts, baseline.inputAmps,
                      baseline.remainingMinutesToLimit, baseline.remainingMinutesToFull, baseline.targetPercent,
                      ChargeLabel(.chargerMismatch), reason + (baseline.status ?? "null"))
        }
        let unresolvedFinish = curve.hasFinishingCoverage(level)
        var full = unresolvedFinish ? nil : curve.estimate(level, 100)
        if provisional && full == nil && !unresolvedFinish { full = provisionalDuration(curve, level, 100) }
        var limit: Store.Duration? = baseline.targetPercent == nil || unresolvedFinish && baseline.targetPercent! == 100
            ? nil : curve.estimate(level, baseline.targetPercent!)
        if provisional && limit == nil && baseline.targetPercent != nil && !unresolvedFinish {
            limit = baseline.targetPercent! == 100 ? full : provisionalDuration(curve, level, baseline.targetPercent!)
        }
        if full == nil && limit == nil {
            return .r(baseline.charging, baseline.inputWatts, baseline.inputAmps,
                      baseline.remainingMinutesToLimit, baseline.remainingMinutesToFull, baseline.targetPercent,
                      ChargeLabel(.rateBased), "Current-rate estimate; not enough matching charge curves cover the remaining range. Taper can lengthen charging. "
                        + (baseline.targetPercent == nil ? "Cutoff unknown; 100% assumes charging continues." : baseline.targetPercent! < 100 ? "100% assumes a higher cutoff." : ""))
        }
        let provisionalFull = full != nil && full!.provisional, provisionalLimit = limit != nil && limit!.provisional
        let sessions = full == nil ? limit!.sessions : limit == nil ? full!.sessions
            : provisionalFull || provisionalLimit ? max(full!.sessions, limit!.sessions) : min(full!.sessions, limit!.sessions)
        let note = provisionalFull ? provisionalNote(full!, charger, true) : provisionalLimit ? provisionalNote(limit!, charger, false) : nil
        var status = note != nil ? note! + "Live power is compatible at this battery level."
            : "Observed average from \(sessions) " + charger + " charges; live power is compatible at this battery level."
        if full == nil { status += " Full-charge taper is not covered; 100% uses the current-rate estimate." }
        if limit == nil && baseline.targetPercent != nil { status += " Time to the limit uses the current-rate estimate." }
        if baseline.targetPercent == nil { status += " Cutoff unknown; 100% assumes charging continues." }
        else if baseline.targetPercent! < 100 { status += " The 100% time assumes a higher charge limit." }
        if note != nil { status += PLANS_LONGER }
        let fullMinutes = full == nil ? baseFull : full!.minutes
        let limitMinutes: Double? = limit == nil ? baseline.remainingMinutesToLimit
            : provisionalLimit && full != nil ? chMin(limit!.minutes, fullMinutes) : limit!.minutes
        return Result(baseline.charging, baseline.inputWatts, baseline.inputAmps,
                      limitMinutes, fullMinutes, baseline.targetPercent, ChargeLabel(.pastCharges, count: sessions), status, limit != nil, full != nil, sessions,
                      false, false, nil, nil,
                      provisionalLimit ? atLeast(limitMinutes, baseline.remainingMinutesToLimit) : limitMinutes,
                      provisionalFull ? atLeast(fullMinutes, baseFull) : fullMinutes, false, nil,
                      provisionalFull || provisionalLimit, note, provisionalFull)
    }

    static let PLANS_LONGER = " Charge done by plans with the longer of this and the estimate without past charges."

    /// A finish recording joined to per-percent times first, then per-percent stretches with single-charge percents.
    private static func provisionalDuration(_ curve: Store.Curve, _ soc: Double, _ target: Double) -> Store.Duration? {
        curve.estimateJoined(soc, target, true) ?? curve.estimateProvisional(soc, target)
    }

    /// What a provisional estimate joined, as its status's first sentence.
    private static func provisionalNote(_ used: Store.Duration, _ charger: String, _ full: Bool) -> String {
        var note = (full ? "Provisional estimate from " : "Provisional time to the limit from ") + "\(used.sessions) past " + charger + " charge"
            + (used.sessions == 1 ? "" : "s") + ": "
        if used.joinedAt.isFinite {
            note += "per-percent times up to \(chRound(used.joinedAt))%, then a completed charge's own time from there"
                + (used.single && used.sessions > 1 ? "; some percents rest on one charge" : "")
        } else {
            note += used.sessions == 1 ? "its per-percent times"
                : "per-percent times joined across charges" + (used.single ? ", some percents resting on one charge" : "")
        }
        return note + ". "
    }

    /// Whether provisional evidence is used for this model and charger: everywhere but the UT5 MAX's bundled references.
    static func provisionalAllowed(_ productId: Int, _ charger: Store.Charger) -> Bool {
        !(charger == .stock && productId == Ut5MaxStockChargeReference.PRODUCT_ID
            || charger == .highSpeed && productId == Ut5MaxFastChargeReference.PRODUCT_ID)
    }

    static func valid(_ value: Value?) -> Bool {
        guard let value, value.fresh, let number = value.number else { return false }
        return number.isFinite
    }

    static func minutes(_ ratedAh: Double, _ missingPercent: Double, _ amps: Double) -> Double? {
        let result = ratedAh * (chMax(0, missingPercent) / 100) / amps * 60
        return result.isFinite && result >= 0 ? result : nil
    }

    /// The shown form of an estimate while ChargeEstimateHold holds it at plug-in: no times, "Estimating time left".
    public static func estimating(_ shown: Result?) -> Result? {
        guard let shown, shown.charging, shown.remainingMinutesToFull != nil || shown.remainingMinutesToLimit != nil else { return shown }
        return Result(true, shown.inputWatts, shown.inputAmps, nil, nil, shown.targetPercent, ChargeLabel(.estimating), "",
                      false, false, 0, false, false, nil, nil, nil, nil, shown.stockPackModel, nil, false, nil, false)
    }

    /// The narrow-label ladder for the charging time tile's state, full first, or nil where it has no shorter rung.
    public static func stateRungs(_ shown: Result?) -> [String]? {
        guard let label = shown?.labelMsg, label.key == .estimating else { return nil }
        return [label.english, ChargeLabel(.estimatingShort).english]
    }
}

extension ChargingEstimate.Result {
    /// Java's 22-argument constructor's last three, applied to a 19-argument result.
    func withProvisional(_ provisional: Bool, _ note: String?, _ full: Bool) -> ChargingEstimate.Result {
        ChargingEstimate.Result(charging, inputWatts, inputAmps, remainingMinutesToLimit, remainingMinutesToFull, targetPercent, labelMsg, status,
                                learnedToLimit, learnedToFull, learnedSessions, referenceToLimit, referenceToFull, referenceCharger, stockVoltageMatch,
                                planningMinutesToLimit, planningMinutesToFull, stockPackModel, limitRate, provisional, note, full)
    }
}
