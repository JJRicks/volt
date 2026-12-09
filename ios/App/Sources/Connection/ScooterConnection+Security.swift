// The Security page's side of a connection: the PIN and proximity rows' state (MoreScreen.refresh's security part) and
// the taps that send (BleController.readPin, setPin, enablePin, set("proximity_key"), bond, releaseOwner), each through
// Session's gated security functions. Words are Android's (the session's notices, MoreScreen's toasts); the simulation
// refuses every one of them as BleController.simulationUnavailable does, and sends nothing.

import Foundation
import VoltKit

/// What the Security page's PIN and proximity rows show (MoreScreen.refresh, the security part).
struct SecurityState: Equatable {
    /// Connected and the session open.
    var live = false
    /// MoreScreen.ownerReady: an owner profile connected, on a model whose PIN the resolver offers (riding or a change
    /// waiting only disable the rows).
    var owner = false
    /// A change is waiting (any), and which.
    var busy = false
    var pending: String?
    /// The switch change waiting for Volt's own PIN read (PinReadHold), when no change is in flight: its switch stays
    /// enabled, so a second tap cancels it with nothing sent (MoreScreen, #964 review finding 5).
    var held: String?
    var pin: PinRules.PinState?
    var pinReadPending = false
    /// The status read's proximity bit, nil when not reported.
    var proximity: Int?
    /// The last proximity bit this connection read, kept across a status too short to carry it (Home's last-known look).
    var proximityKept: Int?
    /// The model's rules map proximity unlock (not ShortcutPicker.unmapped: a known encoding, or catalogue rows while
    /// the scooter has no identity evidence). A model they don't map reads no proximity, whatever the status's catalogue
    /// bits say (the fallback readback). The last answer is kept while the link is down.
    var proximityMapped = false
    /// This phone's bond, as far as the phone knows (iOS never says: always false on iPhone).
    var paired = false
    /// A proximity change is waiting for a reconnect to confirm it.
    var confirming = false
    /// The words for an owner-less or unsupported model (MoreScreen's modelReason).
    var modelReason = ""
    /// The connected profile isn't the owner's (role 1).
    var shared = false

    static let empty = SecurityState()

    var pinOn: Bool { pin?.status == 0 && pin?.configured == true && pin?.enabled == true }
    var pinPending: Bool { pending == "pin" }
    var proximityPending: Bool { pending == "proximity_key" || confirming }
    /// The PIN switch: shown on/off from a good read; enabled for the owner with a PIN set and nothing waiting but its own
    /// held change (a second tap cancels that).
    var pinSwitch: Bool? { pin == nil || pin!.status != 0 ? nil : pin!.enabled }
    var pinSwitchEnabled: Bool { owner && (!busy || held == PinReadHold.pin) && pin != nil && pin!.status == 0 && pin!.configured }
    var proximitySwitchEnabled: Bool {
        ProximityFollowUp.switchEnabled(owner: owner, busy: busy && held != ProximityFollowUp.KEY, proximity: proximity, paired: paired, pinOn: pinOn)
    }

    /// MoreScreen.pinStatus: the PIN row's sub-line.
    var pinStatus: String {
        guard let pin else { return SecurityText.pinNotRead }
        if pin.status != 0 { return SecurityText.pinRejected }
        if !pin.configured { return SecurityText.pinNotSet }
        return pin.enabled == true ? SecurityText.pinEnabled : SecurityText.pinDisabled
    }

    /// Why the proximity switch is off (said when the row is tapped), or nil when it can be used.
    var proximityReason: String? {
        if proximitySwitchEnabled { return nil }
        if !owner { return live ? modelReason : SecurityText.connectFirst }
        if busy { return SecurityText.proximityWaiting }
        if proximity == nil { return SecurityText.notReported }
        if !pinOn { return SecurityText.pinFirst }
        if !paired { return SecurityText.pairFirst }
        return nil
    }

    /// The line under the proximity row (ProximityFollowUp.sectionNote); on iPhone the pairing is never known, so
    /// "not paired" says that instead.
    var proximityNote: String? {
        switch ProximityFollowUp.sectionNote(owner: owner, ready: live, proximity: proximity, paired: paired, rechecking: confirming, pairingEnded: false) {
        case .reconnecting?: return SecurityText.reconnectingNote
        case .notPaired?, .pairingEnded?: return SecurityText.unknownPairingNote
        case .pairingInactive?, nil: return nil
        }
    }

