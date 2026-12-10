// The table of every preference Android's BackupRegistry classifies, in its order, with Android's names, types, backup
// categories, defaults and valid values. Grouped by Android's SharedPreferences namespace (app_settings, profiles, the
// pre-profile scooter setup, control_evidence, onboarding); a PrefFamily is a key prefix (most are per scooter).
//
// Each rule's `reads` is the defaults Android's read sites give (tests/ParityExportPrefs.java). `fallback` is the value
// a missing key reads as: the read sites' one default; or, for a key Android reads through a function (HomeMoment.on,
// HomeStyle.of, MapStore.limitMb, ChargeLiveState's Detail.of and Chip.of, RideChartData and ChargeChartData.defaults,
// BrightnessCurve), what that function gives for a missing key, exported as the rule's "absent"; or, where read sites
// disagree or have no literal, the one checked by hand (the comment there names it). Nil means Android treats absence
// as its own state (not chosen yet, follow the provider, not set up).
//
// ios/Parity/prefs-v1.json is the Java's registry; PrefsParityTests fails when anything here differs from it.
import Foundation

public enum PrefsRegistry {
    /// BackupRegistry.VERSION, written to every backup manifest.
    public static let version = 1
    /// Namespaces a backup may read or replace (AppDataArchive.PREFERENCES), in the legacy full-backup order.
    public static let namespaces = ["app_settings", "profiles", "scooter", "control_evidence", "onboarding"]
    /// Namespaces owned by one installation: backups never read, clear or replace them.
    public static let privateNamespaces = ["pending_documents", "owner_capture_cleanup"]

