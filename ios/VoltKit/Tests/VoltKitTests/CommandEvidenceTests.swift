// About › Connection activity (MoreScreen.commandEvidence): BleController.commandResults' tokens, their words, the
// result lines and the 35-line Activity window, over a real Session on the simulated scooter (no radio), and the
// event log's lines never carrying the owner key, a PIN or a frame's bytes.
import XCTest
@testable import VoltKit

final class CommandEvidenceTests: XCTestCase {
    final class Forward: SessionDelegate {
        let panel: ControlPanel
        var events: [String] = []
        init(_ panel: ControlPanel) { self.panel = panel }
        func sessionStateChanged(_ session: Session) {}
        func sessionEvent(_ session: Session, _ text: String) { events.append(text) }
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { panel.finished(outcome, session: session) }
    }

    struct Rig {
        let clock: ManualScheduler
        let scene: SimulationScene
        let session: Session
        let panel: ControlPanel
        let forward: Forward
        func run(_ seconds: Int) { for _ in 0..<seconds { scene.step(); clock.advance(1_000) } }
        var results: [String] { panel.commandResults.map { $0.key + "=" + $0.token } }
    }

    private func open() -> Rig {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        let panel = ControlPanel()
        panel.attach(session)
        let forward = Forward(panel)
        session.delegate = forward
        scene.scooter.session = session
        session.linkReady()
        let rig = Rig(clock: clock, scene: scene, session: session, panel: panel, forward: forward)
        rig.run(3)
        XCTAssertEqual(session.state, .ready)
        return rig
    }

    /// confirmMutation: Confirmed; mutationTimeout: Change not confirmed; a re-put keeps the control's first place
    /// (LinkedHashMap.put); a refusal leaves no result (BleController.refused only logs and says it).
    func testResultsAreAndroidsTokensInFirstResultOrder() {
        let rig = open()
        XCTAssertEqual(rig.results, [], "no change yet")
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        rig.run(1)
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        rig.run(1)
        XCTAssertEqual(rig.results, ["lock=Confirmed", "cruise_control=Confirmed"])
        guard case .sent = rig.panel.lock(true) else { return XCTFail("lock refused") }
        rig.run(1)
        XCTAssertEqual(rig.results, ["lock=Confirmed", "cruise_control=Confirmed"], "the lock keeps its place")
        rig.scene.scooter.appliesChanges = false
        guard case .sent = rig.panel.change("cruise_control", to: 0) else { return XCTFail("cruise refused") }
        rig.run(8)
        XCTAssertEqual(rig.session.state, .failed(.changeNotConfirmed))
        XCTAssertEqual(rig.results, ["lock=Confirmed", "cruise_control=Change not confirmed"])
    }

    /// BleController.close with a sent change: ProximityFollowUp.closedResult (no reconnect known): "Cancelled after
    /// disconnection" for an ordinary control.
    func testALinkDropAfterSendingIsCancelledAfterDisconnection() {
        let rig = open()
        rig.scene.scooter.acknowledgesChanges = false
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        rig.session.linkLost()
        XCTAssertEqual(rig.results, ["lock=Cancelled after disconnection"])
    }

    func testTokensForEveryOutcome() {
        func token(_ o: ChangeOutcome, timedOut: Bool = false, simulated: Bool = false) -> String? {
            CommandEvidence.token(o, timedOut: timedOut, simulated: simulated).map { $0.key + "=" + $0.token }
        }
        XCTAssertEqual(token(.confirmed(feature: "headlight", value: 1)), "headlight=Setting confirmed by readback; light output not measured")
        XCTAssertEqual(token(.confirmed(feature: "auto_sensor", value: 1)), "auto_sensor=Setting confirmed by readback; light output not measured")
        XCTAssertEqual(token(.confirmed(feature: "turn_sound", value: 1)), "turn_sound=Confirmed")
        XCTAssertEqual(token(.clockAccepted), "clock_sync=Accepted; no clock readback available")
        XCTAssertEqual(token(.rejected(feature: "lock", status: 3)), "lock=Rejected (3)")
        XCTAssertEqual(token(.acceptedUnreadable(feature: "turn_sound")), "turn_sound=Accepted; state not exposed by firmware")
        XCTAssertEqual(token(.notConfirmed(feature: "lock", lastRead: nil), timedOut: true), "lock=Change not confirmed")
        XCTAssertEqual(token(.notConfirmed(feature: ProximityFollowUp.KEY, lastRead: nil, logged: .INTERRUPTED)),
                       "proximity_key=Not confirmed: disconnected before the scooter could be checked")
        XCTAssertEqual(token(.cancelled(feature: "lock", reason: .busy)), "lock=Cancelled before sending")
        XCTAssertEqual(token(.cancelled(feature: "lock", reason: nil)), "lock=Cancelled before sending")
        XCTAssertNil(token(.release(.RELEASED, sentMs: 1)))
        // The simulator: no result for a change it applies; only its never-confirming one (slowSimulated's NEVER).
        XCTAssertNil(token(.confirmed(feature: "lock", value: 0), simulated: true))
        XCTAssertEqual(token(.notConfirmed(feature: "lock", lastRead: nil), timedOut: true, simulated: true), "lock=Change not confirmed")
        XCTAssertEqual(CommandEvidence.closedToken(.reconnectingNative, read: nil),
                       "Sent; the scooter may have restarted Bluetooth. Reconnecting to confirm")
        XCTAssertEqual(CommandEvidence.recheckToken(.readsOther(value: 0)), "Not confirmed: after reconnecting the scooter reads off")
    }

