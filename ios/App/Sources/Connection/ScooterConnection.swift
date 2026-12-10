// One scooter connection: the transport (Bluetooth or the simulation), the VoltKit Session on it, and what the screens
// show. Session drives the owner check and the poll; this class only opens, reconnects and publishes.
//
// Background design (proved on hardware in phase 1's exit test, not here): every transport event is handed to the
// session first and then the scheduler catches up (DispatchSessionScheduler.runDue), so each wake from the scooter can
// send the next request even when iOS has held the app's timers. A dropped link is reopened with CoreBluetooth's
// pending connect, which never times out, so the phone reconnects whenever the scooter comes back.
//
// The key boundary: before the owner check goes out, the scooter in range must match the saved one by identifier or
// address (ScooterMatcher), or be the one picked in Add a scooter; after it, Session checks the serial.

import Combine
import Foundation
import os
import UIKit
import VoltBLE
import VoltKit

/// What a connection runs over: the scooter's link, plus how to open it.
protocol ConnectionTransport: AnyObject {
    var link: ScooterLink { get }
    var events: TransportEvents? { get set }
    var isSimulated: Bool { get }
    /// What's known about the scooter in range, once connected (for ScooterMatcher). nil for the simulation.
    var candidate: ScooterCandidate? { get }
    /// The advertised Model ID, if seen.
    var advertisedPid: String? { get }
    /// Starts connecting (or waits for Bluetooth, or searches first). Never times out.
    func open()
    /// The session for this connection: a simulated scooter answers it directly.
    func attach(_ session: Session)
    /// Stops for good: cancels a pending connect and closes the link.
    func shutdown()
    /// Identify (BleController.identifyModel): the link or pending connect closes, then a search for this saved scooter
    /// that connects only to an advertisement carrying a model ID. The simulation has none (never offered there).
    func identify()
    /// The marker of the model ID read with the advertised one (AdvertisedIdentity: -1 a fallback ID), if seen.
    var advertisedMarker: Int { get }
    /// Find it nearby ended: forget the confirmed target; unless it was found (now the saved scooter), its peripheral too.
    func endFind(found: Bool)
    /// The last link's negotiated ATT MTU, nil before any link came up (the simulation has none).
    var mtu: Int? { get }
    /// How the link last ended (Release's quick-drop rule), nil when the transport can't say.
    var lastDrop: LinkDrop? { get }
}

extension ConnectionTransport {
    var mtu: Int? { nil }
    func endFind(found: Bool) {}
    var lastDrop: LinkDrop? { nil }
    func identify() { open() }
    var advertisedMarker: Int { -1 }
}

/// Transport events, delivered on the main queue.
protocol TransportEvents: AnyObject {
    func transportSearching()
    func transportConnecting()
    func transportReady()
    func transportReceived(_ bytes: [UInt8])
    func transportWriteFinished(_ success: Bool)
    func transportLost()
    /// The link ended for this reason (the report diagnostics' connection event); a transport that can't tell calls
    /// transportLost(), a drop.
    func transportLost(_ reason: ConnectionEventLog.Reason)
    /// The same, with the platform's error code (the connection log's status_code), -1 without one.
    func transportLost(_ reason: ConnectionEventLog.Reason, code: Int)
    func transportUnavailable(_ why: BluetoothAvailability)
    /// The link is up at the address tried (didConnect, Android's STATE_CONNECTED), before it is ready.
    func transportLinked()
    /// The device lacks the scooter's service or characteristics (ScooterServices.Verdict.unsupported), with
    /// BleController's code: Android stops with "Unsupported scooter" and never retries.
    func transportUnsupported(code: Int)
}

extension TransportEvents {
    func transportLost(_ reason: ConnectionEventLog.Reason) { transportLost() }
    func transportLost(_ reason: ConnectionEventLog.Reason, code: Int) { transportLost(reason) }
    func transportLinked() {}
    func transportUnsupported(code: Int) { transportLost(.SERVICE_DISCOVERY_FAILED, code: code) }
}

enum BluetoothAvailability: Equatable { case unknown, ready, off, unauthorized, unsupported }

final class ScooterConnection: ObservableObject, SessionDelegate, TransportEvents {
    enum Phase: Equatable {
        case idle
        case waitingForBluetooth(BluetoothAvailability)
        case searching
        case connecting
        case reconnecting
        case checkingOwner
        case opening
        case ready
        /// Stopped: needs the owner (a refused key, another scooter, no key).
        case stopped(String)
        case closed
    }

    let scooterID: UUID?
    /// The scooter's name as Home shows it; a rename (the Scooter card's Scooter name) changes it in place, as Android
    /// rebuilds Home after renameScooter.
    @Published private(set) var title: String
    func renamed(_ name: String) { title = name }
    /// BleController's message while it waits to retry (State.WAITING): "Timed out · retrying" from the connect timeout
    /// until the next attempt begins (connect() resets it), the link comes up, or the connection is ready, stops or closes.
    /// The connection details show it under "Retrying…" and setup under its checklist, as Android does.
    @Published private(set) var retryNote: String?
    @Published private(set) var phase: Phase = .idle {
        didSet {
            guard phase != oldValue else { return }
            // An earlier Home tap's note goes with the link (a tap still waiting says why it went back instead), and a
            // note left by the drop ("Connection lost") goes when the link is back: Android toasts it once (#767 r2).
            if (oldValue == .ready || phase == .ready) && !homeLockQueue.waiting { homeLockNote = nil }
            // Readings are live only while the session is open: leaving .ready dims them at once.
            if phase == .ready || oldValue == .ready { refresh() }
            if phase == .checkingOwner { armOwnerCheckDeadline() }
            // A retry's words go with the attempt they describe: ready, a stop, a close or Bluetooth going away ends it.
            if !ScooterConnection.trying(phase) { retryNote = nil }
            attemptPhase(from: oldValue)
            if let line = ScooterConnection.eventLine(phase) { noteEvent(line) } // Data › Diagnostics' events
        }
    }
    /// BleController's event list (Data › Diagnostics' Recent connection events): memory only, the last 180, in the app's
    /// one activity record (AppModel's), so a fresh connect keeps it.
    var events: DiagnosticsEventLog { panel.activity.events }
    /// The app's events and command results (About › Connection activity), shared by every connection AppModel makes;
    /// set before start(). Taking it is this connection's loadResults: the same scooter's results stay, another's go (a
    /// simulation, with no scooter, starts clean).
    var activity: ConnectionActivityRecord {
        get { panel.activity }
        set {
            panel.activity = newValue
            newValue.loadResults(scooterID?.uuidString)
        }
    }
    @Published private(set) var readings = DashboardReadings.empty
    /// When the scooter last sent anything this app saw (wall clock), for "last seen".
    @Published private(set) var lastSeen: Date?
    @Published private(set) var ownerCheckVariant = ""
    @Published private(set) var serial: String?
    /// The lock bar and the Controls page (ControlPanel over this connection's session).
    @Published private(set) var controls = ControlPanel.Snapshot.empty {
        didSet { if controls.lock.note != oldValue.lock.note { lockNoteSaid.controls = messageCount?() ?? 0 } }
    }
    /// The app's message count (RideController.lastMessageSerial), set by the app: when each lock note appeared, so riding
    /// mode never floats an older note over a message said after it (#1063 F3).
    var messageCount: (() -> Int)?
    /// The message count when the controls' lock note and Home's queue's note last changed (messageCount).
    private(set) var lockNoteSaid = (controls: 0, home: 0)
    /// The Security page's PIN and proximity rows (ScooterConnection+Security.swift), refreshed with the controls.
    @Published private(set) var security = SecurityState.empty
    /// The last proximity bit read and whether the model maps proximity (SecurityState.proximityKept, proximityMapped).
    var proximityKept: Int?
    var proximityMapped = false
    /// The Security page's latest words (Android's toast after a PIN, pairing or proximity tap, or the session's notice).
    @Published var securityMessage: String?
    /// The Release this scooter in flight: its completion (ScooterConnection+Release.swift).
    var releaseDone: ((OwnerRelease.Outcome) -> Void)? {
        didSet { if (releaseDone == nil) != (oldValue == nil) { onReleaseWaiting?(releaseDone != nil) } }
    }
    /// A release began or stopped waiting for the scooter's reply (an automatic start already queued sees it).
    var onReleaseWaiting: ((Bool) -> Void)?
    /// A release was confirmed: forget this scooter and its key now (the connection has already closed).
    var onReleased: (() -> Void)?
    /// A release went out unconfirmed: hold every automatic reconnect to this scooter (ReleaseHolds).
    var onReleaseHeld: (() -> Void)?
    /// Whether a release of this scooter is held (BleController.releaseHeld): Home's and the page headers' line say so.
    var releaseHeld: () -> Bool = { false }
    /// The Security page's words, shown app-wide as they arrive (AppModel.wireSecurityNotices).
    var securityWatch: AnyCancellable?
    /// A proximity change sent on this connection: its frame and when it went out (for a recheck after a drop).
    var proximitySent: (frame: MutationFrame, ms: Int64)?
    /// A proximity change whose link dropped before it was confirmed, judged at the reconnect's first status read.
    var recheck: ProximityFollowUp.Recheck?
    var recheckToken = 0
    /// The charging view while the scooter charges (Android's charging hero), nil otherwise: never shown unless the
    /// estimate says charging, which needs a fresh charging_state of 1.
    @Published private(set) var charging: ChargingDisplay?
    /// The time tile's chosen reading (ChargeTimeReadings.LIMIT or FULL), kept per saved scooter.
    @Published private(set) var chargeTimePreferred = ChargeTimeReadings.LIMIT
    /// Closed by the ten-second background stop (BleController.suspend's "Paused in background"), not by the owner.
    @Published private(set) var pausedInBackground = false
    /// The last stop's note for the owner (a refused key, another scooter, no key): it stays, through the automatic
    /// reconnect and a later connection, until the owner dismisses it (dismissNote).
    @Published private(set) var heldNote: String?
    /// The failure behind the last stop (nil for a stop without one): the connection details' owner-key link
    /// (MainActivity.showConnectionDetails: OWNER_REJECTED).
    private(set) var stopFailure: SessionFailure?
    var isSimulated: Bool { transport.isSimulated }

    /// Called once per session when it opens (serial read), to update the saved scooter.
    var onOpened: ((_ serial: String, _ candidate: ScooterCandidate?, _ advertisedPid: String?) -> Void)?
    /// The scooter took the key (the owner check passed: Android's authenticated), before the serial and status are read.
    /// Not on a find (its key goes to a scooter not yet proven to be this one).
    var onOwnerAccepted: (() -> Void)?
    /// A find's link is ready with the saved serial: words refusing it when another saved scooter has this address or
    /// serial (BleController.remember's hardwareMatch, FindNearby's OTHER_SAVED), decided before anything is saved.
    var onFindRefused: ((_ serial: String, _ candidate: ScooterCandidate?) -> String?)?
    /// Called when the connection stops for the owner (a refused key, another scooter, no key), with the failure if the
    /// session gave one. It may return words to show instead of the default.
    var onStopped: ((_ failure: SessionFailure?) -> String?)?
    /// The records of keys Volt made (NewOwnerKey: app_settings "made_owner_key" + scooter): a made key is tied to the
    /// first scooter offered it, on disk before the owner check, and goes to no other until that one refuses it. Nil:
    /// no made-key rule (tests that don't need it).
    var madeKeys: NewOwnerKey.Records?
    /// The same rule for any other key setup gave (AccountKeyOffers: typed, scanned, from a file or an account number),
    /// in its own store.
    var accountKeys: NewOwnerKey.Records?
    /// The device-local record of Experimental controls tries (AppModel's TestJournal), given to each session. Nil: no
    /// try can start (tests that don't need it, and the simulation, whose tries are plain changes).
    var testJournal: TestJournal?
    /// Where this phone keeps each tie's peripheral identifier (KeyTie.PERIPHERALS); nil keeps none.
    var tieDefaults: UserDefaults?
    /// Whether the key this connection offers is a pending one (a key update), not the profile's saved key: the made-key
    /// tie and its refusal (NewOwnerKey) are about the saved made key only.
    var offeringPending: () -> Bool = { false }

    /// How long an owner check may wait for the scooter's answer once its frame is written (the write itself has
    /// Session.writeTimeoutMs). Then the attempt fails and reconnects, as a lost link does.
    static let ownerCheckDeadlineMs: Int64 = 8_000

