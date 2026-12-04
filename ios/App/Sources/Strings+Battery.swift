// The Battery & charging page's words (Android's HubText, MainActivity's main_schedule_* and ScooterService's
// service_measure_*, service_done_*, service_missed_* and service_test_* keys), kept apart from Strings.swift so the
// other lanes' edits there don't meet these.

import Foundation
import VoltKit

extension L {
    // MARK: The page
    static var batteryTitle: String { TextCatalog.string("hub_subject_battery") }
    static var batterySectionCharging: String { TextCatalog.string("hub_battery_section_charging") }
    static var batteryModesTitle: String { TextCatalog.string("hub_page_battery_modes") }
    static var batteryEstimatesTitle: String { TextCatalog.string("hub_page_battery_estimates") }
    static var batteryNotCharging: String { TextCatalog.string("hub_battery_not_charging") }
    static func batteryChargingTo(_ limit: String) -> String { TextCatalog.string("hub_battery_charging_to", limit) }
    static func batteryLevelRange(_ level: String, _ range: String) -> String { TextCatalog.string("hub_battery_level_range", level, range) }
    static var healthCompact: String { TextCatalog.string("readings_battery_health_percent_compact") }
    static var packTemperatureCompact: String { TextCatalog.string("readings_temperature_c_compact") }
    static var on: String { TextCatalog.string("common_on") }
    static var off: String { TextCatalog.string("common_off") }
    static var ok: String { TextCatalog.string("common_ok") }
    static func labelValue(_ label: String, _ value: String) -> String { TextCatalog.string("main_label_value", label, value) }
    static func labelValueDetail(_ label: String, _ value: String, _ detail: String) -> String {
        TextCatalog.string("main_label_value_detail", label, value, detail)
    }

    // MARK: Scheduled charging
    static var scheduledCharging: String { TextCatalog.string("controls_feature_timed_charging") }
    static var chargeStartShort: String { TextCatalog.string("controls_feature_charge_start_short") }
    static var notScheduled: String { TextCatalog.string("main_row_not_scheduled") }
    static var nextStart: String { TextCatalog.string("main_edit_next_start") }
    static var nextStartHour: String { TextCatalog.string("main_edit_next_start_hour") }
    static var scheduleConnectYourScooter: String { TextCatalog.string("main_schedule_connect_your_scooter") }
    static var scheduleConnectTheScooter: String { TextCatalog.string("main_schedule_connect_the_scooter") }
    static var scheduleSelectScooter: String { TextCatalog.string("main_schedule_select_scooter") }
    static var scheduleScooterChanged: String { TextCatalog.string("main_schedule_scooter_changed") }
    static var scheduleWaitScooterChange: String { TextCatalog.string("main_schedule_wait_scooter_change") }
    static var scheduleSavedNext: String { TextCatalog.string("main_schedule_saved_next") }
    static var scheduleOff: String { TextCatalog.string("main_schedule_schedule_off") }
    static var connectChargerFirst: String { TextCatalog.string("common_connect_charger_first") }

    // MARK: Charge done by
    static var doneBy: String { TextCatalog.string("main_schedule_done_by") }
    static var doneByTime: String { TextCatalog.string("main_schedule_done_by_time") }
    static var doneByEnable: String { TextCatalog.string("hub_done_by_enable") }
    static var doneByFinish: String { TextCatalog.string("hub_done_by_finish") }
    static func measuringValue(_ minutes: Int) -> String { TextCatalog.string("main_schedule_measuring_value", String(minutes)) }
    static var measureTitle: String { TextCatalog.string("main_schedule_measure_title") }
    /// iPhone wording: no notification yet, so the result waits on this page (Android's main_schedule_measure_body*).
    static var measureBody: String { TextCatalog.string("ios_schedule_measure_body") }
    static var measureBodyForeground: String { TextCatalog.string("ios_schedule_measure_body_foreground") }
    static var measureFirst: String { TextCatalog.string("main_schedule_measure_first") }
    static var scheduleNow: String { TextCatalog.string("main_schedule_schedule_now") }
    static func measuringToast(_ minutes: Int) -> String { TextCatalog.string("main_schedule_measuring_toast", String(minutes)) }
    static var measuringTitle: String { TextCatalog.string("main_schedule_measuring_title") }
    static func measuringBody(_ minutes: Int) -> String { TextCatalog.string("main_schedule_measuring_body", String(minutes)) }
    static var keepMeasuring: String { TextCatalog.string("main_schedule_keep_measuring") }
    static var stopMeasuring: String { TextCatalog.string("main_schedule_stop_measuring") }
    static var settingSchedule: String { TextCatalog.string("main_schedule_setting_schedule") }

