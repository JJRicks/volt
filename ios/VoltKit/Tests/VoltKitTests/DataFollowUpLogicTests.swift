// #743 round 2's follow-ups, held to the Java: Readings' second search (StatsLabels.matchesShown, NaveeModels.displayFold),
// Live Stats' return to Overview (MainActivity.expireStatsSection), each reading's own last-seen time (the saved
// reading's capturedWallMs) and Export's ages for kept readings (ScooterService.snapshot: the session's telemetry only).
import Foundation
import XCTest
@testable import VoltKit

final class DataFollowUpLogicTests: XCTestCase {
    private func metric(_ key: String, _ value: String?, updatedMs: Int64) -> Metric {
        Metric(group: "Battery", key: key, label: key, value: value, numericValue: value.flatMap(Double.init), sourceCmd: 0x70,
               updatedMs: updatedMs)
    }

    // MARK: NaveeModels.displayFold and StatsLabels.matchesShown

    func testDisplayFoldStripsOnlyAccents() {
        XCTAssertEqual(StatsSearch.displayFold("Niños", language: "es"), "ninos")
        XCTAssertEqual(StatsSearch.displayFold("Température de la batterie", language: "fr"), "temperaturedelabatterie")
        XCTAssertEqual(StatsSearch.displayFold("Ελληνικά", language: "el"), "ελληνικα", "a Greek accent goes")
        XCTAssertEqual(StatsSearch.displayFold("Ёлка", language: "ru"), "елка", "a Cyrillic diaeresis goes")
        XCTAssertEqual(StatsSearch.displayFold("İzmir", language: "tr"), "izmir", "Turkish İ lowers to i by the shown language")
        // A Devanagari vowel sign is a letter of its word, never an accent: it stays.
        XCTAssertEqual(StatsSearch.displayFold("बैटरी", language: "hi"), "बैटरी")
        XCTAssertEqual(StatsSearch.displayFold("Charge (raw) - A_B", language: "en"), "chargerawab", "fold's spaces, hyphens, brackets")
    }

    func testTheShownLanguageSearchAddsNothingInEnglish() {
        XCTAssertFalse(StatsSearch.matchesShown("batt", ["Battery"], language: "en"), "English already searched")
        XCTAssertTrue(StatsSearch.matchesShown("temperatura", ["Temperatúra"], language: "es"))
        XCTAssertTrue(StatsSearch.matchesShown("  bateria ", ["Bateria", "Batería"], language: "pt-BR"))
        XCTAssertFalse(StatsSearch.matchesShown("   ", ["Batería"], language: "es"), "an empty query matches nothing")
        XCTAssertFalse(StatsSearch.matchesShown("motor", ["Batería"], language: "es"))
    }

    // MARK: MainActivity.expireStatsSection

    func testDataReturnsToOverviewAfterTenSecondsAwayOrAnotherBoot() {
        // No away clock: only a fresh start expires.
        XCTAssertTrue(StatsSectionReturn.expired(awayAtMs: -1, awayBoot: -1, nowMs: 5_000, boot: 7, retainActive: false))
        XCTAssertFalse(StatsSectionReturn.expired(awayAtMs: -1, awayBoot: -1, nowMs: 5_000, boot: 7, retainActive: true))
        // Away: kept under ten seconds, Overview from ten.
        XCTAssertFalse(StatsSectionReturn.expired(awayAtMs: 1_000, awayBoot: 7, nowMs: 10_999, boot: 7, retainActive: true))
        XCTAssertTrue(StatsSectionReturn.expired(awayAtMs: 1_000, awayBoot: 7, nowMs: 11_000, boot: 7, retainActive: true))
        XCTAssertFalse(StatsSectionReturn.expired(awayAtMs: 1_000, awayBoot: 7, nowMs: 3_000, boot: 7, retainActive: false),
                       "a fresh start within ten seconds keeps it too")
        XCTAssertTrue(StatsSectionReturn.expired(awayAtMs: 1_000, awayBoot: 6, nowMs: 2_000, boot: 7, retainActive: true), "another boot")
        XCTAssertTrue(StatsSectionReturn.expired(awayAtMs: 9_000, awayBoot: 7, nowMs: 2_000, boot: 7, retainActive: true), "a clock gone back")
    }

    // MARK: each reading's own time

