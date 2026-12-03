// OngoingNotice against ScooterService.notification()'s rules, as a table: each row is one set of holds and the title,
// text, clock, bar and action Android's builder gives for it (ScooterService.java, notification(), Dec 2 2026). No pure
// Java class drives the notice (it is built inside the service), so the cases are written from the Java line by line.
import XCTest
@testable import VoltKit

final class OngoingNoticeTests: XCTestCase {
    private func t(_ key: String) -> String { TextCatalog.string(key) }
    private func t(_ key: String, _ a: String) -> String { TextCatalog.string(key, a) }
    private func t(_ key: String, _ a: String, _ b: String) -> String { TextCatalog.string(key, a, b) }

    private func facts(_ change: (inout OngoingNotice.Facts) -> Void) -> OngoingNotice.Facts {
        var f = OngoingNotice.Facts(); change(&f); return f
    }

    func testEachHoldAlone() {
        // A ride recording: "Ride recording is active", the distance beside a running clock, Stop recording.
        var c = OngoingNotice.content(facts { $0.recording = true; $0.linked = true; $0.rideDistanceKm = 12.0; $0.rideStartWallMs = 1_000 })
        XCTAssertEqual(c.kind, .rideActive)
        XCTAssertEqual(c.title, t("service_notice_ride_active"))
        XCTAssertEqual(c.text, "7.5 mi")
        XCTAssertEqual(c.clockStartWallMs, 1_000)
        XCTAssertEqual(c.action, .stopRecording)
        XCTAssertEqual(c.actionLabel, t("service_action_stop_recording"))
        XCTAssertFalse(c.progressIndeterminate)
        // Its distance in km and both units.
        XCTAssertEqual(OngoingNotice.content(facts { $0.recording = true; $0.rideDistanceKm = 12.04; $0.units = "km" }).text, "12.0 km")
        XCTAssertEqual(OngoingNotice.content(facts { $0.recording = true; $0.rideDistanceKm = 12.0; $0.units = "dual" }).text, "7.5 mi / 12.0 km")
        // Needs attention: the problem's words, no clock (the ride isn't shown), still Stop recording.
        c = OngoingNotice.content(facts { $0.recording = true; $0.recordingError = "Storage is full"; $0.rideStartWallMs = 1_000 })
        XCTAssertEqual(c.kind, .rideAttention)
        XCTAssertEqual(c.title, t("service_notice_ride_attention"))
        XCTAssertEqual(c.text, "Storage is full")
        XCTAssertNil(c.clockStartWallMs)
        XCTAssertEqual(c.action, .stopRecording)
        // Saving: the bar, no text, no button.
        c = OngoingNotice.content(facts { $0.recording = true; $0.phoneSaving = true })
        XCTAssertEqual(c.kind, .savingRide)
        XCTAssertEqual(c.title, t("service_notice_saving_ride"))
        XCTAssertNil(c.text)
        XCTAssertTrue(c.progressIndeterminate)
        XCTAssertNil(c.actionLabel)
        // Measuring: minutes left and Schedule now; while arming, the arming line and no button.
        c = OngoingNotice.content(facts { $0.measureActive = true; $0.measureMinutesLeft = 7; $0.linked = true })
        XCTAssertEqual(c.kind, .measuring)
        XCTAssertEqual(c.title, t("service_notice_measuring"))
        XCTAssertEqual(c.text, t("service_notice_measuring_text", "7"))
        XCTAssertEqual(c.action, .scheduleChargeNow)
        XCTAssertEqual(c.actionLabel, t("service_action_schedule_now"))
        c = OngoingNotice.content(facts { $0.measureActive = true; $0.measureArming = true })
        XCTAssertEqual(c.text, t("service_test_arming"))
        XCTAssertNil(c.actionLabel)
        // A schedule test: its phase, Cancel test; while ending, no button.
        c = OngoingNotice.content(facts { $0.testStatus = "Resumes in 2:05"; $0.linked = true })
        XCTAssertEqual(c.kind, .testing)
        XCTAssertEqual(c.text, t("service_notice_testing_text", "Resumes in 2:05"))
        XCTAssertEqual(c.action, .cancelScheduleTest)
        XCTAssertEqual(c.actionLabel, t("service_action_cancel_test"))
        XCTAssertNil(OngoingNotice.content(facts { $0.testStatus = "Ending"; $0.testEnding = true }).actionLabel)
        // Connected: name and live battery; the name alone without one; "Scooter" without a name; Disconnect.
        c = OngoingNotice.content(facts { $0.linked = true; $0.scooterName = "UT5 MAX"; $0.battery = 81.6 })
        XCTAssertEqual(c.kind, .connected)
        XCTAssertEqual(c.title, t("service_notice_connected"))
        XCTAssertEqual(c.text, t("service_notice_scooter_battery", "UT5 MAX", "82"))
        XCTAssertEqual(c.action, .disconnect)
        XCTAssertEqual(c.actionLabel, t("service_action_disconnect"))
        XCTAssertEqual(OngoingNotice.content(facts { $0.linked = true; $0.scooterName = "UT5 MAX" }).text, "UT5 MAX")
        XCTAssertEqual(OngoingNotice.content(facts { $0.linked = true }).text, t("service_notice_scooter"))
        // Switched off but answering, and not linked at all.
        XCTAssertEqual(OngoingNotice.content(facts { $0.scooterOffShown = true; $0.linked = true }).title, t("ble_status_scooter_off"))
        c = OngoingNotice.content(facts { $0.displayMessage = "Reconnecting…" })
        XCTAssertEqual(c.kind, .idle)
        XCTAssertEqual(c.title, t("app_name"))
        XCTAssertEqual(c.text, "Reconnecting…")
    }

