// Every word the app shows, in one place: VoltKit's TextCatalog (ios/README.md, "Text"), keyed by Android's string names
// where Android shows the same text (res/values/strings*.xml), else by an iPhone-only key from ios/Text/strings_ios.xml.
// The names here stay as they were, so the views don't change. English only for now; the other languages are in the
// catalog, switched off. Reading names come from ScooterReadingLabels (Android's); Telemetry's values stay English data.

import Foundation
import VoltKit

enum L {
    // MARK: Scooters
    static var appName: String { TextCatalog.string("app_name") }
    static var scooters: String { TextCatalog.string("more_section_scooters") }
    static var yourScooters: String { TextCatalog.string("ios_scooters_yours") }
    static var noScooters: String { TextCatalog.string("ios_scooters_none") }
    static var noScootersHint: String { TextCatalog.string("ios_scooters_none_hint") }
    static var addScooter: String { TextCatalog.string("more_scooters_add") }
    static var trySimulation: String { TextCatalog.string("ios_simulation_try") }
    static var trySimulationHint: String { TextCatalog.string("ios_simulation_try_hint") }
    static var forget: String { TextCatalog.string("more_scooters_forget_action") }
    static func forgetTitle(_ name: String) -> String { TextCatalog.string("more_scooters_forget_title", name) }
    /// Home's Find it nearby card (DashboardScreen.newFindCard): its button and its words.
    static var findNearbyButton: String { TextCatalog.string("dashboard_find_nearby") }
    static func findNearbyText(_ name: String) -> String { TextCatalog.string("dashboard_find_nearby_text", name) }
    static var forgetThis: String { TextCatalog.string("more_scooters_forget") }
    static var forgetMessage: String { TextCatalog.string("ios_scooters_forget_message") }
    static var forgetSaveKeyTitle: String { TextCatalog.string("ios_scooters_forget_save_key_title") }
    static var forgetSaveKeyBody: String { TextCatalog.string("ios_scooters_forget_save_key_body") }
    static var copyKey: String { TextCatalog.string("ios_key_copy") }
    static var copied: String { TextCatalog.string("ios_key_copied") }
    static var savedKeyConfirm: String { TextCatalog.string("ios_key_saved_confirm") }
    static var savedKeysConfirm: String { TextCatalog.string("ios_keys_saved_confirm") }
    static var savedKeyLabel: String { TextCatalog.string("ios_key_saved_label") }
    static var pendingKeyLabel: String { TextCatalog.string("ios_key_pending_label") }
    static var cancel: String { TextCatalog.string("common_cancel") }
    static var replacePendingTitle: String { TextCatalog.string("ios_key_replace_pending_title") }
    static var replacePendingMessage: String { TextCatalog.string("ios_key_replace_pending_message") }
    static var replacePendingSaveBody: String { TextCatalog.string("ios_key_replace_pending_save_body") }
    static var genericScooter: String { TextCatalog.string("main_name_navee") }
    static var unknownModel: String { TextCatalog.string("more_scooters_model_unknown") }
    static var simulatedScooter: String { TextCatalog.string("ios_simulation_scooter_name") }
    /// "Simulated scooter", whichever model the simulator runs (a simulated ride's name: its model follows).
    static var simulatedScooterAny: String { TextCatalog.string("ios_sweep_simulated_scooter") }

    // MARK: Connection states
    static var notConnected: String { TextCatalog.string("more_scooters_offline") }
    static var currentScooter: String { TextCatalog.string("more_scooters_current") }
    static var simulationBanner: String { TextCatalog.string("main_simulation_banner") }
    static var simulationBannerAccessibility: String { TextCatalog.string("main_simulation_description") }
    static var emptyScooters: String { TextCatalog.string("more_scooters_empty") }
    static var waitingForBluetooth: String { TextCatalog.string("ios_ble_waiting") }
    static var bluetoothOff: String { TextCatalog.string("ios_ble_off") }
    static var bluetoothDenied: String { TextCatalog.string("ios_ble_denied") }
    static var bluetoothUnsupported: String { TextCatalog.string("ios_ble_unsupported") }
    static var searching: String { TextCatalog.string("ios_connection_searching") }
    static var connecting: String { TextCatalog.string("main_lock_connecting") }
    static var reconnecting: String { TextCatalog.string("ios_connection_reconnecting") }
    static var checkingOwner: String { TextCatalog.string("ios_connection_checking_owner") }
    static var opening: String { TextCatalog.string("ios_connection_opening") }
    static var connected: String { TextCatalog.string("dashboard_status_connected") }
    static var simulated: String { TextCatalog.string("main_connection_simulated") }
    static var disconnected: String { TextCatalog.string("dashboard_status_disconnected") }
    static var connect: String { TextCatalog.string("main_action_connect") }
    static var disconnect: String { TextCatalog.string("main_action_disconnect") }
    static var tryAgain: String { TextCatalog.string("common_try_again") }

