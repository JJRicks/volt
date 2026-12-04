// Data's tabs' rules that live in Android's views (StatsCharts.Card, Ui.ChartView, StatsScreen), held to the Java read
// line by line: the live tail, the saved-plus-tail series in the window, ChartView.set's thinning with gaps kept, the
// axis numbers and tooltip, the Overview card, Diagnostics' events and Refresh wait, and Export's file.
import Foundation
import XCTest
@testable import VoltKit

final class DataTabsLogicTests: XCTestCase {
    private func reading(_ key: String, _ number: Double?, wall: Int64, live: Bool = true, value: String? = "x") -> HistoryReading {
        HistoryReading(key: key, label: key, group: "Battery", value: number == nil ? value : value ?? "x", unit: "", number: number,
                       capturedWallMs: wall, live: live)
    }

    // MARK: StatsCharts.Card.update's tail

    func testTheTailAddsNewerLiveReadingsWithGapsAndKeepsTwoMinutes() {
        var tail = StatsChartTail()
        tail.update(key: "speed_kmh", reading: reading("speed_kmh", 10, wall: 1_000), windowMs: 0, wallNow: 1_000)
        XCTAssertEqual(tail.points, [HistoryPoint(wallMs: 1_000, value: 10, gapBefore: true)], "first live point: a gap (wasn't live)")
        tail.update(key: "speed_kmh", reading: reading("speed_kmh", 11, wall: 1_000), windowMs: 0, wallNow: 1_500)
        XCTAssertEqual(tail.points.count, 1, "the same capture time isn't added twice")
        tail.update(key: "speed_kmh", reading: reading("speed_kmh", 12, wall: 2_000), windowMs: 0, wallNow: 2_000)
        XCTAssertFalse(tail.points[1].gapBefore)
        // More than the reading's freshness (15 s) after the last: a gap.
        tail.update(key: "speed_kmh", reading: reading("speed_kmh", 13, wall: 18_001), windowMs: 0, wallNow: 18_001)
        XCTAssertTrue(tail.points[2].gapBefore)
        // Not live: nothing added, and the next live one starts a gap.
        tail.update(key: "speed_kmh", reading: reading("speed_kmh", 14, wall: 19_000, live: false), windowMs: 0, wallNow: 19_000)
        tail.update(key: "speed_kmh", reading: reading("speed_kmh", 15, wall: 20_000), windowMs: 0, wallNow: 20_000)
        XCTAssertEqual(tail.points.map(\.value), [10, 12, 13, 15])
        XCTAssertTrue(tail.points[3].gapBefore)
        // Two minutes, or the window if shorter.
        tail.update(key: "speed_kmh", reading: nil, windowMs: 0, wallNow: 122_000)
        XCTAssertEqual(tail.points.map(\.wallMs), [2_000, 18_001, 20_000])
        tail.update(key: "speed_kmh", reading: nil, windowMs: 60_000, wallNow: 122_000)
        XCTAssertEqual(tail.points, [], "a one-minute window keeps nothing older than a minute")
        var many = StatsChartTail()
        for i in 0..<130 { many.update(key: "speed_kmh", reading: reading("speed_kmh", Double(i), wall: Int64(i) * 100 + 1), windowMs: 0, wallNow: Int64(i) * 100 + 1) }
        XCTAssertEqual(many.points.count, 120)
        XCTAssertEqual(many.points.first?.value, 10)
    }

    // MARK: StatsCharts.Card.draw and ChartView.set

