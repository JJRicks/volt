// Home's moment crossfades (CleanHomeScreen.show, Motion.CROSSFADE_MS and Motion.FADE): which changes crossfade, the
// opacities on the way, a crossfade cut short, and the curves themselves (Android's PathInterpolator is a cubic Bézier
// from (0, 0) to (1, 1); its values here are the curve's own, worked by hand, within 1e-9).

import XCTest
@testable import VoltKit

final class HomeCrossfadeTests: XCTestCase {
    func testTheCurves() {
        XCTAssertEqual(MotionCurve.fade, MotionCurve(0.4, 0, 0.6, 1))
        XCTAssertEqual(MotionCurve.standard, MotionCurve(0.2, 0, 0, 1))
        XCTAssertEqual(MotionTiming.CROSSFADE_MS, 220)
        for curve in [MotionCurve.fade, .standard] {
            XCTAssertEqual(curve.at(0), 0)
            XCTAssertEqual(curve.at(1), 1)
            XCTAssertEqual(curve.at(-1), 0)
            XCTAssertEqual(curve.at(2), 1)
            var last = 0.0
            for i in 1...100 {
                let v = curve.at(Double(i) / 100)
                XCTAssertGreaterThanOrEqual(v, last, "never goes back")
                last = v
            }
        }
        // FADE is symmetric: half the time, half the way.
        XCTAssertEqual(MotionCurve.fade.at(0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MotionCurve.fade.at(0.2) + MotionCurve.fade.at(0.8), 1, accuracy: 1e-9)
        // At the curve's u = 1/4: x = 3(3/4)^2(1/4)(.4) + 3(3/4)(1/4)^2(.6) + (1/4)^3 = .26875, y = 3(3/4)(1/4)^2 + (1/4)^3.
        XCTAssertEqual(MotionCurve.fade.at(0.26875), 0.15625, accuracy: 1e-9)
        // STANDARD at u = 1/2: x = 3(1/2)^3(.2) + 1/8 = .2, y = 3(1/2)^3 + 1/8 = .5 (a quick start).
        XCTAssertEqual(MotionCurve.standard.at(0.2), 0.5, accuracy: 1e-9)
    }

    func testWhichChangesCrossfade() {
        let all: [HomeMoment.Moment] = [.parked, .charging, .justBack, .recording]
        for a in all {
            XCTAssertFalse(HomeCrossfade.crossfades(nil, a, motion: true), "Home's first show is instant")
            for b in all {
                let expected = a != b && !(Set([a, b]) == Set([HomeMoment.Moment.parked, .charging]))
                XCTAssertEqual(HomeCrossfade.crossfades(a, b, motion: true), expected, "\(a) to \(b)")
                XCTAssertFalse(HomeCrossfade.crossfades(a, b, motion: false), "Reduce Motion: instant")
            }
        }
    }

    func testACrossfadeOverTime() {
        var f = HomeCrossfade()
        f.show(.justBack, nowMs: 1_000, motion: true)
        XCTAssertFalse(f.running(1_000), "the first show")
        XCTAssertEqual(f.opacity(.justBack, nowMs: 1_000), 1)
        XCTAssertEqual(f.opacity(.parked, nowMs: 1_000), 0)
        f.show(.justBack, nowMs: 2_000, motion: true)
        XCTAssertFalse(f.running(2_000), "a refresh with the same moment changes nothing")
        // Just back closed by its X: the battery card fades in, Just back out, over 220 ms on FADE.
        f.show(.parked, nowMs: 5_000, motion: true)
        XCTAssertTrue(f.running(5_000))
        XCTAssertEqual(f.leavingNow(5_000), .justBack)
        XCTAssertEqual(f.opacity(.parked, nowMs: 5_000), 0)
        XCTAssertEqual(f.opacity(.justBack, nowMs: 5_000), 1)
        XCTAssertEqual(f.opacity(.parked, nowMs: 5_110), 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.opacity(.justBack, nowMs: 5_110), 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.opacity(.recording, nowMs: 5_110), 0)
        XCTAssertEqual(f.opacity(.parked, nowMs: 5_055), MotionCurve.fade.at(0.25), accuracy: 1e-9)
        XCTAssertEqual(f.opacity(.parked, nowMs: 5_220), 1)
        XCTAssertEqual(f.opacity(.justBack, nowMs: 5_220), 0)
        XCTAssertFalse(f.running(5_220))
        XCTAssertNil(f.leavingNow(5_220))
        // Parked to charging (Plug in's) and back: no crossfade.
        f.show(.charging, nowMs: 6_000, motion: true)
        XCTAssertFalse(f.running(6_000))
        XCTAssertEqual(f.opacity(.charging, nowMs: 6_000), 1)
        XCTAssertEqual(f.opacity(.parked, nowMs: 6_000), 0)
        // Reduce Motion: at once.
        f.show(.recording, nowMs: 7_000, motion: false)
        XCTAssertFalse(f.running(7_000))
        XCTAssertEqual(f.opacity(.recording, nowMs: 7_000), 1)
        XCTAssertEqual(f.opacity(.charging, nowMs: 7_000), 0)
    }

    func testACrossfadeCutShort() {
        var f = HomeCrossfade()
        f.show(.justBack, nowMs: 0, motion: true)
        f.show(.parked, nowMs: 1_000, motion: true)
        // Half way, a ride starts: the battery card (arriving, half shown) is the one leaving, from where it was; Just
        // back goes at once.
        f.show(.recording, nowMs: 1_110, motion: true)
        XCTAssertEqual(f.leavingNow(1_110), .parked)
        XCTAssertEqual(f.leavingFrom, 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.opacity(.justBack, nowMs: 1_110), 0)
        XCTAssertEqual(f.opacity(.parked, nowMs: 1_110), 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.opacity(.recording, nowMs: 1_110), 0)
        XCTAssertEqual(f.opacity(.parked, nowMs: 1_220), 0.25, accuracy: 1e-9)
        XCTAssertEqual(f.opacity(.recording, nowMs: 1_220), 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.opacity(.parked, nowMs: 1_330), 0)
        XCTAssertEqual(f.opacity(.recording, nowMs: 1_330), 1)
    }

    func testAnEndedCrossfadeLetsItsLeavingMomentGo() {
        // #776 r2: a finished crossfade keeps nothing that a later time (a clock set back) could bring back.
        var f = HomeCrossfade()
        f.show(.justBack, nowMs: 0, motion: true)
        f.show(.parked, nowMs: 1_000, motion: true)
        f.finish(1_100)
        XCTAssertEqual(f.leaving, .justBack, "still running")
        f.finish(1_220)
        XCTAssertNil(f.leaving)
        XCTAssertEqual(f.opacity(.justBack, nowMs: 1_000), 0, "even at an earlier time")
        XCTAssertEqual(f.opacity(.parked, nowMs: 1_000), 1)
        XCTAssertFalse(f.running(1_000))
    }
}
