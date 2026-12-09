// The Security page and Release this scooter on the iPhone's connection, against the connection double (a simulated
// scooter behind a stand-in transport, ManualScheduler): what the page's rows show, the words a tap gets, the bytes that
// reach the double, and every way a release ends (confirmed, refused, unanswered, a quick drop by the scooter, a drop of
// another kind) with its hold, the held question, Reconnect, and the owner-key backup rule. No radio, synthetic keys and
// PINs only.

import SwiftUI
import UIKit
import XCTest
import VoltBLE
import VoltKit
@testable import Volt

private let testKey = "860012345678"

private final class DoubleTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter
    var drop: LinkDrop?
    private(set) var opens = 0

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler; self.candidate = candidate
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
    }
    var link: ScooterLink { scooter }
    var isSimulated: Bool { false }
    var lastDrop: LinkDrop? { drop }
    func open() {
        opens += 1
        // A scooter whose link a session closed answers nothing more: a new link is a fresh one (as a reconnect is).
        if scooter.closed { scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler) }
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter.session = session }
    func shutdown() {}
}

final class SecurityScreensTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: DoubleTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!

    override func setUp() {
        MainActor.assumeIsolated { HeldSecurityNotice.shared.clear() }
        suite = "volt-security-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        model.makeTransport = { [unowned self] _, _ in
            if let t = self.transport { return t }
            let t = DoubleTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func t(_ key: String) -> String { TextCatalog.string(key) }

    /// Connects with both libraries open: a Release refuses with "Your local scooter service is starting." until the
    /// ride library has opened, and the charge store's first open says its storage is unavailable ahead of a Release's
    /// hold. Both land on the main thread; waited for, bounded (the slow suite, Dec 5 2026: eleven release tests got the
    /// starting words on a loaded runner, and the wait timed out without saying so).
    private func connect() throws -> ScooterConnection {
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while (model.rides.opening_ || !model.rides.storageReady) && Date() < end {
            model.rides.drain(); MainQueueWait.drain(timeout: max(0, end.timeIntervalSinceNow))
        }
        XCTAssertTrue(model.rides.storageReady, "the ride library opened")
        awaitChargeStore()
        let c = try XCTUnwrap(model.connect(scooter.id))
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        return c
    }

    private func parked() {
        transport.scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
    }

    /// Runs the main queue until everything posted to it before now has run (a release's completion is posted there),
    /// 30 s at most. A fixed spin isn't enough: one run-loop wake-up serves a due timer or the main queue, not both, so
    /// on a slow runner a slow timer can use up a short spin before the queue is served (GitHub's run of 7162c443).
    private func flushMain() {
        var drained = false
        DispatchQueue.main.async { drained = true }
        let end = Date().addingTimeInterval(30)
        while !drained && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Waits for the charge library's first open, which runs on the charge queue and lands on the main thread: before it,
    /// charges.unavailable() says the storage is unavailable, ahead of a Release's hold. GitHub's slower runner hadn't
    /// opened it when testNoRideOrChargeRecordingStartsWhileReleaseWaits asked (#796's app job, Dec 4). Real time only
    /// bounds a hang; nothing here is timed.
    private func awaitChargeStore() {
        let deadline = Date().addingTimeInterval(30)
        while (!model.charges.storageReady || model.charges.loading) && Date() < deadline {
            model.charges.drain(); MainQueueWait.drain(timeout: max(0, deadline.timeIntervalSinceNow))
        }
        XCTAssertTrue(model.charges.storageReady, "the charge library opened")
    }

    private func securityFrames() -> [[UInt8]] {
        transport.scooter.written.compactMap { f -> [UInt8]? in
            switch f.kind {
            case .pinRead: return f.bytes
            case .change(let c) where c.security: return f.bytes
            default: return nil
            }
        }
    }

    // MARK: the page's rows

    func testThePinRowsFollowTheReadAndTheSetConfirms() throws {
        let c = try connect()
        XCTAssertTrue(c.security.owner)
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinNotRead)
        XCTAssertNil(c.security.pinSwitch)
        XCTAssertFalse(c.security.pinSwitchEnabled, "no switch before a read")
        c.readPin()
        clock.advance(200)
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinNotSet)
        XCTAssertEqual(c.security.pinStep, 1)
        parked()
        XCTAssertNil(c.setPin("4821"))
        XCTAssertEqual(c.security.pending, "pin")
        XCTAssertTrue(c.security.pinPending)
        clock.advance(1_000)
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinEnabled)
        XCTAssertTrue(c.security.pinOn)
        XCTAssertEqual(c.security.pinStep, 2)
        XCTAssertEqual(c.securityMessage, t("ble_pin_confirmed"))
        // What reached the double: the read, the set (0x63 [1, 1, 4, 8, 2, 1], VoltKit's frames are Java's byte for byte:
        // SecurityParityTests), then the set's own read.
        let frames = securityFrames()
        XCTAssertEqual(frames.map { $0[3] }, [0x7a, 0x63, 0x7a])
        XCTAssertEqual(frames[0].count, 7)
        XCTAssertEqual(Array(frames[1][5..<11]), [1, 1, 4, 8, 2, 1])
        XCTAssertEqual(c.security.footnote, SecurityText.securityNotice)
    }

    func testSetPinsLastTapSaysWhyAndSendsNothing() throws {
        let c = try connect()
        // Before a motion report: the session's words, inside the dialog's "didn't start" line.
        XCTAssertEqual(c.setPin("1234"), SecurityText.pinNotStarted(t("ble_waiting_speed_report")))
        parked()
        transport.scooter.acknowledgesChanges = false
        c.lock(false)
        XCTAssertEqual(c.setPin("1234"), SecurityText.pinWait)
        XCTAssertTrue(securityFrames().isEmpty)
    }

    func testProximityOnIsNeverOfferedWithoutAKnownPairingAndOffStillWorks() throws {
        var status = SimulatedScooter.standardReplies(serial: "N2538000US0000001")[.vehicle]!
        status[14] = 1 // proximity unlock on (status byte 13 bit 0)
        let c = try connect()
        transport.scooter.replies[.vehicle] = status
        transport.scooter.pinReply = [0, 1, 1, 2, 3, 4]
        clock.advance(2_100)
        c.readPin(); clock.advance(200); parked()
        XCTAssertEqual(c.security.proximity, 1)
        XCTAssertFalse(c.security.paired, "iOS never says")
        XCTAssertEqual(c.security.proximityNote, SecurityText.unknownPairingNote)
        XCTAssertTrue(c.security.proximitySwitchEnabled, "turning it off needs no pairing")
        XCTAssertEqual(c.pair(), true, "the iPhone explains instead of pairing")
        c.setProximity(false)
        clock.advance(1_000)
        XCTAssertEqual(c.security.proximity, 0)
        XCTAssertFalse(c.security.proximitySwitchEnabled, "on needs the pairing")
        XCTAssertEqual(c.security.proximityReason, SecurityText.pairFirst)
        XCTAssertEqual(securityFrames().last.map { Array($0[3...5]) }, [0x61, 1, 0])
    }

    /// #949 F04: a Widgets Shortcuts square for Proximity unlock is judged by the security reading, as Clean's circle:
    /// live and reported, full strength with no ", last seen"; past the status's 7 s window, dimmed and said last seen.
    func testTheProximitySquareIsLiveWhileItsReadingIs() throws {
        var status = SimulatedScooter.standardReplies(serial: "N2538000US0000001")[.vehicle]!
        status[14] = 1 // proximity unlock on (status byte 13 bit 0)
        let c = try connect()
        transport.scooter.replies[.vehicle] = status
        clock.advance(2_100); parked(); flushMain()
        XCTAssertTrue(c.security.proximityMapped)
        XCTAssertEqual(c.security.proximity, 1)
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:proximity_key"))
        XCTAssertFalse(ShortcutsWidget.stale(entry, c), "live and reported: full strength")
        XCTAssertFalse(CleanHomeQuickLogic.proximityItem(entry.id, entry, c.security, fresh: true).lastSeen)
        transport.scooter.silent = true
        let observed = try XCTUnwrap(c.session?.status.observedMs)
        clock.advance(observed + CapabilityResolver.statusMaxAgeMs + 1 - clock.nowMs); flushMain()
        XCTAssertEqual(c.session?.state, .ready)
        XCTAssertTrue(ShortcutsWidget.stale(entry, c), "past the window: dimmed, last seen")
    }

    func testTheSimulationRefusesEverySecurityTapWithAndroidsWords() throws {
        let c = model.startSimulation()
        clock.advance(3_000)
        c.readPin(); XCTAssertEqual(c.securityMessage, SecurityText.pinReadSimulation)
        c.enablePin(true); XCTAssertEqual(c.securityMessage, SecurityText.pinChangeSimulation)
        XCTAssertEqual(c.setPin("1234"), SecurityText.pinChangeSimulation)
        XCTAssertFalse(c.pair()); XCTAssertEqual(c.securityMessage, SecurityText.pairSimulation)
        c.setProximity(true); XCTAssertEqual(c.securityMessage, SecurityText.proximitySimulation)
        var outcome: OwnerRelease.Outcome?
        c.releaseOwner { outcome = $0 }
        flushMain()
        XCTAssertEqual(outcome, .NOT_SENT)
        XCTAssertEqual(c.securityMessage, SecurityText.releaseSimulation)
        XCTAssertFalse(c.security.owner)
    }

    // MARK: Release this scooter

    func testReleaseNeedsTheKeyInASavedBackupFirst() throws {
        _ = try connect()
        parked()
        XCTAssertNil(model.releaseRefusal(scooter.id))
        XCTAssertFalse(model.releaseKeySafe(scooter.id), "no backup holds the key yet")
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        flushMain()
        XCTAssertEqual(outcome, .NOT_SENT)
        XCTAssertTrue(securityFrames().isEmpty, "nothing sent without the backup")
        XCTAssertTrue(model.keys.hasKey(for: scooter.id))
    }

    func testAConfirmedReleaseRemovesTheScooterAfterTheLinkEnds() throws {
        let c = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        XCTAssertTrue(model.releaseKeySafe(scooter.id))
        // What this phone kept beside the key's tie goes with the scooter (#869 r1).
        KeyTie.setTiedPeripheral(defaults: settings, scooter.id.uuidString, UUID(), address: "02:00:00:00:00:21")
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        XCTAssertEqual(c.securityMessage, SecurityText.releasing)
        clock.advance(500)
        flushMain()
        XCTAssertEqual(outcome, .RELEASED)
        XCTAssertEqual(AppModel.releaseWords(.RELEASED), SecurityText.released)
        XCTAssertEqual(securityFrames(), [[0x55, 0xaa, 0x00, 0x50, 0x01, 0x01, 0x51, 0xfe, 0xfd]])
        XCTAssertNil(model.store.scooter(scooter.id))
        XCTAssertFalse(model.keys.hasKey(for: scooter.id))
        XCTAssertNil(KeyTie.tiedPeripheral(defaults: settings, scooter.id.uuidString))
        XCTAssertNil(KeyTie.tiedAddress(defaults: settings, scooter.id.uuidString))
        let opens = transport.opens
        clock.advance(60_000)
        XCTAssertEqual(transport.opens, opens, "nothing reconnects with a key the scooter no longer knows")
    }

    func testARefusedReleaseKeepsEverything() throws {
        let c = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = 3
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        clock.advance(500); flushMain()
        XCTAssertEqual(outcome, .REJECTED)
        XCTAssertEqual(AppModel.releaseWords(.REJECTED), SecurityText.releaseRefused)
        XCTAssertNotNil(model.store.scooter(scooter.id))
        XCTAssertFalse(model.releaseHeld(scooter.id))
        XCTAssertEqual(c.phase, .ready)
    }

    func testAnUnansweredReleaseHoldsEveryReconnectUntilTheOwnerChooses() throws {
        let c = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        clock.advance(Session.changeTimeoutMs + 200); flushMain()
        XCTAssertEqual(outcome, .NOT_CONFIRMED)
        XCTAssertNil(AppModel.releaseWords(.NOT_CONFIRMED), "the held sheet speaks for it")
        XCTAssertTrue(model.releaseHeld(scooter.id))
        XCTAssertEqual(model.releaseOwed, scooter.id)
        XCTAssertNotNil(model.store.scooter(scooter.id), "kept: it may not have released")
        XCTAssertTrue(model.keys.hasKey(for: scooter.id))
        let opens = transport.opens
        clock.advance(60_000)
        XCTAssertEqual(transport.opens, opens, "no automatic reconnect")
        XCTAssertEqual(c.phase, .closed)
        // Closing the sheet keeps the hold; Connect asks again and connects nothing.
        model.releaseAsked(scooter.id)
        XCTAssertNil(model.releaseOwed)
        XCTAssertNil(model.connect(scooter.id))
        XCTAssertEqual(model.releaseOwed, scooter.id)
        XCTAssertEqual(transport.opens, opens)
        // The hold is on disk: a new model (a relaunch) holds it too.
        let again = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        XCTAssertTrue(again.releaseHolds.held(scooter.id.uuidString))
        // Reconnect ends it, and the current scooter connects.
        model.reconnectHeldRelease(scooter.id)
        XCTAssertFalse(model.releaseHeld(scooter.id))
        clock.advance(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
    }

    func testTheScooterEndingTheLinkQuicklyIsItsAnswerAndAnyOtherDropHolds() throws {
        // The UT5 MAX ends the link ~88 ms after the release: released.
        var c = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        transport.scooter.onRelease = { [unowned self] in
            self.transport.drop = LinkDrop(native: true, code: 19, adapterOn: true, atMs: self.clock.nowMs + 88)
            self.clock.after(88) { self.transport.events?.transportLost() }
        }
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        clock.advance(500); flushMain()
        XCTAssertEqual(outcome, .RELEASED)
        XCTAssertNil(model.store.scooter(scooter.id))

        // A lost link (supervision timeout) after the send: not the scooter's answer, so held.
        setUp()
        transport = nil
        c = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        transport.scooter.onRelease = { [unowned self] in
            self.transport.drop = LinkDrop(native: false, code: OwnerRelease.LINK_LOST, adapterOn: true, atMs: self.clock.nowMs + 50)
            self.clock.after(50) { self.transport.events?.transportLost() }
        }
        outcome = nil
        model.release(scooter.id) { outcome = $0 }
        clock.advance(500); flushMain()
        XCTAssertEqual(outcome, .NOT_CONFIRMED)
        XCTAssertTrue(model.releaseHeld(scooter.id))
        XCTAssertNotNil(model.store.scooter(scooter.id))
        XCTAssertEqual(c.phase, .closed)
    }

    func testReleaseRefusalsBeforeTheSheet() throws {
        XCTAssertEqual(model.releaseRefusal(scooter.id), SecurityText.releaseConnectFirst)
        _ = try connect()
        XCTAssertEqual(model.releaseRefusal(scooter.id), t("ble_waiting_speed_report"))
        transport.scooter.push(0x92, [0, 0, 1, 40, 0]); clock.advance(100)
        XCTAssertEqual(model.releaseRefusal(scooter.id), t("ble_stop_scooter_first"))
    }
}

