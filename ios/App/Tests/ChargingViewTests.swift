// The dashboard's charging view over the simulated scooter's charge (SimulationScene.Charge): the connection runs one
// ChargeEstimator in Android's order, and what it shows matches a separate ChargeEstimator fed the same frames.
import XCTest
import VoltKit
@testable import Volt

final class ChargingViewTests: XCTestCase {
    private func simulation(_ charge: SimulationScene.Charge, defaults: UserDefaults = .standard)
        -> (ScooterConnection, ManualScheduler, () -> [ChargeEstimator.Frame]) {
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock, charge: charge),
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) },
                                  defaults: defaults)
        var frames: [ChargeEstimator.Frame] = []
        c.onChargeFrame = { frames.append($0) }
        c.start()
        return (c, clock, { frames })
    }

    /// Advances the simulation a second at a time (its reports come once a second).
    private func run(_ clock: ManualScheduler, seconds: Int) { for _ in 0..<seconds { clock.advance(1_000) } }

    /// What a separate estimator, fed the frames the connection observed (each one then estimated, as the connection
    /// does on every reading), shows now: the same ChargingDisplay.
    private func expected(_ c: ScooterConnection, _ clock: ManualScheduler, _ frames: [ChargeEstimator.Frame]) -> ChargingDisplay? {
        let reference = ChargeEstimator(setup: c.chargeEstimator!.setup)
        for f in frames { reference.observe(f); _ = reference.estimate(f) }
        let frame = ChargeFrames.frame(c.session!.telemetry, nowMs: clock.nowMs, linkUp: c.phase == .ready)
        // The simulation shows the computed estimate, as Android never holds it at plug-in while simulating.
        let d = c.session!.descriptor
        return ChargingDisplay.make(reference.estimate(frame).computed, level: frame.soc, noChargeLimit: ModelRegistry.noChargeLimit(d),
                                    alertsOffered: ChargeAlertPolicy.offered(d), slowdown: reference.slowdownState(clock.nowMs))
    }

    /// expected(), kept up as the charge goes: the separate estimator takes only the frames it hasn't seen yet, each
    /// observed and then estimated as the connection does, and is asked once for each check, as c.refresh() asks the
    /// connection's. A whole charge checked every minute then costs each frame once, not once per minute (rebuilding
    /// the estimator from the first frame every minute was most of this class's time on GitHub's runner).
    private final class Following {
        private var reference: ChargeEstimator?
        private var fed = 0

        func display(_ c: ScooterConnection, _ clock: ManualScheduler, _ frames: [ChargeEstimator.Frame]) -> ChargingDisplay? {
            let reference = self.reference ?? ChargeEstimator(setup: c.chargeEstimator!.setup)
            self.reference = reference
            for f in frames[fed...] { reference.observe(f); _ = reference.estimate(f) }
            fed = frames.count
            let frame = ChargeFrames.frame(c.session!.telemetry, nowMs: clock.nowMs, linkUp: c.phase == .ready)
            let d = c.session!.descriptor
            return ChargingDisplay.make(reference.estimate(frame).computed, level: frame.soc, noChargeLimit: ModelRegistry.noChargeLimit(d),
                                        alertsOffered: ChargeAlertPolicy.offered(d), slowdown: reference.slowdownState(clock.nowMs))
        }
    }

    func testEarlyChargeShowsTheTimeToFull() throws {
        let (c, clock, frames) = simulation(.init(startPercent: 22.3, limit: 100))
        run(clock, seconds: 90)
        XCTAssertEqual(c.phase, .ready)
        c.refresh()
        let shown = try XCTUnwrap(c.charging, "charging: the view shows")
        XCTAssertEqual(shown, expected(c, clock, frames()), "the time matches ChargeEstimator for the same frames")
        XCTAssertFalse(shown.two, "no limit: one reading")
        XCTAssertEqual(shown.readings[0].labels, ["Time to full (est.)", "Time to full (est.)", "To full (est.)"])
        let minutes = try XCTUnwrap(shown.readings[0].minutes)
        XCTAssertEqual(shown.readings[0].value, ChargingDisplay.duration(minutes))
        XCTAssertTrue(shown.readings[0].value.hasPrefix("≈ ") && shown.readings[0].value.contains("h "), shown.readings[0].value)
        XCTAssertGreaterThan(minutes, 120, "78% of a 13 Ah pack at about 2 A takes hours")
        XCTAssertEqual(shown.pill, .charging)
        XCTAssertEqual(shown.pillRungs, ["Charging"])
        XCTAssertNotNil(shown.watts)
        XCTAssertNil(shown.limit)
        XCTAssertEqual(c.chargeEstimator?.setup.referenceProduct, 2538, "the simulated UT5 MAX's reference")
        XCTAssertEqual(c.chargeEstimator?.setup.profile, "simulation")
    }

    func testMidChargeToALimitHasTwoReadingsAndSwitches() throws {
        let suite = "ChargingViewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (c, clock, frames) = simulation(.init(startPercent: 55.4, limit: 80), defaults: defaults)
        run(clock, seconds: 90)
        c.refresh()
        let shown = try XCTUnwrap(c.charging)
        XCTAssertEqual(shown, expected(c, clock, frames()))
        XCTAssertTrue(shown.two)
        XCTAssertEqual(shown.limit, 80)
        XCTAssertEqual(shown.pill, .limit)
        XCTAssertEqual(shown.pillRungs, ["Charging · limit 80%"])
        XCTAssertEqual(shown.readings[0].labels[0], "Time to 80%")
        XCTAssertEqual(shown.readings[1].labels[0], "Time to 100%", "beside the limit, the plain 100% time")
        let toLimit = try XCTUnwrap(shown.readings[0].minutes), toFull = try XCTUnwrap(shown.readings[1].minutes)
        XCTAssertGreaterThanOrEqual(toFull, toLimit)
        // The limit's time first, then a tap shows 100%; the simulation keeps the choice in memory only.
        XCTAssertEqual(shown.shownIndex(preferred: c.chargeTimePreferred), 0)
        c.switchChargeTime()
        XCTAssertEqual(shown.shownIndex(preferred: c.chargeTimePreferred), 1)
        c.switchChargeTime()
        XCTAssertEqual(shown.shownIndex(preferred: c.chargeTimePreferred), 0)
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(ChargeTimeReadings.KEY) }.isEmpty)
    }

    func testSavedScooterKeepsItsTimeChoice() throws {
        let suite = "ChargingViewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        defaults.set("full", forKey: ChargeTimeReadings.KEY + id.uuidString)
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: id, title: "Test", transport: SimulatedTransport(scheduler: clock), scheduler: clock,
                                  saved: { nil }, keyFor: { nil }, defaults: defaults)
        XCTAssertEqual(c.chargeTimePreferred, ChargeTimeReadings.FULL)
    }

    func testTheFinishSlowsAndTheViewEndsWithTheCharge() throws {
        let (c, clock, frames) = simulation(.init(startPercent: 96.5, limit: 100))
        run(clock, seconds: 90)
        c.refresh()
        var shown = try XCTUnwrap(c.charging)
        XCTAssertEqual(shown, expected(c, clock, frames()))
        let first = try XCTUnwrap(shown.readings[0].minutes)
        // The current-rate time for the last 3.5% at the opening current would be about 13 minutes; the tapering finish
        // takes longer, and the estimate allows for it.
        XCTAssertGreaterThan(first, 13, "the slow finish is in the time: \(shown.readings[0].value)")
        var checked = 0
        let following = Following()
        while c.charging != nil && checked < 200 {
            run(clock, seconds: 60)
            c.refresh()
            if let now = c.charging {
                XCTAssertEqual(now, following.display(c, clock, frames()), "minute \(checked)")
                // And, every ten minutes, a fresh estimator fed every frame from the first (expected()): the two
                // references agreed at every one of the 35 minutes when both ran each minute (Dec 3 2026).
                if checked % 10 == 0 { XCTAssertEqual(now, expected(c, clock, frames()), "minute \(checked), rebuilt") }
                shown = now
            }
            checked += 1
        }
        XCTAssertNil(c.charging, "at 100% the scooter stops charging: no estimate shown")
        XCTAssertEqual(c.readings.charging, false)
        XCTAssertGreaterThan(checked, 10)
    }

    func testNoEstimateWhenNotChargingOrNotLive() throws {
        let (c, clock, _) = simulation(.init(startPercent: 80, limit: 80))
        run(clock, seconds: 30)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.readings.charging, false)
        XCTAssertNil(c.charging, "a live charging state of 0: nothing shown")

        let (d, dClock, _) = simulation(.init(startPercent: 40, limit: 100))
        run(dClock, seconds: 30)
        XCTAssertNotNil(d.charging)
        d.close()
        XCTAssertNil(d.charging, "the link down: no estimate from last-known readings")
        XCTAssertNil(DashboardState(d).charging)
    }
}
