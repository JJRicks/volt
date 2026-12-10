// ScooterService.java's ride paths without Bluetooth or screens: starting a ride (beginRide), the once-a-second record
// (a committed sample of every Telemetry reading while the link takes readings; otherwise one GAP, the switch-off mark,
// and heartbeats), the automatic ends (RideAutoStopPolicy's three rules, a charge ending the ride by RideChargeRule),
// the one stop path with the short-ride rule and its Undo (RideHold), and the "Service ended" gap. The caller owns the
// clocks (wall and monotonic ms) and the link's facts; this never talks to the scooter.
//
// Auto-record (observeAutoStart) starts a ride on its own through AutoStartPolicy's gate and holds. Left to the caller,
// as the Java service does them itself: notifications and toasts, the phone GPS track, wake locks, the automatic export and RideAutoEnds' count (it takes
// `StopOutcome.endedByItself`).
import Foundation

public final class RideRecorder {
    /// The setting that switches the automatic ends (ScooterService.RIDE_AUTO_STOP), on by default.
    public static let autoStopKey = PrefsRegistry.App.rideAutoStop.name
    /// The gap reasons ScooterService writes.
    public static let switchedOffGap = "Scooter switched off", disconnectedGap = "Bluetooth disconnected", serviceEndedGap = "Service ended"
    /// How long an Undo offer made out of sight stands (ScooterService.UNDO_NOTICE_MS: the notice's 10 minutes).
    public static let undoNoticeMs: Int64 = 10 * 60 * 1000

    public let library: RideLibrary
    /// The process's charge rule (the service keeps one; auto-record reads it too).
    public let chargeRule: RideChargeRule
    /// The process's auto-record and auto ride mode holds (the service's AUTO_START): one for the whole process.
    public let autoStart: AutoStartPolicy
    /// RideStore.discardsShort(): only Android's validations keep short rides.
    public var discardsShort = true
    public private(set) var autoStop: RideAutoStopPolicy?
    private var gapMarked = false
    private var samples: Int64 = 0
    private var rideStartMono: Int64 = 0
    /// The ride the last stop discarded and still offers to bring back (ScooterService.undoOffer), and when.
    public private(set) var undoOffer: String?
    public private(set) var undoOfferedAt: Int64 = -1

    /// `autoStart` defaults to the process's one policy (AutoStartPolicy.shared), so a recorder made again keeps a hold.
    public init(library: RideLibrary, chargeRule: RideChargeRule = RideChargeRule(), autoStart: AutoStartPolicy = .shared) {
        self.library = library
        self.chargeRule = chargeRule
        self.autoStart = autoStart
    }

    public var isRecording: Bool { library.activeId != nil }

    /// What a stop did.
    public struct StopOutcome: Sendable {
        public let rideId: String
        public let reason: String
        public let summary: RideStore.Summary?
        /// Too short to keep: held for Undo (undoOffer names it).
        public let discarded: Bool
        /// The ride's scooter (the automatic end's policy profile), nil for a stop with no automatic end armed.
        public var profile: String? = nil
        /// The automatic end saw the scooter off on a live link (RideAutoStopPolicy.seenOffWhileLinked): OffReconnectHold.
        public var seenOffWhileLinked = false

        public init(rideId: String, reason: String, summary: RideStore.Summary?, discarded: Bool, profile: String? = nil,
                    seenOffWhileLinked: Bool = false) {
            self.rideId = rideId; self.reason = reason; self.summary = summary; self.discarded = discarded
            self.profile = profile; self.seenOffWhileLinked = seenOffWhileLinked
        }
        /// Parked, went quiet, no motion or charging: counts for RideAutoEnds, kept or not.
        public var endedByItself: Bool { summary?.endedByItself ?? false }
    }