    /// displayResult: the catalogue's words for a known token, Rejected with its code, any other token as it is.
    func testDisplayAndLines() {
        XCTAssertEqual(CommandEvidence.display(CommandEvidence.confirmed), "Confirmed")
        XCTAssertEqual(CommandEvidence.display("Rejected (3)"), "Rejected (3)")
        XCTAssertEqual(CommandEvidence.display("Cancelled after disconnection"), "Cancelled after disconnection")
        let lines = CommandEvidence.lines([("clock_sync", CommandEvidence.clockAccepted), ("no_such_control", "Confirmed"),
                                           ("cruise_control", CommandEvidence.notConfirmed)])
        XCTAssertEqual(lines, ["Local clock sync\nAccepted; no clock readback available",
                               TextCatalog.string("controls_feature_cruise_control") + "\nChange not confirmed"],
                       "a key the catalogue doesn't know is left out")
        let events = (1...50).map { "12:00:\($0)  line \($0)" }
        XCTAssertEqual(CommandEvidence.activity(events).count, 35)
        XCTAssertEqual(CommandEvidence.activity(events).first, "12:00:16  line 16")
        XCTAssertEqual(CommandEvidence.activity(events).last, "12:00:50  line 50")
        XCTAssertEqual(CommandEvidence.activity([]), [])
    }

    /// #1035 round 1: a try's result is its last outcome's English text (BleController.stepTest); Connection activity
    /// shows it in the compat_outcome_* words of the language shown, as the compatibility card does. The token stays
    /// English, and English shows it byte for byte.
    func testATrysOutcomeShowsInTheLanguageShown() {
        let restored = GuidedTest.Outcome.restorationConfirmed.text(-1)
        XCTAssertEqual(restored, "Restoration confirmed")
        TextCatalog.withLanguage("de") {
            let words = TextCatalog.string("compat_outcome_restoration_confirmed")
            XCTAssertNotEqual(words, restored)
            XCTAssertEqual(CommandEvidence.display(restored), words)
            XCTAssertEqual(CommandEvidence.lines([("start_speed", restored)]),
                           [TextCatalog.string("more_lab_evidence_line", CommandEvidence.name("start_speed")!, words)])
            XCTAssertEqual(CommandEvidence.display("Readback unchanged, value 3"),
                           TextCatalog.string("compat_outcome_readback_unchanged", 3))
            XCTAssertEqual(CommandEvidence.display("Rejected, code 5"), TextCatalog.string("compat_outcome_rejected", 5))
            for o in GuidedTest.Outcome.allCases {
                let code = o.carries ? 7 : -1
                XCTAssertEqual(CommandEvidence.display(o.text(code)), o.label(code), o.rawValue)
            }
            // Only an outcome's exact text: anything else shows as it is.
            for other in ["Readback unchanged, value 03", "Readback unchanged, value ", "Rejected, code 5 ", "Restoration confirmed.",
                          CommandEvidence.closedToken(.cancelledAfterDisconnection, read: nil)] {
                XCTAssertEqual(CommandEvidence.display(other), other)
            }
        }
        for o in GuidedTest.Outcome.allCases {
            for code in o.carries ? [0, 7, 255] : [-1] { XCTAssertEqual(CommandEvidence.display(o.text(code)), o.text(code)) }
        }
    }

