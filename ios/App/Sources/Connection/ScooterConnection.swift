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
}

/// Transport events, delivered on the main queue.
protocol TransportEvents: AnyObject {
    func transportSearching()
    func transportConnecting()
    func transportReady()
    func transportReceived(_ bytes: [UInt8])
    func transportWriteFinished(_ success: Bool)
    func transportLost()
    func transportUnavailable(_ why: BluetoothAvailability)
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
    let title: String
    @Published private(set) var phase: Phase = .idle {
        didSet {
            guard phase != oldValue else { return }
            // Readings are live only while the session is open: leaving .ready dims them at once.
            if phase == .ready || oldValue == .ready { refresh() }
            if phase == .checkingOwner { armOwnerCheckDeadline() }
        }
    }
    @Published private(set) var readings = DashboardReadings.empty
    /// When the scooter last sent anything this app saw (wall clock), for "last seen".
    @Published private(set) var lastSeen: Date?
    @Published private(set) var ownerCheckVariant = ""
    @Published private(set) var serial: String?
    /// The lock bar and the Controls page (ControlPanel over this connection's session).
    @Published private(set) var controls = ControlPanel.Snapshot.empty
    var isSimulated: Bool { transport.isSimulated }

    /// Called once per session when it opens (serial read), to update the saved scooter.
    var onOpened: ((_ serial: String, _ candidate: ScooterCandidate?, _ advertisedPid: String?) -> Void)?
    /// Called when the connection stops for the owner (a refused key, another scooter, no key), with the failure if the
    /// session gave one. It may return words to show instead of the default.
    var onStopped: ((_ failure: SessionFailure?) -> String?)?

    /// How long an owner check may wait for the scooter's answer once its frame is written (the write itself has
    /// Session.writeTimeoutMs). Then the attempt fails and reconnects, as a lost link does.
    static let ownerCheckDeadlineMs: Int64 = 8_000

    private let transport: ConnectionTransport
    private let scheduler: SessionScheduler
    private let keyFor: () -> OwnerIdentity?
    private let saved: () -> SavedScooter?
    private let allSaved: () -> [SavedScooter]
    private let addPick: UUID?
    private let log = Logger(subsystem: "com.jjricks.volt", category: "connection")
    private(set) var session: Session?
    private var userClosed = false
    private var opened = false
    /// The last session's readings, kept after it ends so they stay on screen (dimmed) while reconnecting.
    private var telemetry: Telemetry?
    private var driveModeProduct = 0
    private var powerSign = PowerSign()
    private var deadlineToken = 0
    /// Every lock and control change goes through here, to Session.lock and Session.change (the gate and readback).
    let panel = ControlPanel()

    /// - Parameters:
    ///   - saved: the saved scooter as it is now (nil for the simulation).
    ///   - keyFor: reads the owner key from the Keychain at the moment the owner check needs it.
    ///   - addPick: the peripheral picked in Add a scooter, if this connection comes straight from Add.
    ///   - allSaved: every saved scooter, so an ambiguous match (two saved scooters fit equally) gets no key.
    init(scooterID: UUID?, title: String, transport: ConnectionTransport, scheduler: SessionScheduler,
         saved: @escaping () -> SavedScooter?, allSaved: @escaping () -> [SavedScooter] = { [] },
         keyFor: @escaping () -> OwnerIdentity?, addPick: UUID? = nil) {
        self.scooterID = scooterID
        self.title = title
        self.transport = transport
        self.scheduler = scheduler
        self.saved = saved
        self.allSaved = allSaved
        self.keyFor = keyFor
        self.addPick = addPick
        transport.events = self
    }

    func start() {
        userClosed = false
        if case .stopped = phase { phase = .idle }
        guard phase == .idle || phase == .closed else { return }
        phase = transport.isSimulated ? .connecting : .waitingForBluetooth(.unknown)
        transport.open()
    }

    /// The owner disconnects: no reconnect.
    func close() {
        userClosed = true
        session?.close()
        session = nil
        transport.shutdown()
        (scheduler as? DispatchSessionScheduler)?.cancelAll()
        phase = .closed
    }

    // MARK: TransportEvents

    func transportSearching() { if !userClosed, !isStopped { phase = .searching } }

    func transportConnecting() {
        guard !userClosed, !isStopped else { return }
        phase = opened ? .reconnecting : .connecting
    }