    func testSavedThenTailAfterTheLastSavedInTheWindowInTheRidersUnits() {
        let saved = [HistoryPoint(wallMs: 100, value: 16.09344, gapBefore: true), HistoryPoint(wallMs: 200, value: 32.18688, gapBefore: false)]
        let tail = [HistoryPoint(wallMs: 150, value: 1, gapBefore: true), HistoryPoint(wallMs: 300, value: 48.28032, gapBefore: false)]
        let mi = StatsChartSeries.make(key: "speed_kmh", saved: saved, tail: tail, windowMs: 0, wallNow: 400, units: "mi", temperature: "c")
        XCTAssertEqual(mi.points.map(\.wallMs), [100, 200, 300], "a tail point before the last saved one is left out")
        XCTAssertEqual(mi.points.map(\.value), [16.09344 / 1.609344, 32.18688 / 1.609344, 48.28032 / 1.609344])
        XCTAssertEqual(mi.unit, "mph")
        let km = StatsChartSeries.make(key: "speed_kmh", saved: saved, tail: tail, windowMs: 150, wallNow: 400, units: "km", temperature: "c")
        XCTAssertEqual(km.points.map(\.wallMs), [300], "only the window's last 150 ms")
        XCTAssertEqual(km.unit, "km/h")
        let f = StatsChartSeries.make(key: "temperature_c", saved: [HistoryPoint(wallMs: 1, value: 20, gapBefore: false)], tail: [],
                                      windowMs: 0, wallNow: 2, units: "km", temperature: "f")
        XCTAssertEqual(f.points.first?.value, 68)
        XCTAssertEqual(f.unit, "°F")
        XCTAssertEqual(StatsChartSeries.make(key: "voltage_v", saved: [], tail: [], windowMs: 0, wallNow: 2, units: "mi", temperature: "c").unit, "V")
    }

    func testChartViewSetThinsTo1600KeepingGapsSortsAndDeduplicates() {
        var source: [StatsChartPoint] = []
        for i in 0..<4_000 { source.append(StatsChartPoint(wallMs: Int64(i) * 1000, value: Double(i), gapBefore: i == 1_001)) }
        let s = StatsChartSeries(source, unit: "W")
        XCTAssertEqual(s.points.count, 1600)
        XCTAssertEqual(s.points.first?.wallMs, 0)
        XCTAssertEqual(s.points.last?.wallMs, 3_999_000)
        // Index i*(n-1)/(count-1): 400 maps to 1000, 401 to 1002 (skipping 1001), so the gap at 1001 rides on 1002.
        XCTAssertEqual(s.points[400].wallMs, 1_000_000)
        XCTAssertEqual(s.points[401].wallMs, 1_002_000)
        XCTAssertTrue(s.points[401].gapBefore)
        XCTAssertEqual(s.points.filter(\.gapBefore).count, 1)
        // A non-finite value is dropped and marks a gap before the next; equal times keep the later; unsorted are sorted.
        let messy = StatsChartSeries([StatsChartPoint(wallMs: 5, value: 1, gapBefore: false), StatsChartPoint(wallMs: 3, value: .nan, gapBefore: false),
                                      StatsChartPoint(wallMs: 3, value: 2, gapBefore: false), StatsChartPoint(wallMs: 3, value: 4, gapBefore: false),
                                      StatsChartPoint(wallMs: 1, value: 3, gapBefore: false)], unit: "")
        XCTAssertEqual(messy.points.map(\.wallMs), [1, 3, 5])
        XCTAssertEqual(messy.points.map(\.value), [3, 4, 1])
        XCTAssertEqual(messy.points.map(\.gapBefore), [false, false, false], "the NaN's gap rides on the point after it, which a later equal time replaced")
        let one = StatsChartSeries([StatsChartPoint(wallMs: 7, value: 1, gapBefore: false)], unit: "")
        XCTAssertEqual(one.last - one.first, 1000, "a single point spans a second")
        let none = StatsChartSeries([], unit: "%")
        XCTAssertEqual(none.range, ChartScale.range(metric: "", unit: "%", absolute: false, low: 0, high: 1))
    }

