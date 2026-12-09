// One tap for the PIN and proximity unlock switches (#964, Android's PinReadHold and tests/PinReadHoldTest.java): the
// pure rules, then each row of the decision table end to end on the connection double (SimulatedScooter, scripted
// clock). Nothing is ever sent on a stale or failed read, on another link, after the page is left, or twice.
import XCTest
@testable import VoltKit

final class PinReadHoldTests: XCTestCase {
    // MARK: the pure rules (PinReadHoldTest's tap, hold, release, drop, expire)

    func testTheRules() {
        var h = PinReadHold()
        XCTAssertEqual(h.tap("pin", needsRead: false, resumed: false), .now)
        XCTAssertEqual(h.tap("pin", needsRead: true, resumed: false), .hold)
        let c = h.hold("pin", value: 1, generation: 3, nowMs: 500)
        XCTAssertEqual(h.key, "pin")
        XCTAssertEqual(h.sinceMs, 500)
        XCTAssertEqual(h.tap("pin", needsRead: false, resumed: false), .cancel, "the same switch again")
        XCTAssertEqual(h.tap("proximity_key", needsRead: false, resumed: false), .wait, "the other switch")
        XCTAssertNil(h.release(generation: 4), "a read on another link never releases it")
        XCTAssertEqual(h.key, "pin")
        XCTAssertEqual(h.release(generation: 3), c)
        XCTAssertNil(h.release(generation: 3), "once only")
        XCTAssertEqual(h.tap("pin", needsRead: true, resumed: true), .stale, "released, still not fresh: never trusted")
        XCTAssertEqual(h.tap("pin", needsRead: false, resumed: true), .now)
        let d = h.hold("proximity_key", value: 1, generation: 3, nowMs: 600)
        XCTAssertNotEqual(d.token, c.token)
        XCTAssertNil(h.expire(c.token), "an earlier change's backstop drops nothing")
        XCTAssertTrue(h.waiting(d.token))
        XCTAssertEqual(h.expire(d.token), d)
        XCTAssertNil(h.key)
        XCTAssertNil(h.drop())
        XCTAssertTrue(PinReadHold.pinAlreadyInPlace(PinRules.PinState(status: 0, enabled: true, configured: true), value: 1))
        XCTAssertFalse(PinReadHold.pinAlreadyInPlace(PinRules.PinState(status: 0, enabled: true, configured: true), value: 0))
        XCTAssertTrue(PinReadHold.pinAlreadyInPlace(PinRules.PinState(status: 0, enabled: false, configured: true), value: 0))
        XCTAssertFalse(PinReadHold.pinAlreadyInPlace(PinRules.PinState(status: 7, enabled: nil, configured: false), value: 0))
        XCTAssertFalse(PinReadHold.pinAlreadyInPlace(nil, value: 1))
        XCTAssertEqual(PinReadHold.expiryMs, 8_000)
    }

    // MARK: the session

