// FOLLOWUPS "#740 Home follow-ups 2 r1" (the view-side items): Home style's rows in a simulation, the page line's
// VoiceOver trait with no connection, the odometer carry-over's way in from Home style, and a carried odometer spoken
// with both units.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class HomeFollowups3Tests: XCTestCase {
    private func makeModel(_ clock: ManualScheduler, _ name: String) -> (AppModel, UserDefaults) {
        let settings = UserDefaults(suiteName: name)!
        settings.removePersistentDomain(forName: name)
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock },
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true))
        return (model, settings)
    }

    /// F06: a running simulation keeps its own quick actions and readings, so Home style offers them.
    func testHomeStyleRowsShowInASimulation() {
        let clock = ManualScheduler()
        let (model, _) = makeModel(clock, "volt-home-followups-3-sim")
        XCTAssertFalse(HomeStylePage.showsScooterRows(model), "no scooter saved, no simulation: nowhere to keep them")
        let c = model.startSimulation()
        clock.advance(2_000)
        XCTAssertTrue(HomeStylePage.showsScooterRows(model), "the simulation keeps them in memory")
        model.chooseHomeReading(0, HomeReadings.driveMode)
        XCTAssertEqual(model.homeReadingKeys()[0], HomeReadings.driveMode, "a choice made in the simulation is kept")
        c.close()
    }

    /// F07: with no connection the page line opens nothing, so VoiceOver isn't told it's a button.
    func testPageLineIsAButtonOnlyWhenItOpensSomething() {
        XCTAssertEqual(PageConnectionLineView.traits(opens: true), .isButton)
        XCTAssertEqual(PageConnectionLineView.traits(opens: false), [])
        XCTAssertFalse(PageConnectionLineView.Words(rungs: ["Disconnected"], spoken: "Disconnected", busy: false, opens: false).opens)
    }

    /// F08: the carry-over's explanation is reachable from Home style whichever readings Home shows; nothing without one.
    func testTheCarryOverIsOfferedFromHomeStyle() throws {
        let km: (Double) -> String = { JavaFormat.fixed($0, 1) + " km" }
        XCTAssertNil(HomeStylePage.carryLine(nil, odometer: km))
        let base: Int64 = 1_760_000_000_000
        let record = OdometerCarry()
        _ = record.observe(90_000, bits: MaintenanceDistance.bits32, frame: 1, wall: base)
        XCTAssertNil(HomeStylePage.carryLine(record, odometer: km), "nothing carried yet")
        _ = record.observe(100, bits: MaintenanceDistance.bits32, frame: 2, wall: base + 1_000)
        _ = record.observe(100.1, bits: MaintenanceDistance.bits32, frame: 3, wall: base + 2_000) // within the 0.2 km jitter band
        XCTAssertEqual(record.carries.count, 1)
        let line = HomeStylePage.carryLine(record, odometer: km)
        XCTAssertEqual(line?.title, TextCatalog.string("dashboard_odometer_carry_title"))
        XCTAssertEqual(line?.includes, TextCatalog.string("dashboard_odometer_carry_includes", km(record.carriedKm),
                                                          OdometerCarrySheet.date(try XCTUnwrap(record.last).wall)))
    }

    /// F09: a carried odometer drawn in both units is spoken in both, with the cue's words until opened.
    func testACarriedOdometerIsSpokenWithBothUnits() {
        let value = ValueText(ReadingValue(number: "62.1", unit: "mi", raw: 100, live: true, secondary: "100.0 km"))
        let plain = VoltDashboard.carriedOdometerSpoken(value, cue: false)
        XCTAssertEqual(plain, L.odometer + ", " + value.joined)
        XCTAssertTrue(plain.contains("100.0"), plain)
        XCTAssertEqual(VoltDashboard.carriedOdometerSpoken(value, cue: true),
                       TextCatalog.string("dashboard_odometer_carry_spoken", plain))
    }
}
