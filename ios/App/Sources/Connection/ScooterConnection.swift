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
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var readings = DashboardReadings.empty
    @Published private(set) var ownerCheckVariant = ""
    @Published private(set) var serial: String?
    var isSimulated: Bool { transport.isSimulated }

    /// Called once per session when it opens (serial read), to update the saved scooter.
    var onOpened: ((_ serial: String, _ candidate: ScooterCandidate?, _ advertisedPid: String?) -> Void)?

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
        transport.attach(s)
        s.linkReady()
        catchUp()
    }

    func transportReceived(_ bytes: [UInt8]) {
        session?.linkReceived(bytes)
        catchUp()
    }

    func transportWriteFinished(_ success: Bool) {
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
            phase = .ready
            if let serial = s.serial { onOpened?(serial, transport.candidate, transport.advertisedPid) }
            publishReadings(s)
        case .failed(let failure):
            log.info("session ended: \(String(describing: failure), privacy: .public)")
            switch failure {
            case .linkLost, .signalLost, .writeTimedOut, .writeFailed:
                // Reconnect: the transport reports the drop (transportLost) and reopens. The session already closed a
                // link it gave up on.
                if !userClosed { phase = .reconnecting }
                if transport.isSimulated { session = nil; transport.open() }
            default:
                stop(L.failure(failure))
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

    // MARK: helpers

    /// Re-reads the readings (the charging rule ages them).
    func refresh() { if let session { publishReadings(session) } }

    private func publishReadings(_ s: Session) {
        let next = DashboardReadings(telemetry: s.telemetry, nowMs: scheduler.nowMs,
                                     driveModeProduct: ModelNames.driveModeLabelProduct(s.identity))
        if next != readings { readings = next }
    }

    private var isStopped: Bool { if case .stopped = phase { return true } else { return false } }

    private func stop(_ why: String) {
        let s = session
        session = nil
        s?.close()
        transport.shutdown()
        phase = .stopped(why)
    }

    private func catchUp() { (scheduler as? CatchUpScheduler)?.runDue() }
}
