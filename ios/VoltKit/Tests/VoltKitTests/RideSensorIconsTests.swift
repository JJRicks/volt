// The live card's sensor icons and status words against RidesScreen.refreshSensorIcons and phoneStatusText (an Android
// view class the JVM suite doesn't compile, so the cases follow the Java line by line), and PhoneRideRecorder.liveMotion's
// two-second rule.
import XCTest
@testable import VoltKit

final class RideSensorIconsTests: XCTestCase {
    typealias F = PhoneRideRecorderCore.StatusFlag

    func testNotCapturingIsAllGrey() {
        for flags: Set<F> in [[.idle], [.saving], [.storageError], [.saving, .barometer]] {
            let t = RideSensorIcons.tones(flags, motionArriving: true)
            XCTAssertEqual(t, .init(gps: .dim, barometer: .dim, motion: .dim), "\(flags)")
        }
    }

    func testGpsTone() {
        XCTAssertEqual(RideSensorIcons.tones([.gps(.recording)], motionArriving: false).gps, .ok)
        XCTAssertEqual(RideSensorIcons.tones([.gps(.signalLost)], motionArriving: false).gps, .orange)
        XCTAssertEqual(RideSensorIcons.tones([.gps(.waiting)], motionArriving: false).gps, .orange)
        for gps: PhoneRideRecorderCore.Gps in [.off, .starting, .locationOff, .unavailable, .permissionUnavailable, .noPermission, .signalUnavailable] {
            XCTAssertEqual(RideSensorIcons.tones([.gps(gps)], motionArriving: false).gps, .dim, "\(gps)")
        }
    }

    func testBarometerAndMotionTones() {
        XCTAssertEqual(RideSensorIcons.tones([.gps(.off), .barometer], motionArriving: false).barometer, .ok)
        XCTAssertEqual(RideSensorIcons.tones([.gps(.off)], motionArriving: false).barometer, .dim)
        XCTAssertEqual(RideSensorIcons.tones([.gps(.off), .motionExperimental], motionArriving: true).motion, .ok)
        XCTAssertEqual(RideSensorIcons.tones([.gps(.off), .motionRaw], motionArriving: true).motion, .ok)
        XCTAssertEqual(RideSensorIcons.tones([.gps(.off), .motionExperimental], motionArriving: false).motion, .orange, "on, nothing arriving")
        XCTAssertEqual(RideSensorIcons.tones([.gps(.off), .motionUnavailable], motionArriving: true).motion, .orange)
        XCTAssertEqual(RideSensorIcons.tones([.gps(.off)], motionArriving: true).motion, .dim, "motion off")
    }

    func testStatusWords() {
        TextCatalog.withLanguage("en") {
            XCTAssertEqual(RideSensorIcons.status([.saving]), "Saving phone sensors")
            XCTAssertEqual(RideSensorIcons.status([.storageError]), "Phone sensor storage unavailable")
            XCTAssertEqual(RideSensorIcons.status([.idle]), "Phone sensors idle")
            XCTAssertEqual(RideSensorIcons.status([.gps(.recording)]), "GPS recording")
            XCTAssertEqual(RideSensorIcons.status([.gps(.noPermission), .barometer, .motionExperimental]),
                           "Location permission not granted · barometer · experimental motion")
            XCTAssertEqual(RideSensorIcons.status([.gps(.waiting), .motionRaw]), "Waiting for GPS · raw motion")
            XCTAssertEqual(RideSensorIcons.status([.gps(.signalLost), .motionUnavailable]), "GPS signal lost · motion sensor unavailable")
            XCTAssertEqual(RideSensorIcons.status([.barometer]), "GPS off · barometer", "no GPS flag reads GPS off")
            // Each GPS state has its own words, the English status() keeps as its id.
            for gps: PhoneRideRecorderCore.Gps in [.off, .starting, .waiting, .locationOff, .unavailable, .permissionUnavailable, .noPermission,
                                                    .recording, .signalLost, .signalUnavailable] {
                XCTAssertEqual(RideSensorIcons.status([.gps(gps)]), gps.rawValue, "\(gps)")
            }
        }
    }

    /// liveMotion: motion samples in the last two seconds, only while recording with motion on.
    func testMotionArrivingFollowsLiveMotion() {
        let core = PhoneRideRecorderCore()
        XCTAssertFalse(core.motionArriving(nowMono: 0), "idle")
        core.started(gpsEnabled: false, permitted: false, locationOn: false, pressure: false, motionEnabled: true, linear: true, raw: false)
        XCTAssertFalse(core.motionArriving(nowMono: 1_000), "no sample yet")
        core.motion(PhoneRideRecorderCore.Motion(monoMs: 1_000, gravity: (0, 0, 1), user: (0, 0, 0), quaternion: nil, calibration: 2))
        XCTAssertTrue(core.motionArriving(nowMono: 1_000))
        XCTAssertTrue(core.motionArriving(nowMono: 3_000), "two seconds is still live")
        XCTAssertFalse(core.motionArriving(nowMono: 3_001), "past two seconds: waiting")
    }
}
