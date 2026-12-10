// Service › Experimental controls as the page draws it (ExperimentalPage), on the simulated scooter at protocol level
// and on a test session (no radio, no real scooter): which controls are listed, the held notice, each row's status,
// value and action, the try sheet's values and cautions, and the never-tried controls left out everywhere.
import XCTest
@testable import VoltKit

private final class Memory: TestJournalStorage {
    var text: String?
    func read() throws -> String? { text }
    func writeAtomic(_ text: String) throws { self.text = text }
}

final class ExperimentalPageTests: XCTestCase {
    private final class Quiet: SessionDelegate {
        var notices: [String] = []
        var finished: [(ChangeOutcome, MutationGate.Origin)] = []
        weak var panel: ControlPanel?
        func sessionStateChanged(_ session: Session) {}
        func sessionNotice(_ session: Session, _ text: String) { notices.append(text) }
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) {
            finished.append((outcome, session.finishingOrigin ?? .user))
            panel?.finished(outcome, session: session)
        }
    }

    private struct Rig {
        let clock: ManualScheduler, scooter: SimulatedScooter, session: Session, panel: ControlPanel, journal: TestJournal, quiet: Quiet
        func run(_ ms: Int64) { clock.advance(ms) }
        func inputs(_ units: String = "km") -> ExperimentalPage.Inputs { ExperimentalPage.Inputs(session: session, panel: panel, units: units) }
    }

    /// A UT5 MAX (EU serial: kick-start held to 3–5 km/h, so its try offers 0–3), unlocked, parked, kick-start 3.
    private func open(serial: String = "N2538000EU0000001", pid: String = "25382", simulated: Bool = false) -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: serial, scheduler: clock)
        if var status = scooter.replies[.vehicle] {
            status[3] = 0
            status[ScooterCommands.find("start_speed").payloadOffset + 1] = 3
            scooter.replies[.vehicle] = status
        }
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: pid, link: scooter, scheduler: clock)
        let journal = TestJournal(Memory())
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

    private func row(_ page: ExperimentalPage.Page, _ key: String) -> ExperimentalPage.Row? { page.tryRows.first { $0.key == key } }

    // MARK: the page

    func testTheUt5MaxListsAndroidsTriesLessTheNeverTriedOnes() {
        let rig = open()
        let page = ExperimentalPage.page(rig.inputs())
        let keys = Set(page.tryRows.map(\.key) + page.absentRows.map(\.key))
        XCTAssertEqual(keys, Set(ModelRegistry.experimental(rig.session.descriptor)).subtracting(CapabilityResolver.neverTriedOnPhone))
        XCTAssertTrue(keys.contains("start_speed"))
        for key in CapabilityResolver.neverTriedOnPhone { XCTAssertFalse(keys.contains(key), key) }
        XCTAssertEqual(page.title, TextCatalog.string("more_lab_untested"))
        XCTAssertEqual(page.intro, TextCatalog.string("more_lab_intro_untested", TextCatalog.string("more_lab_model_named", "UT5 MAX")))
        XCTAssertFalse(page.connect)
        XCTAssertNil(page.notice, "parked, unlocked, fresh: nothing holds the rows")
        XCTAssertEqual(page.footer, TextCatalog.string("more_lab_foot_elsewhere") + TextCatalog.string("more_lab_kept"))
    }

    func testAnUntriedRowSaysNotTriedYetWithItsValueAndATry() throws {
        let rig = open()
        let r = try XCTUnwrap(row(ExperimentalPage.page(rig.inputs()), "start_speed"))
        XCTAssertEqual(r.status, ExperimentalPage.Status(rungs: [TextCatalog.string("more_lab_status_not_tried"), ""], tone: .muted, filled: false, quiet: true))
        XCTAssertEqual(r.now, TextCatalog.string("more_lab_now", "3 km/h"))
        XCTAssertEqual(r.action, .tryIt)
        XCTAssertTrue(r.actionEnabled)
        XCTAssertEqual(r.actionSpoken, TextCatalog.string("more_lab_try_row", r.label.lowercased()))
    }

    /// #981: the spoken action names the control as a sentence holds it (Feature.inSentence): lower-cased in English only.
    func testTheSpokenActionKeepsTheLabelsCaseOutsideEnglish() throws {
        let rig = open()
        try TextCatalog.withLanguage("de") {
            let r = try XCTUnwrap(row(ExperimentalPage.page(rig.inputs()), "start_speed"))
            XCTAssertEqual(r.actionSpoken, TextCatalog.string("more_lab_try_row", r.label))
            XCTAssertNotEqual(r.label, r.label.lowercased(), "fixture: a label with a capital")
        }
    }

    func testOneNoticeHoldsEveryRowAndRowsDontRepeatIt() throws {
        let rig = open()
        var status = rig.scooter.replies[.vehicle]!
        status[3] = 1 // locked
        rig.scooter.replies[.vehicle] = status
        rig.run(3_000)
        let page = ExperimentalPage.page(rig.inputs())
        let notice = try XCTUnwrap(page.notice)
        XCTAssertTrue(ExperimentalPage.held.contains { ExperimentalPage.heldWords($0) == notice }, notice)
        let r = try XCTUnwrap(row(page, "start_speed"))
        XCTAssertFalse(r.actionEnabled)
        XCTAssertFalse(r.now?.contains(notice) ?? false, "the held reason is said once, on the page")
    }

    func testDisconnectedTheConnectButtonShowsNotTheNotice() {
        let page = ExperimentalPage.page(ExperimentalPage.Inputs(session: nil, panel: ControlPanel(), units: "km"))
        XCTAssertTrue(page.connect)
        XCTAssertNil(page.notice)
        XCTAssertTrue(page.tryRows.isEmpty)
        // With no saved scooter there is no model to name: no Help verify, main's Connect state (#908 r1 F03). The shared
        // layer would list display units (ModelRegistry.verifiable(nil)), which no owner's model is known to need.
        XCTAssertEqual(ModelRegistry.verifiable(nil), ["display_units"])
        XCTAssertTrue(page.verifyRows.isEmpty)
        XCTAssertEqual(page.title, TextCatalog.string("more_lab_nothing"))
        XCTAssertEqual(page.intro, TextCatalog.string("more_lab_empty_connect"))
    }

    /// #908 r2 F03: a saved scooter with no identity yet (no serial, no Model ID) is no model to name either: disconnected,
    /// no Help verify and main's Connect state, as with no scooter. Connected, the session's own rules apply.
    func testDisconnectedASavedScooterWithNoIdentityHasNoHelpVerify() {
        let blank = DeviceDescriptor.of(serial: "", advertisedPid: "", advertisedWallMs: 0)
        XCTAssertEqual(blank.pidSource, .none)
        XCTAssertEqual(ModelRegistry.verifiable(blank), ["display_units"], "the shared layer would list it")
        let offline = ExperimentalPage.Inputs.Offline(descriptor: blank, journal: nil, profileId: nil)
        let page = ExperimentalPage.page(ExperimentalPage.Inputs(session: nil, panel: ControlPanel(), units: "km", offline: offline))
        XCTAssertTrue(page.connect)
        XCTAssertTrue(page.verifyRows.isEmpty)
        XCTAssertTrue(page.tryRows.isEmpty)
        XCTAssertEqual(page.title, TextCatalog.string("more_lab_nothing"))
        XCTAssertEqual(page.intro, TextCatalog.string("more_lab_empty_connect"))
    }

    /// #908 r1 F03: disconnected, the saved scooter's model decides the page (BleController.descriptor offline is the
    /// profile's, java:535-544): a saved UT5 MAX lists its own tries and, display units being verified there, no Help
    /// verify; nothing is usable until it connects.
    func testDisconnectedTheSavedScootersModelDecidesThePage() throws {
        let ut5 = DeviceDescriptor.of(serial: "N2538000EU0000001", advertisedPid: "25382", advertisedWallMs: 1)
        let offline = ExperimentalPage.Inputs.Offline(descriptor: ut5, journal: nil, profileId: nil)
        let page = ExperimentalPage.page(ExperimentalPage.Inputs(session: nil, panel: ControlPanel(), units: "km", offline: offline))
        XCTAssertTrue(page.connect)
        XCTAssertNil(page.notice)
        XCTAssertFalse(ModelRegistry.verifiable(ut5).contains("display_units"))
        XCTAssertFalse(page.verifyRows.contains { $0.key == "display_units" })
        XCTAssertEqual(page.tryRows.map(\.key), ModelRegistry.experimental(ut5).filter {
            CapabilityResolver.decidePhoneTry($0, ut5, nil, nil).experimental
        })
        XCTAssertFalse(page.tryRows.isEmpty)
        XCTAssertFalse(page.tryRows.contains { $0.actionEnabled })
        XCTAssertEqual(page.title, TextCatalog.string("more_lab_untested"))
        XCTAssertEqual(page.intro, TextCatalog.string("more_lab_intro_untested", ExperimentalPage.modelWords(ut5)))
    }

    func testAKeptTryShowsItsResultAndSetBack() throws {
        let rig = open()
        XCTAssertTrue(rig.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(1_000)
        // While it asks, the row says so and its action waits.
        var r = try XCTUnwrap(row(ExperimentalPage.page(rig.inputs()), "start_speed"))
        XCTAssertEqual(r.status?.rungs.first, TextCatalog.string("more_lab_status_ask"))
        let asking = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(), "start_speed", selected: nil))
        XCTAssertEqual(asking.question, TextCatalog.string("more_lab_did_you_see"))
        XCTAssertFalse(asking.controls)
        rig.session.testEffect(true)
        rig.session.closeTest()
        r = try XCTUnwrap(row(ExperimentalPage.page(rig.inputs()), "start_speed"))
        XCTAssertEqual(r.status, ExperimentalPage.Status(rungs: [TextCatalog.string("more_lab_status_worked"), TextCatalog.string("more_lab_status_worked_short")],
                                                        tone: .ok, filled: true, quiet: false))
        XCTAssertEqual(r.now, TextCatalog.string("more_lab_now_was", "1 km/h", "3 km/h"))
        XCTAssertEqual(r.action, .setBack)
        XCTAssertEqual(r.actionSpoken, TextCatalog.string("more_lab_set_back_row", r.label.lowercased(), "3 km/h"))
        let sheet = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(), "start_speed", selected: nil))
        XCTAssertTrue(sheet.backShown)
        XCTAssertEqual(sheet.backTitle, TextCatalog.string("more_lab_set_back_to", "3 km/h"))
    }

    /// MoreScreen.java:2775-2776: a resolved Worked-here try of energy recovery adds "accepted, but some models ride the
    /// same" under the result; no other result or control does, nor an unresolved try or the simulator.
    func testEnergyRecoveryWorkedHereSaysAcceptedOnly() throws {
        let rig = open()
        // The UT5 MAX's kick-start decision stands in for any knownEncoding control, so the sheet opens for each key.
        let decision = rig.session.tryDecision("start_speed")
        func sheet(_ key: String, _ outcome: String, resolved: Bool = true, simulated: Bool = false) throws -> ExperimentalPage.Sheet {
            var entry = TestJournal.Entry()
            entry.feature = key; entry.outcomes = [outcome]; entry.resolved = resolved
            let inputs = ExperimentalPage.Inputs(descriptor: rig.session.descriptor, ready: true, disconnected: false, simulated: simulated, units: "km",
                                                 decision: { _ in decision }, latestTry: { $0 == key ? entry : nil })
            return try XCTUnwrap(ExperimentalPage.sheet(inputs, key, selected: nil))
        }
        XCTAssertTrue(try sheet("energy_recovery", "setting_confirmed").acceptedNote)
        XCTAssertFalse(try sheet("energy_recovery", "setting_confirmed").refusedNote)
        XCTAssertFalse(try sheet("energy_recovery", "setting_confirmed", simulated: true).acceptedNote, "the simulator has no tries")
        XCTAssertFalse(try sheet("energy_recovery", "setting_confirmed", resolved: false).acceptedNote, "an unfinished try")
        XCTAssertFalse(try sheet("energy_recovery", "readback_unchanged_3").acceptedNote)
        XCTAssertFalse(try sheet("energy_recovery", "rejected_1").acceptedNote)
        XCTAssertTrue(try sheet("energy_recovery", "rejected_1").refusedNote)
        XCTAssertFalse(try sheet("start_speed", "setting_confirmed").acceptedNote, "only energy recovery rides the same")
        XCTAssertTrue(CompatibilityReport.acceptedOnly("energy_recovery", "worked_here"))
        XCTAssertFalse(CompatibilityReport.acceptedOnly("energy_recovery", "unconfirmed"))
    }

    func testAnUnfinishedTryShowsUnfinishedAndItsActionOpensTheReview() throws {
        let rig = open()
        rig.scooter.acknowledgesChanges = false
        XCTAssertTrue(rig.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(300)
        rig.session.linkLost()
        let next = open()
        // The same journal, a new connection (the try didn't finish).
        let inputs = ExperimentalPage.Inputs(descriptor: next.session.descriptor, ready: true, disconnected: false, simulated: false, units: "km",
                                             decision: { next.session.tryDecision($0) }, latestTry: { rig.journal.latestTry("profile-A", $0) })
        let r = try XCTUnwrap(ExperimentalPage.page(inputs).tryRows.first { $0.key == "start_speed" })
        XCTAssertEqual(r.status?.rungs.first, TextCatalog.string("more_lab_status_unfinished"))
        XCTAssertEqual(r.action, .review)
        XCTAssertTrue(r.actionEnabled, "Review always opens the review (MoreScreen.java:2241)")
        let sheet = try XCTUnwrap(ExperimentalPage.sheet(inputs, "start_speed", selected: nil))
        XCTAssertTrue(sheet.unfinished)
        XCTAssertFalse(sheet.controls)
    }

    func testTheSimulatorSaysSimulatedChangeAndSetsBackToTheFirstValue() throws {
        let rig = open(simulated: true)
        XCTAssertTrue(rig.panel.tryValue("start_speed", to: 0, wallMs: 1_000_000))
        rig.run(1_000)
        let r = try XCTUnwrap(row(ExperimentalPage.page(rig.inputs()), "start_speed"))
        XCTAssertEqual(r.status?.rungs.first, TextCatalog.string("more_lab_status_simulated"))
        XCTAssertEqual(r.now, TextCatalog.string("more_lab_now_was", TextCatalog.string("more_lab_standing_start"), "3 km/h"))
        XCTAssertEqual(r.action, .setBack)
        XCTAssertNil(rig.journal.latestTry("profile-A", "start_speed"), "nothing journalled on the simulator")
    }

    // MARK: the try sheet

    func testTheKickStartSheetOffersTheTrysValuesWithItsCautions() throws {
        let rig = open()
        let sheet = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(), "start_speed", selected: nil))
        XCTAssertFalse(sheet.sliding)
        XCTAssertEqual(sheet.options.map(\.value), [0, 1, 2, 3])
        XCTAssertEqual(sheet.options.first?.label, TextCatalog.string("more_lab_standing_start"))
        XCTAssertEqual(sheet.options.filter(\.isNow).map(\.value), [3])
        XCTAssertEqual(sheet.selected, 0, "the first value other than the current one")
        XCTAssertEqual(sheet.goTitle, TextCatalog.string("more_lab_try_value", TextCatalog.string("more_lab_standing_start")))
        XCTAssertTrue(sheet.goEnabled)
        XCTAssertEqual(sheet.caution, ModelRegistry.experimentalCaution("start_speed", 0, rig.session.descriptor))
        XCTAssertNotNil(sheet.caution)
        XCTAssertEqual(sheet.why, TextCatalog.string("more_lab_why_region_start"))
        XCTAssertEqual(sheet.cautionTitle, TextCatalog.string("more_lab_sheet_untested", TextCatalog.string("more_lab_model_named", "UT5 MAX")))
        let current = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(), "start_speed", selected: 3))
        XCTAssertEqual(current.goTitle, TextCatalog.string("more_lab_already", "3 km/h"))
        XCTAssertFalse(current.goEnabled)
        XCTAssertNil(current.caution)
    }

    /// speed_limit's try offers exactly Off or 8–32 km/h, never above, in km/h and converted in mph, with Android's caution.
    func testTheSpeedLimitSliderOffersOffOrEightToThirtyTwoInBothUnits() throws {
        let rig = open(serial: SimulatedScooter.defaultSerial)
        for units in ["km", "mi"] {
            let sheet = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(units), "speed_limit", selected: nil), units)
            XCTAssertTrue(sheet.sliding)
            XCTAssertEqual(sheet.range, [0] + Array(8...32), units)
            let d = rig.session.tryDecision("speed_limit")
            let f = ScooterCommands.find("speed_limit")
            for v in sheet.range {
                XCTAssertEqual(ExperimentalPage.value("speed_limit", d, v, units: units),
                               OptionText.shown(DisplayUnits.featureValueText(f, v, units: units)), "\(units) \(v)")
            }
            XCTAssertEqual(ExperimentalPage.value("speed_limit", d, 32, units: "km"), "32 km/h")
            XCTAssertEqual(ExperimentalPage.value("speed_limit", d, 32, units: "mi"), DisplayUnits.featureValueText(f, 32, units: "mi"))
            // A pick outside the range is never offered or sent.
            for outside in [1, 7, 33, 40, 50] {
                let s = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(units), "speed_limit", selected: outside))
                XCTAssertFalse(s.goEnabled, "\(units) \(outside)")
            }
            let twenty = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(units), "speed_limit", selected: 20))
            XCTAssertEqual(twenty.caution, TextCatalog.string("controls_experimental_speed_limit"))
        }
    }

    func testANeverTriedControlHasNoSheetRowTileOrSearchEntry() {
        let rig = open()
        let d = rig.session.descriptor
        for key in CapabilityResolver.neverTriedOnPhone {
            XCTAssertNil(ExperimentalPage.sheet(rig.inputs(), key, selected: nil), key)
            XCTAssertFalse(ExperimentalPage.sheetOpens(rig.inputs(), key), key)
            XCTAssertNotEqual(ControlPanel.placement(key, d, topSpeed: ControlsPages.topSpeedCard(d), lab: ModelRegistry.experimental(d))?.placement,
                              .experimental, key)
            XCTAssertFalse(ControlPanel.experimentalKeys(d).contains(key), key)
        }
        // Android's UT5 MAX tries drive_speed_limit and overspeed_control, and so does the iPhone (owner, December 2026).
        XCTAssertFalse(ControlPanel.triedOnAndroidOnly("drive_speed_limit", d))
        XCTAssertFalse(ControlPanel.triedOnAndroidOnly("overspeed_control", d))
        XCTAssertFalse(ControlPanel.triedOnAndroidOnly("speed_limit", d))
        XCTAssertFalse(rig.panel.snapshot().sections.flatMap(\.rows).contains { CapabilityResolver.neverTriedOnPhone.contains($0.key) && $0.kind == .experimental })
        // The US UT5 MAX's Top speed stays its ordinary card.
        let us = open(serial: SimulatedScooter.defaultSerial)
        XCTAssertEqual(ControlPanel.placement("maximum_speed", us.session.descriptor, topSpeed: ControlsPages.topSpeedCard(us.session.descriptor),
                                              lab: ModelRegistry.experimental(us.session.descriptor))?.placement, .topSpeed)
        XCTAssertFalse(ControlPanel.triedOnAndroidOnly("maximum_speed", us.session.descriptor))
    }

    /// The command log and Connection activity keep a try apart from the owner's own changes: its end carries its
    /// origin (TRY / GUIDED_TEST, Set back RESTORE / GUIDED_RESTORE) on every way it ends, and a readback that differs
    /// says so in its own words, never "Cancelled after disconnection".
    func testATrysEndCarriesItsOriginAndItsOwnWords() throws {
        let rig = open()
        rig.scooter.appliesChanges = false // acknowledged, but the scooter keeps 3
        XCTAssertTrue(rig.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        rig.run(3_000)
        let (outcome, origin) = try XCTUnwrap(rig.quiet.finished.last)
        XCTAssertEqual(origin, .guidedTest)
        XCTAssertNil(rig.session.finishingOrigin, "only while the end is told")
        let event = try XCTUnwrap(CommandLog.command(for: outcome, wallMs: 1_000_000, origin: origin))
        XCTAssertEqual(event.kind, .TRY)
        XCTAssertEqual(event.origin, .guidedTest)
        XCTAssertEqual(event.outcome, .READBACK_OTHER)
        XCTAssertEqual(event.read, 3)
        let token = try XCTUnwrap(rig.panel.commandResults.first { $0.key == "start_speed" }?.token)
        // BleController.stepTest: the try's last journalled outcome, in English (here the check after the unchanged readback).
        XCTAssertEqual(rig.session.test?.outcomeTexts, ["Readback unchanged, value 3", "Restoration confirmed"])
        XCTAssertEqual(token, "Restoration confirmed")
        XCTAssertNotEqual(CommandEvidence.display(token), CommandEvidence.closedToken(.cancelledAfterDisconnection, read: nil))
        // A refused write, and a Set back: their own kinds too.
        let refused = open()
        refused.scooter.refusesChanges = 3
        XCTAssertTrue(refused.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        refused.run(1_500)
        let (r, ro) = try XCTUnwrap(refused.quiet.finished.last)
        XCTAssertEqual(CommandLog.command(for: r, wallMs: 1, origin: ro)?.kind, .TRY)
        XCTAssertEqual(CommandLog.command(for: r, wallMs: 1, origin: ro)?.outcome, .REJECTED)
        let kept = open()
        XCTAssertTrue(kept.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        kept.run(1_000)
        kept.session.testEffect(true); kept.session.closeTest()
        XCTAssertTrue(kept.panel.setBack("start_speed", wallMs: 1_010_000))
        kept.run(1_000)
        let (b, bo) = try XCTUnwrap(kept.quiet.finished.last)
        XCTAssertEqual(bo, .guidedRestore)
        XCTAssertEqual(CommandLog.command(for: b, wallMs: 1, origin: bo)?.kind, .RESTORE)
        // A try's write cut by the link: still a TRY.
        let cut = open()
        cut.scooter.acknowledgesChanges = false
        XCTAssertTrue(cut.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        cut.run(300)
        cut.session.linkLost()
        let (c, co) = try XCTUnwrap(cut.quiet.finished.last)
        XCTAssertEqual(co, .guidedTest)
        XCTAssertEqual(CommandLog.command(for: c, wallMs: 1, origin: co)?.kind, .TRY)
        // A try's write and a Set back that time out (no acknowledgement): still a TRY and a RESTORE (#887 r1 F11).
        let silent = open()
        silent.scooter.acknowledgesChanges = false
        XCTAssertTrue(silent.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        silent.run(20_000)
        let (t, to) = try XCTUnwrap(silent.quiet.finished.last)
        XCTAssertEqual(silent.session.state, .failed(.changeNotConfirmed), "it timed out")
        XCTAssertEqual(to, .guidedTest)
        XCTAssertEqual(CommandLog.command(for: t, wallMs: 1, origin: to)?.kind, .TRY)
        XCTAssertEqual(CommandLog.command(for: t, wallMs: 1, origin: to)?.outcome, .TIMEOUT)
        let back = open()
        XCTAssertTrue(back.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        back.run(1_000)
        back.session.testEffect(true); back.session.closeTest()
        back.scooter.acknowledgesChanges = false
        XCTAssertTrue(back.panel.setBack("start_speed", wallMs: 1_010_000))
        back.run(20_000)
        let (bt, bto) = try XCTUnwrap(back.quiet.finished.last)
        XCTAssertEqual(back.session.state, .failed(.changeNotConfirmed), "it timed out")
        XCTAssertEqual(bto, .guidedRestore)
        XCTAssertEqual(CommandLog.command(for: bt, wallMs: 1, origin: bto)?.kind, .RESTORE)
        // The owner's own change stays USER / SET.
        let own = open()
        _ = own.session.change("cruise_control", to: 1)
        own.run(1_000)
        XCTAssertEqual(own.quiet.finished.last?.1, .user)
    }

    func testScooterPageExperimentalEntriesHaveNoNotOnPhoneNote() {
        let rig = open(serial: SimulatedScooter.defaultSerial)
        let lab = rig.panel.snapshot().sections.flatMap(\.rows).filter { $0.kind == .experimental }
        XCTAssertFalse(lab.isEmpty)
        for r in lab { XCTAssertNil(r.note, r.key) }
    }
}
