// HistoryObserver against ScooterService.observeTelemetry and persistHistory: a session per connection, a record at
// most every five seconds and at once when the link ends, a new session when the wall and session clocks jump apart,
// readings observed only while fresh, the switch passed through, and nothing reported before a clear written again.
import XCTest
@testable import VoltKit

final class HistoryObserverTests: XCTestCase {
    struct Call { let profile: String; let snapshot: HistorySnapshot; let session: Int64; let enabled: Bool }

    var calls: [Call] = []
    var enabled = true
    lazy var observer = HistoryObserver(enabled: { self.enabled }, firstCounter: 0) { self.calls.append(Call(profile: $0, snapshot: $1, session: $2, enabled: $3)) }

    func metric(_ key: String, _ number: Double, at mono: Int64, group: String = Telemetry.groupBattery) -> Metric {
        Metric(group: group, key: key, label: key, value: "\(number)", numericValue: number, sourceCmd: 0x70, updatedMs: mono)
    }

    /// #738 r1 F08: the counter starts at a random non-negative number with each launch (ScooterService's
    /// new Random().nextLong() & Long.MAX_VALUE), so a relaunch's first session isn't the last launch's; ++ wraps as Java's.
    func testTheSessionCounterStartsAtRandomAndWraps() {
        var firsts = Set<Int64>()
        for _ in 0..<4 {
            var seen: Int64 = -1
            let o = HistoryObserver(enabled: { true }) { _, _, session, _ in seen = session }
            o.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 80, at: 1000)], monoNow: 1000, wallNow: 1_800_000_000_000)
            firsts.insert(seen)
        }
        XCTAssertGreaterThan(firsts.count, 1, "four launches, not all the same first session")
        var seen: Int64 = 0
        let o = HistoryObserver(enabled: { true }, firstCounter: Int64.max) { _, _, session, _ in seen = session }
        o.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 80, at: 1000)], monoNow: 1000, wallNow: 1_800_000_000_000)
        XCTAssertEqual(seen, Int64.min, "Long.MAX_VALUE + 1, as Java's ++")
    }

    func testSessionsThrottleAndTheLinkEnding() {
        let wall: Int64 = 1_800_000_000_000
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 80, at: 1000)], monoNow: 1000, wallNow: wall)
        XCTAssertEqual(calls.count, 1, "the first reading goes at once")
        XCTAssertEqual(calls[0].session, 1)
        XCTAssertEqual(calls[0].snapshot.readings["battery_percent"]?.capturedWallMs, wall)
        XCTAssertEqual(calls[0].snapshot.readings["battery_percent"]?.live, true)
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 79, at: 3000)], monoNow: 3000, wallNow: wall + 2000)
        XCTAssertEqual(calls.count, 1, "within five seconds: held")
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 79, at: 3000)], monoNow: 6000, wallNow: wall + 5000)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[1].snapshot.readings["battery_percent"]?.number, 79)
        XCTAssertEqual(calls[1].snapshot.readings["battery_percent"]?.capturedWallMs, wall + 2000, "the wall time of its report")
        // The same report again changes nothing; a new one waits for the interval, then the link ends: written at once.
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 78, at: 7000)], monoNow: 7000, wallNow: wall + 6000)
        XCTAssertEqual(calls.count, 2)
        observer.observe(profile: "A", linkUp: false, metrics: [], monoNow: 8000, wallNow: wall + 7000)
        XCTAssertEqual(calls.count, 3)
        XCTAssertEqual(calls[2].snapshot.readings["battery_percent"]?.number, 78)
        // The next connection is the next session.
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 77, at: 9000)], monoNow: 9000, wallNow: wall + 8000)
        XCTAssertEqual(calls.last?.session, 2)
    }

    func testAClockJumpStartsANewSessionAndStaleReadingsArentObserved() {
        let wall: Int64 = 1_800_000_000_000
        observer.observe(profile: "A", linkUp: true, metrics: [metric("voltage_v", 40, at: 1000)], monoNow: 1000, wallNow: wall)
        // The wall clock moved ten seconds more than the session clock: a new session (anything pending written first).
        observer.observe(profile: "A", linkUp: true, metrics: [metric("voltage_v", 41, at: 2000), metric("speed_kmh", 12, at: 2000, group: Telemetry.groupRide)],
                         monoNow: 2000, wallNow: wall + 11_000)
        XCTAssertEqual(observer.currentSession, 2)
        // Twenty seconds on, the voltage (15 s fresh) is no longer observed; a new speed report is.
        observer.observe(profile: "A", linkUp: true, metrics: [metric("voltage_v", 41, at: 2000), metric("speed_kmh", 14, at: 22_000, group: Telemetry.groupRide)],
                         monoNow: 22_000, wallNow: wall + 31_000)
        XCTAssertEqual(calls.map(\.session), [1, 2])
        let last = calls.last!.snapshot
        XCTAssertEqual(last.readings["voltage_v"]?.live, false)
        XCTAssertEqual(last.readings["speed_kmh"]?.live, true)
    }

    func testTheSwitchAndAClear() {
        enabled = false
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 80, at: 1000)], monoNow: 1000, wallNow: 1_800_000_000_000)
        XCTAssertEqual(calls.last?.enabled, false, "the latest snapshot is still kept; the timelines aren't")
        observer.cleared("A", monoNow: 2000)
        enabled = true
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 80, at: 1000)], monoNow: 7000, wallNow: 1_800_000_006_000)
        XCTAssertEqual(calls.count, 1, "a reading reported before the clear isn't written again")
        observer.observe(profile: "A", linkUp: true, metrics: [metric("battery_percent", 79, at: 7500)], monoNow: 7500, wallNow: 1_800_000_006_500)
        XCTAssertEqual(calls.count, 2)
        XCTAssertNil(calls.last?.snapshot.readings["temperature_c"])
    }

    func testNoProfileOrNoLinkRecordsNothing() {
        observer.observe(profile: nil, linkUp: true, metrics: [metric("battery_percent", 80, at: 1000)], monoNow: 1000, wallNow: 1_800_000_000_000)
        observer.observe(profile: "A", linkUp: false, metrics: [metric("battery_percent", 80, at: 1000)], monoNow: 1000, wallNow: 1_800_000_000_000)
        XCTAssertTrue(calls.isEmpty)
    }
}
