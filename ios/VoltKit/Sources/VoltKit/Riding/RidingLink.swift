// Port of RidingLink.java: whether a riding mode shows Home when Volt comes back on screen, because the scooter's
// connection was lost. Kinds of disconnect are told apart by what ended the link, never by timing; time away uses the
// monotonic clock.

public enum RidingLink {
    /// How long after leaving Volt's own pause still costs nothing.
    public static let PAUSE_GRACE_MS: Int64 = 120_000
    static let UP = 0, PAUSED = 1, LOST = 2

    /// Every way a link has ended in this process.
    public final class Log {
        private let process: Int64
        private var losses: Int64 = 0, pauses: Int64 = 0
        private var up = false, pausedDown = false
        public init(process: Int64) { self.process = process }

        /// The link as it is now. ownPause says a fall right now is Volt's own pause.
        public func observe(connected: Bool, ownPause: Bool) {
            if connected { pausedDown = false }
            else if up {
                if ownPause { pauses += 1; pausedDown = true } else { losses += 1; pausedDown = false }
            }
            up = connected
        }
        public func now() -> Now { Now(process: process, losses: losses, pauses: pauses, down: up ? UP : pausedDown ? PAUSED : LOST) }
    }

    /// One look at the Log.
    public struct Now: Sendable, Equatable {
        let process, losses, pauses: Int64
        let down: Int
        public var connected: Bool { down == UP }
        /// Down because Volt paused the link itself.
        public var paused: Bool { down == PAUSED }
    }

    /// What the link looked like when Volt went off screen, and when.
    public struct Leave: Sendable, Equatable {
        let process, losses, pauses, atMs: Int64
        let down: Int
        public init(_ now: Now, elapsedMs: Int64) { self.init(now.process, now.losses, now.pauses, now.down, elapsedMs) }
        private init(_ process: Int64, _ losses: Int64, _ pauses: Int64, _ down: Int, _ atMs: Int64) {
            self.process = process; self.losses = losses; self.pauses = pauses; self.down = down; self.atMs = atMs
        }
        /// For saved state.
        public func state() -> [Int64] { [process, losses, pauses, Int64(down), atMs] }
        /// Reads state() back; nil for anything state() can't have written.
        public static func of(_ state: [Int64]?) -> Leave? {
            guard let state, state.count == 5, state[3] >= Int64(UP), state[3] <= Int64(LOST), state[1] >= 0, state[2] >= 0, state[4] >= 0 else { return nil }
            return Leave(state[0], state[1], state[2], Int(state[3]), state[4])
        }
    }

    /// True when riding mode should show Home (see RidingLink.java).
    public static func lost(linkSeen: Bool, leave: Leave?, now: Now, recording: Bool, elapsedMs: Int64) -> Bool {
        guard linkSeen, let leave, !recording else { return false }
        if leave.process != now.process { return true }
        if leave.down == LOST || now.losses != leave.losses { return true }
        if leave.down != PAUSED && now.pauses == leave.pauses { return false }
        let away = elapsedMs - leave.atMs
        return away < 0 || away >= PAUSE_GRACE_MS
    }
}
