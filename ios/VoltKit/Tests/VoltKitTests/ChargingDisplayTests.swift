// The dashboard's charging view (ChargingDisplay): Android's charging hero rules. The pill's cases are
// tests/l10n/ChargingPillStatusTest.java's; the time's wording is res/values/strings_dashboard.xml's English.
import XCTest
@testable import VoltKit

final class ChargingDisplayTests: XCTestCase {
    typealias R = ChargingEstimate.Result

    private func result(minutesToFull: Double?, minutesToLimit: Double? = nil, target: Double? = 100, label: ChargeLabel? = nil,
                        watts: Double? = 104.4, status: String? = "Status.") -> R {
        R(true, watts, 2, minutesToLimit, minutesToFull, target, label, status, false, false, 0, false, false, nil, nil, nil, nil, false, nil, false, nil, false)
    }

    func testDurationAsAndroidWritesIt() {
        XCTAssertEqual(ChargingDisplay.duration(80), "≈ 1h 20m")
        XCTAssertEqual(ChargingDisplay.duration(54.4), "≈ 54m")
        XCTAssertEqual(ChargingDisplay.duration(59.5), "≈ 1h 0m", "Math.round: a half rounds up")
        XCTAssertEqual(ChargingDisplay.duration(0.4), "At target")
        XCTAssertEqual(ChargingDisplay.duration(-3), "At target")
        XCTAssertEqual(ChargingDisplay.duration(nil), "—")
        XCTAssertEqual(ChargingDisplay.duration(.nan), "—")
        XCTAssertEqual(ChargingDisplay.durationRungs(131), ["≈ 2h 11m", "≈2h 11m"])
        XCTAssertEqual(ChargingDisplay.durationRungs(59), ["≈ 59m"])
    }

    func testLabelsByTarget() {
        XCTAssertEqual(ChargingDisplay.labels(80, noChargeLimit: false), ["Time to 80%", "Time to 80%", "To 80%"])
        XCTAssertEqual(ChargingDisplay.labels(100, noChargeLimit: false), ["Time to full (est.)", "Time to full (est.)", "To full (est.)"])
        XCTAssertEqual(ChargingDisplay.labels(100, noChargeLimit: false, plainHundred: true), ["Time to 100%", "Time to 100%", "To 100%"])
        XCTAssertEqual(ChargingDisplay.labels(nil, noChargeLimit: false),
                       ["Time to 100% if uncapped", "To 100% if uncapped", "100% if uncapped"])
        XCTAssertEqual(ChargingDisplay.labels(nil, noChargeLimit: true)[0], "Time to full (est.)", "no limit at all: full is 100%")
    }

    func testNothingShownWhenNotCharging() {
        XCTAssertNil(ChargingDisplay.make(nil, level: 50, noChargeLimit: false, alertsOffered: false))
        let idle = R(false, nil, nil, nil, nil, nil, ChargeLabel(.notCharging), "Not charging.", false, false, 0, false, false, nil, nil, nil, nil,
                     false, nil, false, nil, false)
        XCTAssertNil(ChargingDisplay.make(idle, level: 50, noChargeLimit: false, alertsOffered: false))
    }

    func testOneReadingToFull() throws {
        let d = try XCTUnwrap(ChargingDisplay.make(result(minutesToFull: 296), level: 22, noChargeLimit: false, alertsOffered: false))
        XCTAssertFalse(d.two)
        XCTAssertEqual(d.readings[0].value, "≈ 4h 56m")
        XCTAssertEqual(d.readings[0].labels[0], "Time to full (est.)")
        XCTAssertEqual(d.watts, "104 W")
        XCTAssertEqual(d.pill, .charging)
        XCTAssertEqual(d.pillRungs, ["Charging"])
        XCTAssertNil(d.limit)
        XCTAssertEqual(d.shownIndex(preferred: ChargeTimeReadings.FULL), 0)
    }

