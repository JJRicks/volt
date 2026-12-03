// A phone journal the iPhone records from a script (PhoneRideRecorderCore feeding PhoneRideJournal, as the app's recorder
// does) must be the committed fixture tests/fixtures/ios-phone-ride, which Android's Java reads in
// tests/IosPhoneJournalTest.java (every row written again the same, and PhoneRideStore.load's summary). A change to the
// recorder that changes the files fails here; VOLT_FIXTURE_WRITE=1 writes them again (then the Java test must agree).
// Synthetic data only: open ocean near 0.5 N, 160 W.
import Foundation
import XCTest
@testable import VoltKit

final class PhoneJournalFixtureTests: XCTestCase {
    static let id = "00000034-0000-4000-8000-000000000001"
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("tests/fixtures/ios-phone-ride")

    /// Ninety seconds: fixes heading north at 5.5 m/s, the barometer climbing then falling, motion twice a second, the
    /// scooter's readings; location lost at 30 s and back at 35 s (a GAP, a new segment); Volt ended at 61 s with a torn
    /// line and relaunched at 62 s (repairTail, a GAP); stopped at 90 s.
    static func record(into folder: URL) throws {
        let w0: Int64 = 1_791_806_400_000, m0: Int64 = 100_000
        var journal = try PhoneRideJournal(directory: folder)
        var core = PhoneRideRecorderCore()
        try journal.start(id, wallMs: w0, monoMs: m0)
        core.started(gpsEnabled: true, permitted: true, locationOn: true, pressure: true, motionEnabled: true, linear: true, raw: true)
        let metresPerDegree = 111_195.0
        for second in 1...90 {
            let mono = m0 + Int64(second) * 1000, wall = w0 + Int64(second) * 1000
            if second == 62 {
                // The relaunch: a new recorder, the journal started again over the torn tail.
                journal = try PhoneRideJournal(directory: folder)
                core = PhoneRideRecorderCore()
                try journal.start(id, wallMs: wall - 400, monoMs: mono - 400)
                core.started(gpsEnabled: true, permitted: true, locationOn: true, pressure: true, motionEnabled: true, linear: true, raw: true)
            }
            if second == 30 { core.locationLost(wallMs: wall - 500, monoMs: mono - 500) }
            if second == 35 { core.locationServicesOn() }
            if second < 30 || second >= 35 {
                let lat = 0.5 + Double(second) * 5.5 / metresPerDegree
                core.location(.init(wallMs: wall, monoMs: mono, latitude: lat, longitude: -160.0, horizontalAccuracy: 4.5, speed: 5.5,
                                    speedAccuracy: 0.4, altitude: 12.25 + Double(second % 7) * 0.5, verticalAccuracy: 3.0), nowMono: mono + 20)
            }
            // About +0.1 m a second for 45 s, then down again (1 hPa ≈ 8.3 m near sea level).
            let climb: Double = second <= 45 ? Double(second) : Double(90 - second)
            core.pressure(kPa: 101.325 - climb * 0.0012, wallMs: wall + 100, monoMs: mono + 100)
            for k in 0..<2 {
                let t = Double(second * 2 + k)
                core.motion(.init(monoMs: mono + Int64(k) * 500, gravity: (0, 0, -1),
                                  user: (0.01 * (t.truncatingRemainder(dividingBy: 7)), -0.02, 0.005), quaternion: (0, 0, 0, 1), calibration: 2))
            }
            core.telemetry(wallMs: wall + 200, sourceMs: mono + 200, speedKmh: 19.8, powerW: second % 3 == 0 ? nil : 410.5,
                           batteryPercent: 67, speedUpdatedMs: mono + 150, powerUpdatedMs: second % 3 == 0 ? -1 : mono + 150,
                           batteryUpdatedMs: mono - 400)
            let batch = core.takeBatch(wallMs: wall + 900, monoMs: mono + 900)
            try journal.appendBatch(id, journal: batch.journal, motion: batch.motion)
            if second == 61 {
                // Ended mid-write.
                try append(try journal.rawURL(id), "GPS,1791806460950,160950,0.50")
                try append(try journal.motionURL(id), "160950,0.1,")
            }
        }
        core.stopping()
        let last = core.takeBatch(wallMs: w0 + 90_950, monoMs: m0 + 90_950)
        try journal.appendBatch(id, journal: last.journal, motion: last.motion)
        try journal.stop(id, wallMs: w0 + 91_000, monoMs: m0 + 91_000)
        core.stopped()
    }

