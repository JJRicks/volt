// The DEBUG render scenes added for the sheets parity pass (Dec 5 2026): each name opens exactly one scene, the missed
// start's made-up record loads as a missed start, and the controls' render cautions are only the official app's words,
// never a speed. Renders only; nothing here reaches a scooter.

import XCTest
import VoltKit
@testable import Volt

final class RenderScenesTests: XCTestCase {
    static let added = ["data-readings-details", "widgets-edit-actions@ride", "widgets-capacity-details", "widgets-edit-layout-restore",
                        "home-find-nearby-sheet", "data-backup-ask", "controls-caution@traction_control", "battery-test-intro",
                        "battery-test-running", "battery-measure-offer", "battery-missed-start", "ride-delete", "home-odometer-carry-undo",
                        "data-storage-clear", "charging-page-clear", "lab-clear", "maintenance-delete", "maintenance-snooze",
                        "maintenance-edit"]

    // #938 F04: no model made here posts to, or withdraws from, the device's real notices.
    override func setUp() { AppModel.makeNoticeCenter = { FakeNoticeCenter() } }
    override func tearDown() { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }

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

    /// #923 r1 F04: data-backup-ask's question is a picture. Back up or Restore, then Continue (or a file opened in Volt),
    /// opens nothing: begin stops before AppBackupHost.storage, the install's real data.
    func testTheBackupRenderQuestionOpensNothing() throws {
        let settings = UserDefaults(suiteName: "volt-test-render-backup")!
        settings.removePersistentDomain(forName: "volt-test-render-backup")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("volt-test-render-backup-\(UUID().uuidString)")
        let session = AppSession(make: { AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: folder) })
        defer { session.flow = nil }
        session.promptsInert = true
        var opened = 0
        session.askBackup { opened += 1 }
        XCTAssertEqual(session.prompt, .choose(preselect: nil))
        XCTAssertNil(session.begin(restore: false, preselect: nil), "Back up, Continue")
        XCTAssertNil(session.begin(restore: true, preselect: "rides"), "Restore, Continue")
        XCTAssertNil(session.flow)
        XCTAssertNil(session.prompt, "the question closes")
        XCTAssertEqual(opened, 0, "no page's step runs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("not-a-backup.zip")
        try Data("x".utf8).write(to: file)
        session.open(file)
        XCTAssertNil(session.flow, "a file opened in Volt opens nothing either")
    }