    let transport: ConnectionTransport
    let scheduler: SessionScheduler
    private let keyFor: () -> OwnerIdentity?
    /// The Keychain refused the read (before the first unlock after a restart): the key is there, not readable yet.
    private let keyUnreadable: () -> Bool
    /// The link is ready and the owner check waits for the key to become readable (keyBecameReadable).
    private(set) var waitingForKey = false
    /// The saved scooter's role, read when the owner check goes out (BleController: Protocol.auth(identity, 1,
    /// profile.role)): a shared rider's key checks in as role 1. The owner's by default (the simulation, tests).
    var roleFor: () -> OwnerRole = { .owner }
    private let saved: () -> SavedScooter?
    private let allSaved: () -> [SavedScooter]
    private let addPick: UUID?
    /// Find it nearby: the peripheral the owner picked and confirmed for this saved scooter, at an address that isn't its
    /// saved one (FindNearby.pick's FIND). Only that peripheral may get the key, its serial must be the saved one
    /// (Session's expectedSerial) before anything is saved, and a link that ends first is never retried.
    /// One attempt only (Android's findAttempt: "a later connection is never a find"): any end of the find (found,
    /// another serial, unchecked, a stop or a close) clears it and the transport's target, so a later Connect, Try again
    /// or automatic connection goes to the saved scooter as usual.
    private(set) var findPick: UUID?
    /// The words of a find that ended (found, another serial, unchecked), for the find sheet's caller.
    @Published private(set) var findNotice: String?
    private let log = Logger(subsystem: "com.jjricks.volt", category: "connection")
    private(set) var session: Session?
    private var userClosed = false
    private var opened = false
    /// The last session's readings, kept after it ends so they stay on screen (dimmed) while reconnecting.
    private var telemetry: Telemetry?
    private(set) var driveModeProduct = 0
    private var powerSign = PowerSign()
    private var deadlineToken = 0
    /// Every lock and control change goes through here, to Session.lock and Session.change (the gate and readback).
    let panel = ControlPanel()
    /// This scooter's charging estimate (Android's ScooterService composition): one per connection, its setup from the
    /// saved scooter and the session's model. No learned curves or usable capacity yet: the iPhone keeps no charges.
    private(set) var chargeEstimator: ChargeEstimator?
    /// What the saved charges teach (ChargeRecordingController's snapshot): this scooter's learned curves and usable
    /// capacity go into the estimate's setup (ScooterService.learnedCurve, usableCapacity). Never for the simulation.
    /// The snapshot's revision last taken (AppModel.syncLearned).
    var learnedRevision = -1
    var learned: ChargeSessionStore.Snapshot? {
        didSet {
            guard let estimator = chargeEstimator, !isSimulated else { return }
            estimator.setup = learnedSetup(estimator.setup)
            refresh()
        }
    }
    private func learnedSetup(_ setup: ChargeEstimator.Setup) -> ChargeEstimator.Setup {
        guard !isSimulated, let learned else { return setup }
        return learned.learned(into: setup)
    }
    /// The latest computed charging estimate (its planning minutes and pack model), for the charge schedule's context.
    private(set) var planningEstimate: ChargingEstimate.Result?
    /// The estimate every screen shows (held at plug-in), for Live charging's card (ScooterService.chargingEstimate).
    private(set) var shownEstimate: ChargingEstimate.Result?

    /// Widgets Home's Charging card (refreshCharging): Charging power and the charge time, also while not charging.
    var chargingCard: ChargingTiles { ChargingTiles.make(shownEstimate, noChargeLimit: chargeLimitless) }

    /// A model with no charge limit of its own: the open session's descriptor, or before one (an offline saved
    /// scooter) the saved serial and Model ID, so a saved GT3 Max's card says "Time to full (est.)" rather than "Time to
    /// 100% if uncapped" (#891 r1 F01).
    var chargeLimitless: Bool {
        if noChargeLimit { return true }
        guard let mine = saved() else { return false }
        return ModelRegistry.noChargeLimit(DeviceDescriptor.of(serial: mine.serial, advertisedPid: mine.advertisedPid,
                                                               advertisedWallMs: mine.advertisedPid.isEmpty ? 0 : 1))
    }
    /// Hears every finished change of this connection's sessions (the charge schedule's driver).
    var onChangeFinished: ((Session, ChangeOutcome) -> Void)?
    /// The report diagnostics' feeds (AppModel+Diagnostics): a connection event (BleController.recordDiagnostic's
    /// reason and code, and the phase it happened in), and each change's end or refusal as its command event.
    var onDiagnostic: ((ConnectionEventLog.Reason, Int, ConnectionEventLog.Phase) -> Void)?
    var onCommand: ((Session?, ChangeOutcome?, CommandLog.Command?) -> Void)?
    /// Hears each change's frame as it goes out (the charge schedule's `sent`).
    var onChangeSent: ((Session, MutationFrame) -> Void)?
    /// Keep the scooter on while charging hears every finished change too (its own writes' outcomes; KeepOnHub).
    var onKeepOnFinished: ((Session, ChangeOutcome) -> Void)?
    /// Told the feature of every change the owner makes that the gate admits, sent or already set (BleController's
    /// onUserChange): Keep the scooter on lets the rider's own lock duration win.
    var onRiderChange: ((String) -> Void)?
    /// The charging view's time left (to the limit when there is one, else to 100%), in minutes: Home's keep-on
    /// suggestion compares the lock duration with it (DashboardScreen's minutesLeft).
    private(set) var minutesLeft: Double?
    /// The session clock (readings' updatedMs and the estimator use it).
    var nowMs: Int64 { scheduler.nowMs }
    /// The model facts the charging view needs, from the open session's descriptor.
    private var noChargeLimit = false, chargeAlertsOffered = false
    /// The model of the last session this connection opened, kept after it closes: the last known values stay on Home,
    /// and their words (a sentinel, a shown value) come from the model's rules (controlVariant).
    private var lastDescriptor: DeviceDescriptor?

    /// The model rules a control's value is read by (its variant: the sentinel's and the shown values' labels): the open
    /// session's, else the last session's model, else the saved scooter's, so a last known "Default (80%)" stays
    /// labelled after a disconnect (#949 F01). Nil with no model known.
    func controlVariant(_ key: String) -> FeatureVariant? {
        if let s = session { return s.decision(key).variant }
        let mine = saved()
        let d = lastDescriptor ?? mine.map {
            DeviceDescriptor.of(serial: $0.serial, advertisedPid: $0.advertisedPid, advertisedWallMs: $0.advertisedPid.isEmpty ? 0 : 1)
        }
        return d.flatMap { CapabilityResolver.decide(key, $0, nil, nil).variant }
    }
    /// Whether the estimator last saw the link up, so a drop is observed once (the observers' disconnected/linkLost).
    private var chargeLinked = false
    /// Android's preferences (VoltKit's Prefs) in the given UserDefaults.
    private let prefs: Prefs
    /// Volt is in front, for Faster live readings (BleController.visible: not in the background).
    var fasterReadingsInFront: () -> Bool = { UIApplication.shared.applicationState != .background }
    /// The Lab's Faster live readings switch (app settings' faster_live_readings; AppModel reads its own settings).
    lazy var fasterReadingsEnabled: () -> Bool = { [prefs] in prefs.get(PrefsRegistry.App.fasterLiveReadings) ?? FastSpeedReads.DEFAULT_ON }
    /// Faster live readings' automatic check: this phone's verdict per scooter (FastVerify.PREFIX + profile id; never
    /// backed up: PrefsRegistry.App.fasterVerify), read when a link starts its check and saved as it learns.
    lazy var fasterVerifyLoad: (String) -> String? = { [prefs] id in PrefsRegistry.App.fasterVerify(id).flatMap { prefs.get($0) } }
    lazy var fasterVerifySave: (String, String) -> Void = { [prefs] id, record in
        if let pref = PrefsRegistry.App.fasterVerify(id) { _ = prefs.set(pref, record) }
    }
    /// Called with the readings to keep for Home after the link ends and across restarts (LastKnownReadings): at most
    /// every five seconds while open, and at once when the link ends (ScooterService.persistHistory). Saved scooters only.
    var onLastKnown: ((LastKnownReadings) -> Void)?
    /// Each report while the link is up, and the link's end (linkUp false), for the readings history (Android's
    /// observeTelemetry): the session's metrics and its clock. Simulations never feed it.
    var onHistory: ((_ metrics: [Metric], _ linkUp: Bool, _ monoNow: Int64) -> Void)?
    /// Each new odometer reading of this session, once (Android's ScooterService.observeMaintenance): kilometres and the
    /// field's width (32 for the simulation, as Android's simulating() gives). Never a restored last-known reading.
    var onOdometer: ((_ km: Double, _ bits: Int) -> Void)?
    private var odometerReadingMs: Int64 = -1
    /// When the odometer Home shows was read (wall ms): a kept reading's own capture time, else the frame that brought
    /// the session's reading. The carry-over is judged by it, never by the latest frame (a cached reading from before a
    /// reset is never given the carry because a new session has sent other readings since).
    private(set) var shownOdometerWallMs: Int64?
    /// Each new real odometer reading for the carry-over: km, field bits, the v1 report's 32-bit bytes, its frame.
    var onOdometerReading: ((_ km: Double, _ bits: Int, _ extended: Bool, _ frame: Int64) -> Void)?
    /// The odometer Home shows for a raw reading (live or kept, its bits, extended, when it was seen).
    var odometerShown: ((_ raw: Double, _ live: Bool, _ bits: Int, _ extended: Bool, _ capturedWallMs: Int64) -> Double)?
    /// When the odometer Home shows was read: a held number's own time (OdometerCarry.shownWallMs), for VoiceOver's
    /// "last seen".
    var odometerShownWall: ((_ raw: Double, _ live: Bool, _ capturedWallMs: Int64) -> Int64)?
    /// The range Home's glanceable readings show for a battery reading (ScooterService.dashboardReadings with
    /// RangeSource): Volt's learned figure in km where the scooter's choice is Learned and one is known, else nil
    /// (the scooter's own reading stays). Real scooters only.
    var learnedRangeKm: ((_ batteryPercent: Double) -> Double?)?
    /// The telemetry is a session's (not restored from an earlier one): only that is kept again.
    private var telemetryFromSession = false
    /// The readings kept from before this session (restored, or an earlier session's), all last known: Home shows
    /// them, key by key, wherever the session hasn't reported yet (Telemetry.displayMerging).
    private var keptTelemetry: Telemetry?
    /// When the kept readings were last reported (wall ms): their "Last seen" on Data (#743 r2 F08).
    private(set) var keptWallMs: Int64?
    /// Each kept reading's own time where it has one (#779 r1 F04/F11): Android's saved readings keep theirs.
    private(set) var keptWallByKey: [String: Int64] = [:]
    /// The kept battery level's own time (#795 r1): carried over a reconnect with it, so Home speaks the shown level's
    /// time rather than the newest report's.
    var keptBatteryWallMs: Int64? { keptWallByKey["battery_percent"] }
    private var lastKnownWrittenMs: Int64?
    /// A session on this connection was judged by ScooterPowerState (BleController.powerJudged), kept after it ends.
    var powerJudged = false
    /// Each push frame seen (Android's BleController.pushed): the off-reconnect hold ends.
    var onPush: (() -> Void)?
    private var lastPushSeen: Int64 = 0
    /// Asked before a dropped link reopens by itself: false while the off-reconnect hold is active (AppModel+OffHold).
    var mayReconnect: () -> Bool = { true }
    /// The battery reads' interval for each session (Telemetry refresh: ConnectionSettings.batteryReadIntervalMs), read
    /// at every poll tick. Nil (the simulation, whose Android counterpart doesn't poll): every tick, as before.
    var batteryReadIntervalMs: (() -> Int64)?
    /// BleController's recording flag as ScooterService passes it (isRecording() || isChargeRecording() || holding()),
    /// false while simulating: the gate's RECORDING for tries, Set back and Release. AppModel sets it; syncRecording
    /// copies it to the session on every change of those reasons.
    var recordingNow: () -> Bool = { false }
    /// The battery alerts' level Home counts down to at this battery percentage (ChargeAlertPolicy.countdownLevel), or
    /// nil; set by ChargeAlertHub.
    var chargeAlertLevel: ((Double?) -> Int?)?

    /// Tests: each frame the estimator observes, in order.
    var onChargeFrame: ((ChargeEstimator.Frame) -> Void)?

    /// - Parameters:
    ///   - saved: the saved scooter as it is now (nil for the simulation).
    ///   - keyFor: reads the owner key from the Keychain at the moment the owner check needs it.
    ///   - addPick: the peripheral picked in Add a scooter, if this connection comes straight from Add.
    ///   - allSaved: every saved scooter, so an ambiguous match (two saved scooters fit equally) gets no key.
    init(scooterID: UUID?, title: String, transport: ConnectionTransport, scheduler: SessionScheduler,
         saved: @escaping () -> SavedScooter?, allSaved: @escaping () -> [SavedScooter] = { [] },
         keyFor: @escaping () -> OwnerIdentity?, keyUnreadable: @escaping () -> Bool = { false }, addPick: UUID? = nil, findPick: UUID? = nil,
         defaults: UserDefaults = .standard) {
        self.scooterID = scooterID
        self.prefs = Prefs(UserDefaultsPrefStorage(defaults))
        self.title = title
        self.transport = transport
        self.scheduler = scheduler
        self.saved = saved
        self.allSaved = allSaved
        self.keyFor = keyFor
        self.keyUnreadable = keyUnreadable
        self.addPick = addPick
        self.findPick = findPick
        transport.events = self
        panel.activity.loadResults(scooterID?.uuidString)
        if let pref = chargeTimePref { chargeTimePreferred = ChargeTimeReadings.preferred(prefs.get(pref)) }
    }

    func start() {
        guard phase == .idle || phase == .closed || isStopped else { return }
        userClosed = false
        pausedInBackground = false
        // A new attempt after a stop, Cancel, Disconnect or the background pause connects afresh, as Android's connectLast
        // does ("Connecting"); a drop on its own reconnects (transportLost).
        opened = false
        if case .stopped = phase { phase = .idle }
        phase = transport.isSimulated ? .connecting : .waitingForBluetooth(.unknown)
        transport.open()
    }

