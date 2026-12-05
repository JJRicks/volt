// Review of an unfinished Experimental controls try (BleController.reviewTest, restoreTest, markTestRestored, keepTest,
// dismissTest, confirmTestFirmware; CompatibilityPanel's cards; MainActivity's banner), at protocol level against the
// simulated scooter: no radio and no real scooter. The only value ever written is the entry's journalled baseline,
// through the try rule and GUIDED_RESTORE; Keep, Mark restored, Continue anyway and Dismiss write nothing.
import XCTest
@testable import VoltKit

private final class Memory: TestJournalStorage {
    var text: String?
    var unreadable = false
    func read() throws -> String? {
        if unreadable { throw TestJournalError.storage("unreadable") }
        return text
    }
    func writeAtomic(_ text: String) throws { self.text = text }
}

final class TestReviewTests: XCTestCase {
    private final class Recorder: SessionDelegate {
        var notices: [String] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionNotice(_ session: Session, _ text: String) { notices.append(text) }
    }

    private struct Rig {
        let clock: ManualScheduler, scooter: SimulatedScooter, session: Session, recorder: Recorder, journal: TestJournal
        func run(_ ms: Int64) { clock.advance(ms) }
        var changes: [MutationFrame] { scooter.changes }
        func parked() { scooter.push(0x92, [0, 0, 0, 0, 0]); clock.advance(100) }
        /// What the scooter holds now (its status reply), as the readback decodes it.
        func value(_ key: String) -> Int? {
            guard let status = scooter.replies[.vehicle] else { return nil }
            return Int(status[ScooterCommands.find(key).payloadOffset + 1])
        }
        func inputs(saved: Set<String> = ["profile-A", "profile-B"], session: Bool = true) -> TestReviewPage.Inputs {
            TestReviewPage.Inputs(journal: journal, profileId: "profile-A", savedProfiles: saved, session: session ? self.session : nil)
        }
    }

