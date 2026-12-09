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
        let c = h.hold("pin", value: 1, generation: 3, nowMs: 500, readSeq: 1)
        XCTAssertEqual(h.key, "pin")
        XCTAssertEqual(h.sinceMs, 500)
        XCTAssertEqual(h.tap("pin", needsRead: false, resumed: false), .cancel, "the same switch again")
        XCTAssertEqual(h.tap("proximity_key", needsRead: false, resumed: false), .wait, "the other switch")
        XCTAssertNil(h.release(generation: 4, answered: 1), "a read on another link never releases it")
        XCTAssertEqual(h.key, "pin")
        XCTAssertEqual(h.release(generation: 3, answered: 1), c)
        XCTAssertNil(h.release(generation: 3, answered: 1), "once only")
        XCTAssertEqual(h.tap("pin", needsRead: true, resumed: true), .stale, "released, still not fresh: never trusted")
        XCTAssertEqual(h.tap("pin", needsRead: false, resumed: true), .now)
        let d = h.hold("proximity_key", value: 1, generation: 3, nowMs: 600, readSeq: 2)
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
        /// The notices and held-change ends in the order the delegate heard them; an end records the session's
        /// heldChange at that moment ("ended:nil" once it is gone).
        var heard: [String] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { outcomes.append(outcome) }
        func sessionNotice(_ session: Session, _ text: String) { notices.append(text); heard.append(text) }
        func sessionHeldChangeEnded(_ session: Session) { heard.append("ended:" + (session.heldChange ?? "nil")) }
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

    /// #1013 F01: every end of a held change with nothing sent tells the delegate once the change is gone, after its
    /// words (Android's order), so the Security page republishes without it in the same turn; a close or a lost link is
    /// quiet (its terminal state is told), and a change a fresh read released ends no hold.
    func testEveryEndOfAHoldTellsTheDelegateAfterItsWords() {
        let ended = "ended:nil"
        // The read times out.
        var (session, _, recorder, clock) = open(pin: nil)
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        clock.advance(Session.pinReadTimeoutMs + 100)
        XCTAssertEqual(recorder.heard, [t("ble_pin_status_missing"), ended])
        clock.advance(PinReadHold.expiryMs * 2)
        XCTAssertEqual(recorder.heard.count, 2, "the backstop has nothing left to end")
        // The read fails: an error status, or an answer that doesn't parse.
        for reply: [UInt8] in [[7], [0, 2, 1, 2, 3, 4]] {
            (session, _, recorder, clock) = open(pin: reply)
            XCTAssertEqual(session.enablePin(true), .held("pin"))
            clock.advance(1_000)
            XCTAssertEqual(recorder.heard, [t("ble_pin_state_unavailable"), ended], "\(reply)")
        }
        // A second tap: told as it ends; its words are the tap's answer.
        (session, _, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        XCTAssertEqual(session.enablePin(true), .notice(t("ble_result_cancelled")))
        XCTAssertEqual(recorder.heard, [ended])
        // The page left.
        (session, _, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        session.securityLeft()
        XCTAssertEqual(recorder.heard, [ended])
        clock.advance(1_000)
        XCTAssertEqual(recorder.heard, [ended])
        // A close and a lost link: quiet.
        (session, _, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        session.close()
        let (lost, _, lr, lc) = open()
        XCTAssertEqual(lost.enablePin(true), .held("pin"))
        lost.linkLost()
        clock.advance(PinReadHold.expiryMs * 2); lc.advance(PinReadHold.expiryMs * 2)
        XCTAssertEqual(recorder.heard, [])
        XCTAssertEqual(lr.heard, [])
        // Released by its fresh read and sent: no end told.
        (session, _, recorder, clock) = open()
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)])
        XCTAssertFalse(recorder.heard.contains(ended), "\(recorder.heard)")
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
    // MARK: which read an answer belongs to (#991: PinReadHoldTest's lateAnswer…, lostReadCostsOneRetry,
    // writeReadbackAfterALostRead, heldWaitsForItsOwnRead)

    typealias Reads = PinReadHold.Reads

    func testALateAnswerNeverSettlesARetry() {
        var h = PinReadHold(), reads = Reads()
        reads.sent(1, link: 1)
        let first = h.hold("pin", value: 1, generation: 2, nowMs: 0, readSeq: 1)
        reads.timedOut(1, nowMs: 4_500)
        XCTAssertEqual(h.drop(), first, "the first read's timeout drops its change")
        // The retry: no read on its way, so it waits for the next one sent (2).
        let retry = h.hold("pin", value: 1, generation: 2, nowMs: 5_000, readSeq: 2)
        reads.sent(2, link: 1)
        let late = reads.reply(nowMs: 5_200, link: 1)
        XCTAssertEqual(late, Reads.late, "the first answer belongs to the read that timed out")
        XCTAssertNil(h.release(generation: 2, answered: late))
        XCTAssertFalse(h.answeredBy(generation: 2, answered: late))
        XCTAssertEqual(h.key, "pin", "a late answer neither releases nor ends the retry")
        let own = reads.reply(nowMs: 5_300, link: 1)
        XCTAssertEqual(own, 2)
        XCTAssertTrue(h.answeredBy(generation: 2, answered: own))
        XCTAssertEqual(h.release(generation: 2, answered: own), retry, "the retry's own answer releases it, once")
        for key in ["pin", "proximity_key"] {
            var k = PinReadHold(), r = Reads()
            r.sent(5, link: 1); r.timedOut(5, nowMs: 100); _ = k.hold(key, value: 0, generation: 1, nowMs: 200, readSeq: 6); r.sent(6, link: 1)
            XCTAssertNil(k.release(generation: 1, answered: r.reply(nowMs: 300, link: 1)), key)
            XCTAssertNotNil(k.key, key + ": a late answer leaves the retry waiting")
            XCTAssertNotNil(k.release(generation: 1, answered: r.reply(nowMs: 400, link: 1)), key + ": its own answer releases it")
        }
        // An answer to an older read that hadn't timed out (the read on its way when tapped) is the change's own.
        var i = PinReadHold(), ir = Reads()
        ir.sent(3, link: 1); _ = i.hold("pin", value: 1, generation: 1, nowMs: 0, readSeq: 3)
        XCTAssertNotNil(i.release(generation: 1, answered: ir.reply(nowMs: 50, link: 1)), "the read on its way when tapped releases it")
    }

    func testTheLateAnswerWindow() {
        var reads = Reads()
        reads.sent(1, link: 1); reads.timedOut(1, nowMs: 4_500)
        reads.sent(2, link: 1)
        XCTAssertEqual(reads.reply(nowMs: 4_500 + Reads.lateMs + 1, link: 1), 2, "past the late window, the answer is the newer read's")
        XCTAssertEqual(reads.reply(nowMs: 20_000, link: 1), Reads.unasked, "no read open: an answer nobody asked for")
        var h = PinReadHold(); _ = h.hold("pin", value: 1, generation: 1, nowMs: 0, readSeq: 1)
        XCTAssertNil(h.release(generation: 1, answered: Reads.unasked), "an answer nobody asked for never releases a change")
        XCTAssertFalse(h.answeredBy(generation: 1, answered: Reads.unasked))
        var alone = Reads()
        alone.sent(4, link: 1); alone.timedOut(4, nowMs: 0)
        XCTAssertEqual(alone.reply(nowMs: 1_000, link: 1), Reads.late, "a late answer alone is ignored")
        XCTAssertEqual(alone.reply(nowMs: 1_100, link: 1), Reads.unasked, "once")
        var twice = Reads()
        twice.sent(7, link: 1); XCTAssertEqual(twice.reply(nowMs: 10, link: 1), 7, "an answer in time is its read's")
        twice.timedOut(7, nowMs: 4_500)
        twice.sent(8, link: 1)
        XCTAssertEqual(twice.reply(nowMs: 4_600, link: 1), 8, "a read answered in time leaves no late window when its timer fires")
        var gone = Reads()
        gone.sent(9, link: 1); gone.timedOut(9, nowMs: 0); gone.sent(10, link: 2)
        XCTAssertEqual(gone.reply(nowMs: 100, link: 2), 10, "an answer on a new link is never an old link's late answer")
        gone.sent(11, link: 2)
        XCTAssertEqual(gone.reply(nowMs: 200, link: 3), Reads.unasked, "another link answers none of the old links' reads")
        var many = Reads()
        for i in 1...(Reads.maxOpen + 3) { many.sent(Int64(i), link: 1) }
        XCTAssertEqual(many.reply(nowMs: 0, link: 1), 4, "the oldest open reads go first past maxOpen")
    }

    func testALostReadCostsOneRetry() {
        var h = PinReadHold(), reads = Reads()
        reads.sent(1, link: 1); reads.timedOut(1, nowMs: 4_500)
        _ = h.hold("pin", value: 1, generation: 1, nowMs: 5_000, readSeq: 2); reads.sent(2, link: 1)
        let taken = reads.reply(nowMs: 5_100, link: 1)
        XCTAssertEqual(taken, Reads.late)
        XCTAssertNil(h.release(generation: 1, answered: taken), "the retry's answer, taken for the lost read, sends nothing")
        reads.timedOut(2, nowMs: 9_600)
        XCTAssertNotNil(h.drop(), "the retry's read times out: it ends unsent")
        let next = h.hold("pin", value: 1, generation: 1, nowMs: 10_000, readSeq: 3); reads.sent(3, link: 1)
        let own = reads.reply(nowMs: 10_100, link: 1)
        XCTAssertEqual(own, 3)
        XCTAssertEqual(h.release(generation: 1, answered: own), next, "one lost read costs one retry")
    }

    func testAWritesReadbackAfterALostReadIsNotIgnored() {
        var reads = Reads()
        reads.sent(1, link: 1); reads.timedOut(1, nowMs: 4_500)
        reads.sent(2, link: 1)
        let answered = reads.reply(nowMs: 6_600, link: 1)
        XCTAssertEqual(answered, Reads.late, "the readback's answer is taken for the lost read's late answer")
        XCTAssertFalse(Reads.ignored(answered, ownReadback: true), "the write's own readback confirms the write")
        XCTAssertTrue(Reads.ignored(answered, ownReadback: false), "any other late answer is still ignored")
        XCTAssertFalse(Reads.ignored(2, ownReadback: false))
        XCTAssertFalse(Reads.ignored(Reads.unasked, ownReadback: false))
        var h = PinReadHold(); _ = h.hold("pin", value: 1, generation: 1, nowMs: 6_000, readSeq: 3)
        XCTAssertNil(h.release(generation: 1, answered: answered), "a late answer, even a write's readback, never releases a waiting change")
        XCTAssertFalse(h.answeredBy(generation: 1, answered: answered))
        XCTAssertNotNil(h.key)
    }

    func testAHeldChangeWaitsForItsOwnRead() {
        var h = PinReadHold()
        let c = h.hold("pin", value: 1, generation: 1, nowMs: 0, readSeq: 5)
        XCTAssertEqual(c.readSeq, 5)
        XCTAssertFalse(h.answeredBy(generation: 1, answered: 4))
        XCTAssertNil(h.release(generation: 1, answered: 4), "an answer to an earlier read never releases it")
        XCTAssertFalse(h.answeredBy(generation: 2, answered: 5))
        XCTAssertTrue(h.answeredBy(generation: 1, answered: 5))
        XCTAssertTrue(h.answeredBy(generation: 1, answered: 6))
        XCTAssertEqual(h.release(generation: 1, answered: 6), c, "a later read releases it too")
    }

    // MARK: the same on the session (#990 F06: a late reply to a timed-out read; #991 r2: a write's own readback)

    /// The first read is lost; its answer comes late, after the retry's tap. Nothing goes out on it; the retry's own
    /// answer releases the change, which goes out once.
    func testOnTheSessionALateAnswerReleasesNothing() {
        let (session, scooter, recorder, clock) = open(pin: nil)
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        clock.advance(Session.pinReadTimeoutMs + 100)
        XCTAssertNil(session.heldChange)
        XCTAssertEqual(recorder.notices, [t("ble_pin_status_missing")])
        parked(scooter, clock)
        XCTAssertEqual(session.enablePin(true), .held("pin"), "the retry")
        XCTAssertEqual(scooter.pinReads, 2)
        // The first read's answer, late: the PIN set and off. Ignored: the retry still waits, nothing is sent.
        scooter.push(0x7a, [0, 0, 1, 2, 3, 4])
        clock.advance(200)
        XCTAssertEqual(session.heldChange, "pin", "a late answer neither releases nor ends the retry")
        XCTAssertTrue(session.pinReadPending, "the retry's read is still on its way")
        XCTAssertFalse(session.pinFresh, "a late answer isn't taken as the state")
        XCTAssertTrue(securityChanges(scooter).isEmpty)
        // The retry's own answer: released, every check run again, sent once and confirmed.
        scooter.pinReply = [0, 0, 1, 2, 3, 4]
        scooter.push(0x7a, [0, 0, 1, 2, 3, 4])
        clock.advance(1_000)
        XCTAssertNil(session.heldChange)
        XCTAssertEqual(securityChanges(scooter).map(\.target), [1], "one write, after its own read")
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)])
    }

    /// A read times out with the state still fresh from the read before; the PIN switch then sends at once, and the
    /// write's own readback lands in the lost read's late window. It still confirms the write (#991 r2).
    func testOnTheSessionAWritesLateReadbackStillConfirms() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertEqual(session.readPin(), .reading)
        clock.advance(200)
        XCTAssertTrue(session.pinFresh)
        scooter.pinReply = nil
        XCTAssertEqual(session.readPin(), .reading)
        clock.advance(Session.pinReadTimeoutMs + 100)
        XCTAssertFalse(session.pinReadPending, "the second read timed out")
        XCTAssertTrue(session.pinFresh, "the first read is still fresh")
        parked(scooter, clock)
        scooter.pinReply = [0, 0, 1, 2, 3, 4]
        guard case .sent = session.enablePin(true) else { return XCTFail("a fresh read sends at once") }
        clock.advance(1_000)
        XCTAssertEqual(securityChanges(scooter).map(\.target), [1])
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)], "its own readback confirms it, late window or not")
        XCTAssertTrue(recorder.notices.contains(t("ble_pin_confirmed")))
    }
}