    func testTwoReadingsBesideTheScootersLimit() throws {
        let estimate = result(minutesToFull: 131, minutesToLimit: 92, target: 80)
        let d = try XCTUnwrap(ChargingDisplay.make(estimate, level: 55, noChargeLimit: false, alertsOffered: false))
        XCTAssertTrue(d.two)
        XCTAssertEqual(d.limit, 80)
        XCTAssertEqual(d.pill, .limit)
        XCTAssertEqual(d.pillRungs, ["Charging · limit 80%"])
        XCTAssertEqual(d.readings[0].labels[0], "Time to 80%")
        XCTAssertEqual(d.readings[0].value, "≈ 1h 32m")
        XCTAssertEqual(d.readings[1].labels[0], "Time to 100%")
        XCTAssertEqual(d.readings[1].minutes, ChargingEstimate.minutesToFullBesideLimit(estimate, 55))
        XCTAssertEqual(d.shownIndex(preferred: ChargeTimeReadings.LIMIT), 0)
        XCTAssertEqual(d.shownIndex(preferred: ChargeTimeReadings.FULL), 1)
        // A model offered charge alerts has no native limit: one reading, named for 100%.
        let alerts = try XCTUnwrap(ChargingDisplay.make(estimate, level: 55, noChargeLimit: false, alertsOffered: true))
        XCTAssertFalse(alerts.two)
        XCTAssertEqual(alerts.readings[0].labels[0], "Time to full (est.)", "the one reading is named for 100% (oneReadingTarget)")
        XCTAssertEqual(alerts.readings[0].value, "≈ 2h 11m")
    }

    func testAnAlertCountdownIsTheSecondReading() throws {
        let estimate = result(minutesToFull: 150, target: nil)
        let alert = result(minutesToFull: 150, minutesToLimit: 87, target: 70)
        let d = try XCTUnwrap(ChargingDisplay.make(estimate, alert: alert, level: 50, noChargeLimit: true, alertsOffered: true))
        XCTAssertTrue(d.two)
        XCTAssertEqual(d.readings[0].labels[0], "Time to 70%")
        XCTAssertEqual(d.readings[0].minutes, ChargingEstimate.minutesToAlert(alert, estimate))
        XCTAssertNil(d.readings[0].status, "the alert face speaks no status")
        XCTAssertEqual(d.readings[1].labels[0], "Time to 100%")
        XCTAssertNil(d.limit, "an alert is no limit: no marker")
    }

    func testStatesInsteadOfATime() throws {
        let low = try XCTUnwrap(ChargingDisplay.make(result(minutesToFull: nil, label: ChargeLabel(.lowCurrent)), level: 99,
                                                     noChargeLimit: false, alertsOffered: false))
        XCTAssertEqual(low.readings[0].value, "—", "low current keeps the dash")
        XCTAssertEqual(low.readings[0].tag, "Low current")
        XCTAssertTrue(low.readings[0].muted)
        let held = try XCTUnwrap(ChargingDisplay.make(ChargingEstimate.estimating(result(minutesToFull: 60)), level: 40,
                                                      noChargeLimit: false, alertsOffered: false))
        XCTAssertEqual(held.readings[0].value, "Estimating time left")
        XCTAssertEqual(held.readings[0].valueRungs, ["Estimating time left", "Estimating"])
        XCTAssertNil(held.readings[0].tag)
        let none = try XCTUnwrap(ChargingDisplay.make(result(minutesToFull: nil, label: nil, watts: nil), level: nil,
                                                      noChargeLimit: false, alertsOffered: false))
        XCTAssertEqual(none.readings[0].value, "—")
        XCTAssertNil(none.watts)
        XCTAssertNil(none.level)
    }

    /// tests/l10n/ChargingPillStatusTest.java's cases.
    func testPillAsChargingPillStatus() {
        XCTAssertEqual(ChargingPillKind.of(hasLimit: false, slowed: false, cause: nil), .charging)
        XCTAssertEqual(ChargingPillKind.of(hasLimit: true, slowed: false, cause: nil), .limit)
        XCTAssertEqual(ChargingPillKind.of(hasLimit: true, slowed: true, cause: .hot), .hot)
        XCTAssertEqual(ChargingPillKind.of(hasLimit: false, slowed: true, cause: .cold), .cold)
        XCTAssertEqual(ChargingPillKind.of(hasLimit: false, slowed: true, cause: .plain), .slowed)
        XCTAssertEqual(ChargingPillKind.of(hasLimit: true, slowed: true, cause: nil), .slowed)
        XCTAssertEqual(ChargingPillKind.of(hasLimit: false, slowed: false, cause: .hot), .charging)
        XCTAssertEqual(ChargingPillKind.degrees(45, fahrenheit: true), 113)
        XCTAssertEqual(ChargingPillKind.degrees(11.7, fahrenheit: true), 53)
        XCTAssertEqual(ChargingPillKind.degrees(45.4, fahrenheit: false), 45)
        XCTAssertEqual(ChargingPillKind.degrees(45.5, fahrenheit: false), 46)
        XCTAssertEqual(ChargingPillKind.degrees(-0.4, fahrenheit: false), 0)
        XCTAssertEqual(ChargingPillKind.degrees(-17.9, fahrenheit: true), 0)
        XCTAssertEqual(ChargingPillKind.degrees(-5, fahrenheit: false), -5)
        XCTAssertEqual(ChargingPillKind.hot.rungs(batteryTempC: 45, normal: "x"),
                       ["Charging slowed · battery hot (45°)", "Slowed · battery hot 45°", "Battery hot · 45°"])
        XCTAssertEqual(ChargingPillKind.cold.rungs(batteryTempC: nil, normal: "x"),
                       ["Charging slowed · battery cold", "Slowed · battery cold", "Battery cold"])
        XCTAssertEqual(ChargingPillKind.slowed.rungs(batteryTempC: 20, normal: "x"), ["Charging slowed", "Slowed"])
        XCTAssertEqual(ChargingPillKind.limit.rungs(batteryTempC: 20, normal: "Charging · limit 80%"), ["Charging · limit 80%"])
        for kind in [ChargingPillKind.hot, .cold] {
            let rungs = kind.rungs(batteryTempC: 45, normal: "")
            for i in 1..<rungs.count { XCTAssertLessThan(rungs[i].count, rungs[i - 1].count, "\(kind): each rung is shorter") }
        }
    }

