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
}