    /// The event log never carries the owner key, a frame's bytes or a PIN: a session through the owner check, writes,
    /// a timeout and a drop writes only fixed words and small numbers; a line naming a PIN is never kept.
    func testEventLinesCarryNoKeyBytesOrPin() {
        let rig = open()
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        rig.run(1)
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        rig.run(1)
        rig.scene.scooter.appliesChanges = false
        _ = rig.panel.change("cruise_control", to: 0)
        rig.run(8)
        XCTAssertFalse(rig.forward.events.isEmpty)
        let key = SimulationScene.ownerKey.lowercased()
        let longHex = try! NSRegularExpression(pattern: "[0-9A-Fa-f]{8,}|(?:[0-9A-Fa-f]{2}[ :]){3,}")
        for line in rig.forward.events {
            XCTAssertFalse(line.lowercased().contains(key), line)
            XCTAssertFalse(line.lowercased().contains(String(key.prefix(8))), line)
            XCTAssertNil(longHex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), "bytes in: " + line)
        }
        var log = DiagnosticsEventLog()
        log.add("Change finished: confirmed(feature: \"pin\", value: 1234)", wallMs: 0)
        log.add("Set pin 1234", wallMs: 0)
        log.add("Scooter switched on: live data again", wallMs: 0)
        XCTAssertEqual(log.lines.count, 1, "PIN lines are never kept")
    }

    /// #851 round 1: a light zone's names follow the language when shown (Android's feature.label() is a Msg), not the
    /// language the catalogue was first made in.
    func testLightZoneNamesFollowTheLanguageWhenShown() {
        let keys = ["line_light", "line_pattern", "line_color", "line_boost_color", "star_pattern", "headlight"]
        let results = keys.map { (key: $0, token: CommandEvidence.confirmed) }
        _ = CommandEvidence.lines(results) // the English catalogue made first
        TextCatalog.withLanguage("de") {
            let lights = ControlsText.featureLabels["line_lights"]!
            XCTAssertEqual(lights, "Lichtleiste")
            let names = [lights, ControlsText.lightPattern(lights), ControlsText.lightColor(lights), ControlsText.lightBoostColor(lights),
                         ControlsText.lightPattern(ControlsText.featureLabels["star_lights"]!), ControlsText.featureLabels["headlight"]!]
            XCTAssertEqual(CommandEvidence.lines(results),
                           names.map { TextCatalog.string("more_lab_evidence_line", $0, ControlsText.resultConfirmed) })
        }
        // Every key the catalogue knows has a name; an unknown key none.
        for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() { XCTAssertNotNil(CommandEvidence.name(f.key), f.key) }
        XCTAssertNil(CommandEvidence.name("no_such_control"))
    }

    /// BleController.loadResults: the same scooter's results stay across connects; another scooter, or simulation
    /// starting or stopping, starts clean. The events are never cleared.
    func testTheRecordKeepsResultsPerScooterAndEveryEvent() {
        let record = ConnectionActivityRecord()
        record.loadResults("A")
        record.result("lock", CommandEvidence.confirmed)
        record.event("Connected", wallMs: 0)
        record.loadResults("A")
        XCTAssertEqual(record.results.map(\.key), ["lock"], "a fresh connect to the same scooter keeps them")
        record.loadResults("B")
        XCTAssertTrue(record.results.isEmpty, "another scooter starts clean")
        XCTAssertEqual(record.resultsProfile, "B")
        record.result("cruise_control", CommandEvidence.notConfirmed)
        record.clearResults()
        XCTAssertTrue(record.results.isEmpty)
        XCTAssertEqual(record.resultsProfile, "B", "simulation clears the results, not whose they are")
        record.loadResults(nil)
        XCTAssertNil(record.resultsProfile)
        // A notice's line is the catalogue's English, whatever the language (#862 round 1: "Simulation on").
        TextCatalog.withLanguage("de") {
            XCTAssertNotEqual(TextCatalog.string("ble_simulation_on"), "Simulation on")
            record.notice("ble_simulation_on", wallMs: 0)
        }
        XCTAssertTrue(record.events.lines.last?.hasSuffix("  Simulation on") == true)
        XCTAssertEqual(record.events.lines.count, 2)
        XCTAssertEqual(record.events.lines.count, 2, "the events stay through all of it")
        // A panel writes to the record it is given.
        let panel = ControlPanel()
        panel.activity = record
        panel.recordResult("lock", CommandEvidence.cancelled)
        XCTAssertEqual(record.results.map(\.token), [CommandEvidence.cancelled])
    }

    /// BleController.pushed(): a push that ends a logged switched-off state logs the switch-on with that push, not the
    /// next report (observePower after power.frame has it).
    func testAPushThatEndsSwitchedOffLogsTheSwitchOnAtOnce() {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: "N2543000US1234567", scheduler: clock)
        scooter.replies[.battery] = nil; scooter.replies[.batteryExtra] = nil // not charging
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: "25431", link: scooter, scheduler: clock)
        let forward = Forward(ControlPanel())
        session.delegate = forward
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        for _ in 0..<3 { scooter.push(0x91, [0, 0, 0, 0]); clock.advance(1_000) }
        clock.advance(12_000)
        XCTAssertEqual(forward.events.last, "Scooter seems switched off: it answers, but no live data for 10 s")
        scooter.push(0x91, [0, 0, 0, 0])
        clock.advance(scooter.replyDelayMs + 5) // the push arrives (its reply delay); no status poll runs in between
        XCTAssertEqual(forward.events.last, "Scooter switched on: live data again", "\(forward.events.suffix(3))")
        XCTAssertEqual(forward.events.filter { $0.hasPrefix("Scooter seems switched off") }.count, 1, "no second off line")
    }
}
