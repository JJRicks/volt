// Release this scooter: OwnerRelease.java and ReleaseHolds.java. The scooter forgets its owner key (as after the
// official app's unbind). A fresh scooter takes the first owner key it hears, so a release that worked must end the link
// and remove the profile at once: a reconnect with that profile would claim it again. A status-0 reply or the scooter
// ending the link within QUICK_DROP_MS counts as released; any other ending after the frame went out keeps the profile
// but holds every automatic reconnect to it until the owner chooses Reconnect or the profile is gone. The holds are this
// phone's state (app_settings release_held and release_owed, which BackupRegistry excludes): a backup never exports
// them and a restore neither creates nor clears one. Pure: nothing here holds the session's writer, and VoltKit builds
// no release frame (ios/README.md). Parity: ios/Parity/setup-v1.json ("release").

public enum OwnerRelease {
    /// The gate's feature and the command log's key.
    public static let KEY = "owner_release"
    /// The command: Protocol.ownerRelease's 0x50 with data byte 1.
    public static let CMD = 0x50

    public enum Outcome: String, CaseIterable, Sendable {
        /// Status 0, or the scooter ended the link within QUICK_DROP_MS of the send: close the link, remove the profile.
        case RELEASED
        /// Another status: nothing changed, the profile stays.
        case REJECTED
        /// Sent, then no answer or another ending: the profile stays and no automatic reconnect until the owner chooses.
        case NOT_CONFIRMED
        /// Refused or cancelled before it was sent: nothing changed.
        case NOT_SENT
    }

    /// How long after the send a link the scooter ends still counts as its answer (the UT5 MAX: about 88 ms).
    public static let QUICK_DROP_MS: Int64 = 1000
    /// Android's GATT status for a supervision timeout: the link was lost, not ended.
    public static let LINK_LOST = 8
    /// Android's GATT status for a link this phone ended.
    public static let PHONE_ENDED = 22

    /// Offered only for an owner profile (role 0).
    public static func offered(role: Int) -> Bool { role == 0 }

    /// The scooter's reply: status 0 released it, anything else is a refusal.
    public static func reply(status: Int) -> Outcome { status == 0 ? .RELEASED : .REJECTED }

    /// A release that ended without the scooter's reply.
    public static func unanswered(sent: Bool) -> Outcome { sent ? .NOT_CONFIRMED : .NOT_SENT }

    /// A release whose link ended before any reply. Only the scooter ending the link (nativeDrop, this phone's
    /// Bluetooth still on, not a lost link or this phone's own close) within QUICK_DROP_MS of the send is RELEASED.
    /// `sentMs` and `dropMs` on one monotonic clock. On the iPhone, `nativeDrop` is CoreBluetooth reporting the
    /// peripheral disconnected with no cancel of ours, and `code` the GATT-equivalent status the connection maps.
    public static func afterDrop(sent: Bool, nativeDrop: Bool, adapterOn: Bool, code: Int, sentMs: Int64, dropMs: Int64) -> Outcome {
        if !sent { return .NOT_SENT }
        if !nativeDrop || !adapterOn || code == LINK_LOST || code == PHONE_ENDED { return .NOT_CONFIRMED }
        let after = dropMs &- sentMs
        return after >= 0 && after <= QUICK_DROP_MS ? .RELEASED : .NOT_CONFIRMED
    }

    /// Only a confirmed release removes the profile.
    public static func forgetsProfile(_ outcome: Outcome) -> Bool { outcome == .RELEASED }

    /// Only a release that went out unconfirmed holds the automatic reconnects.
    public static func holds(_ outcome: Outcome) -> Bool { outcome == .NOT_CONFIRMED }
}

/// The scooters whose release went out unconfirmed, per profile ID, kept on disk so that no automatic reconnect reaches
/// them after Volt ends. The connection asks `held` before every connection. A hold ends only when the owner chooses
/// Reconnect or its profile is gone; each hold also owes the owner one question (the release sheet).
public final class ReleaseHolds {
    /// The preference namespace and its two string-set keys, excluded from backups.
    public static let PREFERENCES = "app_settings", HELD = "release_held", OWED = "release_owed"

    /// Saves both sets (in order), synchronously enough that a process ending right after keeps them.
    public typealias Store = (_ held: [String], _ owed: [String]) -> Void

    private var heldIds: [String] = [], owedIds: [String] = []
    private let store: Store?

    /// The holds as last saved: nil reads as empty, and a question is owed only for a held profile.
    public init(savedHeld: [String]?, savedOwed: [String]?, store: Store?) {
        for id in savedHeld ?? [] where !id.isEmpty && !heldIds.contains(id) { heldIds.append(id) }
        for id in savedOwed ?? [] where heldIds.contains(id) && !owedIds.contains(id) { owedIds.append(id) }
        self.store = store
    }

    /// Whether My scooters shows a card's state line: the current card, and any card whose release is held.
    public static func cardLine(current: Bool, held: Bool) -> Bool { current || held }

    /// Whether Volt holds every automatic connection to this profile.
    public func held(_ profileId: String?) -> Bool {
        guard let profileId else { return false }
        return heldIds.contains(profileId)
    }

    /// A link ended (or the confirmation window passed) after a release frame for this profile went out unconfirmed.
    public func ended(_ profileId: String?, releaseSent: Bool) {
        guard releaseSent, let profileId, !profileId.isEmpty else { return }
        let a = add(&heldIds, profileId), b = add(&owedIds, profileId)
        if a || b { save() }
    }

    /// The connection's retry and its "reconnecting" wording: never after a sent release, nor for a held profile.
    public func retries(_ profileId: String?, releaseSent: Bool) -> Bool { !releaseSent && !held(profileId) }

    /// The first held profile still owed its question; holds whose profile no longer exists are dropped first.
    public func owed(_ profileIds: [String]?) -> String? {
        prune(profileIds)
        return owedIds.first
    }

    /// The owner closed the sheet or picked an action: the question is answered, the hold stays.
    public func asked(_ profileId: String?) {
        guard let profileId, let i = owedIds.firstIndex(of: profileId) else { return }
        owedIds.remove(at: i)
        save()
    }

    /// Reconnect chosen, or the profile forgotten or released: the hold and its question end.
    public func end(_ profileId: String?) {
        guard let profileId else { return }
        let a = remove(&heldIds, profileId), b = remove(&owedIds, profileId)
        if a || b { save() }
    }

    /// Drops holds whose profile no longer exists.
    public func prune(_ profileIds: [String]?) {
        let live = Set(profileIds ?? [])
        let before = heldIds.count + owedIds.count
        heldIds.removeAll { !live.contains($0) }
        owedIds.removeAll { !live.contains($0) }
        if heldIds.count + owedIds.count != before { save() }
    }

    /// The held profiles and owed questions, in the order they were added.
    public var snapshot: (held: [String], owed: [String]) { (heldIds, owedIds) }

    private func add(_ list: inout [String], _ id: String) -> Bool {
        if list.contains(id) { return false }
        list.append(id)
        return true
    }

    private func remove(_ list: inout [String], _ id: String) -> Bool {
        guard let i = list.firstIndex(of: id) else { return false }
        list.remove(at: i)
        return true
    }

    private func save() { store?(heldIds, owedIds) }
}