    /// Why a connection was closed (the wake log names it on a cancelled pending connect): the owner's Disconnect or
    /// Cancel, the ten-second background stop (BleController.suspend), the off-reconnect hold (applyHold), or another
    /// connection replacing this one.
    enum CloseCause: String { case owner, backgroundStop = "background-stop", offHold = "off-hold", replaced }
    /// The last close's cause, nil until one.
    private(set) var closeCause: CloseCause?

    /// Identify is under way (BleController.identifying): its search, then the reconnect whose ready link says whether
    /// the model ID was captured.
    private(set) var identifying = false
    private var identifyToken = 0
    /// Identify's outcome (true: "Model ID captured"), on the reconnect's ready link or when the search runs out.
    var onIdentified: ((Bool) -> Void)?

    /// Identify after its refusals (AppModel.identifyModel): an intentional disconnect, a search of IdentifyModel.scanMs
    /// for this scooter's advertisement with a model ID, then the ordinary keyed connection (Session reads the new ID
    /// through the transport's advertisedPid). The search running out connects to the saved scooter anyway (Android's
    /// scan timeout: connectLast, "Model ID not captured"). Nothing is sent to the scooter by Identify itself.
    func identify() {
        guard !transport.isSimulated else { return }
        endFind()
        keepLastKnown(force: true)
        waitingForKey = false
        let s = session
        session = nil
        s?.close()
        userClosed = false
        pausedInBackground = false
        opened = false
        if case .stopped = phase { phase = .idle }
        retryNote = nil
        identifying = true
        identifyToken += 1
        let token = identifyToken
        // Identify closes the link before it searches: the search's attempt starts with no link up (#816 r1).
        linkIsUp = false
        phase = .searching
        transport.identify()
        scheduler.after(IdentifyModel.scanMs) { [weak self] in
            guard let self, self.identifyToken == token, self.identifying, self.phase == .searching, !self.userClosed else { return }
            self.identifying = false
            self.transport.open()
            self.onIdentified?(false)
        }
    }

    /// The owner disconnects (or cancels): no reconnect. The last readings, lock state and notes stay, dimmed, as
    /// Android's last-known values do, until a new session opens. Any close cancels a pending connect (the transport's
    /// shutdown), so nothing wakes Volt for this scooter afterwards.
    func close(_ cause: CloseCause = .owner) {
        endFind()
        identifying = false
        // The owner's close abandons a proximity recheck (BleController.disconnect: ABANDONED, no notice).
        if recheck != nil { endRecheck(.ABANDONED, read: nil) }
        guard phase != .closed else { return }
        diagnostic(cause == .backgroundStop ? .BACKGROUND_PAUSE : .EXPLICIT_DISCONNECT)
        closeCause = cause
        keepLastKnown(force: true)
        userClosed = true
        waitingForKey = false
        session?.close()
        session = nil
        transport.shutdown()
        (scheduler as? DispatchSessionScheduler)?.cancelAll()
        phase = .closed
    }

    /// The ten-second background stop ends the connection as BleController.suspend does: closed, no reconnect until
    /// Volt is back (auto_connect) or the owner connects, and the status says it was paused.
    func pause() {
        guard !transport.isSimulated else { return }
        switch phase {
        // Nothing connected or connecting: BleController.suspend returns without its notice. A stopped attempt keeps
        // its message and Try again.
        case .idle, .closed, .stopped: return
        // Waiting for Bluetooth: the wait ends (Android's wanted=false), quietly, so nothing connects out of sight.
        case .waitingForBluetooth: close(.backgroundStop)
        default:
            // A pending connect (the scooter off or away) is cancelled too, as suspend closes Android's gatt: with no
            // reason and the setting off, Android doesn't reconnect out of sight, so the scooter coming on wakes nothing.
            close(.backgroundStop)
            pausedInBackground = true
        }
    }

    /// Connect while Bluetooth keeps the scooter from connecting: the waiting connection asks again (Android's
    /// BLUETOOTH_OFF notice repeats), keeping its last readings, rather than being replaced by an empty one.
    func retryWaiting() {
        guard case .waitingForBluetooth = phase, !userClosed else { return }
        transport.open()
    }

    /// The owner closes the held note.
    func dismissNote() { heldNote = nil }

    // MARK: TransportEvents

    /// The find is over: never offered again to its peripheral without a new confirmation.
    private func endFind() {
        guard findPick != nil else { return }
        findPick = nil
        transport.endFind(found: opened)
    }

    func transportSearching() {
        // A search means no link is up (#816 r1): the attempt it begins starts unlinked.
        linkIsUp = false
        if !userClosed, !isStopped { phase = .searching }
    }

    func transportConnecting() {
        linkIsUp = false
        guard !userClosed, !isStopped else { return }
        lossRecorded = false
        retryNote = nil
        diagnostic(.CONNECT_ATTEMPT)
        phase = opened ? .reconnecting : .connecting
    }

    #if DEBUG
    /// DEBUG only (WakeLogHook): each new session, before its first frame, so the wake log can tap it.
    static var debugSessionStarted: ((Session, ScooterConnection) -> Void)?
    #endif

    func transportLinked() {
        guard !userClosed, !isStopped else { return }
        endRetryWait()
        linkUp()
    }

    /// The device lacks the scooter's service or characteristics (BleController.onServicesDiscovered): "Unsupported
    /// scooter", no retry, whether it is the first connection or a reconnect, in the foreground or the background. Only a
    /// clean discovery says so (ScooterServices): a supported scooter's link is never stopped here.
    func transportUnsupported(code: Int) {
        linkIsUp = false
        endAttempt(.SERVICE_DISCOVERY_FAILED)
        waitingForKey = false
        keepLastKnown(force: true)
        guard !userClosed, !isStopped else { return }
        diagnostic(.SERVICE_DISCOVERY_FAILED, code)
        let key = "ble_failed_unsupported_scooter"
        stop(TextCatalog.string(key), logged: ConnectionFailureLine.line(L.english(key), reconnect: false, code: code))
    }

    /// The link came up at the address tried (Android's STATE_CONNECTED, mtuRequested): a loss now isn't a failed attempt,
    /// and the attempt's 18 s window is over. Its negotiated MTU goes in the report's activity (BleController's
    /// "Bluetooth MTU" line) once per link.
    private func linkUp() {
        let first = !linkIsUp
        linkCameUp = true
        linkIsUp = true
        guard let mtu = transport.mtu else { return }
        onLinkMtu?(mtu)
        if first { activity(ConnectionReport.mtuLine(mtu)) }
    }
    /// The link is up now (from didConnect until it ends): an attempt that begins over it (a window opened during the
    /// retry delay) starts with the link already up (#809 r2). Find it nearby reads it as BleController.answeringAt, so
    /// it is published: Home's card goes as the link comes up, not at the next redraw (#863 r1).
    @Published private(set) var linkIsUp = false
    /// Each link's negotiated MTU, for the Couldn't connect report (kept with the scooter's journal, so a fresh
    /// connection from Try again doesn't lose it).
    var onLinkMtu: ((Int) -> Void)?

    func transportReady() {
        guard !userClosed, !isStopped else { return }
        linkUp()
        // The key boundary.
        if !transport.isSimulated {
            guard let candidate = transport.candidate else { return stop(L.notThisScooter, logged: L.english("ios_key_not_this_scooter")) }
            if let mine = saved() {
                // This saved scooter's key goes only to a scooter that is unambiguously this one.
                guard ScooterMatcher.mayOfferKey(of: mine, to: candidate, among: allSaved()) || mayOfferFound(mine, candidate) else {
                    return stop(findPick == nil ? L.notThisScooter : findUnchecked,
                                logged: findPick == nil ? L.english("ios_key_not_this_scooter") : findUncheckedEnglish)
                }
            } else {
                // Not saved: only the one the owner picked in Add a scooter, and only if no saved scooter claims it.
                guard ScooterMatcher.keyOffer(candidate, saved: allSaved(), addPick: addPick) == .addPick else {
                    return stop(L.notThisScooter, logged: L.english("ios_key_not_this_scooter"))
                }
            }
        }
        if !transport.isSimulated, let refused = madeKeyRefusal() { return stop(TextCatalog.string(refused), logged: L.english(refused)) }
        guard let owner = keyFor() else {
            // A locked Keychain is no missing key: nothing is stopped or forgotten, and the owner check goes out once the
            // phone is unlocked (keyBecameReadable). Nothing is sent meanwhile.
            if keyUnreadable() { waitingForKey = true; return }
            return stop(L.noKey, logged: L.english("ios_key_none"))
        }
        waitingForKey = false
        let s = Session(owner: owner, role: roleFor(), expectedSerial: saved()?.serial, advertisedPid: liveModelId(),
                        link: transport.link, scheduler: scheduler)
        s.delegate = self
        s.simulated = transport.isSimulated
        // The owner's model answer names and pictures it (Profile.descriptor's withOwnerModel); AppModel.rememberModel
        // updates it while connected.
        if !transport.isSimulated { s.ownerModel = saved()?.ownerModel ?? "" }
        s.recording = !transport.isSimulated && recordingNow()
        s.batteryReadIntervalMs = batteryReadIntervalMs
        // Faster live readings (Lab, on unless switched off; FastSpeedReads): the switch as it is at each tick, and Volt in
        // front (BleController.visible). Riding mode's refresh asks for the reads (liveSpeedShown). The automatic check
        // (FastVerify) keeps its verdict per scooter on this phone, written by this build (a FAILED one checks again after an
        // update).
        s.fasterReadingsEnabled = { [weak self] in self?.fasterReadingsEnabled() ?? false }
        s.fasterReadingsInFront = { [weak self] in self?.fasterReadingsInFront() ?? false }
        s.fasterVerifyLoad = { [weak self] id in self?.fasterVerifyLoad(id) }
        s.fasterVerifySave = { [weak self] id, record in self?.fasterVerifySave(id, record) }
        s.fasterVerifyVersion = AppModel.buildNumber
        session = s
        panel.attach(s)
        // The last readings stay (dimmed) until this session opens and publishes its own: see adopt(_:).
        transport.attach(s)
        // Experimental controls tries are journalled before every write, per scooter (BleController's testJournal).
        s.testJournal = testJournal
        s.profileId = scooterID?.uuidString
        #if DEBUG
        ScooterConnection.debugSessionStarted?(s, self)
        #endif
        s.linkReady()
        catchUp()
    }

    /// The model ID this session goes by (BleController.transportDescriptor): the advertisement's while
    /// FindNearby.captureModelId keeps it (not a fallback ID that disagrees with the serial), else the saved one. The
    /// session's serial isn't read yet, so the saved serial judges it, as Android's profile serial does then.
    private func liveModelId() -> String? {
        let mine = saved()
        let live = FindNearby.liveModelId(transport.advertisedPid, marker: transport.advertisedMarker, serial: mine?.serial,
                                          savedPid: mine?.advertisedPid)
        return live.isEmpty ? (transport.isSimulated || mine == nil ? transport.advertisedPid : nil) : live
    }

    /// Find it nearby's key boundary: exactly the confirmed peripheral, at an address no other saved scooter has, for a
    /// saved scooter with an address and a serial (FindNearby.pick says FIND only then).
    private func mayOfferFound(_ mine: SavedScooter, _ candidate: ScooterCandidate) -> Bool {
        guard let findPick, candidate.peripheralID == findPick else { return false }
        // Another saved scooter claims it, even ambiguously (two of them: no single match), so it isn't this one's.
        let others = allSaved().filter { $0.id != mine.id }
        let elsewhere = FindNearbyModel.claimed(candidate, by: others)
        return FindNearby.pick(savedMac: mine.hardwareAddress, savedSerial: mine.serial, picked: candidate.hardwareAddress?.text,
                               savedElsewhere: elsewhere, confirmed: true) == .FIND
    }

    private var findUnchecked: String { TextCatalog.string("ble_failed_find_unchecked", title) }
    private var findUncheckedEnglish: String { L.english("ble_failed_find_unchecked", title) }

