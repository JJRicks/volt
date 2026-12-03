// Android's OffReconnectHold: the scooters Volt stops reconnecting to by itself, out of sight, after a ride ended
// automatically with the scooter seen switched off on a live link. Released when the rider connects, Volt is opened
// again, or the scooter is seen pushing live data. Never applies while Volt is in sight. In this process only.

import Foundation

public final class OffReconnectHold: @unchecked Sendable {
    private var heldIds: [String] = []
    private let lock = NSLock()

    public init() {}

    /// Whether this automatic end pauses reconnects: rules 1 and 2 (lost while parked, or went quiet, the switched-off
    /// case included) on a scooter ScooterPowerState judges, seen off on a live link during this end.
    public static func pauses(_ stopReason: String?, judged: Bool, seenOff: Bool) -> Bool { seenOff && pauses(stopReason, judged: judged) }

    /// The stop's part: rules 1 and 2 on a judged scooter. Never the phone's own Bluetooth off, the no-motion rule, the
    /// rider's stop, or a scooter that is never judged.
    public static func pauses(_ stopReason: String?, judged: Bool) -> Bool {
        guard judged, let stopReason else { return false }
        if stopReason == RideStore.stopAutoParked { return true }
        return RideStore.isQuietStop(stopReason) && !stopReason.contains(";phone_bt=off")
    }

    public func hold(_ profileId: String?) {
        guard let profileId, !profileId.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        if !heldIds.contains(profileId) { heldIds.append(profileId) }
    }

    /// Whether a hold is recorded for this profile (in sight or not).
    public func held(_ profileId: String?) -> Bool {
        guard let profileId else { return false }
        lock.lock(); defer { lock.unlock() }
        return heldIds.contains(profileId)
    }

    /// Whether Volt holds automatic reconnects to this profile now: never while Volt is in sight.
    public func held(_ profileId: String?, visible: Bool) -> Bool { !visible && held(profileId) }

    /// When a hold starts out of sight: close an attempt whose link is open but not yet authenticated.
    public static func closesAttempt(gattOpen: Bool, authenticated: Bool) -> Bool { gattOpen && !authenticated }

    public enum Drop: Equatable, Sendable { case none, closeAttempt, stopWaiting }

    /// When a hold becomes active: close an attempt not yet authenticated, stop a waiting reconnect (disconnected, never
    /// left waiting with nothing scheduled), and leave an authenticated link, or one already idle, alone.
    public static func drop(gattOpen: Bool, authenticated: Bool, waiting: Bool) -> Drop {
        if gattOpen { return closesAttempt(gattOpen: true, authenticated: authenticated) ? .closeAttempt : .none }
        return waiting ? .stopWaiting : .none
    }

    /// The rider connected, or the scooter pushed: true when a hold ended.
    @discardableResult
    public func release(_ profileId: String?) -> Bool {
        guard let profileId else { return false }
        lock.lock(); defer { lock.unlock() }
        guard let i = heldIds.firstIndex(of: profileId) else { return false }
        heldIds.remove(at: i)
        return true
    }

    /// Volt opened again: true when any hold ended.
    @discardableResult
    public func releaseAll() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let any = !heldIds.isEmpty
        heldIds.removeAll()
        return any
    }
}
