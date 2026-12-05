// #748 r1 F08 (Session.holdUnsent, BleController.holdUnsent): a change queued behind a read in flight goes out only while
// the condition its caller accepted it under still holds; the first motion report or send-time look that finds it closed
// cancels it for good. Scripted clock and the simulated scooter only.
import XCTest
@testable import VoltKit

final class HeldChangeTests: XCTestCase {
    private final class Recorder: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { outcomes.append(outcome) }
    }

    private func open() -> (Session, SimulatedScooter, Recorder, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: "N2538000US1234567", scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: "2538", link: scooter, scheduler: clock)
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
        return (session, scooter, recorder, clock)
    }

    /// An unlock queued behind a slow read: the frame waits for the read's write to finish.
    private func queuedUnlock(_ session: Session, _ scooter: SimulatedScooter, _ clock: ManualScheduler) {
        scooter.writeDelayMs = 1_000
        let before = scooter.written.count
        while scooter.written.count == before { clock.advance(10) }
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertTrue(scooter.changes.isEmpty, "queued, not sent")
    }

    func testAHeldChangeWhoseConditionClosesIsNeverSent() {
        let (session, scooter, recorder, clock) = open()
        queuedUnlock(session, scooter, clock)
        var still = true, closed = 0
        session.holdUnsent("lock", condition: { still }, closed: { closed += 1 })
        still = false
        clock.advance(2_000)
        XCTAssertTrue(scooter.changes.isEmpty, "nothing went out")
        XCTAssertEqual(recorder.outcomes, [.cancelled(feature: "lock", reason: .moving)])
        XCTAssertEqual(closed, 1)
    }

    func testAMotionReportClosesItForGoodEvenIfItStopsAgain() {
        let (session, scooter, recorder, clock) = open()
        queuedUnlock(session, scooter, clock)
        var still = true, closed = 0
        session.holdUnsent("lock", condition: { still }, closed: { closed += 1 })
        // Rolling for one report, then still again before the frame would go out.
        still = false
        scooter.push(0x92, [0, 1, 1, 30, 0])
        clock.advance(20)
        XCTAssertTrue(scooter.changes.isEmpty, "the read is still in flight")
        still = true
        clock.advance(2_000)
        XCTAssertTrue(scooter.changes.isEmpty, "a roll while it waited cancels it")
        XCTAssertEqual(recorder.outcomes, [.cancelled(feature: "lock", reason: .moving)])
        XCTAssertEqual(closed, 1)
    }

    /// #764 r1 F02: the motion report's look comes before the report reaches the readings, so a gate that closed on the
    /// sample as it was (gone stale since the last report) cancels it, even when the new report would reopen it.
    func testTheLookSeesTheSampleBeforeTheNewReport() {
        let (session, scooter, recorder, clock) = open()
        queuedUnlock(session, scooter, clock)
        var closed = 0
        // The gate: the scooter's latest motion report is still the one from before this push.
        let before = session.telemetry.metric("speed_kmh")?.updatedMs ?? -1
        session.holdUnsent("lock", condition: { session.telemetry.metric("speed_kmh")?.updatedMs ?? -1 > before }, closed: { closed += 1 })
        scooter.push(0x92, [0, 1, 0, 0, 0])
        clock.advance(2_000)
        XCTAssertTrue(scooter.changes.isEmpty, "the look saw the sample before the new report")
        XCTAssertEqual(recorder.outcomes, [.cancelled(feature: "lock", reason: .moving)])
        XCTAssertEqual(closed, 1)
    }

    func testAHeldChangeGoesOutWhileItHolds() {
        let (session, scooter, recorder, clock) = open()
        queuedUnlock(session, scooter, clock)
        var closed = 0
        session.holdUnsent("lock", condition: { true }, closed: { closed += 1 })
        clock.advance(2_000)
        XCTAssertEqual(scooter.changes.count, 1, "sent once the read finished")
        XCTAssertFalse(recorder.outcomes.contains(.cancelled(feature: "lock", reason: .moving)))
        XCTAssertEqual(closed, 0)
        // Another feature's hold, or one after the frame went out, changes nothing.
        session.holdUnsent("lock", condition: { false }, closed: { closed += 1 })
        clock.advance(2_000)
        XCTAssertEqual(closed, 0)
    }
    /// #914 r1: the caller may say what a closed hold's cancel reports: nil is a plain cancel (range following giving
    /// way to the rider's lock tap), logged CANCELLED with no refusal; a given reason is reported as given.
    func testAHeldChangeReportsItsCallersReason() {
        var (session, scooter, recorder, clock) = open()
        queuedUnlock(session, scooter, clock)
        session.holdUnsent("lock", condition: { false }, closed: {}, reason: { nil })
        clock.advance(2_000)
        XCTAssertTrue(scooter.changes.isEmpty)
        XCTAssertEqual(recorder.outcomes, [.cancelled(feature: "lock", reason: nil)])
        let event = CommandLog.command(for: recorder.outcomes[0], wallMs: 1, origin: .automaticRangeFollow)
        XCTAssertEqual(event?.outcome, .CANCELLED)
        XCTAssertNil(event?.reason, "not MOVING")
        (session, scooter, recorder, clock) = open()
        queuedUnlock(session, scooter, clock)
        session.holdUnsent("lock", condition: { false }, closed: {}, reason: { .busy })
        clock.advance(2_000)
        XCTAssertEqual(recorder.outcomes, [.cancelled(feature: "lock", reason: .busy)])
    }
}
