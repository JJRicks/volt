// Experimental controls' Help verify (Android's MoreScreen.refreshLab and buildLab, MoreScreen.java:2098-2150; the
// try sheet's verify words and question, 2407-2416 and 2542): the controls the official app offers on this model that
// Volt hasn't verified here (ModelRegistry.verifiable), listed after the tries and tried the same way (a journalled
// guided write of kind "verify" on a scooter, a plain change on the simulator). At protocol level against the
// simulated scooter answering as each simulator model: no radio, no real scooter.
import XCTest
@testable import VoltKit

private final class Memory: TestJournalStorage {
    var text: String?
    func read() throws -> String? { text }
    func writeAtomic(_ text: String) throws { self.text = text }
}

final class HelpVerifyTests: XCTestCase {
    private final class Quiet: SessionDelegate {
        weak var panel: ControlPanel?
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { panel?.finished(outcome, session: session) }
    }

    private struct Rig {
        let clock: ManualScheduler, scene: SimulationScene, session: Session, panel: ControlPanel, journal: TestJournal, quiet: Quiet
        func run(_ seconds: Int) { for _ in 0..<seconds { scene.step(); clock.advance(1_000) } }
        func inputs(_ units: String = "km") -> ExperimentalPage.Inputs { ExperimentalPage.Inputs(session: session, panel: panel, units: units) }
        var changes: [MutationFrame] { scene.scooter.changes }
    }