    func testAxisNumbersAndTooltips() {
        let volts = StatsChartSeries([StatsChartPoint(wallMs: 1, value: 50.1, gapBefore: false), StatsChartPoint(wallMs: 2, value: 50.6, gapBefore: false)], unit: "V")
        // range 50.04..50.66 (half 0.25*1.24 = 0.31 around 50.35); step 0.62*(2/3) = 0.413 → ceil(-log10) = 1 decimal.
        XCTAssertEqual(volts.marks.count, 4)
        XCTAssertTrue(volts.marks.allSatisfy { $0.split(separator: ".").last?.count == 1 }, "\(volts.marks)")
        let power = StatsChartSeries([StatsChartPoint(wallMs: 1, value: -900, gapBefore: false), StatsChartPoint(wallMs: 2, value: 1500, gapBefore: false)], unit: "W")
        XCTAssertTrue(power.marks.allSatisfy { $0.hasSuffix("k") }, "\(power.marks)")
        XCTAssertEqual(power.axisNumber(0.0001), "0.0k")
        XCTAssertEqual(StatsChartSeries.number(12_345), "12k")
        XCTAssertEqual(StatsChartSeries.number(1_250), "1.3k")
        XCTAssertEqual(StatsChartSeries.number(-150.4), "-150")
        XCTAssertEqual(StatsChartSeries.number(3.25), "3.3")
        XCTAssertEqual(StatsChartSeries.number(-0.0), "0.0")
        XCTAssertEqual(volts.tooltip(StatsChartPoint(wallMs: 1, value: 50.1, gapBefore: false), time: "Dec 3, 2026 3:41:00 PM"), "50.1 V  ·  Dec 3, 2026 3:41:00 PM")
        let bare = StatsChartSeries([StatsChartPoint(wallMs: 1, value: 2, gapBefore: false)], unit: "")
        XCTAssertEqual(bare.tooltip(bare.points[0], time: "t"), "2.0  ·  t")
        XCTAssertEqual(volts.nearest(0), 0)
        XCTAssertEqual(volts.nearest(5), 1)
        XCTAssertEqual(StatsChartSeries([StatsChartPoint(wallMs: 0, value: 1, gapBefore: false), StatsChartPoint(wallMs: 10, value: 1, gapBefore: false)], unit: "").nearest(5), 0,
                       "equally near: the earlier")
    }

    func testTimeLabelStylesAndFits() {
        func span(_ ms: Int64) -> StatsChartSeries {
            StatsChartSeries([StatsChartPoint(wallMs: 0, value: 1, gapBefore: false), StatsChartPoint(wallMs: ms, value: 1, gapBefore: false)], unit: "")
        }
        XCTAssertEqual(span(119_999).timeStyle(labels: 6), .seconds)
        XCTAssertEqual(span(120_000).timeStyle(labels: 6), .clock)
        XCTAssertEqual(span(86_400_000).timeStyle(labels: 6), .dateClock)
        XCTAssertEqual(span(5 * 86_400_000).timeStyle(labels: 6), .date)
        XCTAssertEqual(span(5 * 86_400_000).timeStyle(labels: 7), .dateClock)
        XCTAssertEqual(span(600).labelTimes(3), [0, 300, 600])
        XCTAssertEqual(StatsChartSeries.labelStarts(width: 100, widths: [20, 20, 20], gap: 12), [0, 40, 80])
        XCTAssertNil(StatsChartSeries.labelStarts(width: 100, widths: [40, 40, 40], gap: 12))
        XCTAssertNil(StatsChartSeries.labelStarts(width: 100, widths: [20], gap: 12))
    }

    func testSimulationHistoryNeedsABase() {
        XCTAssertTrue(StatsChartRules.simulationHistory("voltage_v", base: nil, from: 0, to: 10).isEmpty)
        XCTAssertTrue(StatsChartRules.simulationHistory("voltage_v", base: .nan, from: 0, to: 10).isEmpty)
        XCTAssertTrue(StatsChartRules.simulationHistory("voltage_v", base: 50, from: 10, to: 10).isEmpty)
        XCTAssertEqual(StatsChartRules.simulationHistory("voltage_v", base: 50, from: 0, to: 119).count, 120)
    }

    func testLatestLineAndValueWords() {
        XCTAssertEqual(StatsChartRules.value("speed_kmh", 16.09344, units: "mi", temperature: "c"), "10.0 mph")
        XCTAssertEqual(StatsChartRules.value("power_w", 1234.4, units: "mi", temperature: "c"), "1234 W")
        XCTAssertEqual(StatsChartRules.value("charge_cycles", 12, units: "mi", temperature: "c"), "12.0")
        XCTAssertEqual(StatsChartRules.latest("power_w", number: nil, live: true, simulating: false, when: "", units: "mi", temperature: "c"), "Not reported")
        XCTAssertEqual(StatsChartRules.latest("power_w", number: 5, live: true, simulating: true, when: "", units: "mi", temperature: "c"), "5.0 W · Sample")
        XCTAssertEqual(StatsChartRules.latest("power_w", number: 5, live: true, simulating: false, when: "", units: "mi", temperature: "c"), "5.0 W")
        XCTAssertEqual(StatsChartRules.latest("power_w", number: 5, live: false, simulating: false, when: "14:02", units: "mi", temperature: "c"),
                       "5.0 W · Last seen 14:02")
        XCTAssertEqual(StatsChartRules.windowIndex(-3), 0)
        XCTAssertEqual(StatsChartRules.windowIndex(99), 7)
        XCTAssertEqual(StatsKeys.validSection("Charts"), "Charts")
        XCTAssertEqual(StatsKeys.validSection("Hub"), "Overview")
        XCTAssertEqual(StatsKeys.validSection(nil), "Overview")
    }