    /// Starts a ride (beginRide): the configured current direction, then START with the phone's time zone. `byHand` and
    /// `liveCharging` give the ride its standing against a charge (noteRideStart). The caller has done the checks
    /// (connected, not charge recording, not already recording).
    @discardableResult
    public func start(scooterId: String, label: String, wallMs: Int64, monoMs: Int64, timeZone: String? = TimeZone.current.identifier,
                      byHand: Bool, liveCharging: Bool?) throws -> String {
        try library.setCurrentDirection(.POSITIVE_IS_DRAW)
        rideStartMono = monoMs
        let id = try library.start(scooterId: scooterId, label: label, wallMs: wallMs, monoMs: monoMs, timeZone: timeZone)
        gapMarked = false; samples = 0; autoStop = nil
        keepChargeStanding(chargeRule.rideStarted(id, startMs: monoMs, byHand: byHand, live: liveCharging))
        return id
    }

    /// The tick's recording step. While the link takes readings (up to the ride's own scooter, on and pushing) every
    /// reading becomes one committed sample; otherwise the first tick writes one GAP (a switch-off with its mark, else a
    /// Bluetooth loss; a link to another scooter is the ride's scooter gone) and every tick a HEARTBEAT. A ride takes
    /// readings only from its own scooter (the link's profile is the ride's scooterId). Returns whether the service would
    /// ask the scooter for a refresh now (every second tick while connected).
    @discardableResult
    /// `fast`: the confirmed faster readings for this frame (FastRecording.drain), written after it as FAST rows; a gap or
    /// heartbeat tick writes none (the caller clears them).
    public func record(wallMs: Int64, monoMs: Int64, link: RideAutoStopPolicy.Link, metrics: [Metric], fast: [RideStore.Fast] = []) throws -> Bool {
        guard let rideScooter = library.activeScooterId else { return false }
        lastRecordMono = monoMs
        if !RideRecorder.recordsFrame(link, rideScooter: rideScooter) {
            let ours = link.connected && link.profile == rideScooter
            if !gapMarked {
                let switchedOff = ours && link.switchedOff
                // The loss's kind is kept beside the journal, so a recovery bounds it as the live rule would have.
                try library.markGap(wallMs: wallMs, monoMs: monoMs, reason: switchedOff ? RideRecorder.switchedOffGap : RideRecorder.disconnectedGap,
                                    kind: link.loss?.rawValue)
                // The verdict's own drop never breaks the ride's coverage; a Bluetooth loss does.
                if switchedOff { library.markGapSwitchedOff() }
                gapMarked = true
            }
            try library.heartbeat(wallMs: wallMs, monoMs: monoMs)
            if link.connected { samples += 1; return samples % 2 == 0 }
            return false
        }
        gapMarked = false
        try library.sample(wallMs: wallMs, monoMs: monoMs, metrics: metrics, fast: fast)
        samples += 1
        return samples % 2 == 0
    }

    /// Whether a tick on `link` records a frame for the ride of `rideScooter` (its own scooter, connected and taking
    /// readings), else a gap and heartbeats (record()). The app drains the link's faster readings only for such a tick.
    public static func recordsFrame(_ link: RideAutoStopPolicy.Link, rideScooter: String?) -> Bool {
        guard let rideScooter else { return false }
        return link.recordsReadings && link.connected && link.profile == rideScooter
    }

