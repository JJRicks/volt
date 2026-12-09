// Port of RidingFrames.java: Halo's ring scale and Trace's runs and axes, what shows at large text, the stopped controls'
// rules (the gate is RidingStopped.Gate), the Record disc's tap, the frame picker. Floats where the Java has floats.

public enum RidingFrames {
    public static let RING_START_DEG: Float = 135, RING_SWEEP_DEG: Float = 270
    public static let RING_MIN_MPH = 20.0, RING_MIN_KMH = 30.0, RING_STEP = 5.0
    public static let TRACE_WINDOW_MS: Int64 = 60_000
    public static let TRACE_ZERO: Float = 0.72
    public static let HALO_STRIP = ["strip_1", "strip_2"]
    public static let HALO_CHIPS = ["chip_1", "chip_2", "chip_3"]
    public static let TRACE_CHIPS = ["chip_1", "chip_2"]
    public static let TRACE_COLUMN = ["chip_1", "chip_2", "chip_3"]
    public static let FOCUS_CHIPS = ["chip_1", "chip_2", "chip_3"]
    public static let TILES = ["tile_1", "tile_2"]
    public static let STOPPED_KMH = RidingStopped.STOPPED_KMH
    public static let HIDE_AFTER_MS = RidingStopped.HIDE_AFTER_MS
    public static let MENU_CLOSE_KMH = 6.437
    public static let STOPPED_CONTROLS_MAX_DP: Float = 560, STOPPED_CONTROLS_STACKED_MAX_DP: Float = 320
    public typealias StoppedGate = RidingStopped.Gate

    /// The ring's top: the floor, or the fastest speed seen in the rider's unit, rounded up to 5.
    public static func ringTop(_ fastestKmh: Double?, _ units: String?) -> Double {
        let floor = units == "km" ? RING_MIN_KMH : RING_MIN_MPH
        guard let fastestKmh, fastestKmh.isFinite, fastestKmh > 0 else { return floor }
        let seen = RidingFocus.distance(fastestKmh, units)
        return Swift.max(floor, (seen / RING_STEP - 1e-9).rounded(.up) * RING_STEP)
    }

    public static func share(_ value: Double?, _ top: Double) -> Float {
        guard let value, value.isFinite, top > 0 else { return 0 }
        return Float(Swift.max(0, Swift.min(1, value / top)))
    }

    public static func ringAngle(_ share: Float) -> Float { RING_START_DEG + RING_SWEEP_DEG * RidingFocus.javaMax(0, RidingFocus.javaMin(1, share)) }

    /// The trace's runs: a new run after every gap, so no line is drawn across one.
    public static func runs(_ points: [RidingValues.TracePoint]) -> [[RidingValues.TracePoint]] {
        var out: [[RidingValues.TracePoint]] = []
        for p in points {
            if out.isEmpty || p.gapBefore { out.append([]) }
            out[out.count - 1].append(p)
        }
        return out
    }

    public static func x(_ t: Int64, _ nowMs: Int64) -> Float {
        let back = Float(nowMs - t) / Float(TRACE_WINDOW_MS)
        return RidingFocus.javaMax(0, RidingFocus.javaMin(1, 1 - back))
    }

    public static func powerY(_ watts: Double, _ scale: RidingValues.PowerScale) -> Float {
        if watts >= 0 { return TRACE_ZERO * (1 - share(watts, scale.drawW)) }
        return TRACE_ZERO + (1 - TRACE_ZERO) * share(-watts, scale.regenW)
    }

    public static func speedY(_ kmh: Double, _ top: Double, _ units: String?) -> Float { 1 - share(RidingFocus.distance(kmh, units), top) }

    /// The fastest speed among the trace's points and one more reading.
    public static func fastest(_ speeds: [RidingValues.TracePoint], _ alsoKmh: Double?) -> Double? {
        var best: Double? = alsoKmh.flatMap { $0.isFinite ? $0 : nil }
        for p in speeds where best == nil || p.value > best! { best = p.value }
        return best
    }

    /// The same with the speed on screen (RidingValues.shownSpeed: the faster one while it shows), so the ring's top covers
    /// it (Android #1027).
    public static func fastest(_ speeds: [RidingValues.TracePoint], _ alsoKmh: Double?, _ shownKmh: Double?) -> Double? {
        var best = fastest(speeds, alsoKmh)
        if let shown = shownKmh, shown.isFinite, best == nil || shown > best! { best = shown }
        return best
    }
    /// The higher of two speeds, either of which may be nil or not finite (ignored).
    public static func higher(_ aKmh: Double?, _ bKmh: Double?) -> Double? {
        var best: Double? = aKmh.flatMap { $0.isFinite ? $0 : nil }
        if let b = bKmh, b.isFinite, best == nil || b > best! { best = b }
        return best
    }

