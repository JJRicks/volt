// The riding screen's pure pieces: what each reading shows (RidingShownFormat, RidingScreen.shown's port) over a
// scripted stream with holes, staleness and a gap, and the phone's one owner (RidingPhone) on every way out.
import Foundation
import XCTest
@testable import VoltKit

final class RidingScreenLogicTests: XCTestCase {
    private func context(_ now: Int64, units: String = "mi", tenths: Bool = true, simulating: Bool = false) -> RidingShownContext {
        RidingShownContext(nowMs: now, units: units, tenthsOn: tenths, simulating: simulating, temperatureUnit: nil,
                           driveMode: "Sport", clock: "9:41 PM")
    }

    func testMissingReadingsShowTheDashNeverAZero() {
        let session = RidingSession(profileId: "p", scale: nil, nowMs: 0)
        for content in [RidingLayout.SPEED, RidingLayout.BATTERY, RidingLayout.POWER, RidingLayout.VOLTAGE, RidingLayout.CURRENT,
                        RidingLayout.ODOMETER, RidingLayout.BATTERY_TEMPERATURE, RidingLayout.TRIP, RidingLayout.AVERAGE_SPEED,
                        RidingLayout.MAX_SPEED, RidingLayout.EFFICIENCY, RidingLayout.RANGE_SCOOTER, RidingLayout.GPS_ACCURACY] {
            let s = RidingShownFormat.shown(content, session: session, context(500))
            XCTAssertEqual(s.main, "—", content)
            XCTAssert(s.missing && s.dimmed && s.spoken == nil, content)
            XCTAssertFalse(s.text.contains("0") && content != RidingLayout.SPEED, "\(content): \(s.text)")
            XCTAssert(s.spokenReading.hasSuffix("no reading"), s.spokenReading)
        }
    }

    func testSpeedTenthsStaleAndGone() {
        let session = RidingSession(profileId: "p", scale: nil, nowMs: 0)
        session.values.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        session.values.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 1000)   // 18.0197 mph
        var s = RidingShownFormat.shown(RidingLayout.SPEED, session: session, context(1200))
        XCTAssertEqual(s.main + s.fraction, "18.0")
        XCTAssertEqual(s.suffix, "mph")
        XCTAssertEqual(s.spoken, "18.0 mph")
        XCTAssertFalse(s.dimmed)
        // km/h with tenths off: a whole number, never a tenth it didn't receive.
        s = RidingShownFormat.shown(RidingLayout.SPEED, session: session, context(1200, units: "km", tenths: false))
        XCTAssertEqual(s.main + s.fraction, "29")
        // Older than three intervals: the last value, dimmed (stale), not frozen bright.
        s = RidingShownFormat.shown(RidingLayout.SPEED, session: session, context(4500))
        XCTAssert(s.dimmed && s.main == "18")
        // After six seconds: gone, the dash.
        s = RidingShownFormat.shown(RidingLayout.SPEED, session: session, context(7100))
        XCTAssert(s.missing)
    }

    func testBatteryBandsTimesAndPower() {
        let session = RidingSession(profileId: "p", scale: nil, nowMs: 0)
        session.values.sample(RidingValues.BATTERY_KEY, 22, 0x91, 100)
        var s = RidingShownFormat.shown(RidingLayout.BATTERY, session: session, context(200))
        XCTAssertEqual(s.text, "22%")
        XCTAssertEqual(s.tone, .orange)
        session.values.sample(RidingValues.BATTERY_KEY, 9, 0x91, 300)
        s = RidingShownFormat.shown(RidingLayout.BATTERY, session: session, context(400))
        XCTAssertEqual(s.tone, .danger)
        s = RidingShownFormat.shown(RidingLayout.RIDE_TIME, session: session, context(3_725_000))
        XCTAssertEqual(s.main, "1:02:05")
        s = RidingShownFormat.shown(RidingLayout.RIDE_TIME, session: session, context(65_000))
        XCTAssertEqual(s.main, "1:05")
        XCTAssertEqual(RidingShownFormat.shown(RidingLayout.RECORDING_TIME, session: session, context(65_000)).main, "—")
        session.values.sample("power_w", -240, 0x90, 1000)
        s = RidingShownFormat.shown(RidingLayout.POWER, session: session, context(1100))
        XCTAssertEqual(s.text, "-240 W")
        XCTAssertEqual(s.tone, .ok)
        XCTAssertEqual(RidingShownFormat.shown(RidingLayout.CLOCK, session: session, context(0)).main, "9:41 PM")
        XCTAssertEqual(RidingShownFormat.shown(RidingLayout.DRIVE_MODE, session: session, context(0)).main, "Sport")
    }

    // MARK: the phone's one owner

    final class Phone: RidingPhoneControls, RidingPhoneMemory {
        var brightness = 0.42
        var idle: [Bool] = []
        var holds: [Bool] = []
        var savedBrightness: Double?
        func setIdleTimerDisabled(_ disabled: Bool) { idle.append(disabled) }
        func holdOrientation(_ hold: Bool) { holds.append(hold) }
    }

    private func owner(_ phone: Phone) -> RidingPhone {
        let owner = RidingPhone()
        owner.attach(phone, memory: phone)
        owner.enter()
        owner.want(level: 0.9, awake: true, holdOrientation: true)
        XCTAssertEqual(phone.brightness, 0.9)
        XCTAssertEqual(phone.idle.last, true)
        XCTAssertEqual(phone.holds.last, true)
        XCTAssertEqual(phone.savedBrightness, 0.42, "kept across a crash")
        return owner
    }

    func testLeavingPutsThePhoneBack() {
        let phone = Phone()
        let o = owner(phone)
        o.leave()
        XCTAssertEqual(phone.brightness, 0.42)
        XCTAssertEqual(phone.idle.last, false)
        XCTAssertEqual(phone.holds.last, false)
        XCTAssertNil(phone.savedBrightness)
    }

    func testBackgroundRestoresAndReturnSetsAgain() {
        let phone = Phone()
        let o = owner(phone)
        o.setForeground(false)
        XCTAssertEqual(phone.brightness, 0.42)
        XCTAssertEqual(phone.idle.last, false)
        phone.brightness = 0.3   // the rider changed it in Control Centre while away
        o.setForeground(true)
        XCTAssertEqual(phone.brightness, 0.9, "set again on return")
        o.leave()
        XCTAssertEqual(phone.brightness, 0.3, "and the phone's own, as it was at return, comes back")
    }

    func testPhoneModeChangesNothingAndARebuildKeepsOneOriginal() {
        let phone = Phone()
        let o = RidingPhone()
        o.attach(phone, memory: phone)
        o.enter()
        o.want(level: nil, awake: true, holdOrientation: false)
        XCTAssertEqual(phone.brightness, 0.42)
        XCTAssertNil(phone.savedBrightness)
        o.want(level: 0.7, awake: true, holdOrientation: false)
        o.enter()   // a rebuilt scene
        o.want(level: 0.8, awake: true, holdOrientation: false)
        o.leave()
        XCTAssertEqual(phone.brightness, 0.42, "the first original, never a riding level")
    }

    func testACrashRelaunchPutsTheBrightnessBack() {
        let phone = Phone()
        _ = owner(phone)
        // The process ends inside riding mode; the next launch attaches a new owner to the same phone.
        let next = RidingPhone()
        next.attach(phone, memory: phone)
        XCTAssertEqual(phone.brightness, 0.42)
        XCTAssertNil(phone.savedBrightness)
    }
}
