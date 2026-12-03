// tests/MaintenanceDistanceTest.java on the iPhone: the forward-only maintenance odometer (forward, 8 and 16-bit
// wraps, resets, swaps, merges, odd input, past odometer values and the write throttle), case for case.

import XCTest
@testable import VoltKit

final class MaintenanceDistanceTests: XCTestCase {
    private let wall: Int64 = 1_800_000_000_000, day: Int64 = 86_400_000
    private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
    private let utc = TimeZone(identifier: "UTC")!

    func testForward() {
        var d = MaintenanceDistance()
        XCTAssertTrue(!d.hasBaseline && !d.everRead && !d.stale(wall), "a new scooter has no baseline and is not stale")
        XCTAssertTrue(d.observe(2009.4, 32, wall).kind == .first && d.accumulatedKm == 0 && d.everRead, "the first read baselines without adding")
        let o = d.observe(2012.1, 32, wall + 1000)
        XCTAssertTrue(o.kind == .forward && near(o.addedKm, 2.7) && near(d.accumulatedKm, 2.7), "a forward reading adds its delta")
        XCTAssertTrue(d.observe(2012.1, 32, wall + 2000).kind == .same && near(d.accumulatedKm, 2.7), "the same reading adds nothing")
        XCTAssertTrue(d.observe(2412.1, 32, wall + 30 * day).kind == .forward && near(d.accumulatedKm, 402.7), "a big jump is counted in full")
        for i in 0..<1000 { _ = d.observe(2412.1 + Double(i + 1) * 0.1, 32, wall + 31 * day + Int64(i)) }
        XCTAssertTrue(near(d.accumulatedKm, 502.7), "a thousand tenths sum without binary noise: \(d.accumulatedKm)")
        XCTAssertTrue(d.stale(wall + 31 * day + 999 + 8 * day) && !d.stale(wall + 31 * day + 999 + 6 * day), "stale after 7 days")
    }

    func testWraps() {
        var d = MaintenanceDistance()
        _ = d.observe(6550.0, 16, wall)
        var o = d.observe(2.5, 16, wall + 1)
        XCTAssertTrue(o.kind == .wrap && near(o.addedKm, 6.1) && near(d.accumulatedKm, 6.1) && d.resetWall == 0, "16-bit wraps at 6,553.6")
        XCTAssertTrue(d.observe(10.0, 16, wall + 2).kind == .forward && near(d.accumulatedKm, 13.6), "counting goes on after the wrap")
        var v0 = MaintenanceDistance()
        _ = v0.observe(250, 8, wall)
        o = v0.observe(4, 8, wall + 1)
        XCTAssertTrue(o.kind == .wrap && near(o.addedKm, 10) && near(v0.accumulatedKm, 10), "a 1-byte field wraps at 256")
        var edge = MaintenanceDistance()
        _ = edge.observe(6553.6 * 0.95, 16, wall)
        XCTAssertEqual(edge.observe(1.0, 16, wall + 1).kind, .wrap, "the top 5 % counts as near the wrap")
        var ambiguous = MaintenanceDistance()
        _ = ambiguous.observe(250, 8, wall)
        o = ambiguous.observe(240, 8, wall + 1)
        XCTAssertTrue(o.kind == .reset && o.addedKm == 0 && ambiguous.accumulatedKm == 0 && ambiguous.resetWall == wall + 1, "250 to 240 is a reset")
        var outside = MaintenanceDistance()
        _ = outside.observe(250, 8, wall)
        XCTAssertTrue(outside.observe(20, 8, wall + 1).kind == .reset && outside.accumulatedKm == 0, "250 to 20 is a reset")
        var midField = MaintenanceDistance()
        _ = midField.observe(6550.0, 16, wall)
        XCTAssertTrue(midField.observe(400.0, 16, wall + 1).kind == .reset && midField.accumulatedKm == 0, "16-bit 6,550 to 400 is a reset")
        var bottom = MaintenanceDistance()
        _ = bottom.observe(250, 8, wall)
        XCTAssertTrue(bottom.observe(12, 8, wall + 1).kind == .wrap && near(bottom.accumulatedKm, 18), "250 to 12 is a wrap")
        var wide = MaintenanceDistance()
        _ = wide.observe(6550.0, 32, wall)
        XCTAssertTrue(wide.observe(2.5, 32, wall + 1).kind == .reset && wide.accumulatedKm == 0, "32-bit backwards is a reset")
    }

