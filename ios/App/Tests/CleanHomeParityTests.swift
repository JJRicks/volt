// Clean Home parity points from the route-map comparison renders (Dec 4, 2026), each checked against Android's Java:
// Home's last seen takes the profile's lastConnected (DashboardScreen.updateStatus), a control's circle with no live value
// is drawn at 65% (QuickAccessGrid: Cruise while disconnected), and Just back's Battery value sets its percent sign apart
// (JustBackView: Fmt.percent(Fmt.number(change))). Synthetic data only.

import XCTest
import VoltKit
@testable import Volt

final class CleanHomeParityTests: XCTestCase {
    private func makeModel(_ clock: ManualScheduler) -> AppModel {
        let settings = UserDefaults(suiteName: "volt-clean-home-parity-tests")!
        settings.removePersistentDomain(forName: "volt-clean-home-parity-tests")
        return AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock },
                        ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-clean-home-parity-tests", isDirectory: true))
    }

    /// The newer of the readings' time and the profile's lastConnected; a lastConnected no phone could write is none.
    func testLastSeenIsTheNewerOfTheReadingsAndTheProfile() {
        let readings = Date(timeIntervalSince1970: 1_767_225_600)          // Jan 1 2026, 00:00 UTC
        let later: Int64 = 1_767_225_600_000 + 3_600_000, earlier: Int64 = 1_767_225_600_000 - 3_600_000
        XCTAssertEqual(DashboardState.newerSeen(readings, later), Date(timeIntervalSince1970: Double(later) / 1000))
        XCTAssertEqual(DashboardState.newerSeen(readings, earlier), readings)
        XCTAssertEqual(DashboardState.newerSeen(nil, later), Date(timeIntervalSince1970: Double(later) / 1000),
                       "no kept readings (Clear history, a restore): the profile's last connection")
        XCTAssertEqual(DashboardState.newerSeen(readings, 0), readings)
        XCTAssertNil(DashboardState.newerSeen(nil, 0))
        XCTAssertNil(DashboardState.newerSeen(nil, Int64.max), "a damaged lastConnected is no time")
    }

    /// Disconnected with only the profile's last connection, Home's line says "Disconnected · last seen …", as Android.
    func testTheStatusLineShowsTheProfilesLastConnection() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        c.close()
        clock.advance(1_000)
        let profile = Int64(Date().timeIntervalSince1970 * 1000) + 60_000
        let state = DashboardState(c, profileLastConnectedMs: profile)
        let words = HomeStatusText.words(state)
        let expected = DashboardState.lastSeenText(Date(timeIntervalSince1970: Double(profile) / 1000))
        XCTAssertTrue(words.rungs.first?.contains(expected) == true, "\(words.rungs) has \(expected)")
        XCTAssertEqual(model.profileLastConnectedMs(c), 0, "a simulation has no profile")
    }

    /// Cruise's circle: full strength while its value is live, 65% once disconnected (QuickAccessGrid's alpha); Ride stays full.
    func testCruiseIsDimmedWhileItHasNoLiveValue() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(6_000)
        let cruise = try XCTUnwrap(HomeQuickActions.entry("feature:cruise_control"))
        let live = CleanHomeQuickLogic.item("feature:cruise_control", cruise, connection: c, recording: false)
        XCTAssertFalse(live.dimmed || live.state?.dimmed == true, "connected and read: full strength")
        c.close()
        clock.advance(1_000)
        let off = CleanHomeQuickLogic.item("feature:cruise_control", cruise, connection: c, recording: false)
        XCTAssertTrue(off.dimmed || off.state?.dimmed == true, "disconnected: 65%")
        XCTAssertFalse(live.lastSeen)
        XCTAssertEqual(off.lastSeen, off.dimmed, "dimmed for want of a live value: VoiceOver hears \", last seen\" (#827 r1)")
        XCTAssertFalse(TextCatalog.string("dashboard_model_tile_desc_last_seen").isEmpty)
        if let ride = HomeQuickActions.entry(HomeQuickActions.riding) {
            XCTAssertFalse(CleanHomeQuickLogic.item(HomeQuickActions.riding, ride, connection: c, recording: false).dimmed, "Ride: Home's own")
        }
    }

    /// #827 r1: a ride's time so far saturates (a damaged start never crashes Home), and the Ride row's ride is the one that
    /// ended last (CleanSubjects.scanRides), not the one that started last.
    func testRideSummaryRules() {
        XCTAssertEqual(AppModel.elapsedMs(now: 10_000, start: 4_000), 6_000)
        XCTAssertEqual(AppModel.elapsedMs(now: 4_000, start: 10_000), 0, "a start in the future: 0")
        // #867 r2: a start no phone could have written (the replay reads it as 0) is unknown: the recorded time stands.
        XCTAssertEqual(AppModel.elapsedMs(now: 1_767_225_600_000, start: Int64.min), 0)
        XCTAssertEqual(AppModel.elapsedMs(now: 1_767_225_600_000, start: 0, recorded: 90_000), 90_000, "unset: the recorded time")
        XCTAssertEqual(AppModel.elapsedMs(now: 1_767_225_600_000, start: Int64.max, recorded: 5_000), 5_000)
        XCTAssertEqual(AppModel.elapsedMs(now: -5, start: Int64.max), 0)
        XCTAssertEqual(AppModel.elapsedMs(now: Int64.min, start: 1_767_225_600_000), 0, "overflow below: 0")
        typealias R = (id: String, active: Bool, end: Int64)
        let rides: [R] = [("late start, early end", false, 2_000), ("early start, late end", false, 9_000),
                          ("recording", true, 99_000), ("tie", false, 9_000)]
        XCTAssertEqual(AppModel.endedLast(rides, active: { $0.active }, end: { $0.end })?.id, "early start, late end",
                       "the greatest end, the first of equals, never the active one")
        XCTAssertNil(AppModel.endedLast([R](), active: { $0.active }, end: { $0.end }))
        // #846 r1: an end no phone could have written counts as the earliest.
        let damaged: [R] = [("damaged", false, Int64.max), ("real", false, 1_767_225_600_000), ("negative", false, -5)]
        XCTAssertEqual(AppModel.endedLast(damaged, active: { $0.active }, end: { $0.end })?.id, "real")
        XCTAssertEqual(AppModel.endedLast([damaged[0]], active: { $0.active }, end: { $0.end })?.id, "damaged", "the only one still counts")
    }

    /// #846 r1: a ride's start or end no phone could have written is shown as unknown, never a made-up date.
    func testAnUnknownRideTimeShowsADash() {
        for wall in [Int64.min, -1, 0, DisplayTime.maxWallMs + 1, Int64.max] {
            XCTAssertEqual(RideFormat.longDate(wall, use24: true), "—", "\(wall)")
            XCTAssertEqual(RideFormat.shortDate(wall, use24: false), "—")
            XCTAssertEqual(RideFormat.monthDay(wall), "—")
            XCTAssertEqual(RideFormat.timeOfDay(wall, use24: true), "—")
        }
        XCTAssertNotEqual(RideFormat.longDate(1_767_225_600_000, use24: true), "—")
    }

    /// "−13%": the number with its sign large, the percent sign set apart (drawn at the units' ratio).
    func testTheBatteryChangesPercentSignIsSetApart() {
        let value = RideFormatted.percent("\u{2212}13")
        XCTAssertEqual(value.text, "\u{2212}13%")
        XCTAssertEqual(value.numberRanges, [0, 3])
        let pieces = JustBackMeasure.pieces(value)
        XCTAssertEqual(pieces.map(\.text), ["\u{2212}13", "%"])
        XCTAssertEqual(pieces.map(\.number), [true, false])
    }

    // MARK: #867 r1

    /// Proximity unlock's circle is a setting's (QuickActionLayout.setting, Off 0) on the Security page's value, said as
    /// On or Off; a last known one dimmed and said so; none at 65% with ", last seen".
    func testProximityCarriesTheSecurityPagesValue() throws {
        let entry = try XCTUnwrap(HomeQuickActions.entry("feature:proximity_key"))
        var security = SecurityState()
        security.live = true; security.proximity = 1; security.proximityMapped = true
        let on = CleanHomeQuickLogic.proximityItem("feature:proximity_key", entry, security, fresh: true)
        XCTAssertEqual(on.state, QuickActionLayout.setting(1, off: 0, live: true))
        XCTAssertEqual(on.state?.look, .on)
        let feature = try XCTUnwrap(ScooterCommands.feature("proximity_key"))
        let onWord = DisplayUnits.featureValueText(feature, 1, units: UnitPreferences.units())
        XCTAssertEqual(on.spokenState, onWord)
        XCTAssertFalse(on.lastSeen || on.dimmed)
        security.proximity = 0
        let off = CleanHomeQuickLogic.proximityItem("feature:proximity_key", entry, security, fresh: true)
        XCTAssertEqual(off.state?.look, .off)
        XCTAssertEqual(off.spokenState, DisplayUnits.featureValueText(feature, 0, units: UnitPreferences.units()))
        security.live = false; security.proximity = 1
        let kept = CleanHomeQuickLogic.proximityItem("feature:proximity_key", entry, security, fresh: true)
        XCTAssertEqual(kept.state?.dimmed, true)
        XCTAssertEqual(kept.spokenState, ControlsText.lastKnownValue(onWord))
        security.proximity = nil
        let none = CleanHomeQuickLogic.proximityItem("feature:proximity_key", entry, security, fresh: true)
        XCTAssertNil(none.spokenState)
        XCTAssertTrue(none.lastSeen && none.dimmed)
        // #867 r2: a status too short to carry the bit keeps the last one read, as a last-known value.
        security.live = true; security.proximityKept = 1
        let kept2 = CleanHomeQuickLogic.proximityItem("feature:proximity_key", entry, security, fresh: true)
        XCTAssertEqual(kept2.state, QuickActionLayout.setting(1, off: 0, live: false))
        XCTAssertEqual(kept2.spokenState, ControlsText.lastKnownValue(onWord))
        XCTAssertFalse(kept2.lastSeen)
        // A model whose rules don't map proximity shows none, whatever the status's catalogue bits read.
        security.proximity = 1; security.proximityMapped = false
        let unmapped = CleanHomeQuickLogic.proximityItem("feature:proximity_key", entry, security, fresh: true)
        XCTAssertNil(unmapped.spokenState)
        XCTAssertTrue(unmapped.lastSeen && unmapped.dimmed)
        XCTAssertEqual(unmapped.state, QuickActionLayout.setting(nil, off: 0, live: false))
        // The words are the shown language's (Feature.valueText), never the catalogue's English.
        XCTAssertEqual(onWord, feature.valueText(1))
        // The item builder routes the shortcut there (the simulation's Security state, whatever it reports).
        let clock = ManualScheduler()
        let c = makeModel(clock).startSimulation()
        clock.advance(4_000)
        let routed = CleanHomeQuickLogic.item("feature:proximity_key", entry, connection: c, recording: false)
        let direct = CleanHomeQuickLogic.proximityItem("feature:proximity_key", entry, c.security,
                                                         fresh: CleanHomeQuickLogic.statusLive(c.controls))
        XCTAssertEqual(routed.state, direct.state)
        XCTAssertEqual(routed.spokenState, direct.spokenState)
        c.close()
    }

    /// #933 F03: past the status's 7 s window (statusLive false) Proximity's value is a last known one, dimmed and said
    /// so, as every other circle's; with no value it stays at 65% with ", last seen".
    func testProximityGoesLastKnownWithTheStatusWindow() throws {
        let entry = try XCTUnwrap(HomeQuickActions.entry("feature:proximity_key"))
        let feature = try XCTUnwrap(ScooterCommands.feature("proximity_key"))
        var security = SecurityState()
        security.live = true; security.proximity = 1; security.proximityMapped = true
        let fresh = CleanHomeQuickLogic.proximityItem(entry.id, entry, security, fresh: true)
        XCTAssertEqual(fresh.state, QuickActionLayout.setting(1, off: 0, live: true))
        XCTAssertEqual(fresh.spokenState, feature.valueText(1))
        let stale = CleanHomeQuickLogic.proximityItem(entry.id, entry, security, fresh: false)
        XCTAssertEqual(stale.state, QuickActionLayout.setting(1, off: 0, live: false))
        XCTAssertEqual(stale.state?.dimmed, true)
        XCTAssertEqual(stale.spokenState, ControlsText.lastKnownValue(feature.valueText(1)))
        XCTAssertFalse(stale.lastSeen, "a value: said as last known, not ', last seen'")
        security.proximity = nil; security.proximityKept = nil
        let none = CleanHomeQuickLogic.proximityItem(entry.id, entry, security, fresh: false)
        XCTAssertTrue(none.lastSeen && none.dimmed)
    }

    /// #949 F02: Clean Home marks an unreadable Maximum speed (the top speed card's own row kind, a reading outside its
    /// four speeds) as the Widgets tile does: no value, said ", unreadable value".
    func testAnUnreadableTopSpeedIsMarkedOnClean() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        let scene = try XCTUnwrap(c.simulationScene)
        scene.scooter.replies[.vehicle]?[ScooterCommands.feature("maximum_speed")!.payloadOffset + 1] = 0
        clock.advance(3_000)
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "maximum_speed"))
        XCTAssertEqual(row.kind, .topSpeed)
        XCTAssertEqual(row.current, 0)
        XCTAssertFalse(row.options.contains { $0.value == 0 })
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:maximum_speed"))
        let item = CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false)
        XCTAssertTrue(item.unreadable)
        XCTAssertEqual(item.spokenName, entry.label + TextCatalog.string("dashboard_model_tile_desc_unreadable"))
        XCTAssertTrue(SettingTile.controlLook(row, c.controls, units: UnitPreferences.unitsDefault,
                                              variant: c.controlVariant("maximum_speed")).unreadable, "as the tile")
        c.close()
    }

    /// #941 F04: a Widgets Shortcuts square for an on/off control is lit only while its status is within the 7 s window,
    /// as the setting tile and Clean Home's circle: past it the square has no state, is drawn at 65% and says last seen.
    func testAShortcutsSquareFollowsTheStatusWindow() throws {
        let clock = ManualScheduler()
        func flush() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000); flush()
        XCTAssertEqual(c.phase, .ready)
        let rows = c.controls.sections.flatMap(\.rows)
        let row = try XCTUnwrap(rows.first { $0.kind == .toggle && $0.current != nil && QuickAccessActions.find("feature:" + $0.key) != nil })
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:" + row.key))
        XCTAssertEqual(ShortcutsWidget.switchedOn(entry, c), row.current == row.onValue, row.key)
        XCTAssertFalse(ShortcutsWidget.stale(entry, c))
        let scene = try XCTUnwrap(c.simulationScene)
        scene.scooter.silent = true
        let observed = try XCTUnwrap(c.session?.status.observedMs)
        clock.advance(observed + CapabilityResolver.statusMaxAgeMs - clock.nowMs); flush()
        XCTAssertNotNil(ShortcutsWidget.switchedOn(entry, c), "still within the window")
        clock.advance(1); flush()
        XCTAssertEqual(c.session?.state, .ready)
        XCTAssertNil(ShortcutsWidget.switchedOn(entry, c), "no state past the window")
        XCTAssertTrue(ShortcutsWidget.stale(entry, c))
        XCTAssertFalse(SettingTile.controlLook(CleanHomeQuickLogic.row(c, row.key), c.controls, units: UnitPreferences.unitsDefault).live,
                       "with the tile")
        scene.scooter.silent = false
        clock.advance(3_000); flush()
        XCTAssertNotNil(ShortcutsWidget.switchedOn(entry, c))
        XCTAssertFalse(ShortcutsWidget.stale(entry, c))
        c.close()
    }

    /// #933 F02: a readback outside the offered choices with a label of its own (the charge limit's unset 0, "Default
    /// (80%)") is said on Clean Home, as the Widgets tile shows it, and said as last known once its status is past the
    /// 7 s window.
    func testAnUnsetChargeLimitIsSaidAndSaidAsLastKnown() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let oem = try XCTUnwrap(SimulatorModels.entries.first {
            CapabilityResolver.decide("charge_limit", $0.descriptor, nil, nil).variant?.id == "charge_limit.oem"
        })
        model.chooseSimulatedModel(oem)
        let c = model.startSimulation()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        let variant = try XCTUnwrap(c.session?.decision("charge_limit").variant)
        XCTAssertEqual(variant.id, "charge_limit.oem")
        let scene = try XCTUnwrap(c.simulationScene)
        scene.scooter.replies[.vehicle]?[variant.offset + 1] = 0
        clock.advance(3_000)
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "charge_limit"))
        XCTAssertEqual(row.current, 0)
        XCTAssertFalse(row.options.contains { $0.value == 0 }, "outside the offered choices")
        let words = try XCTUnwrap(row.currentText)
        XCTAssertEqual(words, "Default (80%)")
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:charge_limit"))
        // The iPhone's simulated session judges an ordinary row's runtime as a real one's (only tries skip it), so a fresh
        // unset limit is refused here as on a real scooter (#979 F06): the circle says the Controls row's words after it.
        XCTAssertEqual(c.session?.decision("charge_limit").reason, .valueUnknown)
        XCTAssertEqual(CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false).spokenState,
                       words + ", unknown value · can't change safely")
        XCTAssertEqual(SettingTile.valueText(row, units: UnitPreferences.unitsDefault), words, "as the tile shows it")
        scene.scooter.silent = true
        clock.advance(8_000)
        XCTAssertFalse(CleanHomeQuickLogic.statusLive(c.controls))
        XCTAssertEqual(CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false).spokenState,
                       ControlsText.lastKnownValue(words))
        XCTAssertFalse(CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false).unreadable, "a labelled sentinel")
        // #949 F01: the link closes; the last known value keeps its label from the model's rules, not the gone session.
        c.close()
        XCTAssertNil(c.session)
        let kept = try XCTUnwrap(CleanHomeQuickLogic.row(c, "charge_limit"))
        XCTAssertEqual(kept.current, 0)
        let item = CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false)
        XCTAssertFalse(item.unreadable, "still the label after the disconnect")
        XCTAssertEqual(item.spokenState, ControlsText.lastKnownValue(words))
        let look = SettingTile.controlLook(kept, c.controls, units: UnitPreferences.unitsDefault,
                                           variant: c.controlVariant("charge_limit"))
        XCTAssertEqual(look.value, words, "the tile keeps its label")
        XCTAssertFalse(look.unreadable)
        XCTAssertFalse(look.live)
    }

    /// #941 F02: a readback with no label at all (the OEM charge limit reading 87, between its 5% steps, which Controls
    /// marks value unknown) is no value on Clean Home's circle and the Widgets tile, and VoiceOver says ", unreadable
    /// value" after the name, never "87"; live or past the window alike (QuickAccessGrid's unreadable).
    func testAnUnlabelledReadbackIsSaidAsUnreadable() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let oem = try XCTUnwrap(SimulatorModels.entries.first {
            CapabilityResolver.decide("charge_limit", $0.descriptor, nil, nil).variant?.id == "charge_limit.oem"
        })
        model.chooseSimulatedModel(oem)
        let c = model.startSimulation()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        let variant = try XCTUnwrap(c.session?.decision("charge_limit").variant)
        let scene = try XCTUnwrap(c.simulationScene)
        scene.scooter.replies[.vehicle]?[variant.offset + 1] = 87
        clock.advance(3_000)
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "charge_limit"))
        XCTAssertEqual(row.current, 87)
        XCTAssertFalse(row.options.contains { $0.value == 87 })
        XCTAssertEqual(c.session?.decision("charge_limit").reason, .valueUnknown, "Controls marks it unknown")
        XCTAssertTrue(CleanHomeQuickLogic.unreadable(row, variant))
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:charge_limit"))
        let unread = TextCatalog.string("dashboard_model_tile_desc_unreadable")
        for _ in 0..<2 {
            let item = CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false)
            XCTAssertNil(item.spokenState, "never the bare number")
            XCTAssertTrue(item.unreadable)
            XCTAssertEqual(item.spokenName, entry.label + unread)
            XCTAssertEqual(item.state, QuickActionLayout.setting(nil, off: nil, live: CleanHomeQuickLogic.valueLive(row, c.controls)))
            let look = SettingTile.controlLook(CleanHomeQuickLogic.row(c, "charge_limit"), c.controls, units: UnitPreferences.unitsDefault,
                                               variant: variant)
            XCTAssertEqual(look.value, L.noReading, "the tile's dash")
            XCTAssertNil(look.short)
            XCTAssertTrue(look.unreadable)
            scene.scooter.silent = true
            clock.advance(8_000)
        }
        // A value it offers is said again.
        scene.scooter.silent = false
        scene.scooter.replies[.vehicle]?[variant.offset + 1] = UInt8(try XCTUnwrap(row.options.first).value)
        clock.advance(3_000)
        let back = CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false)
        XCTAssertFalse(back.unreadable)
        XCTAssertEqual(back.spokenState, row.options.first?.label)
        c.close()
    }

    /// Just back and the Ride row ignore an end later than now by more than the margin (a clock set back, a damaged
    /// row): it counts as the earliest, and has no time to show.
    func testAnEndInTheFutureIsIgnored() {
        let now: Int64 = 1_767_225_600_000
        typealias R = (id: String, active: Bool, end: Int64)
        let rides: [R] = [("future", false, now + AppModel.futureEndMarginMs + 1), ("real", false, now - 60_000),
                          ("drift", false, now + AppModel.futureEndMarginMs)]
        XCTAssertEqual(AppModel.endedLast(rides, active: { $0.active }, end: { $0.end }, now: now)?.id, "drift", "within the margin counts")
        XCTAssertEqual(AppModel.endedLast(Array(rides.prefix(2)), active: { $0.active }, end: { $0.end }, now: now)?.id, "real")
        XCTAssertEqual(AppModel.endedLast(Array(rides.prefix(2)), active: { $0.active }, end: { $0.end })?.id, "future", "without now: as before")
        XCTAssertFalse(AppModel.shownEnd(now + AppModel.futureEndMarginMs + 1, now: now))
        XCTAssertTrue(AppModel.shownEnd(now - 1, now: now))
        XCTAssertTrue(AppModel.shownEnd(now, now: Int64.max), "no overflow at the edge")
        XCTAssertFalse(AppModel.shownEnd(Int64.max, now: now))
    }

    /// #867 r2: Just back breaks a near-tie (ends within the margin of the latest) by the newest start; the Ride row keeps
    /// Android's greatest end.
    func testJustBackBreaksANearTieByTheNewestStart() {
        let now: Int64 = 1_767_225_600_000
        typealias R = (id: String, active: Bool, start: Int64, end: Int64)
        let rides: [R] = [("long, ends last", false, now - 3_600_000, now - 10_000),
                          ("short, newer", false, now - 300_000, now - 40_000),
                          ("old", false, now - 7_200_000, now - 3_000_000)]
        XCTAssertEqual(AppModel.endedLast(rides, active: { $0.active }, end: { $0.end }, now: now)?.id, "long, ends last", "the Ride row")
        XCTAssertEqual(AppModel.endedLast(rides, active: { $0.active }, end: { $0.end }, now: now, start: { $0.start })?.id, "short, newer",
                       "Just back: within 60 s of the latest end, the newest start")
        let apart: [R] = [rides[0], ("short, newer", false, now - 300_000, now - 10_000 - AppModel.futureEndMarginMs - 1)]
        XCTAssertEqual(AppModel.endedLast(apart, active: { $0.active }, end: { $0.end }, now: now, start: { $0.start })?.id, "long, ends last",
                       "more than the margin apart: the end decides")
        // #895 r1: a start later than its own end never wins the tie against the ride ending last.
        let backwards: [R] = [rides[0], ("starts after it ends", false, now - 5_000, now - 30_000)]
        XCTAssertEqual(AppModel.endedLast(backwards, active: { $0.active }, end: { $0.end }, now: now, start: { $0.start })?.id, "long, ends last")
        // #904 r1: the clock went back during the ride that ends last (its start after its end): it stays Just back, not an
        // older ride ending within the margin before it.
        let jumpedBack: [R] = [("clock went back", false, now - 2_000, now - 10_000), ("older, near", false, now - 600_000, now - 30_000)]
        XCTAssertEqual(AppModel.endedLast(jumpedBack, active: { $0.active }, end: { $0.end }, now: now, start: { $0.start })?.id,
                       "clock went back")
        // #918 F01: closed (its Just back dismissed), it no longer wins outright: the near-tie picks the newer ride.
        XCTAssertEqual(AppModel.endedLast(jumpedBack, active: { $0.active }, end: { $0.end }, now: now, start: { $0.start },
                                          dismissed: { $0.id == "clock went back" })?.id, "older, near")
        XCTAssertEqual(AppModel.endedLast(jumpedBack, active: { $0.active }, end: { $0.end }, now: now, start: { $0.start },
                                          dismissed: { $0.id == "older, near" })?.id, "clock went back", "another ride closed: as before")
        let damaged: [R] = [("damaged", false, now, Int64.max)]
        XCTAssertEqual(AppModel.endedLast(damaged, active: { $0.active }, end: { $0.end }, now: now, start: { $0.start })?.id, "damaged",
                       "the only one still counts")
    }

    /// The Live Activity's clock range never reverses (a start past distantFuture would trap) and the Ride page's power
    /// age never overflows, whatever a damaged ride's times.
    func testDamagedTimesNeverTrapTheClockOrTheAge() {
        func state(_ start: Date?) -> VoltLiveAttributes.ContentState {
            VoltLiveAttributes.ContentState(
                kind: "ride", symbol: "s", title: "t", text: nil, clockStart: start, saving: false, reading: nil,
                action: "a", actionLabel: nil, actionAccessibility: nil, staleTitle: "t", staleText: "", staleTextShort: nil,
                staleKeeps: true, linkDown: false, plannedEnd: nil, endedTitle: nil, scooterName: "", accessibility: "", staleAccessibility: "")
        }
        for wall in [Int64.max, Int64.min] {
            let start = Date(timeIntervalSince1970: Double(wall) / 1000)
            let range = state(start).clockRange
            if start > Date.distantFuture { XCTAssertNil(range) } else { XCTAssertEqual(range?.upperBound, Date.distantFuture) }
        }
        XCTAssertNil(state(nil).clockRange)
        let now: Int64 = 1_767_225_600_000
        func fresh(_ wall: Int64, now: Int64 = now) -> Bool { LiveRideCard.powerFresh(power: 100, wallMs: wall, nowWall: now) }
        XCTAssertTrue(fresh(now - 4_000))
        XCTAssertFalse(fresh(now - 6_000))
        for wall in [Int64.min, Int64.max, 0] { XCTAssertFalse(fresh(wall), "\(wall)") }
        XCTAssertFalse(fresh(Int64.max, now: Int64.min))
        XCTAssertFalse(LiveRideCard.powerFresh(power: nil, wallMs: now, nowWall: now))
    }
}
