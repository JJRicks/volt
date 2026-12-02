// Port of Ut5MaxStockPackModel.java (ut5-stock-pack-v6): UT5 MAX standard-charger time below 89%, from pack voltage,
// live current and charge age. The generated table and constants are copied from the Java's GENERATED block
// (docs/validation/data/stock-pack-v6/fit_pack_model.py); regenerate both together.
import Foundation

public enum Ut5MaxStockPackModel {
    public static let PRODUCT_ID = 2538
    /// The existing finishing reference owns the gauge from here up.
    public static let LAST_SOC = 89.0
    static let RATED_AH = 15.3, REF_AMPS = 1.94, IR_OHMS = 0.2, VOLT_SIGMA = 0.15
    static let LOW_VOLT_SIGMA = 0.5, LOW_VOLTS = 48.5
    static let GAUGE_FADE_VOLTS = 53.3
    static let TAU_MINUTES = 25.0, EDGE_VOLTS = 0.3
    static let MIN_VOLTS = 44.0, MAX_VOLTS = 54.5
    /// Before this much watched current, an unseen charge start is assumed to be now.
    public static let AGE_INFERENCE_MINUTES = 10.0

    // BEGIN GENERATED (copied from Ut5MaxStockPackModel.java)
    static let KNEE_AH: [[Double]] = [
        [45.4000, 12.8651], [45.4500, 12.8545], [45.5000, 12.8397], [45.6000, 12.7845],
        [45.7000, 12.7226], [45.7500, 12.6864], [45.8000, 12.6460], [45.8500, 12.6048],
        [45.9000, 12.5617], [45.9500, 12.5165], [46.0000, 12.4729], [46.0500, 12.4201],
        [46.1000, 12.3655], [46.1500, 12.3140], [46.2000, 12.2596], [46.2500, 12.2033],
        [46.3000, 12.1465], [46.3500, 12.0864], [46.4000, 12.0201], [46.4500, 11.9539],
        [46.5000, 11.8764], [46.5500, 11.7881], [46.6000, 11.6886], [46.6500, 11.5745],
        [46.7000, 11.4632], [46.7500, 11.3369], [46.8000, 11.2040], [46.8500, 11.0605],
        [46.9000, 10.9027], [46.9500, 10.7278], [47.0000, 10.5425], [47.0500, 10.3504],
        [47.1000, 10.1412], [47.1500, 9.9260], [47.2000, 9.7300], [47.2500, 9.5090],
        [47.3000, 9.3062], [47.3500, 8.9952], [47.4000, 8.7219], [47.4500, 8.5414],
        [47.5000, 8.5366], [47.5500, 8.3015], [47.6000, 8.0782], [47.6500, 7.9246],
        [47.7000, 7.7904], [47.7500, 7.6598], [47.8000, 7.5635], [47.8500, 7.4102],
        [47.9000, 7.3596], [47.9500, 7.2077], [48.0000, 7.1112], [48.0500, 7.0258],
        [48.1000, 6.9488], [48.1500, 6.8721], [48.2000, 6.8064], [48.2500, 6.7624],
        [48.3000, 6.7001], [48.3500, 6.6329], [48.4000, 6.5712], [48.4500, 6.5081],
        [48.5000, 6.4404], [48.5500, 6.3765], [48.6000, 6.3029], [48.6500, 6.2262],
        [48.7000, 6.1439], [48.7500, 6.0636], [48.8000, 5.9806], [48.8500, 5.8910],
        [48.9000, 5.7813], [48.9500, 5.7078], [49.0000, 5.6298], [49.0500, 5.5554],
        [49.1000, 5.4810], [49.1500, 5.4048], [49.2000, 5.3333], [49.2500, 5.2715],
        [49.3000, 5.2080], [49.3500, 5.1347], [49.4000, 5.0620], [49.4500, 4.9900],
        [49.5000, 4.9235], [49.5500, 4.8523], [49.6000, 4.7841], [49.6500, 4.7162],
        [49.7000, 4.6525], [49.7500, 4.5863], [49.8000, 4.5226], [49.8500, 4.4609],
        [49.9000, 4.3967], [49.9500, 4.3354], [50.0000, 4.2720], [50.0500, 4.2105],
        [50.1000, 4.1483], [50.1500, 4.0868], [50.2000, 4.0246], [50.2500, 3.9639],
        [50.3000, 3.9027], [50.3500, 3.8429], [50.4000, 3.7817], [50.4500, 3.7202],
        [50.5000, 3.6586], [50.5500, 3.5987], [50.6000, 3.5400], [50.6500, 3.4789],
        [50.7000, 3.4172], [50.7500, 3.3563], [50.8000, 3.2958], [50.8500, 3.2373],
        [50.9000, 3.1759], [50.9500, 3.1161], [51.0000, 3.0559], [51.0500, 2.9948],
        [51.1000, 2.9349], [51.1500, 2.8751], [51.2000, 2.8154], [51.2500, 2.7564],
        [51.3000, 2.6955], [51.3500, 2.6371], [51.4000, 2.5798], [51.4500, 2.5207],
        [51.5000, 2.4605], [51.5500, 2.4044], [51.6000, 2.3471], [51.6500, 2.2904],
        [51.7000, 2.2348], [51.7500, 2.1791], [51.8000, 2.1203], [51.8500, 2.0652],
        [51.9000, 2.0090], [51.9500, 1.9536], [52.0000, 1.9011], [52.0500, 1.8444],
        [52.1000, 1.7905], [52.1500, 1.7367], [52.2000, 1.6845], [52.2500, 1.6308],
        [52.3000, 1.5783], [52.3500, 1.5269], [52.4000, 1.4779], [52.4500, 1.4234],
        [52.5000, 1.3707], [52.5500, 1.3178], [52.6000, 1.2650], [52.6500, 1.2119],
        [52.7000, 1.1605], [52.7500, 1.1072], [52.8000, 1.0559], [52.8500, 1.0017],
        [52.9000, 0.9542], [52.9500, 0.9014], [53.0000, 0.8497], [53.0500, 0.8018],
        [53.1000, 0.7491], [53.1500, 0.6958], [53.2000, 0.6452], [53.2500, 0.5921],
        [53.3000, 0.5411], [53.3500, 0.4884], [53.4000, 0.4337], [53.4500, 0.3785],
        [53.5000, 0.3252], [53.5500, 0.2676], [53.6000, 0.2118], [53.6500, 0.1571],
        [53.7000, 0.1024], [53.7500, 0.0487], [53.8000, 0.0146],
    ]
    static let OFFSET_MEAN = 88.148083, OFFSET_DEPTH_SLOPE = -0.123183
    static let DEPTH_MEAN = 66.500000, DEPTH_MIN = 40.000000, DEPTH_MAX = 99.000000
    static let OFFSET_RESIDUAL = 1.356156, GAUGE_SIGMA_AH = 0.465324
    static let DECAY_DISPLAY = 0.166667, DECAY_PLANNING = 0.215000
    static let FINISH_DISPLAY = 29.798360, FINISH_PLANNING = 33.574533
    static let JUMP_LEAD = 25.872450, JUMP_LEAD_PLANNING = 23.731550
    static let LEAD_DISPLAY: [Double] = [18.1108, 17.9429, 17.0858, 16.5841, 16.2483, 15.7455, 15.2430, 10.4360, 6.0552, 2.1833]
    static let LEAD_PLANNING: [Double] = [16.2175, 15.8563, 15.4955, 14.9665, 14.6138, 14.0944, 13.7326, 9.3344, 5.1479, 2.1599]
    // END GENERATED

