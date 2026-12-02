// Port of ScooterService's charge recording paths without Android: startChargeRecording's checks and first sample,
// updateChargeCapture (one tick: the wrong scooter, the recovery policy, the 100% endpoint, a schedule pause, the
// charger stopping short of full, readings stopping) and finishChargeCapture, over a ChargeRecorder. The caller (the
// app's Bluetooth layer) supplies the frame, the clocks and the connection facts each tick and acts on the events
// returned (ask for a fresh status read, update the notice, show the outcome). No Java golden cases exist for this
// part: ScooterService needs Android. Its unit tests replay the same branches (ChargeCaptureTests).
import Foundation

public final class ChargeCapture {
    public typealias Store = ChargeSessionStore
    public let recorder: ChargeRecorder
    /// The running recording's recovery policy (startChargeRecording makes it; nil: none, the stop is CONNECTION_FAILED).
    public private(set) var recovery: ChargeRecoveryPolicy?
    /// When a charging=off reading at 99% or above was first seen (Android's chargeEndingMono), 0 for none.
    public private(set) var endingMono: Int64 = 0

    public init(recorder: ChargeRecorder) { self.recorder = recorder }

    /// What a tick asks of the caller.
    public enum Event: Equatable, Sendable {
        /// The recording ended (kept or not, Android's "not kept" for a short automatic recording).
        case stopped(Store.Stop, kept: Bool)
        /// Ask the scooter for a fresh status now (charging=off at 99%+: one bounded poll for the last percent).
        case refresh
        /// The recording's notice changed (paused, resumed, recovering).
        case notice
        case recoveryBegan, recoveryResumed
    }

    /// Why a recording cannot start now, as Android's chargeCaptureBlocked decides it (the caller's facts in order).
    public enum Blocked: String, Sendable { case simulation, finishRide, connectScooter, waitReadings, batteryFull }
    public static func blocked(simulating: Bool, riding: Bool, linkedToActive: Bool, frame: Store.Frame) -> Blocked? {
        if simulating { return .simulation }
        if riding { return .finishRide }
        if !linkedToActive { return .connectScooter }
        if !frame.usable() { return .waitReadings }
        if frame.soc!.value! >= 100 { return .batteryFull }
        return nil
    }

    /// Why the last start refused (nil after a start that ran). Android's startChargeRecording shows it as the status.
    public private(set) var refused: Blocked?

    /// Starts a recording (by hand when `automatic` is nil) and takes the first sample. Returns whether it is running.
    /// It applies blocked itself first, as Android's startChargeRecording calls chargeCaptureBlocked() right before it
    /// starts: a simulation, a ride, no link to this scooter, or an unusable frame starts nothing and writes nothing.
    /// A first sample the recorder refuses leaves no journal behind either.
    @discardableResult
    public func start(profile: String, serial: String, charger: Store.Charger, automatic: ChargeAutoRecordPolicy.Label? = nil,
                      detected: Store.Charger? = nil, frame: Store.Frame, wall: Int64, mono: Int64, disconnectSequence: Int64,
                      estimate: Store.Estimate?, simulating: Bool, riding: Bool, linkedToActive: Bool) throws -> Bool {
        if recorder.isActive { return false }
        refused = Self.blocked(simulating: simulating, riding: riding, linkedToActive: linkedToActive, frame: frame)
        if refused != nil { return false }
        // Android samples the frame read at the start's own instant, so the first sample is never refused there. A frame
        // stamped before the start (or past the longest session) would make the recorder stop itself with LIMIT, and a
        // stop makes room by pruning: refuse it before anything is written, so a start that records nothing costs nothing.
        if frame.mono < mono || frame.mono &- mono > Store.MAX_SESSION_MS { refused = .waitReadings; return false }
        do {
            if let label = automatic {
                try recorder.startAutomatic(profile: profile, charger: label.charger, source: label.source, setting: label.setting,
                                            detected: .some(detected), baseline: ChargeAutoRecordPolicy.baseline(label), wall: wall, mono: mono)
            } else {
                try recorder.start(profile: profile, charger: charger, wall: wall, mono: mono)
            }
            endingMono = 0
            recovery = ChargeRecoveryPolicy(profile: profile, serial: serial, startedMono: mono, disconnectSequence: disconnectSequence)
            let id = recorder.activeId
            if !(try recorder.sample(frame, estimate: estimate)) {
                // Refused: no journal stays, running or (when the refusal was the recorder's own LIMIT stop) saved.
                recorder.abandon(); recovery = nil; refused = .waitReadings
                if let id { try? FileManager.default.removeItem(at: recorder.library.url(id + ".csv")) }
                return false
            }
            return recorder.isActive
        } catch {
            recorder.abandon(); recovery = nil
            throw error
        }
    }

    /// Ends the recording (finishChargeCapture). Nil when none was running. A stop that fails still reports: the recording
    /// is over either way, so it is `.stopped(.error, kept: false)` (Android's "could not be finalized").
    @discardableResult
    public func finish(_ reason: Store.Stop) -> Event? {
        guard recorder.isActive else { return nil }
        endingMono = 0; recovery = nil
        do { return .stopped(reason, kept: try recorder.stop(reason)) }
        catch {
            recorder.abandonIfStillActive()
            return .stopped(.error, kept: false)
        }
    }