// Android #991's rest (iPhone port J): "already off", and Security's own PIN read when it opens.
extension PinReadHoldTests {
    /// Turning the PIN off when the fresh read shows it already off says "already off"; on when already on keeps
    /// "already set". Nothing is written either way.
    func testAlreadyOffSaysOff() {
        let (session, scooter, recorder, clock) = open(pin: [0, 0, 1, 2, 3, 4])
        XCTAssertEqual(session.enablePin(false), .held("pin"))
        clock.advance(1_000)
        XCTAssertTrue(securityChanges(scooter).isEmpty)
        XCTAssertEqual(recorder.notices, [t("ble_pin_already_off")])
        XCTAssertEqual(t("ble_pin_already_off"), "Handlebar PIN is already off.")
        // Fresh, so the tap answers at once.
        XCTAssertEqual(session.enablePin(false), .notice(t("ble_pin_already_off")))
    }

    /// PinReadHold.readOnOpen, one condition at a time (PinReadHoldTest.readOnOpen).
    func testReadOnOpenRule() {
        func read(simulating: Bool = false, ready: Bool = true, owner: Bool = true, offered: Bool = true, riding: Bool = false,
                  fresh: Bool = false, reading: Bool = false, busy: Bool = false, readThisVisit: Bool = false) -> Bool {
            PinReadHold.readOnOpen(simulating: simulating, ready: ready, owner: owner, offered: offered, riding: riding, fresh: fresh,
                                   reading: reading, busy: busy, readThisVisit: readThisVisit)
        }
        XCTAssertTrue(read())
        XCTAssertFalse(read(simulating: true))
        XCTAssertFalse(read(ready: false))
        XCTAssertFalse(read(owner: false))
        XCTAssertFalse(read(offered: false))
        XCTAssertFalse(read(riding: true))
        XCTAssertFalse(read(fresh: true))
        XCTAssertFalse(read(reading: true))
        XCTAssertFalse(read(busy: true))
        XCTAssertFalse(read(readThisVisit: true))
    }

