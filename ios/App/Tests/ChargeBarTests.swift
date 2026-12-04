// Clean's draggable charge track on the iPhone (ChargeBarController, ChargeBarFacts; Android's ChargeBar): the mark is
// the simulated UT5 MAX's charge limit; a sideways drag from the mark snaps to the control's choices and commits once on
// the lift through the Charge limit control (the simulated scooter reads it back); up or down first, or a touch away from
// the mark, never moves it; VoiceOver's increment commits one step; a refused gate says the control's words. A
// ManualScheduler drives the simulated scooter; no real time.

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
}
