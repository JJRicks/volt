// What the iPhone's lock bar and Controls page show, and the only way they change the scooter: Session.lock and
// Session.change, so every write goes through CapabilityResolver, then MutationGate, then readback confirmation
// (#691's write path). The panel never builds a frame. Pure apart from the session it's given.
//
// Rows come from ControlsPages (Android's page order) and the model's own decisions; each row offers only the values
// its decision allows (Decision.allows, the same domain the gate admits), so the page can't even present a speed
// outside the official range. Never offered: the handlebar PIN, proximity unlock, releasing the scooter, firmware, and
// time rows (charge scheduling).

import Foundation

public final class ControlPanel {
    /// A control's latest result, as Android's result chips word it.
    public enum Result: Equatable, Sendable {
        case confirmed
        /// Sent, then no readback in time, or the link dropped: it may or may not have been applied.
        case notConfirmed
        case rejected(Int)
        case acceptedUnreadable
        /// Never sent.
        case cancelled
        /// The gate (or the value's builder) refused it: its words.
        case refused(String)
        /// Queued, then cancelled before sending because the gate refused it while it waited (BleController's
        /// admitQueuedMutation: RESULT_CANCELLED, and the refusal's notice): its words.
        case dropped(String)
    }

    public struct LockBar: Equatable, Sendable {
        public enum State: Equatable, Sendable { case locked, unlocked, unknown }
        public let state: State
        /// The session is open and this state is from its fresh status.
        public let live: Bool
        /// A lock or unlock is waiting for its readback.
        public let pending: Bool
        /// The side a waiting change asked for (true: locked); the knob stays there until the readback settles it.
        public let pendingLocks: Bool?
        /// Tapping asks for this (true locks, false unlocks); nil when a tap can't do anything now.
        public let target: Bool?
        /// The last tap's outcome or refusal, in Android's words; nil when there's nothing to say.
        public let note: String?
        /// The confirmed state changed this many times (haptics follow it).
        public let confirmations: Int

        /// The bar with a tap LockTapQueue still holds (riding mode's stopped-only wait, LockControl.shown()): the queued
        /// side with the waiting spinner, and the next tap toward the confirmed side, which takes the queued one back.
        /// Unchanged when nothing is queued or a change is already in flight.
        /// The bar with a queued tap's refusal as its note (Home's LockTapQueue: Android's toast), or unchanged.
        public func noting(_ words: String?) -> LockBar {
            guard let words else { return self }
            return LockBar(state: state, live: live, pending: pending, pendingLocks: pendingLocks, target: target, note: words,
                           confirmations: confirmations)
        }

        /// `sent`: the queue's tap has gone out (LockTapQueue.isSent), so a tap does nothing until the readback settles it
        /// (the queue refuses it), and none is offered. Nor is one with no confirmed state (#1068): the take-back is the
        /// confirmed side, which an unknown state doesn't have (LockTapQueue.request refuses it too).
        public func holding(_ queued: Bool?, sent: Bool = false) -> LockBar {
            guard let queued, !pending else { return self }
            let takeBack: Bool? = sent || state == .unknown ? nil : !queued
            return LockBar(state: state, live: live, pending: true, pendingLocks: queued, target: takeBack, note: nil,
                           confirmations: confirmations)
        }

        /// What VoiceOver adds while a change waits (Android's LockWaitLook.Hint): a double-tap takes an unsent tap back
        /// (cancel), and does nothing once it has gone out (sent). Only for a live, known state and a change toward the side
        /// not confirmed (one the readback already matches is settling; a saved state is said as the last known one).
        public enum WaitHint: Equatable, Sendable { case none, cancel, sent }
        public var waitHint: WaitHint {
            guard live, pending, state != .unknown, let asked = pendingLocks, asked != (state == .locked) else { return .none }
            return target != nil ? .cancel : .sent
        }

        /// VoiceOver's label as the switch says it (MainActivity.LockControl.update's description): while a change waits,
        /// the confirmed state with what a double-tap does then ("Electronic lock, locked. Double-tap to cancel unlocking",
        /// or "… Waiting for the scooter to unlock"), else accessibilityLabel. A disabled switch (Widgets edit mode) takes
        /// no tap, so it never offers the cancel or the wait: its usual label (LockWaitLook.hint's enabled).
        public func spokenLabel(enabled: Bool) -> String {
            guard enabled else { return accessibilityLabel }
            let locked = state == .locked
            switch waitHint {
            case .none: return accessibilityLabel
            case .cancel: return ControlsText.lockSwitchCancel(confirmedLocked: locked)
            case .sent: return ControlsText.lockSwitchSent(confirmedLocked: locked)
            }
        }

