// Port of RidingBrightness.java: riding mode's brightness, the phone's own, a fixed level, or Volt's auto (the light
// curve with the rider's − and + taps learned per band), under Android's setting names. Clock-free: every call takes the
// time. The window is a closure that sets the screen's brightness (-1: the system's own).

public protocol RidingBrightnessStore: AnyObject {
    func getString(_ key: String, _ fallback: String?) -> String?
    func getFloat(_ key: String, _ fallback: Float) -> Float
    func contains(_ key: String) -> Bool
    func putString(_ key: String, _ value: String)
    func putFloat(_ key: String, _ value: Float)
    func remove(_ key: String)
}

public final class RidingBrightness {
    public static let MODE_KEY = "riding_brightness", FIXED_KEY = "riding_brightness_fixed"
    public static let PHONE = "phone", AUTO = "auto", FIXED = "fixed"
    public static let BAND_KEYS = (0..<7).map { "riding_brightness_band\($0)" }
    public static let PHONE_LEVEL: Float = -1
    public static let FIXED_DEFAULT_NOTCH = 6
    public static let MIN_APPLY_MS: Int64 = 100

    private let store: RidingBrightnessStore
    private let window: (Float) -> Void
    public let mode: String
    private let curve: BrightnessCurve
    private let smoother = BrightnessCurve.Smoother()
    private var lux = Float.nan
    public private(set) var applied = Float.nan
    private var appliedMs = Int64.min / 2
    private var running = false

    /// lightSensor: whether the phone offers an ambient-light reading (an iPhone app has none: auto reads as phone).
    public init(store: RidingBrightnessStore, window: @escaping (Float) -> Void, lightSensor: Bool) {
        self.store = store; self.window = window
        mode = RidingBrightness.mode(store.getString(RidingBrightness.MODE_KEY, RidingBrightness.PHONE), lightSensor: lightSensor)
        curve = RidingBrightness.load(store)
    }

    public static func mode(_ stored: String?, lightSensor: Bool) -> String {
        if stored == FIXED { return FIXED }
        if stored == AUTO && lightSensor { return AUTO }
        return PHONE
    }

    public static func load(_ store: RidingBrightnessStore) -> BrightnessCurve {
        let curve = BrightnessCurve()
        for band in 0..<BAND_KEYS.count where store.contains(BAND_KEYS[band]) { curve.restore(band, store.getFloat(BAND_KEYS[band], 0)) }
        return curve
    }
    public static func learned(_ store: RidingBrightnessStore) -> Bool { BAND_KEYS.contains { store.contains($0) } }
    public static func forget(_ store: RidingBrightnessStore) { for key in BAND_KEYS { store.remove(key) } }

    public var showsSlider: Bool { mode != RidingBrightness.PHONE }
    public var usesSensor: Bool { mode == RidingBrightness.AUTO }

    public func start(_ nowMs: Int64) {
        running = true
        if mode == RidingBrightness.FIXED { apply(fixedLevel(), nowMs, true) }
        else if mode == RidingBrightness.PHONE { apply(RidingBrightness.PHONE_LEVEL, nowMs, true) }
        else if !lux.isNaN { _ = tick(nowMs) }
    }

    public func stop() { running = false; applied = .nan; window(RidingBrightness.PHONE_LEVEL) }

    /// A light reading; true while the glide still needs ticks.
    public func light(_ lux: Float, _ nowMs: Int64) -> Bool {
        if !(lux >= 0) { return false }
        self.lux = lux
        return tick(nowMs)
    }

    public func tick(_ nowMs: Int64) -> Bool {
        if !running || mode != RidingBrightness.AUTO || lux.isNaN { return false }
        let level = smoother.update(curve.target(lux), nowMs)
        let settled = smoother.settled
        apply(level, nowMs, settled)
        return !settled || applied != level
    }

    /// The slider's notch, or -1 when it isn't shown.
    public func notch() -> Int {
        if mode == RidingBrightness.FIXED { return BrightnessCurve.notch(fixedLevel()) }
        if mode == RidingBrightness.AUTO {
            let goal = smoother.goal
            if goal >= 0 { return BrightnessCurve.notch(goal) }
            return BrightnessCurve.notch(lux.isNaN ? BrightnessCurve.level(RidingBrightness.FIXED_DEFAULT_NOTCH) : curve.target(lux))
        }
        return -1
    }

    /// The − and + taps.
    public func step(_ delta: Int, _ nowMs: Int64) {
        let now = notch()
        if now < 0 { return }
        choose(now + delta, nowMs)
    }

    public func choose(_ notch: Int, _ nowMs: Int64) {
        let n = Swift.max(0, Swift.min(BrightnessCurve.NOTCHES, notch))
        let level = BrightnessCurve.level(n)
        if mode == RidingBrightness.FIXED {
            store.putFloat(RidingBrightness.FIXED_KEY, level)
            apply(level, nowMs, true)
        } else if mode == RidingBrightness.AUTO {
            if !lux.isNaN {
                curve.correct(lux, n)
                let band = BrightnessCurve.band(lux)
                store.putFloat(RidingBrightness.BAND_KEYS[band], curve.offset(band))
            }
            apply(smoother.jump(level, nowMs), nowMs, true)
        }
    }

    private func fixedLevel() -> Float {
        BrightnessCurve.clamp(store.getFloat(RidingBrightness.FIXED_KEY, BrightnessCurve.level(RidingBrightness.FIXED_DEFAULT_NOTCH)))
    }

    private func apply(_ level: Float, _ nowMs: Int64, _ force: Bool) {
        if !running { return }
        if !force && nowMs - appliedMs < RidingBrightness.MIN_APPLY_MS { return }
        if level == applied { return }
        applied = level
        appliedMs = nowMs
        window(level)
    }
}
