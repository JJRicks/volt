// #738's review leftovers in VoltKit: Home's last readings seeded from the history's latest snapshot (r1 F02), and the
// storage figure's refresh gate (r1 F06; MoreScreen.refreshHistoryStorage's 10 s, StatsScreen.refreshStoredSize's 60 s).
import XCTest
@testable import VoltKit

final class HistorySeedTests: XCTestCase {
    private func reading(_ key: String, _ value: String?, _ number: Double?) -> HistoryReading {
        HistoryReading(key: key, label: key, group: "Battery", value: value, unit: HistoryCatalog.unitFor(key), number: number,
                       capturedWallMs: 1_700_000_000_000, live: true)
    }

    func testTheLatestSnapshotSeedsLastKnownReadings() throws {
        var readings = OrderedMap<HistoryReading>()
        readings.put("battery_percent", reading("battery_percent", "67 %", 67))
        readings.put("voltage_v", reading("voltage_v", "50.10 V", 50.1))
        readings.put("charging_state", reading("charging_state", nil, nil))
        let snapshot = HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: 1_700_000_123_000)
        let kept = try XCTUnwrap(LastKnownReadings(history: snapshot))
        XCTAssertEqual(kept.capturedWallMs, 1_700_000_123_000)
        XCTAssertEqual(kept.entries.map(\.key), ["battery_percent", "voltage_v"], "a reading with no value isn't kept")
        XCTAssertEqual(kept.entries.first?.number, 67)
        let t = kept.telemetry()
        XCTAssertEqual(t.number("battery_percent"), 67)
        XCTAssertEqual(t.metric("battery_percent")?.updatedMs, 0, "last known, never live")
    }

    func testASnapshotWithNoNumberSeedsNothing() {
        XCTAssertNil(LastKnownReadings(history: .empty))
        var readings = OrderedMap<HistoryReading>()
        readings.put("firmware", reading("firmware", "1.0.2", nil))
        XCTAssertNil(LastKnownReadings(history: HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: 5)))
    }

    func testTheStorageCardAsksAtMostEveryTenSecondsAndNeverWhilePending() {
        var gate = HistoryRefreshGate(intervalMs: HistoryRefreshGate.storageCardMs)
        XCTAssertTrue(gate.ask(nowMs: 1_000), "the page opens: asked at once")
        XCTAssertFalse(gate.ask(nowMs: 20_000), "still waiting for the answer")
        gate.answered()
        XCTAssertFalse(gate.ask(nowMs: 10_999))
        XCTAssertTrue(gate.ask(nowMs: 11_000), "10 s after the last ask")
        gate.answered()
        gate.reset()
        XCTAssertTrue(gate.ask(nowMs: 11_001), "after a clear, at once")
        gate.answered()
        var link = HistoryRefreshGate(intervalMs: HistoryRefreshGate.linkMs)
        XCTAssertTrue(link.ask(nowMs: 0), "a clock at zero still counts as asked")
        link.answered()
        XCTAssertFalse(link.ask(nowMs: 59_999))
        XCTAssertTrue(link.ask(nowMs: 60_001))
    }
}