    /// The footnote under the rows: the test-while-parked notice for the owner, else the model's reason while connected.
    var footnote: String? {
        let text = owner ? SecurityText.securityNotice : live ? modelReason : ""
        return text.isEmpty ? nil : text
    }

    /// Step badges (MoreScreen.refresh): 2 done (green), 1 the next step (red), 0 later (grey).
    var pinStep: Int { pinOn ? 2 : 1 }
    var pairStep: Int { paired ? 2 : pinOn || proximity == 1 ? 1 : 0 }
    var proximityStep: Int { proximity == 1 ? 2 : paired && pinOn ? 1 : 0 }
}

extension ScooterConnection {
    /// MoreScreen.refresh's security part, from the open session.
    func securityState() -> SecurityState {
        guard let s = session, phase == .ready, !isSimulated else {
            var off = SecurityState.empty
            off.live = phase == .ready
            off.confirming = recheck != nil
            if !isSimulated { off.proximityKept = proximityKept; off.proximityMapped = proximityMapped }
            return off
        }
        var out = SecurityState()
        out.live = true
        let pin = s.decision("pin")
        let ownerRole = s.runtime.owner ? 0 : 1
        out.shared = ownerRole != 0
        out.owner = ownerRole == 0 && (pin.available || pin.blockedByRide || pin.reason == .busy)
        // A switch change waiting for Volt's own PIN read (one tap, PinReadHold) shows as pending, as a change in flight
        // does (MoreScreen: pending() else heldChange()).
        out.pending = s.pendingChange?.request.feature ?? s.heldChange
        out.held = s.pendingChange == nil ? s.heldChange : nil
        out.busy = out.pending != nil
        out.pin = s.pinState
        out.pinReadPending = s.pinReadPending
        let near = s.decision("proximity_key")
        proximityMapped = near.support == .knownEncoding || HomeQuickActions.controlOffered(s.descriptor, "proximity_key")
        out.proximityMapped = proximityMapped
        // The Security page's row reads the status as Android's featureValue does; Home's shortcut takes it only where
        // mapped (CleanHomeQuickLogic.proximityItem).
        out.proximity = s.proximityValue
        if proximityMapped, let read = out.proximity { proximityKept = read }
        out.proximityKept = proximityMapped ? proximityKept : nil
        out.paired = s.bonded
        out.confirming = recheck != nil
        out.modelReason = near.layer == .ut5Max ? SecurityText.ut5Owner : out.shared ? SecurityText.ownerOnly
            : near.support != .knownEncoding ? near.reasonText : pin.reasonText
        return out
    }

    /// Read PIN state (the row's button).
    func readPin() {
        guard !isSimulated else { securityMessage = SecurityText.pinReadSimulation; return }
        guard let s = session else { securityMessage = TextCatalog.string("ble_pin_connect_owner"); return }
        shown(s.readPin(), toast: false)
    }

    /// The Security page closed or Volt left the screen (BleController.securityLeft): a switch change still waiting for its
    /// PIN read is dropped, never sent (the session tells sessionHeldChangeEnded, which publishes).
    func securityLeft() {
        guard let s = session else { return }
        // The next visit reads the PIN state again (Session.securityShown).
        guard s.heldChange != nil else { s.securityHidden(); return }
        s.securityLeft()
    }

    /// Security is on screen (MoreScreen's refresh → BleController.securityShown): Volt reads the PIN state itself, once
    /// per visit and link, so the switch is usable at once (PinReadHold.readOnOpen; Android #991). Read-only and quiet;
    /// never in the simulation. The page calls it when it appears and whenever its state is published, so a link that
    /// becomes ready while the page is open reads then.
    func securityShown() {
        guard let s = session else { return }
        s.securityShown(simulating: isSimulated)
    }