    func testAndroidsOrderWhenSeveralHoldsAreActive() {
        // A recording outranks measuring (measuring = ... && !isRecording()) and a test (testStatus null while recording).
        var c = OngoingNotice.content(facts { $0.recording = true; $0.measureActive = true; $0.testStatus = "Waiting"; $0.linked = true })
        XCTAssertEqual(c.kind, .rideActive)
        XCTAssertEqual(c.action, .stopRecording)
        // Measuring outranks a test (testStatus is null while measuring) and the connection.
        c = OngoingNotice.content(facts { $0.measureActive = true; $0.testStatus = "Waiting"; $0.linked = true })
        XCTAssertEqual(c.kind, .measuring)
        // A test outranks a charge recording (its Cancel matters more).
        c = OngoingNotice.content(facts { $0.testStatus = "Waiting"; $0.chargeRecording = true })
        XCTAssertEqual(c.kind, .testing)
        // Saving outranks the ride it saves; the sensor warning replaces a recording's words.
        XCTAssertEqual(OngoingNotice.content(facts { $0.phoneSaving = true; $0.recording = true; $0.measureActive = true }).kind, .savingRide)
        c = OngoingNotice.content(facts { $0.recording = true; $0.sensorWarning = true })
        XCTAssertEqual(c.kind, .sensorsAttention)
        XCTAssertEqual(c.text, t("service_notice_sensors_not_saving"))
        XCTAssertEqual(c.action, .stopRecording)
        // The alarm ranks below every recording, measure and test; the watch below measuring and testing only.
        XCTAssertEqual(OngoingNotice.content(facts { $0.alarming = true; $0.recording = true }).kind, .rideActive)
        XCTAssertEqual(OngoingNotice.content(facts { $0.alarming = true; $0.linked = true; $0.alarmTitle = "a" }).kind, .alarm)
        XCTAssertEqual(OngoingNotice.content(facts { $0.watching = true; $0.recording = true; $0.watchTitle = "w" }).kind, .watching)
        XCTAssertEqual(OngoingNotice.content(facts { $0.watching = true; $0.measureActive = true }).kind, .measuring)
    }
}
