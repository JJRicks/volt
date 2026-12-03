// The stopped controls' gate from RidingFrames.java (StoppedGate, slow, STOPPED_KMH, HIDE_AFTER_MS): kept apart from
// the frames' drawing rules so RidingSession can hold it. Once shown, the controls hide only after the live speed has
// stayed at 1 mph or more for 2 s, and show again on the first look under 1 mph.

public enum RidingStopped {
    /// 1 mph in km/h: under it, the stopped controls show.
    public static let STOPPED_KMH = 1.609344
    public static let HIDE_AFTER_MS: Int64 = 2000

    /// Slow enough for the stopped controls: a live speed under 1 mph; with no live speed, the scooter's stationary flag.
    public static func slow(stationary: Bool, speedKmh: Double?) -> Bool {
        if let speedKmh { return !(speedKmh >= STOPPED_KMH) }
        return stationary
    }

    /// RidingFrames.StoppedGate.
    public final class Gate {
        private var looked = false, shown = false, disconnected = false
        private var fastSince: Int64 = -1
        public init() {}

        /// One look: true while the controls show.
        public func update(nowMs: Int64, connected: Bool, stationary: Bool, speedKmh: Double?) -> Bool {
            if !connected { looked = true; shown = true; disconnected = true; fastSince = -1; return true }
            if disconnected { disconnected = false; looked = false }
            if RidingStopped.slow(stationary: stationary, speedKmh: speedKmh) { looked = true; shown = true; fastSince = -1; return true }
            if !looked || !shown || speedKmh == nil { looked = true; shown = false; fastSince = -1; return false }
            if fastSince < 0 || nowMs < fastSince { fastSince = nowMs }
            if nowMs - fastSince >= RidingStopped.HIDE_AFTER_MS { shown = false; fastSince = -1 }
            return shown
        }

        /// When the shown controls hide if the speed stays at 1 mph or more, or -1 when no hide is pending.
        public func hideAtMs() -> Int64 { shown && fastSince >= 0 ? fastSince + RidingStopped.HIDE_AFTER_MS : -1 }
    }
}