    /// Minutes for one target: display estimate and historical planning estimate kept for evaluation.
    public struct Estimate: Equatable, Sendable {
        public let display, planning: Double
    }

    /// Nil outside the fitted domain, which keeps the caller's existing estimate. Uses exp (minutesFor).
    public static func estimate(_ soc: Double, _ target: Double, _ volts: Double, _ amps: Double,
                                _ ageMinutes: Double, _ startSoc: Double, _ ratedAh: Double) -> Estimate? {
        if !soc.isFinite || soc < 0 || soc >= LAST_SOC || !target.isFinite || target <= 0 || target > 100
            || !volts.isFinite || volts < MIN_VOLTS || volts > MAX_VOLTS || !amps.isFinite || amps < 1.0 || amps > 3.0
            || !ageMinutes.isFinite || ageMinutes < 0 || !ratedAh.isFinite || abs(ratedAh - RATED_AH) > RATED_AH * 0.1 { return nil }
        let start = startSoc.isFinite && startSoc >= 0 ? chMin(startSoc, soc) : soc
        if !plausible(soc, volts, amps, start, ratedAh) { return nil }
        let display = minutes(soc, target, volts, amps, ageMinutes, start, ratedAh, false)
        let planning = minutes(soc, target, volts, amps, ageMinutes, start, ratedAh, true)
        if !display.isFinite || !planning.isFinite { return nil }
        return Estimate(display: display, planning: chMax(display, planning))
    }

