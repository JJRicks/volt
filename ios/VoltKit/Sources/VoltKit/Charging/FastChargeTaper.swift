// Port of FastChargeTaper.java (ut5-fast-taper-v8, ut5-fast-cvpoint-v11): UT5 MAX high-speed time to displayed 100%
// from pack voltage and charging current, and one profile's watched decay. Decay points hold ln(amps), so the fit and
// ownTaper's checks pass through log and exp (golden cases compare their minutes within 1e-9 relative).
import Foundation

public final class FastChargeTaper {
    public static let RATED_AH = 15.3, END_AMPS = 0.68, TAU_MINUTES = 14.1
    static let CV_SET = 54.53, CV_DROP = 0.107, CV_VOLTS = 53.3
    static let FALLING = 0.97, MIN_BULK_AMPS = 4.0, MAX_AMPS = 11.6
    static let TAU_LOW = 8.0, TAU_HIGH = 20.0, FIT_START = 3.0, FIT_FULL = 6.0, FIT_WINDOW = 10.0
    static let NEW_LOW_AMPS = 0.005, FLAT_TAU = 60.0
    static let RECENT_MS: Int64 = 2 * 60_000
    static let RECENT_FIT = 3.0, SLOWER = 0.25
    static let STEP_TAU = 4.0, STEP_AMPS = 0.075
    public static let HOLD_MS: Int64 = 3 * 60_000, SPACING_MS: Int64 = 10_000, MAX_SILENCE_MS: Int64 = 30 * 60_000
    static let HEADROOM_VOLTS: [Double] = [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.9,
        2, 2.1, 2.2, 2.3, 2.4, 2.5, 2.6, 2.7, 2.8, 2.9, 3, 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 3.8, 3.9,
        4, 4.1, 4.2, 4.3, 4.4, 4.5, 4.6, 4.7, 4.8, 4.9, 5, 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.7, 5.8]
    static let BULK_AH: [Double] = [0.055, 0.139, 0.238, 0.336, 0.435, 0.534, 0.633, 0.745, 0.844, 0.943, 1.055, 1.168, 1.281, 1.394, 1.506, 1.619, 1.732, 1.844, 1.957, 2.070,
        2.183, 2.310, 2.437, 2.549, 2.662, 2.775, 2.902, 3.028, 3.141, 3.268, 3.395, 3.521, 3.662, 3.803, 3.944, 4.085, 4.226, 4.367, 4.522, 4.677,
        4.832, 5.001, 5.156, 5.311, 5.480, 5.649, 5.818, 6.016, 6.241, 6.466, 6.720, 7.015, 7.324, 7.648, 7.971, 8.239, 8.421, 8.534, 8.590]

    private var profile: String?
    private var first: Int64 = 0, last: Int64 = 0, lastSample: Int64 = 0, heldAt: Int64 = 0
    private var cvCeiling = 0.0, lowest = 0.0, held = Double.nan
    private var heldSessions = 0
    /// {minutes, ln(amps)} of each new low, oldest first.
    private var decay: [(minutes: Double, lnAmps: Double)] = []

    public init() {}

    public func reset() { profile = nil; clearCharge() }

    /// charging is the fresh charging state (nil changes nothing); volts and amps are a fresh pair or nil.
    public func observe(_ profile: String?, _ charging: Bool?, _ volts: Double?, _ amps: Double?, _ nowMs: Int64) {
        guard let profile, !profile.isEmpty, nowMs > 0, let charging else { return }
        if profile != self.profile { reset(); self.profile = profile }
        if !charging || first > 0 && (nowMs < last || nowMs - last > Self.MAX_SILENCE_MS) { clearCharge() }
        if !charging { return }
        if first == 0 { first = nowMs }
        last = nowMs
        guard let volts, let amps, volts.isFinite, amps.isFinite else { return }
        let a = abs(amps)
        if volts < Self.CV_VOLTS || a > Self.MAX_AMPS { return }
        cvCeiling = chMax(cvCeiling, a)
        if a >= cvCeiling * Self.FALLING || a <= Self.END_AMPS || lastSample > 0 && nowMs - lastSample < Self.SPACING_MS { return }
        if lowest > 0 && a > lowest - Self.NEW_LOW_AMPS { return }
        lowest = a
        let minutes = Double(nowMs - first) / 60000
        decay.append((minutes, log(a)))
        lastSample = nowMs
        while decay.count > 2 && decay[0].minutes < minutes - Self.FIT_WINDOW { decay.removeFirst() }
    }

