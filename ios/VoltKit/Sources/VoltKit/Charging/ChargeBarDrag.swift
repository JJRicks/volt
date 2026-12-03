// Port of ChargeBarDrag.java: the charging bar's draggable mark (the scooter's charge limit, or Volt's charge alert
// level): what the mark is, where it sits, which values a drag may choose, how a touch becomes a drag, the charge limit's
// gates in the Charge limit control's own order, and what happens to a released value. Nothing here can send: a lift
// gives a value (Gesture.up), limitGate says whether the control may take it, and Commit follows the app's guarded write
// (Session.change through ControlWriter and MutationGate) by what the app reports. The choices must be the control's own
// (CapabilityResolver's values for the model), so a drag never asks for more than the model's rules allow.
//
// Also the rest of ChargingPillStatus.java, completing the existing ChargingPillKind: glyph, colours, the ladder pick and
// the icon's size.
import Foundation

public enum ChargeBarDrag {
    /// What the mark stands for.
    public static let NONE = 0, LIMIT = 1, ALERT = 2

    /// limitControl: the Charge limit control is offered (a known encoding, not a Lab variant); limit: the scooter's fresh
    /// reported limit, or nil; alertsOffered: Volt's charge alerts are offered (no native limit); alertOn: the alert is on.
    public static func kind(limitControl: Bool, limit: Double?, alertsOffered: Bool, alertOn: Bool) -> Int {
        // A model with its own charge limit never shows an alert's level, even with one saved.
        if limitControl { return validPercent(limit) ? LIMIT : NONE }
        return alertsOffered && alertOn ? ALERT : NONE
    }

    public static func validPercent(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value.isFinite && value > 0 && value <= 100
    }

    /// The limit's choices as the control offers them: within 1 to 100, ascending, each once.
    public static func limitValues(_ offered: [Int]?) -> [Int] {
        guard let offered else { return [] }
        return Array(Set(offered.filter { $0 >= 1 && $0 <= 100 })).sorted()
    }

    /// min, min + step, ... up to max (the alert sheet's slider).
    public static func steps(_ min: Int, _ max: Int, _ step: Int) -> [Int] {
        if step <= 0 || max < min { return [] }
        return (0...((max - min) / step)).map { min + $0 * step }
    }

    public static func offered(_ value: Int, _ allowed: [Int]) -> Bool { allowed.contains(value) }

    // MARK: Geometry

    /// Where a percentage sits along the track, from 0 at its start to 1 at its end.
    public static func fraction(_ percent: Double) -> Float {
        if !percent.isFinite { return 0 }
        return Float(chMax(0, chMin(1, percent / 100)))
    }

    /// The x of a percentage on a track from start to end (left to right); right to left, 0% is at end.
    public static func x(_ percent: Double, _ start: Float, _ end: Float, rtl: Bool) -> Float {
        let f = fraction(percent)
        let span: Float = end - start
        return rtl ? end - f * span : start + f * span
    }

    /// The percentage at x on the same track (0 to 100).
    public static func percentAt(_ x: Float, _ start: Float, _ end: Float, rtl: Bool) -> Double {
        let span: Float = end - start
        if !(span > 0) { return 0 }
        let along: Float = rtl ? end - x : x - start
        let f = Double(along / span)
        return chMax(0, chMin(100, f * 100))
    }

    /// The allowed value nearest a percentage; halfway between two, the lower. Allowed must be ascending; nil when empty
    /// (Java throws there).
    public static func snap(_ percent: Double, _ allowed: [Int]) -> Int? {
        guard var best = allowed.first else { return nil }
        for v in allowed where abs(Double(v) - percent) < abs(Double(best) - percent) { best = v }
        return best
    }

    /// One step from value (a screen reader's increase and decrease), or value itself at that end.
    public static func step(_ value: Int, _ direction: Int, _ allowed: [Int]) -> Int {
        if direction > 0 { for v in allowed where v > value { return v } } else { for v in allowed.reversed() where v < value { return v } }
        return value
    }

    // MARK: What the label shows and the screen reader says

    /// How much of the value label shows: as much as the bar is lifted, and wholly while pending or focused.
    public static func labelShown(_ lift: Float, pending: Bool, focused: Bool) -> Float {
        ChargeViewJava.max(lift, pending || focused ? 1 : 0)
    }

    /// The spoken state after the value: "confirming" while pending, then the row's note. Nil parts are left out.
    public static func spokenState(pending: Bool, confirming: String?, note: String?) -> String {
        (pending && confirming != nil ? confirming! : "") + (note ?? "")
    }

    // MARK: The charge limit's gates

    /// Why a limit can't be dragged or written now; ok when it can.
    public enum Gate: String, Sendable {
        case ok = "OK", noService = "NO_SERVICE", unmapped = "UNMAPPED", lab = "LAB", rule = "RULE", notConnected = "NOT_CONNECTED"
        case busy = "BUSY", notFresh = "NOT_FRESH", gated = "GATED", parked = "PARKED", noChoices = "NO_CHOICES"
        case notOffered = "NOT_OFFERED", same = "SAME"
    }

