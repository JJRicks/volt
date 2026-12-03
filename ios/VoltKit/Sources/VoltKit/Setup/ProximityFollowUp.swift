// Proximity unlock follow-ups that never write to the scooter: ProximityFollowUp.java. Some scooters restart Bluetooth
// right after a 0x61 proximity change, so a change that was sent when the link dropped is never "cancelled": a Recheck
// remembers the value sent, for this scooter only and for RECHECK_WINDOW_MS (monotonic), and the first status read after
// the automatic reconnect (offset 13, bit 0) confirms it or not. Volt never undoes proximity by itself.
//
// Android builds the row results and notices here in English (BleController's evidence; ConnectionText maps the drop
// notices to the catalog). The iPhone returns what was meant, as cases: the drop notices name their catalog keys
// (ble_drop_*); the rest have no catalog text yet (Android shows them in English) and are the screens' to word.
// Parity: ios/Parity/setup-v1.json ("proximity").

public enum ProximityFollowUp {
    public static let KEY = "proximity_key"
    /// How long a recheck waits for the reconnect: the 1, 2, 4, 8 and 16 s retries and an 18 s connect timeout fit.
    public static let RECHECK_WINDOW_MS: Int64 = 60_000

    public enum Verdict: String, CaseIterable, Sendable {
        /// The first status read after the reconnect shows the value sent.
        case CONFIRMED
        /// It shows the other value.
        case NOT_CONFIRMED
        /// The scooter reconnected, but its status does not report proximity unlock.
        case UNREADABLE
        /// No reconnect within RECHECK_WINDOW_MS.
        case EXPIRED
        /// The reconnect reached another scooter: the marker is dropped, never applied there.
        case OTHER_SCOOTER
        /// Volt stopped connecting before it could check.
        case ABANDONED
    }

    /// The control's row result for a verdict (Java's result()).
    public enum Result: Equatable, Sendable {
        case confirmedAfterReconnect
        /// After reconnecting the scooter reads this value (1 on, 0 off).
        case readsOther(value: Int)
        case reconnectedWithoutReport
        case didNotReconnectInTime
        case disconnectedBeforeCheck
    }

    /// The short notice for a verdict (Java's notice()).
    public enum Notice: Equatable, Sendable {
        /// "Proximity unlock on/off, confirmed."
        case confirmed(on: Bool)
        case notConfirmed
    }

    /// The command log's second event (CommandLog.Outcome) for a verdict.
    public enum Readback: String, Sendable { case READBACK_SAME, READBACK_OTHER }

    /// The expected value of a proximity change whose link dropped before it was confirmed.
    public final class Recheck {
        public let profileId: String, serial: String
        /// The admitted request (Java's MutationGate.Request), carried only for the command log.
        public let request: MutationGate.Request
        public let target: Int
        public let ack: Bool
        /// Monotonic times: when the write went out and when the link dropped.
        public let sentMs: Int64, droppedMs: Int64
        /// The pending change's completion, carried across the reconnect so it fires once, truthfully.
        public var completion: ((Bool) -> Void)?

        init(profileId: String, serial: String?, request: MutationGate.Request, target: Int, ack: Bool, sentMs: Int64,
             droppedMs: Int64, completion: ((Bool) -> Void)?) {
            self.profileId = profileId
            self.serial = serial ?? ""
            self.request = request
            self.target = target
            self.ack = ack
            self.sentMs = sentMs
            self.droppedMs = droppedMs
            self.completion = completion
        }

        public func expired(nowMs: Int64) -> Bool { nowMs < droppedMs || nowMs &- droppedMs > RECHECK_WINDOW_MS }

        /// The first status read after the reconnect: the scooter now connected (serial verified) and its proximity bit,
        /// or nil when its status does not report it.
        public func judge(profileId: String?, serial: String?, read: Int?, nowMs: Int64) -> Verdict {
            guard let profileId, profileId == self.profileId else { return .OTHER_SCOOTER }
            if !self.serial.isEmpty, let serial, !serial.isEmpty, serial != self.serial { return .OTHER_SCOOTER }
            if expired(nowMs: nowMs) { return .EXPIRED }
            guard let read else { return .UNREADABLE }
            return read == target ? .CONFIRMED : .NOT_CONFIRMED
        }

        /// The row result for a verdict; nil for another scooter (its results are already cleared).
        public func result(_ v: Verdict, read: Int?) -> Result? {
            switch v {
            case .CONFIRMED: return .confirmedAfterReconnect
            case .NOT_CONFIRMED: return .readsOther(value: read ?? 1 - target)
            case .UNREADABLE: return .reconnectedWithoutReport
            case .EXPIRED: return .didNotReconnectInTime
            case .ABANDONED: return .disconnectedBeforeCheck
            case .OTHER_SCOOTER: return nil
            }
        }

        /// The short notice for a verdict, or nil to stay quiet.
        public func notice(_ v: Verdict) -> Notice? {
            switch v {
            case .CONFIRMED: return .confirmed(on: target == 1)
            case .NOT_CONFIRMED, .UNREADABLE, .EXPIRED: return .notConfirmed
            default: return nil
            }
        }

        /// The command log's second event for this change, or nil: only a readback adds evidence.
        public func outcome(_ v: Verdict) -> Readback? {
            v == .CONFIRMED ? .READBACK_SAME : v == .NOT_CONFIRMED ? .READBACK_OTHER : nil
        }

        public func success(_ v: Verdict) -> Bool { v == .CONFIRMED }
    }

