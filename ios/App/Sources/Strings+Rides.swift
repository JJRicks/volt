// The ride screens' words: the catalog under Android's keys (RidesScreen, RecordingPill, ShortRideUndoBar, RideTotalsView,
// MoreScreen's ride switches, HubText), plus one iPhone-only key (the loading progress line).

import Foundation
import VoltKit

extension L {
    // MARK: the Ride page
    static var ridePage: String { TextCatalog.string("hub_subject_ride") }
    static var recentRides: String { TextCatalog.string("hub_ride_recent") }
    static var recordRide: String { TextCatalog.string("home_qa_record") }
    static var recordRideShort: String { TextCatalog.string("home_qa_record_short") }
    static var rideRecordingState: String { TextCatalog.string("home_qa_recording") }
    static var rideSimulatingExit: String { TextCatalog.string("rides_simulating_exit") }
    static var rideSimulatingExitSpoken: String { TextCatalog.string("rides_simulating_exit_description") }
    static var rideConnectToRecord: String { TextCatalog.string("rides_connect_to_record") }

    // MARK: the live card
    static func rideLiveTitle(_ name: String) -> String { TextCatalog.string("rides_live_title", name) }
    static func rideLiveTitleAttention(_ name: String) -> String { TextCatalog.string("rides_live_title_attention", name) }
    static var rideLiveDisconnected: String { TextCatalog.string("rides_live_disconnected") }
    static var rideLivePowerNow: String { TextCatalog.string("rides_live_power_now") }
    static var rideWattHour: String { TextCatalog.string("units_watt_hour") }
    static var rideLiveBattery: String { TextCatalog.string("rides_live_battery") }
    static var rideEnd: String { TextCatalog.string("rides_end") }
    static var rideEndSpoken: String { TextCatalog.string("rides_end_description") }
    static var rideRetrySave: String { TextCatalog.string("rides_retry_save") }
    static var rideReconnect: String { TextCatalog.string("rides_reconnect") }
    static var rideReconnectSpoken: String { TextCatalog.string("rides_reconnect_description") }
    static func rideGaps(_ n: Int) -> String { n == 1 ? TextCatalog.string("rides_gap_one") : TextCatalog.plural("rides_gaps", n, n) }
    static var rideRecoveredGap: String { TextCatalog.string("rides_recovered_gap") }
    static func rideCoverage(_ percent: String) -> String { TextCatalog.string("rides_coverage", percent) }
    static func rideCoverageSpoken(_ percent: String, _ observed: String, _ elapsed: String) -> String {
        TextCatalog.string("rides_coverage_description", percent, observed, elapsed)
    }
    static func rideElapsedSpoken(_ duration: String) -> String { TextCatalog.string("rides_elapsed_description", duration) }
    static var rideNotMeasured: String { TextCatalog.string("rides_not_measured") }
    static var rideDefaultName: String { TextCatalog.string("rides_default_name") }
    static var unitKm: String { TextCatalog.string("units_km") }
    static var unitMi: String { TextCatalog.string("units_mi") }
    static func percentText(_ number: String) -> String { TextCatalog.string("fmt_percent", number) }
    static func rideStarted(_ clock: String) -> String { TextCatalog.string("hub_recording_started", clock) }

    // MARK: messages (Android's toasts)
    static var rideExitSimulation: String { TextCatalog.string("rides_toast_exit_simulation") }
    static var rideStorageUnavailableToast: String { TextCatalog.string("rides_toast_storage_unavailable") }
    static var rideConnectFirst: String { TextCatalog.string("rides_toast_connect_first") }
    static var rideCouldNotStop: String { TextCatalog.string("rides_toast_could_not_stop") }
    static var rideSaveFailed: String { TextCatalog.string("hub_recording_save_failed") }
    static var ridePausedStorage: String { TextCatalog.string("hub_recording_paused_storage") }
    static var serviceStarting: String { TextCatalog.string("more_service_starting") }
    static var ridePausedStorageShort: String { TextCatalog.string("hub_recording_paused_storage_short") }
    static var rideSaveFailedShort: String { TextCatalog.string("hub_recording_save_failed_short") }
    /// HubText.recordingPaused: the head row's words while saving is paused, full or short; nil while it saves. Rendered
    /// when read, so a language change while paused shows the new language.
    static func ridePaused(_ pause: RideController.Pause, full: Bool) -> String? {
        switch pause {
        case .none: return nil
        case .storageFull: return full ? ridePausedStorage : ridePausedStorageShort
        case .saveFailed: return full ? rideSaveFailed : rideSaveFailedShort
        }
    }
    static var rideSavedAuto: String { TextCatalog.string("service_ride_saved_auto") }
    static var rideNotSavedShort: String { TextCatalog.string("service_ride_not_saved_short") }
    static var stopRecordingFirst: String { TextCatalog.string("service_stop_recording_first") }
    static var undo: String { TextCatalog.string("dashboard_undo") }

    // MARK: recent rides
    static var ridesLoading: String { TextCatalog.string("rides_history_loading") }
    /// iPhone-only (ios/Text/strings_ios.xml): the loader's count under the placeholder rows.
    static func ridesLoadingProgress(_ read: Int, _ total: Int) -> String {
        TextCatalog.string("ios_rides_loading_progress", String(read), String(total))
    }
    static var ridesUnreadable: String { TextCatalog.string("rides_history_unreadable") }
    static var rideStorageUnavailable: String { TextCatalog.string("rides_storage_unavailable") }
    static var noRidesYet: String { TextCatalog.string("rides_no_rides_yet") }
    static func ridesCount(_ n: Int) -> String { n == 0 ? TextCatalog.string("rides_history_none") : TextCatalog.plural("rides_history_count", n, n) }
    static func rideRowSpoken(_ words: String) -> String { TextCatalog.string("rides_history_row", words) }