    /// Security on screen: one read, read-only, once per visit and link; fresh, riding, simulating, a read on its way or
    /// a change waiting read nothing; leaving the page or a new visit reads again. It never releases or writes.
    func testSecurityReadsThePinStateOncePerVisit() {
        let (session, scooter, _, clock) = open(pin: [0, 1, 1, 2, 3, 4])
        XCTAssertFalse(session.securityShown(simulating: true), "the simulation sends nothing")
        XCTAssertEqual(scooter.pinReads, 0)
        XCTAssertTrue(session.securityShown(simulating: false))
        XCTAssertFalse(session.securityShown(simulating: false), "a read on its way")
        clock.advance(500)
        XCTAssertEqual(scooter.pinReads, 1)
        XCTAssertTrue(session.pinFresh)
        XCTAssertFalse(session.securityShown(simulating: false), "fresh")
        clock.advance(Session.pinFreshMs + 1); parked(scooter, clock)
        XCTAssertFalse(session.securityShown(simulating: false), "already read on this link during this visit")
        session.securityHidden()
        XCTAssertTrue(session.securityShown(simulating: false), "a new visit reads again")
        clock.advance(500)
        XCTAssertEqual(scooter.pinReads, 2)
        clock.advance(Session.pinFreshMs + 1); parked(scooter, clock)
        session.securityLeft()
        // A change waiting for its read: nothing more is asked.
        XCTAssertEqual(session.enablePin(false), .held("pin"))
        let before = scooter.pinReads
        XCTAssertFalse(session.securityShown(simulating: false), "a change waits")
        clock.advance(1_000)
        XCTAssertEqual(scooter.pinReads, before + 2, "only the hold's read and the change's own confirming read")
        XCTAssertTrue(securityChanges(scooter).allSatisfy { $0.target == 0 }, "the read never wrote anything of its own")
    }
}