    static func minutes(_ soc: Double, _ target: Double, _ volts: Double, _ amps: Double, _ age: Double,
                        _ startSoc: Double, _ ratedAh: Double, _ planning: Bool) -> Double {
        if target <= soc { return 0 }
        let decay = planning ? DECAY_PLANNING : DECAY_DISPLAY
        let knee = minutesFor(kneeAh(soc, volts, amps, startSoc, ratedAh, planning), amps, age, decay)
        if target >= 100 { return knee + (planning ? FINISH_PLANNING : FINISH_DISPLAY) }
        if target >= 99 { return knee }
        let counted = minutesFor(ratedAh * (target - soc) / 100, amps, age, decay)
        let caught = target >= LAST_SOC ? chMax(0, knee - lead(target, planning))
            : chMax(0, knee - (planning ? JUMP_LEAD_PLANNING : JUMP_LEAD) + (planning ? 3.0 : 2.0))
        return chMin(counted, caught)
    }

    static let PLAUSIBLE_FRACTION = 0.25

    static func plausible(_ soc: Double, _ volts: Double, _ amps: Double, _ startSoc: Double, _ ratedAh: Double) -> Bool {
        let gauge = chMax(0, ratedAh * (offset(startSoc, false) - soc) / 100)
        return abs(table(volts - IR_OHMS * (amps - REF_AMPS)) - gauge) <= PLAUSIBLE_FRACTION * ratedAh
    }

    static func offset(_ startSoc: Double, _ planning: Bool) -> Double {
        let depth = chMin(chMax(100 - startSoc, DEPTH_MIN), DEPTH_MAX)
        return OFFSET_MEAN + OFFSET_DEPTH_SLOPE * (depth - DEPTH_MEAN) + (planning ? OFFSET_RESIDUAL + 1.0 : 0)
    }

    /// Ah still needed before 99%: pack voltage blended with the gauge by their uncertainties.
    static func kneeAh(_ soc: Double, _ volts: Double, _ amps: Double, _ startSoc: Double, _ ratedAh: Double, _ planning: Bool) -> Double {
        let gauge = chMax(0, ratedAh * (offset(startSoc, planning) - soc) / 100)
        let vc = volts - IR_OHMS * (amps - REF_AMPS)
        let trust = chMin(1, chMax(0, (GAUGE_FADE_VOLTS - vc) / EDGE_VOLTS))
        if trust <= 0 { return table(vc) }
        let first = KNEE_AH[0][0], last = KNEE_AH[KNEE_AH.count - 1][0]
        let edge = chMin(1, chMin((vc - first) / EDGE_VOLTS, (last - vc) / EDGE_VOLTS))
        if edge <= 0 { return gauge }
        let voltSigma = VOLT_SIGMA + (LOW_VOLT_SIGMA - VOLT_SIGMA) * chMin(1, chMax(0, LOW_VOLTS - vc))
        let sigma = (slope(vc) * voltSigma + 0.08) / chMax(edge, 1e-3)
        let gaugeSigma = GAUGE_SIGMA_AH / trust
        let wv = 1 / (sigma * sigma), wg = 1 / (gaugeSigma * gaugeSigma)
        return (table(vc) * wv + gauge * wg) / (wv + wg)
    }

