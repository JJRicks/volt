// Android #987's RideReadingsTest cases (thinnedAwayMissingReadingStillBreaksTheLiveLine, fewTemperaturesSurviveThinning,
// temperatureFromTheSavedIndex's chip), ported for the iPhone (#990 review P3s F03, F04, F05): past 600 points the
// preview thins itself, and what it drops is kept (RideStore.keepThinned): a missing reading still breaks the live line,
// and a few temperatures still reach the Battery temperature line. Plus #990 F02: the temperature trend's three steps
// (its replay off the library's queue) give what trendWithTemperatures gives.
import Foundation
import XCTest
@testable import VoltKit

final class RideThinningTests: XCTestCase {
    private static let WALL: Int64 = 1_780_000_000_000
    private var directories: [URL] = []

    override func tearDown() {
        for dir in directories { try? FileManager.default.removeItem(at: dir) }
        directories = []
        super.tearDown()
    }

    private func temp() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("volt-thinning-\(UUID().uuidString)", isDirectory: true)
        directories.append(dir)
        return dir
    }

    private func reading(_ number: Double, _ ms: Int64, unit: String? = nil, cmd: Int = -1) -> RideJournal.Reading {
        RideJournal.Reading(number: number, text: "", unit: unit, sourceCmd: cmd, updatedMonoMs: ms)
    }

    /// RideReadingsTest.row: power as voltage and current (both left out with no watts), speed and battery always.
    private func row(_ mono: Int64, _ watts: Double?, _ temperature: (Double, Int64)? = nil) -> [(key: String, reading: RideJournal.Reading?)] {
        var values: [(key: String, reading: RideJournal.Reading?)] = []
        if let watts {
            values.append(("voltage_v", reading(50, mono, unit: "V", cmd: 0x72)))
            values.append(("current_a", reading(watts / 50, mono, unit: "A", cmd: 0x72)))
        }
        values.append(("speed_kmh", reading(20, mono)))
        values.append(("battery_percent", reading(80, mono)))
        if let temperature { values.append(("temperature_c", reading(temperature.0, temperature.1))) }
        return values
    }

    private func runs(_ line: [RideChartData.Value]) -> Int {
        var runs = line.isEmpty ? 0 : 1
        for i in 1..<max(1, line.count) where line[i].segment != line[i - 1].segment { runs += 1 }
        return runs
    }

    /// #969 round 3 (#990 F04): a missing reading on a point the preview drops (the stride, the halving, or the latest
    /// sample's stretch) still breaks the live line, at the kept points either side of it; speed stays one line.
    func testAThinnedAwayMissingReadingStillBreaksTheLiveLine() throws {
        let WALL = Self.WALL, seconds = 40 * 60
        for missing in [300, 1001, 1499, 2001, 2398] {
            let library = try RideLibrary(directory: temp(), heldDirectory: temp(), nowWallMs: WALL)
            let id = try library.start(scooterId: "UT5", label: "Long", wallMs: WALL, monoMs: 0)
            for i in 0..<seconds {
                let ms = Int64(i) * 1000
                try library.sample(wallMs: WALL + ms, monoMs: ms, readings: row(ms, i == missing ? nil : 200.0 + Double(i % 50)))
            }
            let preview = try library.trend(id)
            XCTAssertLessThanOrEqual(preview.count, RideStore.maxTrendPoints, "\(missing): the preview keeps its cap")
            let at = WALL + Int64(missing) * 1000
            XCTAssertFalse(preview.contains { $0.wallMs == at }, "\(missing): the sample without power is one the preview thinned away")
            for key in ["power_w", "voltage_v"] {
                let line = RideChartData.live(preview, key: key, imperial: false)
                XCTAssertEqual(line.count, preview.count, "\(missing) \(key): every kept point is still drawn")
                XCTAssertEqual(runs(line), 2, "\(missing) \(key): one break")
                var split = 1
                while split < line.count && line[split].segment == line[split - 1].segment { split += 1 }
                XCTAssertTrue(split < line.count && line[split - 1].time < at && line[split].time > at,
                              "\(missing) \(key): the break is where the reading went missing")
            }
            XCTAssertEqual(runs(RideChartData.live(preview, key: "speed_kmh", imperial: false)), 1, "\(missing): speed never went missing")
            let chart = RideLiveChart.points(preview, key: "power_w", units: "km")
            XCTAssertEqual(chart.filter(\.gapBefore).count, 1, "\(missing): the live card's chart breaks once")
            _ = try library.stop(wallMs: WALL + Int64(seconds) * 1000, monoMs: Int64(seconds) * 1000)
            XCTAssertEqual(runs(RideChartData.live(try library.trend(id), key: "power_w", imperial: false)), 2,
                           "\(missing): the finished ride's preview keeps the break")
        }
    }

    /// #969 rounds 2 and 3 (#990 F05): a long ride whose scooter sent only a few temperatures, each fresh on its own
    /// sample only and all on points the preview drops: every one reaches the preview, near its own time and never
    /// across a recorded gap, and the line has data. No other reading moves.
    func testFewTemperaturesSurviveThinning() throws {
        let WALL = Self.WALL, seconds = 40 * 60
        let at = [301, 1001, 1499, 1802, 2001]
        let celsius: [Double] = [31, 32, 33, 34, 35]
        let library = try RideLibrary(directory: temp(), heldDirectory: temp(), nowWallMs: WALL)
        let id = try library.start(scooterId: "UT5", label: "Sparse", wallMs: WALL, monoMs: 0)
        for i in 0..<seconds {
            let ms = Int64(i) * 1000
            if i == 1803 { try library.markGap(wallMs: WALL + ms - 500, monoMs: ms - 500, reason: "Bluetooth disconnected") }
            let r = at.firstIndex(of: i)
            try library.sample(wallMs: WALL + ms, monoMs: ms, readings: row(ms, 200, r.map { (celsius[$0], ms - RideStore.maxSensorAgeMs) }))
        }
        _ = try library.stop(wallMs: WALL + Int64(seconds) * 1000, monoMs: Int64(seconds) * 1000)
        let full = try XCTUnwrap(library.points(id))
        XCTAssertEqual(full.filter { $0.temperatureC != nil }.count, at.count, "each reading is fresh on its own sample only")
        let preview = try library.trendWithTemperatures(id)
        XCTAssertLessThanOrEqual(preview.count, RideStore.maxTrendPoints)
        for (r, c) in celsius.enumerated() {
            let carrier = try XCTUnwrap(preview.last { $0.temperatureC == c }, "\(c) °C reaches the preview")
            let own = try XCTUnwrap(full.first { $0.wallMs == WALL + Int64(at[r]) * 1000 })
            XCTAssertLessThanOrEqual(abs(carrier.elapsedMs - own.elapsedMs), 16_000, "\(c) °C shows near its own time")
            XCTAssertEqual(carrier.segment, own.segment, "\(c) °C stays on its side of the recorded gap")
        }
        let summary = try XCTUnwrap(library.get(id))
        let line = try XCTUnwrap(RideChartData.withTemperature(RideChartData.forRide(preview, phone: nil, miles: false, ride: summary), preview,
                                                               temperatureUnit: "c").first { $0.key == RideChartData.temperatureKey })
        XCTAssertTrue(line.available, "Battery temperature has data, not no data")
        XCTAssertTrue(preview.allSatisfy { $0.powerW == 200 }, "power is untouched")
    }

    /// #990 F03 (Android #987, the owner's Pixel): before the line is chosen, a ride that recorded temperatures offers
    /// Battery temperature with data; once read, the line's own values decide; other lines go by their own values.
    func testTheTemperatureChipOffersDataBeforeItIsRead() throws {
        let p = { (c: Double?) in
            RideStore.Point(wallMs: 0, monotonicMs: 0, elapsedMs: 0, segment: 0, speedCoverageMs: 0, voltageV: 50, powerW: 200, speedKmh: 20,
                            batteryPercent: 80, odometerKm: 1, chargingState: 0, temperatureC: c)
        }
        let none = RideChartData.withTemperature([], [p(nil), p(nil)], temperatureUnit: "c").first { $0.key == RideChartData.temperatureKey }!
        XCTAssertFalse(none.available, "fixture: the index's preview alone has no temperature values")
        XCTAssertTrue(RideChartData.offersData(none, recordedMaximumC: 35, temperaturesRead: false), "unread: offered with data")
        XCTAssertFalse(RideChartData.offersData(none, recordedMaximumC: 35, temperaturesRead: true), "a read that found none: no data")
        XCTAssertFalse(RideChartData.offersData(none, recordedMaximumC: nil, temperaturesRead: false), "a ride that recorded none: no data")
        let read = RideChartData.withTemperature([], [p(31), p(32)], temperatureUnit: "c").first { $0.key == RideChartData.temperatureKey }!
        XCTAssertTrue(RideChartData.offersData(read, recordedMaximumC: 35, temperaturesRead: true), "read: its own temperatures")
        let power = RideChartData.forRide([p(nil), p(nil)], phone: nil, miles: false).first { $0.key == "power_w" }!
        XCTAssertTrue(RideChartData.offersData(power, recordedMaximumC: nil, temperaturesRead: true), "other lines go by their own values")
    }

    /// #990 F02: the temperature trend in three steps (source on the library's queue, the replay anywhere, kept back on
    /// the library's queue) gives trendWithTemperatures' answer, replays only a ride that needs it, and keeps it.
    func testTheTemperatureTrendInThreeSteps() throws {
        let WALL = Self.WALL
        let rides = temp(), index = temp()
        let library = try RideLibrary(directory: rides, heldDirectory: temp(), summaryDirectory: index, nowWallMs: WALL)
        let id = try library.start(scooterId: "UT5", label: "Warm", wallMs: WALL, monoMs: 0)
        for i in 0..<120 {
            let ms = Int64(i) * 1000
            try library.sample(wallMs: WALL + ms, monoMs: ms, readings: row(ms, 200, (30 + Double(i % 3), ms)))
        }
        guard case .ready(let live) = try library.temperatureTrendSource(id) else { return XCTFail("the recording answers at once") }
        XCTAssertTrue(RideChartData.anyTemperature(live), "the recording's own preview has its temperatures")
        _ = try library.stop(wallMs: WALL + 120_000, monoMs: 120_000)
        library.flushIndex()
        // A new launch: the preview comes from the saved index, which keeps no temperatures.
        let reopened = try RideLibrary(directory: rides, heldDirectory: temp(), summaryDirectory: index, nowWallMs: WALL)
        guard case .replay(let url, let length, let modified, let fallback) = try reopened.temperatureTrendSource(id) else {
            return XCTFail("a ride from the index that recorded temperatures is replayed")
        }
        XCTAssertFalse(RideChartData.anyTemperature(fallback), "the fallback is the index's preview")
        let parsed = try XCTUnwrap(RideLibrary.replayTrend(url, id: id))
        XCTAssertEqual(reopened.replays, 0, "the replay ran off the library")
        let kept = reopened.keepReplayed(id, length: length, modified: modified, parsed)
        XCTAssertTrue(RideChartData.anyTemperature(kept), "the replay's preview has the temperatures")
        guard case .ready(let again) = try reopened.temperatureTrendSource(id) else { return XCTFail("kept: no second replay") }
        XCTAssertEqual(again, kept, "the kept preview answers next time")
        let other = try RideLibrary(directory: rides, heldDirectory: temp(), summaryDirectory: index, nowWallMs: WALL)
        XCTAssertEqual(try other.trendWithTemperatures(id), kept, "the same points as trendWithTemperatures")
    }
}
