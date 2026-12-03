// The rest of ChargeTimeReadings.java: the time tile's switch between its two readings (taps, sideways drags, flings,
// cancels, animation frames), its fades and shifts, the dots, and one touch's life (Touch). The reading choice itself is
// in ChargeMeasureWindow.swift. Pure: the view feeds touches and animation progress, and draws what comes back.
import Foundation

extension ChargeTimeReadings {
    /// A released drag completes past this share of the way, or with a fling its own way.
    public static let COMPLETE_AT: Float = 0.4
    /// The outgoing reading is gone by this share of the way; the incoming starts after FADE_IN_FROM.
    public static let FADE_OUT_BY: Float = 0.45, FADE_IN_FROM: Float = 0.4

    /// A tap moves like turning a page with the dots: to the second reading the old one leaves toward the start (left,
    /// or right in a right-to-left layout), back to the first it leaves toward the end. Screen x sign.
    public static func tapDirection(_ from: Int, _ rtl: Bool) -> Int {
        let towardStart = rtl ? 1 : -1
        return from == LIMIT ? towardStart : -towardStart
    }

    public static func outgoingAlpha(_ progress: Float) -> Float { 1 - clamp(progress / FADE_OUT_BY) }
    public static func incomingAlpha(_ progress: Float) -> Float { clamp((progress - FADE_IN_FROM) / (1 - FADE_IN_FROM)) }
    /// Outgoing travels with direction; incoming arrives from the other side. Fractions of the travel distance.
    public static func outgoingShift(_ progress: Float, _ direction: Int) -> Float { Float(direction) * clamp(progress) }
    public static func incomingShift(_ progress: Float, _ direction: Int) -> Float { Float(-direction) * (1 - clamp(progress)) }
    /// How much of the dot for reading r is filled (1 shown, 0 not), following the switch.
    public static func dotFill(_ state: Switch, _ reading: Int) -> Float {
        let p = clamp(state.progress)
        return reading == state.resting ? 1 - p : p
    }

    static func clamp(_ value: Float) -> Float { value.isNaN ? 0 : ChargeViewJava.max(0, ChargeViewJava.min(1, value)) }

    /// One tile's switch: the reading it rests on, the one it is heading for (the user's choice, saved at once), how far it
    /// has gone (0 = resting fully shown, 1 = the other fully shown) and which way the outgoing reading travels. Every
    /// path ends at rest on target: no half state survives settle().
    public struct Switch: Equatable, Sendable {
        public internal(set) var resting = LIMIT, target = LIMIT, direction = -1
        public internal(set) var progress: Float = 0
        public internal(set) var dragging = false
        public init() {}

        public var atRest: Bool { !dragging && progress == 0 && target == resting }
        /// Where the running animation is heading: 0 back to resting, 1 on to the other.
        public var goal: Float { target == resting ? 0 : 1 }

        /// Jumps to rest on a reading (a restore, one reading only, reduced motion, hidden or detached).
        public mutating func rest(_ reading: Int) { resting = reading; target = reading; progress = 0; dragging = false }
        /// Ends any motion where it was heading.
        public mutating func settle() { rest(target) }

        /// A tap: from rest it heads to the other reading; mid-switch it turns back. Returns the chosen reading.
        @discardableResult public mutating func tap(_ rtl: Bool) -> Int {
            if dragging { return target }
            if progress == 0 && target == resting {
                direction = ChargeTimeReadings.tapDirection(resting, rtl)
                target = ChargeTimeReadings.other(resting)
            } else {
                target = target == resting ? ChargeTimeReadings.other(resting) : resting
            }
            return target
        }

        /// A sideways drag takes over: a switch still moving finishes first, so a drag always starts at rest.
        public mutating func startDrag() { settle(); dragging = true }

        /// dx as a share of the travel distance, signed by screen x; the outgoing reading follows the finger.
        public mutating func drag(_ share: Float) {
            if !dragging { return }
            if share != 0 { direction = share > 0 ? 1 : -1 }
            progress = ChargeTimeReadings.clamp(abs(share))
        }

        /// Lift: past COMPLETE_AT, or flung the way it was going, it completes; flung back or short, it returns. fling is
        /// the release velocity's sign along screen x (0 for none). Returns the chosen reading.
        @discardableResult public mutating func release(_ fling: Int) -> Int {
            if !dragging { return target }
            dragging = false
            let forward = fling == 0 ? progress >= ChargeTimeReadings.COMPLETE_AT : fling == direction && progress > 0
            target = forward ? ChargeTimeReadings.other(resting) : resting
            if progress == 0 { target = resting }
            return target
        }

        /// The scroll took the gesture or it was cancelled: back to where it started.
        public mutating func cancelDrag() { if dragging { dragging = false; target = resting } }

        /// One animation frame. Reaching the goal ends at rest; the other reading becomes the resting one.
        public mutating func step(_ next: Float) {
            if dragging { return }
            progress = ChargeTimeReadings.clamp(next)
            if target != resting && progress >= 1 { rest(target) } else if target == resting && progress <= 0 { rest(resting) }
        }
    }

    /// One touch on the tile, from its first contact to its lift or cancel. OWN began while the tile could switch; PLAIN
    /// began with one reading or while editing; DEAD was cut off by a reset of the tile while the finger was down and does
    /// nothing more until the next touch begins.
    public struct Touch: Equatable, Sendable {
        public static let NONE = 0, OWN = 1, PLAIN = 2, DEAD = 3
        public internal(set) var phase = NONE
        public init() {}

        /// The first contact: every touch starts fresh, whatever the last one left.
        public mutating func begin(_ switchable: Bool) { phase = switchable ? Self.OWN : Self.PLAIN }
        /// The lift or cancel, or a first contact nothing in the tile took.
        public mutating func end() { phase = Self.NONE }
        /// A reset with a finger down. True when it cut a touch: the caller drops its press and lets the parents go.
        @discardableResult public mutating func cut() -> Bool {
            if phase == Self.NONE || phase == Self.DEAD { return false }
            phase = Self.DEAD
            return true
        }
        /// Checked on each later event: a touch that began one way and can now switch the other way is cut.
        public func changed(_ switchable: Bool) -> Bool { phase == Self.OWN ? !switchable : phase == Self.PLAIN && switchable }
        public var own: Bool { phase == Self.OWN }
        public var dead: Bool { phase == Self.DEAD }
    }
}
