// Find it nearby: FindNearby.java. Looking for a saved scooter at a new Bluetooth address (after a repair, say). Volt
// otherwise connects only to the saved address. The find sheet lists the scooters nearby; the owner picks one, confirms,
// and only then is the profile's own key sent to it. Only the serial check after the owner check (0x74, equal to the
// saved, non-empty serial) lets the new address be saved; anything else changes nothing. Pure rules: the scan, the
// connection and the saving are the app's. On the iPhone "address" is the advertised hardware address
// (HardwareAddress.text) where Android has the MAC. Parity: ios/Parity/setup-v1.json ("findNearby").

public enum FindNearby {
    /// Consecutive timeouts at the saved address before Home offers Find it nearby.
    public static let TIMEOUTS = 2

    /// A profile can be found at a new address only with a saved address to move from and a saved serial to prove it.
    public static func eligible(savedMac: String?, savedSerial: String?) -> Bool {
        !(savedMac ?? "").isEmpty && !(savedSerial ?? "").isEmpty
    }

    /// Home's Find it nearby button (entry A).
    public static func offerHome(savedMac: String?, savedSerial: String?, wanted: Bool, stuck: Bool, connected: Bool,
                                 simulating: Bool, recording: Bool, pending: Bool) -> Bool {
        eligible(savedMac: savedMac, savedSerial: savedSerial) && wanted && stuck && !connected && !simulating && !recording && !pending
    }

    /// My scooters' Find at a new address (entry B).
    public static func offerRow(savedMac: String?, savedSerial: String?) -> Bool {
        eligible(savedMac: savedMac, savedSerial: savedSerial)
    }

    /// The link failure reasons the tally reads (ConnectionEventLog.Reason's; every other reason is `other`).
    public enum Reason: String, CaseIterable, Sendable {
        case CONNECT_TIMEOUT, CONNECT_FAILED, NATIVE_DISCONNECT, other = "OTHER"
    }

    /// Whether a failure is a failed attempt for the tally: a connect timeout, a failed connect, or a native disconnect
    /// before the link ever came up.
    public static func counts(_ reason: Reason, neverConnected: Bool) -> Bool {
        reason == .CONNECT_TIMEOUT || reason == .CONNECT_FAILED || (reason == .NATIVE_DISCONNECT && neverConnected)
    }

    /// Consecutive failed attempts at one profile's saved address, in memory only, and the Home stay's own count.
    public struct Timeouts: Equatable, Sendable {
        private var profileId = ""
        private var count = 0
        private var home = false
        private var stay: Int64 = 0, attemptStay: Int64 = -1
        private var homeCount = 0

        public init() {}

        /// A connection attempt for this profile: another profile than the tally's starts it again.
        public mutating func attempt(_ id: String?) {
            if !same(id) { start(id) }
            attemptStay = home ? stay : -1
        }

        /// The active profile is `id`: when it changed, the tally starts again for it.
        public mutating func active(_ id: String?) { if !same(id) { start(id) } }

        /// Home is (true) or is no longer (false) the page shown with Volt in front. A change starts a new stay.
        public mutating func home(_ shown: Bool) {
            if shown == home { return }
            home = shown
            stay += 1
            homeCount = 0
            attemptStay = -1
        }

        /// A link failed: counts only an attempt at the profile's saved address that `counts` counts.
        public mutating func failed(_ id: String?, attemptMac: String?, savedMac: String?, reason: Reason, neverConnected: Bool) {
            guard FindNearby.counts(reason, neverConnected: neverConnected) else { return }
            guard let savedMac, !savedMac.isEmpty, let attemptMac, sameAddress(savedMac, attemptMac) else { return }
            if !same(id) { start(id) }
            count += 1
            if home && attemptStay == stay { homeCount += 1 }
            attemptStay = -1
        }

        /// The link reached ready: the tally starts again.
        public mutating func connected() {
            count = 0
            homeCount = 0
        }

        public func count(_ id: String?) -> Int { same(id) ? count : 0 }
        public func homeCount(_ id: String?) -> Int { home && same(id) ? homeCount : 0 }
        public func stuck(_ id: String?) -> Bool { count(id) >= TIMEOUTS }
        public func stuckOnHome(_ id: String?) -> Bool { homeCount(id) >= TIMEOUTS }