    /// The "app_settings" namespace.
    public enum App {
        public static let theme = Pref<String>("app_settings", "theme", .preferences, fallback: .string("dark"), allowed: .oneOf(["dark", "system", "light"]), reads: ["\"dark\""],
            about: "Appearance: dark, light or system.")
        public static let units = Pref<String>("app_settings", "units", .preferences, fallback: .string("mi"), allowed: .oneOf(["mi", "km", "dual"]), reads: ["\"mi\""],
            about: "Distance and speed units: mi, km or dual.")
        public static let temperatureUnit = Pref<String>("app_settings", "temperature_unit", .preferences, fallback: .string("c"), allowed: .oneOf(["c", "f"]), reads: ["\"c\"", "null"],
            about: "Temperature unit: c or f.")
        public static let timeFormat = Pref<String>("app_settings", "time_format", .preferences, fallback: .string("system"), allowed: .oneOf(["system", "12h", "24h"]), reads: ["\"system\""],
            about: "Clock format: system, 12 or 24 hour.")
        public static let statsDensity = Pref<String>("app_settings", "stats_density", .preferences, fallback: .string("comfortable"), allowed: .oneOf(["comfortable", "dense"]), reads: ["\"comfortable\""],
            about: "Data page density: comfortable or dense.")
        public static let phonePlacement = Pref<String>("app_settings", "phone_placement", .preferences, reads: [],
            about: "Retired: no longer read or written.")
        public static let mapTileUrl = Pref<String>("app_settings", "map_tile_url", .preferences, reads: ["\"https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}\"", "null"],
            about: "Basemap tile provider URL.")
        public static let mapTileAttribution = Pref<String>("app_settings", "map_tile_attribution", .preferences, reads: ["expr:preset == null ? \"Map provider\" : preset.attribution"],
            about: "Credit line shown on the map.")
        public static let mapTileAttributionUrl = Pref<String>("app_settings", "map_tile_attribution_url", .preferences, reads: ["expr:preset == null ? url : preset.attributionUrl"],
            about: "Link behind the map credit.")
        public static let statsFavouriteOrder = Pref<String>("app_settings", "stats_favourite_order", .preferences, fallback: .string(""), reads: ["\"\""],
            about: "Order of favourite readings on Data.")
        public static let rideChartKey = Pref<String>("app_settings", "ride_chart_key", .preferences, fallback: .string("power_w"), reads: ["\"power_w\""],
            about: "Reading the ride graph shows first.")
        public static let lastRideLabel = Pref<String>("app_settings", "last_ride_label", .preferences, reads: [],
            about: "Registered for backups; Volt's Java has no read or write site for it today.")
        public static let hapticsEnabled = Pref<Bool>("app_settings", "haptics_enabled", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Haptic feedback switch.")
        public static let autoConnect = Pref<Bool>("app_settings", "auto_connect", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Connect to the active scooter when Volt opens.")
        public static let backgroundConnection = Pref<Bool>("app_settings", "background_connection", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Stay connected in background.")
        public static let keepScreenAwake = Pref<Bool>("app_settings", "keep_screen_awake", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Keep the screen on in riding mode.")
        public static let historyEnabled = Pref<Bool>("app_settings", "history_enabled", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Save connected history (readings while connected).")
        public static let phoneGps = Pref<Bool>("app_settings", "phone_gps", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Record GPS with rides.")
        public static let phoneMotion = Pref<Bool>("app_settings", "phone_motion", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Record phone motion with rides.")
        public static let mapBasemapEnabled = Pref<Bool>("app_settings", "map_basemap_enabled", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Basemap (online map tiles) on or off.")
        public static let mapBasemapExplained = Pref<Bool>("app_settings", "map_basemap_explained", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "The basemap's first-use explanation was accepted.")
        public static let mapUsgsSwitchAnswered = Pref<Bool>("app_settings", "map_usgs_switch_answered", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Owner answered the offer to leave USGS.")
        public static let justBackBasemap = Pref<Bool>("app_settings", "just_back_basemap", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Map on Home's 'Just back' card.")
        public static let developerOptions = Pref<Bool>("app_settings", "developer_options", .preferences, reads: [],
            about: "Retired: Developer options are always visible.")
        public static let rangeLearnedIntroSeen = Pref<Bool>("app_settings", "range_learned_intro_seen", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "The learned-range introduction was seen.")
        public static let rideAutoStop = Pref<Bool>("app_settings", "ride_auto_stop", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "End rides automatically.")
        public static let reportDiagnostics = Pref<Bool>("app_settings", "report_diagnostics", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Include diagnostics in issue reports.")
        public static let textScale = Pref<Float>("app_settings", "text_scale", .preferences, fallback: .float(1), allowed: .floatRange(0.5...3), reads: ["1"],
            about: "Volt's own text size (0.5 to 3).")
        public static let mapStyle = Pref<String>("app_settings", "map_style", .preferences, allowed: .oneOf(["dark", "light"]), reads: ["null"],
            about: "The online maps' dark or light style; absent follows the app theme.")
        public static let mapUsgsByDefault = Pref<Bool>("app_settings", "map_usgs_by_default", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "USGS was saved by the old default, not chosen.")
        public static let mapStorageLimitMb = Pref<Int>("app_settings", "map_storage_limit_mb", .preferences, fallback: .int(250), allowed: .ints([100, 250, 1000]), reads: ["250"],
            about: "Map tile storage limit (100, 250 or 1000 MB).")
        public static let autoRecordRides = Pref<Bool>("app_settings", "auto_record_rides", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Record rides automatically.")
        public static let ridingAutoOpen = Pref<Bool>("app_settings", "riding_auto_open", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Open riding mode when a ride starts.")
        // Riding mode: Range at this pace's still-learning "?" has been opened once, so its rings stop (Android's RangeLearning).
        public static let ridingRangeLearningSeen = Pref<Bool>("app_settings", "riding_range_learning_seen", .preferences, fallback: .boolean(false), reads: ["false"])
        public static let autoRecordBackground = Pref<Bool>("app_settings", "auto_record_background", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Start ride recording in the background too.")
        // Faster live readings (Android's FastSpeedReads.KEY, Lab): also read 0x71 between pushes while riding mode shows; absent is on.
        public static let fasterLiveReadings = Pref<Bool>("app_settings", "faster_live_readings", .preferences, fallback: .boolean(true), reads: ["true"])
        // Its automatic check's verdict per scooter (Android's FastVerify.PREFIX): this phone's only (the same reason as
        // maintenanceSeen's, borrowed so no new English joins this file).
        public static let fasterVerify = PrefFamily<String>("app_settings", "faster_verify_", nil, reason: maintenanceSeen.rule.reason, perProfile: true, reads: ["null"])
        public static let autoRecordLocationAsked = Pref<Bool>("app_settings", "auto_record_location_asked", nil, reason: "Tied to this installation's Android permission prompts", fallback: .boolean(false), reads: ["false"],
            about: "This phone asked for background location (not backed up).")
        public static let autoRecordBackgroundNotice = Pref<String>("app_settings", "auto_record_background_notice", nil, reason: "Pending operation of this installation", reads: [],
            about: "Volt 1.13.2's recording note state (not backed up).")
        public static let chargeAutoRecord = Pref<Bool>("app_settings", "charge_auto_record", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Record charges automatically.")
        public static let chargeAutoRecordHold = Pref<String>("app_settings", "charge_auto_record_hold", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "A hand-stopped charge recording's hold (this phone only).")
        public static let rideDiscardPending = Pref<String>("app_settings", "ride_discard_pending", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Short ride files still to delete (this phone only).")
        public static let rideChargeWait = Pref<String>("app_settings", "ride_charge_wait", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "A ride waiting on the charging rule (this phone only).")
        public static let chargeInvite = Pref<String>("app_settings", "charge_invite", .preferences, allowed: .oneOf(["dismissed", "sent"]), reads: [],
            about: "Charge recordings invite: closed, or recordings sent.")
        public static let estimateTipHidden = PrefFamily<Bool>("app_settings", "estimate_tip_hidden_", .preferences, fallback: .boolean(false), reads: [],
            about: "Each Home estimate tip the owner hid.")
        public static let releaseHeld = Pref<Set<String>>("app_settings", "release_held", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "Scooters held from reconnecting after an unconfirmed release (this phone only).")
        public static let releaseOwed = Pref<Set<String>>("app_settings", "release_owed", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "Release questions still owed (this phone only).")
        public static let rideAutoExportRouteCsv = Pref<Bool>("app_settings", "ride_auto_export_route_csv", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Retired Route CSV auto-save switch (restores as auto-save on).")
        public static let rideAutoExportJson = Pref<Bool>("app_settings", "ride_auto_export_json", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Save every ride automatically (Everything JSON).")
        public static let rideAutoExportFolder = Pref<String>("app_settings", "ride_auto_export_folder", nil, reason: "Tied to this installation's Android permission prompts", reads: ["null"],
            about: "The auto-save folder grant (this phone only).")
        public static let rideAutoExportPending = Pref<String>("app_settings", "ride_auto_export_pending", nil, reason: "Pending operation of this installation", fallback: .string(""), reads: ["\"\""],
            about: "Rides waiting to be auto-saved (this phone only).")
        public static let rideAutoExportProblem = Pref<String>("app_settings", "ride_auto_export_problem", nil, reason: "Pending operation of this installation", fallback: .string(""), reads: ["\"\""],
            about: "The last auto-save problem (this phone only).")
        public static let rideExportChoice = Pref<String>("app_settings", "ride_export_choice", .preferences, reads: ["null"],
            about: "Formats remembered by Export ride data.")
        public static let rideExportFolderHint = Pref<String>("app_settings", "ride_export_folder_hint", nil, reason: "Tied to this installation's Android permission prompts", reads: ["null"],
            about: "The export picker's starting folder (this phone only).")
        public static let updateCheckConsented = Pref<Bool>("app_settings", "update_check_consented", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Owner agreed to the GitHub update check.")
        public static let updateAutoCheck = Pref<Bool>("app_settings", "update_auto_check", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Daily automatic update check.")
        public static let updateAutoLast = Pref<Int64>("app_settings", "update_auto_last", nil, reason: "Device, window or boot-session state", fallback: .long(0), reads: ["0"],
            about: "When the daily check last ran (this phone only).")
        public static let updateAutoTold = Pref<String>("app_settings", "update_auto_told", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Release the daily check last announced (this phone only).")
        public static let chargeLiveEnabled = Pref<Bool>("app_settings", "charge_live_enabled", .preferences, fallback: .boolean(true), reads: ["true"],
            about: "Live charging on or off.")
        public static let chargeLiveLockDetail = Pref<String>("app_settings", "charge_live_lock_detail", .preferences, fallback: .string("details"), allowed: .oneOf(["details", "level", "hidden"]), reads: ["null"],
            about: "Live charging on the lock screen: details, level or hidden.")
        public static let chargeLiveChip = Pref<String>("app_settings", "charge_live_chip", .preferences, fallback: .string("level"), allowed: .oneOf(["level", "finish"]), reads: ["null"],
            about: "Live Update chip choice (Android 16).")
        public static let keepOnCharging = Pref<Bool>("app_settings", "keep_on_charging", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Keep the scooter on while charging.")
        public static let keepOnRestore = PrefFamily<Set<String>>("app_settings", "keep_on_restore", nil, reason: "Pending operation of this installation", perProfile: true, reads: ["null"],
            about: "Per scooter: pending lock-duration restore (this phone only).")
        public static let keepOnTip = Pref<String>("app_settings", "keep_on_tip", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "Answer to the keep-on suggestion (this phone only).")
        public static let rideAutoEnds = Pref<Int64>("app_settings", "ride_auto_ends", nil, reason: "Device, window or boot-session state", fallback: .long(0), reads: ["0"],
            about: "Automatic ride ends count (this phone only).")
        public static let rideAutoEndsCounted = Pref<String>("app_settings", "ride_auto_ends_counted", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Rides already counted (this phone only).")
        public static let chargeLiveStopped = Pref<String>("app_settings", "charge_live_stopped", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "A Stop on the live charging card for one charge (this phone only).")
        public static let chargeLiveUpdateLast = Pref<String>("app_settings", "charge_live_update_last", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "Last Live Update verdict (Developer options, this phone only).")
        public static let pollIntervalMs = Pref<Int>("app_settings", "poll_interval_ms", .preferences, fallback: .int(2000), allowed: .ints([2000, 5000, 10000]), reads: ["2000"],
            about: "Status poll interval (Developer options).")
        public static let statsChartWindow = Pref<Int>("app_settings", "stats_chart_window", .preferences, fallback: .int(0), allowed: .intRange(0...7), reads: ["0"],
            about: "Charts window (2 min to longer).")
        public static let statsFavourites = Pref<Set<String>>("app_settings", "stats_favourites", .preferences, fallback: .stringSet([]), reads: ["expr:new LinkedHashSet<String>()"],
            about: "Favourite readings on Data.")
        public static let statsChartFavourites = Pref<Set<String>>("app_settings", "stats_chart_favourites", .preferences, fallback: .stringSet([]), reads: ["expr:new LinkedHashSet<String>()"],
            about: "Favourite charts on Data.")
        public static let rideChartSeries = Pref<Set<String>>("app_settings", "ride_chart_series", .preferences, fallback: .stringSet(["power_w", "speed_kmh"]), reads: ["expr:RideChartData.defaults()"],
            about: "Series shown on ride graphs.")
        public static let chargeChartSeries = Pref<Set<String>>("app_settings", "charge_chart_series", .preferences, fallback: .stringSet(["power_w", "battery_percent", "estimated_finish", "estimated_countdown", "observed_finish"]), reads: ["expr:ChargeChartData.defaults()"],
            about: "Series shown on charge graphs.")
        public static let statsGroup = PrefFamily<Bool>("app_settings", "stats_group_", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Each Data readings group open or closed.")
        public static let statsChartGroup = PrefFamily<Bool>("app_settings", "stats_chart_group_", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Each Data charts group open or closed.")
        public static let dashboardColumns = Pref<Int>("app_settings", "dashboard_columns", .dashboards, fallback: .int(0), reads: ["0"],
            about: "Widgets Home column choice (0 = Adaptive).")
        public static let reportInvite = PrefFamily<String>("app_settings", "report_invite_", .preferences, fallback: .string(""), reads: ["\"\""],
            about: "Answers to the 'help support your model' offer.")
        public static let connectReport = PrefFamily<String>("app_settings", "connect_report_", .scooterPreferences, perProfile: true, fallback: .string(""), reads: ["\"\""],
            about: "Per scooter: answer to the couldn't-connect report offer.")
        public static let euModelsNoteHidden = PrefFamily<Bool>("app_settings", "eu_models_note_hidden", .scooterPreferences, perProfile: true, fallback: .boolean(false), reads: ["false"],
            about: "Per scooter: the scooter pages' EU models note dismissed.")
        public static let dashboardV1 = PrefFamily<String>("app_settings", "dashboard_v1_", .dashboards, perProfile: true, reads: [],
            about: "Per scooter: the Widgets dashboard.")
        public static let dashboardSlotV1 = PrefFamily<String>("app_settings", "dashboard_slot_v1_", .dashboards, perProfile: true, slot: true, reads: [],
            about: "Per scooter: saved layout slots 1 to 3.")
        public static let dashboardEmptyExampleV1 = PrefFamily<Bool>("app_settings", "dashboard_empty_example_v1_", .dashboards, perProfile: true, reads: [],
            about: "Per scooter: All widgets example added to slot 3.")
        public static let ridingLayoutV1 = PrefFamily<String>("app_settings", "riding_layout_v1_", .dashboards, perProfile: true, reads: ["null"],
            about: "Per scooter: riding mode layout.")
        public static let ridingPowerScaleV1 = PrefFamily<String>("app_settings", "riding_power_scale_v1_", .dashboards, perProfile: true, reads: ["null"],
            about: "Per scooter: riding power bar's observed scale.")
        public static let ridingBrightness = Pref<String>("app_settings", "riding_brightness", .preferences, fallback: .string("phone"), allowed: .oneOf(["phone", "auto", "fixed"]), reads: ["\"phone\""],
            about: "Riding mode brightness: phone, auto or fixed.")
        public static let ridingBrightnessFixed = Pref<Float>("app_settings", "riding_brightness_fixed", .preferences, fallback: .float(0.62), allowed: .floatRange(0.05...1), reads: ["expr:BrightnessCurve.level(FIXED_DEFAULT_NOTCH)"],
            about: "Riding mode fixed brightness.")
        public static let ridingRotation = Pref<String>("app_settings", "riding_rotation", .preferences, fallback: .string("lock"), allowed: .oneOf(["lock", "follow"]), reads: ["\"lock\""],
            about: "Riding mode rotation: lock or follow.")
        public static let ridingHideStatusBar = Pref<Bool>("app_settings", "riding_hide_status_bar", .preferences, fallback: .boolean(false), reads: ["false"],
            about: "Hide the status bar in riding mode.")
        public static let ridingClockSeconds = Pref<Bool>("app_settings", "riding_clock_seconds", .preferences, fallback: .boolean(false), reads: [],
            about: "Show seconds on riding mode's clock.")
        public static let ridingVolumeKeys = Pref<String>("app_settings", "riding_volume_keys", .preferences, fallback: .string("normal"), allowed: .oneOf(["normal", "ignored"]), reads: ["\"normal\""])
        public static let ridingBrightnessBand0 = Pref<Float>("app_settings", "riding_brightness_band0", nil, reason: "Device, window or boot-session state", reads: [])
        public static let ridingBrightnessBand1 = Pref<Float>("app_settings", "riding_brightness_band1", nil, reason: "Device, window or boot-session state", reads: [])
        public static let ridingBrightnessBand2 = Pref<Float>("app_settings", "riding_brightness_band2", nil, reason: "Device, window or boot-session state", reads: [])
        public static let ridingBrightnessBand3 = Pref<Float>("app_settings", "riding_brightness_band3", nil, reason: "Device, window or boot-session state", reads: [])
        public static let ridingBrightnessBand4 = Pref<Float>("app_settings", "riding_brightness_band4", nil, reason: "Device, window or boot-session state", reads: [])
        public static let ridingBrightnessBand5 = Pref<Float>("app_settings", "riding_brightness_band5", nil, reason: "Device, window or boot-session state", reads: [])
        public static let ridingBrightnessBand6 = Pref<Float>("app_settings", "riding_brightness_band6", nil, reason: "Device, window or boot-session state", reads: [])
        public static let ridingNightVision = Pref<String>("app_settings", "riding_night_vision", .preferences, fallback: .string("off"), allowed: .oneOf(["off", "on", "scheduled"]), reads: ["\"off\""],
            about: "Night vision: off, on or scheduled.")
        public static let ridingNightSchedule = Pref<String>("app_settings", "riding_night_schedule", .preferences, fallback: .string("sun"), allowed: .oneOf(["sun", "custom"]), reads: ["\"sun\""],
            about: "Night vision schedule: sunset/sunrise or custom.")
        public static let ridingNightStartMin = Pref<Int>("app_settings", "riding_night_start_min", .preferences, fallback: .int(1200), allowed: .intRange(0...1439), reads: ["1200"],
            about: "Custom night start, minutes after midnight.")
        public static let ridingNightEndMin = Pref<Int>("app_settings", "riding_night_end_min", .preferences, fallback: .int(420), allowed: .intRange(0...1439), reads: ["420"],
            about: "Custom night end, minutes after midnight.")
        public static let ridingNightRideArea = Pref<String>("app_settings", "riding_night_ride_area", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "Answer about using the last ride's area for sunset (this phone only).")
        public static let homeStyle = Pref<String>("app_settings", "home_style", .preferences, fallback: .string("widgets"), allowed: .oneOf(["clean", "widgets"]), reads: [],
            about: "Home style: clean or widgets.")
        public static let homeStyleChosen = Pref<Bool>("app_settings", "home_style_chosen", .preferences, fallback: .boolean(false), reads: [],
            about: "Owner chose the Home style (vs defaulted).")
        public static let homeStyleOrigin = Pref<String>("app_settings", "home_style_origin", nil, reason: "Device, window or boot-session state", reads: [],
            about: "How this install got its style (this phone only).")
        public static let homeWhatsNewShown = Pref<Bool>("app_settings", "home_whats_new_shown", nil, reason: "Device, window or boot-session state", reads: [],
            about: "What's new sheet shown (this phone only).")
        public static let homeWhatsNewRestoredNotice = Pref<Bool>("app_settings", "home_whats_new_restored_notice", nil, reason: "Device, window or boot-session state", reads: [],
            about: "A restore's background-recording notice is due (this phone only).")
        public static let homeMomentCharging = Pref<Bool>("app_settings", "home_moment_charging", .preferences, fallback: .boolean(true), reads: [],
            about: "Clean Home's charging moment.")
        public static let homeMomentRide = Pref<Bool>("app_settings", "home_moment_ride", .preferences, fallback: .boolean(true), reads: [],
            about: "Clean Home's 'Just back' ride moment.")
        public static let homeMomentRecording = Pref<Bool>("app_settings", "home_moment_recording", .preferences, fallback: .boolean(true), reads: [],
            about: "Clean Home's recording moment.")
        public static let homeJustBackDismissed = Pref<String>("app_settings", "home_just_back_dismissed", nil, reason: "Device, window or boot-session state", reads: [],
            about: "The closed Just back card's ride (this phone only).")
        public static let homeQuickV1 = PrefFamily<String>("app_settings", "home_quick_v1_", .scooterPreferences, perProfile: true, reads: ["null"],
            about: "Per scooter: Clean Home's four quick actions.")
        public static let homeReading1V1 = PrefFamily<String>("app_settings", "home_reading_1_v1_", .scooterPreferences, perProfile: true, reads: [],
            about: "Per scooter: first overview reading.")
        public static let homeReading2V1 = PrefFamily<String>("app_settings", "home_reading_2_v1_", .scooterPreferences, perProfile: true, reads: [],
            about: "Per scooter: second overview reading.")
        public static let rideComparison = Pref<Set<String>>("app_settings", "ride_comparison", .rides, fallback: .stringSet([]), reads: ["expr:new LinkedHashSet<String>()"],
            about: "Rides picked for comparison.")
        public static let rideSelected = Pref<String>("app_settings", "ride_selected", .rides, fallback: .string(""), reads: ["\"\""],
            about: "The selected ride.")
        public static let rangeSource = PrefFamily<String>("app_settings", "range_source_", .scooterPreferences, perProfile: true, fallback: .string("scooter"), allowed: .oneOf(["scooter", "learned"]), reads: ["\"scooter\""],
            about: "Per scooter: range source (scooter's or Volt's learned).")
        public static let rangeFollowMode = PrefFamily<Bool>("app_settings", "range_follow_mode_", .scooterPreferences, perProfile: true, fallback: .boolean(true), reads: ["true"],
            about: "Per scooter: scooter's estimate follows drive mode.")
        public static let chargeCharger = PrefFamily<String>("app_settings", "charge_charger_", .scooterPreferences, perProfile: true, fallback: .string(""), reads: ["\"\""],
            about: "Per scooter: charger for estimates (Auto, Stock, High-speed).")
        public static let chargeScheduleOwned = PrefFamily<String>("app_settings", "charge_schedule_owned_", .scooterPreferences, perProfile: true, reads: ["null"],
            about: "Per scooter: a confirmed one-shot charging schedule (display only).")
        public static let chargeStartSentNotice = Pref<Int64>("app_settings", "charge_start_sent_notice", nil, reason: "Device, window or boot-session state", fallback: .long(0), reads: ["0"],
            about: "Which schedule notice is showing (this phone only).")
        public static let chargeStartSentScope = Pref<String>("app_settings", "charge_start_sent_scope", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Which schedule notice is showing (this phone only).")
        public static let chargeAlerts = PrefFamily<String>("app_settings", "charge_alerts_", .scooterPreferences, perProfile: true, reads: ["null"],
            about: "Per scooter: battery alert choices.")
        public static let chargeTimeReading = PrefFamily<String>("app_settings", "charge_time_reading_", .scooterPreferences, perProfile: true, allowed: .oneOf(["limit", "full"]), reads: ["null"],
            about: "Per scooter: charging time tile left on limit or 100%.")
        public static let scooterMenuV1 = PrefFamily<String>("app_settings", "scooter_menu_v1_", .scooterPreferences, perProfile: true, reads: [],
            about: "Retired scooter menu layout (restored only for old backups).")
        public static let chargeAlertState = PrefFamily<String>("app_settings", "charge_alert_state_", nil, reason: "Charge in progress on this installation; a restored copy could silence the next alert", perProfile: true, reads: ["null"],
            about: "A charge in progress's alert state (this phone only).")
        public static let maintenanceV1 = PrefFamily<String>("app_settings", "maintenance_v1_", .scooterPreferences, perProfile: true, reads: [],
            about: "Per scooter: maintenance reminders.")
        public static let maintenanceSeen = PrefFamily<String>("app_settings", "maintenance_seen_", nil, reason: "Device, window or boot-session state", perProfile: true, reads: [],
            about: "Due reminders already notified (this phone only).")
        public static let keyBackup = PrefFamily<String>("app_settings", "key_backup", nil, reason: "Device, window or boot-session state", perProfile: true, reads: [],
            about: "Which owner keys a backup on this phone holds (this phone only).")
        public static let madeOwnerKey = PrefFamily<String>("app_settings", "made_owner_key", .scooters, perProfile: true, reads: ["null"],
            about: "Per scooter: a key Volt made, offered or tied.")
        // A typed key's record (Android's SetupKeyOffers, #972's F01; the iPhone's AccountKeyOffers since the 2.0.8 port):
        // it travels and restores with its profile as a made key's does, so a restored phone keeps the tie too.
        public static let setupKeyOffer = PrefFamily<String>("app_settings", "setup_key_offer", .scooters, perProfile: true, reads: [],
            about: "Per scooter: a key typed in setup, offered or tied (Android's record).")
        public static let madeKeyOwed = Pref<String>("app_settings", "made_key_owed", nil, reason: "Device, window or boot-session state", reads: ["null"],
            about: "A made key's popup still owed (this phone only).")
        public static let odometerRecord = PrefFamily<String>("app_settings", "odometer_record", .scooters, perProfile: true, reads: [],
            about: "Per scooter: odometer record and carry-overs.")
        public static let odometerKept = PrefFamily<String>("app_settings", "odometer_kept", nil, reason: "Device, window or boot-session state", reads: [],
            about: "A forgotten scooter's odometer record, by serial (this phone only).")
        public static let dashboardRestoreUndoV1 = PrefFamily<String>("app_settings", "dashboard_restore_undo_v1_", nil, reason: "Short-lived undo; removed when that scooter's dashboard is restored", perProfile: true, reads: [],
            about: "Short-lived layout restore undo (this phone only).")
        public static let notificationPrompted = Pref<Bool>("app_settings", "notification_prompted", nil, reason: "Tied to this installation's Android permission prompts", fallback: .boolean(false), reads: ["false"],
            about: "This phone was asked for notifications.")
        public static let ownerImportApplied = Pref<String>("app_settings", "owner_import_applied", nil, reason: "Pending operation of this installation", fallback: .string(""), reads: ["\"\""],
            about: "A pending owner import (this phone only).")
        public static let lastPage = Pref<String>("app_settings", "last_page", nil, reason: "Device, window or boot-session state", reads: [],
            about: "Page and scroll state on this phone (not backed up).")
        public static let moreSection = Pref<String>("app_settings", "more_section", nil, reason: "Device, window or boot-session state", reads: [],
            about: "Page and scroll state on this phone (not backed up).")
        public static let scooterSection = Pref<String>("app_settings", "scooter_section", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Page and scroll state on this phone (not backed up).")
        public static let statsSection = Pref<String>("app_settings", "stats_section", nil, reason: "Device, window or boot-session state", fallback: .string("Overview"), reads: ["\"Overview\""],
            about: "Page and scroll state on this phone (not backed up).")
        public static let moreWideSectionScroll = Pref<String>("app_settings", "more_wide_section_scroll", nil, reason: "Device, window or boot-session state", reads: [],
            about: "Page and scroll state on this phone (not backed up).")
        public static let statsQuery = Pref<String>("app_settings", "stats_query", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Page and scroll state on this phone (not backed up).")
        public static let statsChartQuery = Pref<String>("app_settings", "stats_chart_query", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Page and scroll state on this phone (not backed up).")
        public static let moreWideMenuScroll = Pref<Int>("app_settings", "more_wide_menu_scroll", nil, reason: "Device, window or boot-session state", reads: [],
            about: "Page and scroll state on this phone (not backed up).")
        public static let moreAwayBoot = Pref<Int>("app_settings", "more_away_boot", nil, reason: "Device, window or boot-session state", reads: [],
            about: "Page and scroll state on this phone (not backed up).")
        public static let statsAwayBoot = Pref<Int>("app_settings", "stats_away_boot", nil, reason: "Device, window or boot-session state", fallback: .int(-1), reads: ["-1"],
            about: "Page and scroll state on this phone (not backed up).")
        public static let moreAwayElapsed = Pref<Int64>("app_settings", "more_away_elapsed", nil, reason: "Device, window or boot-session state", reads: [],
            about: "Page and scroll state on this phone (not backed up).")
        public static let statsAwayElapsed = Pref<Int64>("app_settings", "stats_away_elapsed", nil, reason: "Device, window or boot-session state", fallback: .long(-1), reads: ["-1"],
            about: "Page and scroll state on this phone (not backed up).")
        public static let hubAwayElapsed = Pref<Int64>("app_settings", "hub_away_elapsed", nil, reason: "Device, window or boot-session state", fallback: .long(-1), reads: ["-1"],
            about: "Page and scroll state on this phone (not backed up).")
        public static let hubAwayBoot = Pref<Int>("app_settings", "hub_away_boot", nil, reason: "Device, window or boot-session state", fallback: .int(-1), reads: ["-1"],
            about: "Page and scroll state on this phone (not backed up).")
        public static let dashboardEditing = Pref<Bool>("app_settings", "dashboard_editing", nil, reason: "Device, window or boot-session state", fallback: .boolean(false), reads: ["false"],
            about: "Page and scroll state on this phone (not backed up).")
        public static let scooterMenuEditing = Pref<Bool>("app_settings", "scooter_menu_editing", nil, reason: "Device, window or boot-session state", reads: [],
            about: "Page and scroll state on this phone (not backed up).")
        public static let appLanguage = Pref<String>("app_settings", "app_language", nil, reason: "Device, window or boot-session state", fallback: .string(""), reads: ["\"\""],
            about: "Language choice (this phone; Android 13+ keeps it in the system).")
        public static let appLanguageMigrated = Pref<Bool>("app_settings", "app_language_migrated", nil, reason: "Device, window or boot-session state", fallback: .boolean(false), reads: ["false"],
            about: "Language moved to the system setting (this phone only).")
    }

    /// The "profiles" namespace.
    public enum Profiles {
        public static let items = Pref<String>("profiles", "items", .scooters, fallback: .string("[]"), reads: ["\"\"", "\"[]\""],
            about: "The saved scooters (profiles), with their owner identities.")
        public static let active = Pref<String>("profiles", "active", .scooters, fallback: .string(""), reads: ["\"\""],
            about: "The active scooter's profile ID.")
        public static let legacyMigrated = Pref<Bool>("profiles", "legacy_migrated", .scooters, fallback: .boolean(false), reads: ["false"],
            about: "Pre-profile setup was migrated.")
        // The saved scooter text Volt couldn't read, set aside byte for byte (design A, 2.0.8; Android's
        // ScooterProfiles.UNREADABLE): carried by every Scooters backup, never read as scooters. It may hold owner keys,
        // so the iPhone keeps it in the Keychain (SavedScooterList.UNREADABLE_ACCOUNT), never in UserDefaults.
        public static let unreadable = Pref<String>("profiles", "unreadable", .scooters, fallback: .string(""), reads: ["\"\""])
    }

    /// The "scooter" namespace.
    public enum Scooter {
        public static let identity = Pref<String>("scooter", "identity", .scooters, replaceOnly: true, fallback: .string(""), reads: ["\"\""],
            about: "Pre-profile owner identity (old installs; exact restores only).")
        public static let mac = Pref<String>("scooter", "mac", .scooters, replaceOnly: true, fallback: .string(""), reads: ["\"\""],
            about: "Pre-profile scooter address (old installs).")
        public static let serial = Pref<String>("scooter", "serial", .scooters, replaceOnly: true, fallback: .string(""), reads: ["\"\""],
            about: "Pre-profile serial (old installs).")
        public static let lastConnectedMac = Pref<String>("scooter", "last_connected_mac", .scooters, replaceOnly: true, reads: ["expr:old.getString(\"mac\",\"\")"],
            about: "Pre-profile last address (old installs).")
        public static let role = Pref<Int>("scooter", "role", .scooters, replaceOnly: true, fallback: .int(0), reads: ["0"],
            about: "Pre-profile role (old installs).")
    }

    /// The "control_evidence" namespace.
    public enum ControlEvidence {
        public static let entry = PrefFamily<String>("control_evidence", "", .scooterPreferences, perProfile: true, reads: [])
    }

    /// The "onboarding" namespace.
    public enum Onboarding {
        public static let onboardingDone = Pref<Bool>("onboarding", "onboarding_done", .scooters, fallback: .boolean(false), reads: ["false"],
            about: "onboarding_done: setup finished.")
        public static let rerun = Pref<Bool>("onboarding", "rerun", nil, reason: "Setup wizard in progress on this installation", fallback: .boolean(false), reads: ["false"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let importFailed = Pref<Bool>("onboarding", "import_failed", nil, reason: "Setup wizard in progress on this installation", fallback: .boolean(false), reads: ["false"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let connectRequested = Pref<Bool>("onboarding", "connect_requested", nil, reason: "Setup wizard in progress on this installation", fallback: .boolean(false), reads: ["false"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let connectTried = Pref<Bool>("onboarding", "connect_tried", nil, reason: "Setup wizard in progress on this installation", fallback: .boolean(false), reads: ["false"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let nearbyAsked = Pref<Bool>("onboarding", "nearby_asked", nil, reason: "Tied to this installation's Android permission prompts", fallback: .boolean(false), reads: ["false"],
            about: "Page and scroll state on this phone (not backed up).")
        public static let step = Pref<Int>("onboarding", "step", nil, reason: "Setup wizard in progress on this installation", fallback: .int(0), reads: ["0"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let generatedProfileId = Pref<String>("onboarding", "generated_profile_id", nil, reason: "Setup wizard in progress on this installation", fallback: .string(""), reads: ["\"\""],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let madeKeyShown = Pref<String>("onboarding", "made_key_shown", nil, reason: "Setup wizard in progress on this installation", reads: ["null"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let path = Pref<String>("onboarding", "path", nil, reason: "Setup wizard in progress on this installation", fallback: .string("webadb"), reads: ["\"webadb\"", "expr:new File(getFilesDir(),\"missing-export\").getAbsolutePath()", "null"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let profileId = Pref<String>("onboarding", "profile_id", nil, reason: "Setup wizard in progress on this installation", fallback: .string(""), reads: ["\"\"", "null"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let createdProfileId = Pref<String>("onboarding", "created_profile_id", nil, reason: "Setup wizard in progress on this installation", fallback: .string(""), reads: ["\"\"", "null"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let pendingName = Pref<String>("onboarding", "pending_name", nil, reason: "Setup wizard in progress on this installation", reads: ["expr:summary[0]", "null"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let homeStylePick = Pref<String>("onboarding", "home_style_pick", nil, reason: "Setup wizard in progress on this installation", reads: ["null"],
            about: "Setup wizard progress on this phone (not backed up).")
        public static let tick = PrefFamily<Bool>("onboarding", "tick_", nil, reason: "Setup wizard in progress on this installation", fallback: .boolean(false), reads: ["false"],
            about: "Setup wizard ticks (this phone only).")
    }

    /// Every rule, in BackupRegistry's order (its index is BackupRegistry.rules().indexOf).
    public static let rules: [PrefRule] = [
        App.theme.rule,
        App.units.rule,
        App.temperatureUnit.rule,
        App.timeFormat.rule,
        App.statsDensity.rule,
        App.phonePlacement.rule,
        App.mapTileUrl.rule,
        App.mapTileAttribution.rule,
        App.mapTileAttributionUrl.rule,
        App.statsFavouriteOrder.rule,
        App.rideChartKey.rule,
        App.lastRideLabel.rule,
        App.hapticsEnabled.rule,
        App.autoConnect.rule,
        App.backgroundConnection.rule,
        App.keepScreenAwake.rule,
        App.historyEnabled.rule,
        App.phoneGps.rule,
        App.phoneMotion.rule,
        App.mapBasemapEnabled.rule,
        App.mapBasemapExplained.rule,
        App.mapUsgsSwitchAnswered.rule,
        App.justBackBasemap.rule,
        App.developerOptions.rule,
        App.rangeLearnedIntroSeen.rule,
        App.rideAutoStop.rule,
        App.reportDiagnostics.rule,
        App.textScale.rule,
        App.mapStyle.rule,
        App.mapUsgsByDefault.rule,
        App.mapStorageLimitMb.rule,
        App.autoRecordRides.rule,
        App.ridingAutoOpen.rule,
        App.ridingRangeLearningSeen.rule,
        App.autoRecordBackground.rule,
        App.fasterLiveReadings.rule,
        App.fasterVerify.rule,
        App.autoRecordLocationAsked.rule,
        App.autoRecordBackgroundNotice.rule,
        App.chargeAutoRecord.rule,
        App.chargeAutoRecordHold.rule,
        App.rideDiscardPending.rule,
        App.rideChargeWait.rule,
        App.chargeInvite.rule,
        App.estimateTipHidden.rule,
        App.releaseHeld.rule,
        App.releaseOwed.rule,
        App.rideAutoExportRouteCsv.rule,
        App.rideAutoExportJson.rule,
        App.rideAutoExportFolder.rule,
        App.rideAutoExportPending.rule,
        App.rideAutoExportProblem.rule,
        App.rideExportChoice.rule,
        App.rideExportFolderHint.rule,
        App.updateCheckConsented.rule,
        App.updateAutoCheck.rule,
        App.updateAutoLast.rule,
        App.updateAutoTold.rule,
        App.chargeLiveEnabled.rule,
        App.chargeLiveLockDetail.rule,
        App.chargeLiveChip.rule,
        App.keepOnCharging.rule,
        App.keepOnRestore.rule,
        App.keepOnTip.rule,
        App.rideAutoEnds.rule,
        App.rideAutoEndsCounted.rule,
        App.chargeLiveStopped.rule,
        App.chargeLiveUpdateLast.rule,
        App.pollIntervalMs.rule,
        App.statsChartWindow.rule,
        App.statsFavourites.rule,
        App.statsChartFavourites.rule,
        App.rideChartSeries.rule,
        App.chargeChartSeries.rule,
        App.statsGroup.rule,
        App.statsChartGroup.rule,
        App.dashboardColumns.rule,
        App.reportInvite.rule,
        App.connectReport.rule,
        App.euModelsNoteHidden.rule,
        App.dashboardV1.rule,
        App.dashboardSlotV1.rule,
        App.dashboardEmptyExampleV1.rule,
        App.ridingLayoutV1.rule,
        App.ridingPowerScaleV1.rule,
        App.ridingBrightness.rule,
        App.ridingBrightnessFixed.rule,
        App.ridingRotation.rule,
        App.ridingHideStatusBar.rule,
        App.ridingClockSeconds.rule,
        App.ridingVolumeKeys.rule,
        App.ridingBrightnessBand0.rule,
        App.ridingBrightnessBand1.rule,
        App.ridingBrightnessBand2.rule,
        App.ridingBrightnessBand3.rule,
        App.ridingBrightnessBand4.rule,
        App.ridingBrightnessBand5.rule,
        App.ridingBrightnessBand6.rule,
        App.ridingNightVision.rule,
        App.ridingNightSchedule.rule,
        App.ridingNightStartMin.rule,
        App.ridingNightEndMin.rule,
        App.ridingNightRideArea.rule,
        App.homeStyle.rule,
        App.homeStyleChosen.rule,
        App.homeStyleOrigin.rule,
        App.homeWhatsNewShown.rule,
        App.homeWhatsNewRestoredNotice.rule,
        App.homeMomentCharging.rule,
        App.homeMomentRide.rule,
        App.homeMomentRecording.rule,
        App.homeJustBackDismissed.rule,
        App.homeQuickV1.rule,
        App.homeReading1V1.rule,
        App.homeReading2V1.rule,
        App.rideComparison.rule,
        App.rideSelected.rule,
        App.rangeSource.rule,
        App.rangeFollowMode.rule,
        App.chargeCharger.rule,
        App.chargeScheduleOwned.rule,
        App.chargeStartSentNotice.rule,
        App.chargeStartSentScope.rule,
        App.chargeAlerts.rule,
        App.chargeTimeReading.rule,
        App.scooterMenuV1.rule,
        App.chargeAlertState.rule,
        App.maintenanceV1.rule,
        App.maintenanceSeen.rule,
        App.keyBackup.rule,
        App.madeOwnerKey.rule,
        App.setupKeyOffer.rule,
        App.madeKeyOwed.rule,
        App.odometerRecord.rule,
        App.odometerKept.rule,
        App.dashboardRestoreUndoV1.rule,
        App.notificationPrompted.rule,
        App.ownerImportApplied.rule,
        App.lastPage.rule,
        App.moreSection.rule,
        App.scooterSection.rule,
        App.statsSection.rule,
        App.moreWideSectionScroll.rule,
        App.statsQuery.rule,
        App.statsChartQuery.rule,
        App.moreWideMenuScroll.rule,
        App.moreAwayBoot.rule,
        App.statsAwayBoot.rule,
        App.moreAwayElapsed.rule,
        App.statsAwayElapsed.rule,
        App.hubAwayElapsed.rule,
        App.hubAwayBoot.rule,
        App.dashboardEditing.rule,
        App.scooterMenuEditing.rule,
        App.appLanguage.rule,
        App.appLanguageMigrated.rule,
        Profiles.items.rule,
        Profiles.active.rule,
        Profiles.legacyMigrated.rule,
        Profiles.unreadable.rule,
        Scooter.identity.rule,
        Scooter.mac.rule,
        Scooter.serial.rule,
        Scooter.lastConnectedMac.rule,
        Scooter.role.rule,
        ControlEvidence.entry.rule,
        Onboarding.onboardingDone.rule,
        Onboarding.rerun.rule,
        Onboarding.importFailed.rule,
        Onboarding.connectRequested.rule,
        Onboarding.connectTried.rule,
        Onboarding.nearbyAsked.rule,
        Onboarding.step.rule,
        Onboarding.generatedProfileId.rule,
        Onboarding.madeKeyShown.rule,
        Onboarding.path.rule,
        Onboarding.profileId.rule,
        Onboarding.createdProfileId.rule,
        Onboarding.pendingName.rule,
        Onboarding.homeStylePick.rule,
        Onboarding.tick.rule,
    ]

    /// BackupRegistry.rule: the one rule for a stored key, or nil for an unregistered key. The iPhone's own settings
    /// (iPhoneRules) come after Android's.
    public static func rule(_ namespace: String, _ key: String) -> PrefRule? {
        index(namespace, key).map { $0 < rules.count ? rules[$0] : iPhoneRules[$0 - rules.count] }
    }

    /// The iPhone's own settings, which Android's BackupRegistry doesn't have (IOS-ANDROID-DIFFERENCES.md): stored,
    /// backed up and restored like Android's under their rules; Android doesn't read them.
    public enum IPhone {
        /// Apple's map under the ride maps' routes (the iPhone's basemap switch).
        public static let mapAppleEnabled = Pref<Bool>("app_settings", AppleMaps.enabledKey, .preferences, fallback: .boolean(false), reads: [])
        /// Map on Home's last ride: Apple's map under the Just back card's route (the iPhone's card switch).
        public static let mapAppleCard = Pref<Bool>("app_settings", AppleMaps.cardKey, .preferences, fallback: .boolean(false), reads: [])
        /// The rider agreed to Apple's maps (the iPhone's online map consent).
        public static let mapAppleExplained = Pref<Bool>("app_settings", AppleMaps.explainedKey, .preferences, fallback: .boolean(false), reads: [])
    }

    /// The iPhone's own rules, in a list of their own so `rules` stays Android's BackupRegistry rule for rule.
    public static let iPhoneRules: [PrefRule] = [IPhone.mapAppleEnabled.rule, IPhone.mapAppleCard.rule, IPhone.mapAppleExplained.rule]

    /// The rule's position in BackupRegistry's order, or nil.
    public static func index(_ namespace: String, _ key: String) -> Int? {
        if let known = indexes.answer(namespace, key) { return known }
        let found = indexAfresh(namespace, key)
        indexes.keep(namespace, key, found)
        return found
    }

    /// `rules` never changes, so each name's answer is kept: every stored setting read asks it (Dec 3 2026: 8% of the
    /// app tests' main thread went to this search).
    private static let indexes = KnownIndexes()
    private final class KnownIndexes: @unchecked Sendable {
        private var known: [String: [String: Int?]] = [:]
        private let lock = NSLock()
        /// nil: not asked yet; .some(nil): no rule matches.
        func answer(_ namespace: String, _ key: String) -> Int?? {
            lock.lock(); defer { lock.unlock() }
            guard let forNamespace = known[namespace], let entry = forNamespace[key] else { return nil }
            return .some(entry)
        }
        func keep(_ namespace: String, _ key: String, _ index: Int?) {
            lock.lock(); defer { lock.unlock() }
            known[namespace, default: [:]][key] = .some(index)
        }
    }

    static func indexAfresh(_ namespace: String, _ key: String) -> Int? {
        var found: Int?
        // Android's rules, then the iPhone's own (their index runs on past Android's).
        for (i, rule) in (rules + iPhoneRules).enumerated() where rule.namespace == namespace && rule.matches(key) {
            precondition(found == nil, "Two backup rules match \(namespace)/\(key)")
            found = i
        }
        return found
    }

    /// BackupRegistry.validateTypes' bound on the text size a backup may carry: finite, 0.5 to 3.
    public static func validTextScale(_ scale: Float) -> Bool { scale.isFinite && scale >= 0.5 && scale <= 3 }

    /// Keys that mean nothing on an iPhone. They are still stored and round-tripped under Android's names, so a backup
    /// made here restores them on Android unchanged. Key or prefix, with why.
    public static let androidOnly: [String: String] = [
        "riding_brightness_band0": "Volt auto's learned levels for Android's light sensor; iOS gives apps no light sensor",
        "riding_brightness_band1": "Volt auto's learned levels for Android's light sensor; iOS gives apps no light sensor",
        "riding_brightness_band2": "Volt auto's learned levels for Android's light sensor; iOS gives apps no light sensor",
        "riding_brightness_band3": "Volt auto's learned levels for Android's light sensor; iOS gives apps no light sensor",
        "riding_brightness_band4": "Volt auto's learned levels for Android's light sensor; iOS gives apps no light sensor",
        "riding_brightness_band5": "Volt auto's learned levels for Android's light sensor; iOS gives apps no light sensor",
        "riding_brightness_band6": "Volt auto's learned levels for Android's light sensor; iOS gives apps no light sensor",
        "app_language": "Android's in-app language choice; iOS sets an app's language in Settings",
        "app_language_migrated": "Android's in-app language migration",
        "notification_prompted": "Android's notification permission prompt",
        "auto_record_location_asked": "Android's background location prompt",
        "nearby_asked": "Android's nearby devices permission prompt",
        "ride_auto_export_folder": "An Android storage folder grant",
        "ride_export_folder_hint": "An Android storage folder grant",
        "charge_live_update_last": "Android's Live Update support verdict",
        "owner_import_applied": "An import from Android's owner key capture tools",
        "path": "The owner key capture path picked in Android's setup",
    ]

    /// Entries that hold an owner key or owner identity. The iPhone keeps owner keys only in the device-only Keychain
    /// (OwnerKeyStore), so Prefs and UserDefaultsPrefStorage refuse to read or write these: a backup restore must turn
    /// Android's profiles into SavedScooter records plus Keychain entries, never write them through Prefs.
    /// "namespace/key", with what it holds.
    public static let secret: [String: String] = [
        "profiles/items": "ScooterProfiles' list: each scooter's owner identity (its key) with its name, MAC and serial",
        "scooter/identity": "The pre-profile setup's owner identity (its key)",
        "profiles/unreadable": "Saved scooter text set aside, byte for byte: Android's may hold owner keys",
    ]

    /// Android read sites the exporter can't tie to a key (a variable, an array element, a helper's parameter, or a
    /// getX that isn't a preference), exactly as ios/Parity/prefs-v1.json's "unresolvedReads" lists them, with what each
    /// reads. Checked by hand; a new one fails PrefsParityTests until it is listed here and its keys' defaults checked.
    public static let unscannedReads: [String: String] = [
        "ChargeBar: getFloat(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE, current)": "An accessibility action's argument, not a preference",
        "DragSheet: getFloat(0, .6f)": "A typed array's attribute, not a preference",
        "DashboardConfig: getBoolean(emptyExampleKey, false)": "dashboard_empty_example_v1_<profile>: absent reads false (not added yet)",
        "DashboardConfig: getString(slotKeyPrefix + index, null)": "dashboard_slot_v1_<profile>_<slot>: absent",
        "DashboardConfig: getString(storageKey, null)": "dashboard_v1_<profile>: absent (the Home preset)",
        "DashboardScreen: getString(key, null)": "HomeQuickActions' and HomeReadings' per-scooter keys through a reader: absent",
        "DashboardScreen: getString(restoreUndoKey, \"\")": "dashboard_restore_undo_v1_<profile> (this phone only): absent reads \"\"",
        "HomeReadingsEditor: getString(key, null)": "home_reading_1_v1_ / home_reading_2_v1_<profile>: absent (HomeReadings' defaults)",
        "MaintenanceNotices: getString(key, null)": "maintenance_v1_ / maintenance_seen_<profile> through MaintenanceStore: absent",
        "MoreScreen: getBoolean(key, fallback)": "Settings switch rows: each caller passes the key and its default, the same as the key's direct reads",
        "MoreScreen: getInt(key, fallback)": "Night vision's custom times: riding_night_start_min 1200, riding_night_end_min 420 (NightSchedule)",
        "MoreScreen: getString(key, fallback)": "Settings choice rows (segmentedField): units mi, temperature_unit c, time_format system, theme dark, stats_density comfortable; night vision rows",
        "OnboardingScreen: getString(key, null)": "Setup's own keys in the onboarding namespace: absent",
        "RidesScreen: getBoolean(key, fallback)": "Ride settings switches: each caller passes the key and its default",
        "RidingBrightness: getFloat(BAND_KEYS[band], 0)": "riding_brightness_band0-6 (this phone only): absent reads 0",
        "RidingDisplay: getFloat(key, fallback)": "RidingBrightness' store: riding_brightness_fixed with BrightnessCurve's default",
        "RidingDisplay: getString(key, fallback)": "RidingBrightness and RidingRotation's store: riding_brightness phone, riding_rotation lock",
        "ScooterService: getString(key, null)": "MaintenanceStore's reader: maintenance_v1_<profile>: absent",
    ]

    /// Fallbacks checked by hand where Android's readers have no getX default to export: key, and the Java that reads it.
    public static let handChecked: [String: String] = [
        "home_style_chosen": "BackupArchive and HomeStylePrefs: Boolean.TRUE.equals(stored), so a missing key is false",
    ]

    /// Keys Android no longer reads or writes, registered so older backups that hold them restore them.
    public static let retired = ["phone_placement", "developer_options", "scooter_menu_v1_", "scooter_menu_editing"]
}