    private func limitReached() -> [Event] {
        endingMono = 0; recovery = nil
        return [.stopped(recorder.lastStop?.reason ?? .limit, kept: recorder.lastStop?.kept ?? false)]
    }

    /// The connection facts ChargeRecoveryPolicy.evaluate reads each tick.
    public struct Link: Sendable {
        public var selectedProfile, savedSerial, transportSerial, boundProfile: String?
        public var intentionalDisconnects: Int64
        public var permissions, bluetoothOn, connected, ready, recoverable: Bool
        public init(selectedProfile: String?, savedSerial: String?, transportSerial: String?, boundProfile: String?, intentionalDisconnects: Int64,
                    permissions: Bool, bluetoothOn: Bool, connected: Bool, ready: Bool, recoverable: Bool) {
            self.selectedProfile = selectedProfile; self.savedSerial = savedSerial; self.transportSerial = transportSerial
            self.boundProfile = boundProfile; self.intentionalDisconnects = intentionalDisconnects; self.permissions = permissions
            self.bluetoothOn = bluetoothOn; self.connected = connected; self.ready = ready; self.recoverable = recoverable
        }
    }

    /// One tick of a running recording (updateChargeCapture). `automatic` decides the charger pause's wait.
    public func update(mono: Int64, wall: Int64, frame: Store.Frame, link: Link, simulating: Bool, scheduledPause: Bool,
                       estimate: Store.Estimate?) -> [Event] {
        guard recorder.isActive else { return [] }
        var events: [Event] = []
        do {
            var stop: Store.Stop?
            if simulating { stop = .stopped }
            else if recorder.profile != link.selectedProfile { stop = .profileChanged }
            else if link.connected && (link.boundProfile == nil || recorder.profile != link.boundProfile) { stop = .profileChanged }
            else if recovery == nil { stop = .connectionFailed }
            else {
                let pause = recorder.holdsSchedulePause(scheduledPause, mono: mono)
                let result = recovery!.evaluate(now: mono, selectedProfile: link.selectedProfile, savedSerial: link.savedSerial,
                                                intentionalDisconnects: link.intentionalDisconnects, permissions: link.permissions,
                                                bluetoothOn: link.bluetoothOn, connected: link.connected, ready: link.ready,
                                                recoverable: link.recoverable, transportSerial: link.transportSerial, frame: frame)
                if let reason = result.stop { if let e = finish(reason) { events.append(e) }; return events }
                if result.beganRecovery { recorder.markGap(); endingMono = 0; events += [.recoveryBegan, .notice] }
                if result.resumed { events += [.recoveryResumed, .notice] }
                if !result.record {
                    if recorder.isActive && !recovery!.recovering && (mono < recorder.lastFreshMono || mono &- recorder.lastFreshMono > 30000) {
                        if let e = finish(.readingsStopped) { events.append(e) }
                    }
                    return events
                }
                let completed = try frame.usableCompletion() && recorder.sampleCompletion(frame, estimate: estimate)
                if !recorder.isActive { return events + limitReached() }
                if completed { stop = .complete }
                else if pause && Store.fresh(frame.state, mono) && frame.state!.value! == 0 {
                    endingMono = 0
                    if recorder.paused { recorder.heartbeat(mono: mono) } else { try recorder.pause(wall: wall, mono: mono); events.append(.notice) }
                    if !recorder.isActive { return events + limitReached() }
                } else if Store.fresh(frame.state, mono) && frame.state!.value! != 1 {
                    if frame.state!.value! == 0 && Store.fresh(frame.soc, mono) && frame.soc!.value! >= 99 {
                        if endingMono == 0 { endingMono = mono; events.append(.refresh) }
                        else if mono &- endingMono >= 5000 { stop = .chargingEnded }
                    } else if frame.state!.value! == 0 {
                        endingMono = 0
                        let off = try recorder.chargerStopped(wall: wall, mono: mono, maxMs: ChargeAutoRecordPolicy.chargerOffWaitMs(recorder.automatic))
                        if !recorder.isActive { return events + limitReached() }
                        if off == .paused { events.append(.notice) } else if off == .ended { stop = .chargingEnded }
                    } else { stop = .chargingEnded }
                } else {
                    endingMono = 0
                    if recorder.paused && frame.usable() { try recorder.resume(wall: wall, mono: mono); events.append(.notice) }
                    let sampled = try recorder.sample(frame, estimate: estimate)
                    if !recorder.isActive { return events + limitReached() }
                    if sampled && frame.soc!.value! >= 100 { stop = .complete }
                    else if mono < recorder.lastFreshMono || mono &- recorder.lastFreshMono > 30000 { stop = .readingsStopped }
                }
            }
            if let stop, let e = finish(stop) { events.append(e) }
        } catch {
            // A write that failed, a limit stop inside sample that could not finish included: the outcome is always reported.
            events.append(finish(.error) ?? .stopped(.error, kept: false))
        }
        return events
    }
}