extension SecurityScreensTests {
    /// A proximity change whose link drops after it went out: "reconnecting to confirm", then the reconnect's first
    /// status read confirms it (ProximityFollowUp), never "cancelled".
    func testAProximityChangeDroppedAfterSendingIsConfirmedAfterTheReconnect() throws {
        var status = SimulatedScooter.standardReplies(serial: "N2538000US0000001")[.vehicle]!
        status[14] = 1
        let c = try connect()
        transport.scooter.replies[.vehicle] = status
        clock.advance(2_100); parked()
        XCTAssertEqual(c.security.proximity, 1)
        // The scooter takes it (its status now reads off) and drops the link before any answer.
        transport.scooter.acknowledgesChanges = false
        c.setProximity(false)
        clock.advance(50)
        XCTAssertNotNil(c.proximitySent)
        status[14] = 0
        transport.scooter.replies[.vehicle] = status
        transport.events?.transportLost()
        XCTAssertTrue(c.security.confirming)
        XCTAssertEqual(c.security.proximityNote, SecurityText.reconnectingNote)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertFalse(c.security.confirming)
        XCTAssertEqual(c.securityMessage, TextCatalog.string("ios_security_proximity_confirmed_off"))
    }

    /// The "reconnecting" result names the scooter's own Bluetooth restart only for a native drop of this link, after
    /// the change went out (Release's drop.atMs >= sentMs, #851 round 1): an earlier link's drop says nothing.
    func testTheReconnectingResultReadsOnlyThisLinksDrop() throws {
        func token(native: Bool) -> String {
            CommandEvidence.closedToken(ProximityFollowUp.closedResult(key: ProximityFollowUp.KEY, sent: true, guided: false,
                                                                       reconnecting: true, nativeDrop: native), read: nil)
        }
        XCTAssertNotEqual(token(native: true), token(native: false))
        var status = SimulatedScooter.standardReplies(serial: "N2538000US0000001")[.vehicle]!
        status[14] = 1
        let c = try connect()
        transport.scooter.replies[.vehicle] = status
        clock.advance(2_100); parked()
        func dropAfterSending(_ dropAtMs: (Int64) -> Int64) -> String? {
            transport.scooter.acknowledgesChanges = false
            c.setProximity(c.security.proximity != 1)
            clock.advance(50)
            guard let sentMs = c.proximitySent?.ms else { XCTFail("not sent"); return nil }
            transport.drop = LinkDrop(native: true, code: 19, adapterOn: true, atMs: dropAtMs(sentMs))
            transport.events?.transportLost()
            let result = model.activity.results.first { $0.key == ProximityFollowUp.KEY }?.token
            clock.advance(3_000)
            XCTAssertEqual(c.phase, .ready)
            transport.scooter.acknowledgesChanges = true
            parked()
            return result
        }
        // A native drop left from an earlier link: not this change's.
        XCTAssertEqual(dropAfterSending { $0 - 1_000 }, token(native: false))
        // This link's own native drop, after the send: the scooter's restart.
        XCTAssertEqual(dropAfterSending { $0 + 10 }, token(native: true))
    }

