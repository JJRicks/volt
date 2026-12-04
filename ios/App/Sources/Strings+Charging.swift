// Charging in the app: recording a charge, Charge history & recordings, the charge list and a charge's details
// (Android's ScooterService service_charge_* keys, MoreScreen's more_dev_* / more_charge_* rows and ChargeHistoryDialog's
// stats_charge_* keys), kept apart from Strings.swift so the other lanes' edits there don't meet these.

import Foundation
import VoltKit

extension L {
    // MARK: The recording's status (ScooterService.chargeCaptureBlocked, chargeCaptureStatus, finishChargeCapture)
    static var rideChargeRecording: String { TextCatalog.string("service_ride_charge_recording") }
    static var chargeNone: String { TextCatalog.string("service_charge_none") }
    static var chargeStorageUnavailable: String { TextCatalog.string("service_charge_storage_unavailable") }
    static var chargeSimulation: String { TextCatalog.string("service_charge_simulation") }
    static var chargeFinishRide: String { TextCatalog.string("service_charge_finish_ride") }
    static var chargePreparingExport: String { TextCatalog.string("service_charge_preparing_export") }
    static var chargeLoading: String { TextCatalog.string("service_charge_loading") }
    static var chargeConnectScooter: String { TextCatalog.string("service_charge_connect_scooter") }
    static var chargeWaitReadings: String { TextCatalog.string("service_charge_wait_readings") }
    static var chargeBatteryFull: String { TextCatalog.string("service_charge_battery_full") }
    static var chargeChooseCharger: String { TextCatalog.string("service_charge_choose_charger") }
    static var chargeStarted: String { TextCatalog.string("service_charge_started") }
    static var chargeStartFailed: String { TextCatalog.string("service_charge_start_failed") }
    static func chargeReconnecting(_ seconds: Int64) -> String { TextCatalog.string("service_charge_reconnecting", seconds) }
    static var chargeStockChargerPaused: String { TextCatalog.string("service_charge_stock_charger_paused") }
    static var chargeStockSchedulePaused: String { TextCatalog.string("service_charge_stock_schedule_paused") }
    static func chargeStockSamples(_ n: Int) -> String { TextCatalog.plural("service_charge_stock_samples_count", n, n) }
    static var chargeFastChargerPaused: String { TextCatalog.string("service_charge_fast_charger_paused") }
    static var chargeFastSchedulePaused: String { TextCatalog.string("service_charge_fast_schedule_paused") }
    static func chargeFastSamples(_ n: Int) -> String { TextCatalog.plural("service_charge_fast_samples_count", n, n) }
    static func chargeChargerGuessed(_ status: String) -> String { TextCatalog.string("service_charge_charger_guessed", status) }
    static var chargeCleared: String { TextCatalog.string("service_charge_cleared") }
    static var chargeClearFailed: String { TextCatalog.string("service_charge_clear_failed") }
    static var chargeExportEmpty: String { TextCatalog.string("service_charge_export_empty") }
    static var chargeExportFailed: String { TextCatalog.string("service_charge_export_failed") }
    static var chargeLimitReached: String { TextCatalog.string("service_charge_limit_reached") }
    static var chargeSavedFull: String { TextCatalog.string("service_charge_saved_full") }
    static var chargeSaved: String { TextCatalog.string("service_charge_saved") }
    static var chargeNotKept: String { TextCatalog.string("service_charge_not_kept") }
    static var chargeStorageError: String { TextCatalog.string("service_charge_storage_error") }
    static var chargeNotFinalized: String { TextCatalog.string("service_charge_not_finalized") }
    static func chargeStoppedReason(_ reason: String) -> String { TextCatalog.string("service_charge_stopped_reason", reason) }
    static func chargeLearningUnknown(_ stored: Int) -> String { TextCatalog.plural("service_charge_learning_unknown_count", stored, stored) }
    static func chargeRecordingsStored(_ stored: Int) -> String { TextCatalog.plural("service_charge_recordings_stored", stored, stored) }
    static func chargeLearningFast(_ qualified: Int, _ stored: Int) -> String {
        TextCatalog.plural("service_charge_learning_fast_count", qualified, qualified, chargeRecordingsStored(stored))
    }
    static func chargeLearningStock(_ qualified: Int, _ stored: Int) -> String {
        TextCatalog.plural("service_charge_learning_stock_count", qualified, qualified, chargeRecordingsStored(stored))
    }

    /// ScooterService.stopLabel: each stop code's words; a code without a label shows its lower-cased name.
    static func chargeStopLabel(_ reason: ChargeSessionStore.Stop) -> String {
        switch reason {
        case .chargingEnded: return TextCatalog.string("service_charge_stop_charging_ended")
        case .disconnected: return TextCatalog.string("service_charge_stop_disconnected")
        case .profileChanged: return TextCatalog.string("service_charge_stop_profile_changed")
        case .readingsStopped: return TextCatalog.string("service_charge_stop_readings_stopped")
        case .limit: return TextCatalog.string("service_charge_stop_limit")
        case .processEnded: return TextCatalog.string("service_charge_stop_process_ended")
        case .interrupted: return TextCatalog.string("service_charge_stop_interrupted")
        case .recoveryTimeout: return TextCatalog.string("service_charge_stop_recovery_timeout")
        case .connectionFailed: return TextCatalog.string("service_charge_stop_connection_failed")
        case .bluetoothOff: return TextCatalog.string("service_charge_stop_bluetooth_off")
        case .permissionLost: return TextCatalog.string("service_charge_stop_permission_lost")
        case .identityChanged: return TextCatalog.string("service_charge_stop_identity_changed")
        default: return reason.rawValue.lowercased().replacingOccurrences(of: "_", with: " ")
        }
    }