        /// The bar's state word: Locked, Unlocked, Updating…, a last-known word, or Lock state unknown.
        public var word: String {
            if pending { return ControlsText.lockUpdating }
            switch (state, live) {
            case (.locked, true): return ControlsText.lockLocked
            case (.unlocked, true): return ControlsText.lockUnlocked
            case (.locked, false): return ControlsText.lockLastKnownLocked
            case (.unlocked, false): return ControlsText.lockLastKnownUnlocked
            case (.unknown, _): return ControlsText.lockStateUnknown
            }
        }
        /// What a tap does (Lock or Unlock), or nil.
        public var actionWord: String? { target.map { $0 ? ControlsText.lockActionLock : ControlsText.lockActionUnlock } }
        /// VoiceOver's label: the last confirmed state, never an instruction (while a change waits too: its value says
        /// Updating and it offers nothing).
        public var accessibilityLabel: String {
            // A saved state (no live link) is said as the last known one (MainActivity.LockControl.update's lastKnown),
            // while a change waits too (#1068: a stale state is never said as current).
            guard live else { return state == .unknown ? ControlsText.lockSwitchUnavailable : offlineDescription(compact: false) }
            switch state {
            case .locked: return ControlsText.lockSwitchLocked
            case .unlocked: return ControlsText.lockSwitchUnlocked
            case .unknown: return ControlsText.lockSwitchUnavailable
            }
        }
        /// MainActivity's lock description while not ready: "Last known lock state: locked. Reconnect to verify.", or
        /// with no state "Lock state unknown" (Clean's compact row) / "Lock state unverified".
        public func offlineDescription(compact: Bool) -> String {
            switch state {
            case .locked: return ControlsText.lockLastKnownFullLocked
            case .unlocked: return ControlsText.lockLastKnownFullUnlocked
            case .unknown: return compact ? ControlsText.lockStateUnknown : ControlsText.lockStateUnverified
            }
        }
        /// The offline row as VoiceOver reads it (offlineTitle's description): while connecting, "Connecting to <name>."
        /// first; `connectingTo` is nil when not connecting, "" for a scooter with no name.
        public func offlineSpoken(compact: Bool, connectingTo: String?) -> String {
            let description = offlineDescription(compact: compact)
            guard let connectingTo else { return description }
            return ControlsText.lockConnectingTo(connectingTo, description)
        }
        /// VoiceOver's hint: what a double-tap does (Lock or Unlock), or nil when it does nothing.
        /// VoiceOver's hint: what a tap does, never while a change waits (a held tap included: the bar then says Updating
        /// and a double tap takes the held tap back, as Android's switch keeps its confirmed state for TalkBack).
        public var accessibilityHint: String? { pending ? nil : actionWord }
    }

