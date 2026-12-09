// tests/GaugeSmootherTest.java, check for check: the gauge spring's timing at 1, 2, 5 and 10 s intervals, no overshoot, no
// extrapolation, and the power bar's signed follow(). The bounds are the Java's own; every value passes through exp(), so a
// last-bit difference between the JDK and Darwin's libm can't move a check (each bound has far more room than that).

import XCTest
@testable import VoltKit

final class GaugeSmootherTests: XCTestCase {
    private var checks = 0
    private func check(_ ok: Bool, _ message: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        checks += 1
        XCTAssertTrue(ok, message(), file: file, line: line)
    }

    func testFirstReadingSnapsAndANonFiniteOneIsIgnored() {
        let first = GaugeSmoother()
        check(!first.started && first.value(0).isNaN, "nothing to draw before the first reading")
        first.setTarget(12, 1000, 500)
        check(first.value(500) == 12 && first.value(9000) == 12 && first.velocity(600) == 0, "the first reading snaps, with no glide from zero")
        first.setTarget(.nan, 1000, 600)
        check(first.target == 12, "a non-finite reading is ignored")
    }

    func testTimingAtOneTwoFiveAndTenSeconds() {
        for interval: Int64 in [1000, 2000, 5000, 10000] {
            let s = GaugeSmoother()
            s.snap(0, 0)
            s.setTarget(100, interval, 0)
            check(s.value(0) == 0, "a step starts where the gauge was (\(interval) ms)")
            let settle = s.value(VoltKit.RidingValues.round(GaugeSmoother.SETTLE_FRACTION * Double(interval)))
            check(settle >= 94.9 && settle <= 100, "95 % of a step at 0.6 x the interval (\(interval) ms): \(settle)")
            check(s.value(interval) > 99.5, "the motion is done when the next reading lands (\(interval) ms): \(s.value(interval))")
            check(s.value(interval / 10) < 50, "and it is a glide, not a jump (\(interval) ms)")
            var previous = -1.0
            var t: Int64 = 0
            while t <= 3 * interval {
                let v = s.value(t)
                check(v >= previous && v <= 100, "monotone with no overshoot (\(interval) ms) at \(t)")
                previous = v
                t += interval / 50
            }
            check(s.settled(3 * interval, 0.01), "settles")
        }
    }

    /// Retargets along the motion keep speed but never pass the latest reading.
    func testARisingReadingNeverRunsPastTheLatestSample() {
        let rising = GaugeSmoother()
        rising.snap(0, 0)
        var now: Int64 = 0
        var target = 0.0, shown = 0.0
        for _ in 0..<40 {
            target += 10
            rising.setTarget(target, 1000, now)
            var t = now
            while t < now + 1000 {
                let v = rising.value(t)
                check(v <= target + 1e-9 && v >= shown - 1e-9, "a rising reading never runs past the latest sample, at \(t)")
                shown = v
                t += 20
            }
            now += 1000
        }
    }

    /// A fast retarget toward the gauge's motion: the carried speed is clamped at the target.
    func testACarriedSpeedStopsAtTheNewReading() {
        let fast = GaugeSmoother()
        fast.snap(0, 0)
        fast.setTarget(100, 1000, 0)
        let moving = fast.value(150)
        fast.setTarget(moving + 0.5, 1000, 150)
        var t: Int64 = 150
        while t < 2000 { check(fast.value(t) <= moving + 0.5 + 1e-9, "a carried speed stops at the new reading, at \(t)"); t += 5 }
        check(fast.value(2000) == moving + 0.5, "and holds it exactly")
    }

    /// A reversal starts from rest: it never continues the old way first.
    func testAReversalHeadsStraightBack() {
        let reverse = GaugeSmoother()
        reverse.snap(0, 0)
        reverse.setTarget(100, 1000, 0)
        let at = reverse.value(200)
        reverse.setTarget(20, 1000, 200)
        var previous = at
        var t: Int64 = 200
        while t < 3000 {
            let v = reverse.value(t)
            check(v <= previous + 1e-9 && v >= 20 - 1e-9, "a reversal heads straight back with no overshoot, at \(t)")
            previous = v
            t += 10
        }
    }

    /// Down to zero (a stale power bar), and a regen swing below zero; a tiny interval is floored.
    func testRegenGlidesToTheReadingAndATinyIntervalIsFloored() {
        let bar = GaugeSmoother()
        bar.snap(640, 0)
        bar.setTarget(-180, 2000, 0)
        var t: Int64 = 0
        while t < 6000 { check(bar.value(t) >= -180 - 1e-9, "regen glides to the reading and no further"); t += 25 }
        check(GaugeSmoother.omega(10) == GaugeSmoother.omega(GaugeSmoother.MIN_INTERVAL_MS), "a tiny interval is floored")
    }