    func testEachReadingIsDatedByItsOwnArrival() {
        // The last report: wall 100_000 at session time 50_000.
        func wall(_ m: Metric, kept: Int64? = 70_000) -> Int64 {
            StatsDisplayReadings.wallMs(m, sessionNowMs: 50_000, wallNow: 100_000, keptWallMs: kept, lastSeenWallMs: 100_000)
        }
        XCTAssertEqual(wall(metric("battery_percent", "80", updatedMs: 50_000)), 100_000, "reported with the last report")
        XCTAssertEqual(wall(metric("cycle_count", "12", updatedMs: 20_000)), 70_000, "a rare reading: when it last came, 30 s before")
        XCTAssertEqual(wall(metric("cycle_count", "12", updatedMs: 0)), 70_000, "a kept one: when it was kept")
        XCTAssertEqual(wall(metric("cycle_count", "12", updatedMs: 0), kept: nil), 100_000, "no kept time: the last-seen time")
        XCTAssertEqual(wall(metric("cycle_count", nil, updatedMs: -1)), 100_000, "never read: the last-seen time")
        let map = StatsDisplayReadings.make(metrics: [metric("battery_percent", "80", updatedMs: 50_000), metric("cycle_count", "12", updatedMs: 20_000)],
                                            liveKeys: ["battery_percent"], sessionNowMs: 50_000, wallNow: 100_000, lastSeenWallMs: 100_000)
        XCTAssertEqual(map["cycle_count"]?.capturedWallMs, 70_000)
        XCTAssertEqual(map["cycle_count"]?.live, false)
        XCTAssertEqual(map["battery_percent"]?.capturedWallMs, 100_000)
    }

    // MARK: Export

    func testExportGivesKeptReadingsNoAge() {
        let metrics = [metric("battery_percent", "80", updatedMs: 0), metric("cycle_count", nil, updatedMs: -1)]
        XCTAssertEqual(StatsDiagnosticsExport.fields(metrics, nowMs: 9_000_000, restored: true).map(\.ageMs), [nil, nil],
                       "kept from an earlier session: no age (never a time since the phone started)")
        XCTAssertEqual(StatsDiagnosticsExport.fields([metric("battery_percent", "80", updatedMs: 4_000)], nowMs: 9_000).map(\.ageMs), [5_000])
    }

    // MARK: #779 r1 F04/F11: each kept reading's own time

    func testKeptReadingsKeepTheirOwnTimes() throws {
        let t = Telemetry()
        t.accept(cmd: 0x70, dataWithStatus: [0, 1, 2, 3], elapsedMs: 5)
        let kept = LastKnownReadings(telemetry: t, capturedWallMs: 1_800_000_000_000,
                                     wallOf: { $0.key == "response_70" ? 1_799_999_990_000 : 0 })
        let response = try XCTUnwrap(kept.entries.first { $0.key == "response_70" })
        XCTAssertEqual(response.capturedWallMs, 1_799_999_990_000)
        XCTAssertEqual(kept.times["response_70"], 1_799_999_990_000)
        XCTAssertTrue(kept.entries.filter { $0.key != "response_70" }.allSatisfy { $0.capturedWallMs == nil }, "no shown time: none kept")
        // Written before the field existed: decoded with no times (the snapshot's then); written now: round-trips.
        let old = #"{"capturedWallMs":1800000000000,"entries":[{"key":"battery_percent","value":"41 %","number":41,"sourceCmd":114}]}"#
        let decoded = try JSONDecoder().decode(LastKnownReadings.self, from: Data(old.utf8))
        XCTAssertNil(decoded.entries[0].capturedWallMs)
        XCTAssertEqual(decoded.times, [:])
        XCTAssertEqual(try JSONDecoder().decode(LastKnownReadings.self, from: JSONEncoder().encode(kept)), kept)
        // merged keeps each entry's own time.
        let older = LastKnownReadings(capturedWallMs: 1_700_000_000_000, entries: [
            .init(key: "battery_percent", value: "41 %", number: 41, sourceCmd: 0x72, capturedWallMs: 1_699_999_000_000)])
        XCTAssertEqual(kept.merged(over: older).times["battery_percent"], 1_699_999_000_000)
        // The history's latest snapshot: each reading by its own capture time.
        var readings = OrderedMap<HistoryReading>()
        readings.put("battery_percent", HistoryReading(key: "battery_percent", label: "Battery", group: "Battery", value: "58 %", unit: "%",
                                                       number: 58, capturedWallMs: 1_764_699_000_000, live: true))
        readings.put("voltage_v", HistoryReading(key: "voltage_v", label: "Voltage", group: "Battery", value: "50 V", unit: "V",
                                                 number: 50, capturedWallMs: 0, live: true))
        let seeded = try XCTUnwrap(LastKnownReadings(history: HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: 1_764_700_000_000)))
        XCTAssertEqual(seeded.times, ["battery_percent": 1_764_699_000_000], "a reading with no time of its own: the snapshot's")
        XCTAssertEqual(StatsDisplayReadings.make(metrics: seeded.telemetry().metrics.filter { $0.value != nil }, liveKeys: [], sessionNowMs: 0,
                                                 wallNow: 1_764_700_000_000, lastSeenWallMs: 1_764_700_000_000, keptWallMs: 1_764_700_000_000,
                                                 keptWallByKey: seeded.times).values.map(\.capturedWallMs).sorted(),
                       [1_764_699_000_000, 1_764_700_000_000])
    }
}
