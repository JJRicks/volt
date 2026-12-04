// The simulation's three scenes (ScooterSimulation.Scene, Developer options › Scene): Parked, Riding (the 60-second
// ride loop while unlocked) and Charging (#767 r1 F08).
import XCTest
@testable import VoltKit

final class SimulationSceneTests: XCTestCase {
    private func connected(_ charge: SimulationScene.Charge = .start) -> (SimulationScene, Session, ManualScheduler) {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock, charge: charge)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        scene.scooter.session = session
        session.linkReady()
        for _ in 0..<4 { clock.advance(1_000); scene.step() }
        clock.advance(100)
        XCTAssertEqual(session.state, .ready)
        return (scene, session, clock)
    }

    private func seconds(_ n: Int, _ scene: SimulationScene, _ clock: ManualScheduler) {
        for _ in 0..<n { clock.advance(1_000); scene.step() }
        clock.advance(100)
    }

    func testTheScenesAndTheirSwitch() {
        let (scene, _, _) = connected()
        XCTAssertEqual(scene.scene, .parked, "the rider's simulation starts parked")
        scene.scene = .charging
        XCTAssertEqual(scene.scene, .charging)
        XCTAssertTrue(scene.pluggedIn)
        XCTAssertTrue(scene.charging, "78% under its 80% limit")
        scene.scene = .riding
        XCTAssertEqual(scene.scene, .riding)
        XCTAssertFalse(scene.pluggedIn)
        XCTAssertEqual(scene.rideClock, 0, "a ride starts from a standstill")
        scene.scene = .parked
        XCTAssertEqual(scene.scene, .parked)
        // The older charging switch: plugging in is Charging; unplugging leaves Parked.
        scene.scene = .riding
        scene.pluggedIn = true
        XCTAssertEqual(scene.scene, .charging)
        scene.pluggedIn = false
        XCTAssertEqual(scene.scene, .parked)
    }

    func testTheRideLoopPullsAwayCruisesSlowsAndStands() {
        let (scene, session, clock) = connected()
        let before = session.telemetry.number("odometer_km") ?? 0
        let battery = scene.battery
        scene.scene = .riding
        seconds(4, scene, clock)
        // Half way through the 8 s pull-away: half of Sport's 27 km/h cruise.
        XCTAssertEqual(session.telemetry.number("speed_kmh") ?? 0, 13.5, accuracy: 0.1)
        seconds(16, scene, clock)
        XCTAssertEqual(session.telemetry.number("speed_kmh") ?? 0, 27, accuracy: 1.3, "cruising, with a little wander")
        XCTAssertGreaterThan(session.telemetry.number("current_a") ?? 0, 0, "drawing from the pack")
        seconds(30, scene, clock)
        XCTAssertEqual(session.telemetry.number("speed_kmh") ?? -1, 0, "standing at the end of the loop")
        XCTAssertGreaterThan(session.telemetry.number("odometer_km") ?? 0, before + 0.15, "the ride's distance counts on (in tenths)")
        XCTAssertLessThan(scene.battery, battery, "and takes energy")
        seconds(12, scene, clock)
        XCTAssertGreaterThan(session.telemetry.number("speed_kmh") ?? 0, 0, "the loop starts again")
    }

    func testRegenWhileSlowingIsCurrentIntoThePack() {
        let (scene, session, clock) = connected()
        scene.scene = .riding
        seconds(42, scene, clock)
        XCTAssertLessThan(session.telemetry.number("current_a") ?? 0, 0, "energy recovery on: regen while slowing")
    }

    func testALockedScooterStands() {
        let (scene, session, clock) = connected(SimulationScene.Charge(startPercent: 78, limit: 80, pluggedIn: false, locked: true))
        let battery = scene.battery
        scene.scene = .riding
        seconds(20, scene, clock)
        XCTAssertEqual(session.telemetry.number("speed_kmh") ?? -1, 0)
        XCTAssertEqual(scene.battery, battery)
        scene.locked = false
        seconds(4, scene, clock)
        XCTAssertGreaterThan(session.telemetry.number("speed_kmh") ?? 0, 0, "unlocked, it rides")
    }

    func testTheRideReportStartsWhereItDid() {
        let (_, session, _) = connected()
        XCTAssertEqual(session.telemetry.number("odometer_km") ?? 0, 707.1, accuracy: 0.001, "never a tenth short")
        XCTAssertEqual(session.telemetry.number("trip_km") ?? 0, 7.6, accuracy: 0.001)
        XCTAssertEqual(SimulationScene.tenths(707.1), 7071)
    }

    /// #795 r1: the simulated trip's average is its distance over its moving minutes (ScooterSimulation), never a fixed
    /// 16.7, and never above its top speed.
    func testTheTripAverageFollowsTheRide() {
        let (scene, session, clock) = connected()
        XCTAssertEqual(session.telemetry.number("average_speed_kmh") ?? 0, 16.7, accuracy: 0.05, "the first report's")
        scene.scene = .riding
        seconds(60, scene, clock)
        let average = session.telemetry.number("average_speed_kmh") ?? 0
        XCTAssertGreaterThan(average, 16.75, "one loop's cruise raises it a tenth")
        seconds(240, scene, clock)
        let later = session.telemetry.number("average_speed_kmh") ?? 0
        XCTAssertGreaterThan(later, average + 0.15, "and more loops, more")
        XCTAssertLessThanOrEqual(later, session.telemetry.number("maximum_speed_kmh") ?? 0)
    }

    /// #795 r1: the sign state goes with the scene switch, so Riding's draw reads positive at once after Charging.
    func testTheSignStateGoesWithTheSwitch() {
        let (scene, session, clock) = connected()
        scene.scene = .charging
        seconds(2, scene, clock)
        XCTAssertEqual(session.telemetry.number("current_sign_state"), 1)
        scene.scene = .riding
        seconds(2, scene, clock)
        XCTAssertEqual(session.telemetry.number("current_sign_state"), 0)
        XCTAssertGreaterThan(session.telemetry.number("current_a") ?? 0, 0, "drawing, not charging")
    }

    /// #795 r1: chart previews follow the scene (ScooterSimulation.historyValue).
    func testChartPreviewsFollowTheScene() {
        let (scene, _, clock) = connected()
        XCTAssertEqual(scene.historyValue("battery_percent", base: 78, fraction: 0.5, secondsBefore: 600),
                       StatsChartRules.simulationValue("battery_percent", base: 78, fraction: 0.5), "Parked: the first shapes")
        scene.scene = .charging
        XCTAssertLessThan(scene.historyValue("battery_percent", base: 78, fraction: 0, secondsBefore: 3_600), 78, "charging: lower before")
        XCTAssertEqual(scene.historyValue("battery_percent", base: 78, fraction: 1, secondsBefore: 0), 78)
        scene.scene = .riding
        seconds(20, scene, clock)
        XCTAssertEqual(scene.historyValue("speed_kmh", base: 0, fraction: 1, secondsBefore: 0), scene.rideSpeed(scene.rideClock), accuracy: 1e-9)
        XCTAssertEqual(scene.historyValue("speed_kmh", base: 0, fraction: 0.5, secondsBefore: 15), scene.rideSpeed(5), accuracy: 1e-9,
                       "15 s before 20 s into the loop: 5 s in")
        XCTAssertGreaterThan(scene.historyValue("battery_percent", base: 70, fraction: 0, secondsBefore: 3_600), 70, "riding: higher before")
        let points = StatsChartRules.simulationHistory("speed_kmh", base: 27, from: 0, to: 60_000) {
            scene.historyValue($0, base: $1, fraction: $2, secondsBefore: $3)
        }
        XCTAssertEqual(points.count, 120)
        XCTAssertGreaterThan(Set(points.map { Int($0.value) }).count, 3, "the loop's shape, not a flat line")
    }
}