    /// BleController's words for each way a session ends (ble_failed_*, ble_owner_rejected), as Android shows them.
    static func failure(_ f: SessionFailure) -> String { TextCatalog.string(failureKey(f)) }
    /// The same words in English, as BleController's event log keeps them in every language.
    static func failureEnglish(_ f: SessionFailure) -> String { english(failureKey(f)) }
    static func failureKey(_ f: SessionFailure) -> String {
        switch f {
        case .ownerRejected: return "ble_owner_rejected"
        case .ownerCheckFailed: return "ble_failed_owner_check"
        case .unrecognisedScooter: return "ble_failed_unrecognised"
        case .notExpectedScooter: return "ble_failed_not_saved"
        case .unsupportedFirmware: return "ble_failed_unsupported_firmware"
        // BleController sends both a refused write (WRITE_FAILED) and an unanswered one (WRITE_TIMEOUT) as "Send failed".
        case .writeFailed, .writeTimedOut: return "ble_failed_send"
        case .signalLost: return "ble_failed_signal_lost"
        case .linkLost: return "ble_failed_connection_lost"
        case .changeNotConfirmed: return "ble_failed_not_confirmed"
        }
    }
    /// A key's English text (BleController's event lines are English in every language).
    static func english(_ key: String, _ args: String...) -> String {
        TextCatalog.render(key, language: "en", args: args.map { TextArg.text($0) })
    }
    static var noKey: String { TextCatalog.string("ios_key_none") }
    static var keptPreviousKey: String { TextCatalog.string("ios_key_kept_previous") }
    static var notThisScooter: String { TextCatalog.string("ios_key_not_this_scooter") }

    static func ownerCheck(_ variant: String) -> String {
        switch variant {
        case "aes", "aes_extended": return TextCatalog.string("ios_owner_check_challenge")
        case "xor": return TextCatalog.string("ios_owner_check_simple")
        case "challenge_free": return TextCatalog.string("ios_owner_check_free")
        default: return TextCatalog.string("ios_owner_check_pending")
        }
    }

    // MARK: Add a scooter
    static var findTitle: String { TextCatalog.string("onboarding_connect_title") }
    static var found: String { TextCatalog.string("onboarding_connect_found") }
    static var nearby: String { TextCatalog.string("ios_scan_nearby") }
    static var scanning: String { TextCatalog.string("onboarding_connect_looking") }
    static var nameChanges: String { TextCatalog.string("ios_scan_name_changes") }
    /// The scanner's chip on a saved scooter (MainActivity.scanOption): "Yours" for the active scooter, else "Saved".
    static var scanYours: String { TextCatalog.string("main_scan_yours") }
    static var scanSaved: String { TextCatalog.string("main_scan_saved") }
    /// The same, as the row is read (main_scan_option's %3$s): ", your scooter" / ", saved scooter in My scooters".
    static var scanStateYours: String { TextCatalog.string("main_scan_state_yours") }
    static var scanStateSaved: String { TextCatalog.string("main_scan_state_saved") }
    static var qrTitle: String { TextCatalog.string("ios_qr_title") }
    static var ownerKey: String { TextCatalog.string("onboarding_step_new_key") }
    static var enterOwnerKey: String { TextCatalog.string("onboarding_identity_title") }
    static var notAPassword: String { TextCatalog.string("onboarding_identity_not_password") }
    static var hexOnly: String { TextCatalog.string("onboarding_identity_hex_only") }
    static var nameYourScooter: String { TextCatalog.string("onboarding_name_label") }
    static var scooterName: String { TextCatalog.string("main_rename_title") }
    static var saveAndContinue: String { TextCatalog.string("onboarding_save_continue") }
    static func keyBoxAccessibility(_ n: Int) -> String { TextCatalog.string("ios_key_box_accessibility", n) }
    static var ownerKeyPlaceholder: String { TextCatalog.string("ios_key_placeholder") }
    static var ownerKeyHint: String { TextCatalog.string("ios_key_hint") }
    static func ownerKeyCount(_ n: Int) -> String { TextCatalog.string("ios_key_count", n) }
    static var ownerKeyInvalid: String { TextCatalog.string("ios_key_invalid") }
    static var ownerKeyStored: String { TextCatalog.string("ios_key_stored") }
    static var showKey: String { TextCatalog.string("ios_key_show") }
    static var hideKey: String { TextCatalog.string("ios_key_hide") }
    static var nameOptional: String { TextCatalog.string("ios_name_optional") }
    static var save: String { TextCatalog.string("dashboard_save") }
    static var saveFailed: String { TextCatalog.string("ios_key_save_failed") }
    static var pickedScooter: String { TextCatalog.string("main_nav_scooter") }
    static func signal(_ rssi: Int) -> String { TextCatalog.string("ios_signal_dbm", rssi) }
    static func signalAccessibility(_ rssi: Int) -> String { TextCatalog.string("ios_signal_dbm_accessibility", rssi) }

