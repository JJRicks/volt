// Ported from Volt's src/com/jjricks/volt/LockTapQueue.java: the rider's lock tap once a connection is ready. The
// switch shows the requested side at once; the command waits up to HOLD_MS for the scooter to accept writes (its first
// motion report, a write already in flight), then goes out once. It is never sent after the hold has run out, and the
// scooter's readback decides. Riding mode's stopped-only taps are ported with it. Clocks are the caller's (elapsed ms),
// so nothing here depends on real time. Parity: ios/Parity/home-v1.json ("lockTaps").

import Foundation

public final class LockTapQueue {
    public enum Action: String, Sendable { case none = "NONE", send = "SEND", revert = "REVERT", hold = "HOLD" }
    public enum Gate: String, Sendable { case open = "OPEN", wait = "WAIT", refuse = "REFUSE" }
    /// Why the last request was put back.
    public enum Failure: String, Sendable { case connectionLost = "CONNECTION_LOST", notConfirmed = "NOT_CONFIRMED", notReady = "NOT_READY", refused = "REFUSED" }

    public static let holdMs: Int64 = 5000

    private var target: Bool?
    private var requested: Int64 = 0
    private var sentFlag = false
    private var sendingFlag = false
    private var stoppedOnlyFlag = false
    /// iPhone only (#878 r1): the latest end seen of range following's write this tap waits behind (0: none).
    private var heldUntil: Int64 = 0
    /// The reason to show: one of Android's lock messages (by kind), or a gate's own words (refused).
    private var failure: (Failure, String?)?

    public init() {}

    /// A tap toward target; a tap back to the confirmed side cancels a waiting one. False when nothing changes.
    @discardableResult
    public func request(confirmed: Bool?, target: Bool, now: Int64, stoppedOnly: Bool = false) -> Bool {
        guard let confirmed else { return false }
        if sentFlag { return false }
        if self.target == nil && confirmed == target { return false }
        if self.target != nil && confirmed == target { clear(); return true }
        self.target = target; requested = now; failure = nil; stoppedOnlyFlag = stoppedOnly
        return true
    }

    public func shown(_ confirmed: Bool?) -> Bool? { target ?? confirmed }
    public var waiting: Bool { target != nil }
    public var stoppedOnly: Bool { stoppedOnlyFlag }
    public var requestedTarget: Bool? { target }
    public var requestedAt: Int64 { target == nil ? 0 : requested }

    public func sent() { sentFlag = true }
    /// The waiting tap has gone out (Android's isSent()): a tap does nothing until the readback settles it.
    public var isSent: Bool { sentFlag }
    public func sending(_ inside: Bool) { sendingFlag = inside }
    public func refused() { clear() }

    public static func gate(availableOnceIdle: Bool, reasonOnceIdle: CapabilityResolver.Reason, switchedOff: Bool = false,
                            otherWritePending: Bool) -> Gate {
        if !availableOnceIdle && switchedOff { return .refuse }
        if availableOnceIdle { return otherWritePending ? .wait : .open }
        return reasonOnceIdle == .statusStale || reasonOnceIdle == .noMotionReport ? .wait : .refuse
    }

    /// A hard refusal while another write is in flight: put the switch back now, with the gate's reason.
    public func reject(_ why: String?) -> Action { target == nil || sentFlag ? .none : revert(.refused, why) }

    public func stoppedGateClosed(stopped: Bool, _ why: String?) -> Action { !stoppedOnlyFlag || stopped ? .none : reject(why) }

    public func untilStill(now: Int64, still: Bool, _ why: String?) -> Action {
        if target == nil || !stoppedOnlyFlag || sentFlag || sendingFlag || still { return .none }
        // Rolling again: no longer ready, so a range write's end taken earlier holds it no more (iPhone only, #914 r2);
        // a later stop inside HOLD_MS may take it again, one first seen after expires at step.
        heldUntil = 0
        return now - requested > LockTapQueue.holdMs ? revert(.refused, why) : .hold
    }

    /// One look at the connection: what to do with a waiting or sent tap. lockPending: this lock change in flight.
    /// holdUntil (iPhone only, #878 r1): the tap waits behind range following's write, which can take up to its change
    /// timeout (Session.automaticWriteEndsMs, beyond HOLD_MS). It only delays the send: a tap that reached this look
    /// within HOLD_MS waits on until that write ends; the HOLD_MS deadline itself (riding mode's stop included) stays
    /// Android's. nil adds nothing, so Android's hold is unchanged wherever no such write is out.
    public func step(now: Int64, ready: Bool, confirmed: Bool?, lockPending: Bool, gate: Gate, holdUntil: Int64? = nil) -> Action {
        guard let target, !sendingFlag else { return .none }
        if !ready { return revert(.connectionLost, nil) }
        if target == confirmed { clear(); return .none }
        if sentFlag { return lockPending ? .none : revert(.notConfirmed, nil) }
        // Taken only inside the tap's own HOLD_MS (#914 r1): a tap otherwise ready to go in time (riding mode's past its
        // complete stop) waits on for that write; one that reaches this look later expires as on Android, write or not.
        // Kept once taken, so the tap still goes at the look that finds the write ended (it reports no end by then).
        if let holdUntil, now - requested <= LockTapQueue.holdMs { heldUntil = max(heldUntil, holdUntil) }
        // Expiry comes before any gate: a tap is never sent late (on the iPhone, never after range following's write's
        // own end either: at most its 6.5 s change timeout after the tap).
        if now - requested > LockTapQueue.holdMs && now > heldUntil { return revert(.notReady, nil) }
        return gate == .wait ? .none : .send
    }

    /// The kind of the waiting reason, without taking it.
    public var failureKind: Failure? { failure?.0 }

    /// Why the last request was put back, once, in the app's language; nil when nothing to say.
    public func takeFailure() -> String? {
        guard let f = failure else { return nil }
        failure = nil
        switch f.0 {
        case .connectionLost: return TextCatalog.string("ble_lock_connection_lost")
        case .notConfirmed: return TextCatalog.string("ble_lock_not_confirmed")
        case .notReady: return TextCatalog.string("ble_lock_not_ready")
        case .refused: return f.1
        }
    }

    /// A refusal with no reason leaves nothing to say (Java's null failure).
    private func revert(_ kind: Failure, _ why: String?) -> Action {
        clear(); failure = kind == .refused && why == nil ? nil : (kind, why); return .revert
    }

    private func clear() { target = nil; sentFlag = false; sendingFlag = false; stoppedOnlyFlag = false; requested = 0; heldUntil = 0 }
}