    /// The switch change that waited for its PIN read ended with nothing sent (its read timed out or failed, its backstop,
    /// a second tap, the page left): the page's state goes out now, without it, so its switch stops showing as pending in
    /// the same turn as the words, and a tap meant to cancel can't land on a hold that is gone and start the change
    /// again (#1013 F01; Android: endHeld's completion refreshes MoreScreen). A drop or close leaves .ready, which
    /// publishes the page empty.
    func sessionHeldChangeEnded(_ s: Session) {
        guard s === session else { return }
        publishControls()
    }

    /// The PIN switch (BleController.enablePin; MoreScreen toasts the result). With a PIN read older than 10 s the change
    /// waits for Volt's own read and goes out after it, one tap (PinReadHold, #964).
    func enablePin(_ enabled: Bool) {
        guard !isSimulated else { securityMessage = SecurityText.pinChangeSimulation; return }
        guard let s = session else { securityMessage = TextCatalog.string("ble_status_not_connected"); return }
        shown(s.enablePin(enabled), toast: true)
    }

    /// Set handlebar PIN's last step: nil when the change is under way (the dialog closes and the page says so), else
    /// the dialog's error line (MoreScreen.setPin).
    func setPin(_ digits: String) -> String? {
        guard !isSimulated else { return SecurityText.pinChangeSimulation }
        guard let s = session, security.owner else { return SecurityText.pinReconnect }
        if s.pendingChange != nil { return SecurityText.pinWait }
        let request = s.setPin(digits)
        publishControls()
        catchUp()
        switch request {
        case .sent:
            securityMessage = Self.applying("pin")
            return nil
        case .notice(let words), .readingFirst(let words): return SecurityText.pinNotStarted(words)
        case .reading, .nothing, .held: return SecurityText.pinNotStarted(TextCatalog.string("ble_wait_current_change"))
        }
    }

    /// The proximity switch (BleController.set for "proximity_key"); turning it on waits for a fresh PIN read as the PIN
    /// switch does (one tap).
    func setProximity(_ on: Bool) {
        guard !isSimulated else { securityMessage = SecurityText.proximitySimulation; return }
        guard let s = session else { securityMessage = TextCatalog.string("ble_status_not_connected"); return }
        shown(s.setProximity(on ? 1 : 0), toast: true)
    }

    /// Pair this phone with scooter (BleController.bond): Android's checks in its order and words; where Android then
    /// asks the system to pair (createBond), the iPhone can't (no app may start a pairing): true means say so.
    func pair() -> Bool {
        guard !isSimulated else { securityMessage = SecurityText.pairSimulation; return false }
        guard let s = session else { securityMessage = TextCatalog.string("ble_status_not_connected"); return false }
        let request = s.bond()
        if case .nothing = request { return true }
        shown(request, toast: true)
        return false
    }

    private func shown(_ request: SecurityRequest, toast: Bool) {
        switch request {
        case .sent(let frame): if toast { securityMessage = Self.applying(frame.request.feature) }
        // Waiting for Volt's own PIN read: "Applying …" already, as BleController.holdForRead says.
        case .held(let feature): securityMessage = Self.applying(feature)
        case .notice(let words), .readingFirst(let words): securityMessage = words
        case .reading, .nothing: break
        }
        publishControls()
        catchUp()
    }

    /// BleController.begin's message: "Applying <control>…", the control's name as a sentence holds it (lower-cased in
    /// English only: Feature.inSentence, #981).
    static func applying(_ feature: String) -> String {
        TextCatalog.string("ble_applying", ScooterCommands.feature(feature)?.inSentence ?? feature)
    }

    // MARK: a proximity change across a drop (ProximityFollowUp; BleController.startRecheck, confirmRecheck, endRecheck)

