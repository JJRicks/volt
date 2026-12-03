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
    var pin: PinRules.PinState?
    var pinReadPending = false
    /// The status read's proximity bit, nil when not reported.
    var proximity: Int?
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
    /// The PIN switch: shown on/off from a good read; enabled for the owner with a PIN set and nothing waiting.
    var pinSwitch: Bool? { pin == nil || pin!.status != 0 ? nil : pin!.enabled }
    var pinSwitchEnabled: Bool { owner && !busy && pin != nil && pin!.status == 0 && pin!.configured }
    var proximitySwitchEnabled: Bool { ProximityFollowUp.switchEnabled(owner: owner, busy: busy, proximity: proximity, paired: paired, pinOn: pinOn) }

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
            return off
        }
        var out = SecurityState()
        out.live = true
        let pin = s.decision("pin")
        let ownerRole = s.runtime.owner ? 0 : 1
        out.shared = ownerRole != 0
        out.owner = ownerRole == 0 && (pin.available || pin.blockedByRide || pin.reason == .busy)
        out.pending = s.pendingChange?.request.feature
        out.busy = s.pendingChange != nil
        out.pin = s.pinState
        out.pinReadPending = s.pinReadPending
        out.proximity = s.proximityValue
        out.paired = s.bonded
        let near = s.decision("proximity_key")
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

    /// The PIN switch (BleController.enablePin; MoreScreen toasts the result).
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
            securityMessage = applying("pin")
            return nil
        case .notice(let words), .readingFirst(let words): return SecurityText.pinNotStarted(words)
        case .reading, .nothing: return SecurityText.pinNotStarted(TextCatalog.string("ble_wait_current_change"))
        }
    }

    /// The proximity switch (BleController.set for "proximity_key").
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
        case .sent(let frame): if toast { securityMessage = applying(frame.request.feature) }
        case .notice(let words), .readingFirst(let words): securityMessage = words
        case .reading, .nothing: break
        }
        publishControls()
        catchUp()
    }

    /// BleController.begin's message: "Applying <control>…".
    private func applying(_ feature: String) -> String {
        TextCatalog.string("ble_applying", (ScooterCommands.feature(feature)?.label ?? feature).lowercased())
    }
}