    // MARK: Units (VoltKit's UnitWords: Android's More › Units wording)
    static var unitsTitle: String { UnitWords.title }
    static var unitsDistance: String { UnitWords.distance }
    static var unitsTemperature: String { UnitWords.temperature }

    // MARK: Dashboard
    static var battery: String { TextCatalog.string("dashboard_battery") }
    static var voltage: String { TextCatalog.string("readings_voltage_v_short") }
    static var voltageShort: String { TextCatalog.string("readings_voltage_v_compact") }
    static var current: String { TextCatalog.string("readings_current_a_short") }
    static var currentShort: String { TextCatalog.string("readings_current_a_compact") }
    static var power: String { TextCatalog.string("readings_power_w_short") }
    static var powerShort: String { TextCatalog.string("readings_power_w_compact") }
    static var speed: String { TextCatalog.string("readings_speed_kmh_short") }
    static var range: String { TextCatalog.string("readings_remaining_range_km_short") }
    static var odometer: String { TextCatalog.string("readings_odometer_km_short") }
    static var driveMode: String { TextCatalog.string("readings_driving_mode_short") }
    static var temperature: String { TextCatalog.string("readings_temperature_c_short") }
    static var lock: String { TextCatalog.string("readings_lock_status") }
    static var locked: String { TextCatalog.string("main_lock_locked") }
    static var unlocked: String { TextCatalog.string("main_lock_unlocked") }
    static var lockUnknown: String { TextCatalog.string("main_lock_state_unknown") }
    static var charging: String { TextCatalog.string("dashboard_charging") }
    static var notCharging: String { TextCatalog.string("charging_estimate_not_charging") }
    static var chargingUnknown: String { TextCatalog.string("ios_charging_unknown") }
    static let noReading = "—"
    static var moreReadings: String { TextCatalog.string("ios_more_readings") }
    static var connection: String { TextCatalog.string("main_connection_title") }
    static var status: String { TextCatalog.string("readings_battery_status_compact") }
    static var ride: String { TextCatalog.string("hub_subject_ride") }
    static func lastSeen(_ state: String, _ time: String) -> String { TextCatalog.string("main_status_last_seen", state, time) }
    static var disconnectedWord: String { TextCatalog.string("dashboard_status_disconnected") }
    /// VoiceOver's word for a muted (not live) reading.
    static var lastKnown: String { TextCatalog.string("ios_last_known") }
    /// VoiceOver's value for a reading: "last known" only for a value that's no longer live. A live value, or no value
    /// at all (the dash), adds nothing.
    static func staleAccessibility(live: Bool, hasValue: Bool) -> String { live || !hasValue ? "" : lastKnown }
    static var directionUnknown: String { TextCatalog.string("ios_direction_unknown") }
    /// The dashboard's way to the Controls page (Android's dock "Controls") and the page's title (hub_subject_controls).
    static var controlsTitle: String { TextCatalog.string("hub_subject_controls") }
    static var continueWord: String { TextCatalog.string("onboarding_continue") }
    static var look: String { TextCatalog.string("ios_look") }
    static var lookVolt: String { TextCatalog.string("app_name") }
    static var lookIOS: String { TextCatalog.string("ios_look_ios") }
    static var noReadingsYet: String { TextCatalog.string("ios_readings_none") }

