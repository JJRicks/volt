// PhoneRideRecorderCore against Android's PhoneRideRecorder rules (read from the Java): the fix filter, the pressure and
// motion rates, the flush's MOTION row, a failed write's GAP boundary, a lost location, the status words and flags, and
// the conversion of CoreMotion's axes and units to Android's. Synthetic values only (open ocean near 0.5 N, 160 W).
import Foundation
import XCTest
@testable import VoltKit

final class PhoneRideRecorderCoreTests: XCTestCase {
    private func started(gps: Bool = true, permitted: Bool = true, motion: Bool = true, linear: Bool = true) -> PhoneRideRecorderCore {
        let r = PhoneRideRecorderCore()
        r.started(gpsEnabled: gps, permitted: permitted, locationOn: true, pressure: true, motionEnabled: motion, linear: linear, raw: true)
        return r
    }

    private func fix(_ mono: Int64, accuracy: Double = 4.5, speed: Double = 5.5, vertical: Double = 3.0) -> PhoneRideRecorderCore.Fix {
        .init(wallMs: 1_791_806_400_000 + mono, monoMs: mono, latitude: 0.5, longitude: -160.0, horizontalAccuracy: accuracy,
              speed: speed, speedAccuracy: 0.4, altitude: 12.25, verticalAccuracy: vertical)
    }

    func testAFixIsWrittenAsAndroidsGpsRowAndStaleOrFutureOrInaccurateFixesAreDropped() {
        let r = started()
        XCTAssertTrue(r.location(fix(100_000), nowMono: 100_500))
        XCTAssertFalse(r.location(fix(89_000), nowMono: 100_500), "older than ten seconds")
        XCTAssertFalse(r.location(fix(101_600), nowMono: 100_500), "more than a second in the future")
        XCTAssertFalse(r.location(fix(100_100, accuracy: -1), nowMono: 100_500), "no accuracy")
        XCTAssertTrue(r.location(fix(100_200, speed: -1, vertical: -1), nowMono: 100_500), "no speed, no altitude: empty columns")
        let batch = r.takeBatch(wallMs: 0, monoMs: 0).journal
        XCTAssertEqual(batch, "GPS,1791806500000,100000,0.5,-160.0,4.5,5.5,0.4,12.25,3.0\n"
                       + "GPS,1791806500200,100200,0.5,-160.0,4.5,,,,\n")
        XCTAssertEqual(r.gps, .recording)
        XCTAssertEqual(r.latestAccuracy?.accuracyM, 4.5)
    }

    func testPressureIsWrittenInHectopascalsAtMostEvery900ms() {
        let r = started()
        r.pressure(kPa: 101.325, wallMs: 1, monoMs: 1_000)
        r.pressure(kPa: 101.3, wallMs: 2, monoMs: 1_899)
        r.pressure(kPa: 101.2, wallMs: 3, monoMs: 1_900)
        XCTAssertEqual(r.takeBatch(wallMs: 0, monoMs: 0).journal, "PRESSURE,1,1000,1013.25\nPRESSURE,3,1900,1012.0\n")
    }