    private static func append(_ url: URL, _ text: String) throws {
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: Data(text.utf8))
    }

    func testTheIPhonesScriptedRideIsTheFixtureJavaReads() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phone-fixture-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Self.record(into: folder)
        for suffix in ["-phone.csv", "-motion.csv"] {
            let made = try Data(contentsOf: folder.appendingPathComponent(Self.id + suffix))
            let fixture = Self.fixtures.appendingPathComponent(Self.id + suffix)
            if ProcessInfo.processInfo.environment["VOLT_FIXTURE_WRITE"] == "1" {
                try FileManager.default.createDirectory(at: Self.fixtures, withIntermediateDirectories: true)
                try made.write(to: fixture)
            }
            XCTAssertEqual(made, try Data(contentsOf: fixture), suffix)
        }
        let text = String(decoding: try Data(contentsOf: folder.appendingPathComponent(Self.id + "-phone.csv")), as: UTF8.self)
        let events = text.split(separator: "\n").map { $0.split(separator: ",", maxSplits: 1).first.map(String.init) ?? "" }
        XCTAssertEqual(events.filter { $0 == "GPS" }.count, 85)
        XCTAssertEqual(events.filter { $0 == "GAP" }.count, 2, "the lost location and the relaunch")
        XCTAssertFalse(text.contains("0.50\n") || text.contains(",0.50GAP"), "the torn line was cut")
    }

    /// The iPhone's own reader (PhoneTrack, PhoneRideStore.load's port) gives the fixture what Java's gives it
    /// (IosPhoneJournalTest), and Ride details' Phone & route reads from it.
    func testTheIPhoneReadsTheFixtureAsJavaDoes() throws {
        let raw = Self.fixtures.appendingPathComponent(Self.id + "-phone.csv")
        let track = try PhoneTrack.load(id: Self.id, raw: raw)
        XCTAssertNil(track.placement)
        XCTAssertEqual(track.locationCount, 85)
        XCTAssertEqual(track.rejectedLocationCount + track.rejectedElevationCount, 0)
        XCTAssertEqual(track.motionSampleCount, 180)
        XCTAssertEqual(Set(track.points.map(\.segment)).count, 3)
        XCTAssertEqual(try XCTUnwrap(track.distanceMeters), 82 * 5.5, accuracy: 1.0)
        XCTAssertGreaterThan(try XCTUnwrap(track.ascentMeters), 2)
        XCTAssertGreaterThan(try XCTUnwrap(track.descentMeters), 2)
        XCTAssertTrue(track.points.contains { $0.powerW != nil && $0.scooterSpeedKmh != nil })
        let section = PhoneRouteText.section(track, units: "km")
        XCTAssertEqual(section.title, "Phone & route")
        XCTAssertEqual(section.caption, "85 fixes")
        XCTAssertEqual(section.tiles.map(\.label), ["GPS distance", "Ascent / descent"])
        XCTAssertEqual(section.tiles[0].value, RideHistoryText.distance(track.distanceMeters! / 1000, units: "km"))
        XCTAssertTrue(section.tiles[1].value.hasPrefix("≈") && section.tiles[1].value.contains(" m / "), section.tiles[1].value)
        XCTAssertEqual(PhoneRouteText.height(nil, units: "mi"), "—")
        XCTAssertEqual(PhoneRouteText.height(10, units: "dual"), "33 ft / 10 m")
        // The chart's phone series on its own clock (no scooter points): GPS speed in km/h, elevation in m.
        let series = RideChartData.build([], phone: track, miles: false, fullDetail: true)
        XCTAssertEqual(series[2].values.count, 85)
        XCTAssertEqual(try XCTUnwrap(series[2].values.first?.value), 5.5 * 3.6, accuracy: 1e-9)
        XCTAssertEqual(series[5].unit, "m")
    }
}

