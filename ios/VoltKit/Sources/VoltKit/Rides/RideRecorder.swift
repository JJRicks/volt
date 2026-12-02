// ScooterService.java's ride paths without Bluetooth or screens: starting a ride (beginRide), the once-a-second record
// (a committed sample of every Telemetry reading while the link takes readings; otherwise one GAP, the switch-off mark,
// and heartbeats), the automatic ends (RideAutoStopPolicy's three rules, a charge ending the ride by RideChargeRule),
// the one stop path with the short-ride rule and its Undo (RideHold), and the "Service ended" gap. The caller owns the
// clocks (wall and monotonic ms) and the link's facts; this never talks to the scooter.
//
// Left to the caller, as the Java service does them itself: auto-record's start gate (AutoStartPolicy, not ported yet),
// notifications and toasts, the phone GPS track, wake locks, the automatic export and RideAutoEnds' count (it takes
// `StopOutcome.endedByItself`).
import Foundation

public final class RideRecorder {
    /// The setting that switches the automatic ends (ScooterService.RIDE_AUTO_STOP), on by default.
    public static let autoStopKey = "ride_auto_stop"
    /// The gap reasons ScooterService writes.
    public static let switchedOffGap = "Scooter switched off", disconnectedGap = "Bluetooth disconnected", serviceEndedGap = "Service ended"
    /// How long an Undo offer made out of sight stands (ScooterService.UNDO_NOTICE_MS: the notice's 10 minutes).
    public static let undoNoticeMs: Int64 = 10 * 60 * 1000

    public let library: RideLibrary
    /// The process's charge rule (the service keeps one; auto-record reads it too).
    public let chargeRule: RideChargeRule
    /// RideStore.discardsShort(): only Android's validations keep short rides.
    public var discardsShort = true
    public private(set) var autoStop: RideAutoStopPolicy?
    private var gapMarked = false
    private var samples: Int64 = 0
    private var rideStartMono: Int64 = 0
    /// The ride the last stop discarded and still offers to bring back (ScooterService.undoOffer), and when.
    public private(set) var undoOffer: String?
    public private(set) var undoOfferedAt: Int64 = -1

    public init(library: RideLibrary, chargeRule: RideChargeRule = RideChargeRule()) {
        self.library = library
        self.chargeRule = chargeRule
    }

    public var isRecording: Bool { library.activeId != nil }

    /// What a stop did.
    public struct StopOutcome: Sendable {
        public let rideId: String
        public let reason: String
        public let summary: RideStore.Summary?
        /// Too short to keep: held for Undo (undoOffer names it).
        public let discarded: Bool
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

    /// The tick's recording step. While the link takes readings (up, the scooter on and pushing) every reading becomes one
    /// committed sample; otherwise the first tick writes one GAP (a switch-off with its mark, else a Bluetooth loss) and
    /// every tick a HEARTBEAT. Returns whether the service would ask the scooter for a refresh now (every second tick
    /// while connected).
    @discardableResult
    public func record(wallMs: Int64, monoMs: Int64, link: RideAutoStopPolicy.Link, metrics: [Metric]) throws -> Bool {
        guard isRecording else { return false }
        if !link.recordsReadings {
            if !gapMarked {
                try library.markGap(wallMs: wallMs, monoMs: monoMs, reason: link.switchedOff ? RideRecorder.switchedOffGap : RideRecorder.disconnectedGap)
                // The verdict's own drop never breaks the ride's coverage; a Bluetooth loss does.
                if link.switchedOff { library.markGapSwitchedOff() }
                gapMarked = true
            }
            try library.heartbeat(wallMs: wallMs, monoMs: monoMs)
            if link.connected { samples += 1; return samples % 2 == 0 }
            return false
        }
        gapMarked = false
        try library.sample(wallMs: wallMs, monoMs: monoMs, metrics: metrics)
        samples += 1
        return samples % 2 == 0
    }