    /// #923 r2 F01: home-find-nearby-sheet's Connect answers from the render's simulated scooter, never a real Bluetooth
    /// search: the confirmed demo sighting connects, owner-checked with the demo key.
    @MainActor
    func testTheFindRenderConnectsToItsSimulatedScooter() throws {
        let settings = UserDefaults(suiteName: "volt-test-render-find")!
        settings.removePersistentDomain(forName: "volt-test-render-find")
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { clock },
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-test-render-find"))
        let scene = try XCTUnwrap(AreaRegistry.shared.scene(named: "home-find-nearby-sheet"))
        scene.prepare("home-find-nearby-sheet", model, Router())
        let saved = try XCTUnwrap(model.activeScooter)
        let picked = try XCTUnwrap(model.bluetooth.sightings.first)
        XCTAssertTrue(model.makeTransport?(saved.id, clock) is RenderSimulatedTransport, "never BluetoothTransport")
        // #938 F01: a ride recorded in the render reads the phone's stand-in, never the real sensors.
        XCTAssertTrue(model.phone.hardware is RenderPhoneHardware)
        XCTAssertTrue(model.renderFindCard("home-find-nearby-sheet"), "the card before the scooter connects")
        let c = try XCTUnwrap(model.connect(saved.id, fresh: true, findAt: picked.id))
        XCTAssertFalse(c.transport is BluetoothTransport)
        for _ in 0..<40 where c.phase != .ready { clock.advance(250); RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertEqual(c.phase, .ready, "connected to the render's scooter")
        // #938 F03: once it is connected the card is gone, as the app's own card goes.
        XCTAssertFalse(model.renderFindCard("home-find-nearby-sheet"), "no card once connected")
        XCTAssertFalse(model.renderFindCard("home-find-nearby"))
        XCTAssertFalse(model.renderFindCard("home"), "another scene never shows it")
        c.close()
    }

    /// #923 r2 F05: widgets-edit-actions shows the actions menu only where the app's grip really opens it (the grip-only
    /// bar): the Ride recorder at its smallest on a five-column grid at an iPhone's 361 pt. Shortcuts never gets that bar,
    /// at any width, so its scene shows the position picker its grip opens instead.
    @MainActor
    func testTheActionsSceneShowsWhatTheGripReallyOpens() throws {
        let settings = UserDefaults(suiteName: "volt-test-render-actions")!
        settings.removePersistentDomain(forName: "volt-test-render-actions")
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-test-render-actions"))
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let editor = model.widgetsEditor(for: try XCTUnwrap(model.connection))
        if !editor.editing { editor.toggleEditing() }
        editor.grid = DashboardEdits.GridContext(columns: 5, widthDp: 361, textScale: 1)
        editor.displayed = editor.config.layout(5, nil)
        for type in ["ride", "quick"] where !editor.config.widgets.contains(where: { $0.type == type }) { editor.add(type) }
        let ride = try XCTUnwrap(editor.config.widgets.first { $0.type == "ride" })
        let quick = try XCTUnwrap(editor.config.widgets.first { $0.type == "quick" })
        editor.resize(ride, w: 1, h: 1)
        editor.displayed = editor.config.layout(5, nil)
        editor.resize(quick, w: 1, h: 1)
        XCTAssertTrue(WidgetsGrid.gripOnly(editor.config, ride, columns: 5, width: 361, scale: 1), "the recorder: the grip alone")
        XCTAssertFalse(WidgetsGrid.gripOnly(editor.config, ride, columns: 2, width: 361, scale: 1), "not on two columns")
        for width in [CGFloat(288), 320, 361, 408, 669] {
            for columns in 1...DashboardLayout.maximumColumns(Float(width)) {
                XCTAssertFalse(WidgetsGrid.gripOnly(editor.config, quick, columns: columns, width: width, scale: 1),
                               "Shortcuts at \(Int(width)) pt, \(columns) columns")
            }
        }
    }

    func testTheMissedStartRecordLoadsAsAMissedStart() throws {
        let settings = UserDefaults(suiteName: "volt-test-render-missed")!
        settings.removePersistentDomain(forName: "volt-test-render-missed")
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-test-render-missed"))
        // The hub has already looked (as Battery's page does as the app opens): the seed still shows (#923 r1 F01).
        let hub = model.chargeSchedule
        hub.visibleSource = { true }
        hub.tick()
        BatteryRenders.seedMissedStart(model)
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

    /// #923 r2 F02: on the render's simulated scooter, energy recovery's and start speed's cautions open over their choice
    /// or slider sheet (as a tap there asks them), a switch's over the page; the sheet takes its caution once.
    func testChoiceAndSliderCautionsOpenOverTheirSheet() throws {
        let settings = UserDefaults(suiteName: "volt-test-render-caution")!
        settings.removePersistentDomain(forName: "volt-test-render-caution")
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { clock },
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-test-render-caution"))
        let c = model.startSimulation()
        clock.advance(4_000)
        let rows = c.controls.sections.flatMap(\.rows)
        for key in ["energy_recovery", "start_speed"] {
            let row = try XCTUnwrap(rows.first { $0.key == key }, key)
            XCTAssertTrue(ControlRenders.cautionOverSheet(row.kind), key)
        }
        let traction = try XCTUnwrap(rows.first { $0.key == "traction_control" })
        XCTAssertFalse(ControlRenders.cautionOverSheet(traction.kind), "a switch asks over the page")
        ControlRenders.sheetCautionKey = "start_speed"
        XCTAssertNil(ControlRenders.takeSheetCaution("energy_recovery"), "another sheet asks nothing")
        XCTAssertEqual(ControlRenders.takeSheetCaution("start_speed")?.value, 2)
        XCTAssertNil(ControlRenders.takeSheetCaution("start_speed"), "once")
        c.close()
    }
}