    /// The made-key rule just before the owner check (BleController.mayOffer, OnboardingScreen.keyOffered): the catalog
    /// key of the words for a key that must not go to this scooter, else nil. The scan's address saved by Add is no accepted address
    /// (NewOwnerKey.acceptedAddress), so the first offer still ties the key.
    private func madeKeyRefusal() -> String? {
        // A pending key on offer (a key update) is never the profile's made or account key: no tie (#785).
        guard let mine = saved(), !offeringPending() else { return nil }
        let accepted = NewOwnerKey.acceptedAddress(saved: mine.hardwareAddress, serial: mine.serial)
        let stores = [madeKeys, accountKeys].compactMap({ $0 })
        // A tie about to be written has its identifier and address beside it first: a stop between the record and these
        // would leave an older scooter's beside the new tie, and refuse the scooter it names (#881 r1). Only when no
        // store's tie names another scooter (the one entry per profile is every tie's).
        if let defaults = tieDefaults, let peripheral = transport.candidate?.peripheralID {
            let ties = stores.map { (records: $0, tie: NewOwnerKey.tie($0.get(NewOwnerKey.key(mine.id.uuidString)))) }
            let untied = ties.contains { $0.tie.isEmpty && $0.records.get(NewOwnerKey.key(mine.id.uuidString)) != nil }
            if untied, ties.allSatisfy({ $0.tie.isEmpty || $0.tie == offerAddress($0.records) }) {
                KeyTie.setTiedPeripheral(defaults: defaults, mine.id.uuidString, peripheral,
                                         address: transport.candidate?.hardwareAddress?.text)
            }
        }
        // Both stores' records are read before either is written (NewOwnerKey.offerToAll, OnboardingScreen.keyOffered): a
        // restore can leave a made key's record and a typed key's tie on one profile, and a tie in either one decides
        // (Android #989 F03). A key with no record in any store is sent as it is (SEND, nothing written).
        let offers = stores.map { (records: $0, address: offerAddress($0)) }
        switch NewOwnerKey.offerToAll(offers, profileId: mine.id.uuidString, savedMac: accepted) {
        case .ELSEWHERE: return "ble_failed_new_key_elsewhere"
        case .UNSAVED: return "ble_failed_new_key_unsaved"
        case .TIE, .SEND: break
        }
        for (records, address) in offers {
            // A made or account key sent on a profile whose saved address or serial rules (a restored profile that
            // kept its serial and was given the key, iPhone only): offer() sends without a tie, so the record would
            // still say "never offered" (MADE) or, after a refusal, untied (OFFERED), and setup could take the key
            // back or give it to another scooter (#789 r1, r2). Every send of an untied key with a record is
            // recorded first, as the tie it would have been, and nothing goes out if that can't be saved.
            let k = NewOwnerKey.key(mine.id.uuidString)
            guard let record = records.get(k), NewOwnerKey.tie(record).isEmpty else { continue }
            let value = address ?? NewOwnerKey.OFFERED
            guard value != record else { continue }
            if !NewOwnerKey.save(records, key: k, before: record, value: value) {
                return "ble_failed_new_key_unsaved"
            }
        }
        // The scooter's identifier goes beside each tie this connection holds (KeyTie.PERIPHERALS), so the same scooter
        // seen the other way later (no address heard, or its address learned) is still that scooter (#831 r2).
        if let defaults = tieDefaults, let peripheral = transport.candidate?.peripheralID {
            for records in [madeKeys, accountKeys].compactMap({ $0 }) {
                let tie = NewOwnerKey.tie(records.get(NewOwnerKey.key(mine.id.uuidString)))
                if !tie.isEmpty && tie == offerAddress(records) {
                    KeyTie.setTiedPeripheral(defaults: defaults, mine.id.uuidString, peripheral,
                                             address: transport.candidate?.hardwareAddress?.text)
                }
            }
        }
        return nil
    }

    /// The scooter this connection reaches, as KeyTie compares it: the advertised address, else the saved profile's
    /// address when the profile saved this very identifier with it (a relaunch reconnect hears none), and the identifier.
    private func seen() -> KeyTie.Seen {
        let candidate = transport.candidate, mine = saved()
        return KeyTie.Seen(advertised: candidate?.hardwareAddress?.text, peripheral: candidate?.peripheralID,
                           savedPeripheral: mine?.peripheralID, savedAddress: mine?.hardwareAddress)
    }

    /// The address a key's tie in `records` is written with or compared to (KeyTie.offerAddress): the tie itself when
    /// it is this scooter by either form (address or identifier, #831 r2), else this sighting's own form.
    private func offerAddress(_ records: NewOwnerKey.Records) -> String? {
        guard transport.candidate != nil else { return nil }
        let id = saved()?.id.uuidString
        let record = id.flatMap { records.get(NewOwnerKey.key($0)) }
        let tied = id.flatMap { id in tieDefaults.flatMap { KeyTie.tiedPeripheral(defaults: $0, id) } }
        let address = id.flatMap { id in tieDefaults.flatMap { KeyTie.tiedAddress(defaults: $0, id) } }
        return KeyTie.offerAddress(record: record, seen(), tiedPeripheral: tied, tiedAddress: address)
    }

    /// The phone was unlocked (protected data available): an owner check that waited for the key goes out now.
    func keyBecameReadable() {
        guard waitingForKey, session == nil else { return }
        waitingForKey = false
        transportReady()
    }

    func transportReceived(_ bytes: [UInt8]) {
        session?.linkReceived(bytes)
        catchUp()
    }

    func transportWriteFinished(_ success: Bool) {
        // The owner check's wait for an answer starts once its frame is written.
        if success && phase == .checkingOwner { armOwnerCheckDeadline() }
        session?.linkWriteFinished(success: success)
        catchUp()
    }

    func transportLost(_ reason: ConnectionEventLog.Reason) {
        lossReason = reason
        transportLost()
    }
    func transportLost(_ reason: ConnectionEventLog.Reason, code: Int) {
        lossCode = code
        transportLost(reason)
    }
    /// The platform's error code for that ending (status_code), -1 without one.
    private var lossCode = -1
    /// The reason the transport gave for the link ending now, else a drop.
    private var lossReason: ConnectionEventLog.Reason?
    /// The session's failure already recorded this ending, so the link's loss that follows isn't a second one.
    private var lossRecorded = false

    func transportLost() {
        let reason = lossReason ?? .NATIVE_DISCONNECT, code = lossCode
        lossReason = nil
        lossCode = -1
        linkIsUp = false
        let ended = session
        // The attempt this link was (Find it nearby's tally) ends with this reason before anything below changes the
        // phase: the session's end can move it to reconnecting, which begins the next attempt (#809 r1 F04).
        endAttempt(reason)
        waitingForKey = false
        keepLastKnown(force: true)
        session?.linkLost()
        session = nil
        guard !userClosed, !isStopped else { return }
        // A find's link ended before its serial was compared: never retried at that address.
        if findPick != nil && !opened { return stop(findUnchecked, logged: findUncheckedEnglish) }
        // Held after a ride ended with the scooter off, out of sight: no reconnect until the rider connects or Volt opens.
        let reconnect = mayReconnect()
        if lossRecorded { lossRecorded = false } else {
            diagnostic(reason, code)
            // BleController.failed's notice: the drop's words, as its activity line.
            noteEvent(ConnectionFailureLine.line(L.english(ConnectionFailureLine.key(reason)), change: ended?.failedChange,
                                                 reconnect: reconnect, nativeDrop: reason == .NATIVE_DISCONNECT, code: code))
        }
        guard reconnect else { close(.offHold); return }
        phase = .reconnecting
        // A pending connect: CoreBluetooth keeps it until the scooter is back, in the background too. It is the next attempt.
        transport.open()
        beginAttempt()
    }

    func transportUnavailable(_ why: BluetoothAvailability) {
        linkIsUp = false
        guard !userClosed, !isStopped else { return }
        // Bluetooth went off or was refused: the find is dropped (Android's findAt with connect() refusing first), so the
        // connection that comes back with Bluetooth goes to the saved scooter. Identify ends too (Android refuses it
        // with Bluetooth off), so the later connection says nothing about a model ID.
        endFind()
        identifying = false
        keepLastKnown(force: true)
        session?.linkLost()
        // The session's end may have closed this connection (a release that went out unconfirmed is held): it stays
        // closed, so the held sheet's Reconnect starts it again.
        if userClosed { return }
        session = nil
        if why == .off { diagnostic(.ADAPTER_OFF) }
        // Held after a ride ended with the scooter off, out of sight: no wait for Bluetooth either, so Bluetooth coming
        // back doesn't reopen it (BleController.applyHold ends a WAITING connection the same way). Logged as the hold's.
        guard mayReconnect() else { close(.offHold); return }
        phase = .waitingForBluetooth(why)
    }

    // MARK: SessionDelegate

    func sessionStateChanged(_ s: Session) {
        guard s === session else { return }
        switch s.state {
        case .idle: break
        case .checkingOwner: phase = .checkingOwner
        case .opening:
            ownerCheckVariant = s.ownerCheckVariant
            phase = .opening
            if findPick == nil { onOwnerAccepted?() }
        case .ready:
            // Another saved scooter's address or serial: the link ends, nothing saved, no retry (Android's
            // bleFailedOtherSaved), and the find's words are the refusal, never "found".
            // Logged in English without the other scooter's name (#975 F02): the shown refusal names it, in the
            // rider's language.
            if findPick != nil, let serial = s.serial, let why = onFindRefused?(serial, transport.candidate) {
                return stop(why, logged: L.english("ble_failed_not_saved"))
            }
            ownerCheckVariant = s.ownerCheckVariant
            serial = s.serial
            // Identify's reconnect: the model ID read by its search is kept only for the saved serial (remember()).
            let identified: Bool? = identifying
                ? IdentifyModel.captured(advertisedPid: transport.advertisedPid, marker: transport.advertisedMarker,
                                         serial: s.serial, savedSerial: saved()?.serial)
                : nil
            identifying = false
            opened = true
            // A link the 18 s window timed out over that reached ready after all: its later ending is a new event (#816 r1).
            lossRecorded = false
            adopt(s)
            diagnostic(.AUTHENTICATED_READY)
            phase = .ready
            // The advertised model ID is kept unless it's a fallback ID that disagrees with the serial (remember()'s
            // FindNearby.captureModelId), so Identify reading a stray ID never saves it.
            let pid = transport.advertisedPid.flatMap {
                FindNearby.captureModelId($0, marker: transport.advertisedMarker, serial: s.serial) ? $0 : nil
            }
            // BleController's capture at the serial check: its line in the event log.
            if pid != nil, s.serial != nil, !s.simulated { noteEvent("Model ID captured") }
            if let serial = s.serial { onOpened?(serial, transport.candidate, pid) }
            if let identified { onIdentified?(identified) }
            confirmRecheck(s)
            // The serial matched and the link is ready (its status read): onOpened saved the new address. Android's
            // notice (foundAtNewAddress) shows on Home as the held note; the find is over.
            if findPick != nil {
                let found = TextCatalog.string("ble_found_new_address", title)
                findNotice = found
                heldNote = found
                endFind()
            }
            publishReadings(s)
        case .failed(let failure):
            log.info("session ended: \(String(describing: failure), privacy: .public)")
            // One event per ending, as BleController.failed records it: the link this ends reports no second loss.
            if failure != .linkLost {
                let (reason, code) = ConnectionEventLog.reason(for: failure)
                diagnostic(reason, code)
                lossRecorded = true
            }
            switch failure {
            case .notExpectedScooter where findPick != nil:
                // Another scooter's serial: nothing saved, no retry (FindNearby: MISMATCH).
                stop(TextCatalog.string("ble_failed_find_mismatch", title), failure: failure,
                     logged: L.english("ble_failed_find_mismatch", title))
            case .linkLost, .signalLost, .writeTimedOut, .writeFailed, .changeNotConfirmed:
                // A find's link ended before its serial was compared: nothing saved, no retry (FindNearby: UNCHECKED).
                if findPick != nil && !opened { return stop(findUnchecked, failure: failure, logged: findUncheckedEnglish) }
                // The session's own ending (the link's loss is the transport's line, transportLost): its words, as
                // BleController.failed logs them, with what follows.
                if failure != .linkLost {
                    let (_, code) = ConnectionEventLog.reason(for: failure)
                    noteEvent(ConnectionFailureLine.line(L.failureEnglish(failure), change: s.failedChange,
                                                         reconnect: !userClosed && mayReconnect(), code: code))
                }
                // Reconnect: the transport reports the drop (transportLost) and reopens. The session already closed a
                // link it gave up on. A change with no readback in time restarts the connection too, as Android's
                // does; the lock bar or the row says the change wasn't confirmed.
                if !userClosed { phase = .reconnecting }
                if transport.isSimulated { session = nil; transport.open() }
            default:
                // The scooter refused the owner key: a made key tied to it is untied (OnboardingScreen.keyRefused).
                // A refused pending key says nothing about the profile's own made or account key (#785): untouched.
                if case .ownerRejected = failure, let mine = saved(), !transport.isSimulated, !offeringPending() {
                    for records in [madeKeys, accountKeys].compactMap({ $0 }) {
                        _ = NewOwnerKey.refusedBy(records, profileId: mine.id.uuidString, address: offerAddress(records))
                    }
                }
                let (_, code) = ConnectionEventLog.reason(for: failure)
                stop(L.failure(failure), failure: failure,
                     logged: ConnectionFailureLine.line(L.failureEnglish(failure), change: s.failedChange, reconnect: false, code: code))
            }
        case .closed: break
        }
    }

    func sessionReadingsChanged(_ s: Session) {
        guard s === session else { return }
        publishReadings(s)
    }

    func sessionActivity(_ s: Session, _ text: String) {
        guard s === session else { return }
        activity(text)
    }

    func sessionEvent(_ s: Session, _ text: String) {
        log.info("\(text, privacy: .public)")
        noteEvent(text)
    }

    // MARK: Data › Diagnostics

    func noteEvent(_ text: String) {
        let before = events.lines.count, last = events.lines.last
        objectWillChange.send()
        activity.event(text, wallMs: Int64(Date().timeIntervalSince1970 * 1000))
        // The line as kept ("HH:mm:ss  text"), for the Couldn't connect report's journal (BleController.event's activity).
        if let line = events.lines.last, events.lines.count != before || line != last { onActivityLine?(line) }
    }
    /// The Couldn't connect report's activity (BleController.event's lines, "HH:mm:ss  text"): each kept Data ›
    /// Diagnostics event line, and the link's MTU and the session's sends and receives, which go only here (they would
    /// crowd Diagnostics' events). AppModel+Diagnostics gives them to ConnectionReport.Journal, whose SAFE filter decides
    /// what an email shares.
    var onActivityLine: ((String) -> Void)?
    private func activity(_ text: String) {
        onActivityLine?(DiagnosticsEventLog.line(text, wallMs: Int64(Date().timeIntervalSince1970 * 1000)))
    }



