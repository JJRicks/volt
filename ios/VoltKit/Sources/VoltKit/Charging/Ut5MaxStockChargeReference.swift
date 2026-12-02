// Port of Ut5MaxStockChargeReference.java: the experimental UT5 MAX standard-charger reference (two owner-observed
// finishes; the 99% stage from charging current, ut5-stock-finish-v9). Relative measurements only.
import Foundation

public enum Ut5MaxStockChargeReference {
    public static let PRODUCT_ID = 2538
    static let FIRST_SOC = 89

    /// The ten-minute full-charge allowance's weight, fading into the unchanged 89% finish.
    static func bulkPlanningWeight(_ soc: Double, _ ratedAh: Double) -> Double {
        if !finiteRange(soc, 0, 89) || !ratedAh.isFinite || abs(ratedAh - 15.3) > 1.53 { return 0 }
        return chMin(1, (Double(FIRST_SOC) - soc) / 10)
    }

    static let LOW_WATTS: [Double] = [
        115.79724, 114.89688, 113.99566, 114.00636, 114.02990, 114.07056,
        111.62690, 110.71809, 109.88615, 109.16934, 36.98316,
    ]
    static let HIGH_WATTS: [Double] = [
        119.18025, 115.94766, 115.04808, 114.01920, 114.05772, 114.09838,
        114.11764, 111.78574, 110.98512, 110.28590, 110.34945,
    ]

    struct Reference {
        let remaining, lowWatts, highWatts: [Double]
        let taper: [[Double]]
        func compatible(_ stage: Int, _ watts: Double, _ tolerance: Double) -> Bool {
            stage >= 0 && stage < lowWatts.count && watts >= lowWatts[stage] * (1 - tolerance)
                && watts <= highWatts[stage] * (1 + tolerance)
        }
        func boundaryRemaining(_ target: Double) -> Double {
            if target >= 100 { return 0 }
            let index = chInt(target.rounded(.down)) - FIRST_SOC
            let fraction = target - target.rounded(.down)
            return remaining[index] * (1 - fraction) + remaining[index + 1] * fraction
        }
    }

    // The taper rows are kept as Java has them (watts, volts, minutes to displayed 100%); v9 no longer reads them.
    static let REFERENCES: [Reference] = [
        Reference(
            remaining: [51.28550, 46.07742, 42.88503, 42.38310, 42.04812, 41.53993, 41.03345, 36.64575, 32.26502, 28.39457, 26.20978, 0.00000],
            lowWatts: [115.79724, 114.89688, 113.99566, 114.00636, 114.02990, 114.07056, 111.62690, 110.71809, 109.88615, 109.16934, 36.98316],
            highWatts: [119.18025, 115.94766, 115.04808, 114.01920, 114.05772, 114.09838, 114.11764, 111.78574, 110.98512, 110.28590, 110.34945],
            taper: [
                [109.24242, 53.814, 26.20978], [109.31753, 53.851, 25.19827], [109.39873, 53.891, 24.18862],
                [109.47993, 53.931, 23.17985], [109.55910, 53.970, 22.17167], [109.64233, 54.011, 21.16277],
                [109.72556, 54.052, 20.15668], [109.81082, 54.094, 19.14562], [103.37684, 54.124, 18.13725],
                [96.37988, 54.146, 17.12933], [90.45221, 54.163, 16.11947], [83.98365, 54.183, 15.11347],
                [79.13784, 54.204, 14.10553], [74.28277, 54.221, 13.09792], [69.42208, 54.236, 12.09135],
                [66.18988, 54.254, 11.08400], [62.40935, 54.269, 10.07528], [58.62888, 54.286, 9.06895],
                [56.46888, 54.297, 8.06347], [52.67973, 54.309, 7.05677], [49.97624, 54.322, 6.04977],
                [47.81480, 54.335, 5.04113], [45.10884, 54.348, 4.03262], [42.94361, 54.359, 3.02452],
                [40.23232, 54.368, 2.01720], [39.15144, 54.377, 1.01245], [36.98316, 54.387, 0.00397],
            ]),
        Reference(
            remaining: [49.88757, 49.55062, 49.21435, 48.70993, 48.20602, 47.70243, 47.36630, 42.49520, 37.79102, 33.75782, 31.57453, 0.00000],
            lowWatts: [103.29142, 103.31082, 103.33022, 103.36320, 103.39424, 103.42334, 103.44468, 103.72598, 103.99758, 104.22262, 36.95936],
            highWatts: [103.30500, 103.32440, 103.35544, 103.38260, 103.41364, 103.43498, 103.72016, 103.98400, 104.21680, 104.34096, 104.84924],
            taper: [
                [104.35454, 53.791, 31.57453], [104.41856, 53.824, 30.56622], [104.47870, 53.855, 29.55910],
                [104.54078, 53.887, 28.55065], [104.60480, 53.920, 27.54347], [104.66882, 53.953, 26.53638],
                [104.73866, 53.989, 25.52737], [104.80656, 54.024, 24.52005], [102.16017, 54.053, 23.51078],
                [96.25172, 54.074, 22.50185], [90.33030, 54.090, 21.49383], [86.56960, 54.106, 20.48590],
                [81.72875, 54.125, 19.47910], [77.96448, 54.142, 18.47082], [74.19098, 54.154, 17.46193],
                [70.96139, 54.169, 16.45415], [67.18568, 54.182, 15.44652], [64.49324, 54.196, 14.43908],
                [62.33920, 54.208, 13.42997], [58.55976, 54.222, 12.42223], [57.48698, 54.233, 11.41423],
                [54.79048, 54.248, 10.40587], [52.63220, 54.260, 9.39908], [51.55745, 54.271, 8.39065],
                [48.85470, 54.283, 7.38283], [47.78048, 54.296, 6.37438], [45.07315, 54.305, 5.36670],
                [43.99272, 54.312, 4.35930], [41.82948, 54.324, 3.35102], [40.20642, 54.333, 2.34312],
                [39.12624, 54.342, 1.33605], [38.04500, 54.350, 0.32827], [36.95936, 54.352, 0.16020],
            ]),
    ]