    // MARK: Home and navigation (Android's Hub: HubPages, CleanHomeScreen's header, Settings, My scooters)
    /// home_settings_description, hub_page_settings.
    static var settings: String { TextCatalog.string("hub_page_settings") }
    /// home_switch_scooter_description: the Home header's name, which opens My scooters.
    static func switchScooterDescription(_ name: String) -> String { TextCatalog.string("home_switch_scooter_description", name) }
    /// hub_settings_section_scooters, hub_settings_section_about.
    static var settingsSectionScooters: String { TextCatalog.string("hub_settings_section_scooters") }
    static var settingsSectionAbout: String { TextCatalog.string("hub_settings_section_about") }
    /// more_section_developer, more_dev_simulate, more_dev_simulating, more_dev_simulation_active.
    static var developerOptions: String { TextCatalog.string("more_section_developer") }
    static var simulateScooter: String { TextCatalog.string("more_dev_simulate") }
    static var simulating: String { TextCatalog.string("more_dev_simulating") }
    static var simulationActive: String { TextCatalog.string("more_dev_simulation_active") }
    /// more_dev_simulation_scene and its three values (MoreScreen.sceneName).
    static var simulationScene: String { TextCatalog.string("more_dev_simulation_scene") }
    static func simulationSceneName(_ scene: SimulationScene.Scene) -> String {
        switch scene {
        case .parked: return TextCatalog.string("more_dev_simulation_scene_parked")
        case .riding: return TextCatalog.string("more_dev_simulation_scene_riding")
        case .charging: return TextCatalog.string("more_dev_simulation_scene_charging")
        }
    }
    /// more_prefs_connection, more_prefs_auto_connect (My scooters' Connection section).
    static var connectionSection: String { TextCatalog.string("more_prefs_connection") }
    static var autoConnect: String { TextCatalog.string("more_prefs_auto_connect") }
    /// more_prefs_background, more_prefs_background_sub (the row after it), ble_status_paused.
    static var backgroundConnection: String { TextCatalog.string("more_prefs_background") }
    static var backgroundConnectionSub: String { TextCatalog.string("more_prefs_background_sub") }
    static var pausedInBackground: String { TextCatalog.string("ble_status_paused") }
    /// more_prefs_refresh, more_refresh_rides, more_refresh_2/5/10 (the row before Connect automatically, its dialog).
    static var telemetryRefresh: String { ConnectionWords.refresh }
    static var telemetryRefreshRides: String { ConnectionWords.refreshRides }
    static var telemetryRefreshChoices: [String] { ConnectionWords.refreshChoices }
    /// compat_dismiss: closes a held note (a refused key's) on Home.
    static var dismiss: String { TextCatalog.string("compat_dismiss") }
    /// main_action_cancel_description, main_action_connect_description (Home's lock card).
    static var cancelConnection: String { TextCatalog.string("main_action_cancel_description") }
    static var connectScooter: String { TextCatalog.string("main_action_connect_description") }
    /// onboarding_welcome_title, onboarding_welcome_get_started: Android's first-run Welcome.
    static var welcomeTitle: String { TextCatalog.string("onboarding_welcome_title") }
    static var getStarted: String { TextCatalog.string("onboarding_welcome_get_started") }
    /// Home while Bluetooth keeps it from connecting, in Android's words (ble_bluetooth_off, ble_nearby_needed with
    /// iOS's name for the permission, main_action_allow_nearby likewise, main_scan_no_bluetooth).
    static var homeBluetoothOff: String { TextCatalog.string("ble_bluetooth_off") }
    static var homeBluetoothNeeded: String { TextCatalog.string("ios_ble_permission_needed") }
    static var allowBluetooth: String { TextCatalog.string("ios_ble_allow") }
    static var homeNoBluetooth: String { TextCatalog.string("main_scan_no_bluetooth") }

    /// Telemetry's group names are English ids; these are the words shown for them (Android's ScooterReadingLabels.group).
    static func group(_ name: String) -> String { ScooterReadingLabels.group(name) }
}
