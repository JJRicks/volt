// Android's Identify (BleController.identifyModel), offered on the Controls page's "Limited controls on this model"
// banner while the connected scooter's model can't be told (IdentifyModel.limited): its refusals, then the connection's
// own search and reconnect (ScooterConnection.identify), and the notice after ("Model ID captured" or "not captured"),
// shown as Android's toast through the ride messages' line. Nothing here sends anything to a scooter.

import Foundation
import VoltKit

extension AppModel {
    /// The banner and its Identify pill (BleController.limitedBanner): a ready link to a model Volt can't identify yet,
    /// or whose advertised Model ID conflicts with its serial (#979). Never the simulation.
    func limitedModel(_ c: ScooterConnection?) -> Bool {
        guard let c, !c.isSimulated else { return false }
        return IdentifyModel.limited(c.session?.descriptor, ready: c.phase == .ready)
    }

    /// The Compatibility page's Identify (BleController.modelUnidentified: not identified yet and no conflict).
    func identifyOffered(_ c: ScooterConnection?) -> Bool {
        guard let c, !c.isSimulated, c.phase == .ready else { return false }
        return IdentifyModel.offered(c.session?.descriptor)
    }

    /// BleController.identifyModel. Returns the refusal, if any (its words are shown); nil when Identify started.
    @discardableResult
    func identifyModel() -> IdentifyModel.Refusal? {
        let c = connection
        let p = activeScooter
        let reasons = workReasons
        let configured = p.map { keys.keyStateForOwnerCheck($0.id) != .absent } ?? false
        let known = p.map { $0.peripheralID != nil || $0.hardwareAddress != nil } ?? false
        if let refusal = IdentifyModel.refusal(simulating: c?.isSimulated == true,
                                               recording: reasons.recording || reasons.chargeRecording || reasons.holding,
                                               changing: c?.session?.pendingChange != nil, checking: c?.session?.discovering == true,
                                               configured: configured, known: known) {
            if refusal != .simulation { rides.notify(refusal.words) }
            return refusal
        }
        guard let p, !stoppedForBackup else { return nil }
        countIntentionalDisconnect()
        // Android's scan for the saved scooter resumes its reconnects (connectDiscovered's resumeReconnects).
        offHoldReleased(p.id)
        let target: ScooterConnection
        if let c, c.scooterID == p.id {
            target = c
        } else {
            target = makeConnection(p.id, addPick: nil)
            use(target)
        }
        target.identify()
        return nil
    }

    /// Android's hardwareMatch for the scan: a peripheral, or the address its packet carries, that is a saved
    /// scooter's. Its packets reach Identify whatever they carry (BleController.scan's `known`).
    static func savedMatch(_ id: UUID, _ address: HardwareAddress?, among saved: [SavedScooter]) -> Bool {
        let candidate = ScooterCandidate(peripheralID: id, hardwareAddress: address, advertisedPid: nil)
        // Any saved scooter it matches lets the packet through (a tie only decides which key may go, later).
        return saved.contains { ScooterMatcher.basis(candidate, $0) != nil }
    }

    /// The notice after Identify.
    func wireIdentify(_ c: ScooterConnection) {
        c.onIdentified = { [weak self] captured in
            self?.rides.notify(captured ? IdentifyModel.capturedWords : IdentifyModel.notCapturedWords)
        }
    }
}