    // MARK: StatsScreen.refreshOverview

    func testOverviewCardLive() {
        var map: [String: HistoryReading] = [:]
        for (k, n, v) in [("battery_percent", 78.0, "78 %"), ("voltage_v", 50.43, "50.43 V"), ("current_a", 0.32, "0.32 A"), ("power_w", 15.9, "15.9 W"),
                          ("temperature_c", 23.0, "23 °C"), ("battery_health_percent", 97.0, "97 %")] {
            map[k] = HistoryReading(key: k, label: k, group: "Battery", value: v, unit: "", number: n, capturedWallMs: 5, live: true)
        }
        let range = HistoryReading(key: "remaining_range_km", label: "r", group: "Ride", value: "38.62 km", unit: "km", number: 38.62, capturedWallMs: 5, live: true)
        let o = StatsOverview(readings: map, range: range, units: "mi", display: { StatsOverview.display($0, units: "mi", temperature: "c") },
                              savedTime: { _ in "never" })
        XCTAssertEqual(o.ringPercent, 78)
        XCTAssertEqual(o.ringCaption, "")
        XCTAssertTrue(o.ringLive)
        XCTAssertEqual(o.headline, "≈ 24 mi left")
        XCTAssertTrue(o.headlineLive)
        XCTAssertEqual(o.lines, [.init("50.43 V · 0.32 A · 15.9 W"), .init("Pack 23 °C · Health 97 %\u{00A0}", chip: true)])
        XCTAssertEqual(o.spokenDetails, "50.43 V · 0.32 A · 15.9 W\nPack 23 °C · Health 97 % estimated")
    }

    func testOverviewCardLastSeenAndMissing() {
        let soc = HistoryReading(key: "battery_percent", label: "b", group: "Battery", value: "64 %", unit: "%", number: 64, capturedWallMs: 99, live: false)
        let health = HistoryReading(key: "battery_health_percent", label: "h", group: "Battery", value: "97 %", unit: "%", number: 97, capturedWallMs: 99, live: false)
        let o = StatsOverview(readings: ["battery_percent": soc, "battery_health_percent": health], range: nil, units: "km",
                              display: { StatsOverview.display($0, units: "km", temperature: "c") }, savedTime: { "Last seen at \($0)" })
        XCTAssertEqual(o.ringCaption, "Last seen")
        XCTAssertFalse(o.ringLive)
        XCTAssertEqual(o.headline, "Range not reported")
        XCTAssertFalse(o.headlineLive)
        XCTAssertEqual(o.lines, [.init("Health 97 %\u{00A0}", chip: true), .init("Last seen at 99")])
        let empty = StatsOverview(readings: [:], range: nil, units: "mi", display: { _ in "" }, savedTime: { _ in "" })
        XCTAssertNil(empty.ringPercent)
        XCTAssertEqual(empty.ringCaption, "No reading")
        XCTAssertEqual(empty.lines, [])
    }

    func testDisplayReadingsFromTheConnection() {
        let t = Telemetry()
        let metrics = t.metrics
        let map = StatsDisplayReadings.make(metrics: metrics, liveKeys: [], sessionNowMs: 10, wallNow: 1_000, lastSeenWallMs: 500)
        XCTAssertEqual(map.keys, metrics.map(\.key))
        XCTAssertFalse(map.values.contains { $0.live }, "nothing supplied: nothing live")
        XCTAssertTrue(map.values.allSatisfy { $0.capturedWallMs == 500 })
    }

    // MARK: Diagnostics