    /// Feeds the automatic ends (observeRideAutoStop) on every change and tick. `profile` is the selected scooter and
    /// `serial` its saved serial. The policy is built only for the ride's own scooter: the selected one's saved serial when
    /// it is the ride's, else the link's transport serial when the link is bound to the ride's scooter; with neither, no
    /// policy yet (it is built when that scooter comes back). `enabled` is the ride_auto_stop setting;
    /// `intentionalDisconnects` the rider's own disconnects, which cancel a countdown. odometerKm/tripKm: fresh or NaN.
    public func observeAutoStop(monoMs: Int64, link: RideAutoStopPolicy.Link, profile: String, serial: String?, enabled: Bool = true,
                                intentionalDisconnects: Int = 0, odometerKm: Double = .nan, tripKm: Double = .nan) {
        guard let id = library.activeId else { autoStop = nil; return }
        if autoStop == nil || !autoStop!.owns(id) {
            guard let scooter = library.activeScooterId, !scooter.isEmpty else { autoStop = nil; return }
            var known = profile == scooter ? (serial ?? "") : ""
            if known.isEmpty && link.connected && link.profile == scooter { known = link.serial ?? "" }
            guard !known.isEmpty, let policy = RideAutoStopPolicy(rideId: id, profile: scooter, serial: known) else { autoStop = nil; return }
            autoStop = policy
            disconnectsAtStart = intentionalDisconnects
        }
        guard let policy = autoStop else { return }
        if !enabled || policy.profile != profile || intentionalDisconnects != disconnectsAtStart {
            policy.reset(); disconnectsAtStart = intentionalDisconnects; return
        }
        policy.observe(now: monoMs, link: link)
        if link.connected && !link.switchedOff { policy.distance(now: monoMs, odometerKm: odometerKm, tripKm: tripKm) }
    }
    private var disconnectsAtStart = 0

    /// After the tick's observation: ends the ride when one of the three rules is due (autoStopDue). `firstLossCode` gives
    /// the native code of the first loss since the quiet countdown began (ConnectionEventLog.firstLossCode; -1 for none).
    public func autoStopDue(nowMs: Int64, wallMs: Int64, link: RideAutoStopPolicy.Link, firstLossCode: (Int64) -> Int = { _ in -1 },
                            phoneKm: (() -> Double?)? = nil) throws -> StopOutcome? {
        guard let policy = autoStop else { return nil }
        let phoneOff = policy.quiet == .PHONE_BLUETOOTH_OFF
        let since = policy.quiet == .RESTART ? 0 : policy.quietSince
        let reason: String
        switch policy.due(now: nowMs, link: link) {
        case .PARKED: reason = RideStore.stopAutoParked
        case .QUIET: reason = RideStore.quietStopReason(disconnectCode: firstLossCode(since), phoneBluetoothOff: phoneOff)
        case .NO_MOTION:
            guard policy === autoStop, policy.owns(library.activeId) else { return nil }
            return try stop(reason: RideStore.stopAutoNoMotion, wallMs: wallMs, monoMs: nowMs, phoneKm: phoneKm)
        case .NONE: return nil
        }
        guard policy === autoStop, policy.owns(library.activeId), RideAutoStopPolicy.mayEnd(link) else { return nil }
        // A countdown the switch-off started is saved as a switch-off.
        return try stop(reason: policy.switchedOffCountdown ? RideStore.switchedOffStopReason() : reason, wallMs: wallMs, monoMs: nowMs, phoneKm: phoneKm)
    }

    /// The monotonic time of the last record step (a sample, gap or heartbeat) for the recording, or -1.
    public private(set) var lastRecordMono: Int64 = -1

    /// Before a step that follows a pause in the steps (the system suspended Volt): a countdown that fell due meanwhile
    /// ends the ride as of its deadline, judged on the link as it was last seen (`lastLink`), as the 1 s tick would have.
    /// Nil when nothing was overdue. iPhone-only (Android's tick never pauses).
    public func overdueStop(nowMs: Int64, wallMs: Int64, lastLink: RideAutoStopPolicy.Link, firstLossCode: (Int64) -> Int = { _ in -1 },
                            phoneKm: (() -> Double?)? = nil) throws -> StopOutcome? {
        guard let policy = autoStop, policy.owns(library.activeId), let deadline = policy.nextDeadline, deadline <= nowMs else { return nil }
        let at: Int64 = Swift.max(deadline, lastRecordMono)
        let wallAt: Int64 = wallMs - (nowMs - at)
        return try autoStopDue(nowMs: at, wallMs: wallAt, link: lastLink, firstLossCode: firstLossCode, phoneKm: phoneKm)
    }