    /// The Model ID the Couldn't connect report names (BleController.advertisedModelId): the one advertised for this
    /// scooter, else the saved one.
    var reportModelId: String {
        let advertised = transport.isSimulated ? nil : transport.advertisedPid
        return (advertised ?? "").isEmpty ? saved()?.advertisedPid ?? "" : advertised!
    }

    /// A phase's event line, in BleController's English (its events aren't translated either).
    static func eventLine(_ phase: Phase) -> String? {
        switch phase {
        case .idle: return nil
        case .waitingForBluetooth: return "Waiting for Bluetooth"
        case .searching: return "Searching"
        case .connecting: return "Connecting"
        case .checkingOwner: return "Checking the owner key"
        case .opening: return "Owner authenticated locally"
        case .ready: return "Connected"
        case .reconnecting: return "Reconnecting"
        // A stop's line is its own words (stop(_:logged:)), as BleController's notice logs them.
        case .stopped: return nil
        case .closed: return "Disconnected"
        }
    }

    /// The last payload of each read (Telemetry.frames), status byte first; sensitive commands are never kept.
    var diagnosticFrames: [StatsDiagnostics.Frame] { telemetry?.diagnosticFrames ?? [] }
    /// Every reading of this connection's telemetry, for Export's fields.
    var diagnosticMetrics: [Metric] { telemetry?.metrics ?? [] }
    /// The telemetry is kept from an earlier session (none has opened on this connection): Export gives it no ages.
    var diagnosticRestored: Bool { telemetry != nil && !telemetryFromSession }

    /// When a reading last arrived (StatsDisplayReadings.wallMs): its own read time in this session, the kept readings'
    /// time for a kept one, else the last-seen time.
    func readingWallMs(_ m: Metric) -> Int64 {
        let seen = lastSeen.flatMap { DisplayTime.wallMs($0) } ?? 0
        return StatsDisplayReadings.wallMs(m, sessionNowMs: lastSeenSessionMs, wallNow: seen, keptWallMs: keptWallByKey[m.key] ?? keptWallMs,
                                           lastSeenWallMs: seen)
    }

    /// When the battery level Home shows was read (wall ms), for its spoken "last seen" (DashboardScreen.overviewSpoken's
    /// charge.capturedWallMs): this session's own reading once it reported one, else the kept level's own time.
    var shownBatteryWallMs: Int64? {
        let own = telemetry?.metric("battery_percent").flatMap { m in m.numericValue != nil && m.updatedMs > 0 ? readingWallMs(m) : nil }
        let keptShown = keptTelemetry?.number("battery_percent") != nil
        let restored = telemetry?.number("battery_percent") != nil
        return ScooterConnection.batteryWallMs(own: own, keptShown: keptShown, keptBattery: keptBatteryWallMs, kept: keptWallMs,
                                               restored: restored)
    }

    /// The choice behind shownBatteryWallMs: the session's own reading, else a kept level's time (its own, or the kept
    /// readings' when it isn't known), else (readings restored at launch, no session) the kept readings' time.
    static func batteryWallMs(own: Int64?, keptShown: Bool, keptBattery: Int64?, kept: Int64?, restored: Bool) -> Int64? {
        if let own { return own }
        if keptShown { return keptBattery ?? kept }
        return restored ? kept : nil
    }

    /// When each read last answered (its response_xx reading's session time), for the Refresh's wait.
    var diagnosticAnswers: [String: Int64] {
        var out: [String: Int64] = [:]
        for m in telemetry?.metrics ?? [] where m.key.hasPrefix("response_") { out[m.key] = m.updatedMs }
        return out
    }

    /// The session clock (SessionScheduler.nowMs).
    var sessionNowMs: Int64 { scheduler.nowMs }
    /// The session clock when lastSeen was taken: with it, each live reading's wall time is fixed (Data's charts add a
    /// live point once, by its own time).
    private(set) var lastSeenSessionMs: Int64 = 0

    /// Diagnostics' Refresh (BleController.refresh(true)): the whole read bundle again. The asked time, or nil when
    /// nothing was sent (no open session).
    @discardableResult
    func refreshDiagnostics() -> Int64? {
        guard phase == .ready, let session else { return nil }
        session.readBundleNow()
        catchUp()
        return scheduler.nowMs
    }

    func sessionChangeSent(_ s: Session, _ frame: MutationFrame) {
        if frame.request.kind == .proximity { proximitySent = (frame, scheduler.nowMs) }
        onChangeSent?(s, frame)
    }

    func sessionNotice(_ s: Session, _ text: String) {
        guard s === session else { return }
        securityMessage = text
        publishControls()
    }

    func sessionChangeFinished(_ s: Session, _ outcome: ChangeOutcome) {
        onCommand?(s, outcome, nil)
        announceEnded(s, outcome)
        // The charge schedule's writes (ChargeScheduleHub) hear every outcome first; they match their own session.
        onChangeFinished?(s, outcome)
        onKeepOnFinished?(s, outcome)
        if case .release(let result, let sentMs) = outcome { return releaseEnded(s, result, sentMs: sentMs) }
        let recheckBefore = recheck
        if case .notConfirmed("proximity_key", _, _) = outcome { proximityDropped(s) }
        if case .confirmed("proximity_key", _) = outcome { proximitySent = nil }
        securityChangeEnded(outcome)
        // The panel's session, even when this connection already let it go (a change ends with its session).
        guard s === panel.session else { return }
        let rechecking = recheck.flatMap { $0 === recheckBefore ? nil : $0 }
        panel.finished(outcome, session: s)
        // BleController.failed's dropResult: a sent proximity change whose link dropped with a reconnect coming says so
        // (closedResult's reconnecting words, the scooter's own Bluetooth restart when the drop was native).
        if case .notConfirmed(ProximityFollowUp.KEY, _, _) = outcome, let rechecking, !s.simulated {
            // Only this link's drop, after the change went out (Release's drop.atMs >= sentMs): an earlier link's drop
            // says nothing about this one.
            let drop = transport.lastDrop.flatMap { $0.atMs >= rechecking.sentMs ? $0 : nil }
            let closed = ProximityFollowUp.closedResult(key: ProximityFollowUp.KEY, sent: true, guided: false, reconnecting: true,
                                                        nativeDrop: drop?.native == true)
            panel.recordResult(ProximityFollowUp.KEY, CommandEvidence.closedToken(closed, read: nil))
        }
        publishControls()
    }

    // MARK: a change whose outcome is said wherever Volt is (Home's charge bar)

    private struct Announced { weak var session: Session?; let value: Int }
    /// The changes whose failure is said app-wide when they end, by feature, each in the session that sent it, with the
    /// value it asked for.
    private var announced: [String: Announced] = [:]
    /// Says a failed change's words, with its feature, wherever Volt is (AppModel: held until they can be seen, then the
    /// rides' message).
    var onChangeWords: ((_ feature: String, _ words: String) -> Void)?
    /// A change of a feature was sent (any origin): its earlier failure words still waiting are withdrawn (#852 r1).
    var onChangeRequested: ((String) -> Void)?
    /// A Security change (PIN, proximity) ended: its "Applying …" words, still waiting to be seen, are withdrawn.
    var onSecurityProgressEnded: ((String) -> Void)?
    /// Failure words said so far, by feature: a change that ended inside its own send has said its own (#888 r1 F03).
    private var wordsSaid: [String: Int] = [:]

    #if DEBUG
    /// Tests: called as a change goes to the session, where a test can finish it at once as a readmit cancel does.
    var willSendChange: ((String) -> Void)?
    #endif

    /// The value an announced change of `feature` still in flight in this session asked for (nil: none): a charge bar
    /// rebuilt mid-write shows it, not the old value, as the one confirming (#844 r1 F04).
    func announcedTarget(_ feature: String) -> Int? {
        guard let watched = announced[feature], let s = watched.session, s === session else { return nil }
        return watched.value
    }

    private func announceEnded(_ s: Session, _ outcome: ChangeOutcome) {
        guard let feature = Self.feature(outcome), let watched = announced[feature], watched.session === s else { return }
        announced[feature] = nil
        if let words = Self.failureWords(outcome) {
            wordsSaid[feature, default: 0] += 1
            onChangeWords?(feature, words)
        }
    }

    /// The feature an outcome is about (nil: the clock, a release).
    static func feature(_ outcome: ChangeOutcome) -> String? {
        switch outcome {
        case .confirmed(let f, _), .rejected(let f, _), .acceptedUnreadable(let f), .notConfirmed(let f, _, _), .cancelled(let f, _):
            return f
        case .clockAccepted, .release: return nil
        }
    }

    /// A control row's failure words for an outcome (ControlPanel's chip): "Rejected" when the scooter said so, else
    /// "Not confirmed"; nil for a success.
    static func failureWords(_ outcome: ChangeOutcome) -> String? {
        switch outcome {
        case .rejected: return ControlsText.chipRejected
        case .notConfirmed, .acceptedUnreadable, .cancelled: return ControlsText.chipNotConfirmed
        case .confirmed, .clockAccepted, .release: return nil
        }
    }

    // MARK: changes (the gated write path only)

    /// Lock (true) or unlock (false): Session.lock, so the gate decides and the readback confirms.
    @discardableResult
    func lock(_ locked: Bool) -> ChangeRequest {
        // Any newer lock change (Controls' bar, or Home's own queued tap going out) has its own result: an earlier Home
        // tap's note goes.
        homeLockNote = nil
        let request = panel.lock(locked)
        logRefusal(request, "lock", locked ? 1 : 0)
        publishControls()
        catchUp()
        return request
    }

    /// One control to one value the Controls page offers: Session.change, through the gate. `origin`: the owner's
    /// (USER), or Keep the scooter on while charging's (AUTOMATIC_KEEP_ON, the lock duration only: BleController.setKeepOn).
    @discardableResult
    func change(_ feature: String, to value: Int, origin: MutationGate.Origin = .user, announce: Bool = false) -> ChangeRequest {
        // A newer change of the feature takes over: an earlier one's outcome is no longer said app-wide.
        announced[feature] = nil
        // `announce` (Home's charge bar): its failure is said app-wide when it ends, whatever view is on screen then
        // (Android reports a change's outcome from the controller, not the view that started it); a success says nothing.
        // Watched before it goes to the session, which may finish it at once (a readmit cancel; #844 r1 F05).
        if announce, let session { announced[feature] = Announced(session: session, value: value) }
        let said = wordsSaid[feature, default: 0]
        #if DEBUG
        willSendChange?(feature)
        #endif
        let request = panel.change(feature, to: value, origin: origin)
        // Not sent (refused, or already set): nothing to watch; its caller says the refusal. Sent: an earlier change's
        // failure words still waiting to be seen are now old (#852 r1). A change the session ended inside its own send
        // (a readmit cancel in begin's pump) has said its own words, which already replaced the older ones: they stay
        // (#888 r1 F03).
        if case .sent = request { if wordsSaid[feature, default: 0] == said { onChangeRequested?(feature) } } else { announced[feature] = nil }
        logRefusal(request, feature, value, origin: origin)
        if origin == .user { switch request { case .sent, .alreadySet: onRiderChange?(feature); default: break } }
        publishControls()
        if case .sent = request {
            // PendingControl: the row's spinner is due a second after the tap (and its backstop after LIMIT_MS), whether
            // or not a frame arrives then; a look on the session's clock, so tests move it with their scheduler.
            for delay in [PendingControl.delayMs, PendingControl.limitMs] {
                scheduler.after(delay) { [weak self] in self?.publishControls() }
            }
        }
        catchUp()
        return request
    }

    /// The Scooter clock row's Sync (MainActivity: ble.syncClock()): the phone's time and zone now, through the session's
    /// gated clock write, the same one Scheduled charging sends first (ControlPanel.syncClock).
    @discardableResult
    func syncClock(now: Date = Date(), zone: TimeZone = .current) -> ChangeRequest {
        let request = panel.syncClock(unixSeconds: Int64(now.timeIntervalSince1970), tzOffsetSeconds: zone.secondsFromGMT(for: now))
        // A refused sync is logged as every refused change is (the diagnostics' REFUSED entry, #807 review).
        logRefusal(request, "clock_sync", 0)
        publishControls()
        if case .sent = request {
            for delay in [PendingControl.delayMs, PendingControl.limitMs] {
                scheduler.after(delay) { [weak self] in self?.publishControls() }
            }
        }
        catchUp()
        return request
    }

    /// The confirmation to ask before this change (official-mapped models only), or nil.
    func caution(_ feature: String, _ value: Int) -> String? { panel.caution(feature, value) }

    // MARK: the compatibility check (Service › Compatibility test, Help support your model)

    /// Bumped when the check starts, sends a read, hears a reply or ends: the page redraws from `check`.
    @Published private(set) var checkTick = 0
    /// The session that ran this connection's last check, so its results stay after a reconnect (BleController keeps
    /// the last check for the active scooter for the app session; another scooter is another connection).
    private(set) var checkSession: Session?

    /// BleController.reportOutdated: the journal changed since this report was built (an entry of its scooter gained
    /// evidence, was resolved, added or cleared), so a preview rebuilds before it is shown or shared.
    func reportOutdated(_ report: CompatibilityReport?) -> Bool {
        guard let report, let id = checkSession?.discoveryProfileId, let journal = testJournal else { return false }
        return Set(report.included) != Set(journal.revisions(id))
    }