    /// The power bar's follow(): the sign follows a brake at once, corrections move it, the size still glides (owner, Nov 6).
    func testFollowFlipsTheSignAtOnceAndStillGlides() {
        // Draw, then a brake: the shown value is on the regen side from the first frame and never back on the draw side.
        let brake = GaugeSmoother()
        brake.follow(640, 2000, true, 0)
        check(brake.value(0) == 640, "the first reading snaps")
        brake.follow(-180, 2000, true, 1000)
        check(brake.value(1000) == 0 && brake.value(1016) < 0, "a brake flips the sign within one frame: \(brake.value(1016))")
        var previous = 0.0
        var t: Int64 = 1000
        while t <= 5000 {
            let v = brake.value(t)
            check(v <= 0 && v >= -180 - 1e-9 && v <= previous + 1e-9, "regen glides out from zero to the reading, never draw, at \(t)")
            previous = v
            t += 10
        }
        check(brake.value(1000 + VoltKit.RidingValues.round(GaugeSmoother.SETTLE_FRACTION * 2000)) < -170, "and still settles in 0.6 x the interval")
        // Back on the throttle: the same the other way.
        brake.follow(900, 2000, true, 5000)
        check(brake.value(5000) == 0 && brake.value(5016) > 0, "releasing the brake flips back to draw at once")

        // A same-time correction (Telemetry re-signs after 0x79) moves the gauge; the old way kept the stale sign for a whole poll.
        let corrected = GaugeSmoother()
        corrected.follow(300, 2000, true, 0)
        corrected.follow(600, 2000, true, 2000)
        corrected.follow(-600, 2000, false, 2080)
        check(corrected.target == -600 && corrected.value(2080) == 0 && corrected.value(2100) < 0, "a correction to regen moves the bar at once")
        t = 2080
        while t <= 6000 { check(corrected.value(t) <= 0, "and it stays regen, at \(t)"); t += 20 }
        // The latest reading again, unchanged, doesn't restart the motion.
        let repeated = GaugeSmoother(), reference = GaugeSmoother()
        repeated.follow(0, 2000, true, 0); reference.follow(0, 2000, true, 0)
        repeated.follow(800, 2000, true, 0); reference.follow(800, 2000, true, 0)
        repeated.follow(800, 2000, false, 300)
        t = 300
        while t <= 2000 { check(repeated.value(t) == reference.value(t), "a repeated reading leaves the glide alone, at \(t)"); t += 50 }
        // Same sign: a plain glide, no drop to zero.
        let rise = GaugeSmoother()
        rise.follow(400, 2000, true, 0)
        rise.follow(800, 2000, true, 2000)
        check(rise.value(2000) == 400 && rise.value(2100) > 400, "a stronger draw glides on from where it was")
        rise.follow(.nan, 2000, true, 2200)
        check(rise.target == 800, "a non-finite reading is ignored")
    }

    // ---------------------------------------------------------------- RidingValuesTest's bar cases