        private mutating func start(_ id: String?) {
            profileId = id ?? ""
            count = 0
            homeCount = 0
            attemptStay = -1
        }

        private func same(_ id: String?) -> Bool {
            guard let id, !id.isEmpty else { return false }
            return id == profileId
        }
    }

    /// Two address texts name the same scooter: Android's equalsIgnoreCase, and on the iPhone also the same six bytes in
    /// the other order (HardwareAddress.matches), since the advertised byte order isn't confirmed on hardware yet.
    public static func sameAddress(_ a: String, _ b: String) -> Bool {
        if JavaText.equalsIgnoreCase(a, b) { return true }
        guard let x = HardwareAddress(text: a), let y = HardwareAddress(text: b) else { return false }
        return x.matches(y)
    }

    // MARK: the ordinary scanner

    /// Whether the ordinary scan sheet may connect straight to `picked`: no saved address yet, or the saved address.
    public static func ordinaryConnect(savedMac: String?, picked: String?) -> Bool {
        guard let savedMac, !savedMac.isEmpty else { return true }
        guard let picked else { return false }
        return sameAddress(savedMac, picked)
    }

    /// A connection to a scanned address: the ordinary rule, or a confirmed find for exactly that address.
    public static func mayConnect(savedMac: String?, picked: String?, confirmedFind: String?) -> Bool {
        if ordinaryConnect(savedMac: savedMac, picked: picked) { return true }
        guard let picked, !picked.isEmpty else { return false }
        return picked == confirmedFind
    }

    // MARK: the find's verdict

    /// A whole 0x74 reply: the status byte and the 17-character serial.
    public static let SERIAL_REPLY = 18

    /// A serial reply that proves nothing: an error status, or fewer bytes than a whole serial.
    public static func serialUnreadable(error: Int, dataLength: Int) -> Bool { error != 0 || dataLength < SERIAL_REPLY }

    /// What a pick in the find sheet does.
    public enum Step: String, CaseIterable, Sendable {
        /// Send nothing: the profile can't be found, or the address is another profile's scooter.
        case REFUSE
        /// The saved address itself: an ordinary connection.
        case CONNECT
        /// Another address, not confirmed yet: ask first, send nothing.
        case ASK
        /// Another address, confirmed: connect to it in find mode (its serial must match the saved one).
        case FIND
    }

    public static func pick(savedMac: String?, savedSerial: String?, picked: String?, savedElsewhere: Bool, confirmed: Bool) -> Step {
        guard eligible(savedMac: savedMac, savedSerial: savedSerial), let savedMac, let picked, !picked.isEmpty, !savedElsewhere else {
            return .REFUSE
        }
        if sameAddress(savedMac, picked) { return .CONNECT }
        return confirmed ? .FIND : .ASK
    }

    /// The 0x74 serial a find connection read, against the profile's saved serial.
    public enum Serial: String, CaseIterable, Sendable {
        /// The same scooter: the new address may be saved.
        case MATCH
        /// Another scooter: refused, nothing saved, no retry.
        case MISMATCH
        /// No saved serial to compare with: refused like a mismatch.
        case NO_SAVED_SERIAL
    }

    public static func serial(saved: String?, received: String?) -> Serial {
        guard let saved, !saved.isEmpty else { return .NO_SAVED_SERIAL }
        return saved == received ? .MATCH : .MISMATCH
    }

    // MARK: a find, from pick to saved address

    /// The owner check on a find's link: refused, passed with the link ending before a serial reply, or passed.
    public enum OwnerCheck: Int, CaseIterable, Sendable { case refused = 0, passedLinkEnded = 1, passed = 2 }