    // MARK: The measuring window's end (ScooterService.chargeDoneNotice)
    static func doneStartSent(_ start: String) -> String { TextCatalog.string("service_done_start_sent", start) }
    static func doneSafeToDisconnect(_ text: String) -> String { TextCatalog.string("service_done_safe_to_disconnect", text) }
    static func doneToastSet(_ text: String) -> String { TextCatalog.string("service_done_toast_set", text) }
    static func doneToastNotSet(_ text: String) -> String { TextCatalog.string("service_done_toast_not_set", text) }
    static func measureMeasured(_ start: String, _ doneBy: String) -> String { TextCatalog.string("service_measure_measured", start, doneBy) }
    static func measurePlanned(_ start: String, _ doneBy: String) -> String { TextCatalog.string("service_measure_planned", start, doneBy) }
    static var measureOff: String { TextCatalog.string("service_measure_off") }
    static func measureResult(_ words: String) -> String { TextCatalog.string("service_measure_result", words) }
    static func measureNotSet(_ reason: ChargeMeasureWindow.Reason?) -> String {
        TextCatalog.string("service_measure_not_set", reason.map { TextCatalog.string($0.rawValue) } ?? "")
    }
    static var measureClosed: String { TextCatalog.string("service_measure_closed") }
    /// The context's estimate reason is an English id (ChargeScheduleText shows it in the current language).
    static var chargerDetectionEnglish: String { TextCatalog.render("service_charger_detection", language: "en") }

    // MARK: Charger for estimates
    static var chargerRow: String { TextCatalog.string("main_row_charger") }
    static var chargerAutomatic: String { TextCatalog.string("main_row_automatic") }
    static var chargerAuto: String { TextCatalog.string("main_charger_auto") }
    static func chargerAutoFamily(_ family: String) -> String { TextCatalog.string("main_row_auto_family", family) }
    static var chargerStock: String { TextCatalog.string("main_row_stock") }
    static var chargerHighSpeed: String { TextCatalog.string("main_row_high_speed") }
    static var chargerDetected: String { TextCatalog.string("main_row_detected") }
    /// The Charger row while a recording the owner labelled records (MainActivity's chargerLine sub-lines).
    static var chargerRecordingLabel: String { TextCatalog.string("main_row_recording_label") }
    static var chargerStopRecording: String { TextCatalog.string("main_row_stop_recording") }
    static var chargerIntro: String { TextCatalog.string("main_charger_intro") }
    static var chargerNote: String { TextCatalog.string("main_charger_note") }

    // MARK: A missed start (ScooterService.missedStartTitle, missedStartText in the app)
    static var turnOffSchedule: String { TextCatalog.string("main_schedule_turn_off_schedule") }
    static func missedTitle(_ m: ChargeScheduleController.Missed) -> String {
        TextCatalog.string(m.doneBy ? "service_missed_title_done_by" : "service_missed_title_schedule")
    }
    static func missedText(_ m: ChargeScheduleController.Missed, zone: TimeZone) -> String {
        let key = m.doneBy ? (m.test ? "service_missed_done_by_test_dialog" : "service_missed_done_by_dialog")
            : (m.test ? "service_missed_test_dialog" : "service_missed_set_dialog")
        return TextCatalog.string(key, clock(m.startWallMs, zone: zone), String(m.soc), String(m.armedSoc))
    }

