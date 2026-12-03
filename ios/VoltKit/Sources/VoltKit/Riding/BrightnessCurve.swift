// Port of BrightnessCurve.java: Volt's auto brightness for riding mode, a level from ambient light (lux) on a log curve,
// with the rider's − and + taps learned per light band, and a smoother that brightens fast and dims slowly. On iOS there
// is no public ambient-light reading: the curve and smoother are here for when a light level is known (STATE.md).
import Foundation

public final class BrightnessCurve {
    public static let FLOOR: Float = 0.05, CEILING: Float = 1
    public static let NOTCHES = 10
    public static let BAND_EDGES: [Float] = [10, 50, 200, 1000, 5000, 20000]
    public static let BANDS = BAND_EDGES.count + 1
    public static let MAX_OFFSET: Float = 1

    private var offsets = [Float](repeating: 0, count: BANDS)
    private var learnedBands = [Bool](repeating: false, count: BANDS)
    public init() {}

    public static func band(_ lux: Float) -> Int { BAND_EDGES.filter { lux >= $0 }.count }

    public static func base(_ lux: Float) -> Float {
        if !(lux > 1) { return FLOOR }
        let decades = log10(Double(lux))
        let level: Float = decades < 1 ? Float(Double(FLOOR) + 0.10 * decades) : Float(0.15 + 0.85 * (decades - 1) / 3)
        return clamp(level)
    }

    public static func level(_ notch: Int) -> Float {
        let n = Swift.max(0, Swift.min(NOTCHES, notch))
        return FLOOR + (CEILING - FLOOR) * Float(n) / Float(NOTCHES)
    }

    public static func notch(_ level: Float) -> Int {
        Swift.max(0, Swift.min(NOTCHES, RidingFocus.round((clamp(level) - FLOOR) / (CEILING - FLOOR) * Float(NOTCHES))))
    }

    public static func clamp(_ level: Float) -> Float {
        if level.isNaN { return FLOOR }
        return RidingFocus.javaMax(FLOOR, RidingFocus.javaMin(CEILING, level))
    }

    public func target(_ lux: Float) -> Float { BrightnessCurve.clamp(BrightnessCurve.base(lux) + offsets[BrightnessCurve.band(lux)]) }

    public func correct(_ lux: Float, _ notch: Int) {
        let band = BrightnessCurve.band(lux)
        let offset = BrightnessCurve.level(notch) - BrightnessCurve.base(lux)
        offsets[band] = RidingFocus.javaMax(-BrightnessCurve.MAX_OFFSET, RidingFocus.javaMin(BrightnessCurve.MAX_OFFSET, offset))
        learnedBands[band] = true
    }

    public func offset(_ band: Int) -> Float { offsets[band] }
    public func learned(_ band: Int) -> Bool { learnedBands[band] }
    public var learnedAny: Bool { learnedBands.contains(true) }
    public func reset() { offsets = [Float](repeating: 0, count: BrightnessCurve.BANDS); learnedBands = [Bool](repeating: false, count: BrightnessCurve.BANDS) }
    public func restore(_ band: Int, _ offset: Float) {
        if band < 0 || band >= BrightnessCurve.BANDS || offset.isNaN || offset.isInfinite { return }
        offsets[band] = RidingFocus.javaMax(-BrightnessCurve.MAX_OFFSET, RidingFocus.javaMin(BrightnessCurve.MAX_OFFSET, offset))
        learnedBands[band] = true
    }

    /// Glides the shown level toward the target: brighter in 0.5 s, dimmer in 4 s, ignoring small changes.
    public final class Smoother {
        public static let BRIGHTEN_S = 0.5, DIM_S = 4.0
        public static let HYSTERESIS: Float = 0.08
        public private(set) var shown: Float = -1, goal: Float = -1
        private var lastMs: Int64 = 0
        public init() {}
        public var settled: Bool { shown >= 0 && shown == goal }

        public func update(_ rawTarget: Float, _ nowMs: Int64) -> Float {
            let target = BrightnessCurve.clamp(rawTarget)
            if shown < 0 { shown = target; goal = target; lastMs = nowMs; return shown }
            if shown == goal { lastMs = nowMs }
            let floorOrCeiling = target == BrightnessCurve.FLOOR || target == BrightnessCurve.CEILING
            if Swift.abs(target - goal) > Smoother.HYSTERESIS * goal || (floorOrCeiling && target != goal) { goal = target }
            let seconds = Double(Swift.max(0, nowMs - lastMs)) / 1000.0
            lastMs = nowMs
            let tau = goal > shown ? Smoother.BRIGHTEN_S : Smoother.DIM_S
            let step = Double(goal - shown) * (1 - exp(-seconds / tau))
            shown += Float(step)
            if Swift.abs(goal - shown) < Float(0.004) { shown = goal }
            return shown
        }

        public func jump(_ level: Float, _ nowMs: Int64) -> Float {
            shown = BrightnessCurve.clamp(level); goal = shown
            lastMs = nowMs
            return shown
        }
    }
}