    /// The report as it should be shown or shared now: a fresh one when the journal moved on, else this one.
    func currentReport(_ report: CompatibilityReport) -> CompatibilityReport {
        reportOutdated(report) ? compatibilityReport() ?? report : report
    }
    var check: DiscoveryCoordinator? { checkSession?.discovery }
    var checking: Bool { checkSession?.discovering == true }
    /// The check ended: interrupted (Stop, the lock, a lost link) or finished. AppModel shows the notice.
    var onCheckEnded: ((_ interrupted: Bool) -> Void)?

    func sessionDiscoveryChanged(_ s: Session) {
        guard s === session || s === checkSession else { return }
        let wasChecking = lastCheckRunning
        lastCheckRunning = s.discovering
        checkTick &+= 1
        publishControls()
        if wasChecking && !s.discovering, let check = s.discovery { onCheckEnded?(check.interrupted) }
    }
    private var lastCheckRunning = false
    /// The latest stale-status look scheduled (publishControls): an earlier one is dropped.
    private var freshCheck = 0
    /// When that look runs (the session clock), nil once it has run.
    private var freshCheckDue: Int64?

    /// Starts the read-only check from the owner's tap (BleController.startDiscovery's refusals, in its order); the words
    /// to show when it can't start, or nil once it runs. recording: a ride, charge recording or measuring hold.
    func startCheck(recording: Bool) -> String? {
        if checking { return nil }
        // BleController.startDiscovery: a running try or guided test is finished first.
        if session?.testing == true { return TextCatalog.string("ble_finish_guided_test") }
        guard let s = session, phase == .ready else {
            return TextCatalog.string(isSimulated ? "ble_connect_simulated_first" : "ble_connect_first")
        }
        if recording && !isSimulated { return TextCatalog.string("ble_stop_recording_first") }
        switch s.startDiscovery() {
        case .started, .alreadyRunning: checkSession = s; return nil
        case .notReady: return TextCatalog.string("ble_connect_first")
        case .changePending: return TextCatalog.string("ble_wait_current_change")
        case .testing: return TextCatalog.string("ble_finish_guided_test")
        }
    }
    /// The owner's Stop: pending reads become Interrupted.
    func stopCheck() { checkSession?.stopDiscovery() }
    /// The finished check's report (a fresh report ID each time, from the system's secure generator), or nil.
    func compatibilityReport() -> CompatibilityReport? {
        checkSession?.compatibilityReport(appVersion: AppModel.appVersion, simulated: isSimulated, random: { Int.random(in: 0..<$0) })
    }

    /// Internal: the security and release extensions publish after their changes too.
    func publishControls() {
        let next = panel.snapshot()
        if next != controls { controls = next }
        // A fresh status goes stale with no new reading to publish it: look again the moment its window ends, so Home's
        // controls dim on time (Android's grid refreshes with ble.ready()'s 7 s window; #929 r1 F01). Timed from the
        // status's own reading, so publishes in between (Home's refreshes, other reports) never push the dim later
        // (#933 F01).
        // The lock bar is live on its own newest report (a 0x90 push can come after the status): its window ending looks
        // again too, the earlier of the two first; that look's publish sets the later one (#941 F01).
        if let due = ScooterConnection.freshDeadline(next, statusMs: session?.status.observedMs,
                                                     lockMs: session?.telemetry.metric("lock_status")?.updatedMs) {
            scheduleFreshCheck(due: due)
        }
        let shown = securityState()
        if shown != security { security = shown }
        // A waiting Home tap looks again at every change of the connection (MainActivity.pumpLockQueue).
        pumpHomeLock()
    }

    /// The session clock's first moment past the earliest live window shown: the status's (Home's controls) or the lock
    /// report's (the lock bar); nil when neither is live.
    static func freshDeadline(_ shown: ControlPanel.Snapshot, statusMs: Int64?, lockMs: Int64?) -> Int64? {
        var ends: [Int64] = []
        if shown.statusFresh, let statusMs { ends.append(statusMs + CapabilityResolver.statusMaxAgeMs + 1) }
        if shown.lock.live, let lockMs, lockMs >= 0 { ends.append(lockMs + CapabilityResolver.statusMaxAgeMs + 1) }
        return ends.min()
    }

    /// One look at `due` (the session clock's first moment past the status's window); a look already set for that moment
    /// stands, and a newer status's later moment replaces it.
    private func scheduleFreshCheck(due: Int64) {
        guard due != freshCheckDue else { return }
        freshCheckDue = due
        freshCheck &+= 1
        let token = freshCheck
        scheduler.after(max(1, due - scheduler.nowMs)) { [weak self] in
            guard let self, self.freshCheck == token else { return }
            self.freshCheckDue = nil
            self.publishControls()
        }
    }

    // MARK: Home's lock taps (MainActivity's lockQueue for Home's LockControl)

    /// Home's Lock bar taps: a tap while the scooter can't take a write yet (its first status or motion report after
    /// connecting, another setting's write in flight) waits up to LockTapQueue.holdMs, the bar showing the requested
    /// side, then goes out once through `lock` (the gate decides and the readback confirms) or goes back with the words.
    let homeLockQueue = LockTapQueue()
    /// Why the last Home tap went back (Android's toast), until the next tap.
    @Published private(set) var homeLockNote: String? {
        didSet { if homeLockNote != oldValue { lockNoteSaid.home = messageCount?() ?? 0 } }
    }

    /// The lock note Home shows (Home's queue's, else the bar's: DashboardState.lockBar) and the app's message count when
    /// it appeared (lockNoteSaid); nil with none, and nil while Home's queue holds a tap (Home's bar shows no note then:
    /// LockBar.holding; #1066 F01).
    var homeShownLockNote: (words: String, saidAt: Int)? {
        if homeLockQueue.waiting { return nil }
        if let homeLockNote { return (homeLockNote, lockNoteSaid.home) }
        return controls.lock.note.map { ($0, lockNoteSaid.controls) }
    }
    private var pumpingHomeLock = false
    /// The end of range following's write a waiting tap last scheduled a look for.
    private var homeLockLookAt: Int64?

    /// The rider's tap on Home's Lock bar, toward `locked`.
    func homeLockTap(_ locked: Bool) {
        homeLockNote = nil
        guard homeLockQueue.request(confirmed: lockConfirmed, target: locked, now: scheduler.nowMs) else { return }
        objectWillChange.send()
        pumpHomeLock()
        // The hold's end: a tap still waiting then goes back, readings or not.
        scheduler.after(LockTapQueue.holdMs + 100) { [weak self] in self?.pumpHomeLock() }
    }

    /// The bar as Home shows it: a waiting tap's side, Updating, until the readback settles it; once that tap has gone
    /// out, no tap is offered (the queue refuses it) and VoiceOver hears the wait (LockBar.waitHint).
    var homeLockBar: ControlPanel.LockBar { controls.lock.holding(homeLockQueue.requestedTarget, sent: homeLockQueue.isSent) }

    private var lockConfirmed: Bool? {
        switch controls.lock.state {
        case .locked: return true
        case .unlocked: return false
        default: return nil
        }
    }

    private func pumpHomeLock() {
        guard homeLockQueue.waiting, !pumpingHomeLock else { return }
        pumpingHomeLock = true
        defer { pumpingHomeLock = false; if !homeLockQueue.waiting { objectWillChange.send() } }
        let s = session
        let ready = phase == .ready && s != nil
        var gate = LockTapQueue.Gate.wait
        if let s {
            // The gate every write passes, judged as if the scooter were idle and for the direction tapped
            // (BleController.decisionOnceIdle): behind another write the tap waits; a real refusal there is given now. The
            // lock's own runtime (runtime(for: "lock")): a try or a compatibility check never holds it.
            var idle = s.runtime(for: "lock")
            idle.busy = false
            let d = CapabilityResolver.admit("lock", homeLockQueue.requestedTarget == true ? 1 : 0, s.descriptor, s.status, idle)
            let pending = s.pendingChange?.request.feature
            let otherWrite = pending != nil && pending != "lock"
            gate = LockTapQueue.gate(availableOnceIdle: d.available, reasonOnceIdle: d.reason, switchedOff: d.switchedOff, otherWritePending: otherWrite)
            if gate == .refuse && otherWrite && homeLockQueue.reject(d.reasonText) == .revert { homeLockNote = homeLockQueue.takeFailure(); return }
        }
        // Behind range following's write (iPhone only, #878 r1): the tap waits for that write's end, its change timeout at
        // the latest, and looks again then.
        let holdUntil = s?.automaticWriteEndsMs
        if let holdUntil, holdUntil != homeLockLookAt {
            homeLockLookAt = holdUntil
            scheduler.after(max(0, holdUntil - scheduler.nowMs) + 100) { [weak self] in self?.pumpHomeLock() }
        }
        switch homeLockQueue.step(now: scheduler.nowMs, ready: ready, confirmed: lockConfirmed, lockPending: controls.lock.pending, gate: gate,
                                  holdUntil: holdUntil) {
        case .send:
            let target = homeLockQueue.requestedTarget ?? false
            homeLockQueue.sending(true)
            homeLockQueue.sent()
            let request = lock(target)
            homeLockQueue.sending(false)
            if case .refused = request { homeLockQueue.refused() } else if case .invalid = request { homeLockQueue.refused() }
        case .revert:
            homeLockNote = homeLockQueue.takeFailure()
        default:
            break
        }
    }

    // MARK: attempts (Find it nearby's tally: FindNearby.Timeouts, kept by AppModel)

    /// An attempt at this scooter as Find it nearby's tally hears it (BleController.findAttempt, failed and the first
    /// ready): one began, one ended without the scooter (why, whether the link ever came up, and the address tried:
    /// nil for a find's pick, which never counts), or the connection reached ready.
    enum Attempt: Equatable {
        case began
        case failed(FindNearby.Reason, neverConnected: Bool, address: String?)
        case ready
    }
    var onAttempt: ((Attempt) -> Void)?

    /// Android's connect timeout (BleController.connect :741): an attempt that isn't ready 18 s after it began has failed
    /// (linkUp() :204 needs READY and the owner check passed, so a link that came up but never got that far fails too).
    /// CoreBluetooth's connect never times out and is kept pending (it is how the iPhone reconnects in the background), so
    /// the iPhone doesn't restart it: it marks the attempt as Android would have ended it, logs CONNECT_TIMEOUT, and
    /// begins the next one after Android's retry delay (Android reconnects after that delay). A link that ended (a failed
    /// connect, a drop) reconnects at once, and that reconnect is the next attempt. Each attempt is recorded once: the
    /// owner-check deadline ends a silent link's attempt the same way, whichever comes first.
    static let attemptTimeoutMs: Int64 = 18_000
    /// BleController's reconnect delay after a failed attempt: 1 s, doubling to 60 s.
    static func retryDelayMs(_ retries: Int) -> Int64 { min(60_000, Int64(1_000) << Int64(min(6, retries))) }

    private var attemptOpen = false
    private var attemptToken = 0
    private var attemptRetries = 0
    private var linkCameUp = false

    /// Volt is trying to reach the scooter (searching, connecting, or the link up and not yet ready).
    static func trying(_ p: Phase) -> Bool {
        switch p {
        case .searching, .connecting, .reconnecting, .checkingOwner, .opening: return true
        default: return false
        }
    }

    /// Each phase change: a trying spell begins an attempt; ready ends it (the tally starts again); anything else (a stop,
    /// a close, a pause, Bluetooth off) ends it without a failure, as Android never counts those.
    private func attemptPhase(from old: Phase) {
        if phase == .ready {
            attemptOpen = false
            attemptToken += 1
            attemptRetries = 0
            if !transport.isSimulated { onAttempt?(.ready) }
        } else if ScooterConnection.trying(phase) {
            if !ScooterConnection.trying(old) { attemptRetries = 0; beginAttempt() }
        } else {
            attemptOpen = false
            attemptToken += 1
        }
    }

    private func beginAttempt() {
        guard !transport.isSimulated, !attemptOpen, !userClosed, !isStopped, ScooterConnection.trying(phase) else { return }
        attemptOpen = true
        linkCameUp = linkIsUp
        attemptToken += 1
        let token = attemptToken
        onAttempt?(.began)
        scheduler.after(ScooterConnection.attemptTimeoutMs) { [weak self] in
            guard let self, self.attemptOpen, self.attemptToken == token, ScooterConnection.trying(self.phase) else { return }
            self.diagnostic(.CONNECT_TIMEOUT)
            self.endAttempt(.CONNECT_TIMEOUT)
            // Over a link that is already up nothing is retried yet (it ends at the owner-check deadline or a drop):
            // the attempt is logged as timed out, without "· retrying", Retrying… or its note (#975 F03).
            self.timedOut(retrying: !self.linkIsUp)
            // A link that is up (not ready yet) ends on its own, at the owner-check deadline or a drop; its reconnect
            // begins the next attempt, so no second window opens over the same link, and its drop isn't recorded as a
            // second failure of this attempt (#809 r2).
            if self.linkCameUp { self.lossRecorded = true; return }
            let delay = ScooterConnection.retryDelayMs(self.attemptRetries)
            self.attemptRetries += 1
            let next = self.attemptToken
            self.scheduler.after(delay) { [weak self] in
                guard let self, self.attemptToken == next else { return }
                // The next attempt after Android's delay: BleController.connect is CONNECTING again, "Connecting…".
                self.endRetryWait()
                self.beginAttempt()
            }
        }
    }

