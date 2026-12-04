import Foundation
import XCTest
@testable import VoltKit

/// FOLLOWUPS "#735 Home follow-ups r2" F03: offline, Scheduled charging and Charging start time say what Android's
/// QuickAccessGrid says. Android's ScooterService.chargeContext leaves `enabled` unread (null) once the status is older
/// than the readings' 10 s freshness, so ChargeScheduleController.View's manualEnabled is false unless Volt itself set
/// the switch (mode 1), and the start time is Volt's own (none: Not scheduled). The iPhone's ChargeScheduleHub builds
/// the same context (enabled nil when stale), so VoiceOver says Off and Not scheduled, as on Android.
final class HomeFollowups3KitTests: XCTestCase {
    private final class Rig: ChargeScheduleController.Store, ChargeScheduleController.Driver {
        var saved: [String: String] = [:]
        var c = ChargeScheduleController.Context()
        func read(_ scope: String) -> String? { saved[scope] }
        func write(_ scope: String, _ value: String) { saved[scope] = value }
        func context() -> ChargeScheduleController.Context { c }
        func clock(_ completion: @escaping (Bool) -> Void) { completion(false) }
        func time(_ wallMs: Int64, _ offsetSeconds: Int, _ completion: @escaping (Bool) -> Void) { completion(false) }
        func time(_ wallMs: Int64, _ offsetSeconds: Int, sent: @escaping () -> Void, _ completion: @escaping (Bool) -> Void) { completion(false) }
        func enabled(_ enabled: Bool, _ completion: @escaping (Bool) -> Void) { completion(false) }
    }

    func testAnUnreadScheduleOfflineSaysOffAndNotScheduledAsAndroid() {
        let rig = Rig()
        rig.c.scope = "owner-A"; rig.c.ready = true; rig.c.generation = 1; rig.c.now = 1_760_000_000_000; rig.c.sampleMs = 100_000
        rig.c.zone = TimeZone(identifier: "America/Boise")!; rig.c.charging = 0; rig.c.enabled = 1
        let controller = ChargeScheduleController(rig, rig)
        let clock: (Int64) -> String = { "T\($0)" }, minute: (Int) -> String = { "M\($0)" }
        let live = HomeChargeQuick.Plan(controller.view())
        XCTAssertTrue(live.manualEnabled, "read live: the scooter's own switch is on")
        XCTAssertEqual(HomeChargeQuick.stateWords(.manual, plan: live, measuring: false, clock: clock, minuteClock: minute), "On")
        // Offline: the status is stale, so the switch is unread (ScooterService.chargeContext; ChargeScheduleHub).
        rig.c.ready = false; rig.c.enabled = nil; rig.c.statusStale = true
        let offline = HomeChargeQuick.Plan(controller.view())
        XCTAssertFalse(offline.manualEnabled)
        XCTAssertEqual(HomeChargeQuick.stateWords(.manual, plan: offline, measuring: false, clock: clock, minuteClock: minute), "Off")
        XCTAssertEqual(HomeChargeQuick.stateWords(.startTime, plan: offline, measuring: false, clock: clock, minuteClock: minute),
                       TextCatalog.string("dashboard_model_tile_not_scheduled"))
    }
}
