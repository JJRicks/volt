// The lock bar and the Controls page through the app's connection, on the simulation (a US UT5 MAX) with a
// ManualScheduler: every change goes to ScooterConnection.lock / change, then Session's gate and readback.
import XCTest
import VoltKit
@testable import Volt

final class ControlsTests: XCTestCase {
    private func simulation() -> (ScooterConnection, ManualScheduler) {
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock),
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.start()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        return (c, clock)
    }

    private func row(_ c: ScooterConnection, _ key: String) -> ControlPanel.Row? {
        c.controls.sections.flatMap(\.rows).first { $0.key == key }
    }

    func testLockBarUnlocksAndLocksWithConfirmation() {
        let (c, clock) = simulation()
        XCTAssertEqual(c.controls.lock.state, .locked)
        XCTAssertEqual(DashboardState(c).controls.lock.word, ControlsText.lockLocked)
        guard case .sent = c.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertTrue(c.controls.lock.pending, "published at once")
        XCTAssertNil(c.controls.lock.target)
        clock.advance(1_500)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        XCTAssertEqual(c.controls.lock.confirmations, 1)
        XCTAssertEqual(c.readings.lock, .unlocked, "the dashboard's readings agree")
        clock.advance(3_000)
        guard case .sent = c.lock(true) else { return XCTFail("lock refused") }
        clock.advance(1_500)
        XCTAssertEqual(c.controls.lock.state, .locked)
        XCTAssertNil(c.controls.lock.note)
    }

    func testLockRefusedWhileMoving() {
        let (c, clock) = simulation()
        c.lock(false); clock.advance(1_500)
        c.simulationScene?.speedRaw = 140
        clock.advance(1_100)
        XCTAssertEqual(c.lock(true), .refused(.moving, ControlsText.reasonMoving))
        XCTAssertEqual(c.controls.lock.note, ControlsText.reasonMoving)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
    }

    func testLockNotConfirmedWhenTheLinkDrops() {
        let (c, clock) = simulation()
        c.simulationScene?.scooter.acknowledgesChanges = false
        guard case .sent = c.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(6_700) // no answer: the change times out and the session ends
        XCTAssertNotEqual(c.phase, .ready)
        XCTAssertEqual(c.controls.lock.note, ControlsText.lockNotConfirmed, "said while the link is down")
        clock.advance(6_000)
        XCTAssertEqual(c.phase, .ready, "reconnected, as Android restarts after an unconfirmed change")
        XCTAssertNil(c.controls.lock.note, "gone on a status RESULT_CHIP_MS after it, from the new session")
        XCTAssertEqual(c.controls.lock.state, .locked, "a fresh simulated scooter, still locked")
    }

    func testASettingChangeIsConfirmedOnTheControlsPage() {
        let (c, clock) = simulation()
        let sections = c.controls.sections.map(\.page)
        XCTAssertEqual(sections.first, ControlsPages.controls)
        XCTAssertTrue(sections.contains(ControlsPages.security))
        XCTAssertEqual(row(c, "charge_limit")?.options.map(\.value), [80, 85, 90, 95, 100])
        XCTAssertEqual(row(c, "charge_limit")?.current, 80)
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        XCTAssertEqual(row(c, "charge_limit")?.pendingValue, 90)
        clock.advance(1_500)
        XCTAssertEqual(row(c, "charge_limit")?.current, 90)
        XCTAssertNil(row(c, "charge_limit")?.note, "success says nothing")
        XCTAssertNil(row(c, "timed_charging"), "Scheduled charging is the Battery page's (ChargeScheduleController), not a panel row")
    }

    func testOutOfBoundsValuesAreNeverOffered() {
        let (c, _) = simulation()
        XCTAssertEqual(row(c, "maximum_speed")?.options.map(\.value), [25, 32, 40, 50], "the official US speeds only")
        for r in c.controls.sections.flatMap(\.rows) where r.key.contains("speed") {
            XCTAssertTrue(r.options.allSatisfy { $0.value <= 50 }, r.key)
        }
        for (key, value) in [("maximum_speed", 55), ("start_speed", 9), ("charge_limit", 70)] {
            guard case .invalid = c.change(key, to: value) else { return XCTFail("\(key)=\(value) reached the session") }
        }
        XCTAssertEqual(c.simulationScene?.scooter.changes.count, 0)
    }

    func testAnUnknownModelOffersOnlyTheLock() {
        let clock = ManualScheduler()
        final class Unknown: ConnectionTransport {
            weak var events: TransportEvents?
            let scooter: SimulatedScooter
            init(_ clock: ManualScheduler) { scooter = SimulatedScooter(owner: "860012345678", serial: "N3999000US1234567", scheduler: clock) }
            var link: ScooterLink { scooter }
            var isSimulated: Bool { true }
            var candidate: ScooterCandidate? { nil }
            var advertisedPid: String? { "39991" }
            func open() { events?.transportConnecting(); events?.transportReady() }
            func attach(_ session: Session) { scooter.session = session }
            func shutdown() { scooter.close() }
        }
        let c = ScooterConnection(scooterID: nil, title: "", transport: Unknown(clock), scheduler: clock, saved: { nil },
                                  keyFor: { OwnerIdentity(hex: "860012345678") })
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertFalse(c.controls.hasControls)
        XCTAssertEqual(c.controls.lock.state, .locked)
        guard case .sent = c.lock(false) else { return XCTFail("the lock refused on an unknown model") }
        clock.advance(1_000)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
    }
}
