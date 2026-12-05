// What the charge recorder reads from the connection (ScooterService's ble.* reads in updateChargeCapture,
// observeAutoCharge and chargeCaptureBlocked), gathered on the main thread for ChargeRecordingController, and what the
// saved charges teach handed back to the live estimate.

import Foundation
import VoltKit

extension AppModel {
    func chargeFacts() -> ChargeRecordingController.Facts {
        var f = ChargeRecordingController.Facts()
        let selected = activeScooter
        f.profile = selected?.id.uuidString
        f.serial = selected?.serial
        f.riding = rides.recording
        f.mono = charges.clock.nowMs
        f.scheduledPause = scheduledChargePause()
        f.link = ChargeCapture.Link(selectedProfile: f.profile, savedSerial: f.serial, transportSerial: nil, boundProfile: nil,
                                    intentionalDisconnects: riderDisconnects, permissions: true, bluetoothOn: true, connected: false,
                                    ready: false, recoverable: true)
        guard let c = connection else { return f }
        f.simulating = c.isSimulated && c.phase != .closed
        f.setting = c.chosenCharger
        let bound = c.scooterID?.uuidString
        let up = AppModel.linkUp(c.phase)
        f.link = ChargeCapture.Link(selectedProfile: f.profile, savedSerial: f.serial, transportSerial: up ? c.serial : nil,
                                    boundProfile: c.isSimulated ? nil : bound, intentionalDisconnects: riderDisconnects,
                                    permissions: !Self.permissionLost(c.phase), bluetoothOn: !Self.bluetoothOff(c.phase),
                                    connected: up && !f.simulating, ready: c.phase == .ready, recoverable: Self.recoverable(c.phase))
        guard let s = c.session, up else { return f }
        let now = f.mono
        f.frame = Self.chargeFrame(s.telemetry, mono: now, wall: charges.wallNow())
        let ours = bound != nil && bound == f.profile
        f.linkedToActive = c.phase == .ready && ours && !f.simulating
        f.connected = !f.simulating
        f.selected = f.connected && ours
        let speed = s.speedSample
        f.movedAway = ChargeAutoRecordPolicy.movedAway(f.connected, speed.raw, speed.ms, now)
        if let state = f.frame?.state { f.liveCharging = ChargeAutoRecordPolicy.liveCharging(state, now) }
        if let estimator = c.chargeEstimator {
            f.physicalDetected = estimator.detectedCharger(now)
            f.labelDetected = estimator.labelDetectedCharger(now, setting: f.setting)
        }
        f.baselineModel = !ChargerDetection.supports(ModelRegistry.chargeReferenceProduct(s.descriptor))
        // Never in the middle of a try (or its restore), while an unfinished try may still be restored, or during a
        // compatibility check (ScooterService.java:853, ChargeAutoRecordPolicy.waits); and not during a schedule test.
        f.waits = chargeSchedule.controller.testing()
            || ChargeAutoRecordPolicy.waits(s.testing, !c.isSimulated && s.restoreOutstanding, c.checking)
        f.estimate = ChargingEstimate.recordingSnapshot(c.planningEstimate)
        return f
    }

    /// ScooterService.chargeFrame: every battery reading with its time and frame, as the journal takes it.
    static func chargeFrame(_ t: Telemetry, mono: Int64, wall: Int64) -> ChargeSessionStore.Frame {
        func value(_ key: String) -> ChargeSessionStore.Value? {
            guard let m = t.metric(key) else { return nil }
            return ChargeSessionStore.Value(m.numericValue, mono: m.updatedMs, source: m.sourceCmd)
        }
        return ChargeSessionStore.Frame(wall: wall, mono: mono, state: value("charging_state"), soc: value("battery_percent"),
                                        voltage: value("voltage_v"), current: value("current_a"), temperature: value("temperature_c"))
    }

    static func bluetoothOff(_ phase: ScooterConnection.Phase) -> Bool {
        if case .waitingForBluetooth(.off) = phase { return true }
        return false
    }
    static func permissionLost(_ phase: ScooterConnection.Phase) -> Bool {
        if case .waitingForBluetooth(let why) = phase { return why == .unauthorized || why == .unsupported }
        return false
    }
    /// BleController.recoverableConnectionLoss: a drop Volt reconnects from (not the owner's Disconnect, a stop or a closed link).
    static func recoverable(_ phase: ScooterConnection.Phase) -> Bool {
        switch phase {
        case .closed, .stopped, .idle: return false
        default: return true
        }
    }