    private func batteryRead(_ percent: Int, _ millivolts: Int, _ milliamps: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 11)
        b[1] = 0; b[2] = UInt8(percent)
        for i in 0..<4 {
            b[3 + i] = UInt8(truncatingIfNeeded: millivolts >> (8 * i))
            b[7 + i] = UInt8(truncatingIfNeeded: milliamps >> (8 * i))
        }
        return b
    }
    private func signs(_ temperature: Int, _ current: Int) -> [UInt8] { [0, UInt8(temperature), UInt8(current)] }
    private func recordingW(_ telemetry: Telemetry) -> Double? {
        guard let v = telemetry.metric("voltage_v"), let a = telemetry.metric("current_a"), let vv = v.numericValue, let aa = a.numericValue,
              v.updatedMs == a.updatedMs, v.sourceCmd == a.sourceCmd else { return nil }
        return vv * aa
    }
    private func near(_ a: Double?, _ b: Double?, _ eps: Double) -> Bool {
        guard let a, let b else { return false }
        return Swift.abs(a - b) <= eps
    }
    private func sign(_ x: Double) -> Double { x > 0 ? 1 : x < 0 ? -1 : 0 }
    /// One screen refresh: RidingScreen.showPower's call into the bar's GaugeSmoother.
    private var barSampleMs: Int64 = -1
    private func refreshBar(_ values: RidingValues, _ bar: GaugeSmoother, _ now: Int64) {
        let p = values.power(now)
        guard let watts = p.watts, let r = values.reading("power_w", now) else { return }
        let fresh = r.updatedMs != barSampleMs
        barSampleMs = r.updatedMs
        bar.follow(watts, r.intervalMs, fresh, now)
    }

    /// RidingValuesTest.meterMatchesRecording (owner, Nov 6: the live power meter got confused on regen while the ride
    /// graphs were right). UT5 MAX polls 0x72 (current magnitude) then 0x79 (its sign); 0x72 lands signed with the previous
    /// sign, and 0x79 re-signs it in place. Draw, a brake into regen, and back: after every poll the meter's reading,
    /// direction and bar match the recording's voltage x current.
    func testMeterMatchesRecording() {
        let telemetry = Telemetry()
        let values = RidingValues()
        values.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        let bar = GaugeSmoother()
        barSampleMs = -1
        // Amps per 2 s poll: draw, a two-poll brake, draw again. The scooter sends the magnitude and the sign apart.
        let amps = [10, 12, 11, -4, -3.5, 9, 10]
        telemetry.accept(cmd: 0x79, dataWithStatus: signs(0, 0), elapsedMs: 0)
        values.update(telemetry.metrics)
        var t: Int64 = 2000
        for i in 0..<amps.count {
            telemetry.accept(cmd: 0x72, dataWithStatus: batteryRead(70, 50000, Int((Swift.abs(amps[i]) * 1000).rounded())), elapsedMs: t)
            values.update(telemetry.metrics)
            refreshBar(values, bar, t + 10)
            // Before 0x79 the reading carries the previous sign, in the recording just the same.
            check(near(values.power(t + 10).watts, recordingW(telemetry), 1e-6), "between 0x72 and 0x79 the meter reads what the recording reads, poll \(i)")
            telemetry.accept(cmd: 0x79, dataWithStatus: signs(0, amps[i] < 0 ? 1 : 0), elapsedMs: t + 80)
            values.update(telemetry.metrics)
            refreshBar(values, bar, t + 90)
            let recorded = recordingW(telemetry) ?? .nan, expected = 50 * amps[i]
            let p = values.power(t + 90)
            check(near(recorded, expected, 1e-6), "the recording has V x A signed by 0x79, poll \(i): \(recorded)")
            check(near(p.watts, recorded, 1e-6), "the meter shows the recording's watts, poll \(i)")
            check(p.direction == (recorded < 0 ? .REGEN : .DRAW), "negative is regen, as in the recording, poll \(i): \(p.direction)")
            check(bar.target == p.watts && sign(bar.value(t + 106)) == sign(recorded),
                  "the bar is on the recording's side one frame after 0x79, poll \(i): \(bar.value(t + 106))")
            var f = t + 90
            while f < t + 2000 {
                check(sign(bar.value(f)) != -sign(recorded), "the bar never shows the other direction while it glides, poll \(i) at \(f)")
                f += 16
            }
            t += 2000
        }
        check(near(values.power(t).peakRegenW, 200, 1e-6) && near(values.power(t).peakDrawW, 600, 1e-6), "peaks from the corrected readings")
    }

    /// RidingValuesTest.unknownUntilSign: no sign state yet; a first sign re-signs that same reading, and meter and bar
    /// follow at once (owner, Nov 8).
    func testUnknownUntilSign() {
        let telemetry = Telemetry()
        let values = RidingValues()
        values.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        let bar = GaugeSmoother()
        barSampleMs = -1
        telemetry.accept(cmd: 0x72, dataWithStatus: batteryRead(70, 50000, 4000), elapsedMs: 1000)
        values.update(telemetry.metrics)
        refreshBar(values, bar, 1010)
        var p = values.power(1010)
        check(near(recordingW(telemetry), 200, 1e-6), "the recording holds the positive reading before any sign")
        check(p.direction == .DRAW && near(p.watts, 200, 1e-6) && p.peakRegenW == 0, "the meter shows it as the recording does, as draw: \(p.direction)")
        telemetry.accept(cmd: 0x79, dataWithStatus: signs(0, 1), elapsedMs: 1080)
        values.update(telemetry.metrics)
        refreshBar(values, bar, 1090)
        p = values.power(1090)
        check(near(recordingW(telemetry), -200, 1e-6) && near(p.watts, -200, 1e-6) && p.direction == .REGEN,
              "the first sign makes it regen in both: \(String(describing: p.watts)) \(p.direction)")
        check(bar.target == -200 && bar.value(1106) < 0, "and the bar moves to regen at once: \(bar.value(1106))")
    }

    /// The spring's constants as the Java's: 4.7439 / (0.6 x the interval in seconds), floored at 100 ms.
    func testTheSpringRateIsTheJavas() {
        XCTAssertEqual(GaugeSmoother.omega(1000), 4.7439 / 0.6, accuracy: 1e-12)
        XCTAssertEqual(GaugeSmoother.omega(2000), 4.7439 / 1.2, accuracy: 1e-12)
        XCTAssertEqual(GaugeSmoother.omega(50), 4.7439 / 0.06, accuracy: 1e-9)
        XCTAssertEqual(GaugeSmoother.SETTLE_FRACTION, 0.6)
        XCTAssertEqual(GaugeSmoother.MIN_INTERVAL_MS, 100)
    }
}