    /// Feeds the automatic ends (observeRideAutoStop) on every change and tick. `profile` is the selected scooter, `serial`
    /// its saved serial (or the transport's); `enabled` is the ride_auto_stop setting; `intentionalDisconnects` the link's
    /// count of the rider's own disconnects, which cancel a countdown. odometerKm/tripKm: fresh readings or NaN.
    public func observeAutoStop(monoMs: Int64, link: RideAutoStopPolicy.Link, profile: String, serial: String?, enabled: Bool = true,
                                intentionalDisconnects: Int = 0, odometerKm: Double = .nan, tripKm: Double = .nan) {
        guard let id = library.activeId else { autoStop = nil; return }
        if autoStop == nil || !autoStop!.owns(id) {
            guard let ride = library.activeSummary, let serial, !serial.isEmpty, !ride.scooterId.isEmpty,
                  let policy = RideAutoStopPolicy(rideId: id, profile: ride.scooterId, serial: serial) else { autoStop = nil; return }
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

    /// A charge ends the ride (observeChargeEndsRide), checked on every change. `live` is the selected scooter's fresh
    /// charging reading (ChargeAutoRecordPolicy.liveCharging; nil when stale or not connected), `readingMono` its time,
    /// `movingFast` a fresh speed above the ridden-off threshold. Android posts the stop and checks again; the caller does
    /// that by calling again on its next turn, which this does in one go.
    public func observeCharge(profile: String?, live: Bool?, readingMono: Int64, movingFast: Bool, nowMs: Int64, wallMs: Int64,
                              phoneKm: (() -> Double?)? = nil) throws -> StopOutcome? {
        chargeRule.observe(profile: profile, live: live, nowMs: nowMs)
        guard let id = library.activeId else { return nil }
        if !chargeRule.tracks(id) { chargeRule.rideRecovered(id, startMs: -1, stored: RideChargeRule.Exempt.of(library.activeChargeExemption)) }
        let ends = chargeRule.endsRide(id, live: live, readingMs: live == nil ? -1 : readingMono, movingFast: movingFast)
        keepChargeStanding(chargeRule.exempt(id))
        guard ends else { return nil }
        chargeRule.stopTried(id)
        return try stop(reason: RideStore.stopCharging, wallMs: wallMs, monoMs: nowMs, phoneKm: phoneKm)
    }

    /// The one stop path: the rider's (reason ""), the automatic ends' and the charge's. A ride too short to keep is held
    /// for Undo and offered (undoOffer); older held rides past the day go.
    public func stop(reason: String = "", wallMs: Int64, monoMs: Int64, phoneKm: (() -> Double?)? = nil) throws -> StopOutcome? {
        guard let id = library.activeId else { return nil }
        autoStop = nil
        let summary = try library.stop(wallMs: wallMs, monoMs: monoMs, reason: reason, discardShort: discardsShort, phoneKm: phoneKm)
        let discarded = library.lastStopDiscarded
        if discarded { undoOffer = id; undoOfferedAt = monoMs }
        library.hold?.purge(nowWallMs: wallMs)
        return StopOutcome(rideId: id, reason: reason, summary: summary, discarded: discarded)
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

    /// The service is going away mid-ride: a GAP ("Service ended"); the next start recovers the journal.
    public func serviceEnded(wallMs: Int64, monoMs: Int64) {
        guard isRecording else { return }
        try? library.markGap(wallMs: wallMs, monoMs: monoMs, reason: RideRecorder.serviceEndedGap)
    }

    /// Writes the ride's standing to its journal when it changed (none written means NO), so a recovered ride keeps it.
    private func keepChargeStanding(_ standing: RideChargeRule.Exempt) {
        let stored = library.activeChargeExemption
        if stored == nil ? standing == .NO : stored == standing.rawValue { return }
        try? library.markChargeExemption(standing.rawValue)
    }
}