    final class Recorder: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        var notices: [String] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { outcomes.append(outcome) }
        func sessionNotice(_ session: Session, _ text: String) { notices.append(text) }
    }

    private func t(_ key: String) -> String { TextCatalog.string(key) }

    private func open(pin: [UInt8]? = [0, 0, 1, 2, 3, 4], proximityOn: Bool = false) -> (Session, SimulatedScooter, Recorder, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: "N2538000US1234567", scheduler: clock)
        scooter.pinReply = pin
        if proximityOn {
            var status = scooter.replies[.vehicle]!
            status[14] = 1
            scooter.replies[.vehicle] = status
        }
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, role: .owner, advertisedPid: "2538", link: scooter, scheduler: clock)
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        parked(scooter, clock)
        return (session, scooter, recorder, clock)
    }

    private func parked(_ scooter: SimulatedScooter, _ clock: ManualScheduler) {
        scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
    }

    private func securityChanges(_ scooter: SimulatedScooter) -> [MutationFrame] { scooter.changes.filter(\.security) }

    /// Row 1: a stale read, one tap: one read, then the change goes out by itself, once.
    func testStaleThenOneTapForEachSwitch() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertFalse(session.pinFresh)
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        XCTAssertEqual(session.heldChange, "pin")
        XCTAssertTrue(session.pinReadPending)
        XCTAssertTrue(securityChanges(scooter).isEmpty, "nothing sent before the fresh read")
        clock.advance(1_000)
        XCTAssertNil(session.heldChange)
        XCTAssertEqual(securityChanges(scooter).map(\.target), [1], "one write, after the read")
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)])
        XCTAssertEqual(scooter.pinReads, 2, "the hold's read, then the change's own confirming read")

        // PIN off, once the read is stale again.
        clock.advance(Session.pinFreshMs + 1); parked(scooter, clock)
        XCTAssertFalse(session.pinFresh)
        XCTAssertEqual(session.enablePin(false), .held("pin"))
        clock.advance(1_000)
        XCTAssertEqual(securityChanges(scooter).map(\.target), [1, 0])
        XCTAssertEqual(recorder.outcomes.last, .confirmed(feature: "pin", value: 0))

        // Proximity on, PIN on and paired.
        let (p, ps, pr, pc) = open(pin: [0, 1, 1, 2, 3, 4])
        p.bonded = true
        XCTAssertEqual(p.setProximity(1), .held("proximity_key"))
        XCTAssertEqual(p.heldChange, "proximity_key")
        pc.advance(1_000)
        XCTAssertEqual(securityChanges(ps).map(\.request.feature), ["proximity_key"])
        XCTAssertEqual(pr.outcomes, [.confirmed(feature: "proximity_key", value: 1)])
        XCTAssertTrue(pr.notices.isEmpty)
    }

    /// Row 2: a read already on its way counts as the read; no second one.
    func testAReadInFlightCountsAsTheRead() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertEqual(session.readPin(), .reading)
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        XCTAssertEqual(scooter.pinReads, 1)
        clock.advance(1_000)
        XCTAssertEqual(securityChanges(scooter).count, 1)
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)])
    }

    /// Row 3: a fresh read when tapped runs at once, as before.
    func testAFreshTapRunsNow() {
        let (session, scooter, _, clock) = open()
        session.readPin(); clock.advance(200); parked(scooter, clock)
        guard case .sent = session.enablePin(true) else { return XCTFail("a fresh read sends at once") }
        XCTAssertNil(session.heldChange)
    }

    /// Row 4: the read fails (an error status, or an answer that doesn't parse): its words, nothing sent.
    func testAFailedReadSendsNothing() {
        for reply: [UInt8] in [[7], [0, 2, 1, 2, 3, 4]] {
            let (session, scooter, recorder, clock) = open(pin: reply)
            XCTAssertEqual(session.enablePin(true), .held("pin"))
            clock.advance(1_000)
            XCTAssertNil(session.heldChange)
            XCTAssertTrue(securityChanges(scooter).isEmpty, "\(reply)")
            XCTAssertEqual(recorder.notices, [t("ble_pin_state_unavailable")], "one notice: \(reply)")
            clock.advance(PinReadHold.expiryMs * 2)
            XCTAssertEqual(recorder.notices.count, 1, "the backstop has nothing left to drop")
        }
    }

    /// Rows 5 and 6: no answer within 4.5 s: "did not arrive", nothing sent; a late answer sends nothing either.
    func testATimedOutReadSendsNothingEvenWhenTheAnswerComesLate() {
        let (session, scooter, recorder, clock) = open(pin: nil)
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        clock.advance(Session.pinReadTimeoutMs + 100)
        XCTAssertNil(session.heldChange)
        XCTAssertEqual(recorder.notices, [t("ble_pin_status_missing")])
        clock.advance(PinReadHold.expiryMs)
        XCTAssertEqual(recorder.notices.count, 1, "the backstop finds nothing waiting")
        // The scooter's answer after all, as a fresh read of its own: it releases nothing.
        scooter.pinReply = [0, 0, 1, 2, 3, 4]
        session.readPin(); clock.advance(500)
        XCTAssertTrue(session.pinFresh)
        XCTAssertTrue(securityChanges(scooter).isEmpty)
    }

    /// Row 7: the fresh read shows the change already in place: "already set", nothing sent.
    func testAlreadyInPlaceSendsNothing() {
        let (session, scooter, recorder, clock) = open(pin: [0, 1, 1, 2, 3, 4])
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        clock.advance(1_000)
        XCTAssertTrue(securityChanges(scooter).isEmpty)
        XCTAssertEqual(recorder.notices, [TextCatalog.string("ble_already_set", ScooterCommands.find("pin").label)])
    }

    /// Row 8: the gate refuses on the fresh state (another change began meanwhile): its words, nothing sent.
    func testTheGateDecidesAgainOnTheFreshState() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        scooter.acknowledgesChanges = false
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(1_000)
        XCTAssertNil(session.heldChange)
        XCTAssertTrue(securityChanges(scooter).isEmpty)
        XCTAssertEqual(recorder.notices, [t("ble_wait_current_change")])
        // Proximity on without the pairing: the pairing refusal, after the read.
        let (p, ps, pr, pc) = open(pin: [0, 1, 1, 2, 3, 4])
        XCTAssertEqual(p.setProximity(1), .held("proximity_key"))
        pc.advance(1_000)
        XCTAssertTrue(securityChanges(ps).isEmpty)
        XCTAssertEqual(pr.notices, [t("ble_needs_bond")])
    }

    /// Row 9: the link closes mid-wait (a disconnect, a drop, a switched scooter closing this session): dropped
    /// quietly; the closed session's late frames send nothing.
    func testADisconnectMidWaitDropsItQuietly() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        session.close()
        XCTAssertNil(session.heldChange)
        clock.advance(PinReadHold.expiryMs * 2)
        XCTAssertTrue(securityChanges(scooter).isEmpty)
        XCTAssertTrue(recorder.notices.isEmpty, "quiet")
        // A link lost the same way.
        let (lost, ls, lr, lc) = open()
        XCTAssertEqual(lost.setProximity(1), .held("proximity_key"))
        lost.linkLost()
        lc.advance(PinReadHold.expiryMs * 2)
        XCTAssertNil(lost.heldChange)
        XCTAssertTrue(securityChanges(ls).isEmpty)
        XCTAssertTrue(lr.notices.isEmpty)
    }

    /// Row 10: the same switch again drops it: "Cancelled before sending", no new read, nothing sent.
    func testASecondTapCancels() {
        let (session, scooter, _, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        XCTAssertEqual(session.enablePin(true), .notice(t("ble_result_cancelled")))
        XCTAssertNil(session.heldChange)
        XCTAssertEqual(scooter.pinReads, 1)
        clock.advance(1_000)
        XCTAssertTrue(securityChanges(scooter).isEmpty)
    }

    /// Row 11: the other switch while one waits is refused as busy; the waiting change still runs once.
    func testTheOtherSwitchWaits() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        XCTAssertEqual(session.setProximity(1), .notice(t("ble_wait_current_change")))
        XCTAssertEqual(session.heldChange, "pin")
        clock.advance(1_000)
        XCTAssertEqual(securityChanges(scooter).map(\.request.feature), ["pin"])
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)])
    }

    /// Row 12: the Security page left, or Volt off the screen: dropped quietly; the read that follows sends nothing.
    func testLeavingThePageDropsIt() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        session.securityLeft()
        XCTAssertNil(session.heldChange)
        clock.advance(1_000)
        XCTAssertTrue(session.pinFresh, "the read still answers")
        XCTAssertTrue(securityChanges(scooter).isEmpty)
        XCTAssertTrue(recorder.notices.isEmpty)
    }

    /// Rows 14 and 15: proximity off never waits; PIN off with proximity on says so before any read.
    func testProximityOffNeverWaitsAndPinOffSaysProximityFirst() {
        let (session, scooter, _, clock) = open(proximityOn: true)
        clock.advance(2_100); parked(scooter, clock)
        XCTAssertEqual(session.proximityValue, 1)
        XCTAssertEqual(session.enablePin(false), .notice(t("ble_pin_proximity_first")))
        XCTAssertEqual(scooter.pinReads, 0, "before any read")
        guard case .sent = session.setProximity(0) else { return XCTFail("proximity off goes out at once") }
        XCTAssertNil(session.heldChange)
        XCTAssertEqual(scooter.pinReads, 0)
    }

    /// The read the hold asks for and every frame sent: reads, the owner check, PIN reads, admitted changes only.
    func testOnlyReadsGoOutWhileItWaits() {
        let (session, scooter, _, clock) = open(pin: nil)
        let before = scooter.written.count
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        clock.advance(Session.pinReadTimeoutMs + PinReadHold.expiryMs)
        for frame in scooter.written.dropFirst(before) {
            switch frame.kind {
            case .read, .pinRead, .ownerCheck, .challengeReply: continue
            case .change(let c): XCTFail("written while waiting: \(c.request.feature)")
            }
        }
    }
}
