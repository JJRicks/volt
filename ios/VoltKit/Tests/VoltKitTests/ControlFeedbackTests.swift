// The Controls rows' feedback against Android (lane P6): PendingControl's timing and ActionBannerFit's rule replayed
// from ios/Parity/controls-ui-v1.json (tests/ParityExportControlsUi.java); the numbers MainActivity draws with; and the
// rows, the choice sheet and the slider sheet over a real Session on the simulated US UT5 MAX with a ManualScheduler
// (every change through Session.change, the gate and the readback). No real time: the clock is scripted.
import XCTest
@testable import VoltKit

final class ControlFeedbackTests: XCTestCase {
    private func load() throws -> [String: Any] { try Parity.load("controls-ui-v1.json") }

    // MARK: golden cases

    func testPendingControlMatchesJava() throws {
        let json = try load()["pendingControl"] as! [String: Any]
        XCTAssertEqual(PendingControl.delayMs, Int64(json["delayMs"] as! Int), "PendingControl.DELAY_MS")
        XCTAssertEqual(PendingControl.limitMs, Int64(json["limitMs"] as! Int), "PendingControl.LIMIT_MS")
        let scripts = json["scripts"] as! [[[Any]]]
        XCTAssertEqual(scripts.count, 40)
        var looks = 0, shown = 0
        for (n, script) in scripts.enumerated() {
            var p = PendingControl()
            for step in script {
                func i(_ k: Int) -> Int64 { Int64(step[k] as! Int) }
                p.look(step[0] as! Bool, startedMs: i(1), latestMs: i(2), nowMs: i(3))
                XCTAssertEqual(p.showing(i(3)), step[4] as! Bool, "script \(n) \(step)")
                XCTAssertEqual(p.nextLookIn(i(3)), i(5), "script \(n) \(step)")
                XCTAssertEqual(p.showing(i(6)), step[7] as! Bool, "script \(n) \(step) later")
                XCTAssertEqual(p.nextLookIn(i(6)), i(8), "script \(n) \(step) later")
                looks += 1
                if step[4] as! Bool { shown += 1 }
            }
        }
        XCTAssertEqual(looks, 480)
        XCTAssertGreaterThan(shown, 20, "the scripts reach the spinner")
    }

    func testActionBannerFitMatchesJava() throws {
        let json = try load()["actionBannerFit"] as! [String: Any]
        XCTAssertEqual(ActionBannerFit.pillPad, Double(json["pad"] as! Int))
        XCTAssertEqual(ActionBannerFit.pillMin, Double(json["min"] as! Int))
        XCTAssertEqual(ActionBannerFit.gap, Double(json["gap"] as! Int))
        let cases = json["cases"] as! [[Any]]
        XCTAssertEqual(cases.count, 7 * 6 * 6)
        for c in cases {
            let room = Parity.double(c[0])!, label = Parity.double(c[1])!, word = Parity.double(c[2])!
            let pill = ActionBannerFit.pill(label)
            XCTAssertEqual(pill, Parity.double(c[3])!, "\(c)")
            XCTAssertEqual(ActionBannerFit.actionBelow(room: room, pill: pill, longestWord: word), c[4] as! Bool, "\(c)")
        }
        XCTAssertEqual(ActionBannerFit.longestWordText("Last seen (disconnected)") { Double($0.count) }, "(disconnected)")
    }