    /// A charge ends the ride (observeChargeEndsRide), checked on every change. `live` is the selected scooter's fresh
    /// charging reading (ChargeAutoRecordPolicy.liveCharging; nil when stale or not connected), `readingMono` its time,
    /// `movingFast` a fresh speed above the ridden-off threshold. When the rule says the ride ends, this only posts the
    /// stop (returns true; chargeEndPosted names the ride), as Android posts it to its handler: the caller runs
    /// runPostedChargeEnd on its next turn with the readings current then, which checks again before saving.
    @discardableResult
    /// `profile` is the scooter the reading comes from (the selected scooter, linked): a reading from any scooter but the
    /// ride's is no reading for the ride, so it never ends or decides it.
    public func observeCharge(profile: String?, live: Bool?, readingMono: Int64, movingFast: Bool, nowMs: Int64) -> Bool {
        chargeRule.observe(profile: profile, live: live, nowMs: nowMs)
        guard let id = library.activeId else { return false }
        if !chargeRule.tracks(id) { chargeRule.rideRecovered(id, startMs: -1, stored: RideChargeRule.Exempt.of(library.activeChargeExemption)) }
        let ours = profile != nil && profile == library.activeScooterId
        let live = ours ? live : nil, movingFast = ours && movingFast
        let ends = chargeRule.endsRide(id, live: live, readingMs: live == nil ? -1 : readingMono, movingFast: movingFast)
        keepChargeStanding(chargeRule.exempt(id))
        guard ends, chargeEndPosted == nil else { return false }
        chargeEndPosted = id
        return true
    }
    /// The ride whose charge end is posted and not yet run, or nil.
    public private(set) var chargeEndPosted: String?

    /// The posted charge end (ScooterService 3108-3119): only for the same ride still recording, and only when the rule
    /// still says so with the readings current now (`live` nil when the link is gone or the reading stale). One try per
    /// ride: it is marked tried before the stop.
    /// `profile`: the scooter the current reading comes from; another scooter's reading is no reading (the ride stays).
    public func runPostedChargeEnd(profile: String?, live: Bool?, readingMono: Int64, movingFast: Bool, nowMs: Int64, wallMs: Int64,
                                   phoneKm: (() -> Double?)? = nil) throws -> StopOutcome? {
        guard let id = chargeEndPosted else { return nil }
        chargeEndPosted = nil
        let ours = profile != nil && profile == library.activeScooterId
        let live = ours ? live : nil, movingFast = ours && movingFast
        guard id == library.activeId,
              chargeRule.endsRide(id, live: live, readingMs: live == nil ? -1 : readingMono, movingFast: movingFast) else { return nil }
        chargeRule.stopTried(id)
        return try stop(reason: RideStore.stopCharging, wallMs: wallMs, monoMs: nowMs, phoneKm: phoneKm)
    }