    /// A sent proximity change whose link dropped: some scooters restart Bluetooth after taking it, so it is "not
    /// confirmed" until the reconnect's first status read says (never "cancelled"), when Volt is about to reconnect.
    func proximityDropped(_ s: Session) {
        guard let sent = proximitySent, recheck == nil else { return }
        proximitySent = nil
        let linkLoss: Bool
        switch s.state {
        case .failed(.linkLost), .failed(.signalLost), .failed(.writeTimedOut), .failed(.writeFailed): linkLoss = true
        default: linkLoss = false
        }
        let reconnect = linkLoss && phase == .reconnecting && mayReconnect()
        guard let next = ProximityFollowUp.afterDrop(key: ProximityFollowUp.KEY, sent: true, guided: false, reconnect: reconnect,
                                                     profileId: scooterID?.uuidString, serial: s.serial, request: sent.frame.request,
                                                     target: sent.frame.target, ack: false, sentMs: sent.ms, nowMs: scheduler.nowMs,
                                                     completion: nil) else { return }
        recheck = next
        recheckToken += 1
        noteEvent("Proximity change sent before the link dropped; confirming after reconnect")
        let token = recheckToken
        scheduler.after(ProximityFollowUp.RECHECK_WINDOW_MS + 250) { [weak self] in
            guard let self, self.recheck === next, self.recheckToken == token else { return }
            self.endRecheck(.EXPIRED, read: nil)
        }
        publishControls()
    }

    /// A PIN or proximity change that didn't go through, in Android's words on the Security page: the scooter refused it
    /// (BleController's "Change rejected"), it wasn't confirmed (the failed link's "Change not confirmed"; a proximity
    /// change being rechecked after its drop speaks for itself), or it was dropped before it was sent (the gate's reason,
    /// else "Cancelled before sending"). The session has already forgotten the PIN state after a refused PIN write or
    /// its own end, so the page shows the PIN as not read rather than as it was.
    func securityChangeEnded(_ outcome: ChangeOutcome) {
        // Its "Applying …" still waiting to be seen would now come after the answer (confirmed says nothing): it goes
        // (#888 r1 F01).
        if let feature = Self.feature(outcome), Self.securityFeatures.contains(feature) { onSecurityProgressEnded?(Self.applying(feature)) }
        let words: String?
        switch outcome {
        case .rejected(let feature, _) where ScooterConnection.securityFeatures.contains(feature):
            words = TextCatalog.string("ble_change_rejected")
        case .notConfirmed(let feature, _, _) where ScooterConnection.securityFeatures.contains(feature):
            words = recheck == nil ? TextCatalog.string("ble_failed_not_confirmed") : nil
        // Acknowledged but its readback can't be read: not confirmed either (ControlPanel's lock says the same).
        case .acceptedUnreadable(let feature) where ScooterConnection.securityFeatures.contains(feature):
            words = recheck == nil ? TextCatalog.string("ble_failed_not_confirmed") : nil
        case .cancelled(let feature, let reason) where ScooterConnection.securityFeatures.contains(feature):
            words = reason.map(CapabilityResolver.text) ?? TextCatalog.string("ble_result_cancelled")
        default:
            words = nil
        }
        guard let words else { return }
        securityMessage = words
        publishControls()
    }

    /// The Security page's two features (MutationGate.feature for the PIN and proximity kinds).
    static let securityFeatures: Set<String> = ["pin", ProximityFollowUp.KEY]

    /// The reconnect's first status read confirms the dropped change, or not.
    func confirmRecheck(_ s: Session) {
        guard let r = recheck else { return }
        let read = s.proximityValue
        endRecheck(r.judge(profileId: scooterID?.uuidString, serial: s.serial, read: read, nowMs: scheduler.nowMs), read: read)
    }

    /// Ends the recheck once, with its words (ProximityFollowUp.notice).
    func endRecheck(_ v: ProximityFollowUp.Verdict, read: Int?) {
        guard let r = recheck else { return }
        recheck = nil
        recheckToken += 1
        // endRecheck: the verdict's words on this scooter's row (Connection activity's results).
        // Only while the results are still this scooter's (BleController: r.profileId.equals(resultsProfileId)).
        if let result = r.result(v, read: read), r.profileId == activity.resultsProfile {
            panel.recordResult(ProximityFollowUp.KEY, CommandEvidence.recheckToken(result))
        }
        noteEvent("Proximity change after reconnect: " + v.rawValue.lowercased().replacingOccurrences(of: "_", with: " "))
        switch r.notice(v) {
        case .confirmed(let on)?: securityMessage = TextCatalog.string(on ? "ios_security_proximity_confirmed_on" : "ios_security_proximity_confirmed_off")
        case .notConfirmed?: securityMessage = TextCatalog.string("ios_security_proximity_not_confirmed")
        case nil: break
        }
        publishControls()
    }
}
