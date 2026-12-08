// Android's PinReadHold (2.0.8, docket item 5, #964): one tap for the PIN and proximity unlock switches. Turning the
// handlebar PIN on or off, and turning proximity unlock on, need a PIN read from the last 10 s (Session.pinFresh). When
// the read is older, the session starts the read and remembers the change here; when the read comes back fresh, the
// change runs through every usual check again (the gate, proximity first, already set, the frame builders) and only
// then goes out.
//
// Pure, so the package tests cover the rules. Nothing here writes. At most one change waits; it is released once, by a
// fresh read on the link it was tapped on, and every other way a wait ends drops it with nothing sent.

import Foundation

public struct PinReadHold: Sendable {
    public static let pin = "pin"

    /// What a tap on either switch does.
    public enum Tap: Equatable, Sendable {
        /// Nothing waiting and the PIN state needs no read: the change's usual checks run now.
        case now
        /// The PIN state is stale (or a read is on its way): remember the change and read; a read on its way counts.
        case hold
        /// The same switch again while its change waits: the change is dropped and nothing is sent.
        case cancel
        /// The other switch while a change waits: refused with the usual "wait" words; the waiting change stays.
        case wait
        /// The change released by a fresh read, and the read is still not fresh: never trusted, never held again.
        case stale
    }

    /// How a wait ended without a write.
    public enum End: String, Equatable, Sendable {
        /// The scooter answered the read with an error, or an answer that doesn't parse.
        case readFailed = "read_failed"
        /// No answer within the read's own window.
        case readTimedOut = "read_timed_out"
        /// The backstop: the read never went out or never ended (expiryMs).
        case expired
        /// The same switch tapped again.
        case secondTap = "second_tap"
        /// The link closed: a disconnect, a drop, Bluetooth off, a pause or another scooter.
        case disconnected
        /// The Security page closed, or Volt left the screen.
        case pageLeft = "page_left"
    }

    /// The backstop's wait: the read's own 4.5 s answer window plus room for the queue ahead of it. The read's timeout
    /// normally ends the wait first; this one ends a wait whose read never went out.
    public static let expiryMs: Int64 = 8_000

    /// The remembered change.
    public struct Change: Equatable, Sendable {
        public let key: String
        public let value: Int
        /// The link it was tapped on (Session.generation): a read on another link never releases it.
        public let generation: Int
        /// Identifies this change for its backstop.
        public let token: Int64
        /// When it was tapped (the session's clock).
        public let startedMs: Int64
    }

    private var held: Change?
    private var sequence: Int64 = 0

    public init() {}

    /// The waiting change's key ("pin" or "proximity_key"), or nil.
    public var key: String? { held?.key }
    /// When the waiting change was tapped, or 0.
    public var sinceMs: Int64 { held?.startedMs ?? 0 }

    /// A tap on a switch. `needsRead`: the PIN state is not fresh or a PIN read is on its way (a proximity off never
    /// needs one: ProximityFollowUp.pinReadFirst). `resumed`: this is the change a fresh read just released (release).
    public func tap(_ key: String, needsRead: Bool, resumed: Bool) -> Tap {
        if resumed { return needsRead ? .stale : .now }
        if let held { return held.key == key ? .cancel : .wait }
        return needsRead ? .hold : .now
    }

    /// Remembers the change (only after tap said hold); the session reads the PIN state unless a read is on its way.
    public mutating func hold(_ key: String, value: Int, generation: Int, nowMs: Int64) -> Change {
        precondition(held == nil, "one change waits at most")
        sequence += 1
        let change = Change(key: key, value: value, generation: generation, token: sequence, startedMs: nowMs)
        held = change
        return change
    }

    /// A fresh PIN read arrived on this link: the change to run now (no longer waiting), else nil. Once only.
    public mutating func release(generation: Int) -> Change? {
        guard let held, held.generation == generation else { return nil }
        self.held = nil
        return held
    }

    /// The wait ends with nothing sent: the dropped change (to say why), else nil.
    public mutating func drop() -> Change? {
        let change = held
        held = nil
        return change
    }

    /// Whether this change (by its token) is still the one waiting.
    public func waiting(_ token: Int64) -> Bool { held?.token == token }

    /// The backstop for one change: drops it only while it is still the one waiting.
    public mutating func expire(_ token: Int64) -> Change? { waiting(token) ? drop() : nil }

    /// Whether a fresh PIN read shows the PIN already as asked (on: 1, off: 0), so nothing is sent.
    public static func pinAlreadyInPlace(_ s: PinRules.PinState?, value: Int) -> Bool {
        guard let s, s.status == 0, let enabled = s.enabled else { return false }
        return enabled == (value == 1)
    }
}
