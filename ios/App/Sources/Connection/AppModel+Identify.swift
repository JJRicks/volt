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

    /// The scooter pages' "Limited features on EU models" note (#1010; MainActivity.euModelsNoteShows): a ready link to an
    /// identified model whose serial region region-rules a control (ModelRegistry.regionLimitedBanner, the simulation
    /// included), a saved scooter to remember the × against, and not dismissed for it.
    func euModelsNoteShows(_ c: ScooterConnection?) -> Bool {
        guard let c, c.phase == .ready else { return false }
        let id = euModelsNoteProfile(c)
        let applies = ModelRegistry.regionLimitedBanner(c.session?.descriptor)
        let stored = id.map { (settings.object(forKey: EuModelsNote.key($0)) as? Bool) ?? false } ?? false
        let inSession = id.map { euNotesHiddenInSimulation.contains($0) } ?? false
        return EuModelsNote.shows(applies, id, EuModelsNote.dismissed(c.isSimulated, stored, inSession))
    }

    /// The note's ×: remembered for this saved scooter; while simulating, only for this session, never in the scooter's
    /// preferences or a backup (EuModelsNote.stored; MainActivity.dismissEuModelsNote).
    func dismissEuModelsNote() {
        guard let c = connection, let id = euModelsNoteProfile(c) else { return }
        if EuModelsNote.stored(c.isSimulated) { settings.set(true, forKey: EuModelsNote.key(id)) }
        else { euNotesHiddenInSimulation.insert(id) }
        objectWillChange.send()
    }

    /// The saved scooter the note's × is remembered against (BleController.profile): the connection's own, or while
    /// simulating the active saved scooter.
    private func euModelsNoteProfile(_ c: ScooterConnection) -> String? {
        let id = c.isSimulated ? activeScooter?.id.uuidString : c.session?.profileId
        return (id ?? "").isEmpty ? nil : id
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
