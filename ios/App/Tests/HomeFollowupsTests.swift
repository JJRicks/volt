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
            XCTAssertEqual(item.spokenState, "Off, " + (ChargeScheduleController.reasonText(plan.doneByBlockedReason) ?? ""))
        } else {
            XCTAssertNil(item.state, "no schedule: the plain circle, as Android")
        }
    }

    /// #735 F04: offline (no decision), a choice's Off is the catalog feature's own (QuickAccessGrid.offValue), so energy
    /// recovery last reported Off draws as off; with a live decision its mapped Off, none for a model whose levels have no Off.
    func testAChoicesOffOfflineIsTheFeaturesOwn() {
        XCTAssertEqual(CleanHomeQuickLogic.offValue("energy_recovery", decision: nil), 0)
        XCTAssertEqual(QuickActionLayout.setting(0, off: CleanHomeQuickLogic.offValue("energy_recovery", decision: nil), live: false).look, .off)
        XCTAssertNil(CleanHomeQuickLogic.offValue("no_such_feature", decision: nil))
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let decision = c.session?.decision("energy_recovery")
        if let decision, decision.variant != nil, !decision.values.isEmpty {
            XCTAssertEqual(CleanHomeQuickLogic.offValue("energy_recovery", decision: decision), decision.offValue)
        }
    }

    /// #735 F02/F03: Charge on/off and Charge done time dim while they can't act, and say their own state.
    func testChargeOnOffAndDoneTimeDimAndSayTheirState() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 100, limit: 100))
        clock.advance(6_000)
        let manual = try XCTUnwrap(HomeQuickActions.entry("feature:timed_charging"))
        let noPlan = CleanHomeQuickLogic.item("feature:timed_charging", manual, connection: c, recording: false, plan: nil)
        XCTAssertTrue(noPlan.dimmed, "no schedule: dimmed")
        let on = HomeChargeQuick.Plan(manualEnabled: true)
        let item = CleanHomeQuickLogic.item("feature:timed_charging", manual, connection: c, recording: false, plan: on)
        XCTAssertFalse(item.dimmed, "live and nothing blocking: full strength")
        XCTAssertEqual(item.spokenState, "On")
        let blocked = HomeChargeQuick.Plan(manualBlockedReason: "charger_needed")
        let blockedItem = CleanHomeQuickLogic.item("feature:timed_charging", manual, connection: c, recording: false, plan: blocked)
        XCTAssertTrue(blockedItem.dimmed)
        XCTAssertTrue(blockedItem.spokenState?.hasPrefix("Off") == true, blockedItem.spokenState ?? "")
    }

    /// F01: every documented render scene name is taken by exactly one scene (rides-all was taken twice).
    func testEachRenderSceneMatchesOnce() {
        #if DEBUG
        let names = ["rides-all", "ride-detail", "ride-graph", "ride-compare", "rides-empty", "rides-three", "rides-recording", "rides-loading",
                     "home-recording", "home-undo", "home-undo-kept", "riding-undo-kept", "home-just-back", "dashboard", "stale", "charging-mid", "home-edit", "home-due", "home-charging-76",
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
        // The charging pictures' cut-outs ship too (Home's charging stage, ChargePictureTests).
        XCTAssertNotNil(Bundle.main.path(forResource: "ut5max_charge", ofType: "webp"), "the charging picture is in the app")
        XCTAssertNotNil(ParkedPhoto.image(for: ut5))
    }

    /// F14: a shortcut whose page the iPhone lacks opens the nearest page above it (Battery modes → Battery & charging).
    func testShortcutOpensNearestPage() {
        XCTAssertEqual(CleanHomeQuickLogic.target(HubPages.battery), HubPages.battery)
        if !AreaRegistry.shared.hasPage(HubPages.batteryModes) {
            XCTAssertEqual(CleanHomeQuickLogic.target(HubPages.batteryModes), HubPages.battery)
        }
        XCTAssertEqual(CleanHomeQuickLogic.target(HubPages.controlsAssists), HubPages.controlsAssists)
    }

    /// F10: a refused change says why (Android's toast); F06: a dimmed circle is read as last known.
    func testRefusalIsSaidAndLastKnownIsRead() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let entry = try XCTUnwrap(HomeQuickActions.entry("feature:cruise_control"))
        let live = CleanHomeQuickLogic.item("feature:cruise_control", entry, connection: c, recording: false)
        XCTAssertFalse(live.spokenState?.isEmpty ?? true)
        c.close()
        clock.advance(1_000)
        var said: [String] = []
        let request = CleanHomeQuickLogic.send("cruise_control", 1, connection: c, say: { said.append($0) })
        if case .refused = request { XCTAssertEqual(said.count, 1) } else if case .invalid = request { XCTAssertEqual(said.count, 1) }
        else { XCTFail("no link: refused, got \(request)") }
        let stale = CleanHomeQuickLogic.item("feature:cruise_control", entry, connection: c, recording: false)
        if let label = live.spokenState, stale.state?.dimmed == true {
            XCTAssertEqual(stale.spokenState, ControlsText.lastKnownValue(label))
        }
    }

    /// F05: a choice's Off is the decision's offValue (not a translated label): Energy recovery at Off draws off.
    func testChoiceOffFromTheDecision() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        guard let off = c.session?.decision("energy_recovery").offValue else { return }
        c.change("energy_recovery", to: off)
        clock.advance(3_000)
        let entry = try XCTUnwrap(HomeQuickActions.entry("feature:energy_recovery"))
        XCTAssertEqual(CleanHomeQuickLogic.item("feature:energy_recovery", entry, connection: c, recording: false).state?.look, .off)
    }

    /// F09: starting a recording from Home asks for notifications once, as the Ride page's Record does.
    func testRecordAsksForNotificationsWhenItStarts() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        _ = model.startSimulation()
        clock.advance(4_000)
        var asked = 0
        CleanHomeQuickLogic.perform(HomeQuickActions.record, connection: model.connection!, rides: model.rides, open: { _ in },
                                    askNotifications: { asked += 1 })
        XCTAssertEqual(asked, model.rides.recording ? 1 : 0)
    }

    /// Item 6: the overview readings follow Settings › Home style, per scooter (a simulation's in memory), a reading the
    /// other slot shows changing places; the page is registered under Settings.
    func testOverviewReadingsChoice() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        XCTAssertEqual(model.homeReadingKeys(), HomeReadings.defaults)
        XCTAssertTrue(AreaRegistry.shared.hasPage(HubPages.settingsHome))
        _ = model.startSimulation()
        clock.advance(4_000)
        model.chooseHomeReading(1, "voltage_v")
        XCTAssertEqual(model.homeReadingKeys(), [HomeReadings.odometer, "voltage_v"])
        model.chooseHomeReading(0, "voltage_v")
        XCTAssertEqual(model.homeReadingKeys(), ["voltage_v", HomeReadings.odometer], "the other slot's reading changes places")
        let stored = settings(model).dictionaryRepresentation().keys.filter { $0.hasPrefix(HomeReadings.firstPrefix) || $0.hasPrefix(HomeReadings.secondPrefix) }
        XCTAssertTrue(stored.isEmpty, "a simulation never writes")
    }

    /// #735 F01: with no scooter saved, Home style has no Quick actions or Overview readings rows (HomeStyleScreen's are
    /// null then), so no choice is offered that couldn't be kept; with one saved they show and a choice is kept.
    func testHomeStyleRowsOnlyWithAScooter() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        XCTAssertFalse(HomeStylePage.showsScooterRows(model))
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:09", advertisedPid: "25382")
        model.store.put(scooter)
        model.select(scooter.id)
        XCTAssertTrue(HomeStylePage.showsScooterRows(model))
        model.chooseHomeReading(1, "voltage_v")
        XCTAssertEqual(model.homeReadingKeys(), [HomeReadings.odometer, "voltage_v"], "kept for the saved scooter")
    }

    private func settings(_ model: AppModel) -> UserDefaults { model.settings }
}