    // MARK: The schedule test
    static var testRow: String { TextCatalog.string("main_schedule_test_row") }
    static var testTitle: String { TextCatalog.string("main_schedule_test_title") }
    static var testIntro: String { TextCatalog.string("main_schedule_test_intro") }
    static var waitMeasuring: String { TextCatalog.string("service_wait_measuring") }
    static var startTest: String { TextCatalog.string("main_schedule_start_test") }
    static var testingTitle: String { TextCatalog.string("main_schedule_testing_title") }
    static func testBody(_ start: String) -> String { TextCatalog.string("main_schedule_test_body", start) }
    static var keepTesting: String { TextCatalog.string("main_schedule_keep_testing") }
    static var cancelTest: String { TextCatalog.string("main_schedule_cancel_test") }
    static func lastTestLabel(_ outcome: ChargeScheduleTest.Outcome) -> String? {
        let key: String
        switch outcome {
        case .passed: key = "main_schedule_result_passed"
        case .resumedEarly: key = "main_schedule_result_ahead"
        case .resumedLate: key = "main_schedule_result_behind"
        case .noPause: key = "main_schedule_result_no_pause"
        case .noResume: key = "main_schedule_result_no_resume"
        case .limitReached: key = "main_schedule_result_limit"
        case .cancelled: key = "main_schedule_result_cancelled"
        case .interrupted: key = "main_schedule_result_interrupted"
        case .notStarted: key = "main_schedule_result_not_started"
        case .none, .running: return nil
        }
        return TextCatalog.string(key)
    }
    /// ScooterService.scheduleTestStatus: a running test's phase.
    static func testStatus(_ phase: ChargeScheduleTest.Phase, leftMs: Int64) -> String {
        switch phase {
        case .arming: return TextCatalog.string("service_test_arming")
        case .pausing: return TextCatalog.string("service_test_pausing")
        case .ending: return TextCatalog.string("service_test_ending")
        case .waiting:
            guard leftMs > 0 else { return TextCatalog.string("service_test_waiting") }
            let seconds = (leftMs + 999) / 1000
            return TextCatalog.string("service_test_resumes_in", String(seconds / 60), String(format: "%02d", Int(seconds % 60)))
        }
    }
    /// ScooterService.scheduleTestTitle.
    static func testResultTitle(_ r: ChargeScheduleController.TestResult) -> String {
        switch r.outcome {
        case .passed: return TextCatalog.string("service_test_title_passed")
        case .resumedEarly: return TextCatalog.string("service_test_title_early")
        case .resumedLate: return TextCatalog.string("service_test_title_late")
        case .noPause: return TextCatalog.string("service_test_title_no_pause")
        case .noResume: return TextCatalog.string("service_test_title_no_resume")
        case .interrupted: return TextCatalog.string("service_test_title_interrupted")
        case .cancelled: return TextCatalog.string("service_test_title_cancelled")
        default: return TextCatalog.string("service_test_title_failed")
        }
    }
    /// ScooterService.scheduleTestText.
    static func testResultText(_ r: ChargeScheduleController.TestResult) -> String {
        let seconds = abs(r.offsetSeconds ?? 0)
        let minutes = max(1, Int((Double(seconds) / 60).rounded()))
        let about = TextCatalog.plural("service_test_about", minutes, minutes)
        let setClock = TextCatalog.string("service_test_set_clock")
        var text: String
        switch r.outcome {
        case .passed:
            if seconds == 0 { text = TextCatalog.string("service_test_passed_on_time") }
            else {
                let key = (r.offsetSeconds ?? 0) < 0 ? "service_test_passed_before_count" : "service_test_passed_after_count"
                text = TextCatalog.plural(key, seconds, String(seconds))
            }
        case .resumedEarly: text = TextCatalog.string("service_test_early", about, about, setClock)
        case .resumedLate: text = TextCatalog.string("service_test_late", about, about, setClock)
        case .noPause: text = TextCatalog.string("service_test_no_pause", setClock)
        case .noResume: text = TextCatalog.string("service_test_no_resume", setClock)
        case .limitReached: text = TextCatalog.string("service_test_limit")
        case .interrupted: return TextCatalog.string("service_test_interrupted")
        case .cancelled: text = ""
        default:
            text = r.failure.map { TextCatalog.string("service_test_not_started_reason", ChargeScheduleText.shown($0) ?? $0) }
                ?? TextCatalog.string("service_test_not_started")
        }
        if !r.scheduleOff { text += TextCatalog.string("service_test_off_unconfirmed") }
        else if let cleanup = r.cleanup { text += TextCatalog.string("service_test_cleanup", ChargeScheduleText.shown(cleanup) ?? cleanup) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Times

    /// A wall time as Volt shows clock times (DisplayTime.clock: Settings' Time format and language, as Home's last seen).
    static func clock(_ wallMs: Int64, zone: TimeZone = .current) -> String {
        DisplayTime.clock(wallMs: wallMs, use24Hour: AppSettingsState.use24Hour, zone: zone, locale: AppSettingsState.displayLocale)
    }
}