    /// Android's connect timeout (BleController.connect :741, failed(bleFailedTimedOut, retry)): "Timed out · retrying",
    /// shown while Volt waits (the details' "Retrying…", setup's status line) and logged. CoreBluetooth's pending connect
    /// stays underneath, so this only says what Android's state says; nothing is cancelled. A search (Android's scan,
    /// whose own timeout says "No scooter found") isn't a connect.
    /// - Parameter retrying: false when the 18 s window ends over a link that is up: Volt keeps that link (the owner
    ///   check may still answer), so only the plain "Timed out" is logged, and nothing says a retry is coming.
    private func timedOut(retrying: Bool = true) {
        guard phase != .searching else { return }
        guard retrying else { return noteEvent(L.english("ble_failed_timed_out")) }
        let english = L.english("ble_drop_retrying", L.english("ble_failed_timed_out"))
        noteEvent(english)
        retryNote = TextCatalog.string("ble_drop_retrying", TextCatalog.string("ble_failed_timed_out"))
        // Android's WAITING: not connecting any more, retrying. A link that is up keeps its owner-check phase.
        if phase == .connecting { phase = .reconnecting }
    }

    /// The wait after a timeout is over (the next attempt, or the pending connect answering): the words go, and a
    /// connection that has never been ready is Connecting again, as BleController.connect's close(State.CONNECTING).
    private func endRetryWait() {
        retryNote = nil
        if !opened && phase == .reconnecting { phase = .connecting }
    }

    /// The open attempt ended without the scooter: told once (a later report for the same attempt isn't another). The
    /// address is the saved one the attempt was at; a find's pick has none, so it never counts.
    private func endAttempt(_ reason: ConnectionEventLog.Reason) {
        guard attemptOpen else { return }
        attemptOpen = false
        attemptToken += 1
        let address = findPick == nil ? saved()?.hardwareAddress : nil
        onAttempt?(.failed(FindNearby.Reason(rawValue: reason.rawValue) ?? .other, neverConnected: !linkCameUp, address: address))
    }

    #if DEBUG
    /// Renders and tests: the simulated scooter behind this connection, if it is one.
    var simulationScene: SimulationScene? { (transport as? SimulatedTransport)?.scene }
    #endif

    /// A simulated chart point following the scene (BleController.simulationHistoryValue): Parked's shape when this
    /// isn't the simulation.
    func simulationHistoryValue(_ key: String, _ base: Double, _ fraction: Double, _ secondsBefore: Double) -> Double {
        guard let simulated = transport as? SimulatedTransport else { return StatsChartRules.simulationValue(key, base: base, fraction: fraction) }
        return simulated.scene.historyValue(key, base: base, fraction: fraction, secondsBefore: secondsBefore)
    }

    /// Developer options › Scene: the simulation's scene, or nil when this connection isn't the simulation.
    var simulatedScene: SimulationScene.Scene? { (transport as? SimulatedTransport)?.scene.scene }

    /// Developer options › Drive mode: the simulated handlebar's mode and the codes the model offers, or nil when this
    /// connection isn't the simulation.
    var simulatedDriveMode: Int? { (transport as? SimulatedTransport)?.scene.driveMode }
    var simulatedDriveModes: [Int] { (transport as? SimulatedTransport)?.scene.driveModes ?? [] }

    /// Sets the simulated drive mode at once (BleController.setSimulationDriveMode): the next reports carry it.
    func setSimulatedDriveMode(_ code: Int) {
        guard let simulated = transport as? SimulatedTransport else { return }
        simulated.scene.driveMode = code
        objectWillChange.send()
    }

    /// The simulated model's charger: one it tells apart from another (the UT5 MAX's stock charger the scene plugs in),
    /// else none, as Android's detection finds nothing on a model with one charger family (detectedFastCharger).
    var simulatedCharger: ChargeSessionStore.Charger? {
        guard let simulated = transport as? SimulatedTransport else { return nil }
        return simulated.scene.chargerFamilies ? SimulationScene.charger : nil
    }

    /// Switches the simulation to `scene` at once (BleController.setSimulationScene); nothing else is changed or saved.
    func setSimulatedScene(_ scene: SimulationScene.Scene) {
        guard let simulated = transport as? SimulatedTransport else { return }
        simulated.sceneChoice = scene
        objectWillChange.send()
    }

    // MARK: helpers

    /// Re-reads the readings: each one ages by its own rule, so they're re-judged even when nothing arrives.
    func refresh() {
        publishControls()
        guard let telemetry else { return }
        let next = carried(DashboardReadings(telemetry: shownTelemetry(telemetry), nowMs: scheduler.nowMs, linkUp: phase == .ready,
                                             driveModeProduct: driveModeProduct, currentSigned: powerSign.signedNow), telemetry)
        if next != readings { readings = next }
        updateCharging(observe: false)
    }

    // MARK: charging

    /// The profile the estimator keys its observers by: the saved scooter, or the simulation.
    var chargeProfile: String { scooterID?.uuidString ?? "simulation" }
    /// Where the time tile's choice is kept: saved scooters only (the simulation keeps it in memory).
    private var chargeTimePref: Pref<String>? { scooterID.flatMap { PrefsRegistry.App.chargeTimeReading($0.uuidString) } }

    /// The time tile's other reading becomes the one shown, and is remembered for this scooter.
    func switchChargeTime() {
        guard let charging, charging.two else { return }
        let shown = ChargeTimeReadings.shown(true, chargeTimePreferred)
        chargeTimePreferred = ChargeTimeReadings.other(shown)
        if let pref = chargeTimePref { prefs.set(pref, ChargeTimeReadings.encode(chargeTimePreferred)) }
    }

    /// Charger for estimates (Android's charge_charger_<profile>): nil is Automatic. Saved scooters only.
    var chosenCharger: ChargeSessionStore.Charger? {
        guard let id = scooterID, let pref = PrefsRegistry.App.chargeCharger(id.uuidString), let raw = prefs.get(pref) else { return nil }
        return ChargeSessionStore.Charger(rawValue: raw)
    }

    /// The running charge recording's label for this scooter, when it counts as the charger in effect (AppModel sets it;
    /// ScooterService.chargerBasis RECORDING). Read at every estimate pass.
    var chargeRecordingLabel: () -> ChargeEstimator.Setup.Recording? = { nil }
    /// The recording's side of a charger choice (ScooterService.setChargeCharger: refused while a recording the owner
    /// labelled runs; an automatic one they didn't label takes the choice as its label). AppModel sets it.
    var chargerChoice: (ChargeSessionStore.Charger?) -> Bool = { _ in true }

    /// The owner's choice (nil: Automatic), kept for this scooter; the estimator takes it at once (its reference gate resets).
    func setChosenCharger(_ charger: ChargeSessionStore.Charger?) {
        guard let id = scooterID, let pref = PrefsRegistry.App.chargeCharger(id.uuidString), chargerChoice(charger) else { return }
        prefs.set(pref, charger?.rawValue ?? "")
        if let estimator = chargeEstimator { estimator.setup.chosenCharger = charger }
        objectWillChange.send()
        refresh()
    }

    /// The estimator's setup for this session: the saved scooter's profile, the transport's serial, the model's products.
    private func chargeSetup(_ s: Session) -> ChargeEstimator.Setup {
        let d = s.descriptor
        // The simulation's charger is the one its scene plugged in (Android's simulation does the same); a real scooter's
        // is the owner's Charger for estimates (chosenCharger), else Automatic: detection, then the learned match (none yet on iPhone).
        let setup = ChargeEstimator.Setup(profile: chargeProfile, serial: s.serial ?? "",
                                          referenceProduct: ModelRegistry.chargeReferenceProduct(d), finishProduct: ModelRegistry.chargeFinishProduct(d),
                                          chosenCharger: isSimulated ? simulatedCharger : chosenCharger)
        var made = learnedSetup(setup)
        made.recording = isSimulated ? nil : chargeRecordingLabel()
        return made
    }

    /// One pass of Android's order: the frame through the charge observers (observe: a new reading arrived, or the link
    /// dropped), then the estimate every screen shows, held at plug-in (ChargeEstimator.estimate).
    private func updateCharging(observe: Bool) {
        guard let telemetry, let estimator = chargeEstimator else {
            planningEstimate = nil
            minutesLeft = nil
            shownEstimate = nil
            if charging != nil { charging = nil }
            return
        }
        let linkUp = phase == .ready
        let now = scheduler.nowMs
        // A recording starting, relabelled or ending changes the charger in effect (chargerBasis).
        let label = isSimulated ? nil : chargeRecordingLabel()
        if estimator.setup.recording != label { estimator.setup.recording = label }
        let frame = ChargeFrames.frame(telemetry, nowMs: now, linkUp: linkUp)
        // As updateChargerDetection: readings are observed only while the session is open; the drop itself once.
        if (observe && linkUp) || (chargeLinked && !linkUp) { estimator.observe(frame); onChargeFrame?(frame) }
        chargeLinked = linkUp
        // As Android: the plug-in hold ("Estimating time left") never applies while simulating.
        let estimate = estimator.estimate(frame)
        planningEstimate = estimate.computed
        let shown = isSimulated ? estimate.computed : estimate.shown
        let hasLimit = shown?.targetPercent.map { $0 < 100 } ?? false
        minutesLeft = hasLimit ? shown?.remainingMinutesToLimit : shown?.remainingMinutesToFull
        shownEstimate = shown
        // The countdown to a charge alert's level (ScooterService.chargeAlertEstimate): only this estimate's target.
        let alert = chargeAlertLevel?(frame.soc).map { level -> ChargingEstimate.Result? in
            let e = estimator.estimate(frame, target: Double(level), useTarget: true)
            return isSimulated ? e.computed : e.shown
        } ?? nil
        let next = ChargingDisplay.make(shown, alert: alert, level: frame.soc, noChargeLimit: noChargeLimit, alertsOffered: chargeAlertsOffered,
                                        slowdown: estimator.slowdownState(now),
                                        fahrenheit: UnitPreferences.temperature() == "f")
        if next != charging { charging = next }
    }

    /// The new session's readings replace the last ones only once it has opened (serial and status read).
    private func adopt(_ s: Session) {
        guard telemetry !== s.telemetry else { return }
        // What Home showed until now stays as last known under the new session's readings, key by key.
        if let shown = telemetry.map({ shownTelemetry($0) }) {
            // Each reading keeps the time it last arrived (taken before the new session's clock replaces the old).
            var times: [String: Int64] = [:]
            for m in shown.metrics where m.value != nil {
                let t = readingWallMs(m)
                if DisplayTime.shows(t) { times[m.key] = t }
            }
            keptTelemetry = shown.lastKnownCopy()
            keptWallMs = lastSeen.flatMap { DisplayTime.wallMs($0) }
            keptWallByKey = times
        }
        telemetry = s.telemetry
        telemetryFromSession = true
        odometerReadingMs = -1
        powerSign = PowerSign()
    }

    private func publishReadings(_ s: Session) {
        adopt(s)
        let setup = chargeSetup(s)
        if let estimator = chargeEstimator {
            // Same scooter: the profile stays; a new serial or model starts the observers afresh (ChargeEstimator.setup).
            if estimator.setup.serial != setup.serial || estimator.setup.referenceProduct != setup.referenceProduct
                || estimator.setup.finishProduct != setup.finishProduct { estimator.setup = setup }
        } else {
            chargeEstimator = ChargeEstimator(setup: setup)
        }
        noChargeLimit = ModelRegistry.noChargeLimit(s.descriptor)
        chargeAlertsOffered = ChargeAlertPolicy.offered(s.descriptor)
        lastDescriptor = s.descriptor
        driveModeProduct = ModelNames.driveModeLabelProduct(s.identity)
        // PowerSign (Android's live displays): whether this scooter's current carries a direction.
        if let state = s.telemetry.metric("current_sign_state"), let n = state.numericValue, n.isFinite { powerSign.signState(n) }
        if let current = s.telemetry.number("current_a"), current.isFinite { powerSign.current(current) }
        lastSeen = Date()
        lastSeenSessionMs = scheduler.nowMs
        if s.powerJudged { powerJudged = true }
        if s.power.lastPush > 0, s.power.lastPush != lastPushSeen { lastPushSeen = s.power.lastPush; onPush?() }
        keepLastKnown(force: false)
        feedOdometer(s.telemetry)
        // The lock bar and the Controls page follow every report too.
        publishControls()
        guard let telemetry else { return }
        let next = carried(DashboardReadings(telemetry: shownTelemetry(telemetry), nowMs: scheduler.nowMs, linkUp: phase == .ready,
                                             driveModeProduct: driveModeProduct, currentSigned: powerSign.signedNow), telemetry)
        if next != readings { readings = next }
        updateCharging(observe: true)
    }

    private func feedOdometer(_ t: Telemetry) {
        guard let m = t.metric(MaintenanceView.odometerKey), let km = m.numericValue,
              m.updatedMs > 0, m.updatedMs != odometerReadingMs else { return }
        odometerReadingMs = m.updatedMs
        shownOdometerWallMs = lastSeen.flatMap { DisplayTime.wallMs($0) } ?? 0
        onOdometer?(km, isSimulated ? MaintenanceDistance.bits32 : t.odometerBits)
        // The odometer carry-over (OdometerCarry): real scooters only, each reading once, its frame its update time.
        if !isSimulated { onOdometerReading?(km, t.odometerBits, t.odometerExtended, m.updatedMs) }
    }

