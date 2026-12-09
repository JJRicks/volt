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
    static var rideFinishing: String { TextCatalog.string("service_ride_finishing") }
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
    static var waitRideSaving: String { TextCatalog.string("service_wait_ride_saving") }
    static var undo: String { TextCatalog.string("dashboard_undo") }

    // MARK: recent rides
    static var ridesLoading: String { TextCatalog.string("rides_history_loading") }
    /// The loader's count under the placeholder rows: Android's rides_loading_progress (#969), its digits as
    /// Fmt.integer writes them.
    static func ridesLoadingProgress(_ read: Int, _ total: Int) -> String {
        TextCatalog.string("rides_loading_progress", String(read), String(total))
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
    /// HubText.recordingRange(full) and recordingSpeed(full): the Range cell's and the ribbon's names, full then short.
    static var rideMomentRange: [String] { [TextCatalog.string("hub_recording_range"), TextCatalog.string("hub_recording_range_short")] }
    static var rideMomentSpeed: [String] { [TextCatalog.string("hub_recording_speed"), TextCatalog.string("hub_recording_speed_short")] }
    /// HubText.recordingSpeedNow: "16.8 mph now".
    static func rideMomentSpeedNow(_ speed: String) -> String { TextCatalog.string("hub_recording_speed_now", speed) }
    /// HubText.recordingOpenRiding: the Ride page's own words.
    static var rideOpenRiding: String { TextCatalog.string("hub_ride_open_riding") }
    /// HubText.recordingSaved: riding mode's "Ride saved", in place of "Recording" while Home holds the stopped ride.
    static var rideSaved: String { TextCatalog.string("riding_status_ride_saved") }
    /// HubText.recordingRangeSpoken: "about 23 mi", the parked card's words for the same figure.
    static func rideMomentAbout(_ figure: String) -> String { TextCatalog.string("dashboard_about", figure) }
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

// All rides & compare, a ride's details, the chart and compare (RidesScreen's ALL mode).
extension L {
    static var allRidesTitle: String { TextCatalog.string("hub_page_ride_rides") }
    static var ridesHistoryLabel: String { TextCatalog.string("rides_history") }
    static var compareTwo: String { TextCatalog.string("rides_compare_two") }
    static var compareTwoSelectedValue: String { TextCatalog.string("rides_compare_two_selected_value") }
    static var compareTwoSelected: String { TextCatalog.string("rides_compare_two_selected") }
    static func compareTwoSavedCount(_ n: Int) -> String { TextCatalog.plural("rides_compare_two_saved_count", n, n) }
    static var compareTitle: String { TextCatalog.string("rides_compare_title") }
    static var compareAction: String { TextCatalog.string("rides_compare_action") }
    static func compareChosenCount(_ n: Int) -> String { TextCatalog.plural("rides_compare_chosen_count", n, n) }
    static var compareNeedsTwo: String { TextCatalog.string("rides_toast_compare_needs_two") }
    static var compareSheetRides: String { TextCatalog.string("rides_compare_sheet_rides") }
    static var compareSheetTitle: String { TextCatalog.string("rides_compare_sheet_title") }
    static var compareViewFirst: String { TextCatalog.string("rides_view_first") }
    static var compareViewSecond: String { TextCatalog.string("rides_view_second") }
    static func compareViewRouteOf(_ name: String) -> String { TextCatalog.string("rides_view_route_of", name) }
    static var selectTwo: String { TextCatalog.string("rides_toast_select_two") }
    static var showMore: String { TextCatalog.string("rides_show_more") }
    static var rideJourney: String { TextCatalog.string("rides_journey") }
    static var rideBatteryEnergy: String { TextCatalog.string("rides_battery_energy") }
    static var rideElectricalEnergy: String { TextCatalog.string("rides_electrical_energy") }
    static var rideMeasurementQuality: String { TextCatalog.string("rides_measurement_quality") }
    static var rideNotesSection: String { TextCatalog.string("rides_notes_section") }
    static var rideRename: String { TextCatalog.string("rides_rename") }
    static var rideRenameHint: String { TextCatalog.string("rides_rename_hint") }
    static var rideRenameSave: String { TextCatalog.string("rides_rename_save") }
    static var rideRenameEmpty: String { TextCatalog.string("rides_rename_empty") }
    static var rideRenameFailed: String { TextCatalog.string("rides_toast_rename_failed") }
    static var rideDelete: String { TextCatalog.string("rides_delete_ride") }
    static func rideDeleteTitle(_ label: String) -> String {
        label.isEmpty ? TextCatalog.string("rides_delete_title_unnamed") : TextCatalog.string("rides_delete_title", label)
    }
    static var rideDeleteMessage: String { TextCatalog.string("rides_delete_message") }
    static var rideDeleteKeep: String { TextCatalog.string("rides_delete_keep") }
    static var rideDeleteAction: String { TextCatalog.string("rides_delete_action") }
    static var rideDeleted: String { TextCatalog.string("rides_toast_deleted") }
    static var rideDeleteFailed: String { TextCatalog.string("rides_toast_delete_failed") }
    static var rideUnavailable: String { TextCatalog.string("rides_toast_recording_unavailable") }
    static var rideUnreadable: String { TextCatalog.string("rides_toast_recording_unreadable") }
    static var compareFailed: String { TextCatalog.string("rides_toast_compare_failed") }
    static var readingsTitle: String { TextCatalog.string("rides_readings_title") }
    static var chartFit: String { TextCatalog.string("rides_chart_fit") }
    // The full chart (RidesScreen's expanded ChartPanel).
    static var ridesExpand: String { TextCatalog.string("rides_expand") }
    static var ridesFullLoading: String { TextCatalog.string("rides_loading") }
    static var ridesAllSamples: String { TextCatalog.string("rides_all_samples") }
    static var ridesAllSamplesDescription: String { TextCatalog.string("rides_all_samples_description") }
    static var ridesPreviewRetry: String { TextCatalog.string("rides_preview_retry") }
    static var ridesPreviewRetryDescription: String { TextCatalog.string("rides_preview_retry_description") }
    static var commonDone: String { TextCatalog.string("common_done") }
    static var chartPreviousSample: String { TextCatalog.string("maps_chart_previous_sample") }
    static var chartNextSample: String { TextCatalog.string("maps_chart_next_sample") }
    static var chartFitDescription: String { TextCatalog.string("rides_chart_fit_description") }
    static var chartZoomIn: String { TextCatalog.string("rides_chart_zoom_in") }
    static var chartZoomOut: String { TextCatalog.string("rides_chart_zoom_out") }
    static var chartNoSample: String { TextCatalog.string("rides_chart_no_sample") }
    static var chartChooseReadings: String { TextCatalog.string("maps_chart_choose_readings") }
    static var chartRide: String { TextCatalog.string("maps_chart_ride") }
    static func chartCursorAt(_ time: String) -> String { TextCatalog.string("maps_chart_cursor_at", time) }
    static var chartChipNoData: String { TextCatalog.string("rides_chart_chip_no_data") }
    static func chartChipFrom(miles: Bool) -> String { TextCatalog.string(miles ? "rides_chart_chip_from_mph" : "rides_chart_chip_from_kmh") }
    static func chartCellDescription(_ label: String, _ value: String) -> String { TextCatalog.string("rides_chart_cell_description", label, value) }
    static func chartSeries(_ label: String, available: Bool) -> String {
        TextCatalog.string(available ? "rides_chart_series" : "rides_chart_series_no_samples", label)
    }
    static func chartSeriesOnlyAt(_ label: String, miles: Bool, available: Bool) -> String {
        TextCatalog.string(miles ? (available ? "rides_chart_series_only_at_mph" : "rides_chart_series_only_at_mph_no_samples")
                           : (available ? "rides_chart_series_only_at_kmh" : "rides_chart_series_only_at_kmh_no_samples"), label)
    }
    /// RideChartData.LABEL_IDS.
    static func chartLabel(_ key: String) -> String {
        switch key {
        case "power_w": return TextCatalog.string("readings_chart_power")
        case "speed_kmh": return TextCatalog.string("readings_chart_wheel_speed")
        case "gps_speed": return TextCatalog.string("readings_chart_gps_speed")
        case "voltage_v": return TextCatalog.string("readings_chart_voltage")
        case "battery_percent": return TextCatalog.string("readings_chart_battery")
        case "elevation": return TextCatalog.string("readings_chart_elevation")
        case "gps_accel": return TextCatalog.string("readings_chart_gps_acceleration")
        case "wh_per_distance": return TextCatalog.string("readings_chart_energy_distance")
        case "gps_accuracy": return TextCatalog.string("readings_chart_gps_accuracy")
        case "gps_distance": return TextCatalog.string("readings_chart_gps_distance")
        // T.READINGS_TEMPERATURE_C: the Battery temperature line (#969).
        case "temperature_c": return TextCatalog.string("readings_temperature_c")
        default: return TextCatalog.string("readings_chart_distance")
        }
    }

    // MARK: Export ride data (RidesScreen.showExportSheet)

    static var rideExportData: String { TextCatalog.string("rides_export_data") }
    static var rideExportDataShort: String { TextCatalog.string("rides_export_data_short") }
    static var rideExportAction: String { TextCatalog.string("rides_export_action") }
    static var rideExportSectionScooter: String { TextCatalog.string("rides_export_section_scooter") }
    static var rideExportSectionPhone: String { TextCatalog.string("rides_export_section_phone") }
    static var rideExportHintNone: String { TextCatalog.string("rides_export_hint_none") }
    static var rideExportHintOne: String { TextCatalog.string("ios_rides_export_hint_one") }
    static var rideExportHintSeveral: String { TextCatalog.string("ios_rides_export_hint_several") }
    static func rideExportLabel(_ format: RideExportFiles.Format) -> String {
        switch format {
        case .EVERYTHING_JSON: return TextCatalog.string("rides_export_everything_json")
        case .SENSOR_CSV: return TextCatalog.string("rides_export_sensor_csv")
        case .ANALYSIS_JSON: return TextCatalog.string("rides_export_analysis_json")
        case .ROUTE_CSV: return TextCatalog.string("rides_export_route_csv")
        case .GPX: return TextCatalog.string("rides_export_gpx")
        case .PHONE_RAW: return TextCatalog.string("rides_export_phone_raw")
        case .MOTION_RAW: return TextCatalog.string("rides_export_motion_raw")
        case .COMBINED_JSON: return TextCatalog.string("rides_export_combined_json")
        }
    }
    static func rideExportReason(_ why: RideExportFiles.Unavailable) -> String {
        switch why {
        case .SAVING: return TextCatalog.string("rides_export_reason_saving")
        case .NO_FIXES: return TextCatalog.string("rides_export_reason_no_fixes")
        case .UNREADABLE: return TextCatalog.string("rides_export_reason_unreadable")
        default: return TextCatalog.string("rides_export_reason_not_recorded")
        }
    }
    static func rideExportUnavailable(_ label: String, _ reason: String) -> String {
        TextCatalog.string("rides_export_unavailable_description", label, reason)
    }
    static var rideExportFailed: String { TextCatalog.string("rides_toast_export_failed") }
    static var rideExportCsvFailed: String { TextCatalog.string("rides_toast_export_csv_failed") }
    static var rideExportNoPhoneData: String { TextCatalog.string("rides_toast_no_phone_data") }
    static var rideExportFolderFailed: String { TextCatalog.string("rides_toast_export_folder_failed") }
    static var rideExportRecordingUnavailable: String { TextCatalog.string("rides_toast_recording_unavailable") }
    static func rideExportSaved(_ count: Int) -> String { TextCatalog.plural("rides_toast_export_saved", count, count) }
    static func rideExportPartial(total: Int, saved: Int) -> String { TextCatalog.plural("rides_toast_export_partial", total, saved, total) }
}

// MARK: Recording settings › Phone sensors (RidesScreen.phoneSensors)
extension L {
    static var recordingSettings: String { TextCatalog.string("hub_page_ride_recording") }
    static var phoneSensors: String { TextCatalog.string("rides_phone_sensors") }
    static var nextRide: String { TextCatalog.string("rides_next_ride") }
    static var changesNextRide: String { TextCatalog.string("rides_changes_next_ride") }
    static var gpsRoute: String { TextCatalog.string("rides_gps_route") }
    static var gpsRouteSub: String { TextCatalog.string("rides_gps_route_sub") }
    static var barometerElevation: String { TextCatalog.string("rides_barometer") }
    static var barometerAuto: String { TextCatalog.string("rides_barometer_auto") }
    static var barometerGps: String { TextCatalog.string("rides_barometer_gps") }
    static var motionSensors: String { TextCatalog.string("rides_motion_sensors") }
    static var labBadge: String { TextCatalog.string("rides_lab_badge") }
    static var labDescription: String { TextCatalog.string("rides_lab_description") }
    static func switchExperimental(_ title: String) -> String { TextCatalog.string("rides_switch_experimental", title) }
    /// The GPS route row's line while location is refused (the live status's words, rides_sensor_status_no_permission).
    static var locationNotGranted: String { TextCatalog.string("rides_sensor_status_no_permission") }
    // The live card's Notes (RidesScreen.recordingNotes).
    static var rideNotes: String { TextCatalog.string("rides_notes") }
    static var rideNotesSpoken: String { TextCatalog.string("rides_notes_description") }
    static var rideNotesHint: String { TextCatalog.string("rides_notes_hint") }
    static var rideNotesSave: String { TextCatalog.string("rides_notes_save") }
    static func rideNotesTitle(_ name: String) -> String { TextCatalog.string("rides_notes_title", name) }
    static var rideNotesTitleUnnamed: String { TextCatalog.string("rides_notes_title_unnamed") }
    static var rideNotesNotSaved: String { TextCatalog.string("rides_toast_notes_not_saved") }
    static var rideNotesFailed: String { TextCatalog.string("rides_toast_notes_failed") }
}