    /// A link drop with this change pending: a Recheck when it was a sent, non-guided proximity change and Volt is about
    /// to reconnect to the same scooter; otherwise nil.
    public static func afterDrop(key: String?, sent: Bool, guided: Bool, reconnect: Bool, profileId: String?, serial: String?,
                                 request: MutationGate.Request?, target: Int, ack: Bool, sentMs: Int64, nowMs: Int64,
                                 completion: ((Bool) -> Void)?) -> Recheck? {
        guard key == KEY, sent, !guided, reconnect, let profileId, !profileId.isEmpty, let request else { return nil }
        return Recheck(profileId: profileId, serial: serial, request: request, target: target, ack: ack, sentMs: sentMs,
                       droppedMs: nowMs, completion: completion)
    }

    /// A sent, non-guided proximity change: a drop never makes it "cancelled".
    public static func unconfirmedOnDrop(key: String?, sent: Bool, guided: Bool) -> Bool { key == KEY && sent && !guided }

    /// The control's row result when the link closes with a change pending.
    public enum Closed: String, CaseIterable, Sendable {
        /// "Cancelled before sending" (ble_result_cancelled).
        case cancelledBeforeSending
        /// "Cancelled after disconnection".
        case cancelledAfterDisconnection
        /// RECONNECTING_RESULT.
        case reconnecting
        /// RECONNECTING_NATIVE_RESULT: the scooter may have restarted Bluetooth.
        case reconnectingNative
        /// NOT_CHECKED_RESULT: disconnected before the scooter could be checked.
        case notChecked
    }

    public static func closedResult(key: String?, sent: Bool, guided: Bool, reconnecting: Bool, nativeDrop: Bool) -> Closed {
        if !sent { return .cancelledBeforeSending }
        if !unconfirmedOnDrop(key: key, sent: sent, guided: guided) { return .cancelledAfterDisconnection }
        if reconnecting { return nativeDrop ? .reconnectingNative : .reconnecting }
        return .notChecked
    }

    /// A drop's notice: the drop's own words (`text`, which the connection gives) in one of ConnectionText's forms.
    public struct DropNotice: Equatable, Sendable {
        public enum Form: String, CaseIterable, Sendable {
            case plain, retrying, changeCancelled, notConfirmed, reconnecting, native

            /// The catalog key around the drop's text (nil: the text alone).
            public var textKey: String? {
                switch self {
                case .plain: return nil
                case .retrying: return "ble_drop_retrying"
                case .changeCancelled: return "ble_drop_change_cancelled"
                case .notConfirmed: return "ble_drop_not_confirmed"
                case .reconnecting: return "ble_drop_reconnecting"
                case .native: return "ble_drop_native"
                }
            }
        }

        public let form: Form
        /// The drop's own words (unused by `native`, whose sentence is whole).
        public let text: String
    }

    public static func dropNotice(text: String, pending: Bool, key: String?, sent: Bool, guided: Bool, reconnecting: Bool,
                                  nativeDrop: Bool, retrying: Bool) -> DropNotice {
        if pending && unconfirmedOnDrop(key: key, sent: sent, guided: guided) {
            if reconnecting { return DropNotice(form: nativeDrop ? .native : .reconnecting, text: text) }
            return DropNotice(form: .notConfirmed, text: text)
        }
        return DropNotice(form: pending ? .changeCancelled : retrying ? .retrying : .plain, text: text)
    }

    /// Only turning proximity on waits for a fresh PIN read; turning it off is sent as soon as it is admitted.
    public static func pinReadFirst(value: Int, pinFresh: Bool) -> Bool { value == 1 && !pinFresh }

    /// The plain line under the Proximity unlock row.
    public enum Note: String, CaseIterable, Sendable {
        /// RECONNECTING_NOTE.
        case reconnecting
        /// NOT_PAIRED_NOTE.
        case notPaired
        /// PAIRING_ENDED_NOTE.
        case pairingEnded
        /// PAIRING_INACTIVE (pairingEndedNotice only).
        case pairingInactive
    }

    /// Shown only while connected as the owner with a fresh reading, since pairing is unknown while disconnected.
    public static func sectionNote(owner: Bool, ready: Bool, proximity: Int?, paired: Bool, rechecking: Bool, pairingEnded: Bool) -> Note? {
        if rechecking { return .reconnecting }
        guard owner, ready, proximity == 1, !paired else { return nil }
        return pairingEnded ? .pairingEnded : .notPaired
    }

    /// The proximity switch: turning it off never needs the pairing (or the PIN); turning it on needs both.
    public static func switchEnabled(owner: Bool, busy: Bool, proximity: Int?, paired: Bool, pinOn: Bool) -> Bool {
        guard owner, !busy, let proximity else { return false }
        return proximity == 1 || (paired && pinOn)
    }

    /// Pair this phone: after the PIN step, or whenever proximity reads on without a pairing.
    public static func pairEnabled(owner: Bool, busy: Bool, paired: Bool, pinOn: Bool, proximity: Int?) -> Bool {
        owner && !busy && !paired && (pinOn || proximity == 1)
    }

    /// The bond ended without pairing: what to say. Never a write.
    public static func pairingEndedNotice(attempted: Bool, proximity: Int?) -> Note {
        attempted && proximity == 1 ? .pairingEnded : .pairingInactive
    }

    /// The phone paired: true for "Phone paired. Proximity unlock is on.", false for "… You can now enable proximity unlock."
    public static func pairedNoticeSaysOn(proximity: Int?) -> Bool { proximity == 1 }
}