    /// The numbers the Controls rows draw with, read from MainActivity.java by the exporter: the choice sheet's compact
    /// rule, the top speed bars, the Last seen banner. The views use these (ChoiceSheetRule; SignalBars and LastSeenBanner
    /// in the app, whose tests read the same).
    func testDrawnNumbersAreAndroids() throws {
        let drawn = try load()["drawn"] as! [String: Any]
        XCTAssertEqual(drawn["choiceCompact"] as! [Int], [2, 5])
        XCTAssertEqual(drawn["choiceLabelChars"] as! Int, 18)
        XCTAssertEqual(drawn["choiceLabelEms"] as! String, "9.2")
        XCTAssertTrue(ChoiceSheetRule.compact(key: "energy_recovery", labels: ["Off", "Low", "Medium", "High"]))
        XCTAssertFalse(ChoiceSheetRule.compact(key: "x", labels: ["Only"]), "one choice is a list")
        XCTAssertFalse(ChoiceSheetRule.compact(key: "x", labels: ["1", "2", "3", "4", "5", "6"]), "six is a list")
        XCTAssertTrue(ChoiceSheetRule.compact(key: "x", labels: ["1", "2", "3", "4", "5"]))
        XCTAssertFalse(ChoiceSheetRule.compact(key: "range_algorithm", labels: ["A", "B"]), "Range estimate is always a list")
        XCTAssertTrue(ChoiceSheetRule.compact(key: "x", labels: ["123456789012345678", "b"]), "18 characters fit")
        XCTAssertFalse(ChoiceSheetRule.compact(key: "x", labels: ["1234567890123456789", "b"]), "19 don't")
        XCTAssertEqual(drawn["signalBarWidth"] as! Int, 3)
        XCTAssertEqual(drawn["signalBarGap"] as! Int, 2)
        XCTAssertEqual(drawn["signalBarHeights"] as! [String], [".34", ".58", ".82", "1"])
        XCTAssertEqual(drawn["bannerPadding"] as! [Int], [14, 4, 8, 4])
        XCTAssertEqual(drawn["bannerMinHeight"] as! Int, 60)
        XCTAssertEqual(drawn["bannerRadius"] as! Int, 16)
        XCTAssertEqual(drawn["bannerFillAlpha"] as! [Int], [22, 36], "light, dark")
        XCTAssertEqual(drawn["bannerStrokeAlpha"] as! [Int], [80, 100], "light, dark")
        XCTAssertEqual(ControlsText.speedTitle, "Maximum speed · Sport")
        XCTAssertEqual(ControlsText.lastSeenBanner, "Last seen (disconnected)")
        XCTAssertEqual(ControlsText.connectingBanner, "Connecting…")
        XCTAssertEqual(ControlsText.connectAction, "Connect")
    }

    // MARK: rows over a session

    private struct Rig {
        let clock: ManualScheduler
        let scene: SimulationScene
        let session: Session
        let panel: ControlPanel
        let forward: ControlPanelTests.Forward
        func run(_ seconds: Int) { for _ in 0..<seconds { scene.step(); clock.advance(1_000) } }
        func row(_ key: String) -> ControlPanel.Row? { panel.snapshot().sections.flatMap(\.rows).first { $0.key == key } }
    }

    private func open() -> Rig {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        let panel = ControlPanel()
        panel.attach(session)
        let forward = ControlPanelTests.Forward(panel)
        session.delegate = forward
        scene.scooter.session = session
        session.linkReady()
        let rig = Rig(clock: clock, scene: scene, session: session, panel: panel, forward: forward)
        rig.run(3)
        XCTAssertEqual(session.state, .ready)
        return rig
    }

    /// PendingControl on a row: nothing for the first second, the spinner after it, none once confirmed.
    func testASlowConfirmationSpinsAfterOneSecond() {
        let rig = open()
        rig.scene.scooter.appliesChanges = false // acknowledged, the old value kept: the wait runs to its timeout
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        XCTAssertTrue(rig.panel.snapshot().busy)
        rig.clock.advance(999)
        XCTAssertEqual(rig.row("cruise_control")?.pending, true)
        XCTAssertEqual(rig.row("cruise_control")?.waiting, false, "999 ms: nothing new")
        rig.clock.advance(1)
        XCTAssertEqual(rig.row("cruise_control")?.waiting, true, "1 s: the spinner")
        rig.run(8)
        let done = rig.row("cruise_control")!
        XCTAssertFalse(done.pending)
        XCTAssertFalse(done.waiting, "the timeout stops it")
    }

    func testAQuickConfirmationShowsNothingNew() {
        let rig = open()
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        rig.clock.advance(500)
        XCTAssertEqual(rig.row("cruise_control")?.waiting, false)
        rig.run(1)
        let done = rig.row("cruise_control")!
        XCTAssertEqual(done.current, 1)
        XCTAssertFalse(done.waiting)
        XCTAssertNil(done.chip, "success says nothing")
        XCTAssertFalse(rig.panel.snapshot().busy)
    }

    /// A failed change: the red pill's words, gone once a status came RESULT_CHIP_MS after it.
    func testAFailedChangeShowsTheNotConfirmedPill() {
        let rig = open()
        rig.scene.scooter.appliesChanges = false
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        XCTAssertNil(rig.row("cruise_control")?.chip, "no pill while it waits")
        rig.run(8)
        XCTAssertEqual(rig.forward.outcomes.last, .notConfirmed(feature: "cruise_control", lastRead: 0, logged: .READBACK_OTHER))
        XCTAssertEqual(rig.row("cruise_control")?.chip, "Not confirmed")
        XCTAssertNil(rig.row("cruise_control")?.note, "the pill, not the sub-line")
    }

