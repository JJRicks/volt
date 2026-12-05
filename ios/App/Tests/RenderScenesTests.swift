// The DEBUG render scenes added for the sheets parity pass (Dec 5 2026): each name opens exactly one scene, the missed
// start's made-up record loads as a missed start, and the controls' render cautions are only the official app's words,
// never a speed. Renders only; nothing here reaches a scooter.

import XCTest
import VoltKit
@testable import Volt

final class RenderScenesTests: XCTestCase {
    static let added = ["data-readings-details", "widgets-edit-actions@tiles", "widgets-capacity-details", "widgets-edit-layout-restore",
                        "home-find-nearby-sheet", "data-backup-ask", "controls-caution@traction_control", "battery-test-intro",
                        "battery-test-running", "battery-measure-offer", "battery-missed-start", "ride-delete", "home-odometer-carry-undo",
                        "data-storage-clear", "charging-page-clear", "lab-clear", "maintenance-delete", "maintenance-snooze",
                        "maintenance-edit"]

    func testEveryAddedSceneOpensOneScene() {
        // AreaRegistry.scene(named:) stops on a name two scenes take.
        for name in Self.added { XCTAssertNotNil(AreaRegistry.shared.scene(named: name), name) }
        // The scenes these sit beside still open their own.
        for name in ["settings", "battery", "battery-measuring", "widgets-all@capacity", "home-odometer-carry-sheet", "ride-detail"] {
            XCTAssertNotNil(AreaRegistry.shared.scene(named: name), name)
        }
        // backup-close is Back up & restore's own step (AppSession opens it, not an area's scene); data-backup-ask is not
        // one (its question opens over Settings, an area's scene).
        XCTAssertNotNil(BackupRenders.flow("backup-close"))
        XCTAssertNil(BackupRenders.flow("data-backup-ask"))
    }

    func testTheMissedStartRecordLoadsAsAMissedStart() throws {
        let settings = UserDefaults(suiteName: "volt-test-render-missed")!
        settings.removePersistentDomain(forName: "volt-test-render-missed")
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-test-render-missed"))
        let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(saved)
        model.select(saved.id)
        BatteryRenders.seedMissedStart(model)
        let hub = model.chargeSchedule
        hub.visibleSource = { true }
        hub.tick()
        let missed = try XCTUnwrap(hub.view?.missed, "the record's miss")
        XCTAssertFalse(missed.doneBy, "Scheduled charging's, not Charge done by's")
        XCTAssertFalse(missed.shown)
        XCTAssertEqual(missed.soc, 41)
        XCTAssertEqual(missed.startWallMs % 3_600_000, 0, "on the hour")
        XCTAssertLessThan(missed.startWallMs, Int64(Date().timeIntervalSince1970 * 1000), "in the past")
        XCTAssertNotNil(hub.missed, "offered while Volt is on screen")
    }

    func testRenderCautionsAreTheOfficialWordsAndNeverASpeed() {
        for key in ["traction_control", "low_power", "dual_drive", "energy_recovery", "start_speed"] {
            let ask = ControlRenders.caution(key)
            XCTAssertFalse(ask?.words.isEmpty ?? true, key)
        }
        XCTAssertEqual(ControlRenders.caution("traction_control")?.value, 0)
        XCTAssertEqual(ControlRenders.caution("traction_control")?.words, ControlsText.cautionTractionControl(ControlsText.cautionAsks))
        for key in ["maximum_speed", "speed_limit", "charge_limit", "cruise_control"] { XCTAssertNil(ControlRenders.caution(key), key) }
    }
}
