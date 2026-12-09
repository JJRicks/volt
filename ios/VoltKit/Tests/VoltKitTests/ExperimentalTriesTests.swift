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
        let journal: TestJournal, storage: TestJournalStorage
        func run(_ ms: Int64) { clock.advance(ms) }
        /// The change frames the scooter received (writes, never reads).
        var changes: [MutationFrame] { scooter.changes }
        func parked() { scooter.push(0x92, [0, 0, 0, 0, 0]); clock.advance(100) }
    }

    private static let owner = SimulationScene.ownerKey

    /// A UT5 MAX whose serial region holds kick-start to 3–5 km/h (EU): Experimental controls offers 0–3 km/h.
    private func open(serial: String = "N2538000EU0000001", kickStart: Int = 3, journal storage: TestJournalStorage = Memory()) -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: Self.owner, style: .aes, serial: serial, scheduler: clock)
        if var status = scooter.replies[.vehicle] {
            let at = ScooterCommands.find("start_speed").payloadOffset + 1
            status[at] = UInt8(kickStart)
            status[3] = 0 // unlocked (the simulated scooter starts locked)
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
        XCTAssertEqual(test.phase, .observe, "\(test.note.english) \(rig.recorder.notices)")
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
        XCTAssertTrue(rig.session.setBack("start_speed", wallMs: 1_005_000), "\(rig.recorder.notices)")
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
        // Top speed is never tried from the iPhone, on a UT5 MAX of either serial region too (neverTriedOnPhone), whatever
        // the value; nor the lock, PIN or charge limit. (The UT5 MAX's drive-mode limit and overspeed control are Android's
        // tries there: Ut5LabTriesTests.)
        let us = open(serial: SimulatedScooter.defaultSerial)
        for r in [rig, us] {
            for (key, values) in [("maximum_speed", [25, 32, 40]), ("lock", [0, 1]), ("pin", [0, 1]), ("charge_limit", [50, 100])]
                where ScooterCommands.known(key) {
                XCTAssertFalse(r.session.tryDecision(key).available, key)
                for v in values { XCTAssertFalse(r.session.startTry(key, to: v, wallMs: 1_000_000), "\(key) \(v)") }
            }
            XCTAssertNil(r.session.test)
            XCTAssertTrue(r.changes.isEmpty)
        }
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
        // The change's own end is the refusal, never "confirmed" because the check after it saw the old value.
        XCTAssertEqual(rig.recorder.outcomes.last, .rejected(feature: "start_speed", status: 3))
    }

    func testAnUnchangedReadbackIsReportedUnchangedNotConfirmed() throws {
        let rig = open()
        rig.scooter.appliesChanges = false // acknowledged, but the scooter keeps 3
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(3_000)
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertEqual(test.outcomes.first, .readbackUnchanged, test.note.english)
        XCTAssertEqual(rig.recorder.outcomes.last, .notConfirmed(feature: "start_speed", lastRead: 3, logged: .READBACK_OTHER))
        XCTAssertFalse(rig.recorder.outcomes.contains(.confirmed(feature: "start_speed", value: 1)))
        XCTAssertEqual(kickStart(rig), 3)
    }

    func testACompatibilityCheckWaitsForARunningTry() throws {
        let rig = open()
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        XCTAssertTrue(rig.session.testing)
        XCTAssertEqual(rig.session.startDiscovery(), .testing)
        XCTAssertFalse(rig.session.discovering)
    }

    /// The simulator's try decision skips the runtime checks, as Session.change judges a simulated try
    /// (BleController.runtime's rt.simulation), and a running check still holds it (duringDiscovery).
    func testTheSimulatorsTryDecisionSkipsRuntimeChecksButNotARunningCheck() {
        let rig = open()
        var status = rig.scooter.replies[.vehicle]!
        status[3] = 1 // locked: a scooter's try waits for the unlock
        rig.scooter.replies[.vehicle] = status
        rig.run(6_000)
        // A runtime refusal on a scooter (locked, and the parked report has aged out).
        XCTAssertFalse(rig.session.tryDecision("start_speed").available)
        XCTAssertNotEqual(rig.session.tryDecision("start_speed").support, .incompatible)
        rig.session.simulated = true
        XCTAssertTrue(rig.session.tryDecision("start_speed").available)
        XCTAssertEqual(rig.session.startDiscovery(), .started)
        XCTAssertEqual(rig.session.tryDecision("start_speed").reason, .discoveryActive)
    }

    func testABaselineThatMovedEndsTheTryWithNothingWritten() throws {
        let rig = open()
        // After the sheet showed 3, the scooter's value moved (changed on the handlebar): the try's fresh read sees 2.
        var status = rig.scooter.replies[.vehicle]!
        status[ScooterCommands.find("start_speed").payloadOffset + 1] = 2
        rig.scooter.replies[.vehicle] = status
        XCTAssertEqual(kickStart(rig), 3)
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(1_000)
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertEqual(test.phase, .done)
        XCTAssertEqual(test.note.key, "compat_note_baseline_moved")
        XCTAssertTrue(test.nothingWritten)
        XCTAssertTrue(rig.changes.isEmpty)
    }

    // MARK: the simulator (BleController.setExperimental while simulating)

    func testOnTheSimulatorATryIsAPlainExperimentalChangeAndSetBackRestoresTheFirstValue() throws {
        let rig = open()
        rig.session.simulated = true
        let panel = ControlPanel()
        panel.attach(rig.session)
        XCTAssertNil(panel.setBackValue("start_speed"), "nothing tried yet")
        XCTAssertFalse(panel.setBack("start_speed", wallMs: 1_000_000), "no value known: nothing written")
        XCTAssertTrue(panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(1_000)
        XCTAssertNil(rig.session.test, "no guided test on the simulator")
        XCTAssertNil(rig.journal.latestTry("profile-A", "start_speed"), "nothing journalled on the simulator")
        XCTAssertEqual(rig.changes.map(\.request.origin), [.experimental])
        XCTAssertEqual(kickStart(rig), 1)
        XCTAssertEqual(panel.setBackValue("start_speed"), 3)
        XCTAssertTrue(panel.tryValue("start_speed", to: 2, wallMs: 1_002_000))
        rig.run(1_000)
        XCTAssertEqual(panel.setBackValue("start_speed"), 3, "the first value this connection")
        XCTAssertTrue(panel.setBack("start_speed", wallMs: 1_004_000))
        rig.run(1_000)
        XCTAssertEqual(rig.changes.last?.request.value, 3)
        XCTAssertEqual(rig.changes.last?.request.origin, .experimental)
        XCTAssertEqual(kickStart(rig), 3)
        // Never-tried controls and values outside the try stay refused on the simulator too.
        let before = rig.changes.count
        for key in CapabilityResolver.neverTriedOnPhone {
            var rt = rig.session.runtime(for: key)
            rt.simulation = true
            XCTAssertFalse(rig.session.tryDecision(key).available, key)
            XCTAssertFalse(CapabilityResolver.decidePhoneTry(key, rig.session.descriptor, rig.session.status, rt).available, key)
            // Every try origin is refused at the write funnel, even with a try of that control running.
            var running = rt
            running.test = true; running.testTry = true; running.testFeature = key
            for origin in [MutationGate.Origin.experimental, .guidedTest, .guidedRestore] {
                for value in [0, 1, 10, 25] {
                    guard case .refused = ControlWriter.admit(key, value, origin: origin, descriptor: rig.session.descriptor,
                                                              status: rig.session.status, runtime: running) else {
                        return XCTFail("\(key) \(value) \(origin) admitted")
                    }
                }
            }
            guard case .refused = rig.session.change(key, to: 0, origin: .experimental) else { return XCTFail("\(key) admitted") }
        }
        for (key, value) in [("maximum_speed", 40), ("drive_speed_limit", 25), ("drive_speed_limit", 3), ("start_speed", 5)] {
            XCTAssertFalse(panel.tryValue(key, to: value, wallMs: 1_006_000), key)
        }
        rig.run(1_000)
        XCTAssertEqual(rig.changes.count, before)
        // A new connection starts with no Set back values.
        panel.attach(open().session)
        XCTAssertNil(panel.setBackValue("start_speed"))
    }

    func testAPlainExperimentalChangeIsRefusedOnAScooter() {
        let rig = open()
        XCTAssertFalse(rig.session.simulated)
        guard case .refused = rig.session.change("start_speed", to: 1, origin: .experimental) else { return XCTFail("admitted on a scooter") }
        rig.run(1_000)
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertEqual(kickStart(rig), 3)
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
        // The app is killed here, the write sent: the journal still says TARGET_PENDING (journalled before the write).
        let saved = TestJournal(storage)
        XCTAssertEqual(saved.unresolved().first?.phase, GuidedTest.Phase.targetPending.rawValue)
        XCTAssertEqual(GuidedTest.recover(saved, wallMs: 1_002_000), 1)
        let entry = try XCTUnwrap(saved.unresolved().first)
        XCTAssertEqual(entry.phase, GuidedTest.Phase.outstanding.rawValue)
        XCTAssertEqual(entry.outcomes.last, "interrupted")
        XCTAssertEqual(GuidedTest.recover(saved, wallMs: 1_003_000), 0, "once")
    }

    /// The unfinished try survives the app being killed: the journal file on disk still holds it, recover marks it
    /// outstanding once, and the next launch still finds it for review (TestJournal.file, Android's compat-tests file).
    func testAnUnfinishedTrySurvivesAnAppKillOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("volt-tries-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("compat-tests")
        let rig = open(journal: TestJournal.file(file))
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.session.startTry("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        XCTAssertEqual(rig.changes.count, 1)
        // Killed here. The next launch reads the file and recovers.
        let launch = TestJournal(TestJournal.file(file))
        XCTAssertTrue(launch.healthy)
        XCTAssertEqual(GuidedTest.recover(launch, wallMs: 1_100_000), 1)
        let again = TestJournal(TestJournal.file(file))
        let entry = try XCTUnwrap(again.unresolved("profile-A").first)
        XCTAssertEqual(entry.feature, "start_speed")
        XCTAssertEqual(entry.phase, GuidedTest.Phase.outstanding.rawValue)
        XCTAssertEqual(entry.baseline, 3)
        XCTAssertEqual(GuidedTest.recover(again, wallMs: 1_200_000), 0)
        // Its next try waits for the review, and nothing is written.
        let next = open(journal: TestJournal.file(file))
        XCTAssertFalse(next.session.startTry("start_speed", to: 2, wallMs: 1_300_000))
        XCTAssertEqual(next.recorder.notices.last, TextCatalog.string("ble_review_try"))
        XCTAssertTrue(next.changes.isEmpty)
    }

    // MARK: what may be tried (Android's lists, pinned)

    /// The try list is Android's exactly (ModelRegistry.EXPERIMENTAL_KEYS, NEVER_EXPERIMENTAL, TESTABLE for Help verify).
    func testTheTryListIsAndroidsExactly() {
        XCTAssertEqual(ModelRegistry.experimentalKeys, ["cruise_control", "traction_control", "start_speed", "hill_start_assist",
            "parking_assist", "hill_descent_control", "headlight", "auto_sensor", "turn_sound", "prompt_tone", "speed_limit", "energy_recovery"])
        XCTAssertEqual(ModelRegistry.neverExperimental, ["lock", "lock_expiry", "pin", "proximity_key", "maximum_speed",
            "drive_speed_limit", "overspeed_control", "acceleration", "dual_drive", "charge_limit", "timed_charging", "charge_start",
            "low_power", "long_range_mode", "clock_sync", "display_units", "range_algorithm", "ambient_light_mode",
            "logo_light", "daytime_light"])
        // On every simulator model and region: top speed is never offered as a try (Experimental or Help verify), and the
        // drive-mode limit and overspeed control only on the UT5 MAX (CapabilityResolver.refusedOnPhone). Every Experimental try is on Android's group list, or on a UT5 MAX one of
        // Android's catalogue Lab controls (ScooterCommands' experimental flag); Help verify is Android's TESTABLE list.
        let allowed = Set(ModelRegistry.experimentalKeys)
        let ut5Lab = Set(ScooterCommands.catalog().filter(\.experimental).map(\.key))
        XCTAssertEqual(ut5Lab, ["acceleration", "speed_limit", "dual_drive", "drive_speed_limit", "long_range_mode", "overspeed_control", "prompt_tone"])
        XCTAssertEqual(ModelRegistry.testable, ["display_units", "headlight", "turn_sound", "auto_sensor", "range_algorithm"])
        for e in SimulatorModels.entries {
            let d = e.descriptor
            let ut5 = ModelRegistry.resolve(d).layer == .ut5Max
            for key in CapabilityResolver.neverTriedOnPhone {
                XCTAssertFalse(CapabilityResolver.decidePhoneTry(key, d, nil, nil).experimental, "\(e.label) \(key)")
                XCTAssertNotEqual(CapabilityResolver.decideVerify(key, d, nil, nil).support, .knownEncoding, "\(e.label) \(key)")
            }
            for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() where CapabilityResolver.decidePhoneTry(f.key, d, nil, nil).experimental {
                XCTAssertTrue(allowed.contains(f.key) || ut5 && ut5Lab.contains(f.key), "\(e.label) \(f.key)")
                XCTAssertFalse(CapabilityResolver.neverTriedOnPhone.contains(f.key), "\(e.label) \(f.key)")
                if !ut5 { XCTAssertFalse(CapabilityResolver.ut5MaxOnlyTries.contains(f.key), "\(e.label) \(f.key)") }
            }
            if !ut5 {
                for key in CapabilityResolver.ut5MaxOnlyTries { XCTAssertTrue(CapabilityResolver.refusedOnPhone(key, d), "\(e.label) \(key)") }
            }
            // A UT5 MAX's tries are exactly Android's (ModelRegistry.experimental: its catalogue Lab controls, plus the lower
            // kick-start outside the official low-start region) less the never-tried set.
            if ut5 {
                let tries = Set(ScooterCommands.catalog().map(\.key).filter { CapabilityResolver.decidePhoneTry($0, d, nil, nil).experimental })
                let android = Set(ModelRegistry.experimental(d))
                XCTAssertEqual(tries, android.subtracting(CapabilityResolver.neverTriedOnPhone), e.label)
                // The EU serial region holds kick-start to 3-5 km/h, so its try offers 0-3 (version 19).
                let lowStart: Set<String> = e.label == "UT5 MAX (EU)" ? ["start_speed"] : []
                XCTAssertEqual(tries, Set(["acceleration", "speed_limit", "dual_drive", "drive_speed_limit", "long_range_mode",
                                           "overspeed_control", "prompt_tone"]).union(lowStart), e.label)
                XCTAssertFalse(android.contains("maximum_speed"), "Android's UT5 MAX branch never offers top speed")
            }
            for f in ScooterCommands.catalog() where CapabilityResolver.decideVerify(f.key, d, nil, nil).support == .knownEncoding {
                XCTAssertTrue(ModelRegistry.testable.contains(f.key), "\(e.label) \(f.key)")
            }
        }
    }

    /// speed_limit's try offers Android's LIMIT_8_32 Lab copy only: Off or 8–32 km/h, never above, with Android's caution.
    /// Android's CapabilityResolverTest (council review 6251818003, F01): group S shows the Off a kept energy recovery try left
    /// without offering it, and its decision's offValue is that 0, so Clean's circle draws it off (on at Low–High).
    func testAKeptEnergyRecoveryOffDrawsCleansCircleOff() {
        var payload = CompatibilityReportTests.seededPayload(); payload[5] = 0
        let d = CapabilityResolver.decide("energy_recovery", CompatibilityReportTests.fixture, CompatibilityReportTests.status(payload),
                                          CompatibilityReportTests.runtime())
        XCTAssertTrue(d.available)
        XCTAssertEqual(d.current, 0)
        XCTAssertEqual(d.label(0), "Off")
        XCTAssertEqual(d.values, [30, 60, 90], "Off is never offered in Scooter settings")
        XCTAssertFalse(d.allows(0))
        XCTAssertEqual(d.offValue, 0)
        XCTAssertEqual(QuickActionLayout.setting(d.current, off: d.offValue, live: true).look, .off)
        for level in [30, 60, 90] { XCTAssertEqual(QuickActionLayout.setting(level, off: d.offValue, live: true).look, .on, "\(level)") }
        // A shown value not labelled Off (kick-start below 3 km/h) is never an Off.
        let start = CapabilityResolver.decide("start_speed", CompatibilityReportTests.fixture, CompatibilityReportTests.status(payload),
                                              CompatibilityReportTests.runtime())
        XCTAssertNil(start.offValue)
    }

    func testTheSpeedLimitTryOffersOffOrEightToThirtyTwo() {
        var seen = false
        for e in SimulatorModels.entries {
            let decision = CapabilityResolver.decidePhoneTry("speed_limit", e.descriptor, nil, nil)
            guard decision.experimental, let v = decision.variant else { continue }
            seen = true
            // The group models' Lab copy of the 8–32 km/h slider; a UT5 MAX's own catalogue row, also Lab, same values.
            let ut5 = ModelRegistry.resolve(e.descriptor).layer == .ut5Max
            XCTAssertEqual(v.id, ut5 ? "speed_limit.ut5" : "speed_limit.8_32.lab", e.label)
            XCTAssertTrue(v.lab, e.label)
            let offered = (0...60).filter(v.allows)
            XCTAssertEqual(offered, [0] + Array(8...32), e.label)
            XCTAssertEqual(ModelRegistry.experimentalCaution("speed_limit", 20), TextCatalog.string("controls_experimental_speed_limit"))
            XCTAssertNil(ModelRegistry.experimentalCaution("speed_limit", 0))
        }
        XCTAssertTrue(seen, "some simulated model offers the speed-limit try")
    }
}