    /// How a find ends, as BleController composes the rules (findAt, findSerialRefused, findUnchecked, remember()).
    public enum Outcome: String, CaseIterable, Sendable {
        /// Nothing sent: the pick was refused.
        case REFUSE
        /// Nothing sent yet: the owner is asked to confirm.
        case ASK
        /// The saved address: an ordinary connection, nothing new to save.
        case ORDINARY
        /// The scooter refused the owner key: nothing saved.
        case OWNER_REFUSED
        /// No serial to judge (the link ended first, or the reply was unreadable): nothing saved, back to the saved address.
        case UNCHECKED
        /// The saved serial: the new address is saved.
        case MATCH
        /// Another serial: refused, nothing saved, no retry.
        case MISMATCH
        /// No saved serial (never reached: find mode needs one).
        case NO_SAVED_SERIAL
        /// The serial matched, but another saved scooter has this address or serial (remember()'s hardwareMatch): the
        /// link ends, nothing saved.
        case OTHER_SAVED
    }

    public struct Find: Equatable, Sendable {
        public let step: Step
        /// The profile's own key goes to the picked address (only CONNECT and FIND, after the confirmation).
        public let sendsKey: Bool
        /// The serial as read from the 0x74 reply, when there was a readable one.
        public let received: String?
        public let outcome: Outcome
        /// The one case that lets the new address be saved: a confirmed find whose serial matched.
        public let savesAddress: Bool
    }

    /// The serial BleController reads from a 0x74 reply's data (status first): bytes 1 to 17 as US-ASCII (a byte above
    /// 0x7F reads as U+FFFD), NULs removed, then String.trim().
    public static func receivedSerial(_ data: [UInt8]) -> String {
        guard data.count > 1 else { return "" }
        var units: [UInt16] = []
        for b in data[1..<min(18, data.count)] where b != 0 { units.append(b < 0x80 ? UInt16(b) : 0xFFFD) }
        return JavaChars.string(JavaChars.trim(units[...])[...])
    }

    /// A find from the pick to whether the new address is saved. `serialReply` is the 0x74 reply's data (status
    /// first), nil when none came. As BleController.remember(), a matching serial saves the address only once
    /// `statusRead` (the link's settings read arrived, so it is ready) and when `otherSaved` is false (no other saved
    /// scooter has this address or serial: hardwareMatch).
    public static func findOutcome(savedMac: String?, savedSerial: String?, picked: String?, savedElsewhere: Bool, confirmed: Bool,
                                   ownerCheck: OwnerCheck, serialReply: [UInt8]?, statusRead: Bool, otherSaved: Bool) -> Find {
        let step = pick(savedMac: savedMac, savedSerial: savedSerial, picked: picked, savedElsewhere: savedElsewhere, confirmed: confirmed)
        switch step {
        case .REFUSE: return Find(step: step, sendsKey: false, received: nil, outcome: .REFUSE, savesAddress: false)
        case .ASK: return Find(step: step, sendsKey: false, received: nil, outcome: .ASK, savesAddress: false)
        case .CONNECT: return Find(step: step, sendsKey: true, received: nil, outcome: .ORDINARY, savesAddress: false)
        case .FIND: break
        }
        if ownerCheck == .refused { return Find(step: step, sendsKey: true, received: nil, outcome: .OWNER_REFUSED, savesAddress: false) }
        guard ownerCheck == .passed, let reply = serialReply, !reply.isEmpty,
              !serialUnreadable(error: Int(reply[0]), dataLength: reply.count) else {
            return Find(step: step, sendsKey: true, received: nil, outcome: .UNCHECKED, savesAddress: false)
        }
        let received = receivedSerial(reply)
        let verdict = serial(saved: savedSerial, received: received)
        if verdict == .MATCH && otherSaved {
            return Find(step: step, sendsKey: true, received: received, outcome: .OTHER_SAVED, savesAddress: false)
        }
        let outcome: Outcome = verdict == .MATCH ? .MATCH : verdict == .MISMATCH ? .MISMATCH : .NO_SAVED_SERIAL
        return Find(step: step, sendsKey: true, received: received, outcome: outcome, savesAddress: verdict == .MATCH && statusRead)
    }

    // MARK: the sheet

    /// One scooter the find scan heard.
    public struct Heard: Equatable, Sendable {
        public let mac: String?
        public let rssi: Int
        /// Its advertised model ID, or nil when its advertisement carries none.
        public let pid: String?
        /// Saved under another profile: shown, but it can't be picked.
        public let savedElsewhere: Bool