    /// The one stop path: the rider's (reason ""), the automatic ends' and the charge's. A ride too short to keep is held
    /// for Undo and offered (undoOffer); older held rides past the day go.
    /// `heldAtWallMs`: the wall time now when the stop is dated earlier (a stale recovery): a ride held for Undo is
    /// stamped with it and older held rides are judged against it (#867 r2).
    /// `riderHold` false: the rider's stop holds no auto-record (the iPhone's simulated ride, whose hold would otherwise
    /// carry over to the real scooter connected after it).
    public func stop(reason: String = "", wallMs: Int64, monoMs: Int64, phoneKm: (() -> Double?)? = nil,
                     heldAtWallMs: Int64? = nil, riderHold: Bool = true) throws -> StopOutcome? {
        guard let id = library.activeId else { return nil }
        // After a failed write, a torn last record is removed first (RideStore.repairTail), so STOP never follows half a
        // row, whichever stop this is (the rider's, an automatic end, a charge). iPhone-only: Android's stop appends after it.
        if repairBeforeStop { try library.repairActiveTail() }
        let ended = autoStop
        autoStop = nil
        // The rider's own stop is the only one that holds auto-record, set before anything could start a new recording.
        if reason.isEmpty && riderHold { autoStart.riderStoppedRecording() }
        let heldAt = heldAtWallMs ?? wallMs
        let summary = try library.stop(wallMs: wallMs, monoMs: monoMs, reason: reason, discardShort: discardsShort, phoneKm: phoneKm,
                                       heldAtWallMs: heldAt)
        repairBeforeStop = false
        let discarded = library.lastStopDiscarded
        if discarded { undoOffer = id; undoOfferedAt = monoMs }
        // A stop at a time no phone could have written (a stale recovery's last row) purges nothing: its age would
        // overflow, or clear every held ride (#867 r1). The next open or stop purges.
        if DisplayTime.shows(heldAt) { library.hold.purge(nowWallMs: heldAt) }
        return StopOutcome(rideId: id, reason: reason, summary: summary, discarded: discarded, profile: ended?.profile,
                           seenOffWhileLinked: ended?.seenOffWhileLinked ?? false)
    }

    /// At launch, a recovered ride whose last row is older than the longest countdown (by the journal's own times, not
    /// memory) is finished as of that row, with the reason Android's restart countdown writes (went quiet, no loss
    /// code): Android's service restarts at once and ends it then, where iOS may not open Volt again for hours, and a
    /// scooter connecting later must start a new ride rather than extend this one. A recent last row resumes, as on
    /// Android. iPhone-only.
    public func finishStaleRecovery(nowWallMs: Int64) throws -> StopOutcome? {
        guard let last = library.activeLast, let tail = library.recoveredTail else { return nil }
        let bound: Int64 = RideAutoStopPolicy.recoveryBoundMs(linkDown: tail.linkDown, lastSpeedKmh: tail.lastSpeedKmh, gapKind: tail.gapKind)
        // A nonsense time (one that would overflow) counts as stale.
        let (age, overflow) = nowWallMs.subtractingReportingOverflow(last.wall)
        guard overflow || age > bound else { return nil }
        let reason: String = RideStore.quietStopReason(disconnectCode: -1, phoneBluetoothOff: false)
        // Held for Undo (too short) as of now, the recovery's time, never the last row's (possibly an impossible one,
        // which the hold would stamp as 1970 and purge at once): #867 r2.
        return try stop(reason: reason, wallMs: last.wall, monoMs: last.mono, heldAtWallMs: nowWallMs)
    }

    /// At launch, a recovered ride whose automatic end was announced (the iPhone planned "Ride ended automatically" for
    /// its countdown's deadline before iOS ended Volt) is finished as of that deadline once it has passed, so the ride
    /// file bears out what the notice said: the countdown's own reason (`reason`, countdownReason when it was planned;
    /// the went-quiet reason finishStaleRecovery writes for a plan that kept none), at the deadline, never before the
    /// last row. A deadline still ahead resumes the ride (the notice is taken back). iPhone-only.
    public func finishAnnouncedEnd(deadlineWallMs: Int64, nowWallMs: Int64, reason: String? = nil) throws -> StopOutcome? {
        guard let last = library.activeLast, nowWallMs >= deadlineWallMs else { return nil }
        let at = Swift.max(deadlineWallMs, last.wall)
        let (later, overflow) = at.subtractingReportingOverflow(last.wall)
        let mono = overflow ? last.mono : last.mono &+ later
        let saved: String = reason ?? RideStore.quietStopReason(disconnectCode: -1, phoneBluetoothOff: false)
        return try stop(reason: saved, wallMs: at, monoMs: mono)
    }

