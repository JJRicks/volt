// Clean's draggable charge track on the iPhone (ChargeBarController, ChargeBarFacts; Android's ChargeBar): the mark is
// the simulated UT5 MAX's charge limit; a sideways drag from the mark snaps to the control's choices and commits once on
// the lift through the Charge limit control (the simulated scooter reads it back); up or down first, or a touch away from
// the mark, never moves it; VoiceOver's increment commits one step; a refused gate says the control's words. A
// ManualScheduler drives the simulated scooter; no real time.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class ChargeBarTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var bar: ChargeBarController!
    private var said: [String] = []
    /// A 300 pt track from 3 to 297, its line at y 30.
    private let start: Float = 3, end: Float = 297, barY: Float = 30

    override func setUp() {
        HeldSecurityNotice.shared.clear()
        suite = "volt-charge-bar-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        bar = ChargeBarController()
        bar.model = model
        bar.notify = { [unowned self] in self.said.append($0) }
    }

    override func tearDown() {
        model.exitSimulation()
        settings.removePersistentDomain(forName: suite)
    }

    private func facts() -> ChargeBarFacts {
        ChargeBarFacts.read(model.connection, alerts: model.chargeAlerts.settings, alertsOffered: model.chargeAlerts.offered,
                            estimateLimit: nil, simulatedAlert: bar.simulatedAlert)
    }

    /// The simulated scooter answers for `ms`; the bar reads it as Home's refresh does.
    private func run(_ ms: Int64 = 1_000) {
        var left = ms
        while left > 0 { clock.advance(250); left -= 250; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        model.connection?.refresh()
        bar.update(facts())
    }

    private func charging(limit: Int = 80) {
        _ = model.startSimulation(charge: SimulationScene.Charge(startPercent: 60, limit: limit))
        run(4_000)
    }

    private func x(_ percent: Int) -> Float { ChargeBarDrag.x(Double(percent), start, end, rtl: false) }

    func testTheMarkIsTheLimitAndADragWritesIt() throws {
        charging()
        let f = bar.facts
        XCTAssertEqual(f.kind, ChargeBarDrag.LIMIT)
        XCTAssertEqual(f.value, 80)
        XCTAssertFalse(f.allowed.isEmpty)
        XCTAssertTrue(f.allowed.contains(90), "\(f.allowed)")
        XCTAssertEqual(f.gate, .ok, String(describing: f.blocked))
        XCTAssertEqual(bar.drawn, 80)
        // Down on the mark, sideways to 90, lift.
        XCTAssertTrue(bar.down(x(80) + 2, barY + 4, start: start, end: end, barY: barY, rtl: false))
        bar.move(x(80) + 20, barY + 6, start: start, end: end, rtl: false)
        XCTAssertTrue(bar.held, "a sideways move past the slop holds the mark")
        bar.move(x(90) + 2, barY + 6, start: start, end: end, rtl: false)
        XCTAssertEqual(bar.drawn, 90)
        XCTAssertGreaterThan(bar.ticks, 0, "a tick per step")
        bar.up()
        XCTAssertFalse(bar.held)
        XCTAssertEqual(bar.confirms, 1, "a changed release confirms")
        XCTAssertTrue(bar.pending, "the write waits for the scooter")
        XCTAssertEqual(bar.drawn, 90, "the mark stays at the asked value while it waits")
        XCTAssertFalse(bar.live, "a waiting mark takes no drag")
        // The simulated scooter reads it back: kept.
        run(3_000)
        XCTAssertFalse(bar.pending)
        XCTAssertEqual(bar.facts.value, 90)
        XCTAssertEqual(bar.drawn, 90)
        XCTAssertTrue(said.isEmpty, "\(said)")
    }

    func testUpOrDownFirstOrAwayFromTheMarkNeverMovesIt() {
        charging()
        // Away from the mark (more than 28 pt): not taken.
        XCTAssertFalse(bar.down(x(80) + 40, barY, start: start, end: end, barY: barY, rtl: false))
        // Outside the band (more than 30 above the line): not taken.
        XCTAssertFalse(bar.down(x(80), barY - 31, start: start, end: end, barY: barY, rtl: false))
        // On the mark, but up first: the page keeps it.
        XCTAssertTrue(bar.down(x(80), barY, start: start, end: end, barY: barY, rtl: false))
        bar.move(x(80) + 3, barY - 20, start: start, end: end, rtl: false)
        bar.move(x(95), barY - 20, start: start, end: end, rtl: false)
        bar.up()
        XCTAssertFalse(bar.held)
        XCTAssertEqual(bar.drawn, 80)
        XCTAssertEqual(bar.confirms, 0)
        XCTAssertFalse(bar.pending)
        // Back where it began: nothing commits.
        XCTAssertTrue(bar.down(x(80), barY, start: start, end: end, barY: barY, rtl: false))
        bar.move(x(90), barY, start: start, end: end, rtl: false)
        bar.move(x(80), barY, start: start, end: end, rtl: false)
        bar.up()
        XCTAssertEqual(bar.confirms, 0, "a spring back is silent")
        XCTAssertFalse(bar.pending)
    }

    func testRightToLeftMirrorsTheDrag() {
        charging()
        let rx = ChargeBarDrag.x(80, start, end, rtl: true)
        XCTAssertTrue(bar.down(rx, barY, start: start, end: end, barY: barY, rtl: true))
        // Leftward is up the scale right to left.
        bar.move(ChargeBarDrag.x(90, start, end, rtl: true), barY, start: start, end: end, rtl: true)
        XCTAssertEqual(bar.drawn, 90)
        bar.cancel()
        XCTAssertEqual(bar.drawn, 80, "a cancel puts the mark back and commits nothing")
        XCTAssertFalse(bar.pending)
    }

    func testVoiceOverStepsCommitOneStep() {
        charging()
        let next = ChargeBarDrag.step(80, 1, bar.facts.allowed)
        bar.step(1)
        XCTAssertEqual(bar.current, next)
        XCTAssertTrue(bar.pending)
        // While the write waits, another step is refused in Quick access's words.
        bar.step(1)
        XCTAssertEqual(said.last, TextCatalog.string("main_quick_wait_change"))
        XCTAssertEqual(bar.rejects, 1)
        run(3_000)
        XCTAssertFalse(bar.pending)
        XCTAssertEqual(bar.facts.value, next)
    }

    func testNoScooterNoMarkAndTheGatesSpeakTheControlsWords() {
        bar.update(facts())
        XCTAssertEqual(bar.facts.kind, ChargeBarDrag.NONE)
        XCTAssertFalse(bar.hasMark)
        XCTAssertFalse(bar.down(150, barY, start: start, end: end, barY: barY, rtl: false))
        XCTAssertEqual(ChargeBarFacts.message(.busy, nil), TextCatalog.string("main_quick_wait_change"))
        XCTAssertEqual(ChargeBarFacts.message(.notConnected, nil), TextCatalog.string("main_quick_connect_change"))
        XCTAssertEqual(ChargeBarFacts.message(.parked, nil), ControlsText.stopToChange)
        XCTAssertNil(ChargeBarFacts.message(.ok, nil))
        XCTAssertNil(ChargeBarFacts.message(.same, nil))
    }

    // MARK: #796 r1

    /// The touch the drag gesture reports, from a start point (the bar's points).
    private func touch(from sx: Float, to x: Float, y: Float? = nil) {
        bar.touch(startX: sx, startY: barY + 4, x: x, y: y ?? barY + 6, start: start, end: end, barY: barY, rtl: false)
    }

    /// P2 1: the limit's gate closes mid-drag (a Keep-on write makes the control busy): the drag ends, and when the gate
    /// reopens the same finger moving on never starts it again, nor does its lift write (Android's cancelDrag).
    func testADragCancelledByTheGateNeverRestartsUnderTheSameFinger() {
        charging()
        let sx = x(80) + 2
        touch(from: sx, to: x(80) + 20)
        touch(from: sx, to: x(90) + 2)
        XCTAssertTrue(bar.held)
        XCTAssertEqual(bar.drawn, 90)
        var busy = facts()
        busy.gate = .busy
        bar.update(busy)
        XCTAssertFalse(bar.held, "the drag ends")
        XCTAssertEqual(bar.drawn, 80, "the mark goes back")
        bar.update(facts())
        XCTAssertEqual(bar.facts.gate, .ok, "the gate open again")
        touch(from: sx, to: x(95))
        XCTAssertFalse(bar.held, "the same touch never drags again")
        XCTAssertEqual(bar.drawn, 80)
        bar.lifted()
        XCTAssertEqual(bar.confirms, 0, "its lift writes nothing")
        XCTAssertFalse(bar.pending)
        // A new touch drags as ever.
        touch(from: x(80) + 1, to: x(80) + 20)
        XCTAssertTrue(bar.held)
        bar.cancel(fingerDown: false)
    }

    /// P2 2: a touch the system cancels (no lift) commits nothing and leaves nothing behind: the mark goes back, and the
    /// next touch starts afresh from its own start, never carrying on from the old one.
    func testATouchTheSystemCancelsNeverCommits() {
        charging()
        let sx = x(80) + 2
        touch(from: sx, to: x(90) + 2)
        XCTAssertEqual(bar.drawn, 90)
        bar.touchCancelled()
        XCTAssertFalse(bar.held)
        XCTAssertEqual(bar.drawn, 80)
        XCTAssertFalse(bar.pending)
        // Volt leaving the foreground mid-drag: the same.
        touch(from: sx, to: x(90) + 2)
        bar.cancel(fingerDown: true)
        XCTAssertEqual(bar.drawn, 80)
        touch(from: sx, to: x(95))
        XCTAssertFalse(bar.held, "the rest of that touch is ignored")
        // Its end never came (the system took it): a new touch near the mark, moved a little, is a fresh grab that hasn't
        // passed the slop, and its lift writes nothing.
        touch(from: x(80) - 1, to: x(80) + 3)
        XCTAssertFalse(bar.held)
        XCTAssertEqual(bar.drawn, 80)
        bar.lifted()
        XCTAssertEqual(bar.confirms, 0)
        XCTAssertFalse(bar.pending)
        // A drag whose end never came, then a new touch elsewhere on the mark: the old one goes, nothing is written.
        touch(from: sx, to: x(90) + 2)
        XCTAssertTrue(bar.held)
        touch(from: x(80) - 3, to: x(80) - 3)
        XCTAssertFalse(bar.held)
        XCTAssertEqual(bar.drawn, 80)
        bar.lifted()
        XCTAssertEqual(bar.confirms, 0)
    }

    /// #936 F01: the bar's width changes under a held finger (the iPhone Duo folded or turned): the drag ends, its lift
    /// writes nothing, and the rest of that touch never drags again; a new touch drags as ever.
    func testAWidthChangeMidDragNeverCommits() {
        charging()
        let sx = x(80) + 2
        touch(from: sx, to: x(90) + 2)
        XCTAssertTrue(bar.held)
        XCTAssertEqual(bar.drawn, 90)
        bar.widthChanged()
        XCTAssertFalse(bar.held, "the drag ends")
        XCTAssertEqual(bar.drawn, 80, "the mark goes back")
        touch(from: sx, to: x(95))
        XCTAssertFalse(bar.held, "the same finger never drags again")
        bar.lifted()
        XCTAssertEqual(bar.confirms, 0, "its lift writes nothing")
        XCTAssertFalse(bar.pending)
        bar.widthChanged()
        XCTAssertEqual(bar.drawn, 80, "with no drag a width change changes nothing")
        touch(from: x(80) + 1, to: x(80) + 20)
        XCTAssertTrue(bar.held, "a new touch drags")
        bar.cancel(fingerDown: false)
    }

    /// #796 r2 F02/F03: the connection says a limit write's failure when the change ends, whatever is on screen: the bar
    /// gone (charging view left, scooter unplugged) and never coming back still hears it, once, in the control's words.
    func testAWriteThatFailsAfterTheBarWentStillSaysSo() {
        charging()
        model.connection?.onChangeWords = { [unowned self] in self.said.append($1) }
        model.connection?.simulationScene?.scooter.acknowledgesChanges = false
        touch(from: x(80) + 2, to: x(90) + 2)
        bar.lifted()
        XCTAssertTrue(bar.pending)
        bar.reset()
        XCTAssertTrue(said.isEmpty)
        // The bar never returns: only the connection runs.
        var left: Int64 = 9_000
        while left > 0 { clock.advance(250); left -= 250; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        XCTAssertEqual(said, [ControlsText.chipNotConfirmed], "said once, by the connection")
        // A bar that comes back says nothing more.
        run(1_000)
        XCTAssertEqual(said.count, 1, "\(said)")
    }

    /// #796 r2 F02: a bar write that held says nothing, and a later change from elsewhere (Battery & charging's row) is
    /// never judged as the bar's: no "Not confirmed" when the bar returns.
    func testAWriteThatHeldIsNeverCalledNotConfirmedLater() {
        charging()
        model.connection?.onChangeWords = { [unowned self] in self.said.append($1) }
        touch(from: x(80) + 2, to: x(90) + 2)
        bar.lifted()
        bar.reset()
        var left: Int64 = 4_000
        while left > 0 { clock.advance(250); left -= 250; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        model.connection?.refresh()
        XCTAssertEqual(facts().value, 90, "the bar's write held")
        _ = model.connection?.change(ChargeBarFacts.key, to: 100)
        run(4_000)
        run(1_000)
        XCTAssertEqual(bar.drawn, 100)
        XCTAssertTrue(said.isEmpty, "\(said)")
    }

    /// P3: the percent goes through the catalog, and VoiceOver says a limit the scooter stopped reporting is last known.
    func testThePercentAndALastKnownLimitInTheControlsWords() {
        charging()
        XCTAssertEqual(bar.facts.valueText(85), ChargingText.percent("85"))
        XCTAssertFalse(bar.spokenValue.contains(ControlsText.lastKnownValue("")), bar.spokenValue)
        var stale = facts()
        stale.lastKnown = true
        bar.update(stale)
        XCTAssertEqual(bar.spokenValue, ControlsText.lastKnownValue(ChargingText.percent("80")))
        // #796 r2 F01: another write pending (Battery & charging's row) doesn't hide it; the Controls row says it too.
        stale.otherPending = true
        bar.update(stale)
        XCTAssertTrue(bar.spokenValue.hasPrefix(ControlsText.lastKnownValue(ChargingText.percent("80"))), bar.spokenValue)
    }

    /// #1037 r1 F01: the limit's note is spoken as the Controls row speaks it (Android's ChargeBar → words.stateNote →
    /// MainActivity.rowStateNote): "80%, unconfirmed here" in English, as on the row, never "80%, Unconfirmed here".
    func testTheLimitNoteIsSpokenAsTheControlsRowSaysIt() {
        charging()
        let note = TextCatalog.string("main_row_unconfirmed")
        var noted = facts()
        noted.note = note
        bar.update(noted)
        XCTAssertEqual(bar.spokenValue, ChargingText.percent("80") + ControlsText.rowStateNote(note))
        XCTAssertTrue(SearchFold.legacy, "the app tests run in English")
        XCTAssertTrue(bar.spokenValue.hasSuffix(ControlsText.stateNote(note.lowercased(with: SearchFold.root))), bar.spokenValue)
        XCTAssertFalse(bar.spokenValue.contains(note), "the row's capital U: \(bar.spokenValue)")
    }

    // MARK: #844 round 1

    /// F01/F02: a control's failure words wait while they can't be seen (a sheet up, Volt not in front) and then show
    /// once, in Home's message, however long that takes (rides.notify alone clears after 2 s, seen or not).
    func testAFailureWaitsUntilItCanBeSeenThenShowsOnce() {
        charging()
        var hidden = true
        let held = HeldSecurityNotice.shared
        held.presenting = { hidden }
        held.poll = 0.02
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        model.connection?.simulationScene?.scooter.acknowledgesChanges = false
        touch(from: x(80) + 2, to: x(90) + 2)
        bar.lifted()
        bar.reset()
        var left: Int64 = 9_000
        while left > 0 { clock.advance(250); left -= 250; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        XCTAssertEqual(held.held, ControlsText.chipNotConfirmed, "held while it can't be seen")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNil(model.rides.message, "not shown behind the sheet")
        hidden = false
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while model.rides.message == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(model.rides.message?.text, ControlsText.chipNotConfirmed, "shown once it can be seen")
        XCTAssertNil(held.held)
    }

    /// F04: a bar rebuilt while its write is in flight (Home left and back) shows and speaks the value that write asked
    /// for as the one confirming, not the old limit; when the write fails, the mark goes back and the connection says so.
    func testABarRebuiltMidWriteShowsTheValueBeingConfirmed() {
        charging()
        model.connection?.onChangeWords = { [unowned self] in self.said.append($1) }
        model.connection?.simulationScene?.scooter.acknowledgesChanges = false
        touch(from: x(80) + 2, to: x(90) + 2)
        bar.lifted()
        run(1_000)
        bar.reset()
        let again = ChargeBarController()
        again.model = model
        again.notify = { [unowned self] in self.said.append($0) }
        again.update(facts())
        XCTAssertTrue(again.pending)
        XCTAssertEqual(again.drawn, 90, "the value being confirmed")
        XCTAssertTrue(again.spokenValue.hasPrefix(ChargingText.percent("90")), again.spokenValue)
        var left: Int64 = 9_000
        while left > 0 { clock.advance(250); left -= 250; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        model.connection?.refresh()
        again.update(facts())
        XCTAssertFalse(again.pending)
        XCTAssertEqual(again.drawn, 80)
        XCTAssertEqual(said, [ControlsText.chipNotConfirmed])
        // A new bar after that write ended takes nothing from it.
        let third = ChargeBarController()
        third.model = model
        third.update(facts())
        XCTAssertFalse(third.pending)
    }

    /// F05: a change the session finishes at once, before change() returns (a readmit cancel on a status gone stale), is
    /// still watched: its failure is said once, and nothing is left behind as in flight.
    func testAChangeFinishedAtOnceIsStillSaid() throws {
        charging()
        let c = try XCTUnwrap(model.connection)
        c.onChangeWords = { [unowned self] in self.said.append($1) }
        let session = try XCTUnwrap(c.session)
        c.willSendChange = { feature in
            c.sessionChangeFinished(session, .cancelled(feature: feature, reason: nil))
        }
        _ = c.change(ChargeBarFacts.key, to: 90, announce: true)
        c.willSendChange = nil
        XCTAssertEqual(said, [ControlsText.chipNotConfirmed], "said once")
        let refused = c.change(ChargeBarFacts.key, to: 80, announce: true)
        if case .sent = refused {} else { XCTAssertNil(c.announcedTarget(ChargeBarFacts.key), "a change not sent isn't watched") }
    }

    /// F03: a message replacing one still showing (a control's failure over a ride refusal) is announced too, not only
    /// the first one to appear.
    func testAMessageReplacingAnotherIsAnnounced() {
        var spoken: [String] = []
        let saved = RideMessageVoice.post
        RideMessageVoice.post = { spoken.append($0) }
        defer { RideMessageVoice.post = saved }
        let host = UIHostingController(rootView: RideOverlay().environmentObject(model))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        model.rides.notify("first")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        model.rides.notify(ControlsText.chipNotConfirmed)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(spoken, ["first", ControlsText.chipNotConfirmed])
    }

    // MARK: #852 round 1

    /// A newer change of the feature sent withdraws its older failure words still waiting: a held "Not confirmed" never
    /// shows after a later change (which may well hold).
    func testANewerChangeWithdrawsWaitingFailureWords() throws {
        charging()
        let held = HeldSecurityNotice.shared
        var hidden = true
        held.presenting = { hidden }
        held.poll = 0.02
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        model.connection?.simulationScene?.scooter.acknowledgesChanges = false
        touch(from: x(80) + 2, to: x(90) + 2)
        bar.lifted()
        var left: Int64 = 9_000
        while left > 0 { clock.advance(250); left -= 250; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        XCTAssertEqual(held.held, ControlsText.chipNotConfirmed, "waiting")
        model.connection?.simulationScene?.scooter.acknowledgesChanges = true
        run(4_000)
        let request = try XCTUnwrap(model.connection).change(ChargeBarFacts.key, to: 100)
        guard case .sent = request else { return XCTFail("\(request)") }
        XCTAssertNil(held.held, "withdrawn by the newer change")
        hidden = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNotEqual(model.rides.message?.text, ControlsText.chipNotConfirmed)
    }

    /// One holder for Security and control notices: both waiting behind a sheet are shown in the order they came, each
    /// on the line in turn, never one over the other at once.
    func testSecurityAndControlNoticesTakeTurns() {
        let held = HeldSecurityNotice.shared
        var hidden = true
        held.presenting = { hidden }
        held.poll = 0.02
        held.spacing = 0.3
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5; held.spacing = nil }
        var shown: [String] = []
        held.show("security words") { shown.append($0) }
        held.show(control: ChargeBarFacts.key, ControlsText.chipRejected) { shown.append($0) }
        held.show(control: ChargeBarFacts.key, ControlsText.chipNotConfirmed) { shown.append($0) }
        XCTAssertEqual(held.held, ControlsText.chipNotConfirmed, "one slot per feature: the newest")
        hidden = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        XCTAssertEqual(shown, ["security words"], "the first, alone on the line")
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while shown.count < 2 && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(shown, ["security words", ControlsText.chipNotConfirmed], "then the next, after its turn")
        XCTAssertNil(held.held)
    }

    // MARK: #888 round 1

    /// F02: a notice released after another's turn waits while the line shows a newer message the holder didn't put
    /// there (a Security row's explanation, said at once), rather than cutting it short; it shows once the line is free.
    func testAReleasedNoticeWaitsForANewerMessageOnTheLine() {
        let held = HeldSecurityNotice.shared
        var hidden = true
        var line: Int?
        var serial = 0
        let savedLine = held.lineSerial
        held.presenting = { hidden }
        held.poll = 0.02
        held.spacing = 0.2
        held.lineSerial = { line }
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5; held.spacing = nil; held.lineSerial = savedLine }
        var shown: [String] = []
        func say(_ text: String) { shown.append(text); serial += 1; line = serial }
        held.show("security words") { say($0) }
        held.show(control: ChargeBarFacts.key, ControlsText.chipNotConfirmed) { say($0) }
        hidden = false
        let first = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while shown.isEmpty && Date() < first { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(shown, ["security words"])
        // The Security row's explanation, said at once while the next notice waits its turn.
        say("explanation")
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(shown, ["security words", "explanation"], "the waiting notice doesn't cut the newer message short")
        XCTAssertEqual(held.held, ControlsText.chipNotConfirmed)
        line = nil // the explanation's time is over
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while shown.count < 3 && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(shown, ["security words", "explanation", ControlsText.chipNotConfirmed], "then it shows")
        XCTAssertNil(held.held)
    }

    /// F03: a change the session ends inside its own send (a readmit cancel in begin's pump) keeps its own failure words
    /// waiting: the same change's request withdraws only older words.
    func testAChangeEndedInsideItsOwnSendKeepsItsFailureWaiting() throws {
        charging()
        let held = HeldSecurityNotice.shared
        var hidden = true
        held.presenting = { hidden }
        held.poll = 0.02
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5 }
        let c = try XCTUnwrap(model.connection)
        let session = try XCTUnwrap(c.session)
        c.willSendChange = { feature in c.sessionChangeFinished(session, .cancelled(feature: feature, reason: nil)) }
        let request = c.change(ChargeBarFacts.key, to: 90, announce: true)
        c.willSendChange = nil
        guard case .sent = request else { return XCTFail("\(request)") }
        XCTAssertEqual(held.held, ControlsText.chipNotConfirmed, "its own failure still waits")
        hidden = false
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while model.rides.message == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(model.rides.message?.text, ControlsText.chipNotConfirmed, "and is seen")
    }

    /// A message drawn by two overlays at once (the app's and a sheet's) is announced once; a new one is announced too.
    func testAMessageDrawnTwiceIsAnnouncedOnce() {
        var spoken: [String] = []
        let saved = RideMessageVoice.post
        RideMessageVoice.post = { spoken.append($0) }
        defer { RideMessageVoice.post = saved }
        let host = UIHostingController(rootView: VStack { RideOverlay(); RideOverlay() }.environmentObject(model))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        model.rides.notify("first")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        model.rides.notify(ControlsText.chipNotConfirmed)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(spoken, ["first", ControlsText.chipNotConfirmed])
    }
}
