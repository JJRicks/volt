// What the ride recorder reads from the connection (ScooterService's ble.* reads at each tick and change), gathered on
// the main thread for RideController.

import Foundation
import VoltKit

extension AppModel {
    func rideFacts() -> RideController.Facts {
        var f = RideController.Facts()
        let selected = activeScooter
        f.profile = selected?.id.uuidString
        f.serial = selected?.serial
        f.visible = backgroundStop.visible
        f.riderDisconnects = riderDisconnects
        f.chargeRecording = charges.recording
        guard let c = connection else { return f }
        let now = rides.clock.nowMs
        f.simulating = c.isSimulated && c.phase != .closed
        if f.simulating { return simulatedRideFacts(f, c, now: now) }
        let bound = c.scooterID?.uuidString
        if let s = c.session, AppModel.linkUp(c.phase) {
            let number = rides.connectionNumber(s)
            f.link = s.rideLink(profile: bound, transport: number)
            f.generation = number
            f.transport = s
            let speed = s.speedSample
            f.speedRaw = speed.raw; f.speedMs = speed.ms
            f.movingFast = ChargeAutoRecordPolicy.movedAway(true, speed.raw, speed.ms, now)
            let ours = bound != nil && bound == f.profile
            f.ready = c.phase == .ready && ours
            if c.phase == .ready { f.metrics = s.telemetry.metrics }
            if f.ready {
                f.mode = RideNames.modeLabel(s.telemetry.metric("driving_mode"),
                                             driveModeProduct: ModelRegistry.driveModeLabelProduct(s.descriptor), nowMs: now)
                if let state = s.telemetry.metric("charging_state") {
                    let value = ChargeSessionStore.Value(state.numericValue, mono: state.updatedMs, source: state.sourceCmd)
                    f.liveCharging = ChargeAutoRecordPolicy.liveCharging(value, now)
                    f.chargingMono = state.updatedMs
                }
                f.odometerKm = AppModel.fresh(s.telemetry.metric("odometer_km"), now)
                f.tripKm = AppModel.fresh(s.telemetry.metric("trip_km"), now)
            }
        } else {
            f.link = .down(AppModel.loss(c.phase))
            f.ownPause = c.pausedInBackground
        }
        return f
    }

    /// The simulation as a simulated ride sees it (iPhone-only): the simulated scooter is the ride's scooter, under
    /// RideController.simulationScooterId, with its readings, mode and counters; no charge facts (the charge rules
    /// never run in a simulation). Auto-record still skips the simulation (`simulating` stays set).
    private func simulatedRideFacts(_ base: RideController.Facts, _ c: ScooterConnection, now: Int64) -> RideController.Facts {
        var f = base
        f.profile = RideController.simulationScooterId
        f.serial = nil
        f.simulatedModel = (simulatedModel ?? SimulatorModels.find(nil, nil)).label
        guard let s = c.session, AppModel.linkUp(c.phase) else {
            f.link = .down(AppModel.loss(c.phase))
            return f
        }
        let number = rides.connectionNumber(s)
        f.link = s.rideLink(profile: RideController.simulationScooterId, transport: number)
        f.generation = number
        f.transport = s
        let speed = s.speedSample
        f.speedRaw = speed.raw; f.speedMs = speed.ms
        f.ready = c.phase == .ready
        guard f.ready else { return f }
        f.metrics = s.telemetry.metrics
        f.mode = RideNames.modeLabel(s.telemetry.metric("driving_mode"),
                                     driveModeProduct: ModelRegistry.driveModeLabelProduct(s.descriptor), nowMs: now)
        f.odometerKm = AppModel.fresh(s.telemetry.metric("odometer_km"), now)
        f.tripKm = AppModel.fresh(s.telemetry.metric("trip_km"), now)
        return f
    }

    /// ScooterService.scooterChangeUnavailable's recording rule: while a ride records, switching scooter, forgetting one
    /// or starting the simulation is refused with "Stop the current recording first".
    func refuseScooterChange() -> Bool {
        guard let why = scooterChangeUnavailable() else { return false }
        rides.notify(why)
        return true
    }

    /// MoreScreen.canChangeScooter's words: "starting" from the first open of the ride library until one has succeeded
    /// and recovered (a recovered ride
    /// belongs to the scooter it was recording), then "stop the recording first" while a ride records; nil when allowed.
    func scooterChangeUnavailable() -> String? {
        if rides.awaitingLibrary { return L.serviceStarting }
        if rides.recording || charges.recording { return L.stopRecordingFirst }
        // Android's next check, measuring, has no counterpart here; then a phone ride's stop still writing.
        return phone.isSaving ? L.waitRideSaving : nil
    }

