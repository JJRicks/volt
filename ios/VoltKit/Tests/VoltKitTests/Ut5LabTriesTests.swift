// The UT5 MAX's drive-mode speed limit and overspeed control as Experimental tries (owner, December 2026: the iPhone
// matches Android's UT5 MAX branch, ModelRegistry.experimentalRule). Exactly Android's keys, value sets, preconditions
// and readback; no other model, and top speed never. At protocol level against the simulated scooter (no radio, no
// real scooter); the EXPERIMENTAL plain-change gate is unchanged (refused unless simulating).
import XCTest
@testable import VoltKit

private final class Memory: TestJournalStorage {
    var text: String?
    func read() throws -> String? { text }
    func writeAtomic(_ text: String) throws { self.text = text }
}

final class Ut5LabTriesTests: XCTestCase {
    private final class Quiet: SessionDelegate {
        weak var panel: ControlPanel?
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { panel?.finished(outcome, session: session) }
    }

    private struct Rig {
        let clock: ManualScheduler, scooter: SimulatedScooter, session: Session, panel: ControlPanel, journal: TestJournal, quiet: Quiet
        func run(_ ms: Int64) { clock.advance(ms) }
        var changes: [MutationFrame] { scooter.changes }
        func inputs(_ units: String = "km") -> ExperimentalPage.Inputs { ExperimentalPage.Inputs(session: session, panel: panel, units: units) }
        func value(_ key: String) -> Int? { session.tryDecision(key).current }
    }

