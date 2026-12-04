// Battery & charging's layout against Android (lane P5): its sub-pages behind link rows (MainActivity.scooterPage,
// ControlsPages' battery spec and linkShown), the schedule test's tap on Estimates & charger, and the charge limit's
// emphasised value. No real time: the clock is a ManualScheduler.

import XCTest
import VoltKit
@testable import Volt

final class BatteryPageTests: XCTestCase {
    private func makeModel(_ clock: ManualScheduler) -> AppModel {
        let settings = UserDefaults(suiteName: "volt-battery-page-tests")!
        settings.removePersistentDomain(forName: "volt-battery-page-tests")
        return AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock },
                        ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-battery-page-tests", isDirectory: true))
    }

    /// Battery modes, Estimates & charger and Charge history & recordings are pages of their own, under Battery & charging.
    func testSubPagesAreRegistered() {
        for page in [HubPages.batteryModes, HubPages.batteryEstimates, HubPages.batteryHistory] {
            XCTAssertTrue(AreaRegistry.shared.hasPage(page), page)
            XCTAssertEqual(HubPages.path(page).dropFirst().first, HubPages.battery, page + " sits under Battery & charging")
        }
    }

    /// ControlsPages' battery spec: the links follow Range estimate in Android's order; Battery modes and Estimates &
    /// charger only while they have a row (linkShown), Charge history & recordings always (it has no spec).
    func testLinksFollowAndroidsSpec() {
        let spec = ControlsPages.spec(HubPages.battery)!.rows
        let links = spec.compactMap { ControlsPages.linkTarget($0) }
        XCTAssertEqual(links, [HubPages.batteryModes, HubPages.batteryEstimates, HubPages.batteryHistory])
        XCTAssertEqual(BatteryLinks.shown(modes: true, estimates: true), links)
        XCTAssertEqual(BatteryLinks.shown(modes: false, estimates: true), [HubPages.batteryEstimates, HubPages.batteryHistory])
        XCTAssertEqual(BatteryLinks.shown(modes: false, estimates: false), [HubPages.batteryHistory])
        XCTAssertNil(ControlsPages.spec(HubPages.batteryHistory), "no spec: its link always shows")
        XCTAssertTrue(ControlsPages.linkShown(HubPages.batteryHistory) { _ in false })
        XCTAssertFalse(ControlsPages.linkShown(HubPages.batteryModes) { _ in false })
    }

    /// The simulated UT5 MAX offers Battery modes' rows and the charger row, so all three links show.
    func testTheSimulatedScooterShowsEveryLink() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let modes = c.controls.shown(units: UnitPreferences.unitsDefault).sections.first { $0.page == ControlsPages.batteryModes }?.rows ?? []
        XCTAssertFalse(modes.isEmpty)
        XCTAssertEqual(BatteryLinks.shown(modes: !modes.isEmpty, estimates: ChargerRow.offered(c) || model.chargeSchedule.testOffered).count, 3)
        c.close()
    }

    /// Estimates & charger's schedule test: with no scooter the tap says so and asks nothing.
    func testScheduleTestTapWithoutAScooterSaysSo() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let hub = model.chargeSchedule
        XCTAssertNil(ScheduleTestAsk.tap(hub, nil))
        XCTAssertEqual(hub.message, L.scheduleConnectTheScooter)
    }

    /// ControlsScreen.emphasizeLimit: the charge limit's value is the row value's size, semibold.
    func testTheChargeLimitValueIsSemibold() {
        XCTAssertEqual(VoltType.limitValue.size, VoltType.rowValue.size)
        XCTAssertEqual(VoltType.limitValue.weight, .semibold)
        XCTAssertEqual(VoltType.rowValue.weight, .regular)
    }
}