    func testResets() {
        var d = MaintenanceDistance()
        _ = d.observe(3000.0, 16, wall)
        _ = d.observe(3100.0, 16, wall + 1)
        let o = d.observe(12.0, 16, wall + 2)
        XCTAssertTrue(o.kind == .reset && o.addedKm == 0 && near(d.accumulatedKm, 100) && d.resetWall == wall + 2, "backwards is a reset")
        XCTAssertTrue(d.observe(20.0, 16, wall + 3).kind == .forward && near(d.accumulatedKm, 108), "counting goes on from the new baseline")
        var glitch = MaintenanceDistance()
        _ = glitch.observe(500.0, 32, wall); _ = glitch.observe(499.9, 32, wall + 1)
        XCTAssertTrue(glitch.resetWall == 0 && glitch.lastRawKm == 500.0 && glitch.accumulatedKm == 0, "a 0.1 km glitch is ignored")
        _ = glitch.observe(500.5, 32, wall + 2)
        XCTAssertTrue(near(glitch.accumulatedKm, 0.5), "and the next reading counts from the higher value")
        var firmware = MaintenanceDistance()
        _ = firmware.observe(1000.0, 16, wall); _ = firmware.observe(1001.0, 16, wall + 1)
        XCTAssertTrue(firmware.observe(7554.6, 32, wall + 2).kind == .rebaseline && near(firmware.accumulatedKm, 1) && firmware.bits == 32,
                      "a field width change re-baselines without adding")
    }

    func testSwapAndMerge() {
        var d = MaintenanceDistance()
        _ = d.observe(1200.0, 32, wall); _ = d.observe(1500.0, 32, wall + 1)
        _ = d.observe(0.4, 32, wall + 2)
        XCTAssertTrue(near(d.accumulatedKm, 300) && d.resetWall == wall + 2, "a swapped dashboard keeps the counted distance")
        var moved = d
        moved.clearBaseline()
        XCTAssertTrue(!moved.hasBaseline && moved.everRead && near(moved.accumulatedKm, 300), "a cleared baseline keeps the count")
        XCTAssertTrue(moved.observe(9000.0, 32, wall + 3).kind == .rebaseline && near(moved.accumulatedKm, 300) && moved.resetWall == wall + 2,
                      "the other scooter's first reading re-baselines")
        XCTAssertTrue(moved.observe(9001.0, 32, wall + 4).kind == .forward && near(moved.accumulatedKm, 301), "then it counts normally")
        XCTAssertEqual(d.lastRawKm, 0.4, "a copy is independent")
    }

    func testOddInput() {
        var d = MaintenanceDistance()
        for bad in [Double.nan, .infinity, -1] {
            XCTAssertTrue(d.observe(bad, 32, wall).kind == .ignored && !d.everRead, "an invalid reading is ignored: \(bad)")
        }
        _ = d.observe(100, 32, wall + 10)
        _ = d.observe(101, 32, wall)
        XCTAssertTrue(d.lastWall == wall + 10 && near(d.accumulatedKm, 1), "an older clock still counts; lastWall never goes back")
    }