    /// Nil means the reference does not apply; the original live estimate remains available.
    public static func estimate(_ soc: Double, _ target: Double, _ ratedAh: Double, _ amps: Double, _ watts: Double) -> Double? {
        estimate(soc, target, ratedAh, amps, watts, false)
    }

    /// Wider bounds are only for an already admitted, fresh runtime estimate's brief grace.
    static func estimate(_ soc: Double, _ target: Double, _ ratedAh: Double, _ amps: Double, _ watts: Double, _ edgeGrace: Bool) -> Double? {
        let tolerance = edgeGrace ? 0.20 : 0.15
        if !finiteRange(soc, 0, 100) || !finiteRange(target, 0, 100) || target <= soc
            || !ratedAh.isFinite || ratedAh <= 0 || !amps.isFinite
            || amps < ChargingEstimate.MINIMUM_ETA_CURRENT_A || !powerCompatible(soc, watts, tolerance) { return nil }
        let first = Double(FIRST_SOC)
        if (soc < first && target <= first) || (soc >= first && soc != soc.rounded(.down)) { return nil }
        let volts = watts / amps
        if !volts.isFinite || volts <= 0 { return nil }
        let stage = soc < first ? 0 : chInt(soc) - FIRST_SOC
        var anyCompatible = false
        for reference in REFERENCES where reference.compatible(stage, watts, tolerance) { anyCompatible = true }
        var sum = 0.0, count = 0
        for reference in REFERENCES {
            if !reference.compatible(stage, watts, tolerance) && (soc >= first || anyCompatible) { continue }
            let remaining: Double?
            if soc < first {
                remaining = ratedAh * ((first - soc) / 100) / amps * 60 + reference.remaining[0]
                    + (target == 100 ? 10 * bulkPlanningWeight(soc, ratedAh) : 0)
            } else if soc < 99 {
                remaining = reference.remaining[stage]
            } else {
                remaining = finishMinutes(volts, amps)
            }
            guard let remaining else { continue }
            let estimate = chMax(0, remaining - reference.boundaryRemaining(target))
            if estimate.isFinite { sum += estimate; count += 1 }
        }
        return count == 0 ? nil : sum / Double(count)
    }

    // ut5-stock-finish-v9: the displayed 99% stage from charging current (see the Java for the fit and its evidence).
    static let FINISH_CV_SET = 54.5118, FINISH_CV_DROP = 0.2470, FINISH_OFFSET = 0.7254,
               FINISH_TAU = 21.9386, FINISH_AH_PER_VOLT = 0.8557
    static let FINISH_END_AMPS = 0.68, FINISH_MAX_HEADROOM = 0.4, FADE_LOW_AMPS = 1.3, FADE_HIGH_AMPS = 1.7
    static let PLAUSIBLE_BELOW = 1.0, PLAUSIBLE_ABOVE = 0.6

    /// Minutes from the 99% stage to displayed 100% at these readings; nil outside a usable current. Uses log.
    static func finishMinutes(_ volts: Double, _ amps: Double) -> Double? {
        if !volts.isFinite || !amps.isFinite || volts <= 0
            || amps < ChargingEstimate.MINIMUM_ETA_CURRENT_A || amps > 3 { return nil }
        let line = FINISH_CV_SET - FINISH_CV_DROP * amps
        if volts < line - PLAUSIBLE_BELOW || volts > FINISH_CV_SET + PLAUSIBLE_ABOVE { return nil }
        let tail = FINISH_OFFSET + FINISH_TAU * log(chMax(amps, FINISH_END_AMPS) / FINISH_END_AMPS)
        let headroom = chMin(FINISH_MAX_HEADROOM, chMax(0, line - volts))
        let weight = chMin(1, chMax(0, (amps - FADE_LOW_AMPS) / (FADE_HIGH_AMPS - FADE_LOW_AMPS)))
        let minutes = tail + weight * FINISH_AH_PER_VOLT * headroom / amps * 60
        return minutes.isFinite && minutes >= 0 ? minutes : nil
    }

    static func powerCompatible(_ soc: Double, _ watts: Double, _ tolerance: Double) -> Bool {
        if !finiteRange(soc, 0, 99.999) || !watts.isFinite || watts < 1 { return false }
        if soc < Double(FIRST_SOC) { return watts >= 95 * (1 - tolerance) && watts <= 121.5 * (1 + tolerance) }
        if soc != soc.rounded(.down) { return false }
        let index = chInt(soc) - FIRST_SOC
        return index >= 0 && index < LOW_WATTS.count && watts >= LOW_WATTS[index] * (1 - tolerance)
            && watts <= HIGH_WATTS[index] * (1 + tolerance)
    }

    static func finiteRange(_ value: Double, _ low: Double, _ high: Double) -> Bool {
        value.isFinite && value >= low && value <= high
    }
}
