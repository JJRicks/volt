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
        func sessionStateChanged(_ session: Session) {}
        func sessionNotice(_ session: Session, _ text: String) { notices.append(text) }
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
        XCTAssertEqual(page.title, TextCatalog.string("more_lab_nothing"))
        XCTAssertEqual(page.intro, TextCatalog.string("more_lab_empty_connect"))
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

    func testAnUnfinishedTryShowsUnfinishedAndItsActionWaitsForReview() throws {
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
        XCTAssertFalse(r.actionEnabled, "Review comes with the next part")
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
        // Android's UT5 MAX lists drive_speed_limit and overspeed_control as tries; the iPhone shows nothing for them.
        XCTAssertTrue(ControlPanel.triedOnAndroidOnly("drive_speed_limit", d))
        XCTAssertTrue(ControlPanel.triedOnAndroidOnly("overspeed_control", d))
        XCTAssertFalse(ControlPanel.triedOnAndroidOnly("speed_limit", d))
        XCTAssertFalse(rig.panel.snapshot().sections.flatMap(\.rows).contains { CapabilityResolver.neverTriedOnPhone.contains($0.key) && $0.kind == .experimental })
        // The US UT5 MAX's Top speed stays its ordinary card.
        let us = open(serial: SimulatedScooter.defaultSerial)
        XCTAssertEqual(ControlPanel.placement("maximum_speed", us.session.descriptor, topSpeed: ControlsPages.topSpeedCard(us.session.descriptor),
                                              lab: ModelRegistry.experimental(us.session.descriptor))?.placement, .topSpeed)
        XCTAssertFalse(ControlPanel.triedOnAndroidOnly("maximum_speed", us.session.descriptor))
    }

    func testScooterPageExperimentalEntriesHaveNoNotOnPhoneNote() {
        let rig = open(serial: SimulatedScooter.defaultSerial)
        let lab = rig.panel.snapshot().sections.flatMap(\.rows).filter { $0.kind == .experimental }
        XCTAssertFalse(lab.isEmpty)
        for r in lab { XCTAssertNil(r.note, r.key) }
    }
}
