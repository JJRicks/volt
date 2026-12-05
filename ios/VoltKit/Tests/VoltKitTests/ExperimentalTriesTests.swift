// Experimental controls tries on the session (BleController.startTry, setBack, stepTest, guidedWrite and GuidedTest),
// at protocol level against the simulated scooter: no radio and no real scooter. Each try reads a fresh baseline, is
// journalled before its one write, goes out through the gate's GUIDED_TEST rule, is confirmed by a readback, and keeps
// its value. Set back writes exactly the journalled value back through GUIDED_RESTORE, or refuses.
import XCTest
@testable import VoltKit

private final class Memory: TestJournalStorage {
    var text: String?
    var failWrites = false
    func read() throws -> String? { text }
    func writeAtomic(_ text: String) throws {
        if failWrites { throw TestJournalError.storage("disk full") }
        self.text = text
    }
}

final class ExperimentalTriesTests: XCTestCase {
    private final class Recorder: SessionDelegate {
        var notices: [String] = [], events: [String] = [], outcomes: [ChangeOutcome] = []
        var testChanges = 0
        func sessionStateChanged(_ session: Session) {}
        func sessionNotice(_ session: Session, _ text: String) { notices.append(text) }
        func sessionEvent(_ session: Session, _ text: String) { events.append(text) }
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { outcomes.append(outcome) }
        func sessionTestChanged(_ session: Session) { testChanges += 1 }
    }

    private struct Rig {
        let clock: ManualScheduler, scooter: SimulatedScooter, session: Session, recorder: Recorder
        let journal: TestJournal, storage: Memory
        func run(_ ms: Int64) { clock.advance(ms) }
        /// The change frames the scooter received (writes, never reads).
        var changes: [MutationFrame] { scooter.changes }
        func parked() { scooter.push(0x92, [0, 0, 0, 0, 0]); clock.advance(100) }
    }

    private static let owner = SimulationScene.ownerKey