    /// A UT5 MAX, unlocked and parked, its drive-mode limit and overspeed control set as given.
    private func open(serial: String = "N2538000EU0000001", pid: String = "25382", driveLimit: Int = 0, overspeed: Int = 1,
                      simulated: Bool = false, storage: Memory = Memory()) -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: serial, scheduler: clock)
        if var status = scooter.replies[.vehicle] {
            status[3] = 0
            status[ScooterCommands.find("drive_speed_limit").payloadOffset + 1] = UInt8(driveLimit == 0 ? 0 : driveLimit | 128)
            let osc = ScooterCommands.find("overspeed_control")
            let at = osc.payloadOffset + 1
            status[at] = UInt8((Int(status[at]) & ~osc.readbackMask) | ((overspeed << osc.readbackShift) & osc.readbackMask))
            scooter.replies[.vehicle] = status
        }
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: pid, link: scooter, scheduler: clock)
        let journal = TestJournal(storage)
        session.testJournal = journal
        session.profileId = "profile-A"
        session.simulated = simulated
        let quiet = Quiet()
        session.delegate = quiet
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
        let panel = ControlPanel()
        panel.attach(session)
        quiet.panel = panel
        return Rig(clock: clock, scooter: scooter, session: session, panel: panel, journal: journal, quiet: quiet)
    }

    private static let us = SimulatedScooter.defaultSerial

    // MARK: Android's lists

    /// Android: ScooterCommands.experimental (ScooterCommands.java:46-50) and the UT5 MAX branch of
    /// ModelRegistry.experimentalRule (ModelRegistry.java:745-765, line 751). Top speed is in neither.
    func testTheUt5MaxTriesTheTwoControlsInBothRegionsAndNeverTopSpeed() {
        for serial in ["N2538000EU0000001", Self.us] {
            let rig = open(serial: serial)
            let d = rig.session.descriptor
            XCTAssertEqual(ModelRegistry.resolve(d).layer, .ut5Max)
            for key in ["drive_speed_limit", "overspeed_control"] {
                XCTAssertTrue(ModelRegistry.experimental(d).contains(key), "\(serial) \(key): Android's list")
                XCTAssertFalse(CapabilityResolver.refusedOnPhone(key, d), "\(serial) \(key)")
                let decision = rig.session.tryDecision(key)
                XCTAssertTrue(decision.experimental, "\(serial) \(key)")
                XCTAssertTrue(decision.available, "\(serial) \(key) \(decision.reason)")
                XCTAssertTrue(ExperimentalPage.sheetOpens(rig.inputs(), key), "\(serial) \(key)")
            }
            XCTAssertFalse(ModelRegistry.experimental(d).contains("maximum_speed"))
            XCTAssertFalse(rig.session.tryDecision("maximum_speed").available)
            XCTAssertTrue(CapabilityResolver.refusedOnPhone("maximum_speed", d))
        }
    }

    // MARK: value sets, pinned in km/h and mph

    /// drive_speed_limit: Android's slider 0–20 km/h step 1 with 1–4 refused (ScooterCommands.java:86, 158-159), so Off or
    /// 5–20 km/h; no regional cap in Android's UT5 MAX branch. Never above 20, in either unit.
    func testTheDriveModeLimitOffersOffOrFiveToTwentyInBothUnits() throws {
        let rig = open()
        let f = ScooterCommands.find("drive_speed_limit")
        XCTAssertEqual(f.min, 0)
        XCTAssertEqual(f.max, 20)
        XCTAssertEqual((0...40).filter(f.allows), [0] + Array(5...20))
        for serial in ["N2538000EU0000001", Self.us] {
            let r = serial == Self.us ? open(serial: serial) : rig
            for units in ["km", "mi"] {
                let sheet = try XCTUnwrap(ExperimentalPage.sheet(r.inputs(units), "drive_speed_limit", selected: nil), units)
                XCTAssertTrue(sheet.sliding)
                XCTAssertEqual(sheet.range, [0] + Array(5...20), "\(serial) \(units)")
                let d = r.session.tryDecision("drive_speed_limit")
                for v in sheet.range {
                    XCTAssertEqual(ExperimentalPage.value("drive_speed_limit", d, v, units: units),
                                   OptionText.shown(DisplayUnits.featureValueText(f, v, units: units)), "\(units) \(v)")
                }
                XCTAssertEqual(ExperimentalPage.value("drive_speed_limit", d, 20, units: "km"), "20 km/h")
                XCTAssertEqual(ExperimentalPage.value("drive_speed_limit", d, 20, units: "mi"), DisplayUnits.featureValueText(f, 20, units: "mi"))
                // Android's experimentalCaution has no case for it: no caution line.
                for v in [5, 20] {
                    let s = try XCTUnwrap(ExperimentalPage.sheet(r.inputs(units), "drive_speed_limit", selected: v))
                    XCTAssertTrue(s.goEnabled, "\(units) \(v)")
                    XCTAssertNil(s.caution, "\(units) \(v)")
                }
                for outside in [1, 4, 21, 25, 32] {
                    let s = try XCTUnwrap(ExperimentalPage.sheet(r.inputs(units), "drive_speed_limit", selected: outside))
                    XCTAssertFalse(s.goEnabled, "\(units) \(outside)")
                }
            }
            for outside in [-1, 1, 2, 3, 4, 21, 25, 32, 127] {
                XCTAssertFalse(r.session.startTry("drive_speed_limit", to: outside, wallMs: 1_000_000), "\(outside)")
                XCTAssertFalse(r.panel.tryValue("drive_speed_limit", to: outside, wallMs: 1_000_000), "\(outside)")
            }
            XCTAssertNil(r.session.test)
            XCTAssertTrue(r.changes.isEmpty, serial)
        }
    }

    /// overspeed_control: Android's toggle, 0x82 at status offset 39 (ScooterCommands.java:178): Off or On, nothing else.
    func testOverspeedControlOffersOffOrOnOnly() throws {
        let rig = open(overspeed: 1)
        let f = ScooterCommands.find("overspeed_control")
        XCTAssertEqual(f.cmd, 0x82)
        XCTAssertEqual(f.payloadOffset, 39)
        XCTAssertEqual((-2...40).filter(f.allows), [0, 1])
        for units in ["km", "mi"] {
            let sheet = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(units), "overspeed_control", selected: nil))
            XCTAssertFalse(sheet.sliding)
            XCTAssertEqual(sheet.options.map(\.value), [0, 1], units)
            XCTAssertEqual(sheet.options.first { $0.isNow }?.value, 1)
            XCTAssertEqual(sheet.selected, 0, "the default pick is the value other than the current one")
            XCTAssertNil(sheet.caution)
        }
        for outside in [-1, 2, 3, 255] {
            XCTAssertFalse(rig.session.startTry("overspeed_control", to: outside, wallMs: 1_000_000), "\(outside)")
        }
        XCTAssertFalse(rig.session.startTry("overspeed_control", to: 1, wallMs: 1_000_000), "already set")
        XCTAssertTrue(rig.changes.isEmpty)
    }

    // MARK: a try and Set back, read back

    func testADriveModeLimitTryWritesOnceReadsBackAndSetBackRestoresOff() throws {
        let rig = open(driveLimit: 0)
        XCTAssertEqual(rig.value("drive_speed_limit"), 0)
        XCTAssertTrue(rig.session.startTry("drive_speed_limit", to: 12, wallMs: 1_000_000))
        rig.run(1_000)
        let test = try XCTUnwrap(rig.session.test)
        XCTAssertEqual(test.outcomes, [.settingConfirmed], test.note.english)
        XCTAssertEqual(rig.changes.count, 1)
        let write = try XCTUnwrap(rig.changes.first)
        XCTAssertEqual(write.request.origin, .guidedTest)
        XCTAssertEqual(write.request.value, 12)
        // Android's builder (ScooterCommands.java:242): 0x6e [selector 3, km/h | 128].
        let expected: [UInt8] = [0x6e, write.bytes[4], 3, 12 | 128]
        XCTAssertEqual(Array(write.bytes[3...6]), expected)
        // Android's readback (ScooterCommands.java:104): offset 42, (raw & 128) == 0 ? 0 : raw & 127.
        XCTAssertEqual(rig.value("drive_speed_limit"), 12)
        let entry = try XCTUnwrap(rig.journal.latestTry("profile-A", "drive_speed_limit"))
        XCTAssertEqual(entry.baseline, 0)
        XCTAssertEqual(entry.target, 12)
        rig.session.testEffect(true)
        rig.session.closeTest()
        XCTAssertEqual(rig.session.setBackValue("drive_speed_limit"), 0)
        XCTAssertTrue(rig.session.setBack("drive_speed_limit", wallMs: 1_005_000))
        rig.run(1_000)
        XCTAssertEqual(rig.changes.count, 2)
        XCTAssertEqual(rig.changes.last?.request.origin, .guidedRestore)
        XCTAssertEqual(rig.changes.last?.request.value, 0, "the exact value before the try: Off")
        let off: [UInt8] = [3, 0]
        XCTAssertEqual(Array(try XCTUnwrap(rig.changes.last).bytes[5...6]), off)
        XCTAssertEqual(rig.value("drive_speed_limit"), 0)
        XCTAssertEqual(rig.session.test?.outcomes.last, .restorationConfirmed)
    }

    func testAnOverspeedControlTryReadsBackAndSetBackRestoresOn() throws {
        let rig = open(overspeed: 1)
        XCTAssertEqual(rig.value("overspeed_control"), 1)
        XCTAssertTrue(rig.session.startTry("overspeed_control", to: 0, wallMs: 1_000_000))
        rig.run(1_000)
        XCTAssertEqual(rig.session.test?.outcomes, [.settingConfirmed])
        XCTAssertEqual(rig.changes.count, 1)
        XCTAssertEqual(rig.changes.first?.request.origin, .guidedTest)
        XCTAssertEqual(rig.changes.first?.request.value, 0)
        XCTAssertEqual(rig.value("overspeed_control"), 0)
        rig.session.testEffect(nil)
        rig.session.closeTest()
        XCTAssertTrue(rig.session.setBack("overspeed_control", wallMs: 1_005_000))
        rig.run(1_000)
        XCTAssertEqual(rig.changes.last?.request.origin, .guidedRestore)
        XCTAssertEqual(rig.changes.last?.request.value, 1)
        XCTAssertEqual(rig.value("overspeed_control"), 1)
    }

    /// On the simulator a try is a plain Experimental change (the EXPERIMENTAL gate admits it only while simulating) and
    /// Set back restores the first value; on a scooter a plain Experimental change stays refused.
    func testTheExperimentalGateIsUnchanged() throws {
        let scooter = open(driveLimit: 10)
        guard case .refused = scooter.session.change("drive_speed_limit", to: 15, origin: .experimental) else {
            return XCTFail("admitted on a scooter")
        }
        guard case .refused = scooter.session.change("overspeed_control", to: 0, origin: .experimental) else {
            return XCTFail("admitted on a scooter")
        }
        scooter.run(1_000)
        XCTAssertTrue(scooter.changes.isEmpty)
        let sim = open(driveLimit: 10, simulated: true)
        XCTAssertTrue(sim.panel.tryValue("drive_speed_limit", to: 20, wallMs: 1_000_000))
        sim.run(1_000)
        XCTAssertEqual(sim.changes.last?.request.origin, .experimental)
        XCTAssertEqual(sim.value("drive_speed_limit"), 20)
        XCTAssertEqual(sim.panel.setBackValue("drive_speed_limit"), 10)
        XCTAssertTrue(sim.panel.setBack("drive_speed_limit", wallMs: 1_004_000))
        sim.run(1_000)
        XCTAssertEqual(sim.value("drive_speed_limit"), 10)
        XCTAssertFalse(sim.panel.tryValue("drive_speed_limit", to: 25, wallMs: 1_006_000))
        XCTAssertFalse(sim.panel.tryValue("drive_speed_limit", to: 3, wallMs: 1_006_000))
        XCTAssertEqual(sim.changes.count, 2)
    }

    // MARK: an interrupted try, reviewed and set back to its exact baseline (#894 r1)

    /// Each control's try cut off after the scooter applied it (no answer, then the link drops) is left unfinished; on
    /// the next connection the review offers Restore to the journalled baseline, which writes exactly that value once
    /// through GUIDED_RESTORE and reads it back.
    func testAnInterruptedTryOfEachControlIsReviewedAndRestoredToItsExactBaseline() throws {
        for (key, baseline, target) in [("drive_speed_limit", 0, 12), ("drive_speed_limit", 15, 5), ("overspeed_control", 1, 0),
                                         ("overspeed_control", 0, 1)] {
            let storage = Memory()
            let first = key == "drive_speed_limit" ? open(driveLimit: baseline, storage: storage) : open(overspeed: baseline, storage: storage)
            first.scooter.acknowledgesChanges = false
            XCTAssertTrue(first.session.startTry(key, to: target, wallMs: 1_000_000), "\(key) \(baseline)→\(target)")
            first.run(300)
            XCTAssertEqual(first.changes.count, 1)
            first.session.linkLost()
            let entry = try XCTUnwrap(first.journal.latestTry("profile-A", key))
            XCTAssertFalse(entry.resolved)
            XCTAssertEqual(Int(entry.baseline), baseline)
            // Reconnected: the scooter still holds the value tried.
            let rig = key == "drive_speed_limit" ? open(driveLimit: target, storage: storage) : open(overspeed: target, storage: storage)
            let review = try XCTUnwrap(rig.session.reviewTest(entry.testId))
            XCTAssertEqual(review.state, .restoreNeeded, "\(key) \(review.message.english)")
            XCTAssertTrue(review.restorable)
            let inputs = TestReviewPage.Inputs(journal: rig.journal, profileId: "profile-A", savedProfiles: ["profile-A"], session: rig.session)
            let card = try XCTUnwrap(TestReviewPage.screen(inputs, recovery: true, parked: false).cards.first)
            XCTAssertEqual(card.actions.map(\.kind), [.restore, .keep, .dismiss])
            let v = try XCTUnwrap(rig.session.tryDecision(key).variant)
            XCTAssertEqual(card.actions[0].title, TextCatalog.string("compat_restore_to", v.text(baseline)))
            XCTAssertTrue(card.actions[0].enabled)
            XCTAssertTrue(rig.session.restoreTest(entry.testId, wallMs: 1_100_000))
            rig.run(1_000)
            XCTAssertEqual(rig.changes.count, 1, key)
            XCTAssertEqual(rig.changes.first?.request.origin, .guidedRestore)
            XCTAssertEqual(rig.changes.first?.request.value, baseline, "exactly the journalled baseline")
            XCTAssertEqual(rig.value(key), baseline)
            XCTAssertEqual(rig.journal.find(entry.testId)?.restoration, TestJournal.confirmed)
            rig.run(10_000)
            XCTAssertEqual(rig.changes.count, 1, "nothing more written by itself")
        }
    }

    // MARK: Android's preconditions: parked with a motion report, the owner, unlocked, no scooter warning

    func testEachPreconditionRefusesTheTryAndNothingIsWritten() {
        let rig = open()
        let d = rig.session.descriptor
        for key in ["drive_speed_limit", "overspeed_control"] {
            let target = key == "drive_speed_limit" ? 10 : 0
            let base = rig.session.runtime(for: key)
            XCTAssertTrue(CapabilityResolver.decidePhoneTry(key, d, rig.session.status, base).available, key)
            var moving = base; moving.stationary = false
            var unseen = base; unseen.motionSeen = false; unseen.stationary = false
            var warning = base; warning.warningActive = true
            var guest = base; guest.owner = false
            for (rt, reason) in [(moving, CapabilityResolver.Reason.moving), (unseen, .noMotionReport), (warning, .warningActive),
                                 (guest, .ownerOnly)] {
                let decision = CapabilityResolver.decidePhoneTry(key, d, rig.session.status, rt)
                XCTAssertFalse(decision.available, "\(key) \(reason)")
                XCTAssertEqual(decision.reason, reason, key)
                for origin in [MutationGate.Origin.guidedTest, .guidedRestore, .experimental] {
                    guard case .refused = ControlWriter.admit(key, target, origin: origin, descriptor: d, status: rig.session.status, runtime: rt) else {
                        return XCTFail("\(key) \(reason) \(origin) admitted")
                    }
                }
            }
        }
        // Locked: the scooter reports it, and the try waits for the unlock.
        var status = rig.scooter.replies[.vehicle]!
        status[3] = 1
        rig.scooter.replies[.vehicle] = status
        rig.run(6_000)
        rig.scooter.push(0x92, [0, 0, 0, 0, 0])
        rig.run(100)
        for key in ["drive_speed_limit", "overspeed_control"] {
            XCTAssertEqual(rig.session.tryDecision(key).reason, .locked, key)
            XCTAssertFalse(rig.session.startTry(key, to: key == "drive_speed_limit" ? 10 : 0, wallMs: 1_010_000), key)
        }
        XCTAssertTrue(rig.changes.isEmpty)
    }

    // MARK: every other model refuses

    func testEveryOtherModelRefusesBothControlsEverywhere() {
        var others = 0
        for e in SimulatorModels.entries where ModelRegistry.resolve(e.descriptor).layer != .ut5Max {
            others += 1
            let d = e.descriptor
            for key in CapabilityResolver.ut5MaxOnlyTries {
                XCTAssertTrue(CapabilityResolver.refusedOnPhone(key, d), "\(e.label) \(key)")
                XCTAssertFalse(ModelRegistry.experimental(d).contains(key), "\(e.label) \(key): Android doesn't offer it either")
                XCTAssertFalse(CapabilityResolver.decidePhoneTry(key, d, nil, nil).experimental, "\(e.label) \(key)")
                XCTAssertFalse(CapabilityResolver.decideVerify(key, d, nil, nil).support == .knownEncoding && ModelRegistry.testable.contains(key),
                               "\(e.label) \(key)")
                var rt = CapabilityResolver.Runtime()
                rt.simulation = true; rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true
                for origin in [MutationGate.Origin.guidedTest, .guidedRestore, .experimental] {
                    for value in [0, 1, 5, 10, 20] {
                        guard case .refused = ControlWriter.admit(key, value, origin: origin, descriptor: d, status: .empty, runtime: rt) else {
                            return XCTFail("\(e.label) \(key) \(value) \(origin) admitted")
                        }
                    }
                }
                XCTAssertNotEqual(ControlPanel.placement(key, d, topSpeed: ControlsPages.topSpeedCard(d), lab: ModelRegistry.experimental(d))?.placement,
                                  .experimental, "\(e.label) \(key)")
            }
        }
        XCTAssertGreaterThan(others, 0)
    }

    /// A simulated session answering as each other model (SimulationScene's model) refuses both tries at the session,
    /// the panel and the page too, and writes nothing.
    func testEveryOtherModelsSimulatedSessionRefusesTheTries() {
        var others = 0
        for e in SimulatorModels.entries where ModelRegistry.resolve(e.descriptor).layer != .ut5Max {
            others += 1
            let clock = ManualScheduler()
            let scene = SimulationScene(scheduler: clock, charge: .start, model: e)
            let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: scene.advertisedPid,
                                  link: scene.scooter, scheduler: clock)
            session.testJournal = TestJournal(Memory())
            session.profileId = "profile-A"
            session.simulated = true
            let panel = ControlPanel()
            panel.attach(session)
            let quiet = Quiet()
            quiet.panel = panel
            session.delegate = quiet
            scene.scooter.session = session
            session.linkReady()
            for _ in 0..<3 { scene.step(); clock.advance(1_000) }
            XCTAssertEqual(session.state, .ready, e.label)
            XCTAssertNotEqual(ModelRegistry.resolve(session.descriptor).layer, .ut5Max, e.label)
            let before = scene.scooter.changes.count
            for key in ["drive_speed_limit", "overspeed_control"] {
                let value = key == "drive_speed_limit" ? 10 : 0
                XCTAssertFalse(session.tryDecision(key).available, "\(e.label) \(key)")
                XCTAssertFalse(session.startTry(key, to: value, wallMs: 1_000_000), "\(e.label) \(key)")
                XCTAssertFalse(panel.tryValue(key, to: value, wallMs: 1_000_000), "\(e.label) \(key)")
                XCTAssertFalse(ExperimentalPage.sheetOpens(ExperimentalPage.Inputs(session: session, panel: panel, units: "km"), key),
                               "\(e.label) \(key)")
            }
            for _ in 0..<2 { scene.step(); clock.advance(1_000) }
            XCTAssertEqual(scene.scooter.changes.count, before, e.label)
        }
        XCTAssertGreaterThan(others, 0)
    }
}