    /// Minutes to deliver ah while a warm-up current decays toward its settled level.
    static func minutesFor(_ ah: Double, _ amps: Double, _ age: Double, _ decay: Double) -> Double {
        if ah <= 0 { return 0 }
        let settled = amps / (1 + decay * exp(-age / TAU_MINUTES))
        let need = ah * 60, head = decay * TAU_MINUTES * exp(-age / TAU_MINUTES)
        var lo = 0.0, hi = 6000.0
        for _ in 0..<64 {
            let mid = (lo + hi) / 2
            if settled * (mid + head * (1 - exp(-mid / TAU_MINUTES))) < need { lo = mid } else { hi = mid }
        }
        return hi
    }

    /// Charge age when its start was not observed, from current watched since first sight (0 until enough is watched).
    public static func inferStartAge(_ watchedMinutes: [Double], _ amps: [Double], _ count: Int) -> Double {
        if count < 2 || watchedMinutes[count - 1] - watchedMinutes[0] < 8 { return 0 }
        var bestError = Double.infinity, best = 0.0
        for a0 in AGE_GRID {
            var num = 0.0, den = 0.0
            for i in 0..<count {
                let shape = 1 + DECAY_DISPLAY * exp(-(a0 + watchedMinutes[i]) / TAU_MINUTES)
                num += amps[i] * shape; den += shape * shape
            }
            let settled = num / den
            var error = 0.0
            for i in 0..<count {
                let residual = amps[i] - settled * (1 + DECAY_DISPLAY * exp(-(a0 + watchedMinutes[i]) / TAU_MINUTES))
                error += residual * residual
            }
            if error < bestError - 1e-12 { bestError = error; best = a0 }
        }
        return chMin(best, 600)
    }
    static let AGE_GRID: [Double] = [0, 5, 10, 15, 20, 30, 40, 50, 60, 80, 100, 130, 160, 200, 1e9]

    static func lead(_ target: Double, _ planning: Bool) -> Double {
        let table = planning ? LEAD_PLANNING : LEAD_DISPLAY
        let k = chInt(target.rounded(.down)) - 89
        let fraction = target - target.rounded(.down)
        let a = table[k], b = k + 1 < table.count ? table[k + 1] : 0
        return a + (b - a) * fraction
    }

    static func bisectLeft(_ vc: Double) -> Int {
        var lo = 0, hi = KNEE_AH.count
        while lo < hi { let mid = (lo + hi) >> 1; if KNEE_AH[mid][0] < vc { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    static func table(_ vc: Double) -> Double {
        let n = KNEE_AH.count
        if vc <= KNEE_AH[0][0] { return KNEE_AH[0][1] }
        if vc >= KNEE_AH[n - 1][0] { return KNEE_AH[n - 1][1] }
        let k = bisectLeft(vc)
        let a = KNEE_AH[k - 1], b = KNEE_AH[k]
        return a[1] + (vc - a[0]) / (b[0] - a[0]) * (b[1] - a[1])
    }

    static func slope(_ vc: Double) -> Double {
        let n = KNEE_AH.count
        if vc <= KNEE_AH[0][0] { return knotSlope(0) }
        if vc >= KNEE_AH[n - 1][0] { return knotSlope(n - 1) }
        let k = bisectLeft(vc)
        let a = knotSlope(k - 1), b = knotSlope(k)
        return a + (vc - KNEE_AH[k - 1][0]) / (KNEE_AH[k][0] - KNEE_AH[k - 1][0]) * (b - a)
    }

    static func knotSlope(_ k: Int) -> Double {
        let n = KNEE_AH.count, lo = max(0, k - 3), hi = min(n - 1, k + 3)
        let dx = KNEE_AH[hi][0] - KNEE_AH[lo][0]
        return dx > 0 ? abs((KNEE_AH[hi][1] - KNEE_AH[lo][1]) / dx) : 0
    }
}