    /// What the gate needs to know, read from the session and the model's rules by the bar.
    public struct LimitState: Equatable, Sendable {
        public var service = false, knownEncoding = false, lab = false, rule = false, ready = false, busy = false, fresh = false
        public var available = false, parkedOnly = false
        public var actual: Int?
        /// The control's choices (CapabilityResolver's values for this model).
        public var choices: [Int] = []
        public init() {}
    }

    /// The Charge limit control's gates in its own order; value nil asks only whether a drag may start. The session's
    /// write path still makes the final check at the write, as it does for the control.
    public static func limitGate(_ s: LimitState, _ value: Int?) -> Gate {
        if !s.service { return .noService }
        if !s.knownEncoding { return .unmapped }
        if s.lab { return .lab }
        if s.rule { return .rule }
        if !s.ready { return .notConnected }
        if s.busy { return .busy }
        guard s.fresh, let actual = s.actual else { return .notFresh }
        if !s.available { return s.parkedOnly ? .parked : .gated }
        if s.choices.isEmpty { return .noChoices }
        guard let value else { return .ok }
        if !offered(value, limitValues(s.choices)) { return .notOffered }
        return actual == value ? .same : .ok
    }

    /// Whether a touch at (x, y) lies in the part of the bar's band below the stage's foot (handed to the bar by its parent).
    public static func overhang(_ x: Float, _ y: Float, width: Float, foot: Float, bottom: Float) -> Bool {
        x >= 0 && x <= width && y >= foot && y <= bottom
    }

    // MARK: Touch

    /// One touch on the bar, from its first contact to its lift or cancel, in the view's pixels.
    public struct Gesture: Equatable, Sendable {
        public static let IDLE = 0, PRESSED = 1, DRAGGING = 2, BLOCKED = 3, DONE = 4
        /// What a move did, for the view to answer.
        public static let NOTHING = 0, STARTED = 1, MOVED = 2, STEPPED = 3, LET_GO = 4, REFUSED = 5
        public internal(set) var phase = IDLE
        public internal(set) var downX: Float = 0, downY: Float = 0, markX: Float = 0
        public internal(set) var startValue = 0, value = 0
        public internal(set) var live = false
        public init() {}

        /// A finger down at (x, y): taken only inside the band and within halfWidth of the mark. live: the mark may move now.
        public mutating func down(_ x: Float, _ y: Float, markX: Float, barY: Float, above: Float, below: Float, halfWidth: Float,
                                  live: Bool, value: Int) -> Bool {
            phase = Self.IDLE
            let top: Float = barY - above, bottom: Float = barY + below
            if y < top || y > bottom || abs(x - markX) > halfWidth { return false }
            downX = x; downY = y; self.markX = markX; self.live = live
            startValue = value; self.value = value
            phase = Self.PRESSED
            return true
        }

        /// A move to (x, y): sideways past the slop starts the drag (or refuses it once on a mark that can't move); up or
        /// down past the slop first lets the touch go to the page. While dragging the mark lands on the nearest allowed value.
        public mutating func move(_ x: Float, _ y: Float, slop: Float, start: Float, end: Float, rtl: Bool, allowed: [Int]) -> Int {
            let dx: Float = x - downX, dy: Float = y - downY
            if phase == Self.PRESSED {
                if abs(dx) > slop && abs(dx) > abs(dy) {
                    if !live || allowed.isEmpty { phase = Self.BLOCKED; return Self.REFUSED }
                    phase = Self.DRAGGING
                    value = ChargeBarDrag.snap(ChargeBarDrag.percentAt(markX + dx, start, end, rtl: rtl), allowed)!
                    return Self.STARTED
                }
                if abs(dy) > slop { phase = Self.DONE; return Self.LET_GO }
                return Self.NOTHING
            }
            if phase != Self.DRAGGING { return Self.NOTHING }
            guard let v = ChargeBarDrag.snap(ChargeBarDrag.percentAt(markX + dx, start, end, rtl: rtl), allowed) else { return Self.NOTHING }
            if v == value { return Self.MOVED }
            value = v
            return Self.STEPPED
        }

        /// The lift: the value to commit, or nil (no drag, a refused one, or back where it began). Ends the touch.
        public mutating func up() -> Int? {
            let out: Int? = phase == Self.DRAGGING && value != startValue ? value : nil
            phase = Self.IDLE
            return out
        }

        /// A cancel: nothing commits; with the finger still down the rest of the touch is ignored. True when a drag was
        /// under way (the view puts the mark back).
        public mutating func cancel(fingerDown: Bool) -> Bool {
            let was = phase == Self.DRAGGING
            phase = fingerDown && phase != Self.IDLE ? Self.DONE : Self.IDLE
            return was
        }

        public var dragging: Bool { phase == Self.DRAGGING }
        public var active: Bool { phase != Self.IDLE }
    }

    // MARK: After the lift

    /// A released value on its way to the scooter (the limit) or the alert store. confirmed is what the scooter (or the
    /// store) reports; target the released value while it is asked for or in flight.
    public struct Commit: Equatable, Sendable {
        public static let REST = 0, ASKING = 1, IN_FLIGHT = 2
        public static let NO_CHANGE = 0, WAITING = 1, KEPT = 2, FAILED = 3
        public internal(set) var phase = REST
        public internal(set) var confirmed: Int?, target: Int?
        public init() {}