    public struct Option: Equatable, Sendable, Identifiable {
        public let value: Int
        public let label: String
        /// The catalogue's English name (what the colour swatches go by: "Red", "Ice blue"); "" where unknown.
        public var english: String = ""
        public var id: Int { value }
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            case toggle
            case choice
            /// A number in steps (kick-start speed, speed limits): its options are every allowed step.
            case slider
            /// The UT5 MAX Maximum speed card (its four fixed speeds).
            case topSpeed
            /// A control this model tries only from Experimental controls: labelled, never changed here.
            case experimental
        }
        public let key: String
        public let label: String
        /// The catalogue's short description, or "".
        public let about: String
        public let kind: Kind
        public let unit: String
        /// Every value the row offers: exactly those its decision allows, in order.
        public internal(set) var options: [Option]
        /// The scooter's value by readback, else its last known value (lastKnown), or nil.
        public let current: Int?
        public internal(set) var currentText: String?
        /// A tap may ask for a change now (the gate decides again when it's sent).
        public let enabled: Bool
        /// The value being written, while it waits for its readback.
        public let pendingValue: Int?
        /// The latest result, refusal, or "Unconfirmed here"; nil when there's nothing to say.
        public let note: String?
        /// current is the last value a status reported, which the latest one lacks: drawn greyed, never writable
        /// (Android: actual = the live value, else displayFeatures(); a row is available only with a live value).
        public var lastKnown: Bool = false
        /// This control's changes confirmed by readback so far (its success haptic follows it, as the lock bar's does).
        public var confirmations: Int = 0
        /// The row's own sub-line under its name (MainActivity.rowDetail): Parking assist's and Low Battery Mode's, else nil.
        public var detail: String? = nil
        /// A failed change's small red pill on the row's line (Android's resultChip: "Rejected" or "Not confirmed"), nil
        /// while it waits, after a success, and once a status came RESULT_CHIP_MS after it.
        public var chip: String? = nil
        /// The words of this row's change that the gate cancelled while it waited (Result.dropped), while it shows.
        public var dropped: String? = nil
        /// The waiting change has gone a second unconfirmed (PendingControl): the spinner takes the control's slot. Inside
        /// the first second a switch shows the asked side and nothing else changes.
        public var waiting: Bool = false
        /// A parked-only control while the scooter moves: drawn at 45%, and a tap says "Stop to change" and sends nothing.
        public var parkedBlocked: Bool = false
        /// The scooter is switched off: drawn at 45%, and a tap says these words (the row's note) and sends nothing.
        public var offWords: String? = nil
        /// A number that opens Android's slider sheet (its variant has no explicit value list); else a choice sheet.
        public var sliderSheet: Bool = false
        /// The row's phone-width name (MainActivity.shortLabel: "Pattern", "Color", "Boost color", "Charge limit"); sheets
        /// and search keep `label`.
        public var name: String = ""
        /// The name the row shows: its short name, else the catalogue's.
        public var rowName: String { name.isEmpty ? label : name }
        /// The sheet's explanation line (MainActivity.explanation): Lock duration's lock-out warning only.
        public var explanation: String? { key == "lock_expiry" && !about.isEmpty ? about : nil }
        /// A tap does something: it changes the value (enabled), or says why it can't (parked or switched off).
        public var tappable: Bool { enabled || parkedBlocked || offWords != nil }
        public var id: String { key }
        public var pending: Bool { pendingValue != nil }
        /// The toggle's On value (1, or the second option), for a switch.
        public var onValue: Int? { kind == .toggle ? options.last?.value : nil }
    }

    public struct Section: Equatable, Sendable, Identifiable {
        public let page: String
        public let title: String
        public let rows: [Row]
        public var id: String { page }
    }

    public struct Snapshot: Equatable, Sendable {
        public let lock: LockBar
        public let sections: [Section]
        /// The session is open: rows may change.
        public let live: Bool
        /// A change is waiting for its readback (any control's): a sheet's choices wait for it (ChoiceSheet's enabled).
        public var busy: Bool = false
        /// The Lights page's Scooter clock row (MainActivity's clockLine), nil with no session.
        public var clock: ClockRow? = nil
        /// The latest status is within its freshness window (CapabilityResolver.statusMaxAgeMs, 7 s): Android's
        /// ble.ready() requires it, so Home's controls past it show their values as last seen (#929 r1 F01).
        public var statusFresh: Bool = false
        /// Whether the model is known to the resolver beyond the lock (else readings and lock only).
        public var hasControls: Bool { !sections.isEmpty }
        public static let empty = Snapshot(lock: LockBar(state: .unknown, live: false, pending: false, pendingLocks: nil, target: nil,
                                                         note: nil, confirmations: 0),
                                           sections: [], live: false)
    }

    /// The Scooter clock row (MainActivity.redraw's clock lines): Sync works while the clock decision is available or held
    /// back only by riding (the gate then says why); a spinner while a sync waits; "Sent 3:05 PM" after the scooter
    /// acknowledged one (there is no clock readback), else the failure's short words while they show.
    public struct ClockRow: Equatable, Sendable {
        /// The row shows (MainActivity.offered("clock_sync"): BleController.controlOffered).
        public let offered: Bool
        public let ready: Bool
        public let pending: Bool
        /// The wall time the last acknowledgement came, while it is the latest result (not while a sync waits).
        public let sentWallMs: Int64?
        /// Android's resultChip for clock_sync: "Rejected" or "Not confirmed", nil otherwise.
        public let chip: String?
    }

    /// The pages the Controls page shows, in order (each a section).
    public static let pages = [ControlsPages.controls, ControlsPages.controlsAssists, ControlsPages.controlsLimits, ControlsPages.battery,
                               ControlsPages.batteryModes, ControlsPages.lights, ControlsPages.lightsLine, ControlsPages.lightsStar,
                               ControlsPages.security]

    /// MainActivity.RESULT_CHIP_MS: a failure's note stays until a status observed this long after it (Android's
    /// resultChip). Checked against the Java in ios/Parity/controls-ui-v1.json.
    public static let resultChipMs: Int64 = 4000

    public private(set) var session: Session?
    /// Each control's latest result and when it came (the connection's session clock, shared by its sessions).
    private var results: [String: (result: Result, atMs: Int64)] = [:]
    private var lastLock: LockBar.State = .unknown
    /// Each readable control's last reported value (Android's displayFeatures, kept here for the connection only), only
    /// from a ready session (its serial verified), and only for that serial: another scooter's status read before the
    /// owner check or the serial check never becomes this scooter's last known value (#929 r1 F05).
    private var lastKnown: [String: Int] = [:]
    /// The verified serial lastKnown belongs to.
    private var lastKnownSerial: String?
    /// What the current session read while it was still verifying (the owner and serial checks): kept apart, and made
    /// last known only once that same session is ready with the serial lastKnown already belongs to; a different serial
    /// drops them unseen (#933 F06).
    private var unverified: [String: Int] = [:]
    private var confirmations = 0
    /// Each control's confirmed changes (the rows' haptics follow them).
    private var rowConfirmations: [String: Int] = [:]
    /// When each control's waiting change was sent (the session clock), and its PendingControl.
    private var pendingSince: [String: Int64] = [:]
    /// clock_sync's last acknowledgement, on the wall clock (BleController.commandResultTime), cleared by a new sync.
    private var clockAcceptedWallMs: Int64?
    /// The wall clock (tests set it).
    public var wallNow: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    private var looks: [String: PendingControl] = [:]
    /// BleController.commandResults and events (CommandEvidence): the app's one record (AppModel gives each connection's
    /// panel the same one), so a fresh connect keeps them; a panel on its own (tests) has its own.
    public var activity = ConnectionActivityRecord()

    public init() {}

    /// The lock state kept from an earlier session (LastKnownReadings), for the lock card's last known value: never
    /// live, so it offers no tap and decides no write. A live report replaces it.
    public func restoreLastKnownLock(_ locked: Bool) {
        if lastLock == .unknown { lastLock = locked ? .locked : .unlocked }
    }

    /// The connection's current session (a new one after each reconnect). A note from an earlier session stays while
    /// the link is down (so "not confirmed" can be read), and the new session's statuses drop it by the same rule
    /// (shownResult), never sooner; the last lock state stays, shown as last known.
    public func attach(_ session: Session?) {
        // The simulator's Set back values belong to one connection (BleController clears them with the model).
        if session !== self.session {
            experimentBaselines = [:]; unverified = [:]
            self.session?.statusAcceptedWhileVerifying = nil
            session?.statusAcceptedWhileVerifying = { [weak self] s in self?.noteVerifying(s) }
        }
        self.session = session
        keyLastKnown(session)
    }

    /// A ready session's verified serial keys the last known values: another serial clears them, and what it read while
    /// verifying is dropped; the same serial takes what it read while verifying (newer than the cache) first.
    private func keyLastKnown(_ s: Session?) {
        guard let s, s === session, s.state == .ready, let serial = s.serial else { return }
        if serial != lastKnownSerial {
            lastKnown = [:]
            lastKnownSerial = serial
        } else {
            lastKnown.merge(unverified) { _, read in read }
        }
        unverified = [:]
    }

    /// Every status the current session accepts while it verifies, as it arrives (Session.statusAcceptedWhileVerifying):
    /// each control's reading goes apart into unverified by remember's own rule, so a full status followed by a short one
    /// before ready keeps the full one's values even when no snapshot ran between them (#941 F05).
    private func noteVerifying(_ s: Session) {
        guard s === session, s.state == .checkingOwner || s.state == .opening else { return }
        let inputs = Inputs(s)
        for plan in pageLayout(inputs.descriptor) {
            for item in plan.rows {
                let d = inputs.decision(item.key)
                // As row and experimentalRow read it.
                let reported = item.placement != .experimental || d.support == .knownEncoding ? d.current : nil
                remember(item.key, reported, s)
            }
        }
    }

    /// Keeps a reported value as the last known one, only from a ready session of the verified serial; one read while
    /// the current session verifies waits apart until keyLastKnown decides.
    private func remember(_ key: String, _ reported: Int?, _ s: Session) {
        guard let reported else { return }
        if s.state == .checkingOwner || s.state == .opening {
            if s === session { unverified[key] = reported }
            return
        }
        guard s.state == .ready, let serial = s.serial, serial == lastKnownSerial else { return }
        lastKnown[key] = reported
    }

    /// A control's Experimental controls decision (Session.tryDecision), nil with no session.
    public func tryDecision(_ feature: String) -> CapabilityResolver.Decision? { session?.tryDecision(feature) }

    /// The simulator's Set back values, per control, for this connection only (BleController.experimentBaselines): each
    /// control's value before its first try.
    private var experimentBaselines: [String: Int] = [:]

    /// A try from Experimental controls (BleController.setExperimental): on a scooter a journalled guided write
    /// (Session.startTry); on the simulator a plain change through the experimental rule, remembering the value it
    /// replaced for Set back. False when it didn't start (the session says why).
    @discardableResult
    public func tryValue(_ feature: String, to value: Int, wallMs: Int64) -> Bool {
        guard let session else { return false }
        guard session.simulated else { return session.startTry(feature, to: value, wallMs: wallMs) }
        let before = session.tryDecision(feature).current
        guard case .sent = record(feature, session.change(feature, to: value, origin: .experimental)) else { return false }
        if let before, experimentBaselines[feature] == nil { experimentBaselines[feature] = before }
        return true
    }

    /// The value Set back returns to, or nil (BleController.experimentBaseline): a kept try's value before it while
    /// today's rule still offers it; the simulator's first value this connection.
    public func setBackValue(_ feature: String) -> Int? {
        guard let session else { return nil }
        return session.simulated ? experimentBaselines[feature] : session.setBackValue(feature)
    }

    /// Set back (BleController.setBack): exactly the value before the try, through the same gate, or nothing when that
    /// value isn't known.
    @discardableResult
    public func setBack(_ feature: String, wallMs: Int64) -> Bool {
        guard let session else { return false }
        guard session.simulated else { return session.setBack(feature, wallMs: wallMs) }
        guard let before = experimentBaselines[feature] else { return false }
        guard case .sent = record(feature, session.change(feature, to: before, origin: .experimental)) else { return false }
        return true
    }

    // MARK: changes

    /// Lock (true) or unlock (false) through Session.lock: the gate's refusal is kept as the bar's note.
    @discardableResult
    public func lock(_ locked: Bool) -> ChangeRequest { record("lock", session?.lock(locked)) }

    /// Changes one control through Session.change. A value the row doesn't offer never reaches the session. `origin`:
    /// the owner's tap, or Keep the scooter on while charging (the lock duration only, as BleController.setKeepOn).
    @discardableResult
    public func change(_ feature: String, to value: Int, origin: MutationGate.Origin = .user) -> ChangeRequest {
        // Only a row the page shows as changeable: never the lock (its own bar), the PIN, proximity unlock, an
        // Experimental entry or Scheduled charging (ChargeScheduleController's, on the Battery & charging page).
        guard let session else { return record(feature, .refused(.notConnected, ControlsText.reasonNotConnected)) }
        guard changeable(feature, session.descriptor) else { return .invalid(ControlsText.refusalNotAvailable) }
        guard offered(feature, session).contains(value) else {
            return record(feature, .invalid(ControlsText.refusalOutsideDomain))
        }
        // A field the latest status doesn't report is unknown (a toggle never Off; any other row at most its last known
        // value, greyed): a tap writes nothing (Android's rows are available only with a live value).
        let decision = session.decision(feature)
        if decision.variant?.readable == true, decision.current == nil {
            return record(feature, .refused(.fieldAbsent, ControlsText.reasonFieldAbsent))
        }
        return record(feature, session.change(feature, to: value, origin: origin))
    }

    /// The Scooter clock row's Sync (MainActivity: scooterService.ble.syncClock()): the phone's time and zone through the
    /// session's gated clock write (Session.syncClock, the one Scheduled charging sends first).
    public func syncClock(unixSeconds: Int64, tzOffsetSeconds: Int) -> ChangeRequest {
        record("clock_sync", session?.syncClock(unixSeconds: unixSeconds, tzOffsetSeconds: tzOffsetSeconds))
    }

    private func clockRow(_ s: Session) -> ClockRow {
        let decision = s.decision("clock_sync")
        let pending = s.pendingChange?.request.feature == "clock_sync"
        let accepted = !pending && clockAcceptedWallMs != nil && results["clock_sync"]?.result == .confirmed
        let d = s.descriptor
        let offered = decision.support == .knownEncoding || (!d.simulated && d.pidSource == .none)
        return ClockRow(offered: offered, ready: decision.available || decision.blockedByRide, pending: pending,
                        sentWallMs: accepted ? clockAcceptedWallMs : nil, chip: pending ? nil : chipWords("clock_sync"))
    }

    /// The confirmation to ask before sending this value (ModelRegistry.caution: official-mapped models only), or nil.
    public func caution(_ feature: String, _ value: Int) -> String? {
        guard let session else { return nil }
        return ModelRegistry.caution(session.decision(feature), value)
    }

    /// About › Connection activity's results (BleController.commandResults), oldest first.
    public var commandResults: [(key: String, token: String)] { activity.results }

    /// BleController.result: a control's latest token (a re-put keeps the control's place).
    public func recordResult(_ key: String, _ token: String) { activity.result(key, token) }

    /// The session's delegate passes every finished change here.
    public func finished(_ outcome: ChangeOutcome, session from: Session) {
        if from.finishingOrigin == .guidedTest || from.finishingOrigin == .guidedRestore, let test = from.test {
            // A try's write (BleController.stepTest's result): its own last journalled outcome in English ("Readback
            // unchanged, value 3"), or "Guided test" before it has one; never a disconnection's words.
            recordResult(test.feature, test.outcomeTexts.last ?? CommandEvidence.guidedTest)
        } else if let entry = CommandEvidence.token(outcome, timedOut: from.state == .failed(.changeNotConfirmed),
                                                    simulated: from.simulated) {
            recordResult(entry.key, entry.token)
        }
        let result: Result
        let feature: String
        switch outcome {
        case .confirmed(let f, _): feature = f; result = .confirmed
        case .clockAccepted:
            // No readback for the clock: the acknowledgement is the result (Scheduled charging's sync counts too, as
            // Android's shared commandResults do).
            results["clock_sync"] = (.confirmed, from.runtime.nowMs)
            clockAcceptedWallMs = wallNow()
            return
        // A release's end is the Release flow's (Settings › My scooters), never a row's.
        case .release: return
        case .rejected(let f, let status): feature = f; result = .rejected(status)
        case .acceptedUnreadable(let f): feature = f; result = .acceptedUnreadable
        case .notConfirmed(let f, _, _): feature = f; result = .notConfirmed
        case .cancelled(let f, let reason):
            // Range following's write giving way, unsent, to the rider's lock tap (no refusal; iPhone only, #914 r1): it
            // reached nothing and following tries again, so its row says nothing about it.
            if reason == nil, from.finishingOrigin == .automaticRangeFollow { return }
            feature = f
            result = reason.map { .dropped(CapabilityResolver.text($0)) } ?? .cancelled
        }
        results[feature] = (result, from.runtime.nowMs)
        if case .confirmed = result {
            if feature == "lock" { confirmations += 1 } else { rowConfirmations[feature, default: 0] += 1 }
        }
    }

    private func record(_ feature: String, _ request: ChangeRequest?) -> ChangeRequest {
        let request = request ?? .refused(.notConnected, ControlsText.reasonNotConnected)
        // A sync that goes out replaces "Sent <time>"; a refused one keeps it (Android's commandResults keep the last
        // acknowledgement until a new result arrives; #807 review).
        if feature == "clock_sync", case .sent = request { clockAcceptedWallMs = nil }
        switch request {
        case .sent:
            results[feature] = nil
            pendingSince[feature] = session?.runtime.nowMs ?? 0
        case .alreadySet: results[feature] = nil
        case .refused(_, let words), .invalid(let words):
            // The clock's refusal is said when tapped and leaves its last result ("Sent <time>") in place.
            if feature != "clock_sync" { results[feature] = (.refused(words), session?.runtime.nowMs ?? 0) }
        }
        return request
    }

    // MARK: what the screens show

    public func snapshot() -> Snapshot {
        guard let session else { return Snapshot(lock: lockBar(nil), sections: [], live: false) }
        keyLastKnown(session)
        var snapshot = Snapshot(lock: lockBar(session), sections: sections(session, Inputs(session)), live: session.state == .ready,
                                busy: session.pendingChange != nil)
        snapshot.clock = clockRow(session)
        snapshot.statusFresh = session.state == .ready && session.status.fresh(session.runtime.nowMs, CapabilityResolver.statusMaxAgeMs)
        return snapshot
    }

    /// What every row's decision is made from (Session.decision's arguments), read once per snapshot: nothing a row
    /// does changes them, and the connection rebuilds the snapshot on every reading (Dec 3 2026: reading them again for
    /// each row was most of the panel's time).
    struct Inputs {
        let descriptor: DeviceDescriptor
        let status: StatusFields
        let runtime: CapabilityResolver.Runtime
        init(_ s: Session) { descriptor = s.descriptor; status = s.status; runtime = s.runtime }
        func decision(_ feature: String) -> CapabilityResolver.Decision {
            // A running compatibility check refuses every change but the lock (Session.runtime(for:)).
            var rt = runtime
            if feature == "lock" { rt.discovery = false }
            return CapabilityResolver.decide(feature, descriptor, status, rt)
        }
    }

    /// The note to show for a result now, by Android's resultChip rule: nothing for a success; a failure or refusal
    /// until a status observed more than resultChipMs after it (while the session is open).
    func shownResult(_ key: String) -> Result? {
        guard let entry = results[key], entry.result != .confirmed else { return nil }
        // Android's resultChip: gone once a status is observed more than RESULT_CHIP_MS after the result, whichever
        // session observed it (a quick reconnect doesn't clear it early); kept while the link is down.
        guard let s = session, s.state == .ready, s.status.accepted else { return entry.result }
        if s.status.observedMs > entry.atMs + ControlPanel.resultChipMs { return nil }
        return entry.result
    }

    private func lockBar(_ s: Session?) -> LockBar {
        // The newest lock report from either the status read (0x70) or the scooter's push (0x90), as the dashboard's
        // telemetry keeps it; live while that report is fresh and the session open.
        var state = lastLock
        var live = false
        if let s, let metric = s.telemetry.metric("lock_status"), let value = metric.numericValue, metric.updatedMs >= 0 {
            state = value == 1 ? .locked : value == 0 ? .unlocked : .unknown
            let age = s.runtime.nowMs - metric.updatedMs
            live = s.state == .ready && age >= 0 && age <= CapabilityResolver.statusMaxAgeMs
        }
        if live { lastLock = state }
        let waiting = s?.pendingChange.flatMap { $0.request.feature == "lock" ? $0.request.value == 1 : nil }
        let pending = waiting != nil
        let target: Bool? = live && !pending && state != .unknown ? state == .unlocked : nil
        return LockBar(state: state, live: live, pending: pending, pendingLocks: waiting, target: target, note: lockNote(),
                       confirmations: confirmations)
    }

    private func lockNote() -> String? {
        switch shownResult("lock") {
        case nil, .confirmed?: return nil
        case .notConfirmed?, .acceptedUnreadable?: return ControlsText.lockNotConfirmed
        case .cancelled?: return ControlsText.lockConnectionLost
        case .rejected(let code)?: return ControlsText.resultRejected(code)
        case .refused(let words)?, .dropped(let words)?: return words
        }
    }

    /// Which rows each page shows for a model, and how: decided from the model alone, so it's kept per descriptor
    /// (ModelRegistry.experimental compares the model with every listed one).
    enum Placement { case topSpeed, ordinary, experimental }
    struct Placed { let key: String; let placement: Placement }
    private struct PagePlan { let page: String; let rows: [Placed] }
    private var layout: (descriptor: DeviceDescriptor, pages: [PagePlan])?

    static func placement(_ id: String, _ d: DeviceDescriptor, topSpeed: Bool, lab: [String]) -> Placed? {
        guard let f = ScooterCommands.feature(id), !ControlsPages.never.contains(id), f.type != .time, f.type != .pin,
              !f.sensitive, !f.requiresBond, !ControlPanel.notOnPhone.contains(id),
              !ControlPanel.scheduleOwned.contains(id) else { return nil }
        if id == "maximum_speed" && topSpeed { return Placed(key: id, placement: .topSpeed) }
        if ControlsPages.rowOffered(id, d) { return Placed(key: id, placement: .ordinary) }
        if ControlsPages.labOffered(id, d, lab: lab) {
            // A control the iPhone refuses as a try here (CapabilityResolver.refusedOnPhone): no Scooter row, Home tile or
            // Search entry points at a try that doesn't exist.
            if CapabilityResolver.refusedOnPhone(id, d) { return nil }
            return Placed(key: id, placement: .experimental)
        }
        return nil
    }

    /// A control Android shows only as an Experimental try that the iPhone refuses (refusedOnPhone; none since the UT5 MAX
    /// branch matches Android, kept as a guard): nothing on
    /// the iPhone opens or changes it (Home's tile picker leaves it out).
    public static func triedOnAndroidOnly(_ key: String, _ d: DeviceDescriptor) -> Bool {
        guard CapabilityResolver.refusedOnPhone(key, d) else { return false }
        let lab = ModelRegistry.experimental(d)
        return lab.contains(key) && placement(key, d, topSpeed: ControlsPages.topSpeedCard(d), lab: lab) == nil
    }

    /// Which controls the model's pages show as Experimental rows, judged from the model alone (no live row needed), so
    /// a picker offline knows a control opens Experimental controls (#813 r2 F01).
    public static func experimentalKeys(_ d: DeviceDescriptor) -> Set<String> {
        let lab = ModelRegistry.experimental(d), topSpeed = ControlsPages.topSpeedCard(d)
        return Set(lab.filter { placement($0, d, topSpeed: topSpeed, lab: lab)?.placement == .experimental })
    }

    /// Rows Android shows that the iPhone leaves out until their flow is ported (none now).
    public static let notOnPhone: [String] = []
    /// Rows the Battery & charging page draws from ChargeScheduleController instead (a start time first, a past start
    /// moved forward, the clock, Charge done by): this panel never shows or writes them, so a bare On is never sent.
    public static let scheduleOwned = ["timed_charging"]

    /// A row the page shows as changeable now (an ordinary row or the top speed card).
    private func changeable(_ feature: String, _ d: DeviceDescriptor) -> Bool {
        pageLayout(d).contains { $0.rows.contains { $0.key == feature && $0.placement != .experimental } }
    }

    private func pageLayout(_ d: DeviceDescriptor) -> [PagePlan] {
        if let layout, layout.descriptor == d { return layout.pages }
        let lab = ModelRegistry.experimental(d)
        let topSpeed = ControlsPages.topSpeedCard(d)
        var pages: [PagePlan] = []
        for page in ControlPanel.pages {
            guard let spec = ControlsPages.spec(page) else { continue }
            let rows = spec.rows.compactMap { ControlPanel.placement($0, d, topSpeed: topSpeed, lab: lab) }
            if !rows.isEmpty { pages.append(PagePlan(page: page, rows: rows)) }
        }
        layout = (d, pages)
        return pages
    }

    private func sections(_ s: Session, _ inputs: Inputs) -> [Section] {
        var out: [Section] = []
        for plan in pageLayout(inputs.descriptor) {
            var rows: [Row] = []
            for item in plan.rows {
                guard let f = ScooterCommands.feature(item.key) else { continue }
                switch item.placement {
                case .topSpeed: rows.append(row(f, s, inputs, kind: .topSpeed))
                case .ordinary: rows.append(row(f, s, inputs, kind: nil))
                case .experimental: rows.append(experimentalRow(f, s, inputs))
                }
            }
            out.append(Section(page: plan.page, title: ControlsText.pageTitles[plan.page] ?? plan.page, rows: rows))
        }
        return out
    }

    /// The values a row offers: its decision's choices (or, for a number, every step of its variant), each allowed by
    /// the decision, exactly the domain the gate admits.
    static func offered(_ decision: CapabilityResolver.Decision) -> [Int] {
        guard decision.support == .knownEncoding, let v = decision.variant else { return [] }
        let candidates: [Int]
        if !decision.values.isEmpty { candidates = decision.values }
        else if !v.values.isEmpty { candidates = v.values }
        else if let f = ScooterCommands.feature(decision.feature), f.type == .slider || v.max > v.min {
            let lo = v.decode == .ut5Feature ? f.min : v.min, hi = v.decode == .ut5Feature ? f.max : v.max
            let step = Swift.max(1, v.decode == .ut5Feature ? f.step : v.step)
            candidates = hi >= lo && (hi - lo) / step <= 512 ? Array(stride(from: lo, through: hi, by: step)) : []
        } else { candidates = [] }
        return candidates.filter { decision.allows($0) }
    }

    private func offered(_ feature: String, _ s: Session) -> [Int] {
        guard ScooterCommands.known(feature) else { return [] }
        if feature == "lock" { return [0, 1] }
        return ControlPanel.offered(s.decision(feature))
    }

    private func row(_ f: ScooterCommands.Feature, _ s: Session, _ inputs: Inputs, kind forced: Row.Kind?) -> Row {
        let decision = inputs.decision(f.key)
        let values = ControlPanel.offered(decision)
        // Option names in the shown language (FeatureVariant.text); the English stays the variant's label.
        let options = values.map { Option(value: $0, label: ControlPanel.optionText(decision, $0), english: decision.label($0)) }
        let kind: Row.Kind = forced ?? {
            switch f.type {
            case .toggle: return values.count == 2 ? .toggle : .choice
            case .slider: return .slider
            default: return .choice
            }
        }()
        let reported = decision.current
        remember(f.key, reported, s)
        // The latest status lacks a readable field: its last known value, greyed and not writable.
        let remembered = reported == nil && decision.variant?.readable == true ? lastKnown[f.key] : nil
        let current = reported ?? remembered
        let live = s.state == .ready
        let pending = s.pendingChange.flatMap { $0.request.feature == f.key ? $0.request.value : nil }
        // A toggle with no reported value is unknown (never shown or written as Off).
        let unknownToggle = kind == .toggle && current == nil
        // MainActivity.ControlRow.refresh: available needs a live value and a tappable decision (a waiting change makes
        // every decision BUSY, so no row is usable until it settles). A parked-only control while moving, or a
        // switched-off scooter's, greys to 45% and its tap says why without sending (parkedBlocked, offWords).
        let available = live && decision.rowTappable && !values.isEmpty && !unknownToggle && remembered == nil
        let parkedBlocked = available && decision.parkedOnly
        let offWords: String? = available && !decision.available && !decision.parkedOnly ? decision.reasonText : nil
        let enabled = available && !parkedBlocked && offWords == nil
        let unconfirmed = live && ModelRegistry.unconfirmed(inputs.descriptor, f.key)
        let chip = pending == nil ? chipWords(f.key) : nil
        // The top speed card's status line: the failure, else "Unconfirmed here" (TopSpeedCard.refresh); a row's sub-line
        // is controlNote's (the resolver's refusal unless parked, else "Unconfirmed here").
        // A change the gate cancelled while it waited said nothing when tapped (the tap was sent): the row says why
        // (Android's notice) beside its Not confirmed pill.
        let dropped = pending == nil ? droppedWords(f.key) : nil
        let note: String? = kind == .topSpeed ? dropped ?? chip ?? (unconfirmed ? ControlsText.rowUnconfirmed : nil)
            : dropped ?? (live && !decision.parkedOnly && decision.rowRefusal != nil ? decision.reasonText : unconfirmed ? ControlsText.rowUnconfirmed : nil)
        var row = Row(key: f.key, label: f.label, about: f.description, kind: kind, unit: decision.variant?.unit ?? f.unit, options: options,
                      current: current, currentText: current.map { ControlRowWords.value(f.key, $0, label: ControlPanel.optionText(decision, $0)) },
                      enabled: enabled, pendingValue: pending,
                      note: note)
        row.lastKnown = remembered != nil
        row.name = ControlRowWords.name(f.key, label: f.label)
        row.confirmations = rowConfirmations[f.key] ?? 0
        row.detail = ControlPanel.rowDetail(f.key)
        row.chip = kind == .topSpeed ? nil : chip
        row.dropped = dropped
        row.parkedBlocked = parkedBlocked
        row.offWords = offWords
        row.sliderSheet = kind == .slider && (decision.variant?.values.isEmpty ?? true)
        row.waiting = look(f.key, pending: pending != nil, nowMs: s.runtime.nowMs)
        return row
    }

    /// MainActivity.rowDetail: a sub-line only on Parking assist and Low Battery Mode.
    static func rowDetail(_ key: String) -> String? {
        switch key {
        case "parking_assist": return ControlsText.detailParking
        case "low_power": return ControlsText.detailLowPower
        default: return nil
        }
    }

    /// PendingControl's look for this control now: whether its spinner shows.
    private func look(_ key: String, pending: Bool, nowMs: Int64) -> Bool {
        var p = looks[key] ?? PendingControl()
        p.look(pending, startedMs: pending ? pendingSince[key] ?? 0 : 0, nowMs: nowMs)
        looks[key] = p
        return p.showing(nowMs)
    }

    /// Android's failureWords for the latest result: "Rejected" when the scooter said so, else "Not confirmed"; nil for
    /// a success, a refusal (said when tapped) or nothing to say.
    private func chipWords(_ key: String) -> String? {
        switch shownResult(key) {
        case .rejected?: return ControlsText.chipRejected
        case .notConfirmed?, .acceptedUnreadable?, .cancelled?, .dropped?: return ControlsText.chipNotConfirmed
        case .confirmed?, .refused?, nil: return nil
        }
    }

    /// The words of a change cancelled while it waited (Result.dropped), while its result shows.
    private func droppedWords(_ key: String) -> String? {
        if case .dropped(let words)? = shownResult(key) { return words }
        return nil
    }

    /// MainActivity.labEntry: the name, the Experimental badge and a chevron that opens the control's try in Service ›
    /// Experimental controls; no sub-line, and nothing changes here. The row shows no value, but it carries the one the
    /// model's own mapping reads (a UT5 MAX Lab control's), so a Home tile shows it as QuickAccessGrid does
    /// (ble.featureValue); a try only another model's Lab rule maps (K100 cruise) has none, Android's unmapped dash
    /// (#894 r1 F03).
    private func experimentalRow(_ f: ScooterCommands.Feature, _ s: Session, _ inputs: Inputs) -> Row {
        let decision = inputs.decision(f.key)
        // The same last-known cache as an ordinary row: a short accepted status that leaves the field out keeps the last
        // value read, greyed, rather than dropping to the dash (#924 r1 F02).
        let reported = decision.support == .knownEncoding ? decision.current : nil
        remember(f.key, reported, s)
        let remembered = reported == nil && decision.support == .knownEncoding && decision.variant?.readable == true ? lastKnown[f.key] : nil
        let current = reported ?? remembered
        var row = Row(key: f.key, label: f.label, about: f.description, kind: .experimental, unit: decision.variant?.unit ?? f.unit,
                      options: [], current: current,
                      currentText: current.map { ControlRowWords.value(f.key, $0, label: ControlPanel.optionText(decision, $0)) },
                      enabled: false, pendingValue: nil, note: nil)
        row.lastKnown = remembered != nil
        row.name = ControlRowWords.name(f.key, label: f.label)
        return row
    }

    /// An option's name in the shown language (FeatureVariant.text), or its number when the decision has no variant.
    static func optionText(_ decision: CapabilityResolver.Decision, _ value: Int) -> String {
        decision.variant?.text(value) ?? decision.label(value)
    }
}