    func testPastOdometer() {
        var first = MaintenanceDistance()
        _ = first.observe(2000, 32, wall)
        let at = first.accumulatedAtRaw(1000)
        XCTAssertTrue(at.kind == .ok && near(at.accKm, -1000), "done at 1,000 km, first read at 2,000 km")
        let r = MaintenancePolicy.create(id: "b", task: MaintenanceDefaults.brakes, name: "", km: 500.0, days: 0, months: 0, notify: true,
                                         baseWall: wall, baseAccKm: at.accKm, nowWall: wall)!
        XCTAssertEqual(MaintenancePolicy.status(r, wall, first.accumulatedKm, utc).state, .due, "a 500 km reminder from then is already due")
        XCTAssertTrue(first.accumulatedAtRaw(0).kind == .ok && near(first.accumulatedAtRaw(0).accKm, -2000), "the whole odometer since new")
        _ = first.observe(2400, 32, wall + 1)
        XCTAssertTrue(near(first.accumulatedAtRaw(1100).accKm, -900) && near(first.accumulatedAtRaw(2400).accKm, 400), "a past value maps")
        XCTAssertEqual(first.accumulatedAtRaw(2500).kind, .ahead, "a value ahead of the reading is declined")
        XCTAssertTrue(first.accumulatedAtRaw(-1).kind == .invalid && first.accumulatedAtRaw(.nan).kind == .invalid, "bad input is declined")
        XCTAssertTrue(MaintenanceDistance().accumulatedAtRaw(10).kind == .noBaseline && MaintenanceDistance().accumulatedAtRaw(10).accKm.isNaN,
                      "no baseline is declined")
        _ = first.observe(30, 32, wall + 2)
        XCTAssertEqual(first.accumulatedAtRaw(10).kind, .beforeReset, "a value from before the reset is declined")
        _ = first.observe(80, 32, wall + 3)
        XCTAssertTrue(first.accumulatedAtRaw(30).kind == .ok && near(first.accumulatedAtRaw(30).accKm, 400) && near(first.accumulatedAtRaw(50).accKm, 420),
                      "values since the reset map onto the count")
        var lap = MaintenanceDistance()
        _ = lap.observe(6500, 16, wall); _ = lap.observe(6550, 16, wall + 1); _ = lap.observe(100, 16, wall + 2)
        XCTAssertTrue(lap.accumulatedAtRaw(20).kind == .ok && near(lap.accumulatedAtRaw(20).accKm, lap.accumulatedKm - 80), "the current lap maps")
        XCTAssertEqual(lap.accumulatedAtRaw(6520).kind, .ahead, "a value from the lap before the wrap is declined")
        var width = MaintenanceDistance()
        _ = width.observe(1000, 16, wall); _ = width.observe(7554.6, 32, wall + 1)
        XCTAssertTrue(width.accumulatedAtRaw(7000).kind == .beforeReset && width.accumulatedAtRaw(7554.6).kind == .ok, "after a width change")
        var merged = MaintenanceDistance()
        _ = merged.observe(100, 32, wall); _ = merged.observe(400, 32, wall + 1); _ = merged.observe(50, 32, wall + 2)
        merged.clearBaseline(); _ = merged.observe(9000, 32, wall + 3)
        XCTAssertTrue(merged.accumulatedAtRaw(8000).kind == .ok && near(merged.accumulatedAtRaw(8000).accKm, 300 - 1000), "after a merge")
    }

    func testThrottle() {
        var d = MaintenanceDistance()
        XCTAssertTrue(d.worthSaving(nil), "nothing saved yet: save")
        _ = d.observe(100.0, 32, wall)
        var saved = d
        XCTAssertFalse(d.worthSaving(saved), "unchanged: no write")
        _ = d.observe(100.05, 32, wall + 1)
        XCTAssertFalse(d.worthSaving(saved), "under 0.1 km: no write")
        _ = d.observe(100.1, 32, wall + 2)
        XCTAssertTrue(d.worthSaving(saved), "0.1 km: write")
        saved = d; _ = d.observe(3.0, 32, wall + 3)
        XCTAssertTrue(d.worthSaving(saved), "a reset is always written")
        saved = d; d.clearBaseline()
        XCTAssertTrue(d.worthSaving(saved), "a cleared baseline is written")
        var still = MaintenanceDistance()
        _ = still.observe(500, 32, wall)
        var disk = still
        _ = still.observe(500, 32, wall + 5 * 3_600_000)
        XCTAssertFalse(still.worthSaving(disk), "the same reading within 6 h: no write")
        _ = still.observe(500, 32, wall + 8 * day)
        XCTAssertTrue(still.worthSaving(disk), "the same reading 8 days later is written")
        disk = still
        XCTAssertFalse(disk.stale(wall + 8 * day + 1000), "so the saved copy is not stale after a restart")
        _ = still.observe(500.05, 32, wall + 8 * day + 2000)
        XCTAssertFalse(still.worthSaving(disk), "and the next poll right after is not written again")
    }
}