    /// A change queued behind a read, then refused by the gate when its turn came (the scooter started moving): the tap
    /// was sent, so the row says why (Android's notice) beside its Not confirmed pill (RESULT_CANCELLED), and nothing went
    /// out. Review F08 at ea1068d3.
    func testAQueuedChangeTheGateCancelsSaysWhy() {
        let rig = open()
        rig.scene.scooter.writeDelayMs = 1_000
        let before = rig.scene.scooter.written.count
        while rig.scene.scooter.written.count == before { rig.clock.advance(10) }
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty, "queued behind the read")
        // The scooter reports itself moving before the read's reply frees the link.
        rig.scene.scooter.push(0x92, [0, 0, 1, 150, 0])
        rig.clock.advance(1_500)
        guard case .cancelled(feature: "cruise_control", reason: let reason?)? = rig.forward.outcomes.last else {
            return XCTFail("not cancelled by the gate: \(rig.forward.outcomes)")
        }
        XCTAssertEqual(reason, .moving)
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty, "nothing sent")
        let row = rig.row("cruise_control")!
        XCTAssertFalse(row.pending)
        XCTAssertEqual(row.chip, "Not confirmed")
        XCTAssertEqual(row.note, ControlsText.reasonMoving, "the row says why")
        XCTAssertEqual(row.note, "Bring the scooter to a stop first")
        XCTAssertEqual(row.dropped, "Bring the scooter to a stop first")
    }

    /// The same cancellation with the choice sheet open: its status line gives the gate's words, not a bare Not confirmed
    /// (#755 review round 2).
    func testTheChoiceSheetSaysWhyTheGateCancelledItsChange() {
        let rig = open()
        var sheet = ChoiceSheetState()
        rig.scene.scooter.writeDelayMs = 1_000
        let before = rig.scene.scooter.written.count
        while rig.scene.scooter.written.count == before { rig.clock.advance(10) }
        let row = rig.row("cruise_control")!
        guard case .send(let value) = sheet.choose(1, row: row) else { return XCTFail("cruise already on") }
        sheet.tried(value, rig.panel.change("cruise_control", to: value))
        XCTAssertTrue(sheet.sent)
        rig.scene.scooter.push(0x92, [0, 0, 1, 150, 0])
        rig.clock.advance(1_500)
        sheet.refresh(rig.row("cruise_control")!)
        XCTAssertFalse(sheet.done)
        XCTAssertEqual(sheet.status(rig.row("cruise_control")!, live: true)?.text, "Bring the scooter to a stop first")
        XCTAssertEqual(sheet.status(rig.row("cruise_control")!, live: true)?.failure, true)
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty, "nothing sent")
    }

    /// The top speed card's status: no "Confirming…" for a tapped speed (its bars spin instead), its failure after.
    func testTopSpeedSaysNothingWhileItsBarsSpin() {
        let rig = open()
        guard let speed = rig.row("maximum_speed"), speed.kind == .topSpeed else { return XCTFail("no top speed card") }
        XCTAssertEqual(speed.options.count, 4)
        let other = speed.options.first { $0.value != speed.current }!.value
        rig.scene.scooter.appliesChanges = false
        guard case .sent = rig.panel.change("maximum_speed", to: other) else { return XCTFail("top speed refused") }
        rig.clock.advance(1_000)
        let waiting = rig.row("maximum_speed")!
        XCTAssertTrue(waiting.waiting)
        XCTAssertEqual(waiting.pendingValue, other, "the tapped button's bars spin")
        XCTAssertNil(waiting.note)
        rig.run(8)
        XCTAssertEqual(rig.row("maximum_speed")?.note, "Not confirmed")
        XCTAssertNil(rig.row("maximum_speed")?.chip, "the card's status line, not a row pill")
    }

    // MARK: the choice sheet

    func testTheChoiceSheetClosesOnTheConfirmedReadback() {
        let rig = open()
        var sheet = ChoiceSheetState()
        let ers = rig.row("energy_recovery")!
        XCTAssertTrue(ChoiceSheetRule.compact(key: ers.key, labels: ers.options.map(\.label)), "four short levels: segmented")
        XCTAssertEqual(sheet.choose(ers.current!, row: ers), .close, "the scooter's own value closes it")
        guard case .send(let value) = sheet.choose(60, row: ers) else { return XCTFail("not sent") }
        sheet.tried(value, rig.panel.change(ers.key, to: value))
        XCTAssertTrue(sheet.sent)
        let waiting = rig.row("energy_recovery")!
        sheet.refresh(waiting)
        XCTAssertEqual(sheet.shown(waiting), 60, "the chosen value while it waits")
        XCTAssertFalse(sheet.enabled(waiting, live: true, busy: true))
        XCTAssertFalse(sheet.waitLine(waiting), "no waiting line in the first second")
        XCTAssertEqual(sheet.choose(80, row: waiting), .ignore, "one change from a sheet at a time")
        rig.run(1)
        sheet.refresh(rig.row("energy_recovery")!)
        XCTAssertTrue(sheet.done)
    }

    func testTheChoiceSheetSaysAFailureAndStaysOpen() {
        let rig = open()
        rig.scene.scooter.appliesChanges = false
        var sheet = ChoiceSheetState()
        guard case .send(let value) = sheet.choose(60, row: rig.row("energy_recovery")!) else { return XCTFail("not sent") }
        sheet.tried(value, rig.panel.change("energy_recovery", to: value))
        rig.clock.advance(1_000)
        let waiting = rig.row("energy_recovery")!
        sheet.refresh(waiting)
        XCTAssertTrue(sheet.waitLine(waiting), "a second on: Confirming…")
        rig.run(8)
        let after = rig.row("energy_recovery")!
        sheet.refresh(after)
        XCTAssertFalse(sheet.done)
        XCTAssertEqual(sheet.status(after, live: rig.session.state == .ready)?.text, "Not confirmed")
        XCTAssertEqual(sheet.status(after, live: true)?.failure, true)
        XCTAssertNil(sheet.target)
    }

    func testTheChoiceSheetSaysARefusal() {
        let rig = open()
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        var sheet = ChoiceSheetState()
        let ers = rig.row("energy_recovery")!
        sheet.tried(60, rig.panel.change(ers.key, to: 60))
        XCTAssertFalse(sheet.sent)
        XCTAssertEqual(sheet.status(ers, live: true)?.text, "Wait for the current change to finish.")
        var idle = ChoiceSheetState()
        XCTAssertEqual(idle.status(ers, live: false)?.text, "Not connected")
        idle.tried(60, .alreadySet)
        XCTAssertTrue(idle.done)
    }

    // MARK: the slider sheet

    func testTheSliderSheetOffersOnlyTheRowsValuesAndReloadsAChangedReadback() {
        let rig = open()
        // The US UT5 MAX's number rows (its Speed limit is Experimental there): the first slider it offers.
        let sliders = rig.panel.snapshot().sections.flatMap(\.rows).filter { $0.kind == .slider }
        guard let limit = sliders.first(where: { $0.sliderSheet && $0.current != nil && $0.options.count > 2 }) else {
            return XCTFail("no slider row: \(sliders.map(\.key))")
        }
        XCTAssertTrue(limit.sliderSheet, "the UT5 MAX catalogue's slider: no explicit value list")
        let values = limit.options.map(\.value)
        XCTAssertTrue(values.allSatisfy { limit.options.map(\.value).contains($0) })
        var sheet = SliderSheetState(current: limit.current!)
        XCTAssertEqual(SliderSheetState.index(of: limit.current!, in: values), values.firstIndex(of: limit.current!))
        sheet.selected = values[min(values.count - 1, 2)]
        XCTAssertEqual(sheet.apply(live: false, latest: nil), .notConnected)
        XCTAssertEqual(sheet.error, "Not connected")
        // The scooter's value changed underneath: reload to it, send nothing.
        XCTAssertEqual(sheet.apply(live: true, latest: values[1]), .reloaded)
        XCTAssertEqual(sheet.selected, values[1])
        XCTAssertNil(sheet.error)
        XCTAssertEqual(sheet.reloads, 1)
        sheet.selected = values[0]
        XCTAssertEqual(sheet.apply(live: true, latest: values[1]), .send(values[0]))
        XCTAssertFalse(sheet.tried(.refused(.busy, ControlsText.reasonBusy)))
        XCTAssertEqual(sheet.error, "Wait for the current change to finish.")
        XCTAssertTrue(sheet.tried(rig.panel.change(limit.key, to: values[0] == limit.current ? values[1] : values[0])), "sent: the sheet closes")
    }
}