    func transportReady() {
        guard !userClosed, !isStopped else { return }
        // The key boundary.
        if !transport.isSimulated {
            guard let candidate = transport.candidate else { return stop(L.notThisScooter) }
            if let mine = saved() {
                // This saved scooter's key goes only to a scooter that is unambiguously this one.
                guard ScooterMatcher.mayOfferKey(of: mine, to: candidate, among: allSaved()) else { return stop(L.notThisScooter) }
            } else {
                // Not saved: only the one the owner picked in Add a scooter, and only if no saved scooter claims it.
                guard ScooterMatcher.keyOffer(candidate, saved: allSaved(), addPick: addPick) == .addPick else {
                    return stop(L.notThisScooter)
                }
            }
        }
        guard let owner = keyFor() else { return stop(L.noKey) }
        let s = Session(owner: owner, expectedSerial: saved()?.serial, advertisedPid: transport.advertisedPid ?? saved()?.advertisedPid,
                        link: transport.link, scheduler: scheduler)
        s.delegate = self
        session = s
        panel.attach(s)
        // The last readings stay (dimmed) until this session opens and publishes its own: see adopt(_:).
        transport.attach(s)
        s.linkReady()
        catchUp()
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

    func transportLost() {
        session?.linkLost()
        session = nil
        guard !userClosed, !isStopped else { return }
        phase = .reconnecting
        // A pending connect: CoreBluetooth keeps it until the scooter is back, in the background too.
        transport.open()
    }

    func transportUnavailable(_ why: BluetoothAvailability) {
        guard !userClosed, !isStopped else { return }
        session?.linkLost()
        session = nil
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
        case .ready:
            ownerCheckVariant = s.ownerCheckVariant
            serial = s.serial
            opened = true
            adopt(s)
            phase = .ready
            if let serial = s.serial { onOpened?(serial, transport.candidate, transport.advertisedPid) }
            publishReadings(s)
        case .failed(let failure):
            log.info("session ended: \(String(describing: failure), privacy: .public)")
            switch failure {
            case .linkLost, .signalLost, .writeTimedOut, .writeFailed, .changeNotConfirmed:
                // Reconnect: the transport reports the drop (transportLost) and reopens. The session already closed a
                // link it gave up on. A change with no readback in time restarts the connection too, as Android's
                // does; the lock bar or the row says the change wasn't confirmed.
                if !userClosed { phase = .reconnecting }
                if transport.isSimulated { session = nil; transport.open() }
            default:
                stop(L.failure(failure), failure: failure)
            }
        case .closed: break
        }
    }

    func sessionReadingsChanged(_ s: Session) {
        guard s === session else { return }
        publishReadings(s)
    }

    func sessionEvent(_ s: Session, _ text: String) {
        log.info("\(text, privacy: .public)")
    }

    func sessionChangeFinished(_ s: Session, _ outcome: ChangeOutcome) {
        // The panel's session, even when this connection already let it go (a change ends with its session).
        guard s === panel.session else { return }
        panel.finished(outcome, session: s)
        publishControls()
    }

    // MARK: changes (the gated write path only)

    /// Lock (true) or unlock (false): Session.lock, so the gate decides and the readback confirms.
    @discardableResult
    func lock(_ locked: Bool) -> ChangeRequest {
        let request = panel.lock(locked)
        publishControls()
        catchUp()
        return request
    }

    /// One control to one value the Controls page offers: Session.change, through the gate.
    @discardableResult
    func change(_ feature: String, to value: Int) -> ChangeRequest {
        let request = panel.change(feature, to: value)
        publishControls()
        catchUp()
        return request
    }

    /// The confirmation to ask before this change (official-mapped models only), or nil.
    func caution(_ feature: String, _ value: Int) -> String? { panel.caution(feature, value) }

    private func publishControls() {
        let next = panel.snapshot()
        if next != controls { controls = next }
    }

    #if DEBUG
    /// Renders and tests: the simulated scooter behind this connection, if it is one.
    var simulationScene: SimulationScene? { (transport as? SimulatedTransport)?.scene }
    #endif

    // MARK: helpers

    /// Re-reads the readings: each one ages by its own rule, so they're re-judged even when nothing arrives.
    func refresh() {
        publishControls()
        guard let telemetry else { return }
        let next = DashboardReadings(telemetry: telemetry, nowMs: scheduler.nowMs, linkUp: phase == .ready,
                                     driveModeProduct: driveModeProduct, currentSigned: powerSign.signedNow)
        if next != readings { readings = next }
    }

    /// The new session's readings replace the last ones only once it has opened (serial and status read).
    private func adopt(_ s: Session) {
        guard telemetry !== s.telemetry else { return }
        telemetry = s.telemetry
        powerSign = PowerSign()
    }

    private func publishReadings(_ s: Session) {
        adopt(s)
        driveModeProduct = ModelNames.driveModeLabelProduct(s.identity)
        // PowerSign (Android's live displays): whether this scooter's current carries a direction.
        if let state = s.telemetry.metric("current_sign_state"), let n = state.numericValue, n.isFinite { powerSign.signState(n) }
        if let current = s.telemetry.number("current_a"), current.isFinite { powerSign.current(current) }
        lastSeen = Date()
        refresh()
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
            self.session = nil
            self.phase = .reconnecting
            s.close() // closes the link; the transport reports the drop (transportLost) and reopens
            if self.transport.isSimulated { self.transport.open() }
        }
    }

    private var isStopped: Bool { if case .stopped = phase { return true } else { return false } }

    private func stop(_ why: String, failure: SessionFailure? = nil) {
        let s = session
        session = nil
        s?.close()
        transport.shutdown()
        let note = onStopped?(failure)
        phase = .stopped(note ?? why)
    }

    private func catchUp() { (scheduler as? CatchUpScheduler)?.runDue() }
}
