// Port of AutoStartPolicy.java: when Volt starts a ride recording (auto-record) or opens riding mode (auto ride mode) on
// its own because the scooter started moving. The caller feeds it the connection, the switches and a monotonic clock; it
// never reads a clock or a sensor itself. Both are off by default and share one gate: connected, the switch on, and a
// fresh speed above zero.
//
// Holds (the Java's class comment has the full reasoning):
// - A recording the rider stops by hand holds auto-record; the automatic ends set no hold.
// - Backing out of riding mode holds auto ride mode.
// - Those two last until the riding session really ends: the scooter seen switched off, the link lost for real for
//   SESSION_END_MS, Volt's own background pause lasting OWN_PAUSE_END_MS, the scooter ridden off after such a pause
//   (observeSpeed), or the rider's own Disconnect.
// - A failed automatic start, and the automatic open of riding mode, hold until the next connection.
// Parity: ios/Parity/rides-recorder-v1.json ("autoStart").

public final class AutoStartPolicy {
    /// Settings switches, off by default.
    /// Names and defaults from the settings store (PrefsRegistry.App).
    public static let autoRecordKey = PrefsRegistry.App.autoRecordRides.name, autoRideModeKey = PrefsRegistry.App.ridingAutoOpen.name
    /// Lets auto-record also start while Volt is in the background; absent means off.
    public static let autoRecordBackgroundKey = PrefsRegistry.App.autoRecordBackground.name
    /// The Rides GPS route switch, on by default.
    public static let phoneGpsKey = PrefsRegistry.App.phoneGps.name
    /// Set while the rider's last answer to auto-record's location offer stands as a decline (this phone only).
    public static let locationAskedKey = PrefsRegistry.App.autoRecordLocationAsked.name
    /// The longest a speed reading may have been held.
    public static let speedFreshMs: Int64 = 3000
    /// A real loss this long ends the riding session.
    public static let sessionEndMs: Int64 = 2 * 60_000
    /// Volt's own background pause this long ends the session too.
    public static let ownPauseEndMs: Int64 = 30 * 60_000
    /// After a reconnect that followed Volt's own pause, a fresh speed above RIDE_ON_KMH for RIDE_ON_MS is a new ride.
    public static let rideOnKmh = 10.0
    public static let rideOnMs: Int64 = 3000

    private var linked = false, rideModeHeldByRider = false
    private var recordHeldByRider = false {
        didSet { if recordHeldByRider != oldValue { recordHoldChanged?(recordHeldByRider) } }
    }
    /// iPhone: each change of the rider's recording hold, so the app keeps it with the connection it belongs to (a
    /// Bluetooth relaunch is a new process on the same connection; Android's service keeps it in memory).
    public var recordHoldChanged: ((Bool) -> Void)?
    /// iPhone: a relaunch that took back the connection the hold was set on restores it.
    public func restoreRiderRecordHold() { recordHeldByRider = true; recordRelease = false }
    private var startFailed = false, autoOpened = false
    private var sessionEnded = false
    private var generation = 0
    private var lastLookMs: Int64 = -1
    private var lastDown = false, lastOwnPause = false
    private var lostMs: Int64 = 0, pausedMs: Int64 = 0
    private var controller: AnyObject?
    private var riderDisconnects: Int64 = 0
    private var recordRelease = false, rideModeRelease = false
    private var fastSinceMs: Int64 = -1

    public init() {}
    /// The process's one policy (the service's static AUTO_START), so a hold survives a recorder made again.
    nonisolated(unsafe) public static let shared = AutoStartPolicy()

    /// A current link reporting a speed above zero, received within speedFreshMs.
    public static func moving(connected: Bool, speedRaw: Int, sampleMs: Int64, nowMs: Int64) -> Bool {
        connected && speedRaw > 0 && sampleMs > 0 && nowMs >= sampleMs && nowMs - sampleMs <= speedFreshMs
    }

    /// Every connection change and service tick, before asking for a decision. `generation` is the transport's connection
    /// number; `controller` the transport (its Disconnect count starts again with it); `riderDisconnects` the rider's
    /// Disconnect count; `ownPause` the link is down because Volt paused it out of sight.
    public func observeLink(connected: Bool, generation: Int, nowMs: Int64, switchedOff: Bool, controller: AnyObject?,
                            riderDisconnects: Int64, ownPause: Bool) {
        let newLink = connected && (!linked || generation != self.generation)
        if newLink { startFailed = false; autoOpened = false }
        if controller !== self.controller { self.controller = controller; self.riderDisconnects = riderDisconnects }
        else if riderDisconnects != self.riderDisconnects { sessionEnded = true; self.riderDisconnects = riderDisconnects }
        if connected && switchedOff { sessionEnded = true }
        if lastLookMs >= 0 && lastDown && nowMs > lastLookMs {
            if lastOwnPause { pausedMs += nowMs - lastLookMs } else { lostMs += nowMs - lastLookMs }
        }
        if lostMs >= AutoStartPolicy.sessionEndMs || pausedMs >= AutoStartPolicy.ownPauseEndMs { sessionEnded = true }
        if connected {
            if pausedMs > 0 { recordRelease = true; rideModeRelease = true }
            lostMs = 0; pausedMs = 0
            if !switchedOff {
                if sessionEnded { recordHeldByRider = false; rideModeHeldByRider = false; recordRelease = false; rideModeRelease = false }
                sessionEnded = false
            }
        } else { fastSinceMs = -1 }
        // A fall between two looks with a link at both (a new connection number) is too short to count.
        lastDown = !connected && (linked || lastDown)
        lastOwnPause = lastDown && ownPause
        lastLookMs = nowMs
        linked = connected
        if connected { self.generation = generation }
    }

