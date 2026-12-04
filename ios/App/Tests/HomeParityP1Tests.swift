// Parity lane P1 (Home: Clean polish): each ported size and rule against Android's numbers and Java, and Home's lock
// tap wait through the app's connection on the simulation with a ManualScheduler (nothing waits on real time).
import XCTest
import SwiftUI
import UIKit
import VoltKit
@testable import Volt

final class HomeParityP1Tests: XCTestCase {
    private func simulation(_ charge: SimulationScene.Charge = SimulationScene.Charge()) -> (ScooterConnection, ManualScheduler) {
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock, charge: charge),
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.start()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        return (c, clock)
    }

    private func lockFrames(_ c: ScooterConnection) -> Int {
        (c.simulationScene?.scooter.changes ?? []).filter { $0.request.feature == "lock" }.count
    }

    // MARK: header (CleanHeaderFit, CleanHomeScreen.round)

    /// The header's numbers: the status band's 8 above the text, the 48 name row, 4 under; 40 discs in 48 targets with an
    /// 18 icon; one button beside the name until Search exists (Android's one-button header).
    func testHeaderNumbers() {
        XCTAssertEqual(CleanHeaderFit.topDp, 8)
        XCTAssertEqual(CleanHeaderFit.bottomDp, 4)
        XCTAssertEqual(CleanHeaderFit.targetDp, 48)
        XCTAssertEqual(CleanHeaderFit.discDp, 40)
        XCTAssertEqual(CleanHeaderButton.iconPt, 18)
        XCTAssertEqual(CleanHomeHeader.buttons, 1)
        // ~80 at 1x: a 20 pt status line.
        XCTAssertEqual(CleanHeaderFit.heightDp(20, 30), 80)
    }

    /// The name takes the first that fits beside the button: one line full, one line smaller, two lines, then cut.
    func testTheNameShrinksBeforeItWraps() {
        let font = VoltType.homeName.uiFont(.large)
        let short = CleanHomeHeader.fit("UT5 MAX", rowWidth: 361, font: font)
        XCTAssertEqual(short.lines, 1)
        XCTAssertEqual(short.scale, 1)
        XCTAssertFalse(short.clipped)
        let width = { (t: String) -> CGFloat in (t as NSString).size(withAttributes: [.font: font]).width }
        // A name a little wider than the room: one line, smaller.
        let longer = "Weekday commuter scooter"
        // Room for 92% of its full width: it fits one line at 0.9 of its size.
        let room = (width(longer) * 0.92).rounded(.down)
        let fit = CleanHomeHeader.fit(longer, rowWidth: room + CGFloat(CleanHeaderFit.buttonsDp(1)), font: font)
        XCTAssertEqual(fit.lines, 1)
        XCTAssertEqual(fit.scale, 0.9, accuracy: 0.0001)
        // Far too long for one line even at 16/23: two lines.
        let two = CleanHomeHeader.fit("The very long name of my weekday commuter scooter", rowWidth: 240, font: font)
        XCTAssertEqual(two.lines, 2)
    }

    // MARK: battery card

    /// OverviewCard's Bar: nothing without a level, dim while last known, orange under 15% unless charging, else accent.
    func testBatteryBarColours() {
        XCTAssertEqual(HomeBatteryBar.fill(level: nil, live: true, charging: false), .none)
        XCTAssertEqual(HomeBatteryBar.fill(level: 0, live: true, charging: false), .none)
        XCTAssertEqual(HomeBatteryBar.fill(level: 64, live: false, charging: false), .dim)
        XCTAssertEqual(HomeBatteryBar.fill(level: 10, live: false, charging: false), .dim)
        XCTAssertEqual(HomeBatteryBar.fill(level: 14, live: true, charging: false), .orange)
        XCTAssertEqual(HomeBatteryBar.fill(level: 14, live: true, charging: true), .accent)
        XCTAssertEqual(HomeBatteryBar.fill(level: 15, live: true, charging: false), .accent)
    }

    /// overviewSpoken: the level or not reported, the spoken slot, then last seen, in Android's words.
    func testBatteryCardIsOneDescription() {
        XCTAssertEqual(DashboardState.overviewSpoken(level: 64, said: "", seen: nil), "Battery 64 percent")
        XCTAssertEqual(DashboardState.overviewSpoken(level: 64, said: "about 31 mi of range left", seen: nil),
                       "Battery 64 percent, about 31 mi of range left")
        XCTAssertEqual(DashboardState.overviewSpoken(level: 64, said: "Charging", seen: "2:49 PM"), "Battery 64 percent, Charging, last seen 2:49 PM")
        XCTAssertEqual(DashboardState.overviewSpoken(level: nil, said: "", seen: nil), "Battery not reported")
        XCTAssertEqual(DashboardState.overviewSpoken(level: nil, said: "", seen: "2:49 PM"), "Battery not reported, last seen 2:49 PM")
        // Through the connection: charging puts Charging in the slot, drawn and spoken, and no range.
        let (c, _) = simulation()
        let state = DashboardState(c)
        XCTAssertEqual(c.readings.charging, true)
        XCTAssertEqual(state.rangeLine, L.charging)
        XCTAssertEqual(state.rangeSpoken, L.charging)
        XCTAssertTrue(state.batterySpoken.hasSuffix(", " + L.charging), state.batterySpoken)
    }

    /// The parked simulation's range slot names the range left, spoken in full (BatteryOverviewSpeech.line).
    func testTheRangeSlotIsSpokenInFull() {
        let (c, _) = simulation(.start)
        let state = DashboardState(c)
        XCTAssertNotEqual(c.readings.charging, true)
        guard let figure = state.r.range.text else { return XCTFail("the simulation reports a range") }
        XCTAssertEqual(state.rangeSpoken, TextCatalog.string("dashboard_range_left_spoken", UnitWords.about(figure)))
        XCTAssertEqual(state.rangeLine, state.r.rangeLeftText)
    }

    /// DashboardScreen.readingGlyph over Ui.featureIcon.
    func testReadingGlyphs() {
        XCTAssertEqual(HomeReadingGlyph.key("odometer_km"), "route")
        XCTAssertEqual(HomeReadingGlyph.key("trip_km"), "route")
        XCTAssertEqual(HomeReadingGlyph.key("driving_mode"), "speed")
        XCTAssertEqual(HomeReadingGlyph.key("power_w"), "bolt")
        XCTAssertEqual(HomeReadingGlyph.key("battery_health_percent"), "heart")
        XCTAssertEqual(HomeReadingGlyph.key("temperature_c"), "temperature")
        XCTAssertEqual(HomeReadingGlyph.key("remaining_range_km"), "route")
        XCTAssertEqual(HomeReadingGlyph.key("voltage_v"), "energy")
        XCTAssertEqual(HomeReadingGlyph.key("battery_percent"), "battery")
        XCTAssertEqual(HomeReadingGlyph.key("something_else"), "tune")
        for key in HomeReadings.catalog {
            let icon = HomeReadingGlyph.key(key)
            XCTAssertTrue(VoltLineIcon.drawn.contains(icon) || HomeReadingGlyph.fallback[icon] != nil, "\(key): \(icon)")
        }
    }

    // MARK: subjects

    /// Android's 15 dp chevron; the Service row says a check is due; the Ride row's distance at one decimal.
    func testSubjectRows() {
        XCTAssertEqual(CleanSubjectsList.chevronPt, 15)
        XCTAssertEqual(SubjectRow.spokenName("Service", due: true), "Service, maintenance due")
        XCTAssertEqual(SubjectRow.spokenName("Service", due: false), "Service")
        XCTAssertEqual(RideText.distance(10, units: "km", decimals: 1).text, "10.0 km")
        XCTAssertEqual(RideText.distance(10, units: "mi", decimals: 1).text, "6.2 mi")
    }

    // MARK: Overview readings (HomeReadingsEditor, chooseOverviewReading)

    /// The row's line, the picker's search (no match: no groups), and the line under each reading.
    func testOverviewReadingsSheetRules() {
        XCTAssertEqual(HomeReadingsText.summary(HomeReadings.defaults), L.odometer + ", " + L.driveMode)
        XCTAssertEqual(HomeReadingPicker.groups(query: "").flatMap(\.1), HomeReadings.catalog, "all of it, in order")
        XCTAssertTrue(HomeReadingPicker.groups(query: "zzqx").isEmpty, "No matching readings")
        let volts = HomeReadingPicker.groups(query: "VOLT").flatMap(\.1)
        XCTAssertTrue(volts.contains("voltage_v"), "\(volts)")
        XCTAssertFalse(volts.contains("odometer_km"))
        let keys = HomeReadings.defaults
        XCTAssertEqual(HomeReadingPicker.below(keys[1], slot: 0, keys: keys, value: "Sport"), HomeReadingsText.slot(1), "the other slot's")
        XCTAssertEqual(HomeReadingPicker.below("voltage_v", slot: 0, keys: keys, value: nil), "Not reported")
        XCTAssertEqual(HomeReadingPicker.below("voltage_v", slot: 0, keys: keys, value: "52.1 V"), "52.1 V")
    }

    // MARK: simulation

    /// The rider's simulation starts as Android's: Parked, 78%, unlocked, not charging.
    func testTheSimulationStartsParked() {
        let (c, _) = simulation(.start)
        XCTAssertEqual(c.simulationScene?.batteryPercent, 78)
        XCTAssertEqual(c.simulationScene?.charging, false)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        XCTAssertNotEqual(c.readings.charging, true)
    }

    // MARK: Home's lock tap wait (LockTapQueue)

    /// A Home tap behind another setting's write waits (the bar shows its side, Updating) and goes out once when that
    /// write settles; nothing is refused as busy.
    func testAHomeTapBehindAnotherWriteWaitsThenGoesOut() {
        let (c, clock) = simulation()
        XCTAssertEqual(c.controls.lock.state, .locked)
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockQueue.waiting, "held, not refused")
        XCTAssertNil(c.homeLockNote)
        XCTAssertTrue(DashboardState(c).lockBar.pending)
        XCTAssertEqual(DashboardState(c).lockBar.pendingLocks, false, "the requested side")
        XCTAssertEqual(lockFrames(c), 0)
        for _ in 0..<6 { clock.advance(500) }
        XCTAssertEqual(lockFrames(c), 1, "sent once the other write settled")
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        XCTAssertFalse(c.homeLockQueue.waiting)
    }

    /// A tap still held when LockTapQueue.holdMs runs out goes back with Android's words and is never sent late.
    func testAHomeTapNeverGoesOutLate() {
        let (c, clock) = simulation()
        c.simulationScene?.scooter.acknowledgesChanges = false
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockQueue.waiting)
        clock.advance(LockTapQueue.holdMs + 200)
        XCTAssertFalse(c.homeLockQueue.waiting)
        XCTAssertEqual(c.homeLockNote, TextCatalog.string("ble_lock_not_ready"))
        XCTAssertEqual(DashboardState(c).lockBar.note, TextCatalog.string("ble_lock_not_ready"))
        clock.advance(10_000)
        XCTAssertEqual(lockFrames(c), 0, "never sent after the hold")
    }

    /// A tap with nothing in the way goes out at once, as before.
    func testAHomeTapGoesOutAtOnceWhenItCan() {
        let (c, clock) = simulation()
        c.homeLockTap(false)
        XCTAssertEqual(lockFrames(c), 1)
        clock.advance(1_500)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        XCTAssertFalse(c.homeLockQueue.waiting)
    }

    // MARK: #767 r1

    /// F02: Home says why the connection stopped, for every stop reason (a refused key, another scooter, no key, each
    /// session failure), above a held note; a held note alone has Dismiss; then Bluetooth's reason.
    func testHomeSaysWhyTheConnectionStopped() {
        let failures: [SessionFailure] = [.ownerRejected(1), .ownerCheckFailed(nil), .unrecognisedScooter, .notExpectedScooter,
                                          .unsupportedFirmware, .writeFailed, .writeTimedOut]
        let reasons = [L.notThisScooter, L.noKey] + failures.map { L.failure($0) }
        for reason in reasons {
            let note = DashboardState.homeNote(heldNote: nil, stoppedReason: reason, bluetoothReason: nil)
            XCTAssertEqual(note?.text, reason)
            XCTAssertEqual(note?.dismissable, false, "Connect on the Lock card is the way on")
            XCTAssertEqual(DashboardState.homeNote(heldNote: "held", stoppedReason: reason, bluetoothReason: nil)?.text, reason)
        }
        XCTAssertEqual(DashboardState.homeNote(heldNote: L.keptPreviousKey, stoppedReason: nil, bluetoothReason: nil)?.dismissable, true)
        for why in [L.homeBluetoothOff, L.homeBluetoothNeeded, L.homeNoBluetooth] {
            XCTAssertEqual(DashboardState.homeNote(heldNote: nil, stoppedReason: nil, bluetoothReason: why)?.text, why)
        }
        XCTAssertNil(DashboardState.homeNote(heldNote: nil, stoppedReason: nil, bluetoothReason: nil))
        // A live simulation: nothing to say.
        let (c, _) = simulation(.start)
        XCTAssertNil(DashboardState(c).homeNote)
    }

    /// F06: a range that stopped updating is said as last known.
    func testAStaleRangeIsSaidAsLastKnown() {
        XCTAssertEqual(DashboardState.rangeSpoken(charging: false, figure: "31 mi", live: true),
                       TextCatalog.string("dashboard_range_left_spoken", UnitWords.about("31 mi")))
        XCTAssertEqual(DashboardState.rangeSpoken(charging: false, figure: "31 mi", live: false),
                       TextCatalog.string("dashboard_range_left_spoken", UnitWords.about("31 mi")) + ", " + L.lastKnown)
        XCTAssertEqual(DashboardState.rangeSpoken(charging: true, figure: "31 mi", live: false), L.charging)
        XCTAssertEqual(DashboardState.rangeSpoken(charging: false, figure: nil, live: false), "")
    }

    /// F07 + F10: with both units the odometer's text has both (the picker's line and the card's spoken value).
    func testBothUnitsAreKeptInTheOdometersText() {
        let (c, _) = simulation(.start)
        let dual = ValueText(DashboardState(c, units: "dual", temperature: "c").r.odometer).joined
        XCTAssertTrue(dual.contains(" / "), dual)
        XCTAssertTrue(dual.contains("mi") && dual.contains("km"), dual)
    }

    /// F04: a Home tap's note gives way to a newer lock change (from Controls here).
    func testAHomeTapsNoteGivesWayToANewerLock() {
        let (c, clock) = simulation()
        c.simulationScene?.scooter.acknowledgesChanges = false
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        clock.advance(LockTapQueue.holdMs + 200)
        XCTAssertEqual(DashboardState(c).lockBar.note, TextCatalog.string("ble_lock_not_ready"))
        c.simulationScene?.scooter.acknowledgesChanges = true
        for _ in 0..<20 where c.phase != .ready || c.controls.lock.pending { clock.advance(500) }
        _ = c.lock(false)
        XCTAssertNil(c.homeLockNote, "the newer change has its own result")
        XCTAssertNotEqual(DashboardState(c).lockBar.note, TextCatalog.string("ble_lock_not_ready"))
    }

    /// #767 r1 F05: the card's spoken "last seen" is the battery reading's own time, not the connection's newest report
    /// (DashboardScreen.overviewSpoken's charge.capturedWallMs). Here a status reply, with no battery in it, comes two
    /// seconds after the last battery reading, then the link drops.
    func testTheBatterySaysItsOwnLastSeenTime() throws {
        let (c, clock) = simulation(.start)
        let scooter = try XCTUnwrap(c.simulationScene?.scooter)
        let session = scooter.session
        let battery = try XCTUnwrap(c.diagnosticMetrics.first { $0.key == "battery_percent" })
        scooter.session = nil                       // two seconds of reports that never arrive (under the write timeout)
        clock.advance(2_000)
        scooter.session = session
        scooter.push(Int(ReadCommand.vehicle.rawValue), try XCTUnwrap(scooter.replies[.vehicle]))
        clock.advance(100)                          // the status reply lands; no battery report yet
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.diagnosticMetrics.first { $0.key == "battery_percent" }?.updatedMs, battery.updatedMs, "no newer battery")
        XCTAssertGreaterThan(c.lastSeenSessionMs, battery.updatedMs + 1_500, "a newer report")
        c.transportLost()
        let state = DashboardState(c)
        XCTAssertFalse(state.r.batteryLive)
        let seen = try XCTUnwrap(state.batterySeen)
        let last = try XCTUnwrap(state.lastSeen)
        let gap = Double(c.lastSeenSessionMs - battery.updatedMs) / 1000
        XCTAssertGreaterThan(gap, 1.5)
        XCTAssertEqual(last.timeIntervalSince(seen), gap, accuracy: 0.05, "the battery's own time, before the last report")
        let text = DashboardState.lastSeenText(seen)
        XCTAssertEqual(state.batterySpoken, DashboardState.overviewSpoken(level: state.r.batteryPercent, said: state.rangeSpoken,
                                                                         seen: text.isEmpty ? nil : text))
    }

    /// #767 r1 F08: Developer options › Scene switches the rider's simulation between Parked, Riding and Charging at
    /// once, and a scene rebuilt by a reopen keeps the choice (BleController.setSimulationScene).
    func testTheSimulationSwitchesScenes() throws {
        let (c, clock) = simulation(.start)
        XCTAssertEqual(c.simulatedScene, .parked)
        c.setSimulatedScene(.riding)
        clock.advance(6_000)
        XCTAssertEqual(c.simulatedScene, .riding)
        XCTAssertGreaterThan(c.readings.speed.raw ?? 0, 0, "riding the loop")
        c.setSimulatedScene(.charging)
        clock.advance(3_000)
        XCTAssertEqual(c.readings.speed.raw ?? -1, 0, "a switch stops the ride at once")
        XCTAssertEqual(DashboardState(c).r.charging, true, "plugged in and charging")
        c.setSimulatedScene(.parked)
        clock.advance(3_000)
        XCTAssertEqual(DashboardState(c).r.charging, false)
        // A reopen after the simulated scooter closed builds a fresh one (its lock and counters start over): it starts in
        // the charge's own scene again, never riding unlocked (#795 r1).
        c.setSimulatedScene(.riding)
        c.simulationScene?.scooter.close()
        c.transportLost()
        for _ in 0..<20 where c.phase != .ready { clock.advance(500) }
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.simulatedScene, .parked)
        clock.advance(3_000)
        XCTAssertEqual(c.readings.speed.raw ?? -1, 0, "standing")
    }

    /// #795 r1 F05 (P2): Home's overview names a reading as Android's Home does (DashboardScreen.readingCaption over
    /// cardLabel): an unsigned current or power is "Battery current" or "Power", never with a direction, at every rung and
    /// in what VoiceOver reads. Data keeps its own label.
    func testHomeNamesReadingsByAndroidsCardLabel() {
        for key in ["current_a", "power_w"] {
            let names = VoltDashboard.cardNames(key)
            for name in [names.full, names.normal, names.compact] {
                XCTAssertFalse(name.contains(L.directionUnknown), "\(key): \(name)")
                XCTAssertFalse(name.contains("(signed)"), "\(key): \(name)")
            }
        }
        XCTAssertEqual(VoltDashboard.cardNames("current_a").full, TextCatalog.string("readings_current_a_short"))
        XCTAssertEqual(VoltDashboard.cardNames("current_a").compact, TextCatalog.string("readings_current_a_compact"))
        XCTAssertEqual(VoltDashboard.cardNames("power_w").compact, TextCatalog.string("readings_power_w_compact"))
        XCTAssertEqual(VoltDashboard.cardNames("remaining_range_km").full, TextCatalog.string("dashboard_estimated_range"))
    }

    /// #795 r1: the battery's spoken time is the shown level's own. The session's reading once it has one; before it
    /// reports a battery level (right after a reconnect), the kept level's own time, not the newest report's.
    func testTheShownBatteryLevelsTimeIsSpoken() {
        XCTAssertEqual(ScooterConnection.batteryWallMs(own: 3_000, keptShown: true, keptBattery: 1_000, kept: 2_000, restored: true), 3_000)
        XCTAssertEqual(ScooterConnection.batteryWallMs(own: nil, keptShown: true, keptBattery: 1_000, kept: 2_000, restored: true), 1_000,
                       "reconnected, no battery yet: the kept level's own time")
        XCTAssertEqual(ScooterConnection.batteryWallMs(own: nil, keptShown: true, keptBattery: nil, kept: 2_000, restored: true), 2_000)
        XCTAssertEqual(ScooterConnection.batteryWallMs(own: nil, keptShown: false, keptBattery: nil, kept: 2_000, restored: true), 2_000,
                       "readings restored at launch")
        XCTAssertNil(ScooterConnection.batteryWallMs(own: nil, keptShown: false, keptBattery: nil, kept: 2_000, restored: false))
    }

    /// #795 r1: a reconnect carries the earlier session's battery time over with its kept level (adopt), so it is
    /// the battery's own time (before the last report), not the time of the link's end.
    func testAReconnectKeepsTheBatterysOwnTime() throws {
        let (c, clock) = simulation(.start)
        let scooter = try XCTUnwrap(c.simulationScene?.scooter)
        let session = scooter.session
        let battery = try XCTUnwrap(c.diagnosticMetrics.first { $0.key == "battery_percent" })
        scooter.session = nil
        clock.advance(2_000)
        scooter.session = session
        scooter.push(Int(ReadCommand.vehicle.rawValue), try XCTUnwrap(scooter.replies[.vehicle]))
        clock.advance(100)
        let ownTime = try XCTUnwrap(c.shownBatteryWallMs)
        XCTAssertGreaterThan(c.lastSeenSessionMs, battery.updatedMs + 1_500)
        c.transportLost()
        for _ in 0..<20 where c.phase != .ready { clock.advance(250) }
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.keptBatteryWallMs, ownTime, "the kept level keeps its own time over the reconnect")
    }

    /// #767 r2: a tap waiting behind another write when the link drops goes back with "Connection lost", and that note
    /// goes once the automatic reconnect is back.
    func testAConnectionLostNoteGoesWhenTheLinkIsBack() {
        let (c, clock) = simulation()
        c.simulationScene?.scooter.acknowledgesChanges = false
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockQueue.waiting, "held behind the charge limit")
        c.transportLost()
        clock.advance(200)
        XCTAssertFalse(c.homeLockQueue.waiting)
        XCTAssertEqual(c.homeLockNote, TextCatalog.string("ble_lock_connection_lost"))
        XCTAssertEqual(DashboardState(c).lockBar.note, TextCatalog.string("ble_lock_connection_lost"), "shown while away")
        c.simulationScene?.scooter.acknowledgesChanges = true
        for _ in 0..<20 where c.phase != .ready { clock.advance(500) }
        XCTAssertEqual(c.phase, .ready, "reconnected")
        XCTAssertNil(c.homeLockNote, "the drop's note went with the reconnect")
    }
}