        /// A fresh report from the scooter or the store.
        public mutating func report(_ value: Int?) { confirmed = value }
        /// The value the mark stands at when not dragged.
        public var shown: Int? { phase != Self.REST && target != nil ? target : confirmed }
        public var pending: Bool { phase != Self.REST }
        /// Released: asked for (the control's confirmation, then its write).
        public mutating func ask(_ value: Int) { phase = Self.ASKING; target = value }
        /// The control accepted the write: it is in flight until the scooter answers.
        public mutating func accepted() { if phase == Self.ASKING { phase = Self.IN_FLIGHT } }
        /// Refused, cancelled at the confirmation, or dropped: the mark springs back to confirmed.
        public mutating func refused() { phase = Self.REST; target = nil }

        /// The choice sheet's rule: while the write is in flight, wait; then the scooter's readback decides.
        public mutating func resolve(inFlight: Bool, actual: Int?) -> Int {
            if phase != Self.IN_FLIGHT { return Self.NO_CHANGE }
            if inFlight { return Self.WAITING }
            let wanted = target!
            phase = Self.REST; target = nil
            if let actual, actual == wanted { confirmed = actual; return Self.KEPT }
            if let actual { confirmed = actual }
            return Self.FAILED
        }
    }
}

// MARK: - ChargingPillStatus's rest

extension ChargingPillKind {
    /// The icons' ids (Ui.drawSymbol): the bolt, the thermometer, the snowflake and the gauge.
    public static let GLYPH_BOLT = "bolt", GLYPH_HOT = "temperature", GLYPH_COLD = "snowflake", GLYPH_SLOWED = "slowed"
    /// The tint's alpha over the page, for every state.
    public static let ALPHA_DARK = 34, ALPHA_LIGHT = 24
    public static let HOT_BASE_DARK: UInt32 = 0xFFF0603A, HOT_INK_DARK: UInt32 = 0xFFFF9473, HOT_BASE_LIGHT: UInt32 = 0xFFD2461C, HOT_INK_LIGHT: UInt32 = 0xFFAE3A12
    public static let COLD_BASE_DARK: UInt32 = 0xFF8FC2FF, COLD_INK_DARK: UInt32 = 0xFF8FC2FF, COLD_BASE_LIGHT: UInt32 = 0xFF2F6DB5, COLD_INK_LIGHT: UInt32 = 0xFF245C9C
    public static let SLOWED_BASE_DARK: UInt32 = 0xFFE8A23A, SLOWED_INK_DARK: UInt32 = 0xFFE8A23A, SLOWED_BASE_LIGHT: UInt32 = 0xFFA8650F, SLOWED_INK_LIGHT: UInt32 = 0xFF8A5208

    public var glyph: String {
        switch self {
        case .hot: return Self.GLYPH_HOT
        case .cold: return Self.GLYPH_COLD
        case .slowed: return Self.GLYPH_SLOWED
        default: return Self.GLYPH_BOLT
        }
    }
    /// The state keeps the red pill (the accent's tint and ink).
    public var accent: Bool { !slowed }
    /// A slowed state's base colour (opaque, drawn at alpha); 0 for the normal states, which use the accent.
    public func base(dark: Bool) -> UInt32 {
        switch self {
        case .hot: return dark ? Self.HOT_BASE_DARK : Self.HOT_BASE_LIGHT
        case .cold: return dark ? Self.COLD_BASE_DARK : Self.COLD_BASE_LIGHT
        case .slowed: return dark ? Self.SLOWED_BASE_DARK : Self.SLOWED_BASE_LIGHT
        default: return 0
        }
    }
    /// A slowed state's ink for its words and icon; 0 for the normal states, which use the accent's ink.
    public func ink(dark: Bool) -> UInt32 {
        switch self {
        case .hot: return dark ? Self.HOT_INK_DARK : Self.HOT_INK_LIGHT
        case .cold: return dark ? Self.COLD_INK_DARK : Self.COLD_INK_LIGHT
        case .slowed: return dark ? Self.SLOWED_INK_DARK : Self.SLOWED_INK_LIGHT
        default: return 0
        }
    }
    public static func alpha(dark: Bool) -> Int { dark ? ALPHA_DARK : ALPHA_LIGHT }

    /// The narrow ladder: the first (longest) rung whose one line, needed[i] wide, fits room; the last rung when none does.
    public static func pick(_ needed: [Float], _ room: Float) -> Int {
        for (i, n) in needed.enumerated() where n <= room { return i }
        return Swift.max(0, needed.count - 1)
    }

    /// The icon's side for words textSizePx tall: ChargingFit's 14 dp glyph beside its 12.5 sp words, growing with them.
    public static func glyphPx(_ textSizePx: Float) -> Int {
        let ratio: Float = textSizePx * Float(ChargingFit.LINE_GLYPH_DP) / ChargingFit.LINE_SP
        return Swift.max(1, ChargeViewJava.round(ratio))
    }
}
