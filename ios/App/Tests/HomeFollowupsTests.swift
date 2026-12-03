// Clean Home 1:1 (PHASE32): the status line's words on the simulated scooter, Charge done by's dimming from the real
// schedule, the render scenes each matching once, and Edit Home's picker keeping an action to one slot.

import XCTest
import VoltKit
@testable import Volt

final class HomeFollowupsTests: XCTestCase {
    private func makeModel(_ clock: ManualScheduler) -> AppModel {
        let settings = UserDefaults(suiteName: "volt-home-followups-tests")!
        settings.removePersistentDomain(forName: "volt-home-followups-tests")
        return AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock },
                        ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-home-followups-tests", isDirectory: true))
    }

    /// The header says "Connected · Sport" on the simulated UT5 MAX, as Android's Clean Home: no owner check, no dot.
    func testStatusLineConnectedWithMode() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let words = HomeStatusText.words(DashboardState(c))
        XCTAssertEqual(words.rungs.first, "Connected · Sport")
        XCTAssertEqual(words.rungs.last, "Connected", "the mode drops first where the line is narrow")
        XCTAssertFalse(words.rungs.contains { $0.contains("Owner") })
        XCTAssertEqual(words.spoken, "Connected, Sport mode. Connection details")
        c.close()
        clock.advance(1_000)
        let after = HomeStatusText.words(DashboardState(c))
        XCTAssertTrue(after.rungs.first?.hasPrefix("Disconnected") == true, String(describing: after.rungs))
    }

    /// The owner's case: the scooter not charging, so Charge done by is blocked (connect a charger first) and dimmed.
    func testChargeByDimmedWhileNotCharging() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 100, limit: 100))
        clock.advance(6_000)
        let entry = try XCTUnwrap(HomeQuickActions.entry("charge_done_by"))
        let plan = model.chargeSchedule.view.map(HomeChargeQuick.Plan.init)
        let item = CleanHomeQuickLogic.item("charge_done_by", entry, connection: c, recording: false, plan: plan, measuring: false)
        if let plan {
            XCTAssertNotNil(plan.doneByBlockedReason, "not charging: a reason")
            XCTAssertEqual(item.state?.dimmed, true)
            XCTAssertEqual(item.spokenState, ChargeScheduleController.reasonText(plan.doneByBlockedReason))
        } else {
            XCTAssertNil(item.state, "no schedule: the plain circle, as Android")
        }
    }

    /// F01: every documented render scene name is taken by exactly one scene (rides-all was taken twice).
    func testEachRenderSceneMatchesOnce() {
        #if DEBUG
        let names = ["rides-all", "ride-detail", "ride-graph", "ride-compare", "rides-empty", "rides-three", "rides-recording", "rides-loading",
                     "home-recording", "home-undo", "dashboard", "stale", "charging-mid", "home-edit", "home-due", "home-charging-76",
                     "settings", "service", "maintenance", "battery", "lock-locked", "controls", "page@controls.assists"]
        for name in names {
            XCTAssertEqual(AreaRegistry.shared.scenes.filter { $0.matches(name) }.count, 1, name)
        }
        #endif
    }

    /// F16: an action already in another slot can't be picked for this one.
    func testPickerKeepsAnActionToOneSlot() {
        let ids = ["riding", "record", "charge_done_by", "feature:cruise_control"]
        XCTAssertEqual(EditHomeSheet.usedElsewhere(ids, 3), ["riding", "record", "charge_done_by"])
        XCTAssertFalse(EditHomeSheet.usedElsewhere(ids, 3).contains("feature:cruise_control"), "its own action stays choosable")
    }

    /// The parked card's photo: the UT5 MAX has one in the app bundle; a model without one has none.
    func testParkedPhotoIsBundled() {
        let ut5 = DeviceDescriptor.of(serial: nil, advertisedPid: "25382", advertisedWallMs: 1)
        XCTAssertEqual(ScooterPhotoFiles.file(for: ut5), "ut5max")
        XCTAssertNotNil(Bundle.main.path(forResource: "ut5max", ofType: "webp"), "the photo is in the app")
        XCTAssertNil(Bundle.main.path(forResource: "ut5max_charge", ofType: "webp"), "the charging pictures stay out")
        XCTAssertNotNil(ParkedPhoto.image(for: ut5))
    }
}