    /// True while this instance is following a charge of that profile.
    public func tracking(_ profile: String?) -> Bool { first > 0 && profile != nil && profile == self.profile }

    /// The current keeps falling at the charger's voltage limit: the taper has started.
    func tapering(_ volts: Double, _ amps: Double) -> Bool {
        cvCeiling > 0 && decay.count >= 2 && volts >= Self.CV_VOLTS && amps < cvCeiling * Self.FALLING
    }

    /// The charge's own taper is established and still decaying at its fitted pace now (see the Java's comment).
    func ownTaper(_ volts: Double, _ amps: Double, _ nowMs: Int64) -> Bool {
        if !tapering(volts, amps) || decay.count < 3 || decay[decay.count - 1].minutes - decay[0].minutes < Self.FIT_FULL
            || !fittedTau().isFinite || nowMs < lastSample || nowMs - lastSample > Self.RECENT_MS { return false }
        let from = decay[decay.count - 1].minutes - Self.RECENT_FIT
        let recent = line(from)
        return recent.points >= 3 && recent.slope < 0 && -1 / recent.slope <= tau() * (1 + Self.SLOWER) && !stepped(from)
    }

    private func stepped(_ from: Double) -> Bool {
        var previous: (minutes: Double, lnAmps: Double)?
        for p in decay where p.minutes >= from {
            if let previous, previous.lnAmps - p.lnAmps > (p.minutes - previous.minutes) / Self.STEP_TAU
                && exp(previous.lnAmps) - exp(p.lnAmps) > Self.STEP_AMPS { return true }
            previous = p
        }
        return false
    }

    /// The reference tau until three minutes of decay are watched, this charge's own by six.
    public func tau() -> Double {
        let fitted = fittedTau()
        if !fitted.isFinite { return Self.TAU_MINUTES }
        let span = decay[decay.count - 1].minutes - decay[0].minutes
        return Self.TAU_MINUTES + (chMax(Self.TAU_LOW, chMin(Self.TAU_HIGH, fitted)) - Self.TAU_MINUTES)
            * chMin(1, (span - Self.FIT_START) / (Self.FIT_FULL - Self.FIT_START))
    }

    /// The decay's least-squares tau before clamping, or NaN without a usable fit.
    func fittedTau() -> Double {
        if decay.count < 3 { return .nan }
        let slope = line(decay[0].minutes).slope, span = decay[decay.count - 1].minutes - decay[0].minutes
        return span < Self.FIT_START || !(slope < 0) || -1 / slope > Self.FLAT_TAU ? .nan : -1 / slope
    }

    private func line(_ from: Double) -> (slope: Double, points: Int) {
        var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
        var n = 0
        for p in decay where p.minutes >= from {
            n += 1; sx += p.minutes; sy += p.lnAmps; sxx += p.minutes * p.minutes; sxy += p.minutes * p.lnAmps
        }
        let dn = Double(n)
        return ((dn * sxy - sx * sy) / (dn * sxx - sx * sx), n)
    }

    /// A personal finish shown now; a dropout within HOLD_MS keeps counting it down.
    func rememberPersonal(_ minutes: Double, _ sessions: Int, _ nowMs: Int64) {
        if !minutes.isFinite || minutes < 0 || nowMs <= 0 { return }
        held = minutes; heldSessions = sessions; heldAt = nowMs
    }

    /// (minutes, sessions) of a held personal countdown, or nil once it has expired.
    func heldPersonal(_ nowMs: Int64) -> (minutes: Double, sessions: Int)? {
        if !held.isFinite || nowMs < heldAt || nowMs - heldAt > Self.HOLD_MS { return nil }
        return (chMax(0, held - Double(nowMs - heldAt) / 60000), heldSessions)
    }

    /// Minutes to displayed 100%, or nil outside the calibrated pack and current range. state may be nil.
    public static func minutes(_ volts: Double, _ amps: Double, _ ratedAh: Double, _ state: FastChargeTaper?) -> Double? {
        if !volts.isFinite || !amps.isFinite || !calibratedPack(ratedAh) || amps <= 0 || amps > MAX_AMPS || volts <= 0 { return nil }
        let tau = state == nil ? TAU_MINUTES : state!.tau()
        let tail = amps <= END_AMPS ? 0 : tau * log(amps / END_AMPS)
        let headroom = CV_SET - CV_DROP * amps - volts
        if headroom <= 0 || state != nil && state!.tapering(volts, amps) { return tail }
        if amps < MIN_BULK_AMPS { return nil }
        guard let ah = bulkAh(headroom) else { return nil }
        return ah / amps * 60 + tail
    }

