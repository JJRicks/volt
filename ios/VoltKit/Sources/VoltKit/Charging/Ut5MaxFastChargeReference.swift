// Port of Ut5MaxFastChargeReference.java: the experimental UT5 MAX high-speed-charger reference, from one
// owner-observed 16-100% charge. Bulk time from rated Ah and live current, then the measured taper.
import Foundation

public enum Ut5MaxFastChargeReference {
    public static let PRODUCT_ID = Ut5MaxStockChargeReference.PRODUCT_ID
    static let FIRST_TAPER_SOC = 72
    static let TOLERANCE = 0.15, GRACE_TOLERANCE = 0.20
    static let VOLT_TOLERANCE = 0.35, BULK_VOLT_SLOPE = 0.25
    /// Minutes from first arrival at each displayed SOC (72 through 100) to displayed 100%.
    static let REMAINING: [Double] = [
        38.35527, 37.51730, 36.51087, 35.33795, 34.16495, 32.82483, 31.48192,
        29.97317, 28.12753, 26.11460, 25.94648, 25.61095, 25.44335, 25.27555,
        24.94025, 24.77203, 24.43658, 24.26772, 24.09965, 23.59592, 22.58755,
        22.08293, 21.57907, 21.07538, 18.89668, 16.55172, 14.20453, 12.02587, 0,
    ]
    static let LOW_WATTS: [Double] = [
        516.76170, 478.97838, 441.10986, 405.19206, 368.10828, 336.22992,
        303.73850, 270.10000, 237.43754, 235.30020, 230.47452, 227.79047,
        225.65121, 219.20625, 218.13181, 212.21312, 210.60849, 208.46595,
        200.94102, 188.03236, 180.48933, 174.55942, 168.64286, 144.36618,
        121.13137, 102.72339, 87.01440, 37.04640,
    ]
    static let HIGH_WATTS: [Double] = [
        539.26005, 511.01095, 474.27150, 434.76750, 400.45240, 364.92672,
        332.51981, 301.08564, 267.43365, 235.30020, 232.62140, 227.79047,
        225.65121, 222.95380, 218.13181, 215.45332, 210.60849, 208.46595,
        205.77000, 198.78922, 185.33664, 179.41855, 171.86789, 165.94074,
        141.66819, 120.04278, 100.56600, 85.92988,
    ]
    static let LOW_VOLTS: [Double] = [
        53.416, 53.509, 53.590, 53.675, 53.752, 53.824, 53.893, 53.958,
        54.027, 54.092, 54.098, 54.107, 54.113, 54.115, 54.127, 54.134,
        54.141, 54.147, 54.150, 54.166, 54.192, 54.205, 54.217, 54.229,
        54.279, 54.318, 54.359, 54.386,
    ]
    static let HIGH_VOLTS: [Double] = [
        53.495, 53.577, 53.663, 53.739, 53.817, 53.883, 53.950, 54.020,
        54.086, 54.092, 54.102, 54.107, 54.113, 54.125, 54.127, 54.136,
        54.141, 54.147, 54.162, 54.188, 54.201, 54.211, 54.226, 54.273,
        54.319, 54.354, 54.384, 54.480,
    ]
    /// Columns: battery-side watts, pack volts, minutes to first displayed 100%.
    static let FINAL_TAPER: [[Double]] = [
        [85.92988, 54.386, 12.02587], [79.41962, 54.397, 11.02060],
        [74.54033, 54.409, 10.01457], [68.56794, 54.419, 9.00940],
        [64.77051, 54.429, 8.00307], [59.88180, 54.438, 6.99758],
        [56.62072, 54.443, 5.99095], [51.72940, 54.452, 4.98462],
        [47.92392, 54.459, 3.97955], [45.20512, 54.464, 2.97362],
        [43.03130, 54.470, 1.96872], [39.22344, 54.477, 0.96337],
        [37.04640, 54.480, 0.12548],
    ]

    /// Nil means unsupported/incompatible evidence; preserve the caller's live estimate.
    public static func estimate(_ soc: Double, _ target: Double, _ ratedAh: Double, _ amps: Double, _ watts: Double) -> Double? {
        estimate(soc, target, ratedAh, amps, watts, false)
    }