        public init(mac: String?, rssi: Int, pid: String?, savedElsewhere: Bool) {
            self.mac = mac
            self.rssi = rssi
            self.pid = pid
            self.savedElsewhere = savedElsewhere
        }
    }

    /// What the find sheet shows.
    public struct Sheet: Equatable, Sendable {
        /// Closest first; the saved address, if heard, is among them.
        public let shown: [Heard]
        /// Scooters heard whose advertised model differs from the profile's known model.
        public let hidden: Int
        /// The saved address, when it was heard (it starts selected), else nil.
        public let preselected: String?
    }

    /// The model ID the sheet filters on: a manufacturer-data ID (marker 0 or more); Android's fallback bytes (marker
    /// -1) are unknown. iOS always reads the manufacturer data, so its marker is never -1.
    public static func modelId(_ pid: String?, marker: Int) -> String? { marker < 0 ? nil : pid }

    /// Signal bars from an RSSI: 4 strong, 3 good, 2 fair, 1 weak.
    public static func signalRank(_ rssi: Int) -> Int { rssi >= -60 ? 4 : rssi >= -70 ? 3 : rssi >= -80 ? 2 : 1 }

    /// A model ID's family: its first four characters ("" for none).
    public static func family(_ pid: String?) -> String {
        guard let pid else { return "" }
        let u = Array(pid.utf16)
        return String(decoding: u.prefix(4), as: UTF16.self)
    }

    /// The family the sheet filters on for a saved profile: "" when its saved advertised ID and serial disagree.
    public static func family(_ saved: DeviceDescriptor?) -> String {
        guard let saved, !saved.conflict else { return "" }
        return saved.family
    }

    /// Whether an advertisement's model ID is kept as the profile's evidence once the owner check passed and the serial
    /// was read: not a fallback ID (marker -1) that disagrees with the serial.
    public static func captureModelId(_ pid: String?, marker: Int, serial: String?) -> Bool {
        guard let pid, !pid.isEmpty else { return false }
        return marker >= 0 || !DeviceDescriptor.of(serial: serial, advertisedPid: pid, advertisedWallMs: 1).conflict
    }

    /// The model ID a connection goes by: this scan's while captureModelId keeps it, else the saved one.
    public static func liveModelId(_ pendingPid: String?, marker: Int, serial: String?, savedPid: String?) -> String {
        captureModelId(pendingPid, marker: marker, serial: serial) ? pendingPid! : (savedPid ?? "")
    }

    /// Whether Home's find that had to wait still opens its sheet.
    public static func homeFindStillWanted(tappedFor: String?, activeId: String?, savedMac: String?, savedSerial: String?,
                                           connected: Bool, simulating: Bool, recording: Bool, pending: Bool) -> Bool {
        guard let tappedFor, tappedFor == activeId else { return false }
        return eligible(savedMac: savedMac, savedSerial: savedSerial) && !connected && !simulating && !recording && !pending
    }

    /// Whether a heard scooter can be the profile's: the families agree, or either is unknown.
    public static func sameModel(family: String?, pid: String?) -> Bool {
        let theirs = Self.family(pid)
        guard let family, !family.isEmpty else { return true }
        return theirs.isEmpty || theirs == family
    }

    /// The find sheet: the scooters heard that can be the profile's model, strongest bucket first (stable, so equal
    /// buckets keep first-heard order), the saved address always among them; the number hidden; the preselection.
    public static func sheet(_ heard: [Heard?], savedMac: String?, family: String?) -> Sheet {
        var shown: [Heard] = []
        var hidden = 0
        var preselected: String?
        for h in heard {
            guard let h, let mac = h.mac else { continue }
            let saved = !(savedMac ?? "").isEmpty && sameAddress(savedMac!, mac)
            if !saved && !sameModel(family: family, pid: h.pid) {
                hidden += 1
                continue
            }
            if saved { preselected = mac }
            shown.append(h)
        }
        let ordered = shown.enumerated().sorted { a, b in
            let ra = signalRank(a.element.rssi), rb = signalRank(b.element.rssi)
            return ra != rb ? ra > rb : a.offset < b.offset
        }.map(\.element)
        return Sheet(shown: ordered, hidden: hidden, preselected: preselected)
    }
}