    func testMotionIsWrittenAtMostEvery45msAndTheFlushSumsItUpFirst() {
        let r = started()
        let still = PhoneRideRecorderCore.Motion(monoMs: 1_000, gravity: (0, 0, -1), user: (0, 0, 0), quaternion: (0, 0, 0, 1), calibration: 2)
        r.motion(still)
        var next = still; next.monoMs = 1_044; r.motion(next)
        next.monoMs = 1_045; next.user = (0, 0, 0.1); r.motion(next)
        let batch = r.takeBatch(wallMs: 9, monoMs: 2_000)
        let lines = batch.motion.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2)
        // Flat and still: Android's accelerometer reads +g on z; no linear acceleration; the earth frame's up is z.
        XCTAssertEqual(lines[0], "1000,-0.0,-0.0,9.80665,-0.0,-0.0,-0.0,-0.0,0.0,0.0,0.0,0.0,0.7071067811865476,0.7071067811865476,3")
        XCTAssertTrue(batch.journal.hasPrefix("MOTION,9,2000,2,"), batch.journal)
        let peak = Double(batch.journal.split(separator: ",").last!.dropLast())!
        XCTAssertEqual(peak, 0.1 * PhoneRideRecorderCore.g, accuracy: 1e-12)
        XCTAssertEqual(r.takeBatch(wallMs: 10, monoMs: 3_000).journal, "", "nothing new: no MOTION row")
    }

    func testRawMotionOnlyHasNoPeakAndNoLinearColumns() {
        let r = started(linear: false)
        r.motion(.init(monoMs: 5, gravity: (0, -1, 0), user: (0.5, 0, 0), quaternion: nil, calibration: -1))
        let batch = r.takeBatch(wallMs: 1, monoMs: 2)
        XCTAssertEqual(batch.motion, "5,-4.903325,9.80665,-0.0,,,,,,,,,,,0\n")
        XCTAssertEqual(batch.journal, "MOTION,1,2,1,\n")
        XCTAssertEqual(r.status(nowMono: 0), "Waiting for GPS · barometer · raw motion")
    }

    func testTheEarthFrameIsEastNorthUp() {
        // Device turned so its x axis points north (the reference frame's x): a push along device x is a push north.
        let r = started()
        r.motion(.init(monoMs: 0, gravity: (0, 0, -1), user: (-1, 0, 0), quaternion: (0, 0, 0, 1), calibration: 2))
        let cols = r.takeBatch(wallMs: 0, monoMs: 0).motion.dropLast().split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(Double(cols[4]), PhoneRideRecorderCore.g, "linear x, Android's sign")
        XCTAssertEqual(Double(cols[7])!, 0, accuracy: 1e-12, "east")
        XCTAssertEqual(Double(cols[8])!, PhoneRideRecorderCore.g, accuracy: 1e-12, "north")
        XCTAssertEqual(Double(cols[9])!, 0, accuracy: 1e-12, "up")
        // The device turned a quarter left (its x now points west): the same push is west, so east is negative.
        let turned = started()
        let s = 0.5.squareRoot()
        turned.motion(.init(monoMs: 0, gravity: (0, 0, -1), user: (-1, 0, 0), quaternion: (0, 0, s, s), calibration: 2))
        let c2 = turned.takeBatch(wallMs: 0, monoMs: 0).motion.dropLast().split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(Double(c2[7])!, -PhoneRideRecorderCore.g, accuracy: 1e-9, "east")
        XCTAssertEqual(Double(c2[8])!, 0, accuracy: 1e-9, "north")
    }

    func testAFailedWriteKeepsAGapBoundaryForTheNextBatch() {
        let r = started()
        r.location(fix(1_000), nowMono: 1_000)
        _ = r.takeBatch(wallMs: 5, monoMs: 5)
        r.writeFailed(wallMs: 7, monoMs: 7)
        XCTAssertEqual(r.status(nowMono: 0), "Phone sensor storage unavailable")
        XCTAssertEqual(r.statusFlags(nowMono: 0), [.storageError])
        r.location(fix(2_000), nowMono: 2_000)
        XCTAssertTrue(r.takeBatch(wallMs: 8, monoMs: 8).journal.hasPrefix("\nGAP,7,7\nGPS,"))
    }

    func testALostLocationIsAGapAndTheStatusFollowsAndroid() {
        let r = started()
        XCTAssertEqual(r.status(nowMono: 0), "Waiting for GPS · barometer · experimental motion")
        r.location(fix(1_000), nowMono: 1_000)
        XCTAssertEqual(r.gpsNow(nowMono: 11_000), .recording)
        XCTAssertEqual(r.gpsNow(nowMono: 11_001), .signalLost, "no fix for ten seconds")
        _ = r.takeBatch(wallMs: 0, monoMs: 0)
        r.locationLost(wallMs: 3, monoMs: 12_000)
        XCTAssertEqual(r.takeBatch(wallMs: 0, monoMs: 0).journal, "GAP,3,12000\n")
        XCTAssertEqual(r.gps, .signalUnavailable)
        XCTAssertNil(r.latestAccuracy)
        r.stopping()
        XCTAssertEqual(r.status(nowMono: 0), "Saving phone sensors")
        r.stopped()
        XCTAssertEqual(r.status(nowMono: 0), "Phone sensors idle")
    }

    func testTheGpsChoiceAtStartIsAndroids() {
        XCTAssertEqual(started(gps: false, permitted: true).gps, .off)
        XCTAssertEqual(started(gps: false, permitted: false).gps, .noPermission)
        XCTAssertEqual(started(gps: true, permitted: false).gps, .permissionUnavailable)
        let off = PhoneRideRecorderCore()
        off.started(gpsEnabled: true, permitted: true, locationOn: false, pressure: false, motionEnabled: false, linear: false, raw: false)
        XCTAssertEqual(off.gps, .locationOff)
        XCTAssertFalse(off.locationActive)
        XCTAssertEqual(off.status(nowMono: 0), "Location is off")
        let refused = started(gps: true, permitted: false)
        XCTAssertFalse(refused.location(fix(1_000), nowMono: 1_000) && refused.locationActive)
    }

    /// iPhone (#733 F04): a ride started out of sight gets its route once Volt is back on screen; never twice, never after
    /// its stop, and Location is off when the phone's location services are.
    func testARouteResumedOnScreenWaitsForAFix() {
        let r = started(gps: false)
        XCTAssertFalse(r.locationActive)
        r.locationResumed(locationOn: true)
        XCTAssertTrue(r.locationActive)
        XCTAssertEqual(r.gps, .waiting)
        XCTAssertTrue(r.location(fix(1_000), nowMono: 1_000))
        r.locationResumed(locationOn: true)
        XCTAssertEqual(r.gps, .recording, "already on: unchanged")
        let off = started(gps: false)
        off.locationResumed(locationOn: false)
        XCTAssertFalse(off.locationActive)
        XCTAssertEqual(off.gps, .locationOff)
        let ended = started(gps: false)
        ended.stopping(); ended.stopped()
        ended.locationResumed(locationOn: true)
        XCTAssertFalse(ended.locationActive)
    }

    func testTheScootersReadingsFollowRecordPhoneTelemetry() {
        func m(_ key: String, _ v: Double, _ at: Int64, _ cmd: Int = 0x76) -> Metric {
            Metric(group: "Battery", key: key, label: key, value: nil, numericValue: v, sourceCmd: cmd, updatedMs: at)
        }
        let r = started()
        let fresh = [m("speed_kmh", 18.5, 9_000), m("voltage_v", 50.0, 9_500), m("current_a", -2.5, 9_500), m("battery_percent", 67, 6_999)]
        r.telemetry(wallMs: 1, nowMono: 10_000, recordsReadings: true, metrics: fresh)
        // Battery is 3001 ms old: left out. Power is the pair's product.
        XCTAssertEqual(r.takeBatch(wallMs: 0, monoMs: 0).journal, "TELEMETRY,1,10000,18.5,-125.0,,9000,9500,-1\n")
        // A pair from two readings (different times or opcodes), or an implausible voltage: no power.
        r.telemetry(wallMs: 2, nowMono: 10_000, recordsReadings: true, metrics: [m("voltage_v", 50, 9_500), m("current_a", 1, 9_400)])
        r.telemetry(wallMs: 3, nowMono: 10_000, recordsReadings: true, metrics: [m("voltage_v", 50, 9_500), m("current_a", 1, 9_500, 0x77)])
        r.telemetry(wallMs: 4, nowMono: 10_000, recordsReadings: true, metrics: [m("voltage_v", 201, 9_500), m("current_a", 1, 9_500)])
        // A link that doesn't record readings: times only.
        r.telemetry(wallMs: 5, nowMono: 10_000, recordsReadings: false, metrics: fresh)
        XCTAssertEqual(r.takeBatch(wallMs: 0, monoMs: 0).journal, ["2", "3", "4", "5"].map { "TELEMETRY,\($0),10000,,,,-1,-1,-1\n" }.joined())
    }

    func testATwoHourRideStaysBoundedBetweenFlushes() {
        let r = started()
        var peakBuffered = 0
        var written = 0
        for second in 0..<(2 * 3600) {
            let base = Int64(second) * 1000
            r.location(fix(base), nowMono: base)
            r.pressure(kPa: 101.3, wallMs: base, monoMs: base)
            for k in 0..<20 {
                r.motion(.init(monoMs: base + Int64(k) * 50, gravity: (0, 0, -1), user: (0.01, 0.02, 0.03), quaternion: (0, 0, 0, 1), calibration: 2))
            }
            peakBuffered = max(peakBuffered, r.buffered)
            let batch = r.takeBatch(wallMs: base, monoMs: base)
            written += batch.journal.utf8.count + batch.motion.utf8.count
        }
        XCTAssertLessThan(peakBuffered, 8_000, "one second's samples at most")
        XCTAssertGreaterThan(written, 2 * 3600 * 20 * 60)
    }
}