    /// Each speed sample, after observeLink: riding off after Volt's own pause ends each hold whose release is armed.
    public func observeSpeed(connected: Bool, speedRaw: Int, sampleMs: Int64, nowMs: Int64) {
        let fast = connected && Double(speedRaw) / 10.0 > AutoStartPolicy.rideOnKmh && sampleMs > 0 && nowMs >= sampleMs
            && nowMs - sampleMs <= AutoStartPolicy.speedFreshMs
        if !(recordRelease || rideModeRelease) || !linked || !fast { fastSinceMs = -1; return }
        if fastSinceMs < 0 || sampleMs < fastSinceMs { fastSinceMs = sampleMs; return }
        if sampleMs - fastSinceMs < AutoStartPolicy.rideOnMs { return }
        if recordRelease { recordHeldByRider = false }
        if rideModeRelease { rideModeHeldByRider = false }
        recordRelease = false; rideModeRelease = false
        fastSinceMs = -1
    }

    /// The rider ended a recording by hand.
    public func riderStoppedRecording() { recordHeldByRider = true; recordRelease = false }
    /// An automatic start was tried and failed.
    public func recordingStartFailed() { startFailed = true }
    /// The rider backed out of riding mode.
    public func riderLeftRidingMode() { rideModeHeldByRider = true; rideModeRelease = false }
    /// Riding mode was opened automatically.
    public func rideModeOpened() { autoOpened = true }

    public var recordHeld: Bool { recordHeldByRider || startFailed }
    public var rideModeHeld: Bool { rideModeHeldByRider || autoOpened }

    /// Whether auto-record is on for where Volt is now.
    public static func recordsNow(autoRecord: Bool, backgroundAllowed: Bool, onScreen: Bool) -> Bool { autoRecord && (onScreen || backgroundAllowed) }
    /// How Recording settings draws Start recording in the background.
    public static func backgroundSwitchDrawnOn(autoRecord: Bool, backgroundAllowed: Bool) -> Bool { autoRecord && backgroundAllowed }

    /// Whether to start a recording now.
    public func shouldRecord(enabled: Bool, moving: Bool, recording: Bool, chargeRecording: Bool, simulating: Bool, phoneSaving: Bool,
                             canStart: Bool) -> Bool {
        enabled && moving && !recordHeld && !recording && !chargeRecording && !simulating && !phoneSaving && canStart
    }

    /// Whether turning auto-record on should first offer the ride location prompt.
    public static func asksLocationFirst(phoneGps: Bool, simulating: Bool, riding: Bool) -> Bool { phoneGps && !simulating && !riding }
    /// Whether turning the GPS route switch on, with auto-record on, should offer the same prompt.
    public static func asksLocationOnGpsOn(autoRecord: Bool, simulating: Bool, riding: Bool) -> Bool {
        autoRecord && asksLocationFirst(phoneGps: true, simulating: simulating, riding: riding)
    }
    /// Whether Volt, on screen, should offer the location prompt because the permission is missing.
    public static func offersLocationOnScreen(autoRecord: Bool, phoneGps: Bool, hasLocation: Bool, declined: Bool, simulating: Bool,
                                              riding: Bool, screenClear: Bool) -> Bool {
        autoRecord && phoneGps && !hasLocation && !declined && !simulating && !riding && screenClear
    }
    /// The decline note after a request or a look at the permission.
    public static func declineNote(_ note: Bool, answered: Bool, hasLocation: Bool) -> Bool { !hasLocation && (note || answered) }

    /// Whether to open riding mode now.
    public func shouldOpenRidingMode(enabled: Bool, moving: Bool, screenClear: Bool) -> Bool {
        enabled && moving && !rideModeHeld && screenClear
    }
    /// Whether the app may open riding mode over what it is showing.
    public static func screenClear(resumed: Bool, windowFocused: Bool, ridingOpen: Bool, onboarding: Bool, inSetupOrEditor: Bool,
                                   textEntry: Bool) -> Bool {
        resumed && windowFocused && !ridingOpen && !onboarding && !inSetupOrEditor && !textEntry
    }
}