    static let STEP_SOC = 80.0, STEP_ARRIVAL_AMPS = 8.03, EXTRA_AH = 0.38
    static let PRE_CV_MARGIN = 0.08
    static let FULL_LOW_AMPS = 9.5, FULL_BELOW_SOC = 81.0, STAGE_LOW_AMPS = 7.7, STAGE_HIGH_AMPS = 8.4, STAGE_FROM_SOC = 79.0

    /// Where this charge meets the voltage limit, and the time to it and on to 100% (cvPoint).
    struct CvPoint {
        let soc, amps, ratedAh, cvSoc, bulk, tail, full: Double
        let stage, deep: Bool
        init(_ soc: Double, _ amps: Double, _ ratedAh: Double, _ cvSoc: Double, _ bulk: Double, _ tail: Double, _ stage: Bool, _ deep: Bool) {
            self.soc = soc; self.amps = amps; self.ratedAh = ratedAh; self.cvSoc = cvSoc; self.bulk = bulk; self.tail = tail
            self.full = bulk + tail; self.stage = stage; self.deep = deep
        }

        func minutesTo(_ target: Double) -> Double {
            if target >= 100 { return full }
            var minutes: Double
            if target <= cvSoc {
                let ah = ratedAh * (target - soc) / 100
                if stage || target <= STEP_SOC && soc < STEP_SOC { minutes = chMax(0, ah) / amps * 60 }
                else {
                    let before = chMax(0, ratedAh * (STEP_SOC - soc) / 100)
                    minutes = before / amps * 60 + chMax(0, ah - before) / STEP_ARRIVAL_AMPS * 60
                }
            } else { minutes = bulk + tail * (target - cvSoc) / (100 - cvSoc) }
            return chMax(0, chMin(minutes, full))
        }
    }

    /// The depth-aware bundled default before the voltage limit, or nil where it does not apply.
    static func cvPoint(_ soc: Double, _ volts: Double, _ amps: Double, _ ratedAh: Double) -> CvPoint? {
        if !soc.isFinite || !volts.isFinite || !amps.isFinite || !calibratedPack(ratedAh)
            || soc < 0 || soc >= 100 || volts <= 0 || amps > MAX_AMPS { return nil }
        if volts + CV_DROP * amps >= CV_SET - PRE_CV_MARGIN { return nil }
        let full = soc < FULL_BELOW_SOC && amps >= FULL_LOW_AMPS
        let stage = soc >= STAGE_FROM_SOC && amps >= STAGE_LOW_AMPS && amps <= STAGE_HIGH_AMPS
        if !full && !stage { return nil }
        guard let ah = bulkAh(CV_SET - CV_DROP * amps - volts) else { return nil }
        var cvSoc = soc + 100 * ah / ratedAh
        let bulk: Double, from: Double
        let deep = !stage && cvSoc <= STEP_SOC
        if stage || deep { bulk = ah / amps * 60; from = amps }
        else {
            let before = chMax(0, ratedAh * (STEP_SOC - soc) / 100)
            bulk = before / amps * 60 + chMax(0, ah - before + EXTRA_AH) / STEP_ARRIVAL_AMPS * 60
            from = STEP_ARRIVAL_AMPS
            cvSoc += 100 * EXTRA_AH / ratedAh
        }
        return CvPoint(soc, amps, ratedAh, cvSoc, bulk, TAU_MINUTES * log(from / END_AMPS), stage, deep)
    }

    /// A pack this model covers: rated within 10% of RATED_AH.
    static func calibratedPack(_ ratedAh: Double) -> Bool { ratedAh.isFinite && abs(ratedAh - RATED_AH) <= RATED_AH * 0.1 }

    /// Ah delivered at constant current before CV; nil below the calibrated range.
    static func bulkAh(_ headroom: Double) -> Double? {
        if !headroom.isFinite { return nil }
        if headroom <= 0 { return 0 }
        let n = HEADROOM_VOLTS.count
        if headroom > HEADROOM_VOLTS[n - 1] { return nil }
        var i = 1
        while headroom > HEADROOM_VOLTS[i] { i += 1 }
        let f = (headroom - HEADROOM_VOLTS[i - 1]) / (HEADROOM_VOLTS[i] - HEADROOM_VOLTS[i - 1])
        return BULK_AH[i - 1] + f * (BULK_AH[i] - BULK_AH[i - 1])
    }

    private func clearCharge() {
        first = 0; last = 0; lastSample = 0; heldAt = 0; cvCeiling = 0; lowest = 0; held = .nan; heldSessions = 0; decay.removeAll()
    }
}