    /// The reason the running countdown (RideAutoStopPolicy.nextDeadline) would end the ride with, as autoStopDue words
    /// it (no loss code, as the tick's own call); nil with none running. iPhone-only.
    public var countdownReason: String? {
        guard let policy = autoStop else { return nil }
        switch policy.nextCountdown {
        case .PARKED: return policy.switchedOffCountdown ? RideStore.switchedOffStopReason() : RideStore.stopAutoParked
        case .QUIET:
            return policy.switchedOffCountdown ? RideStore.switchedOffStopReason()
                : RideStore.quietStopReason(disconnectCode: -1, phoneBluetoothOff: policy.quiet == .PHONE_BLUETOOTH_OFF)
        case .NO_MOTION: return RideStore.stopAutoNoMotion
        case .NONE: return nil
        }
    }

    /// After a stale recovery's save failed (Retry save): ends the ride where that recovery would have, as of the
    /// journal's last row with the automatic reason, never at the time of the retry. `nowWallMs`: the wall time now, for
    /// the Undo hold's stamp (#867 r2).
    /// `phoneKm`: the phone track's distance, as the recovery's own stop counts it (#1028 r2 F03).
    public func finishRecoveredAsStale(nowWallMs: Int64? = nil, phoneKm: (() -> Double?)? = nil) throws -> StopOutcome? {
        guard let last = library.activeLast else { return nil }
        let reason: String = RideStore.quietStopReason(disconnectCode: -1, phoneBluetoothOff: false)
        return try stop(reason: reason, wallMs: last.wall, monoMs: last.mono, phoneKm: phoneKm, heldAtWallMs: nowWallMs)
    }

    /// A write to the recording failed: the next stop repairs the journal's tail first.
    public var repairBeforeStop = false

    /// What auto-record looks at, on every Bluetooth change and service tick (ScooterService.observeAutoStart).
    public struct AutoStartLook {
        /// Connected to a real scooter (not the simulator), its connection number, whether it is switched off, the transport
        /// (a new one restarts the Disconnect count) and the rider's Disconnect count.
        public var linkUp: Bool, generation: Int, switchedOff: Bool, transport: AnyObject?, riderDisconnects: Int64
        /// The link is down because Volt paused it out of sight, and Volt is not on screen.
        public var ownPause: Bool
        /// The speed push (0.1 km/h) and its own time.
        public var speedRaw: Int, speedSampleMs: Int64
        /// The selected scooter's id, its fresh charging reading (nil: stale or none) and a fresh speed above the
        /// ridden-off threshold (ChargeAutoRecordPolicy.movedAway).
        public var profile: String?, liveCharging: Bool?, movingFast: Bool
        /// The switches (AutoStartPolicy.recordsNow's answer), whether a ride may start on this link (authenticated to the
        /// selected scooter) and what else is busy.
        public var enabled: Bool, canStart: Bool, chargeRecording: Bool, simulating: Bool, phoneSaving: Bool
        public init(linkUp: Bool, generation: Int, switchedOff: Bool = false, transport: AnyObject?, riderDisconnects: Int64 = 0,
                    ownPause: Bool = false, speedRaw: Int, speedSampleMs: Int64, profile: String?, liveCharging: Bool? = nil,
                    movingFast: Bool = false, enabled: Bool, canStart: Bool, chargeRecording: Bool = false, simulating: Bool = false,
                    phoneSaving: Bool = false) {
            self.linkUp = linkUp; self.generation = generation; self.switchedOff = switchedOff; self.transport = transport
            self.riderDisconnects = riderDisconnects; self.ownPause = ownPause; self.speedRaw = speedRaw; self.speedSampleMs = speedSampleMs
            self.profile = profile; self.liveCharging = liveCharging; self.movingFast = movingFast; self.enabled = enabled
            self.canStart = canStart; self.chargeRecording = chargeRecording; self.simulating = simulating; self.phoneSaving = phoneSaving
        }
    }