    /// A UT5 MAX (EU serial), unlocked and parked, its kick-start set as given, on a journal kept in `storage`.
    private func open(kickStart: Int = 3, storage: Memory = Memory(), profile: String = "profile-A") -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: "N2538000EU0000001", scheduler: clock)
        if var status = scooter.replies[.vehicle] {
            status[ScooterCommands.find("start_speed").payloadOffset + 1] = UInt8(kickStart)
            status[3] = 0
            scooter.replies[.vehicle] = status
        }
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: "25382", link: scooter, scheduler: clock)
        let journal = TestJournal(storage)
        session.testJournal = journal
        session.profileId = profile
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        let rig = Rig(clock: clock, scooter: scooter, session: session, recorder: recorder, journal: journal)
        rig.parked()
        return rig
    }

    /// A try of start_speed 3 → 1 whose link is lost after the scooter applied the write: unfinished, for review.
    private func interrupted(_ storage: Memory, profile: String = "profile-A") throws -> TestJournal.Entry {
        let rig = open(storage: storage, profile: profile)
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        XCTAssertEqual(rig.changes.count, 1)
        rig.session.linkLost()
        let e = try XCTUnwrap(rig.journal.latestTry(profile, "start_speed"))
        XCTAssertFalse(e.resolved)
        return e
    }

    private func kinds(_ card: TestReviewPage.Card) -> [TestReviewPage.ActionKind] { card.actions.map(\.kind) }

    // MARK: Restore to: the journalled baseline, once, read back

    func testAnInterruptedTryIsReviewedAndRestoredToItsExactBaseline() throws {
        let storage = Memory()
        let e = try interrupted(storage)
        // The scooter still shows the value tried. Reconnected:
        let rig = open(kickStart: 1, storage: storage)
        let review = try XCTUnwrap(rig.session.reviewTest(e.testId))
        XCTAssertEqual(review.state, .restoreNeeded, review.message.english)
        XCTAssertTrue(review.restorable)
        XCTAssertEqual(review.current, 1)
        XCTAssertTrue(rig.session.restoreOutstanding, "Record charges automatically waits (testHolds)")
        // The banner and the card (Android's strings).
        let banner = try XCTUnwrap(TestReviewPage.banner(rig.inputs()))
        XCTAssertEqual(banner.text, TextCatalog.string("main_test_try", ScooterCommands.find("start_speed").label))
        XCTAssertEqual(banner.spoken, TextCatalog.string("main_test_review_try"))
        XCTAssertFalse(banner.opensExperimental)
        let screen = TestReviewPage.screen(rig.inputs(), recovery: true, parked: false)
        let card = try XCTUnwrap(screen.cards.first)
        XCTAssertEqual(screen.cards.count, 1)
        XCTAssertFalse(screen.connect)
        XCTAssertEqual(card.kind, .unfinished)
        XCTAssertEqual(kinds(card), [.restore, .keep, .dismiss])
        let v = try XCTUnwrap(rig.session.tryDecision("start_speed").variant)
        XCTAssertEqual(card.actions[0].title, TextCatalog.string("compat_restore_to", v.text(3)))
        XCTAssertEqual(card.actions[1].title, TextCatalog.string("compat_keep_value", v.text(1)))
        XCTAssertEqual(card.lines.map(\.value), [v.text(3), v.text(1)])
        XCTAssertEqual(card.message, TextCatalog.string("compat_review_still_test_value", v.text(1)))
        // Restore: one write, exactly the journalled baseline, through GUIDED_RESTORE, then read back.
        XCTAssertTrue(rig.session.restoreTest(e.testId, wallMs: 1_100_000), "\(rig.recorder.notices)")
        rig.run(1_000)
        XCTAssertEqual(rig.changes.count, 1)
        XCTAssertEqual(rig.changes.first?.request.origin, .guidedRestore)
        XCTAssertEqual(rig.changes.first?.request.value, 3)
        XCTAssertEqual(rig.value("start_speed"), 3)
        let done = try XCTUnwrap(rig.journal.find(e.testId))
        XCTAssertTrue(done.resolved)
        XCTAssertEqual(done.restoration, TestJournal.confirmed)
        XCTAssertEqual(rig.session.test?.outcomes.last, .restorationConfirmed)
        // The finished restore's card, then nothing left.
        let live = try XCTUnwrap(TestReviewPage.screen(rig.inputs(), recovery: true, parked: false).cards.first)
        XCTAssertEqual(live.kind, .live)
        XCTAssertEqual(live.restoration, TextCatalog.string("compat_restoration_confirmed"))
        XCTAssertTrue(live.restorationOK)
        XCTAssertEqual(kinds(live), [.close])
        rig.session.closeTest()
        XCTAssertNil(TestReviewPage.banner(rig.inputs()))
        XCTAssertFalse(rig.session.restoreOutstanding)
        XCTAssertEqual(TestReviewPage.screen(rig.inputs(), recovery: true, parked: false).notes, [TextCatalog.string("compat_no_unfinished_tests")])
        rig.run(10_000)
        XCTAssertEqual(rig.changes.count, 1, "nothing more written by itself")
    }

    /// A process restart in the middle of a try (the app was killed): recover() makes it outstanding at launch, and
    /// it is reviewed and restored the same way.
    func testATryInterruptedByARestartIsRecoveredAtLaunchAndRestorable() throws {
        let storage = Memory()
        let rig = open(storage: storage)
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        let mid = try XCTUnwrap(rig.journal.latestTry("profile-A", "start_speed"))
        XCTAssertEqual(mid.phase, GuidedTest.Phase.targetPending.rawValue, "journalled before the write; Volt killed before its readback")
        // The next launch reads the same file.
        let journal = TestJournal(storage)
        XCTAssertEqual(GuidedTest.recover(journal, wallMs: 1_200_000), 1)
        let recovered = try XCTUnwrap(journal.find(mid.testId))
        XCTAssertEqual(recovered.phase, GuidedTest.Phase.outstanding.rawValue)
        XCTAssertEqual(recovered.outcomes.last.flatMap(GuidedTest.Outcome.parse), .interrupted)
        XCTAssertEqual(GuidedTest.recover(journal, wallMs: 1_300_000), 0, "once")
        let next = open(kickStart: 1, storage: storage)
        XCTAssertEqual(next.session.reviewTest(mid.testId)?.state, .restoreNeeded)
        XCTAssertTrue(next.session.restoreTest(mid.testId, wallMs: 1_400_000))
        next.run(1_000)
        XCTAssertEqual(next.changes.map(\.request.value), [3])
        XCTAssertEqual(next.value("start_speed"), 3)
        XCTAssertEqual(next.journal.find(mid.testId)?.restoration, TestJournal.confirmed)
    }

    // MARK: Set to (changed outside): the same baseline write

    func testAValueChangedOutsideIsKeptOrSetBackToTheBaseline() throws {
        let storage = Memory()
        let e = try interrupted(storage)
        let rig = open(kickStart: 2, storage: storage)
        let review = try XCTUnwrap(rig.session.reviewTest(e.testId))
        XCTAssertEqual(review.state, .changedOutside)
        XCTAssertEqual(review.current, 2)
        let card = try XCTUnwrap(TestReviewPage.screen(rig.inputs(), recovery: false, parked: false).cards.first)
        let v = try XCTUnwrap(rig.session.tryDecision("start_speed").variant)
        // CompatibilityPanel.java:221-223: Keep <now> first, then Set to <before the try>.
        XCTAssertEqual(kinds(card), [.keep, .restore, .dismiss])
        XCTAssertEqual(card.actions[0].title, TextCatalog.string("compat_keep_value", v.text(2)))
        XCTAssertEqual(card.actions[1].title, TextCatalog.string("compat_set_value", v.text(3)))
        XCTAssertTrue(rig.session.restoreTest(e.testId, wallMs: 1_100_000))
        rig.run(1_000)
        XCTAssertEqual(rig.changes.map(\.request.value), [3], "Set to writes the journalled baseline, nothing else")
        XCTAssertEqual(rig.changes.first?.request.origin, .guidedRestore)
        XCTAssertEqual(rig.value("start_speed"), 3)
    }

    // MARK: the decisions that write nothing

    func testKeepMarkRestoredContinueAnywayAndDismissWriteNothing() throws {
        // Keep (the value tried).
        var storage = Memory()
        var e = try interrupted(storage)
        var rig = open(kickStart: 1, storage: storage)
        XCTAssertTrue(TestReviewPage.decline(rig.inputs(), e.testId, kept: true, wallMs: 1_100_000))
        rig.run(2_000)
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertEqual(rig.journal.find(e.testId)?.restoration, TestJournal.declined)
        XCTAssertEqual(rig.journal.find(e.testId)?.resolution, "kept")
        XCTAssertEqual(rig.value("start_speed"), 1)
        XCTAssertNil(TestReviewPage.banner(rig.inputs()))

        // Dismiss.
        storage = Memory()
        e = try interrupted(storage)
        rig = open(kickStart: 1, storage: storage)
        XCTAssertTrue(TestReviewPage.decline(rig.inputs(), e.testId, kept: false, wallMs: 1_100_000))
        rig.run(2_000)
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertEqual(rig.journal.find(e.testId)?.resolution, "dismissed")

        // Mark restored: the scooter already shows the value before the try.
        storage = Memory()
        e = try interrupted(storage)
        rig = open(kickStart: 3, storage: storage)
        XCTAssertEqual(rig.session.reviewTest(e.testId)?.state, .alreadyRestored)
        XCTAssertFalse(rig.session.restoreOutstanding, "ALREADY_RESTORED holds nothing")
        let card = try XCTUnwrap(TestReviewPage.screen(rig.inputs(), recovery: false, parked: false).cards.first)
        XCTAssertEqual(kinds(card), [.markRestored, .dismiss])
        XCTAssertFalse(rig.session.restoreTest(e.testId, wallMs: 1_100_000), "nothing to restore")
        XCTAssertTrue(rig.session.markTestRestored(e.testId, wallMs: 1_100_000))
        rig.run(2_000)
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertEqual(rig.journal.find(e.testId)?.restoration, TestJournal.confirmed)
        XCTAssertEqual(rig.journal.find(e.testId)?.resolution, "already_restored")

        // Continue anyway: the meter firmware differs from the journalled one.
        storage = Memory()
        e = try interrupted(storage)
        var changed = try XCTUnwrap(TestJournal(storage).find(e.testId))
        changed.meterFw = "9.9.9.9"
        try TestJournal(storage).commit(changed)
        rig = open(kickStart: 1, storage: storage)
        let review = try XCTUnwrap(rig.session.reviewTest(e.testId))
        XCTAssertEqual(review.state, .firmwareChanged)
        XCTAssertFalse(review.restorable)
        let fw = try XCTUnwrap(TestReviewPage.screen(rig.inputs(), recovery: false, parked: false).cards.first)
        XCTAssertEqual(kinds(fw), [.continueAnyway, .dismiss])
        XCTAssertFalse(rig.session.restoreTest(e.testId, wallMs: 1_100_000))
        rig.session.confirmTestFirmware(e.testId)
        rig.run(2_000)
        XCTAssertTrue(rig.changes.isEmpty, "Continue anyway writes nothing")
        XCTAssertEqual(rig.session.reviewTest(e.testId)?.state, .restoreNeeded)
    }

    // MARK: refusals, as a try's

    func testRestoreIsRefusedWhileRecordingWhileATryRunsOrLocked() throws {
        let storage = Memory()
        let e = try interrupted(storage)
        // A ride or charge recording (or a hold: Session.recording is BleController's flag).
        var rig = open(kickStart: 1, storage: storage)
        rig.session.recording = true
        XCTAssertEqual(rig.session.reviewDecision(try XCTUnwrap(rig.journal.find(e.testId))).reason, .recording)
        var card = try XCTUnwrap(TestReviewPage.screen(rig.inputs(), recovery: false, parked: false).cards.first)
        XCTAssertEqual(card.actions.first?.kind, .restore)
        XCTAssertEqual(card.actions.first?.enabled, false)
        XCTAssertEqual(card.reason, rig.session.tryDecision("start_speed").reasonText)
        XCTAssertFalse(rig.session.restoreTest(e.testId, wallMs: 1_100_000))
        rig.run(2_000)
        XCTAssertTrue(rig.changes.isEmpty)
        rig.session.recording = false

        // Another try (here the restore itself) running: a second Restore is refused.
        XCTAssertTrue(rig.session.restoreTest(e.testId, wallMs: 1_100_000))
        XCTAssertFalse(rig.session.restoreTest(e.testId, wallMs: 1_100_001))
        XCTAssertEqual(rig.recorder.notices.last, TextCatalog.string("ble_finish_test"))
        XCTAssertFalse(rig.session.dismissTest(e.testId, wallMs: 1_100_002), "the running restore's own entry")
        rig.run(1_000)
        XCTAssertEqual(rig.changes.count, 1)
        XCTAssertEqual(rig.value("start_speed"), 3)

        // Locked: the rule refuses, nothing written.
        let storage2 = Memory()
        let e2 = try interrupted(storage2)
        rig = open(kickStart: 1, storage: storage2)
        var status = rig.scooter.replies[.vehicle]!
        status[3] = 1
        rig.scooter.replies[.vehicle] = status
        rig.run(6_000)
        rig.parked()
        card = try XCTUnwrap(TestReviewPage.screen(rig.inputs(), recovery: false, parked: false).cards.first)
        XCTAssertEqual(card.actions.first { $0.kind == .restore }?.enabled, false)
        XCTAssertFalse(rig.session.restoreTest(e2.testId, wallMs: 1_100_000))
        rig.run(2_000)
        XCTAssertTrue(rig.changes.isEmpty)
    }

    /// On the simulator nothing is reviewed against a scooter (Android: ready() && !simulating()): Connect, no Restore.
    func testTheSimulatorNeverRestoresASavedScootersTry() throws {
        let storage = Memory()
        let e = try interrupted(storage)
        let rig = open(kickStart: 1, storage: storage)
        rig.session.simulated = true
        let review = try XCTUnwrap(rig.session.reviewTest(e.testId))
        XCTAssertEqual(review.state, .waiting)
        XCTAssertEqual(review.message.key, "compat_review_connect")
        XCTAssertFalse(rig.session.restoreTest(e.testId, wallMs: 1_100_000))
        rig.run(2_000)
        XCTAssertTrue(rig.changes.isEmpty)
    }

    /// While a simulation runs the review is the simulation's own: a saved scooter's unfinished try shows no card and
    /// can't be kept or dismissed from there (#897 r1); it is counted as another scooter's, and Connect doesn't show.
    func testASimulationNeverResolvesASavedScootersRecord() throws {
        let storage = Memory()
        let e = try interrupted(storage)
        let orphan = try interrupted(storage, profile: "profile-gone")
        let journal = TestJournal(storage)
        let sim = TestReviewPage.Inputs(journal: journal, profileId: "profile-A", savedProfiles: ["profile-A"], session: nil, simulating: true)
        XCTAssertTrue(sim.unresolved.isEmpty)
        XCTAssertTrue(sim.orphaned.isEmpty)
        XCTAssertEqual(sim.elsewhere, 2)
        XCTAssertEqual(TestReviewPage.banner(sim)?.text, TextCatalog.string("main_test_another"))
        let screen = TestReviewPage.screen(sim, recovery: true, parked: false)
        XCTAssertTrue(screen.cards.isEmpty)
        XCTAssertFalse(screen.connect)
        // #897 r2 F02: never "another scooter. Select it to review" for the selected scooter's own try: exit first.
        XCTAssertEqual(screen.notes, [TextCatalog.string("main_scan_exit_simulation")])
        for id in [e.testId, orphan.testId] {
            XCTAssertFalse(TestReviewPage.decline(sim, id, kept: false, wallMs: 1_100_000))
            XCTAssertFalse(TestReviewPage.decline(sim, id, kept: true, wallMs: 1_100_000))
            XCTAssertEqual(journal.find(id)?.resolved, false, "the saved scooter's record stays unfinished")
        }
        // Back on the scooter (simulation over), its card and Dismiss are there again.
        let real = TestReviewPage.Inputs(journal: journal, profileId: "profile-A", savedProfiles: ["profile-A"], session: nil)
        XCTAssertEqual(real.unresolved.map(\.testId), [e.testId])
        XCTAssertEqual(TestReviewPage.screen(real, recovery: true, parked: false).cards.first?.actions.map(\.kind), [.dismiss])
    }

    // MARK: offline, other scooters, removed scooters, lost records

    func testOfflineOnlyDismissIsOfferedAndItWritesNothing() throws {
        let storage = Memory()
        let e = try interrupted(storage)
        let journal = TestJournal(storage)
        let inputs = TestReviewPage.Inputs(journal: journal, profileId: "profile-A", savedProfiles: ["profile-A"], session: nil)
        let banner = try XCTUnwrap(TestReviewPage.banner(inputs))
        XCTAssertEqual(banner.text, TextCatalog.string("main_test_try", ScooterCommands.find("start_speed").label))
        let screen = TestReviewPage.screen(inputs, recovery: true, parked: false)
        XCTAssertTrue(screen.connect)
        let card = try XCTUnwrap(screen.cards.first)
        XCTAssertEqual(card.message, TextCatalog.string("compat_review_connect"))
        XCTAssertEqual(kinds(card), [.dismiss])
        XCTAssertTrue(TestReviewPage.decline(inputs, e.testId, kept: false, wallMs: 1_100_000))
        XCTAssertEqual(journal.find(e.testId)?.resolution, "dismissed")
        XCTAssertNil(TestReviewPage.banner(inputs))
    }

    func testAnotherScootersAndARemovedScootersTries() throws {
        let storage = Memory()
        _ = try interrupted(storage, profile: "profile-B")
        let orphan = try interrupted(storage, profile: "profile-gone")
        let rig = open(storage: storage)
        let inputs = rig.inputs(saved: ["profile-A", "profile-B"])
        XCTAssertEqual(inputs.elsewhere, 1)
        XCTAssertEqual(inputs.orphaned.map(\.testId), [orphan.testId])
        // The removed scooter's comes first in the banner (MainActivity's order), then another scooter's.
        XCTAssertEqual(TestReviewPage.banner(inputs)?.text, TextCatalog.string("main_test_removed"))
        let screen = TestReviewPage.screen(inputs, recovery: true, parked: false)
        XCTAssertEqual(screen.notes, [TextCatalog.string("compat_test_elsewhere_one")])
        let card = try XCTUnwrap(screen.cards.first)
        XCTAssertEqual(card.kind, .orphaned)
        XCTAssertEqual(card.message, TextCatalog.string("compat_orphan_body"))
        XCTAssertEqual(kinds(card), [.dismiss])
        XCTAssertTrue(TestReviewPage.decline(TestReviewPage.Inputs(journal: rig.journal, profileId: "profile-A", savedProfiles: ["profile-A", "profile-B"],
                                                                   session: nil), orphan.testId, kept: false, wallMs: 1_100_000))
        XCTAssertEqual(TestReviewPage.banner(inputs)?.text, TextCatalog.string("main_test_another"))
        XCTAssertTrue(rig.changes.isEmpty)
    }

    func testUnreadableRecordsAreSaidOnTheBannerAndThePage() {
        let storage = Memory()
        storage.unreadable = true
        let journal = TestJournal(storage)
        XCTAssertFalse(journal.healthy)
        let inputs = TestReviewPage.Inputs(journal: journal, profileId: "profile-A", savedProfiles: ["profile-A"], session: nil)
        XCTAssertEqual(TestReviewPage.banner(inputs)?.text, TextCatalog.string("main_test_records_unavailable"))
        XCTAssertEqual(TestReviewPage.banner(inputs)?.spoken, TextCatalog.string("main_test_review_records"))
        XCTAssertEqual(TestReviewPage.screen(inputs, recovery: true, parked: false).notes, [TextCatalog.string("compat_test_records_unavailable")])
    }

    /// A running try shows on the banner as being tried, and Review opens Experimental controls.
    func testARunningTryOpensExperimentalControls() throws {
        let rig = open()
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        let banner = try XCTUnwrap(TestReviewPage.banner(rig.inputs()))
        XCTAssertEqual(banner.text, TextCatalog.string("main_test_trying", TestReviewPage.inSentence("start_speed")))
        XCTAssertEqual(banner.spoken, TextCatalog.string("main_test_review_setting"))
        XCTAssertTrue(banner.opensExperimental)
        XCTAssertTrue(rig.session.unresolvedTests().isEmpty, "the running try's own entry isn't unfinished yet")
        let card = try XCTUnwrap(TestReviewPage.screen(rig.inputs(), recovery: true, parked: false).cards.first)
        XCTAssertEqual(card.kind, .live)
    }

    /// Every banner and card string is Android's, in every shipped language.
    func testTheReviewStringsExistInEveryShippedLanguage() {
        let keys = ["main_test_records_unavailable", "main_test_try", "main_test_try_more", "main_test_test", "main_test_test_more",
                    "main_test_removed", "main_test_another", "main_test_trying", "main_test_in_progress", "main_test_review_records",
                    "main_test_review_setting", "main_test_review_try", "main_controls_review_unfinished", "main_controls_review",
                    "compat_unfinished_try_title", "compat_unfinished_test_title", "compat_before_try", "compat_value_tried",
                    "compat_restore_to", "compat_set_value", "compat_keep_value", "compat_mark_restored", "compat_continue_anyway",
                    "compat_dismiss_leave", "compat_dismiss", "compat_orphan_body", "compat_test_elsewhere_one", "compat_tests_elsewhere",
                    "compat_test_records_unavailable", "compat_no_unfinished_tests", "compat_parked", "compat_parked_no_motion",
                    "compat_try_title", "compat_reading_current", "compat_changing_to", "compat_setting_back", "compat_checking_unchanged",
                    "compat_restoration_confirmed", "compat_restoration_outstanding", "compat_kept", "compat_kept_set_back",
                    "compat_review_connect", "compat_review_still_test_value", "compat_review_changed_outside", "compat_review_already_back",
                    "ble_finish_test", "ble_restore_failed", "ble_test_not_found"]
        for key in keys {
            XCTAssertTrue(TextCatalog.has(key), key)
            for (i, language) in AppLanguages.tags.enumerated() where AppLanguages.shipped(AppLanguages.androidStatuses[i]) {
                XCTAssertNotNil(TextCatalog.value(key, language: language), "\(key) \(language)")
            }
        }
    }
}