    func testEventsAreKeptShownNewestFirstAndNeverNameAPin() {
        var log = DiagnosticsEventLog()
        let utc = TimeZone(identifier: "UTC")!
        for i in 0..<200 { log.add("event \(i)", wallMs: Int64(i) * 1000, zone: utc) }
        XCTAssertEqual(log.lines.count, 180)
        XCTAssertEqual(log.lines.first, "00:00:20  event 20")
        log.add("Change finished: confirmed(feature: \"pin\", value: 1234)", wallMs: 0, zone: utc)
        log.add("Change pin queued", wallMs: 0, zone: utc)
        XCTAssertFalse(log.lines.contains { $0.contains("1234") || $0.lowercased().contains("pin") })
        // #743 review: the owner-key check is an ordinary event (its words carry no key).
        log.add("Checking the owner key", wallMs: 0, zone: utc)
        XCTAssertEqual(log.lines.last, "00:00:00  Checking the owner key")
        let shown = StatsDiagnostics.shown(log.lines)
        XCTAssertEqual(shown.count, 12)
        XCTAssertEqual(shown.first?.time, "00:00:00")
        XCTAssertEqual(shown.first?.text, "Checking the owner key")
        XCTAssertEqual(shown[1].text, "event 199")
        XCTAssertEqual(StatsDiagnostics.shown(["no time"]).first?.time, "")
    }

    func testRefreshWaitsForEveryDiagnosticReadOrEightSeconds() {
        var answers: [String: Int64] = [:]
        XCTAssertFalse(StatsDiagnostics.refreshing(requestedMs: nil, nowMs: 10, answeredMs: answers))
        XCTAssertTrue(StatsDiagnostics.refreshing(requestedMs: 100, nowMs: 200, answeredMs: answers))
        for cmd in ScooterCommands.diagnosticReads() { answers["response_" + String(format: "%02x", cmd)] = 150 }
        XCTAssertFalse(StatsDiagnostics.refreshing(requestedMs: 100, nowMs: 200, answeredMs: answers))
        answers["response_70"] = 99
        XCTAssertTrue(StatsDiagnostics.refreshing(requestedMs: 100, nowMs: 8_100, answeredMs: answers))
        XCTAssertFalse(StatsDiagnostics.refreshing(requestedMs: 100, nowMs: 8_101, answeredMs: answers), "8 s at most")
    }

    func testTelemetryFramesNeverHoldACredentialAndExportHidesSensitiveFrames() throws {
        let t = Telemetry()
        t.accept(cmd: 0x70, dataWithStatus: [0, 1, 2, 3], elapsedMs: 5)
        t.accept(cmd: 0x7a, dataWithStatus: [0, 9, 9, 9, 9], elapsedMs: 5)
        t.accept(cmd: 0x30, dataWithStatus: [0, 8, 6, 0, 0], elapsedMs: 5)
        XCTAssertEqual(t.diagnosticFrames.map(\.cmd), [0x70], "Telemetry keeps read commands only")
        let frames = t.diagnosticFrames + [StatsDiagnostics.Frame(cmd: 0x7a, status: 0, bytes: [0, 9, 9, 9, 9])]
        let export = StatsDiagnosticsExport(appVersion: "0.1.0", capturedAtMs: 7, simulated: false, connected: true, connection: "READY",
                                            fields: StatsDiagnosticsExport.fields(t.metrics, nowMs: 10), frames: frames)
        let text = export.json()
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(parsed["format"] as? String, "navee-offline-diagnostics-v1")
        XCTAssertEqual(parsed["raw_diagnostic_payloads"] as? [String: String], ["0x70": "00010203"])
        XCTAssertFalse(text.contains("09090909"))
        let fields = try XCTUnwrap(parsed["fields"] as? [[String: Any]])
        XCTAssertEqual(fields.count, t.metrics.count)
        let status = try XCTUnwrap(fields.first { $0["key"] as? String == "response_70" })
        XCTAssertEqual(status["source"] as? String, "0x70")
        XCTAssertEqual(status["age_ms"] as? Int, 5)
        XCTAssertFalse(fields.contains { ($0["key"] as? String)?.contains("owner") == true || ($0["key"] as? String) == "pin" })
    }
}