    /// Auto-record: feeds the holds, and starts a ride (silently) when the scooter moves, the switches allow it, nothing
    /// holds it and the scooter isn't charging or just did (RideChargeRule). A start that fails holds auto-record until
    /// the next connection. Returns the new ride's id, or nil.
    @discardableResult
    public func observeAutoStart(_ look: AutoStartLook, monoMs: Int64, wallMs: Int64, label: () -> String,
                                 timeZone: String? = TimeZone.current.identifier) -> String? {
        autoStart.observeLink(connected: look.linkUp, generation: look.generation, nowMs: monoMs, switchedOff: look.switchedOff,
                              controller: look.transport, riderDisconnects: look.riderDisconnects, ownPause: look.ownPause)
        autoStart.observeSpeed(connected: look.linkUp, speedRaw: look.speedRaw, sampleMs: look.speedSampleMs, nowMs: monoMs)
        chargeRule.observe(profile: look.profile, live: look.liveCharging, nowMs: monoMs)
        if chargeRule.blocksAutoRecord(profile: look.profile, nowMs: monoMs, movingFast: look.movingFast) { return nil }
        let moving = !look.simulating && AutoStartPolicy.moving(connected: look.linkUp, speedRaw: look.speedRaw, sampleMs: look.speedSampleMs, nowMs: monoMs)
        guard autoStart.shouldRecord(enabled: look.enabled, moving: moving, recording: isRecording, chargeRecording: look.chargeRecording,
                                     simulating: look.simulating, phoneSaving: look.phoneSaving, canStart: look.canStart),
              let profile = look.profile else { return nil }
        let id = try? start(scooterId: profile, label: label(), wallMs: wallMs, monoMs: monoMs, timeZone: timeZone, byHand: false,
                            liveCharging: look.liveCharging)
        if !isRecording { autoStart.recordingStartFailed() }
        return id
    }

    /// Undo: brings a held ride back as if it had been kept. False when it isn't held any more.
    public func undo(_ id: String, phoneFiles: [URL] = []) -> Bool {
        guard RideHold.validId(id) else { return false }
        if id == undoOffer { undoOffer = nil; undoOfferedAt = -1 }
        return library.restoreHeld(id, phoneFiles: phoneFiles)
    }
    /// The offer still standing at monoMs: within the notice's 10 minutes unless the screen took it (`onScreen`).
    public func currentUndoOffer(monoMs: Int64, onScreen: Bool = false) -> String? {
        guard let undoOffer else { return nil }
        return onScreen || monoMs - undoOfferedAt <= RideRecorder.undoNoticeMs ? undoOffer : nil
    }

    /// iPhone-only (council #1028 r2 F01): a simulated ride whose stop couldn't be written is set aside as its simulation
    /// ends (RideLibrary.abandonActive): nothing records on, and no Retry save waits. A real ride is never set aside.
    public func abandonSimulated(heldAtWallMs: Int64) -> Bool {
        guard RideStore.simulated(library.activeScooterId), library.abandonActive(heldAtWallMs: heldAtWallMs) else { return false }
        autoStop = nil
        repairBeforeStop = false
        return true
    }

    /// The service is going away mid-ride: a GAP ("Service ended"); the next start recovers the journal.
    public func serviceEnded(wallMs: Int64, monoMs: Int64) {
        guard isRecording else { return }
        // With the link still up this gap isn't a loss: a recovery bounds it as a link that was up (no motion's 10 min).
        try? library.markGap(wallMs: wallMs, monoMs: monoMs, reason: RideRecorder.serviceEndedGap,
                             kind: gapMarked ? nil : RideLibrary.RecoveredTail.serviceEnded)
    }

    /// Writes the ride's standing to its journal when it changed (none written means NO), so a recovered ride keeps it.
    private func keepChargeStanding(_ standing: RideChargeRule.Exempt) {
        let stored = library.activeChargeExemption
        if stored == nil ? standing == .NO : stored == standing.rawValue { return }
        try? library.markChargeExemption(standing.rawValue)
    }
}