    // MARK: totals (RideTotalsView)
    static var rideTotalsTitle: String { TextCatalog.string("rides_totals_title") }
    static func rideTotalsLabel(_ period: Int, short: Bool = false) -> String {
        switch period {
        case RideTotals.today: return TextCatalog.string("rides_totals_today")
        case RideTotals.threeDays: return TextCatalog.string("rides_totals_three_days")
        case RideTotals.week: return TextCatalog.string(short ? "rides_totals_week_short" : "rides_totals_week")
        default: return TextCatalog.string(short ? "rides_totals_month_short" : "rides_totals_month")
        }
    }
    static func rideTotalsRides(_ n: Int) -> String { TextCatalog.plural("rides_totals_rides", n, n) }
    static var rideTotalsNone: String { TextCatalog.string("rides_totals_none") }
    static func rideTotalsDetail(_ count: String, _ time: String) -> String { TextCatalog.string("rides_totals_detail", count, time) }
    static var rideTotalsDistanceNone: String { TextCatalog.string("rides_totals_distance_none") }
    static func rideTotalsDistancePartial(_ d: String) -> String { TextCatalog.string("rides_totals_distance_partial", d) }
    static func rideTotalsSpoken(_ label: String, _ d: String, _ count: String, _ time: String) -> String {
        TextCatalog.string("rides_totals_description", label, d, count, time)
    }
    static func rideTotalsSpokenNone(_ label: String) -> String { TextCatalog.string("rides_totals_description_none", label) }
    static func rideTotalsSpokenUnmeasured(_ label: String, _ count: String, _ time: String) -> String {
        TextCatalog.string("rides_totals_description_unmeasured", label, count, time)
    }
    static func rideTotalsSpokenPartial(_ label: String, _ d: String, _ count: String, _ time: String) -> String {
        TextCatalog.string("rides_totals_description_partial", label, d, count, time)
    }
    /// HubText.justBackRideTimeValue: "45s", "20m", "1h 02m".
    static func rideTime(_ ms: Int64) -> String {
        let seconds = max(0, ms) / 1000
        if seconds < 60 { return TextCatalog.string("hub_just_back_time_seconds", String(seconds)) }
        let minutes = seconds / 60
        if minutes < 60 { return TextCatalog.string("hub_just_back_time_minutes", String(minutes)) }
        let rest = minutes % 60
        return TextCatalog.string("hub_just_back_time_hours", String(minutes / 60), (rest < 10 ? "0" : "") + String(rest))
    }

    /// HubText.justBackRideTimeSpoken: "45 seconds", "20 minutes", "1 hour", "1 hour 2 minutes".
    static func rideTimeSpoken(_ ms: Int64) -> String {
        let seconds = Int(max(0, ms) / 1000)
        if seconds < 60 { return TextCatalog.plural("hub_just_back_time_spoken_seconds", seconds, seconds) }
        let minutes = seconds / 60
        if minutes < 60 { return TextCatalog.plural("hub_just_back_time_spoken_minutes", minutes, minutes) }
        let hours = minutes / 60, rest = minutes % 60
        let spokenHours = TextCatalog.plural("hub_just_back_time_spoken_hours", hours, hours)
        if rest == 0 { return spokenHours }
        let spokenRest = TextCatalog.plural("hub_just_back_time_spoken_minutes", rest, rest)
        return TextCatalog.string("hub_just_back_time_spoken_hours_minutes", spokenHours, spokenRest)
    }

    // MARK: the ride switches (MoreScreen, Connection & recording)
    static var rideAutoStop: String { TextCatalog.string("more_prefs_auto_stop") }
    static var rideAutoStopSub: String { TextCatalog.string("more_prefs_auto_stop_sub") }
    static var rideAutoRecord: String { TextCatalog.string("more_prefs_auto_record") }
    static var rideAutoRecordSub: String { TextCatalog.string("more_prefs_auto_record_sub") }
}

extension L {
    // MARK: Home's recording moment (RecordingView, HubText)
    static var rideMomentTrip: String { TextCatalog.string("riding_label_trip") }
    static var rideMomentBattery: String { TextCatalog.string("hub_just_back_battery") }
    static var rideScooterOff: String { TextCatalog.string("ble_status_scooter_off") }
    static var rideReconnecting: String { TextCatalog.string("riding_status_reconnecting") }
    static var rideNotConnected: String { TextCatalog.string("riding_status_not_connected_seen_compact") }
    /// HubText.recordingSpoken: the time said in minutes, the problem, each reading, then "Opens the Ride page."
    static func rideMomentSpoken(_ elapsedMs: Int64, problem: String?, readings: [(String, String)]) -> String {
        let minutes = Int(max(0, elapsedMs) / 60_000)
        var text = minutes < 1 ? TextCatalog.string("hub_recording_spoken_under_minute")
            : TextCatalog.plural("riding_status_recording_spoken_minutes", minutes, minutes)
        if let problem { text = TextCatalog.string("riding_reading_spoken", text, problem) }
        for (name, value) in readings where !value.isEmpty {
            text = TextCatalog.string("hub_recording_spoken_next", text, TextCatalog.string("riding_reading_spoken", name, value))
        }
        return TextCatalog.string("hub_recording_description", text)
    }
}