    /// ScooterService.scheduledChargePause: Volt's own schedule (or its test) holds current off now.
    func scheduledChargePause() -> Bool {
        let controller = chargeSchedule.controller
        if controller.busy() || controller.testing() { return true }
        guard let plan = chargeSchedule.view else { return false }
        return (plan.doneByEnabled || plan.manualEnabled) && plan.startWallMs > 0
            && chargeSchedule.nowWall() < plan.startWallMs + ChargeScheduleController.START_GRACE_MS
    }

}

extension AppModel {
    /// The controller, wired to this model (AppModel's `charges`): facts from the connection, the work policy on every
    /// start and end, and the saved charges' lessons into the live estimate.
    func makeCharges() -> ChargeRecordingController {
        let controller = ChargeRecordingController(root: rides.root, settings: settings, clock: rides.clock)
        controller.facts = { [weak self] in
            guard let self else { return ChargeRecordingController.Facts() }
            self.syncLearned()
            let f = self.chargeFacts()
            // The same frames against the learned curves, for the charger tip (ScooterService.updateChargerDetection).
            self.estimateTips.observe(f)
            return f
        }
        // Every charge recording that starts or ends sets the gate's recording flag at once (BleController's).
        controller.onRecordingFlag = { [weak self] in self?.connection?.syncRecording() }
        controller.onRecordingChanged = { [weak self] in
            self?.objectWillChange.send(); self?.applyWorkPolicy()
            if let self { self.rides.chargeRecordingChanged(self.charges.recording) }
            // The charger in effect follows the recording's label at once (chargerBasis).
            self?.connection?.refresh()
        }
        controller.onSnapshot = { [weak self] _ in self?.syncLearned() }
        controller.onReferenceReset = { [weak self] in self?.connection?.chargeEstimator?.resetReference() }
        rides.chargeGate = { [weak self] in self?.releaseRideGate() ?? self?.chargeRideGate() }
        rides.releaseWaiting = { [weak self] in self?.releaseWaiting ?? false }
        controller.releaseWaiting = { [weak self] in self?.releaseWaiting ?? false }
        return controller
    }

    /// ScooterService.chargerBasis and setChargeCharger for this connection: a running recording's label that counts is
    /// the charger the estimate uses, and a choice made during an automatic recording relabels it (or is refused).
    func wireCharging(_ c: ScooterConnection) {
        c.chargeRecordingLabel = { [weak self, weak c] in
            guard let self, let c else { return nil }
            return self.charges.estimateLabel(profile: c.scooterID?.uuidString)
        }
        c.chargerChoice = { [weak self, weak c] charger in
            guard let self, let c else { return false }
            return self.charges.chooseCharger(charger, profile: c.scooterID?.uuidString)
        }
    }

    /// The connection's estimate learns from the latest snapshot once per snapshot (and again for a new connection).
    func syncLearned() {
        guard let c = connection, !c.isSimulated, c.learnedRevision != charges.snapshotRevision else { return }
        c.learnedRevision = charges.snapshotRevision
        c.learned = charges.snapshot
    }
}

extension AppModel {
    /// ScooterService.startRide's charge step: an automatic recording (ChargeAutoRecordPolicy.rideEndsRecording) is
    /// stopped as the rider's Stop (held) when the ride can then start; any recording still running refuses the ride.
    func chargeRideGate() -> String? {
        guard let active = charges.active else { return nil }
        let f = rideFacts()
        // An automatic charge would end for this ride, but the last ride's phone files are still being written: the
        // start waits for them, in its own words (#866 r1).
        if ChargeAutoRecordPolicy.rideEndsRecording(active.automatic) && phone.isSaving && !f.simulating && !rides.recording {
            return L.rideFinishing
        }
        if ChargeAutoRecordPolicy.rideEndsRecording(active.automatic) && !f.simulating && !phone.isSaving && rides.storageReady && f.ready
            && !rides.recording {
            charges.stop()
        }
        return charges.recording ? L.rideChargeRecording : nil
    }
}
