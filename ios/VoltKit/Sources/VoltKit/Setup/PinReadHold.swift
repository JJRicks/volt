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
        /// The first PIN read whose answer may release it (Reads' sequence): the read on its way when it was tapped, else
        /// the next one sent. An answer to an earlier read never releases it (#964 review, finding 1).
        public let readSeq: Int64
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
    /// `readSeq`: the read it waits for (Change.readSeq).
    public mutating func hold(_ key: String, value: Int, generation: Int, nowMs: Int64, readSeq: Int64) -> Change {
        precondition(held == nil) // one change waits at most
        sequence += 1
        let change = Change(key: key, value: value, generation: generation, token: sequence, startedMs: nowMs, readSeq: readSeq)
        held = change
        return change
    }

    /// A fresh PIN read arrived on this link, answering read `answered` (Reads.reply): the change to run now (no longer
    /// waiting), else nil. Once only, and only by an answer to its own read or a later one.
    public mutating func release(generation: Int, answered: Int64) -> Change? {
        guard answeredBy(generation: generation, answered: answered) else { return nil }
        let change = held
        held = nil
        return change
    }

    /// Whether an answer to read `answered` on this link is the waiting change's own read (or a later one).
    public func answeredBy(generation: Int, answered: Int64) -> Bool {
        guard let held else { return false }
        return held.generation == generation && answered >= held.readSeq && held.readSeq > 0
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

    /// Which PIN read a 0x7a answer belongs to (#964 review, finding 1). The scooter's answers carry no number, so they are
    /// matched to Volt's reads in order: an answer belongs to the oldest read still open. A read that timed out stays open
    /// for lateMs, in case its answer comes late; an answer that belongs to it is ignored, so it can never release (or
    /// end) a change that waits for a newer read. If that late answer never comes (the read was lost), the newer read's
    /// answer is the one taken for it: the newer read then times out and its change ends unsent, saying so, never sent on
    /// the wrong answer. A read whose answer may have been taken that way leaves no late window of its own when it times
    /// out, so one lost read costs at most one retry. Pure. Each read carries its link (Session.generation): an answer on
    /// a new link never belongs to an old link's read, which is forgotten.
    public struct Reads: Sendable {
        /// How long after its timeout a read's late answer is still expected.
        public static let lateMs: Int64 = 6_000
        /// At most this many reads open; the oldest go first (a backstop; reads go one at a time).
        public static let maxOpen = 8
        /// An answer that belongs to a read that already timed out: ignored.
        public static let late: Int64 = -1
        /// An answer with no read open: no read of Volt's asked for it.
        public static let unasked: Int64 = 0

        private struct Read: Sendable {
            let seq: Int64
            let link: Int
            var timedOutMs: Int64 = -1
            var ambiguous = false
        }
        private var open: [Read] = []

        public init() {}

        /// Whether an answer is ignored: a late one, unless it is the acknowledged PIN write's own readback showing the
        /// scooter as asked (#991 review). After a read that timed out, the write's readback answer is taken for that
        /// read's late answer; ignoring it would report a change the scooter applied as not confirmed. Whichever read it
        /// answers, it shows the PIN as asked, so it confirms the write; it still releases no waiting change (answeredBy:
        /// late never does).
        public static func ignored(_ answered: Int64, ownReadback: Bool) -> Bool { answered == late && !ownReadback }

        /// A PIN read went out on this link with this sequence number (increasing).
        public mutating func sent(_ seq: Int64, link: Int) {
            while open.count >= Reads.maxOpen { open.removeFirst() }
            open.append(Read(seq: seq, link: link))
        }

        /// Read `seq` got no answer within its window. One whose answer may already have been taken leaves no late window.
        public mutating func timedOut(_ seq: Int64, nowMs: Int64) {
            guard let i = open.firstIndex(where: { $0.seq == seq && $0.timedOutMs < 0 }) else { return }
            if open[i].ambiguous { open.remove(at: i) } else { open[i].timedOutMs = nowMs }
        }

        /// An answer arrived on this link: the read it answers (its sequence), late for a read that already timed out, or
        /// unasked.
        public mutating func reply(nowMs: Int64, link: Int) -> Int64 {
            open.removeAll { $0.link != link || ($0.timedOutMs >= 0 && nowMs - $0.timedOutMs > Reads.lateMs) }
            guard !open.isEmpty else { return Reads.unasked }
            let read = open.removeFirst()
            if read.timedOutMs < 0 { return read.seq }
            // A late answer: the reads after it may have lost theirs to it if it was really lost.
            for i in open.indices { open[i].ambiguous = true }
            return Reads.late
        }
    }

    /// Security reads the PIN state itself when it opens (Android #991, PinReadHold.readOnOpen; the owner's Ultra X, Dec 8):
    /// once per visit and link, so its switch is usable at once. Never while simulating (a simulated session sends
    /// nothing), before the link is ready, on a shared scooter, on a model without the PIN read, while riding, when the
    /// state is already fresh, while a read is on its way, or while a change is in flight or waiting.
    public static func readOnOpen(simulating: Bool, ready: Bool, owner: Bool, offered: Bool, riding: Bool, fresh: Bool,
                                  reading: Bool, busy: Bool, readThisVisit: Bool) -> Bool {
        !simulating && ready && owner && offered && !riding && !fresh && !reading && !busy && !readThisVisit
    }

    /// Whether a fresh PIN read shows the PIN already as asked (on: 1, off: 0), so nothing is sent.
    public static func pinAlreadyInPlace(_ s: PinRules.PinState?, value: Int) -> Bool {
        guard let s, s.status == 0, let enabled = s.enabled else { return false }
        return enabled == (value == 1)
    }
}