    /// A session on the simulated scooter answering as this model, unlocked and parked. `simulated` false: the session
    /// judges it as a scooter (journalled guided writes), as the test transport does.
    private func open(_ entry: SimulatorModels.Entry, simulated: Bool) -> Rig {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock, charge: .start, model: entry)
        if var status = scene.scooter.replies[.vehicle] { status[3] = 0; scene.scooter.replies[.vehicle] = status }
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: scene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        let journal = TestJournal(Memory())
        session.testJournal = journal
        session.profileId = "profile-A"
        session.simulated = simulated
        let panel = ControlPanel()
        panel.attach(session)
        let quiet = Quiet()
        quiet.panel = panel
        session.delegate = quiet
        scene.scooter.session = session
        session.linkReady()
        let rig = Rig(clock: clock, scene: scene, session: session, panel: panel, journal: journal, quiet: quiet)
        rig.run(3)
        XCTAssertEqual(session.state, .ready, entry.label)
        scene.scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
        return rig
    }

    /// Models whose official app offers a guided-test control Volt hasn't verified there.
    private var verifyModels: [SimulatorModels.Entry] { SimulatorModels.entries.filter { !ModelRegistry.verifiable($0.descriptor).isEmpty } }

    // MARK: the page

    /// On every simulator model the Help verify rows are exactly Android's: ModelRegistry.verifiable with a known
    /// encoding, in the test table's order, never a try's key, never on the UT5 MAX layer's own rows.
    func testHelpVerifyListsExactlyTheVerifiableControls() {
        XCTAssertFalse(verifyModels.isEmpty, "some simulator model has Help verify controls")
        for e in SimulatorModels.entries {
            let d = e.descriptor
            let inputs = ExperimentalPage.Inputs(descriptor: d, ready: false, disconnected: true, simulated: false, units: "km",
                                                 decision: { CapabilityResolver.decidePhoneTry($0, d, nil, nil) })
            let page = ExperimentalPage.page(inputs)
            let expected = ModelRegistry.verifiable(d).filter { CapabilityResolver.decideVerify($0, d, nil, nil).support == .knownEncoding }
            XCTAssertEqual(page.verifyRows.map(\.key), expected, e.label)
            XCTAssertTrue(Set(page.verifyRows.map(\.key)).isDisjoint(with: page.tryRows.map(\.key)), e.label)
            for key in page.verifyRows.map(\.key) {
                XCTAssertTrue(ModelRegistry.testable.contains(key), "\(e.label) \(key)")
                XCTAssertFalse(CapabilityResolver.neverTriedOnPhone.contains(key), "\(e.label) \(key)")
            }
            // Title, intro and footer (refreshLab): tries first, else Help verify, else nothing.
            let experimental = !page.tryRows.isEmpty || page.absentRows.contains { ModelRegistry.experimental(d).contains($0.key) }
            let rows = experimental || !page.verifyRows.isEmpty || !page.absentRows.isEmpty
            XCTAssertEqual(page.title, TextCatalog.string(experimental ? "more_lab_untested" : rows ? "more_lab_help_verify" : "more_lab_nothing"), e.label)
            if !experimental && rows {
                XCTAssertEqual(page.intro, TextCatalog.string("more_lab_intro_verify", ExperimentalPage.modelWords(d)), e.label)
            }
            XCTAssertEqual(page.footer.hasSuffix(TextCatalog.string("more_lab_kept")), rows, e.label)
        }
    }

    // MARK: the sheet

    func testAHelpVerifySheetOpensWithItsOwnWordsAndTheTestsQuestion() throws {
        let e = try XCTUnwrap(verifyModels.first)
        let rig = open(e, simulated: false)
        let key = try XCTUnwrap(ExperimentalPage.page(rig.inputs()).verifyRows.first?.key, e.label)
        let d = rig.session.tryDecision(key)
        XCTAssertFalse(d.experimental, "a Help verify control's try decision is the verify rule")
        XCTAssertEqual(d.support, .knownEncoding)
        XCTAssertTrue(ExperimentalPage.sheetOpens(rig.inputs(), key))
        let sheet = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(), key, selected: nil))
        XCTAssertEqual(sheet.cautionTitle, TextCatalog.string("more_lab_sheet_unverified", ExperimentalPage.modelWords(rig.session.descriptor)))
        XCTAssertEqual(sheet.why, TextCatalog.string("more_lab_verify_why"))
        XCTAssertNil(sheet.caution, "Android's experimentalCaution has none for the test table's controls")
    }

    // MARK: a try, as a try

    /// On a scooter (not simulating): the same journalled try as an Experimental one, of kind "verify": one GUIDED_TEST
    /// write, read back, the test's own question, kept, and Set back returns the exact value before it.
    func testAHelpVerifyTryIsAJournalledGuidedWriteWithTheTestsQuestion() throws {
        var tried = 0
        for e in verifyModels {
            let rig = open(e, simulated: false)
            for key in ExperimentalPage.page(rig.inputs()).verifyRows.map(\.key) {
                let d = rig.session.tryDecision(key)
                // A current value the rule doesn't offer now can't be set back, so the try would end before writing.
                guard d.available, let current = d.current, d.allows(current), let target = d.values.first(where: { $0 != current }) else { continue }
                let before = rig.changes.count
                XCTAssertTrue(rig.session.startTry(key, to: target, wallMs: 1_000_000), "\(e.label) \(key)")
                rig.run(2)
                let test = try XCTUnwrap(rig.session.test)
                XCTAssertEqual(test.phase, .observe, "\(e.label) \(key) \(test.note.english)")
                XCTAssertEqual(rig.changes.count, before + 1)
                XCTAssertEqual(rig.changes.last?.request.origin, .guidedTest)
                XCTAssertEqual(rig.changes.last?.request.value, target)
                let entry = try XCTUnwrap(rig.journal.latestTry("profile-A", key))
                XCTAssertEqual(entry.kind, TestJournal.verify)
                XCTAssertEqual(Int(entry.baseline), current)
                let sheet = try XCTUnwrap(ExperimentalPage.sheet(rig.inputs(), key, selected: nil))
                let f = ScooterCommands.find(key)
                let id = d.oemLabel(target) ?? DisplayUnits.featureValue(f, target, units: "km")
                XCTAssertEqual(sheet.question, TestReviewPage.question(key, id, ExperimentalPage.value(key, d, target, units: "km")))
                rig.session.testEffect(true)
                rig.session.closeTest()
                XCTAssertEqual(rig.session.tryDecision(key).current, target)
                XCTAssertEqual(rig.session.setBackValue(key), current)
                XCTAssertTrue(rig.session.setBack(key, wallMs: 1_010_000))
                rig.run(2)
                XCTAssertEqual(rig.changes.last?.request.origin, .guidedRestore)
                XCTAssertEqual(rig.changes.last?.request.value, current, "exactly the value before the try")
                XCTAssertEqual(rig.session.tryDecision(key).current, current)
                rig.session.closeTest()
                tried += 1
                break
            }
        }
        XCTAssertGreaterThan(tried, 0, "some Help verify control was tried")
    }

    /// #908 r1 F02: a Help verify try and the owner's answer go in the next compatibility report, as Android's
    /// (CompatibilityReport.Builder.tests, java:148-172, for the check's own scooter): group help_verify, the target,
    /// the wire outcomes, the owner saw it change, the result. Through the report sanitizer, with no serial, owner key,
    /// profile ID, test ID or wall time in the JSON or the text, and the report names the journal revisions it carries.
    func testAHelpVerifyTryAndItsAnswerGoInTheNextReport() throws {
        var checked = 0
        for e in verifyModels {
            let rig = open(e, simulated: false)
            for key in ExperimentalPage.page(rig.inputs()).verifyRows.map(\.key) {
                let d = rig.session.tryDecision(key)
                guard d.available, let current = d.current, d.allows(current), let target = d.values.first(where: { $0 != current }) else { continue }
                XCTAssertTrue(rig.session.startTry(key, to: target, wallMs: 1_234_567_890_123), "\(e.label) \(key)")
                rig.run(2)
                rig.session.testEffect(true)
                rig.session.closeTest()
                let entry = try XCTUnwrap(rig.journal.latestTry("profile-A", key))
                XCTAssertEqual(rig.session.startDiscovery(), .started)
                for _ in 0..<60 where rig.session.discovering { rig.run(1) }
                XCTAssertFalse(rig.session.discovering)
                let report = try XCTUnwrap(rig.session.compatibilityReport(appVersion: "2.0.7", simulated: false, random: { _ in 7 }))
                let tries = try XCTUnwrap(report.tree["experimental"]?.list, e.label)
                XCTAssertEqual(tries.count, 1)
                let t = try XCTUnwrap(tries.first?.map)
                XCTAssertEqual(t["feature"], .string(key))
                XCTAssertEqual(t["group"], .string("help_verify"))
                XCTAssertEqual(t["baseline"], .long(Int64(current)))
                XCTAssertEqual(t["target"], .long(Int64(target)))
                XCTAssertEqual(t["owner_observation"]?.map?["effect"], .string("observed"))
                XCTAssertEqual(t["result"], .string(CompatibilityReport.tryResult(entry.outcomes.compactMap { GuidedTest.Outcome.parse($0) }
                    .filter { $0 != .effectObserved }.map(\.reportToken))))
                XCTAssertEqual(t["kept"], .bool(entry.resolved && entry.resolution == "kept" && entry.restoration == TestJournal.declined))
                XCTAssertFalse(t["packet_evidence"]?.map?["outcomes"]?.list?.isEmpty ?? true)
                XCTAssertEqual(report.tree["tests"], .list([]))
                XCTAssertEqual(report.included, rig.journal.revisions("profile-A"))
                let json = report.json(), summary = report.summary()
                XCTAssertTrue(summary.contains("Help verify"), summary)
                for secret in [rig.scene.scooterSerial, String(rig.scene.scooterSerial.suffix(7)), SimulationScene.ownerKey, "profile-A",
                               entry.testId, "1234567890", String(entry.createdWall)] {
                    XCTAssertFalse(json.contains(secret) || summary.contains(secret), "\(e.label) \(secret)")
                }
                // Marking it reported after a send keeps it, flagged, until the record changes.
                try rig.journal.markReported(report.included, wallMs: 1_234_567_990_000)
                XCTAssertEqual(rig.journal.latestTry("profile-A", key)?.reported, true)
                checked += 1
                break
            }
        }
        XCTAssertGreaterThan(checked, 0, "some Help verify try was reported")
    }

    /// A check while simulating says nothing about the saved scooter: even with that scooter's tries in the journal, its
    /// report carries none.
    func testASimulatedCheckReportsNoTries() throws {
        var done = false
        for e in verifyModels where !done {
            let rig = open(e, simulated: false)
            for key in ExperimentalPage.page(rig.inputs()).verifyRows.map(\.key) {
                let d = rig.session.tryDecision(key)
                guard d.available, let current = d.current, d.allows(current), let target = d.values.first(where: { $0 != current }) else { continue }
                XCTAssertTrue(rig.session.startTry(key, to: target, wallMs: 1_000_000))
                rig.run(2)
                rig.session.testEffect(nil)
                rig.session.closeTest()
                XCTAssertFalse(rig.journal.all("profile-A").isEmpty)
                rig.session.simulated = true
                XCTAssertEqual(rig.session.startDiscovery(), .started)
                for _ in 0..<60 where rig.session.discovering { rig.run(1) }
                let report = try XCTUnwrap(rig.session.compatibilityReport(appVersion: "2.0.7", simulated: true, random: { _ in 7 }))
                XCTAssertNil(report.tree["experimental"])
                XCTAssertEqual(report.tree["tests"], .list([]))
                XCTAssertTrue(report.included.isEmpty)
                done = true
                break
            }
        }
        XCTAssertTrue(done)
    }

    /// On the simulator a Help verify try is a plain Experimental change (the EXPERIMENTAL gate admits the try rule only
    /// while simulating), as Android's setExperimental; nothing is journalled.
    func testOnTheSimulatorAHelpVerifyTryIsAPlainChange() throws {
        let e = try XCTUnwrap(verifyModels.first)
        let rig = open(e, simulated: true)
        let key = try XCTUnwrap(ExperimentalPage.page(rig.inputs()).verifyRows.first { rig.session.tryDecision($0.key).available }?.key, e.label)
        let d = rig.session.tryDecision(key)
        let current = try XCTUnwrap(d.current), target = try XCTUnwrap(d.values.first { $0 != current })
        XCTAssertTrue(rig.panel.tryValue(key, to: target, wallMs: 1_000_000))
        rig.run(2)
        XCTAssertEqual(rig.changes.last?.request.origin, .experimental)
        XCTAssertEqual(rig.session.tryDecision(key).current, target)
        XCTAssertNil(rig.journal.latestTry("profile-A", key), "the simulator journals nothing")
        XCTAssertEqual(rig.panel.setBackValue(key), current)
    }

    /// A Help verify control outside its decision's values is refused with nothing written.
    /// #908 r2 F04: GuidedTest ends a try before writing when its starting value can't be set back (the rule doesn't
    /// offer it now: N65i (US) range_algorithm on the simulated scooter) or isn't one the rule knows, with no frame sent
    /// at all (GuidedTest.capture). The try is never journalled as written.
    func testATryWhoseStartingValueCantBeSetBackEndsBeforeWriting() throws {
        let e = try XCTUnwrap(SimulatorModels.entries.first { $0.label == "N65i (US)" })
        let rig = open(e, simulated: false)
        let key = "range_algorithm"
        XCTAssertTrue(ExperimentalPage.page(rig.inputs()).verifyRows.contains { $0.key == key })
        let d = rig.session.tryDecision(key)
        let v = try XCTUnwrap(d.variant)
        let current = try XCTUnwrap(d.current)
        XCTAssertTrue(v.allows(current) && !d.allows(current) && !v.shows(current), "the rule doesn't offer \(current) now")
        let target = try XCTUnwrap(d.values.first { $0 != current })
        let before = rig.scene.scooter.written.count
        XCTAssertTrue(rig.session.startTry(key, to: target, wallMs: 1_000_000))
        rig.run(2)
        let t = try XCTUnwrap(rig.session.test)
        XCTAssertTrue(t.terminal)
        XCTAssertEqual(t.note.key, "compat_note_cannot_set_back")
        XCTAssertTrue(rig.changes.isEmpty, "no change frame")
        XCTAssertFalse(rig.scene.scooter.written.dropFirst(before).contains { if case .change = $0.kind { return true }; return false },
                       "nothing but reads after the tap")
    }

    /// #908 r2 F04: a starting value the rule doesn't know at all (a byte outside its domain, found by the try's own fresh
    /// status read after the tap; the tap's decision refuses one it already knows of) ends the try the same way, as
    /// value_unknown, with no change frame.
    func testATryFromAnUnknownValueEndsBeforeWriting() throws {
        var checked = 0
        for e in verifyModels where checked == 0 {
            let rig = open(e, simulated: false)
            for key in ExperimentalPage.page(rig.inputs()).verifyRows.map(\.key) {
                let d = rig.session.tryDecision(key)
                guard d.available, let v = d.variant, v.offset >= 0, v.valueMask == 255, let current = d.current, d.allows(current),
                      let target = d.values.first(where: { $0 != current }),
                      let unknown = (0...255).reversed().first(where: { !v.allows($0) && !v.shows($0) }),
                      var status = rig.scene.scooter.replies[.vehicle], v.offset + 1 < status.count else { continue }
                // The scooter's setting moves to a value Volt doesn't know just before the tap: the tap is judged on the
                // last status Volt read, and the try's own fresh read then finds the unknown one.
                status[v.offset + 1] = UInt8(unknown)
                rig.scene.scooter.replies[.vehicle] = status
                XCTAssertTrue(rig.session.startTry(key, to: target, wallMs: 1_000_000), "\(e.label) \(key)")
                rig.run(3)
                let t = try XCTUnwrap(rig.session.test)
                XCTAssertTrue(t.terminal, "\(e.label) \(key)")
                XCTAssertEqual(t.note.key, "compat_note_value_unknown", "\(e.label) \(key)")
                XCTAssertTrue(rig.changes.isEmpty, "\(e.label) \(key): no change frame")
                checked += 1
                break
            }
        }
        XCTAssertGreaterThan(checked, 0, "some Help verify control read an unknown value")
    }

    func testAValueTheVerifyRuleDoesntOfferIsRefused() throws {
        let e = try XCTUnwrap(verifyModels.first)
        let rig = open(e, simulated: false)
        let key = try XCTUnwrap(ExperimentalPage.page(rig.inputs()).verifyRows.first?.key)
        let d = rig.session.tryDecision(key)
        let outside = try XCTUnwrap((0...255).first { !d.allows($0) })
        XCTAssertFalse(rig.session.startTry(key, to: outside, wallMs: 1_000_000))
        rig.run(2)
        XCTAssertTrue(rig.changes.isEmpty)
    }
}
