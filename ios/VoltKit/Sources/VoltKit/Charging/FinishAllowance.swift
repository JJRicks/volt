// Port of FinishAllowance.java (finish-v13): the slow finish of a charge for models with no finish model of their own
// (every model but the UT5 MAX). A seed for the GT3 Max's standard charger, a generic shape for everything else.
// The fade's minutes pass through log.
import Foundation

public enum FinishAllowance {
    /// The model the seed was learned on.
    public static let GT3_MAX = 24182
    public static let FADE_START = 0.9
    public static let SEED_BAND = 1.25, SEED_LOW = 0.75
    public static let GENERIC_FADE_MINUTES = 40.0, GENERIC_END = 0.3
    public static let FADE_HOLD_MINUTES = 2.0
    public static let LAST_MINUTE = 1.0

    /// A finish: where it starts, the constant-current charge left there, and the fade.
    public struct Shape: Equatable, Sendable {
        public let from: Double
        public let ccAhFrom, ccAhPerPercent: Double
        public let fadeMinutes, endFraction: Double
        public let amps: Double
        public let seed: Bool

        /// Ampere-hours still taken at full current at this percent (never below 0).
        func ccAh(_ soc: Double) -> Double { chMax(0, ccAhFrom - ccAhPerPercent * chMax(0, soc - from)) }
    }

    /// The GT3 Max on its standard charger, from a tester's full stock-charger charge (Nov 2026).
    public static let GT3_MAX_STOCK = Shape(from: 90, ccAhFrom: 1.09, ccAhPerPercent: 0.063, fadeMinutes: 28, endFraction: 0.45, amps: 1.27, seed: true)

    /// The generic shape for a battery of this rated capacity: 10% of it at full current from 90%, then a 40-minute fade.
    public static func generic(_ ratedAh: Double) -> Shape {
        Shape(from: 90, ccAhFrom: ratedAh * 0.10, ccAhPerPercent: ratedAh * 0.01, fadeMinutes: GENERIC_FADE_MINUTES, endFraction: GENERIC_END,
              amps: 0, seed: false)
    }

    /// The shape for this model and charger at this full current; nil for the UT5 MAX or without a usable rated capacity.
    public static func shape(_ productId: Int, _ charger: ChargeSessionStore.Charger?, _ ratedAh: Double, _ fullAmps: Double) -> Shape? {
        if productId == Ut5MaxStockChargeReference.PRODUCT_ID || !(ratedAh > 0) || !ratedAh.isFinite { return nil }
        if productId == GT3_MAX && charger != .highSpeed && !(fullAmps > GT3_MAX_STOCK.amps * SEED_BAND) { return GT3_MAX_STOCK }
        return generic(ratedAh)
    }

    /// The full current a finish reads the fade against (see the Java).
    public static func fullAmps(_ shape: Shape?, _ liveAmps: Double, _ peakAmps: Double, _ ownStart: Bool) -> Double {
        let full = peakAmps.isFinite && peakAmps > liveAmps ? peakAmps : liveAmps
        if let shape, shape.seed, !ownStart, full < shape.amps * SEED_LOW { return shape.amps }
        return full
    }

    /// As below, without a fade hold.
    public static func minutes(_ shape: Shape?, _ soc: Double, _ liveAmps: Double, _ fullAmps: Double, _ levelMinutes: Double) -> Double? {
        minutes(shape, soc, liveAmps, fullAmps, levelMinutes, .nan)
    }

    /// Minutes from soc to 100% within the finish (below its start, the whole finish). Nil without a usable current.
    public static func minutes(_ shape: Shape?, _ soc: Double, _ liveAmps: Double, _ fullAmps: Double, _ levelMinutes: Double,
                               _ lowMinutes: Double) -> Double? {
        guard let shape, liveAmps > 0, fullAmps > 0, soc.isFinite, liveAmps.isFinite, fullAmps.isFinite else { return nil }
        if soc >= 100 { return 0 }
        let level = chMax(shape.from, soc)
        let r = chMin(1, liveAmps / fullAmps)
        if soc >= shape.from && r < FADE_START && !(lowMinutes < FADE_HOLD_MINUTES) { return fade(shape, r) }
        let held = soc >= shape.from && levelMinutes.isFinite && levelMinutes > 0 ? levelMinutes : 0
        let cc = shape.ccAh(level) / fullAmps * 60
        return shape.fadeMinutes + chMax(0, cc - held)
    }

    /// The fade's minutes left at r of the full current (below FADE_START), at least LAST_MINUTE.
    static func fade(_ shape: Shape, _ r: Double) -> Double {
        if r <= shape.endFraction { return LAST_MINUTE }
        return chMax(LAST_MINUTE, shape.fadeMinutes * log(r / shape.endFraction) / log(FADE_START / shape.endFraction))
    }
}