    /// Wider bounds are only for an already admitted, fresh runtime estimate's brief grace.
    static func estimate(_ soc: Double, _ target: Double, _ ratedAh: Double, _ amps: Double, _ watts: Double, _ edgeGrace: Bool) -> Double? {
        if !finiteRange(soc, 0, 100) || !finiteRange(target, 0, 100) || target <= soc
            || !ratedAh.isFinite || ratedAh <= 0 || !amps.isFinite || amps < 0.1
            || !powerCompatible(soc, watts, edgeGrace ? GRACE_TOLERANCE : TOLERANCE) { return nil }
        let first = Double(FIRST_TAPER_SOC)
        let volts = watts / amps, taperSoc = chMax(soc, first)
        let widen = VOLT_TOLERANCE + (taperSoc - soc) * BULK_VOLT_SLOPE
        if !finiteRange(volts, chMax(40, envelope(LOW_VOLTS, taperSoc) - widen),
                        chMin(56, envelope(HIGH_VOLTS, taperSoc) + widen)) { return nil }
        if soc < first {
            if !finiteRange(amps, 8.5, 11.6) { return nil }
            let bulkTarget = chMin(target, first)
            let bulkMinutes = ratedAh * ((bulkTarget - soc) / 100) / amps * 60
            let tailMinutes = target > first ? REMAINING[0] - boundaryRemaining(target) : 0
            return finiteEstimate(bulkMinutes + tailMinutes)
        }
        var currentRemaining = boundaryRemaining(soc)
        if soc >= 99 {
            guard let byPower = finalTaperRemaining(watts, volts) else { return nil }
            currentRemaining = chMin(currentRemaining, byPower)
        }
        return finiteEstimate(chMax(0, currentRemaining - boundaryRemaining(target)))
    }

    /// Shape compatibility is not charger identification: stock/fast powers overlap near full.
    static func powerCompatible(_ soc: Double, _ watts: Double, _ tolerance: Double) -> Bool {
        if !finiteRange(soc, 0, 100) || soc >= 100 || !watts.isFinite || watts < 1
            || !finiteRange(tolerance, 0, 0.25) { return false }
        if soc < Double(FIRST_TAPER_SOC) { return watts >= 420 * (1 - tolerance) && watts <= 550 * (1 + tolerance) }
        return watts >= envelope(LOW_WATTS, soc) * (1 - tolerance)
            && watts <= envelope(HIGH_WATTS, soc) * (1 + tolerance)
    }

    static func boundaryRemaining(_ soc: Double) -> Double {
        if soc >= 100 { return 0 }
        let index = chInt(soc.rounded(.down)) - FIRST_TAPER_SOC
        let fraction = soc - soc.rounded(.down)
        return REMAINING[index] * (1 - fraction) + REMAINING[index + 1] * fraction
    }

    static func envelope(_ values: [Double], _ soc: Double) -> Double {
        let index = min(values.count - 1, chInt(soc.rounded(.down)) - FIRST_TAPER_SOC)
        if index == values.count - 1 { return values[index] }
        let fraction = soc - soc.rounded(.down)
        return values[index] * (1 - fraction) + values[index + 1] * fraction
    }

    static func finalTaperRemaining(_ watts: Double, _ volts: Double) -> Double? {
        let first = FINAL_TAPER[0], last = FINAL_TAPER[FINAL_TAPER.count - 1]
        let expectedVolts: Double, remaining: Double
        if watts >= first[0] { expectedVolts = first[1]; remaining = first[2] }
        else if watts <= last[0] { expectedVolts = last[1]; remaining = last[2] }
        else {
            var index = 1
            while index < FINAL_TAPER.count - 1 && watts < FINAL_TAPER[index][0] { index += 1 }
            let early = FINAL_TAPER[index - 1], late = FINAL_TAPER[index]
            let fraction = (early[0] - watts) / (early[0] - late[0])
            expectedVolts = early[1] + fraction * (late[1] - early[1])
            remaining = early[2] + fraction * (late[2] - early[2])
        }
        return abs(volts - expectedVolts) > VOLT_TOLERANCE ? nil : remaining
    }

    static func finiteEstimate(_ value: Double) -> Double? { value.isFinite && value >= 0 ? value : nil }

    static func finiteRange(_ value: Double, _ low: Double, _ high: Double) -> Bool {
        value.isFinite && value >= low && value <= high
    }
}