    // MARK: a PIN or proximity change that doesn't go through (#744 review F06)

    /// Connected, parked, the PIN read as set and on (1234, made up).
    /// Android #991: Security on screen reads the PIN state itself (one 0x7A, no button), once per visit and link, so
    /// the switch is usable at once; it writes nothing. Leaving the page (or Volt leaving the screen) lets the next visit
    /// read again.
    func testSecurityReadsThePinStateWhenItOpens() throws {
        let c = try connect()
        transport.scooter.pinReply = [0, 1, 1, 2, 3, 4]
        parked()
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinNotRead)
        c.securityShown()
        clock.advance(200)
        XCTAssertEqual(securityFrames().count, 1, "one read")
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinEnabled)
        XCTAssertTrue(transport.scooter.changes.filter(\.security).isEmpty, "nothing written")
        clock.advance(Session.pinFreshMs + 1); parked()
        c.securityShown()
        clock.advance(200)
        XCTAssertEqual(securityFrames().count, 1, "once per visit")
        c.securityLeft()
        c.securityShown()
        clock.advance(200)
        XCTAssertEqual(securityFrames().count, 2, "a new visit reads again")
        model.appVisible(false); model.appVisible(true)
        clock.advance(Session.pinFreshMs + 1); parked()
        c.securityShown()
        clock.advance(200)
        XCTAssertEqual(securityFrames().count, 3, "Volt back on screen: a new visit")
    }

    private func pinRead() throws -> ScooterConnection {
        let c = try connect()
        transport.scooter.pinReply = [0, 1, 1, 2, 3, 4]
        parked()
        c.readPin()
        clock.advance(200)
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinEnabled)
        return c
    }

    func testARefusedPinSetSaysSoAndThePinIsNoLongerShownAsItWas() throws {
        let c = try pinRead()
        transport.scooter.refusesChanges = 3
        XCTAssertNil(c.setPin("4821"))
        clock.advance(200)
        XCTAssertEqual(c.securityMessage, t("ble_change_rejected"))
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinNotRead, "unknown until read again")
        XCTAssertNil(c.security.pending)
        XCTAssertEqual(c.phase, .ready, "a refusal keeps the link")
    }

    func testARefusedPinSwitchSaysSoToo() throws {
        let c = try pinRead()
        transport.scooter.refusesChanges = 1
        c.enablePin(false)
        clock.advance(200)
        XCTAssertEqual(c.securityMessage, t("ble_change_rejected"))
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinNotRead)
    }

    /// #964, one tap: with a stale PIN read the switch's change waits for Volt's own read, shown as pending with
    /// "Applying …", then goes out by itself; leaving Security drops a waiting one with nothing sent.
    func testOneTapWaitsForVoltsOwnPinReadThenSends() throws {
        let c = try connect()
        transport.scooter.pinReply = [0, 0, 1, 2, 3, 4]
        parked()
        c.enablePin(true)
        XCTAssertEqual(c.security.pending, "pin", "held for the read: pending, as a change in flight")
        XCTAssertTrue(c.security.busy)
        XCTAssertEqual(c.securityMessage, TextCatalog.string("ble_applying", (ScooterCommands.feature("pin")?.label ?? "pin").lowercased()))
        XCTAssertEqual(securityFrames().map { $0[3] }, [0x7a], "only the read so far")
        clock.advance(1_000)
        XCTAssertEqual(securityFrames().map { $0[3] }, [0x7a, 0x63, 0x7a], "the read, the change, its own read")
        XCTAssertTrue(c.security.pinOn)
        XCTAssertNil(c.security.pending)
        // Stale again: a tap, then the page closes before the read answers. Nothing is sent.
        clock.advance(Session.pinFreshMs + 1)
        parked()
        c.enablePin(false)
        XCTAssertEqual(c.security.pending, "pin")
        c.securityLeft()
        XCTAssertNil(c.security.pending)
        clock.advance(1_000)
        XCTAssertEqual(securityFrames().map { $0[3] }, [0x7a, 0x63, 0x7a, 0x7a], "the read answered; no change went out")
        XCTAssertTrue(c.security.pinOn)
    }

    /// #991 (#964 review finding 5, #990 F01): the switch whose change waits for its PIN read stays enabled, so a second
    /// tap reaches the hold and cancels it with nothing sent; the other switch stays disabled, as for any change in flight.
    func testTheHeldSwitchStaysEnabledAndASecondTapCancels() throws {
        let c = try pinRead()
        transport.scooter.pinReply = nil // the next read goes unanswered: the change waits
        clock.advance(Session.pinFreshMs + 1)
        parked()
        c.enablePin(false)
        XCTAssertEqual(c.security.pending, "pin")
        XCTAssertEqual(c.security.held, "pin")
        XCTAssertTrue(c.security.busy)
        XCTAssertTrue(c.security.pinSwitchEnabled, "the waiting switch stays enabled")
        XCTAssertFalse(c.security.proximitySwitchEnabled, "the other switch waits")
        c.enablePin(false)
        XCTAssertEqual(c.securityMessage, t("ble_result_cancelled"))
        XCTAssertNil(c.security.pending)
        XCTAssertNil(c.security.held)
        transport.scooter.pinReply = [0, 1, 1, 2, 3, 4]
        clock.advance(Session.pinReadTimeoutMs + PinReadHold.expiryMs)
        XCTAssertEqual(securityFrames().map { $0[3] }, [0x7a, 0x7a], "the two reads; no change went out")
        // A change in flight (sent, not a held one) keeps both switches disabled.
        clock.advance(Session.pinFreshMs + 1); parked()
        c.readPin(); clock.advance(200); parked()
        transport.scooter.acknowledgesChanges = false
        c.enablePin(false)
        XCTAssertEqual(c.security.pending, "pin")
        XCTAssertNil(c.security.held)
        XCTAssertFalse(c.security.pinSwitchEnabled, "a change in flight can't be cancelled from the switch")
    }

    /// #1013 F01: every way a held switch change ends leaves the page's state without it at that moment, before any later
    /// reading could refresh it, so the switch stops showing as pending with the words. Before, a read that timed out
    /// said "PIN status missing" with the hold still published and dropped it unpublished: the switch stayed pending and
    /// enabled, and a tap meant to cancel found no hold and started a fresh read and the change again.
    func testEveryEndOfAHeldChangeLeavesNoPendingSwitch() throws {
        let c = try pinRead()
        /// Holds the PIN switch's change (the read stale and, with `reply` nil, unanswered).
        func hold(_ reply: [UInt8]?) {
            transport.scooter.pinReply = reply
            clock.advance(Session.pinFreshMs + 1)
            parked()
            c.enablePin(false)
            XCTAssertEqual(c.security.held, "pin")
            XCTAssertEqual(c.securityMessage, Self.applyingPin)
        }
        func assertEnded(_ words: String?, _ why: String, line: UInt = #line) {
            if let words { XCTAssertEqual(c.securityMessage, words, why, line: line) }
            XCTAssertNil(c.security.held, why + ": the held change is gone from the page", line: line)
            XCTAssertNil(c.security.pending, why + ": the switch no longer shows as pending", line: line)
            XCTAssertFalse(c.security.busy, why, line: line)
        }

        // The read times out: stepped 1 ms at a time, so the page is looked at the moment the words come, before any
        // later reading.
        hold(nil)
        var waited: Int64 = 0
        while c.securityMessage != t("ble_pin_status_missing") && waited < Session.pinReadTimeoutMs + 1_000 { clock.advance(1); waited += 1 }
        assertEnded(t("ble_pin_status_missing"), "read timed out")
        // A tap now is a new change, as any first tap: it reads again (nothing is cancelled, nothing is sent yet).
        let reads = securityFrames().count
        parked()
        c.enablePin(false)
        XCTAssertEqual(c.securityMessage, Self.applyingPin)
        XCTAssertEqual(securityFrames().count, reads + 1, "a new read, no change")
        c.enablePin(false)
        assertEnded(t("ble_result_cancelled"), "second tap")
        // That read goes unanswered too; its late window passes, so the next answer is the next read's.
        clock.advance(Session.pinReadTimeoutMs + PinReadHold.Reads.lateMs)

        // The read answers with something that doesn't parse, or the scooter's error status.
        for reply: [UInt8] in [[0, 5, 1, 2, 3, 4], [7]] {
            hold(reply)
            var steps = 0
            while c.security.held != nil && c.securityMessage == Self.applyingPin && steps < 1_000 { clock.advance(1); steps += 1 }
            assertEnded(t("ble_pin_state_unavailable"), "failed read \(reply)")
        }

        // The page left.
        hold(nil)
        c.securityLeft()
        assertEnded(nil, "page left")
        clock.advance(Session.pinReadTimeoutMs + PinReadHold.expiryMs)

        // The link drops mid-wait: the page goes empty with the link.
        hold(nil)
        transport.events?.transportLost()
        assertEnded(nil, "link lost")
        XCTAssertEqual(securityFrames().filter { $0[3] != 0x7a }, [], "no change went out on any of these")
    }

    private static var applyingPin: String { ScooterConnection.applying("pin") }

    /// Renders (RENDER_DIR): Security with the PIN switch's change waiting for its read; the switch stays enabled.
    @MainActor
    func testRenderHeldPinSwitch() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let c = try pinRead()
        transport.scooter.pinReply = nil
        clock.advance(Session.pinFreshMs + 1)
        parked()
        c.enablePin(false)
        XCTAssertEqual(c.security.held, "pin")
        var heldWhenDrawn: String?, enabledWhenDrawn = false
        for (name, width, type) in TestRenderPNG.sizes {
            let page = ScrollView { SecuritySection(connection: c).padding(16) }.background(VoltPalette.background).environmentObject(model!)
            // The page drawn before this one went away, and leaving Security drops a held change: hold it again once this
            // page is on screen.
            try TestRenderPNG.png(page, width: width, type: type, to: URL(fileURLWithPath: dir).appendingPathComponent("security-pin-held-\(name).png"),
                                  prepare: {
                                      if c.security.held == nil { c.enablePin(false) }
                                      heldWhenDrawn = c.security.held; enabledWhenDrawn = c.security.pinSwitchEnabled
                                  })
            XCTAssertEqual(heldWhenDrawn, "pin", name + ": held when drawn")
            XCTAssertTrue(enabledWhenDrawn, name)
        }
    }

    /// The proximity switch's change held for its read: its switch stays enabled (a second tap cancels); the PIN switch
    /// waits. (A held proximity change needs a known pairing, which the iPhone never has: the rule as Android's.)
    func testAHeldProximitySwitchStaysEnabled() {
        var s = SecurityState()
        s.owner = true; s.busy = true; s.pending = "proximity_key"; s.held = "proximity_key"; s.proximity = 1
        XCTAssertTrue(s.proximitySwitchEnabled)
        XCTAssertFalse(s.pinSwitchEnabled, "the other switch waits")
        s.held = nil
        XCTAssertFalse(s.proximitySwitchEnabled, "a change in flight disables it")
    }

    func testAnUnconfirmedPinSetSaysSoAndForgetsThePin() throws {
        let c = try pinRead()
        // Acknowledged, but the scooter keeps its old PIN: the follow-up read never matches.
        transport.scooter.appliesChanges = false
        XCTAssertNil(c.setPin("4821"))
        clock.advance(Session.changeTimeoutMs + 500)
        XCTAssertEqual(c.securityMessage, t("ble_failed_not_confirmed"))
        XCTAssertEqual(c.security.pinStatus, SecurityText.pinNotRead)
        XCTAssertNotEqual(c.security.pinStatus, SecurityText.pinEnabled)
    }

    func testAPinChangeDroppedBeforeItGoesOutSaysWhy() throws {
        let c = try pinRead()
        // A read is being written (slowly), so the change waits in the queue; the scooter starts moving meanwhile.
        transport.scooter.writeDelayMs = 300
        c.session?.readStatusNow()
        XCTAssertNil(c.setPin("4821"))
        transport.scooter.push(0x92, [0, 0, 1, 40, 0])
        clock.advance(1_000)
        XCTAssertFalse(transport.scooter.changes.contains { $0.request.kind == .pinSet }, "never sent once moving")
        let words = try XCTUnwrap(c.securityMessage)
        XCTAssertNotEqual(words, t("ble_pin_confirmed"))
        XCTAssertTrue(words == CapabilityResolver.text(.moving) || words == t("ble_result_cancelled"), words)
    }

    func testARefusedProximityChangeSaysSo() throws {
        var status = SimulatedScooter.standardReplies(serial: "N2538000US0000001")[.vehicle]!
        status[14] = 1
        let c = try pinRead()
        transport.scooter.replies[.vehicle] = status
        clock.advance(2_100); parked()
        XCTAssertEqual(c.security.proximity, 1)
        transport.scooter.refusesChanges = 2
        c.setProximity(false)
        clock.advance(200)
        XCTAssertEqual(c.securityMessage, t("ble_change_rejected"))
        XCTAssertEqual(c.security.proximity, 1, "still reads on")
        XCTAssertNil(c.proximitySent.flatMap { _ in c.recheck }, "no recheck for a refusal")
    }

    // MARK: the review's P3s

    func testAnUnreadPinIsNeverSpokenAsOff() throws {
        let c = try connect()
        XCTAssertNil(c.security.pin)
        XCTAssertEqual(SecurityText.chipPinUnread, t("ios_security_chip_pin_unread"))
        XCTAssertNotEqual(SecurityText.chipPinUnread, SecurityText.chipPinOff)
    }

    func testAHeldReleaseShowsOnHomesLine() throws {
        let c = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        model.release(scooter.id) { _ in }
        clock.advance(Session.changeTimeoutMs + 200); flushMain()
        XCTAssertTrue(model.releaseHeld(scooter.id))
        let state = DashboardState(c)
        XCTAssertTrue(state.held)
        let words = HomeStatusText.words(state)
        XCTAssertEqual(words.rungs.first, SecurityText.heldShort)
        XCTAssertEqual(words.spoken, SecurityText.heldLine)
        model.reconnectHeldRelease(scooter.id)
        XCTAssertFalse(DashboardState(c).held)
    }

    func testReconnectWorksAfterBluetoothWentOffDuringARelease() throws {
        let c = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        clock.advance(50)
        transport.events?.transportUnavailable(.off)
        flushMain()
        XCTAssertEqual(outcome, .NOT_CONFIRMED)
        XCTAssertTrue(model.releaseHeld(scooter.id))
        XCTAssertEqual(c.phase, .closed, "held: closed, not waiting for Bluetooth")
        let opens = transport.opens
        model.reconnectHeldRelease(scooter.id)
        XCTAssertGreaterThan(transport.opens, opens)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testARideCantStartWhileReleaseWaitsForItsReply() throws {
        _ = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        model.release(scooter.id) { _ in }
        clock.advance(50)
        XCTAssertEqual(model.releaseRideGate(), t("ble_wait_current_change"))
        XCTAssertEqual(model.rides.start(), .notStarted)
        XCTAssertFalse(model.rides.recording)
        clock.advance(Session.changeTimeoutMs + 200); flushMain()
        XCTAssertNil(model.releaseRideGate())
    }

    // MARK: the review's round-2 P3s (#744, folded into #761)

    func testAPinChangeAcceptedButUnreadableSaysNotConfirmed() throws {
        let c = try pinRead()
        c.securityMessage = nil
        c.securityChangeEnded(.acceptedUnreadable(feature: "pin"))
        XCTAssertEqual(c.securityMessage, t("ble_failed_not_confirmed"))
        // Another control's outcome says nothing here (ControlPanel shows those).
        c.securityMessage = nil
        c.securityChangeEnded(.acceptedUnreadable(feature: "headlight"))
        XCTAssertNil(c.securityMessage)
    }

    func testNoRideOrChargeRecordingStartsWhileReleaseWaits() throws {
        _ = try connect()
        parked()
        awaitChargeStore()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        XCTAssertFalse(model.rides.releaseWaiting())
        model.release(scooter.id) { _ in }
        clock.advance(50)
        XCTAssertTrue(model.rides.releaseWaiting(), "automatic ride starts see it (observeAutoStart's canStart)")
        XCTAssertTrue(model.rides.queuedStartSeesReleaseWaiting, "and one already queued sees it when it runs (#761 r1 F02)")
        XCTAssertTrue(model.charges.releaseWaiting())
        XCTAssertEqual(model.charges.unavailable(), t("ble_wait_current_change"))
        clock.advance(Session.changeTimeoutMs + 200); flushMain()
        XCTAssertFalse(model.rides.releaseWaiting())
        XCTAssertFalse(model.rides.queuedStartSeesReleaseWaiting)
        XCTAssertNotEqual(model.charges.unavailable(), t("ble_wait_current_change"))
    }

    func testASecurityOutcomeIsShownWhereverTheRiderIs() throws {
        // No Security page on screen: the words reach the app's message line, as Android's toast does.
        let c = try pinRead()
        transport.scooter.refusesChanges = 3
        XCTAssertNil(c.setPin("4821"))
        clock.advance(200)
        XCTAssertEqual(model.rides.message?.text, t("ble_change_rejected"))
        XCTAssertEqual(model.rides.message?.long, true)
    }

    /// #761 r1 F01: an outcome that arrives while a sheet is up waits for it to close, since the message line draws under
    /// sheets and clears after 3.5 s.
    @MainActor
    func testASecurityOutcomeWaitsForAnOpenSheet() throws {
        let held = HeldSecurityNotice.shared
        var sheet = true
        held.presenting = { sheet }
        held.poll = 0.05
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        let c = try pinRead()
        transport.scooter.refusesChanges = 3
        XCTAssertNil(c.setPin("4821"))
        clock.advance(200)
        XCTAssertEqual(held.held, t("ble_change_rejected"), "held while the sheet is up")
        XCTAssertNotEqual(model.rides.message?.text, t("ble_change_rejected"), "not drawn under it")
        sheet = false
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while model.rides.message?.text != t("ble_change_rejected") && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(model.rides.message?.text, t("ble_change_rejected"), "shown once the sheet closes")
        XCTAssertNil(held.held)
    }

    /// #761 r3: the Release sheet closes and sends in one tap, so "Releasing…" arrives while the sheet is still going.
    /// It waits for the sheet, then shows. The real Release, through the connection's Security words.
    @MainActor
    func testReleasingShowsOnceTheClosingSheetIsGone() throws {
        _ = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = nil
        let held = HeldSecurityNotice.shared
        var sheet = true
        held.presenting = { sheet }
        held.poll = 0.05
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        model.release(scooter.id) { _ in }
        clock.advance(50)
        XCTAssertEqual(held.held, SecurityText.releasing, "waits behind the closing sheet")
        XCTAssertNotEqual(model.rides.message?.text, SecurityText.releasing, "not drawn under it")
        sheet = false
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while model.rides.message?.text != SecurityText.releasing && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(model.rides.message?.text, SecurityText.releasing, "shown once the sheet has closed")
        XCTAssertNil(held.held)
    }

    /// #761 r3: an answer that comes while "Releasing…" still waits withdraws it, so it never shows after the answer.
    /// A confirmed release speaks only through its own Released message (a toast since the sheets pass, G08): nothing is
    /// left waiting.
    @MainActor
    func testAConfirmedReleaseWithdrawsAWaitingReleasing() throws {
        _ = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        try assertReleasingNeverShowsAfter(.RELEASED) { held in XCTAssertNil(held, "the answer withdrew it") }
    }

    /// #761 r3: a refused release's own words replace a waiting "Releasing…" (the newest waiting is the one shown).
    @MainActor
    func testARefusedReleasesWordsReplaceAWaitingReleasing() throws {
        _ = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        transport.scooter.releaseStatus = 3
        try assertReleasingNeverShowsAfter(.REJECTED) { held in
            XCTAssertNotNil(held)
            XCTAssertNotEqual(held, SecurityText.releasing, "the refusal, not the progress")
        }
    }

    /// #825 r1: a "Releasing…" already up comes down when the answer comes, rather than staying over it for its 3.5 s.
    @MainActor
    func testAShownReleasingComesDownWithTheAnswer() throws {
        _ = try connect()
        parked()
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        let held = HeldSecurityNotice.shared
        held.presenting = { false }
        defer { held.presenting = HeldSecurityNotice.defaultPresenting }
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        XCTAssertEqual(model.rides.message?.text, SecurityText.releasing, "no sheet: shown at once")
        clock.advance(500); flushMain()
        XCTAssertEqual(outcome, .RELEASED)
        XCTAssertNotEqual(model.rides.message?.text, SecurityText.releasing, "taken down with the answer")
    }

    /// #825 r1: progress never replaces an outcome waiting behind a sheet (one slot: the newest waiting is shown), while
    /// an outcome still replaces waiting progress.
    @MainActor
    func testProgressNeverReplacesAWaitingOutcome() {
        let held = HeldSecurityNotice.shared
        var sheet = true
        held.presenting = { sheet }
        held.poll = 0.05
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        var shown: [String] = []
        let pinWords = t("ble_pin_connect_owner")
        held.show(pinWords) { shown.append($0) }
        held.show(SecurityText.releasing) { shown.append($0) }
        XCTAssertEqual(held.held, pinWords, "the outcome keeps its place")
        held.show(SecurityText.releaseRefused) { shown.append($0) }
        XCTAssertEqual(held.held, SecurityText.releaseRefused, "a newer outcome replaces it")
        held.withdraw(SecurityText.releaseRefused)
        held.show(SecurityText.releasing) { shown.append($0) }
        held.show(pinWords) { shown.append($0) }
        XCTAssertEqual(held.held, pinWords, "an outcome replaces waiting progress")
        sheet = false
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while held.held != nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertFalse(shown.contains(SecurityText.releasing))
        XCTAssertEqual(shown.last, pinWords)
    }

    /// The slow suite (Dec 5 2026), in a forced order: an earlier test leaves a look scheduled (here an hour away) when
    /// the next test's clear() runs. The next notice must not wait behind it: it schedules its own look and shows once
    /// the sheet is gone. Before clear() reset `waiting`, it never showed until that old look came.
    @MainActor
    func testANoticeAfterClearIsNotHeldBehindAnEarlierLook() {
        let held = HeldSecurityNotice.shared
        var sheet = true
        held.presenting = { sheet }
        held.poll = 3_600
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5; held.clear() }
        held.show(SecurityText.releaseRefused) { _ in XCTFail("an earlier test's notice") }
        held.clear()
        held.poll = 0.05
        var shown: [String] = []
        held.show(SecurityText.released) { shown.append($0) }
        XCTAssertEqual(held.held, SecurityText.released, "held while the sheet is up")
        sheet = false
        XCTAssertTrue(MainQueueWait.until { !shown.isEmpty }, "shown once the sheet closes")
        XCTAssertEqual(shown, [SecurityText.released])
    }

    /// The same, the other way round: the earlier test's look comes due during the next test (0.1 s here). It must do
    /// nothing, so the new notice keeps waiting for its own look (an hour here). A marker queued after the old look's
    /// time runs after it, so nothing here waits on a fixed time.
    @MainActor
    func testAnEarlierLookDoesNothingAfterClear() {
        let held = HeldSecurityNotice.shared
        var sheet = true
        held.presenting = { sheet }
        held.poll = 0.1
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5; held.clear() }
        held.show(SecurityText.releaseRefused) { _ in XCTFail("an earlier test's notice") }
        held.clear()
        held.poll = 3_600
        var shown: [String] = []
        held.show(SecurityText.released) { shown.append($0) }
        sheet = false
        var past = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { past = true }
        XCTAssertTrue(MainQueueWait.until { past }, "past the earlier look's time")
        XCTAssertEqual(held.held, SecurityText.released, "still waiting for its own look")
        XCTAssertTrue(shown.isEmpty, "the earlier test's look released nothing")
    }

    @MainActor
    private func assertReleasingNeverShowsAfter(_ expected: OwnerRelease.Outcome, _ waiting: (String?) -> Void) throws {
        let held = HeldSecurityNotice.shared
        var sheet = true
        held.presenting = { sheet }
        held.poll = 0.05
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        XCTAssertEqual(held.held, SecurityText.releasing)
        clock.advance(500); flushMain()
        XCTAssertEqual(outcome, expected)
        waiting(held.held)
        sheet = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNotEqual(model.rides.message?.text, SecurityText.releasing, "never shown after the answer")
    }

    // MARK: #888 round 1

    /// F05: only an active Volt is in front. Inactive (Control Center, Notification Center, the app switcher) covers the
    /// message line, so what arrives waits, as in the background (#844 r1 F02).
    @MainActor
    func testOnlyAnActiveSceneIsInFront() {
        XCTAssertTrue(HeldSecurityNotice.inFront(.active))
        XCTAssertFalse(HeldSecurityNotice.inFront(.inactive), "Control Center covers the line")
        XCTAssertFalse(HeldSecurityNotice.inFront(.background))
        let held = HeldSecurityNotice.shared
        defer { held.inFront = true }
        held.inFront = HeldSecurityNotice.inFront(.inactive)
        XCTAssertTrue(HeldSecurityNotice.defaultPresenting(), "inactive: held")
        held.inFront = HeldSecurityNotice.inFront(.active)
        XCTAssertFalse(HeldSecurityNotice.defaultPresenting(), "active, no sheet: shown")
    }

    /// F01: a proximity change's "Applying …" waiting behind a sheet goes when the change ends, so it never shows after
    /// the scooter confirmed (a confirmation says nothing of its own).
    @MainActor
    func testAWaitingApplyingGoesWhenTheChangeConfirms() throws {
        var status = SimulatedScooter.standardReplies(serial: "N2538000US0000001")[.vehicle]!
        status[14] = 1 // proximity unlock on
        let c = try connect()
        transport.scooter.replies[.vehicle] = status
        clock.advance(2_100); parked()
        XCTAssertEqual(c.security.proximity, 1)
        let held = HeldSecurityNotice.shared
        var sheet = true
        held.presenting = { sheet }
        held.poll = 0.05
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        c.setProximity(false)
        let applying = try XCTUnwrap(held.held, "Applying waits behind the sheet")
        clock.advance(1_000)
        XCTAssertEqual(c.security.proximity, 0, "confirmed")
        XCTAssertNil(held.held, "withdrawn when the change ended")
        sheet = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNotEqual(model.rides.message?.text, applying, "never shown after the confirmation")
    }

    /// #761 r3: an outcome waits for a sheet presented over riding mode's cover (its editor), while riding mode alone,
    /// with its own message line, doesn't hold it.
    @MainActor
    func testASheetOverRidingModeHoldsTheWords() {
        XCTAssertFalse(HeldSecurityNotice.sheetUp(depth: 0, ridingCover: false))
        XCTAssertTrue(HeldSecurityNotice.sheetUp(depth: 1, ridingCover: false), "a sheet over the app")
        XCTAssertFalse(HeldSecurityNotice.sheetUp(depth: 1, ridingCover: true), "riding mode's cover alone")
        XCTAssertTrue(HeldSecurityNotice.sheetUp(depth: 2, ridingCover: true), "a sheet over riding mode")
        let root = UIViewController()
        XCTAssertEqual(HeldSecurityNotice.presentedDepth(nil), 0)
        XCTAssertEqual(HeldSecurityNotice.presentedDepth(root), 1)
    }

    /// #761 r2 F04: Release waits while an automatic ride start is under way (its library read), so the two never cross.
    func testReleaseWaitsForAnAutomaticStartUnderWay() throws {
        _ = try connect()
        parked()
        model.rides.autoStartsUnderWay = 1
        XCTAssertEqual(model.releaseRefusal(scooter.id), t("ble_wait_current_change"))
        model.rides.autoStartsUnderWay = 0
        XCTAssertNotEqual(model.releaseRefusal(scooter.id), t("ble_wait_current_change"))
    }
}
