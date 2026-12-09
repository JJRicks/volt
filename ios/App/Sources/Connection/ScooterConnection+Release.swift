// Release this scooter on a connection (BleController.releaseOwner, releaseReply, releaseTimeout, releaseQuickDrop):
// one admitted 0x50 through Session.releaseOwner, confirmed only by the scooter's own reply or by the scooter ending the
// link within OwnerRelease.QUICK_DROP_MS of the send. Released: the session has already ended itself and the link; this
// connection closes (no reconnect stays pending) and onReleased removes the scooter before anything could reconnect with
// a key the scooter no longer knows. Sent but unconfirmed: the connection closes and onReleaseHeld holds every
// automatic reconnect (ReleaseHolds) until the owner chooses. Refused or never sent: nothing changes.

import Foundation
import VoltKit

extension ScooterConnection {
    /// Sends Release this scooter to the connected scooter; `done` hears how it ended (on the main queue, once).
    func releaseOwner(done: @escaping (OwnerRelease.Outcome) -> Void) {
        func notSent(_ words: String?) {
            if let words { securityMessage = words }
            DispatchQueue.main.async { done(.NOT_SENT) }
        }
        guard !isSimulated else { return notSent(SecurityText.releaseSimulation) }
        guard let s = session, phase == .ready, releaseDone == nil else {
            // BleController.gate refuses it first: one release at a time (BUSY), else no connection (NOT_CONNECTED).
            logReleaseRefused(session, releaseDone != nil ? .busy : .notConnected)
            return notSent(TextCatalog.string("ble_status_not_connected"))
        }
        switch s.releaseOwner() {
        case .sent:
            releaseDone = done
            securityMessage = SecurityText.releasing
        case .notice(let words), .readingFirst(let words):
            // Refused by the gate (BleController.refused logs it with the decision's reason).
            let decision = s.releaseDecision
            if !decision.available { logReleaseRefused(s, decision.reason) }
            notSent(words)
        case .reading, .nothing, .held: notSent(nil)
        }
        publishControls()
        catchUp()
    }

    /// A release the gate refused, as its command event: OwnerRelease.KEY, REFUSED and the reason, nothing else.
    private func logReleaseRefused(_ s: Session?, _ reason: CapabilityResolver.Reason) {
        onCommand?(s, nil, CommandLog.release(.notSent(reason: reason), wallMs: Int64(Date().timeIntervalSince1970 * 1000)))
    }

    /// The session's word on the release (ChangeOutcome.release), judged once more for a link the scooter ended.
    func releaseEnded(_ s: Session, _ result: OwnerRelease.Outcome, sentMs: Int64?) {
        let done = releaseDone
        releaseDone = nil
        var outcome = result
        // The link ended with no reply: the scooter ending it quickly after the send is its answer (the UT5 MAX: ~88 ms).
        if result == .NOT_CONFIRMED, let sentMs, let drop = transport.lastDrop, drop.atMs >= sentMs {
            outcome = OwnerRelease.afterDrop(sent: true, nativeDrop: drop.native, adapterOn: drop.adapterOn, code: drop.code,
                                             sentMs: sentMs, dropMs: drop.atMs)
        }
        switch outcome {
        case .RELEASED:
            // End the link and any pending reconnect first, then forget the scooter (BleController.releaseReply's order).
            close()
            onReleased?()
        case .NOT_CONFIRMED:
            onReleaseHeld?()
            close()
        case .REJECTED, .NOT_SENT:
            break
        }
        publishControls()
        DispatchQueue.main.async { done?(outcome) }
    }
}
