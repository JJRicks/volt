// Battery & charging's layout against Android (lane P5): its sub-pages behind link rows (MainActivity.scooterPage,
// ControlsPages' battery spec and linkShown), the schedule test's tap on Estimates & charger, and the charge limit's
// emphasised value. No real time: the clock is a ManualScheduler.

import XCTest
import SwiftUI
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

    /// The CHARGING card's pieces in the battery spec's order; the card draws a rule only between the ones shown, never
    /// before the first (#794 review P3).
    func testChargingCardPiecesFollowTheSpec() {
        typealias Card = ChargingCard<EmptyView>
        XCTAssertEqual(Card.pieces(limit: ["charge_limit"], rest: [], schedule: true, alerts: true, keepOn: true),
                       [.row("charge_limit"), .schedule, .alerts, .keepOn, .live])
        // Disconnected with no schedule rows and no alerts: Live charging alone, the first piece (no rule above it).
        XCTAssertEqual(Card.pieces(limit: [], rest: [], schedule: false, alerts: false, keepOn: false), [.live])
        XCTAssertEqual(Card.pieces(limit: ["charge_limit"], rest: ["x"], schedule: false, alerts: false, keepOn: true),
                       [.row("charge_limit"), .row("x"), .keepOn, .live])
    }

    /// RideChartView.pan: a drag of a quarter of the plot moves a zoomed span by a quarter of itself, never past the
    /// charge's ends; a pinch zooms about its focus.
    func testTheZoomedChargeChartPans() {
        let whole = ChargePanel.panned(nil, duration: 60_000, fraction: 0.25)
        XCTAssertEqual(whole.from, 0, "the whole charge can't move")
        XCTAssertEqual(whole.to, 60_000)
        let zoomed = ChargePanel.zoomed(nil, duration: 60_000, amount: 2, focus: 0.5)
        XCTAssertEqual(zoomed.from, 15_000, accuracy: 1)
        XCTAssertEqual(zoomed.to, 45_000, accuracy: 1)
        let left = ChargePanel.panned(zoomed, duration: 60_000, fraction: 0.25)
        XCTAssertEqual(left.from, 7_500, accuracy: 1, "finger right: earlier time comes in")
        XCTAssertEqual(left.to, 37_500, accuracy: 1)
        let end = ChargePanel.panned(zoomed, duration: 60_000, fraction: -5)
        XCTAssertEqual(end.to, 60_000, accuracy: 1, "clamped at the charge's end")
        XCTAssertEqual(end.to - end.from, 30_000, accuracy: 1)
        XCTAssertEqual(ChargePanel.zoomed(nil, duration: 60_000, amount: 2, focus: 7).to, 60_000, accuracy: 1, "a focus past the plot is its edge")
    }

    /// RideChartView.onTouchEvent's split: a drag starting under the plot (the time axis) pans, on it inspects.
    func testTimeAxisDragsPan() {
        let plot = CGRect(x: 40, y: 0, width: 200, height: 180)
        XCTAssertTrue(ChartTouchSurface.Coordinator.pansTime(startY: 190, plot: plot))
        XCTAssertFalse(ChartTouchSurface.Coordinator.pansTime(startY: 100, plot: plot))
        XCTAssertEqual(ChartTouchSurface.Coordinator.fraction(50, plotWidth: 200), 0.25)
        XCTAssertEqual(ChartTouchSurface.Coordinator.focus(140, plot: plot), 0.5)
        XCTAssertEqual(ChartTouchSurface.Coordinator.focus(0, plot: plot), 0)
    }

    /// Panel's full: at least 520 dp, else the room there is (a phone on its side scrolls).
    func testTheExpandedChartUsesTheRoomThereIs() {
        XCTAssertEqual(ChargePanel.fullHeight(available: 780), 780)
        XCTAssertEqual(ChargePanel.fullHeight(available: 330), 520)
    }

    /// ControlsScreen.emphasizeLimit: the charge limit's value is the row value's size, semibold.
    func testTheChargeLimitValueIsSemibold() {
        XCTAssertEqual(VoltType.limitValue.size, VoltType.rowValue.size)
        XCTAssertEqual(VoltType.limitValue.weight, .semibold)
        XCTAssertEqual(VoltType.rowValue.weight, .regular)
    }
}