    /// ScooterService.phoneSaving(): a phone ride's stop still writing keeps Volt's work going (WorkReasons.phoneSaving),
    /// under iOS's background time while it runs, and the policy runs again when it's done, so a ten-second stop that
    /// waited for it goes ahead then. Its end looks at the link again (auto-record held while it ran starts now).
    func wirePhoneSaving() {
        // A cold launch straight into the Live Activity's Stop can save before the scene installs holdBackgroundTime
        // (RootView, RestorationHost): the save then takes iOS's time itself (#854 r1).
        phone.backgroundTime = { [weak self] in self?.holdBackgroundTime ?? AppModel.phoneSavingTime }
        phone.onSavingChanged = { [weak self] in
            guard let self else { return }
            self.objectWillChange.send()
            guard !self.phone.isSaving else { self.applyWorkPolicy(); return }
            // The save is over. Auto-record held by it looks at the link first (#866 r1): that look is answered on the
            // rides' queue, so the work policy runs after it, and a ride it starts keeps the connection; nothing
            // started, the stop goes ahead then. iOS's time is held across that wait. The policy runs once.
            var applied = false
            let apply = { [weak self] in
                guard !applied else { return }
                applied = true
                self?.applyWorkPolicy()
            }
            // iOS ends its time before the rides' queue answers: Volt may be suspended any moment, so the policy runs
            // now, as the background stop's own time does (armBackgroundStop) (#885 r1 F01).
            let release = (self.holdBackgroundTime ?? AppModel.phoneSavingTime)?({ apply() })
            self.rides.linkChanged()
            guard release != nil else {
                // No time at all: the policy runs now too, unless auto-record's look is under way with the scooter moving,
                // when it waits for that look, so the ride it starts keeps the link (#907 r1 F01).
                // Otherwise main's order: the policy, then a look at the link as it now stands, so Volt's own pause is
                // seen at once and releases the rider's stop hold (#911 r1 F01).
                if self.rides.autoStartLikely {
                    self.rides.whenNoAutoStartUnderWay { apply() }
                } else {
                    apply()
                    self.rides.linkChanged()
                }
                return
            }
            // Two hops: a movement look queued right after the first (a new reading as the save ended) may start a ride
            // whose start reaches the main thread after the first hop's answer; the second waits for it (#885 r1 F02).
            // Then any automatic start still under way (queued later) is waited for too: a ride it starts is published
            // before the policy runs (#907 r1 F02).
            self.rides.afterQueuedWork { [weak self] in
                guard let self else { release?(); return }
                self.rides.afterQueuedWork { [weak self] in
                    guard let self else { release?(); return }
                    self.rides.whenNoAutoStartUnderWay {
                        apply()
                        release?()
                    }
                }
            }
        }
    }

    /// The save's own background time when the app's hold isn't installed yet (tests replace it).
    static var phoneSavingTime: ((_ expired: @escaping () -> Void) -> (() -> Void)?)? = VoltApp.holdBackgroundTime

    /// BleController.connected(): the transport's link is up (the owner check may still run).
    static func linkUp(_ phase: ScooterConnection.Phase) -> Bool {
        switch phase {
        case .checkingOwner, .opening, .ready: return true
        default: return false
        }
    }

    /// RideAutoStopPolicy.loss: the phone's Bluetooth off, no permission, or a drop Volt reconnects from.
    static func loss(_ phase: ScooterConnection.Phase) -> RideAutoStopPolicy.Loss {
        switch phase {
        case .waitingForBluetooth(let why):
            switch why {
            case .off: return RideAutoStopPolicy.loss(permissions: true, bluetoothEnabled: false, recoverable: true)
            case .unauthorized, .unsupported: return RideAutoStopPolicy.loss(permissions: false, bluetoothEnabled: true, recoverable: false)
            default: return .RECOVERABLE
            }
        case .closed, .stopped, .idle: return .UNRECOVERABLE
        default: return .RECOVERABLE
        }
    }

    /// ScooterService.rideDistance: a reading no older than RideStore.maxSensorAgeMs, else NaN.
    static func fresh(_ m: Metric?, _ now: Int64) -> Double {
        guard let m, let v = m.numericValue, m.updatedMs > 0, now >= m.updatedMs, now - m.updatedMs <= RideStore.maxSensorAgeMs else { return .nan }
        return v
    }
}
