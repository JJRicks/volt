// #691 review fixes (F01-F06), each with the case that showed it.
import XCTest
@testable import VoltKit

final class WritePathReviewTests: XCTestCase {
    final class Recorder: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        var states: [SessionState] = []
        /// Called from sessionChangeFinished, as Keep on charging's restore might.
        var onFinished: ((Session) -> Void)?
        var requestsFromCallback: [ChangeRequest] = []
        func sessionStateChanged(_ session: Session) { states.append(session.state) }
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) {
            outcomes.append(outcome)
            onFinished?(session)
        }
    }

    private func open(serial: String = "N2538000US1234567", advertisedPid: String? = "2538", ms: Int64 = 3_000,
                      configure: (SimulatedScooter) -> Void = { _ in }) -> (Session, SimulatedScooter, Recorder, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: serial, scheduler: clock)
        configure(scooter)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: advertisedPid, link: scooter, scheduler: clock)
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(ms)
        return (session, scooter, recorder, clock)
    }

    private func parked(_ scooter: SimulatedScooter, _ clock: ManualScheduler) {
        scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
    }

    // MARK: F02, the evidence clock counts sleep

    func testSleepAgesStatusAndMotionEvidence() {
        let (session, scooter, recorder, clock) = open()
        _ = session.lock(false); clock.advance(1_000) // unlocked, so Lock is a real change
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "lock", value: 0)])
        parked(scooter, clock)
        XCTAssertTrue(session.stationary)
        XCTAssertTrue(session.decision("lock").available)
        // The phone sleeps 30 s: the continuous clock jumps, the awake clock doesn't, nothing runs.
        clock.sleep(30_000)
        XCTAssertFalse(session.stationary)
        XCTAssertFalse(session.status.fresh(clock.nowMs, CapabilityResolver.statusMaxAgeMs))
        guard case .refused(let reason, _) = session.lock(true) else { return XCTFail("Lock admitted on evidence from before a sleep") }
        XCTAssertTrue([.statusStale, .moving, .noMotionReport].contains(reason), "\(reason)")
        XCTAssertEqual(scooter.changes.count, 1)
        // The session didn't count the sleep as the scooter going quiet.
        clock.advance(2_100)
        XCTAssertEqual(session.state, .ready)
        // Fresh status (the poll above) but no fresh motion: still refused.
        guard case .refused = session.lock(true) else { return XCTFail("Lock admitted without a motion report since waking") }
        parked(scooter, clock)
        guard case .sent = session.lock(true) else { return XCTFail("Lock refused on fresh evidence") }
    }

    func testTheRealClocks() throws {
        // The evidence clock is mach_continuous_time (counts sleep), the awake clock mach_absolute_time, in one
        // timebase: the continuous one is never behind the awake one, and both track their Mach sources.
        #if !canImport(Darwin)
        throw XCTSkip("Mach clocks only: Linux CI has a test-only stand-in clock; the app job runs this on macOS.")
        #else
        let awake = SessionClock.awakeMs()
        let continuous = SessionClock.continuousMs()
        XCTAssertGreaterThanOrEqual(continuous, awake)
        let direct = SessionClock.ticksToMs(mach_continuous_time())
        XCTAssertGreaterThanOrEqual(direct, continuous)
        XCTAssertLessThanOrEqual(direct - continuous, 5_000)
        #endif
    }

    // MARK: F06, a written change that ends with its session is not confirmed

    func testAWrittenChangeEndingWithTheLinkIsNotConfirmed() {
        let (session, scooter, recorder, clock) = open(configure: { $0.acknowledgesChanges = false })
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(50)
        XCTAssertEqual(scooter.changes.count, 1)
        session.linkLost()
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "lock", lastRead: nil, logged: .INTERRUPTED)])
    }

    func testAWrittenChangeEndingWithCloseIsNotConfirmed() {
        let (session, scooter, recorder, clock) = open(configure: { $0.acknowledgesChanges = false })
        _ = session.lock(false)
        clock.advance(50)
        XCTAssertEqual(scooter.changes.count, 1)
        session.close()
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "lock", lastRead: nil, logged: .INTERRUPTED)])
    }

    /// The command log keeps Android's rules (CommandLog.expired and closed): an acknowledged change with no readback is
    /// unconfirmed, never a timeout; one never acknowledged times out, or is interrupted when the session ends first.
    func testTheCommandLogTellsAnAcknowledgedChangeFromAnUnansweredOne() throws {
        func logged(_ outcome: ChangeOutcome) -> CommandLog.Outcome? { CommandLog.command(for: outcome, wallMs: 1)?.outcome }
        // Acknowledged, then nothing more from the scooter: no readback in the window.
        var (session, scooter, recorder, clock) = open()
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(100)
        scooter.silent = true
        clock.advance(Session.changeTimeoutMs)
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "lock", lastRead: nil, logged: .UNCONFIRMED)])
        XCTAssertEqual(logged(try XCTUnwrap(recorder.outcomes.first)), .UNCONFIRMED)
        // Acknowledged, then the link ends before the readback.
        (session, scooter, recorder, clock) = open()
        _ = session.lock(false)
        clock.advance(100)
        session.linkLost()
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "lock", lastRead: nil, logged: .UNCONFIRMED)])
        // Never acknowledged: a timeout in the window, an interruption when the link ends first.
        (session, scooter, recorder, clock) = open(configure: { $0.acknowledgesChanges = false })
        _ = session.lock(false)
        clock.advance(Session.changeTimeoutMs + 100)
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "lock", lastRead: nil, logged: .TIMEOUT)])
        XCTAssertEqual(logged(try XCTUnwrap(recorder.outcomes.first)), .TIMEOUT)
        (session, scooter, recorder, clock) = open(configure: { $0.acknowledgesChanges = false })
        _ = session.lock(false)
        clock.advance(50)
        session.linkLost()
        XCTAssertEqual(logged(try XCTUnwrap(recorder.outcomes.first)), .INTERRUPTED)
        // Read back as another value: that value goes in the log.
        (session, scooter, recorder, clock) = open(configure: { $0.appliesChanges = false })
        _ = session.lock(false)
        clock.advance(Session.changeTimeoutMs + 500)
        let command = try XCTUnwrap(CommandLog.command(for: try XCTUnwrap(recorder.outcomes.first), wallMs: 1))
        XCTAssertEqual(command.outcome, .READBACK_OTHER)
        XCTAssertNotNil(command.read)
    }

    func testAChangeThatNeverWentOutIsCancelled() {
        let (session, scooter, recorder, clock) = open()
        // A read in flight for a while: the change queues behind it.
        scooter.writeDelayMs = 1_000
        let before = scooter.written.count
        while scooter.written.count == before { clock.advance(10) }
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertTrue(scooter.changes.isEmpty)
        session.close()
        XCTAssertEqual(recorder.outcomes, [.cancelled(feature: "lock", reason: nil)])
        clock.advance(2_000)
        XCTAssertTrue(scooter.changes.isEmpty)
    }

    // MARK: F05, nothing started from a teardown callback reaches the scooter

    func testAChangeStartedFromATimeoutCallbackIsRefused() {
        let (session, scooter, recorder, clock) = open(configure: { $0.appliesChanges = false })
        recorder.onFinished = { s in recorder.requestsFromCallback.append(s.lock(false)) }
        _ = session.lock(false)
        clock.advance(Session.changeTimeoutMs + 500)
        XCTAssertEqual(session.state, .failed(.changeNotConfirmed))
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "lock", lastRead: 1, logged: .READBACK_OTHER)])
        XCTAssertEqual(recorder.requestsFromCallback.count, 1)
        guard case .refused = recorder.requestsFromCallback[0] else { return XCTFail("a change was admitted during teardown") }
        XCTAssertEqual(scooter.changes.count, 1)
    }

    func testAChangeStartedFromALinkLossOrCloseCallbackIsRefused() {
        for ending in ["lost", "close"] {
            let (session, scooter, recorder, clock) = open(configure: { $0.acknowledgesChanges = false })
            recorder.onFinished = { s in recorder.requestsFromCallback.append(s.lock(false)) }
            _ = session.lock(false)
            clock.advance(50)
            if ending == "lost" { session.linkLost() } else { session.close() }
            clock.advance(1_000)
            XCTAssertTrue(session.state.isTerminal)
            guard recorder.requestsFromCallback.count == 1, case .refused = recorder.requestsFromCallback[0] else {
                return XCTFail("\(ending): a change was admitted during teardown")
            }
            XCTAssertEqual(scooter.changes.count, 1, ending)
        }
    }

    func testAChangeStartedFromAConfirmationCallbackStillWorks() {
        let (session, scooter, recorder, clock) = open()
        recorder.onFinished = { s in if recorder.outcomes.count == 1 { recorder.requestsFromCallback.append(s.change("cruise_control", to: 1)) } }
        _ = session.lock(false)
        clock.advance(1_000)
        parked(scooter, clock)
        XCTAssertEqual(recorder.outcomes.first, .confirmed(feature: "lock", value: 0))
        // The cruise request came before the parked report, so it was refused for want of one; nothing else broke.
        XCTAssertEqual(session.state, .ready)
        guard case .sent = session.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
    }

    // MARK: F01, an early short status is judged again once the serial names a UT5 MAX

    private func shortStatus(_ scooter: SimulatedScooter) {
        var status = scooter.replies[.vehicle]!
        status = Array(status.prefix(11)) // a 10-byte settings read: fine for an N65i, too short for a UT5 MAX
        scooter.replies[.vehicle] = status
    }

    func testShortStatusBeforeTheSerialDoesNotOpenAUt5Max() {
        let (session, scooter, _, clock) = open(advertisedPid: nil, ms: 0, configure: { s in
            self.shortStatus(s)
            s.readDelayMs[.serial] = 300 // the status arrives first
        })
        clock.advance(3_000)
        XCTAssertNotEqual(session.state, .ready)
        XCTAssertEqual(session.serial, "N2538000US1234567")
        guard case .refused = session.lock(false) else { return XCTFail("a change admitted on a short status") }
        XCTAssertTrue(scooter.changes.isEmpty)
        // A full status opens it.
        scooter.replies[.vehicle] = SimulatedScooter.standardReplies(serial: "N2538000US1234567")[.vehicle]
        clock.advance(2_500)
        XCTAssertEqual(session.state, .ready)
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused on a full status") }
    }

    func testShortStatusAfterTheSerialDoesNotOpenAUt5Max() {
        let (session, scooter, _, clock) = open(advertisedPid: nil, ms: 0, configure: { s in
            self.shortStatus(s)
            s.readDelayMs[.vehicle] = 300 // the serial arrives first
        })
        clock.advance(3_000)
        XCTAssertNotEqual(session.state, .ready)
        guard case .refused = session.lock(false) else { return XCTFail("a change admitted on a short status") }
        XCTAssertTrue(scooter.changes.isEmpty)
    }

    func testAShortStatusStillOpensAModelThatSendsOne() {
        // An N65i (22131) sends ten bytes: fine off the UT5 MAX layer.
        let (session, _, _, _) = open(serial: "N2213000US1234567", advertisedPid: "22131", configure: { self.shortStatus($0) })
        XCTAssertEqual(session.state, .ready)
    }

    #if DEBUG // HardwareSweep is DEBUG-only
    /// #732 F07: the charging start time's reading is listed as unread only on a model with scheduled charging (its
    /// model rule), not because the catalog has a charge_start entry for every model.
    func testTheChargingStartReadingIsOnlyAskedOfAModelWithScheduledCharging() {
        let (n65, _, _, _) = open(serial: "N2213000US1234567", advertisedPid: "22131", configure: { self.shortStatus($0) })
        XCTAssertEqual(n65.state, .ready)
        XCTAssertTrue(n65.decisions().contains { $0.feature == "charge_start" }, "the catalog's entry is there")
        XCTAssertFalse(n65.decisions().contains { $0.feature == "charge_start" && $0.support == .knownEncoding })
        XCTAssertFalse(HardwareSweep.unread(n65).contains(HardwareSweep.chargeStartReading))
    }
    #endif

    // MARK: F03, a model that has pushed is judged for being switched off

    func testAnNt5MaxThatPushedIsJudgedSwitchedOff() {
        let (session, scooter, _, clock) = open(serial: "N2543000US1234567", advertisedPid: "25431", configure: { s in
            s.replies[.battery] = nil; s.replies[.batteryExtra] = nil // not charging
        })
        XCTAssertEqual(session.state, .ready)
        XCTAssertFalse(session.pushesSeen)
        for _ in 0..<3 { scooter.push(0x91, [0, 0, 0, 0]); clock.advance(1_000) }
        XCTAssertTrue(session.pushesSeen)
        XCTAssertFalse(session.runtime.scooterOff)
        // Switched off: the pushes stop, the status reads go on.
        clock.advance(12_000)
        XCTAssertEqual(session.state, .ready)
        XCTAssertTrue(session.runtime.scooterOff)
        // The charging settings stay usable (no motion report needed while off); everything else says so.
        let cruise = session.decision("cruise_control")
        XCTAssertEqual(cruise.reason, .noMotionReport)
        XCTAssertTrue(cruise.switchedOff)
        XCTAssertEqual(cruise.reasonText, ControlsText.reasonScooterOff)
        XCTAssertTrue(session.decision("charge_limit").available, "\(session.decision("charge_limit"))")
        guard case .sent = session.change("charge_limit", to: 90) else { return XCTFail("charge limit refused while off") }
    }

    func testANeverPushingModelIsNotJudged() {
        let (session, _, _, clock) = open(serial: "N2543000US1234567", advertisedPid: "25431", configure: { s in
            s.replies[.battery] = nil; s.replies[.batteryExtra] = nil
        })
        clock.advance(15_000)
        XCTAssertFalse(session.runtime.scooterOff)
    }

    func testTheSavedFlagArmsItFromTheStart() {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: "N2543000US1234567", scheduler: clock)
        scooter.replies[.battery] = nil; scooter.replies[.batteryExtra] = nil
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: "25431", pushesSeenBefore: true, link: scooter, scheduler: clock)
        scooter.session = session
        session.linkReady()
        clock.advance(15_000)
        XCTAssertTrue(session.runtime.scooterOff)
    }
}