    /// A UT5 MAX whose serial region holds kick-start to 3–5 km/h (EU): Experimental controls offers 0–3 km/h.
    private func open(serial: String = "N2538000EU0000001", kickStart: Int = 3, journal storage: Memory = Memory()) -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: Self.owner, style: .aes, serial: serial, scheduler: clock)
        if var status = scooter.replies[.vehicle] {
            let at = ScooterCommands.find("start_speed").payloadOffset + 1
            status[at] = UInt8(kickStart)
            scooter.replies[.vehicle] = status
        }
        let session = Session(owner: OwnerIdentity(hex: Self.owner)!, advertisedPid: "25382", link: scooter, scheduler: clock)
        let journal = TestJournal(storage)
        session.testJournal = journal
        session.profileId = "profile-A"
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        let rig = Rig(clock: clock, scooter: scooter, session: session, recorder: recorder, journal: journal, storage: storage)
        rig.parked()
        return rig
    }

    private func kickStart(_ rig: Rig) -> Int? { rig.session.tryDecision("start_speed").current }

    // MARK: a try, kept

    func testATryReadsABaselineJournalsWritesOnceReadsBackAndKeepsTheValue() throws {
        let rig = open()
        let decision = rig.session.tryDecision("start_speed")
        XCTAssertTrue(decision.experimental, "\(decision)")
        XCTAssertTrue(decision.available, "\(decision.reason)")
        XCTAssertEqual(decision.current, 3)
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertTrue(rig.changes.isEmpty, "nothing written before the baseline and the journal")
        rig.run(1_000)
        XCTAssertEqual(test.phase, .observe, test.note.english)
        // Journalled before the one write; exactly one change frame, through the gate's GUIDED_TEST rule.
        XCTAssertEqual(rig.changes.count, 1)
        XCTAssertEqual(rig.changes.first?.request.origin, .guidedTest)
        XCTAssertEqual(rig.changes.first?.request.value, 1)
        let entry = try XCTUnwrap(rig.journal.latestTry("profile-A", "start_speed"))
        XCTAssertEqual(entry.baseline, 3)
        XCTAssertEqual(entry.target, 1)
        XCTAssertEqual(entry.kind, TestJournal.experimental)
        XCTAssertEqual(test.outcomes, [.settingConfirmed])
        XCTAssertEqual(kickStart(rig), 1)
        // While it runs, every other change waits (the gate's TEST_ACTIVE); the lock stays a normal decision.
        XCTAssertNotEqual(rig.session.decision("cruise_control").reason, .none)
        XCTAssertNotEqual(rig.session.decision("lock").reason, .testActive)
        // "Did you see it change?": the value stays (a try keeps it), resolved as kept.
        rig.session.testEffect(true)
        XCTAssertEqual(test.phase, .done)
        let kept = try XCTUnwrap(rig.journal.latestTry("profile-A", "start_speed"))
        XCTAssertTrue(kept.resolved)
        XCTAssertEqual(kept.resolution, "kept")
        XCTAssertEqual(kept.effect, "observed")
        rig.run(2_000)
        XCTAssertEqual(kickStart(rig), 1)
        XCTAssertEqual(rig.changes.count, 1, "nothing written by itself after the answer")
        XCTAssertNil(rig.session.pendingChange)
        XCTAssertEqual(rig.session.setBackValue("start_speed"), 3, "Set back offers the value before the try")
        rig.session.closeTest()
        XCTAssertNil(rig.session.test)
    }

    // MARK: Set back

    func testSetBackWritesExactlyTheJournalledValueAndConfirmsIt() throws {
        let rig = open()
        XCTAssertTrue(rig.session.startTry("start_speed", to: 0, wallMs: 1_000_000))
        rig.run(1_000)
        rig.session.testEffect(nil)
        rig.session.closeTest()
        XCTAssertEqual(kickStart(rig), 0)
        XCTAssertTrue(rig.session.setBack("start_speed", wallMs: 1_005_000))
        rig.run(1_000)
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertEqual(test.phase, .done, test.note.english)
        XCTAssertEqual(rig.changes.count, 2)
        XCTAssertEqual(rig.changes.last?.request.origin, .guidedRestore)
        XCTAssertEqual(rig.changes.last?.request.value, 3, "the exact value before the try")
        XCTAssertEqual(kickStart(rig), 3)
        XCTAssertEqual(test.outcomes.last, .restorationConfirmed)
        let entry = try XCTUnwrap(rig.journal.latestTry("profile-A", "start_speed"))
        XCTAssertEqual(entry.resolution, "restored")
        XCTAssertNil(rig.session.setBackValue("start_speed"), "set back once: nothing left to set back")
    }

    func testSetBackRefusesWithoutAKeptTryOrUnderChangedRules() throws {
        let rig = open()
        XCTAssertFalse(rig.session.setBack("start_speed", wallMs: 1_000_000))
        XCTAssertEqual(rig.recorder.notices.last, TextCatalog.string("ble_nothing_to_set_back"))
        XCTAssertTrue(rig.changes.isEmpty)
        // A kept try journalled under another variant (Volt's rules changed since): Set back isn't offered and refuses.
        XCTAssertTrue(rig.session.startTry("start_speed", to: 2, wallMs: 1_000_000))
        rig.run(1_000)
        rig.session.testEffect(false)
        rig.session.closeTest()
        var entry = try XCTUnwrap(rig.journal.latestTry("profile-A", "start_speed"))
        entry.variantId = "start_speed.some_older_rule"
        try rig.journal.commit(entry)
        XCTAssertNil(rig.session.setBackValue("start_speed"))
        XCTAssertFalse(rig.session.setBack("start_speed", wallMs: 1_010_000))
        XCTAssertEqual(rig.recorder.notices.last, TextCatalog.string("ble_set_back_failed"))
        XCTAssertEqual(rig.changes.count, 1, "no guess: nothing written")
        XCTAssertEqual(kickStart(rig), 2)
    }

    // MARK: refusals and interruptions

    func testOnlyTheTriesAndroidOffersCanStartAndNothingIsWrittenOtherwise() throws {
        let rig = open()
        // Top speed and the drive-mode limit are never Experimental tries (ModelRegistry.neverExperimental).
        for key in ["maximum_speed", "drive_speed_limit", "lock", "pin", "charge_limit"] where ScooterCommands.known(key) {
            XCTAssertFalse(rig.session.startTry(key, to: 1, wallMs: 1_000_000), key)
        }
        XCTAssertNil(rig.session.test)
        XCTAssertTrue(rig.changes.isEmpty)
        // A value the try doesn't offer (kick-start 5 is Scooter settings', not the try's 0–3).
        XCTAssertFalse(rig.session.startTry("start_speed", to: 5, wallMs: 1_000_000))
        XCTAssertTrue(rig.changes.isEmpty)
        // Already set.
        XCTAssertFalse(rig.session.startTry("start_speed", to: 3, wallMs: 1_000_000))
        XCTAssertTrue(rig.changes.isEmpty)
    }

    func testNoTryWithoutItsRecord() {
        let storage = Memory()
        storage.failWrites = true
        let rig = open(journal: storage)
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(1_000)
        XCTAssertEqual(rig.session.test?.phase, .done)
        XCTAssertEqual(rig.session.test?.note.key, "compat_note_not_saved")
        XCTAssertTrue(rig.changes.isEmpty, "the record couldn't be saved, so nothing was written")
        XCTAssertEqual(kickStart(rig), 3)
    }

    func testALinkLostAfterTheWriteLeavesItUnfinishedAndWritesNothingMore() throws {
        let rig = open()
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        XCTAssertEqual(rig.changes.count, 1)
        rig.session.linkLost()
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertEqual(test.phase, .outstanding)
        XCTAssertEqual(test.outcomes.last, .interrupted)
        let entry = try XCTUnwrap(rig.journal.latestTry("profile-A", "start_speed"))
        XCTAssertFalse(entry.resolved, "left for review")
        XCTAssertEqual(entry.restoration, TestJournal.outstanding)
        XCTAssertNil(GuidedTest.setBackValue(entry, rig.session.tryDecision("start_speed").variant), "Set back is for kept tries only")
        rig.run(10_000)
        XCTAssertEqual(rig.changes.count, 1)
        // The next try waits for the review (BleController: ble_review_try).
        let next = open(journal: rig.storage)
        XCTAssertFalse(next.session.startTry("start_speed", to: 2, wallMs: 1_100_000))
        XCTAssertEqual(next.recorder.notices.last, TextCatalog.string("ble_review_try"))
        XCTAssertTrue(next.changes.isEmpty)
    }

    func testARefusedWriteIsVerifiedUnchangedAndNotKept() throws {
        let rig = open()
        rig.scooter.refusesChanges = 3
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(1_500)
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertEqual(test.phase, .done, test.note.english)
        XCTAssertEqual(test.outcomes, [.rejected, .restorationConfirmed])
        XCTAssertEqual(test.outcomeTexts.first, "Rejected, code 3")
        XCTAssertEqual(rig.changes.count, 1, "the one write, refused; no restore write")
        XCTAssertEqual(kickStart(rig), 3)
        XCTAssertEqual(rig.journal.latestTry("profile-A", "start_speed")?.resolution, "restored")
    }

    func testABaselineThatMovedEndsTheTryWithNothingWritten() throws {
        let rig = open()
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        // Between the sheet and the fresh read, the scooter's value moved (changed on the handlebar).
        var status = rig.scooter.replies[.vehicle]!
        status[ScooterCommands.find("start_speed").payloadOffset + 1] = 2
        rig.scooter.replies[.vehicle] = status
        rig.run(1_000)
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertEqual(test.phase, .done)
        XCTAssertEqual(test.note.key, "compat_note_baseline_moved")
        XCTAssertTrue(test.nothingWritten)
        XCTAssertTrue(rig.changes.isEmpty)
    }

    // MARK: GuidedTest on its own

    func testOutcomeTokensAreAndroids() {
        XCTAssertEqual(GuidedTest.Outcome.rejected.token(7), "rejected_7")
        XCTAssertEqual(GuidedTest.Outcome.parse("readback_different_12"), .readbackDifferent)
        XCTAssertNil(GuidedTest.Outcome.parse("rejected_256"))
        XCTAssertNil(GuidedTest.Outcome.parse("rejected_07"))
        XCTAssertEqual(GuidedTest.Outcome.describe("readback_unchanged_3"), "Readback unchanged, value 3")
        XCTAssertEqual(GuidedTest.Outcome.describe("interrupted"), "Interrupted/no response")
        XCTAssertEqual(GuidedTest.Outcome.ackUnconfirmed.reportToken, "acknowledged_unconfirmed")
        for o in GuidedTest.Outcome.allCases { XCTAssertTrue(TestJournal.outcomeValid(o.token(o.carries ? 4 : 0)), o.rawValue) }
    }

    func testRecoverMarksEveryInterruptedEntryOutstandingWithoutWriting() throws {
        let storage = Memory()
        let rig = open(journal: storage)
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        // The app is killed here: the journal still says TARGET_AWAIT.
        let saved = TestJournal(storage)
        XCTAssertEqual(saved.unresolved().first?.phase, GuidedTest.Phase.targetAwait.rawValue)
        XCTAssertEqual(GuidedTest.recover(saved, wallMs: 1_002_000), 1)
        let entry = try XCTUnwrap(saved.unresolved().first)
        XCTAssertEqual(entry.phase, GuidedTest.Phase.outstanding.rawValue)
        XCTAssertEqual(entry.outcomes.last, "interrupted")
        XCTAssertEqual(GuidedTest.recover(saved, wallMs: 1_003_000), 0, "once")
    }
}