    /// Home's odometer (and riding mode's) with anything carried over from before a reset (OdometerCarry's shownKm);
    /// every other reading, and the raw odometer rides, range and maintenance use, stay as the scooter sent them.
    private func carried(_ r: DashboardReadings, _ t: Telemetry) -> DashboardReadings {
        learned(odometerCarried(r, t), t)
    }

    private func odometerCarried(_ r: DashboardReadings, _ t: Telemetry) -> DashboardReadings {
        guard let odometerShown, !isSimulated, let raw = r.odometer.raw else { return r }
        let wall = shownOdometerWallMs ?? lastSeen.flatMap { DisplayTime.wallMs($0) } ?? 0
        let km = odometerShown(raw, r.odometer.live, t.odometerBits, t.odometerExtended, wall)
        guard km.isFinite, km != raw else { return r }
        var out = r
        out.odometer = ReadingValue(number: JavaFormat.fixed(km, 1), unit: r.odometer.unit, raw: km, live: r.odometer.live)
        return out
    }

    /// Whether Home's range is Volt's learned estimate (learned below) rather than the scooter's own: the age footer dates
    /// it by the battery reading it follows (#849 r1).
    /// Published (set only when it changes), so a card dated by it redraws the moment the learned range takes over, even
    /// when its figure is the scooter's own (#858 r1).
    @Published private(set) var rangeLearned = false

    /// ScooterService.dashboardReadings: with Learned chosen, the learned remaining range at this battery reading in
    /// place of the scooter's own, dated (live or last known) as the battery reading is; never while simulating.
    private func learned(_ r: DashboardReadings, _ t: Telemetry) -> DashboardReadings {
        // The battery reading Home shows (the session's over the kept ones), so a learned figure shows from the
        // reconnect's first moment, as the kept battery level does (#750 r1 F01).
        guard let learnedRangeKm, !isSimulated, let percent = Self.shownBattery(t, kept: keptTelemetry), percent.isFinite,
              let km = learnedRangeKm(percent) else { if rangeLearned { rangeLearned = false }; return r }
        if !rangeLearned { rangeLearned = true }
        var out = r
        out.range = ReadingValue(number: JavaFormat.fixed(km, 0), unit: UnitWords.km, raw: km, live: r.batteryLive)
        return out
    }

    /// The owner check gets an answer within ownerCheckDeadlineMs, or this attempt fails and reconnects (a reply lost
    /// while the link stays up would otherwise leave "Checking the owner key" forever).
    private func armOwnerCheckDeadline() {
        deadlineToken += 1
        let token = deadlineToken
        let s = session
        scheduler.after(ScooterConnection.ownerCheckDeadlineMs) { [weak self] in
            guard let self, self.deadlineToken == token, self.phase == .checkingOwner, !self.userClosed,
                  let s, s === self.session else { return }
            self.log.info("owner check got no answer in time")
            // A silent owner check: Android has no deadline of its own for it. Its 18 s connect timer (BleController :741)
            // fails the attempt as CONNECT_TIMEOUT, because linkUp() (:204) needs READY and the owner check passed; the
            // connection report and Find it nearby both count that. Recorded once per attempt (the 18 s window may have
            // ended it first); the drop that follows isn't a second event.
            if !self.transport.isSimulated {
                if self.attemptOpen {
                    self.diagnostic(.CONNECT_TIMEOUT)
                    self.endAttempt(.CONNECT_TIMEOUT)
                    self.timedOut()
                }
                self.lossRecorded = true
            }
            self.session = nil
            self.phase = .reconnecting
            s.close() // closes the link; the transport reports the drop (transportLost) and reopens
            if self.transport.isSimulated { self.transport.open() }
        }
    }

    private var isStopped: Bool { if case .stopped = phase { return true } else { return false } }

    // MARK: last-known readings

    /// Shows readings kept from an earlier session (Home after an app restart), dimmed until a session opens.
    /// Everything publishReadings derives for the display is derived here the same way, from the saved scooter and the
    /// kept readings: the drive-mode names (the saved serial and advertised Model ID), the current's direction
    /// (PowerSign from the kept current_sign_state and current), the lock card's last known state (ControlPanel, never
    /// live, never used for a write), and the last-seen time. The charging view stays off: it needs a live charging
    /// state. The Controls page's rows need a session, as before.
    func restore(_ kept: LastKnownReadings) {
        guard !transport.isSimulated else { return }
        // #743 r2 F01: a session opened before the kept readings arrived (the history's latest snapshot loads on its
        // worker): they go under the session's, key by key, filling in what it hasn't reported (Android's display cache
        // merge). Nothing else of the session's (its time, direction, lock) is touched.
        if telemetry != nil {
            guard telemetryFromSession else { return }
            let t = kept.telemetry()
            let had = Set((keptTelemetry?.metrics ?? []).filter { $0.value != nil }.map(\.key))
            keptTelemetry = keptTelemetry.map { $0.displayMerging(t) } ?? t
            if keptWallMs == nil, DisplayTime.shows(kept.capturedWallMs) { keptWallMs = kept.capturedWallMs }
            // The readings this adds keep their own times; ones already kept keep theirs.
            for (key, time) in kept.times where !had.contains(key) { keptWallByKey[key] = time }
            // A session that hasn't read a sign state yet takes the kept one (and the kept current's sign), as a restore
            // does, so a kept unsigned current or power shows its unknown direction (#791 follow-up); the session's own
            // sign state, when it comes, is judged over it as every later reading is.
            if !powerSign.present { takeKeptSign(t) }
            refresh()
            return
        }
        let t = kept.telemetry()
        telemetry = t
        keptTelemetry = t
        keptWallMs = DisplayTime.shows(kept.capturedWallMs) ? kept.capturedWallMs : nil
        keptWallByKey = kept.times
        telemetryFromSession = false
        // A damaged capture time (out of range) is no last-seen time at all.
        lastSeen = DisplayTime.shows(kept.capturedWallMs) ? kept.capturedDate : nil
        shownOdometerWallMs = t.metric(MaintenanceView.odometerKey) == nil ? nil : (DisplayTime.shows(kept.capturedWallMs) ? kept.capturedWallMs : 0)
        let mine = saved()
        driveModeProduct = ModelNames.driveModeLabelProduct(DeviceIdentity(serial: mine?.serial, advertisedPid: mine?.advertisedPid))
        powerSign = PowerSign()
        takeKeptSign(t)
        switch t.number("lock_status") {
        case 1: panel.restoreLastKnownLock(true)
        case 0: panel.restoreLastKnownLock(false)
        default: break
        }
        refresh()
    }

    /// PowerSign from kept readings: their sign state, else their current. A kept snapshot doesn't say whether a negative
    /// current came from the value's own sign bit or from Telemetry still applying an old 0/1 sign after a 254, and
    /// PowerSign counts only the first kind; so a kept negative is evidence only when nothing kept says a sign state was
    /// read (#799 r1 P3).
    private func takeKeptSign(_ t: Telemetry) {
        if let state = t.metric("current_sign_state"), let n = state.numericValue, n.isFinite {
            powerSign.signState(n)
        } else if let current = t.number("current_a"), current.isFinite {
            powerSign.current(current)
        }
    }

    /// How many times this scooter's readings history was cleared: Home's charts drop their points with it.
    @Published private(set) var historyClears = 0

    /// The session clock (`nowMs`) at this scooter's last history clear, nil before any. Taken where the clear happens and
    /// monotonic, as HistoryObserver's cutoff is, and kept on the connection, so every Live trend, also one made after the
    /// clear, leaves out the readings reported before it (#841 r1).
    private(set) var historyClearedMs: Int64?

    /// Each reading's report time when the history was last cleared, so a report in the clear's own millisecond can be
    /// told from the one the clear left out (#856 r1).
    private var clearStamps: [String: Int64] = [:]

    /// Whether `key`'s reading was reported after the last history clear (always, with none).
    func reportedSinceClear(_ key: String) -> Bool {
        guard let cut = historyClearedMs else { return true }
        guard let m = readings.groups.lazy.flatMap(\.metrics).first(where: { $0.key == key }) else { return false }
        return ScooterConnection.reportedSince(m.updatedMs, cut: cut, atClear: clearStamps[key])
    }

    /// A report after the clear's millisecond counts; one in it counts unless it is the report the reading already
    /// had at the clear (`atClear`), as whole milliseconds can't order the two.
    static func reportedSince(_ updatedMs: Int64, cut: Int64, atClear: Int64?) -> Bool {
        updatedMs > cut || (updatedMs == cut && atClear != cut)
    }

    /// Clear readings history (Android drops the scooter's display cache): the readings kept from before go, and with no
    /// link up so do the last session's, so Home shows none until the scooter reports again.
    func historyCleared() {
        historyClears += 1
        historyClearedMs = max(historyClearedMs ?? nowMs, nowMs)
        clearStamps = Dictionary(readings.groups.flatMap(\.metrics).map { ($0.key, $0.updatedMs) }, uniquingKeysWith: max)
        keptTelemetry = nil
        keptWallMs = nil
        keptWallByKey = [:]
        lastKnownWrittenMs = nil
        if phase != .ready {
            telemetry = nil
            telemetryFromSession = false
            lastSeen = nil
            shownOdometerWallMs = nil
            readings = .empty
        }
        refresh()
    }

    /// The battery level Home shows: the session's, else the kept one (the learned range reads it; #750 r1 F01).
    static func shownBattery(_ t: Telemetry, kept: Telemetry?) -> Double? {
        guard let kept, kept !== t else { return t.number("battery_percent") }
        return t.displayMerging(kept).number("battery_percent")
    }

    /// What Home shows: the session's readings over the kept ones (displayMerging), never the other way round.
    private func shownTelemetry(_ t: Telemetry) -> Telemetry {
        guard let keptTelemetry, keptTelemetry !== t else { return t }
        return t.displayMerging(keptTelemetry)
    }

    private func keepLastKnown(force: Bool) {
        if !transport.isSimulated, let onHistory {
            // force: the link is ending (or the owner closed it); otherwise a report arrived.
            if force { onHistory([], false, scheduler.nowMs) }
            else if telemetryFromSession, let telemetry { onHistory(telemetry.metrics, true, scheduler.nowMs) }
        }
        guard let onLastKnown, !transport.isSimulated, telemetryFromSession, let telemetry, let lastSeen else { return }
        let now = scheduler.nowMs
        if !force, let written = lastKnownWrittenMs, now - written < LastKnownReadings.writeIntervalMs { return }
        let snapshot = LastKnownReadings(telemetry: telemetry, capturedWallMs: Int64((lastSeen.timeIntervalSince1970 * 1000).rounded()),
                                         wallOf: { [unowned self] in self.readingWallMs($0) })
        // The ready callback runs before the first reports: an empty snapshot is never written (nor counted).
        guard snapshot.hasReadings else { return }
        lastKnownWrittenMs = now
        onLastKnown(snapshot)
    }

    /// Stops for good with `why` shown; `logged` is its activity line (BleController's notice: the English words), else
    /// `why` itself.
    private func stop(_ why: String, failure: SessionFailure? = nil, logged: String? = nil) {
        noteEvent(logged ?? why)
        identifying = false
        if findPick != nil && !opened { findNotice = why }
        endFind()
        let s = session
        session = nil
        s?.close()
        transport.shutdown()
        let note = onStopped?(failure)
        stopFailure = failure
        heldNote = note ?? why
        phase = .stopped(note ?? why)
    }

    /// A connection event for the report diagnostics, in the phase it happened in (BleController.recordDiagnostic).
    private func diagnostic(_ reason: ConnectionEventLog.Reason, _ code: Int = -1) { onDiagnostic?(reason, code, diagnosticPhase) }

    /// The report diagnostics file's readings and tally: this connection's readings now (as Data › Diagnostics exports
    /// them) on its monotonic clock.
    var diagnosticReadings: (metrics: [Metric], nowMs: Int64, tally: DiagnosticsTally?) {
        (telemetry?.metrics ?? [], scheduler.nowMs, telemetry?.tally)
    }

    /// BleController's state names for this connection's phase.
    var diagnosticPhase: ConnectionEventLog.Phase {
        switch phase {
        case .idle, .stopped, .closed: return .DISCONNECTED
        case .searching: return .SCANNING
        case .connecting, .reconnecting: return .CONNECTING
        case .checkingOwner, .opening: return .AUTHENTICATING
        case .ready: return .READY
        case .waitingForBluetooth: return .WAITING
        }
    }

    /// A change the gate refused before sending: its command event (BleController logs Volt's refusals too).
    /// `origin`: whose change it was (the owner's, or Keep the scooter on's AUTOMATIC_KEEP_ON), as the log keeps it.
    private func logRefusal(_ request: ChangeRequest, _ feature: String, _ value: Int, origin: MutationGate.Origin = .user) {
        guard case .refused(let reason, _) = request else { return }
        onCommand?(session, nil, CommandLog.refused(feature, value: value, reason: reason, wallMs: Int64(Date().timeIntervalSince1970 * 1000),
                                                    origin: origin))
    }

    /// The security paths (ScooterConnection+Security, +Release) run due timers too.
    func catchUp() { (scheduler as? CatchUpScheduler)?.runDue() }
}