    public static func haloStrip(largeText: Bool) -> [String] { largeText ? [] : HALO_STRIP }

    public static func slow(stationary: Bool, speedKmh: Double?) -> Bool { RidingStopped.slow(stationary: stationary, speedKmh: speedKmh) }

    /// Completely stopped, the only state a riding-mode lock tap goes out in.
    public static func still(stationary: Bool, liveKmh: Double?) -> Bool { stationary && liveKmh != nil && liveKmh! == 0 }

    /// With Faster live readings (Android #1022): the pushes' peak, or the faster speed riding mode shows while it is fresh
    /// when that is higher, as the stillness gates take it (RidingValues.gateKmh, no moving evidence): only ever the peak
    /// or higher, so the close rule and the change gate see what the rider sees (review of 3fda8f06, F01).
    public static func menuKmh(connected: Bool, peakKmh: Double?, fastKmh: Double?, fastMs: Int64, nowMs: Int64) -> Double? {
        menuKmh(connected: connected, peakKmh: RidingValues.gateKmh(peakKmh, fastKmh, fastMs, nil, -1, nowMs))
    }
    public static func menuKmh(connected: Bool, peakKmh: Double?) -> Double? { connected ? peakKmh : nil }
    /// A tap that opens a sheet the close rule watches (the still-learning sheet): the higher of the close rule's own look
    /// (menuKmh) and the live speed (RidingValues.gateKmh), or nil when both are (Android #1027).
    public static func tapKmh(_ lookKmh: Double?, _ liveKmh: Double?) -> Double? {
        guard let look = lookKmh else { return liveKmh }
        guard let live = liveKmh else { return look }
        return Swift.max(look, live)
    }

    /// A switch whose turn-on may ask something first (see the Java).
    public static func askBeforeSave(may: () -> Bool, ask: (@escaping () -> Void) -> Void, save: @escaping () -> Void, showStored: () -> Void) {
        if may() { ask(save) } else { showStored() }
    }

    public static func recordEnabled(recording: Bool, ready: Bool, saving: Bool) -> Bool { (recording || ready) && !saving }

    /// RecorderTap's actions (Java's ints).
    public static let NONE = 0, START = 1, CONNECT = 2, STOP = 3
    /// RecorderTap.lead.
    public static func lead(recording: Bool, ready: Bool, starting: Bool) -> Int {
        if recording { return STOP }
        if starting { return NONE }
        return ready ? START : CONNECT
    }

    /// What a tap on the Record disc does: NONE, START or STOP.
    public static func recordAction(connected: Bool, shown: Bool, recording: Bool, ready: Bool, showingStop: Bool) -> Int {
        if recording != showingStop { return NONE }
        let action = lead(recording: recording, ready: ready, starting: false)
        if !connected { return action == STOP ? action : NONE }
        return shown && action != CONNECT ? action : NONE
    }

    /// The frame picker's choice: false for an unknown or the current frame.
    public static func choose(_ layout: RidingLayout, _ frameId: String) -> Bool {
        if RidingLayout.frameDef(frameId) == nil || frameId == layout.frame { return false }
        return layout.setFrame(frameId)
    }

    /// The frame picker sheet: closes at 4 mph or more, and never opens again once closed for good.
    public final class PickerSheet {
        private var isOpenNow = false, closed = false
        public init() {}
        public func open(allowed: Bool) -> Bool {
            if closed || !allowed { return false }
            isOpenNow = true
            return true
        }
        public var isOpen: Bool { isOpenNow }
        public func dismissed() { isOpenNow = false }
        public func update(speedKmh: Double?) -> Bool {
            if !isOpenNow || !PickerSheet.closing(speedKmh) { return false }
            isOpenNow = false
            return true
        }
        public func close() -> Bool { closed = true; let was = isOpenNow; isOpenNow = false; return was }
        public func accept(speedKmh: Double?) -> Bool { isOpenNow && !closed && !PickerSheet.closing(speedKmh) }
        static func closing(_ speedKmh: Double?) -> Bool { speedKmh != nil && speedKmh! >= MENU_CLOSE_KMH }
    }
}