    // MARK: Charge history & recordings (MoreScreen.charging)
    static var chargeHistoryPageTitle: String { TextCatalog.string("hub_page_battery_history") }
    static var historyLabel: String { TextCatalog.string("rides_history") }
    static var learnedLabel: String { TextCatalog.string("more_learned_label") }
    static var chargeRecordingLabel: String { TextCatalog.string("more_dev_charge_recording") }
    static var chargeCurvesTitle: String { TextCatalog.string("more_dev_curves") }
    static var recordThisCharge: String { TextCatalog.string("more_dev_record") }
    static var stopChargeRecording: String { TextCatalog.string("more_dev_stop_record") }
    static var autoRecord: String { TextCatalog.string("more_charge_auto_record") }
    // Battery & charging's invite to record charges (ChargeInvite; HubText.chargeInvite*).
    static var chargeInviteTitle: String { TextCatalog.string("hub_charge_invite_title") }
    static var chargeInviteBody: String { TextCatalog.string("hub_charge_invite_body") }
    static var chargeInviteHide: String { TextCatalog.string("hub_charge_invite_hide") }
    static var chargeInviteIntro: String { TextCatalog.string("hub_charge_invite_intro") }
    static var notNow: String { TextCatalog.string("main_report_not_now") }
    /// The sheet's points, in order; the first and last name the controls they point to (HubText.chargeInviteSteps).
    /// The last names Export charge recordings, the row the iPhone has (its share sheet sends the file), until Email to
    /// Volt lands on Charge history & recordings; then it names that row, as Android's does.
    static var chargeInviteSteps: [String] {
        [TextCatalog.string("hub_charge_invite_step_record", recordThisCharge, autoRecord),
         TextCatalog.string("hub_charge_invite_step_any"), TextCatalog.string("hub_charge_invite_step_full"),
         TextCatalog.string("hub_charge_invite_step_nearby"),
         TextCatalog.string("hub_charge_invite_step_send", chargeHistoryPageTitle, exportCharges)]
    }
    /// Android's sub-line without its notifications clause: the iPhone's automatic recording doesn't need them (#730 r1 F06).
    static var autoRecordSub: String { TextCatalog.string("ios_charge_auto_record_sub") }
    static var chargeRecordings: String { TextCatalog.string("more_dev_recordings") }
    static var chargeRecordingsSub: String { TextCatalog.string("more_dev_recordings_sub") }
    static var exportCharges: String { TextCatalog.string("more_dev_export") }
    static var exportChargesSub: String { TextCatalog.string("more_dev_export_sub") }
    static var exportBusy: String { TextCatalog.string("more_dev_export_busy") }
    static var clearCharges: String { TextCatalog.string("more_dev_clear_charges") }
    static var clearChargesTitle: String { TextCatalog.string("more_dev_clear_charges_title") }
    static var clearChargesBody: String { TextCatalog.string("more_dev_clear_charges_body") }
    static var clearRecordings: String { TextCatalog.string("more_dev_clear_recordings") }
    static var connectFirst: String { TextCatalog.string("more_dev_connect_first") }
    static var chooseScooterFirst: String { TextCatalog.string("more_history_choose_scooter") }

    // MARK: Record a charge (MoreScreen.recordChargeQuestion)
    static var recordBody: String { TextCatalog.string("more_dev_record_body") }
    static var whichCharger: String { TextCatalog.string("more_dev_which_charger") }
    static var recordStock: String { TextCatalog.string("more_dev_record_stock") }
    static var recordFast: String { TextCatalog.string("more_dev_record_fast") }
    static var attachedCharger: String { TextCatalog.string("more_dev_attached") }
    static var stockCharger: String { TextCatalog.string("more_dev_stock") }
    static var highSpeedCharger: String { TextCatalog.string("more_dev_high_speed") }
    static var startRecording: String { TextCatalog.string("more_dev_start_recording") }
    static var scooterChangedReopen: String { TextCatalog.string("more_dev_scooter_changed") }

    // MARK: The charge list and a charge's details (ChargeHistoryDialog)
    static var chargeHistoryTitle: String { TextCatalog.string("stats_charge_history_title") }
    static var chargeRecordingTitle: String { TextCatalog.string("stats_charge_recording_title") }
    static var chargeHistoryLoading: String { TextCatalog.string("stats_charge_history_loading") }
    static var chargeHistoryFailed: String { TextCatalog.string("stats_charge_history_failed") }
    static var chargeHistoryRetry: String { TextCatalog.string("stats_charge_history_retry") }
    static var chargeHistoryEmpty: String { TextCatalog.string("stats_charge_history_empty") }
    static var chargeHistoryCurrent: String { TextCatalog.string("stats_charge_history_current") }
    static func chargeRowDescription(_ a: String, _ b: String, _ c: String) -> String { TextCatalog.string("stats_charge_row_description", a, b, c) }
    static var chargeReadings: String { TextCatalog.string("stats_charge_readings") }
    static var chargeChart: String { TextCatalog.string("stats_charge_chart") }
}