    /// #694 r1: voltage and current pair by their own frame time, the battery percent apart (Android's
    /// computedChargingEstimate). A battery frame whose percent is invalid (above 100, never stored) still shows Charging
    /// power, and the estimate waits for the percent rather than for paired readings.
    func testChargingPowerKeepsWithoutAPercent() {
        let t = Telemetry()
        var data = [UInt8](repeating: 0, count: 25)
        data[1] = 200 // an invalid percent: never stored
        data[2] = 0xF0; data[3] = 0xD2; data[4] = 0x00; data[5] = 0x00 // 54000 mV, little-endian
        data[6] = 0xD0; data[7] = 0x07; data[8] = 0x00; data[9] = 0x00 // 2000 mA
        data[12] = 1 // charging
        data[23] = 0x05; data[24] = 0x14 // 13.00 Ah, big-endian
        t.accept(cmd: 0x72, dataWithStatus: [0] + data, elapsedMs: 5_000)
        let f = ChargeFrames.frame(t, nowMs: 6_000, linkUp: true)
        XCTAssertNil(f.soc)
        XCTAssertEqual(f.volts, 54)
        XCTAssertEqual(f.amps, 2)
        XCTAssertEqual(f.frameMs, 5_000, "voltage and current pair without the percent")
        let estimator = ChargeEstimator(setup: .init(profile: "p", serial: "s", referenceProduct: -1, finishProduct: 0))
        estimator.observe(f)
        let shown = estimator.estimate(f).shown
        XCTAssertEqual(shown?.charging, true)
        XCTAssertEqual(shown?.inputWatts, 108, "Charging power stays")
        XCTAssertEqual(shown?.labelMsg?.key, .waitingBattery)
        // A voltage from a later frame without a current: the two no longer share a frame, so they don't pair.
        t.accept(cmd: 0x72, dataWithStatus: [0] + Array(data[0..<6]), elapsedMs: 7_000)
        let unpaired = ChargeFrames.frame(t, nowMs: 7_500, linkUp: true)
        XCTAssertEqual(unpaired.frameMs, 0)
        XCTAssertNil(estimator.estimate(unpaired).shown?.inputWatts)
    }

    func testFramesPairOneBatteryFrame() {
        let t = Telemetry()
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        scene.scooter.session = session
        session.linkReady()
        for _ in 0..<6 { clock.advance(1_000); scene.step() }
        clock.advance(100)
        let f = ChargeFrames.frame(session.telemetry, nowMs: clock.nowMs, linkUp: true)
        XCTAssertEqual(f.chargingState, 1)
        XCTAssertGreaterThan(f.frameMs, 0, "voltage and current from one frame: paired")
        XCTAssertEqual(f.limit, 80)
        XCTAssertEqual(f.ratedAh, 13)
        XCTAssertNotNil(f.temperatureC)
        XCTAssertTrue(f.linked)
        let down = ChargeFrames.frame(session.telemetry, nowMs: clock.nowMs, linkUp: false)
        XCTAssertNil(down.chargingState, "the link down: nothing is live")
        XCTAssertEqual(down.frameMs, 0)
        XCTAssertFalse(down.linked)
        let stale = ChargeFrames.frame(session.telemetry, nowMs: clock.nowMs + 60_000, linkUp: true)
        XCTAssertNil(stale.chargingState, "older than its freshness: not live")
        XCTAssertNil(ChargeFrames.frame(t, nowMs: 1_000, linkUp: true).soc)
    }
}
