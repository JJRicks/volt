// What Android's ongoing notice (ScooterService.notification(), notice 71) says while Volt holds the scooter: which hold
// it speaks for when several are active, its title, its text, the ride clock, the saving bar and the one action it
// offers. Pure: the app gathers the facts and draws the result (on the iPhone, as a Live Activity). Each rule cites the
// Java it follows (ScooterService.java, notification(), Dec 2 2026).

import Foundation

public enum OngoingNotice {
    /// Which hold the notice speaks for, in Android's order (the first that applies wins).
    public enum Kind: String, Sendable, CaseIterable {
        /// A sounding battery alarm, then a watched charge (battery alerts: a later iPhone pull request).
        case alarm, watching
        case measuring, testing
        /// A charge recording (not on the iPhone yet).
        case chargeRecording
        case savingRide, rideActive, rideAttention
        /// Phone sensor storage failing while recording (no phone sensors on the iPhone yet).
        case sensorsAttention
        case scooterOff, connected
        /// Nothing to name: Android's title is "Volt" with Bluetooth's own line.
        case idle
    }

    /// The notice's one action (its intent's action string on Android).
    public enum Action: String, Sendable {
        case stopChargeAlarm = "STOP_CHARGE_ALARM", stopAlertWatch = "STOP_ALERT_WATCH", scheduleChargeNow = "SCHEDULE_CHARGE_NOW"
        case cancelScheduleTest = "CANCEL_SCHEDULE_TEST", stopChargeRecording = "STOP_CHARGE_RECORDING"
        case stopRecording = "STOP_RECORDING", disconnect = "DISCONNECT"
    }

    /// What the app knows now. Words the app already has in Android's form come in as text (the test's phase, the
    /// recording's problem, the charge recording's status, Bluetooth's line); the rest is facts.
    public struct Facts: Equatable, Sendable {
        /// Charge done by's measuring window is open (chargeMeasure.active()), arming, and its whole minutes left.
        public var measureActive = false, measureArming = false, measureMinutesLeft = 0
        /// The schedule test's phase in words (scheduleTestStatus()), nil with no test running; ending: its last phase.
        public var testStatus: String?, testEnding = false
        public var chargeRecording = false, chargeReconnecting = false, chargeStatus: String?
        /// A ride's phone sensors are being saved after it (phoneSaving()).
        public var phoneSaving = false
        public var recording = false
        /// The recording's problem in words (HubText.recordingError), nil while it records normally.
        public var recordingError: String?
        /// The ride's distance so far and when it began (nil / 0 when unknown), and the units preference.
        public var rideDistanceKm: Double?, rideStartWallMs: Int64 = 0, units = "mi"
        /// Phone sensor storage failing (phoneStatus starts with "Phone sensor storage").
        public var sensorWarning = false
        /// Battery alerts (not on the iPhone yet): the alarm's and the watch's words.
        public var alarming = false, alarmTitle = "", alarmText = ""
        public var watching = false, watchTitle = "", watchText = ""
        /// The link: ready and switched off but answering (BleController.scooterOffShown), linked (authenticated).
        public var scooterOffShown = false, linked = false
        /// The selected scooter's shown name ("" for none) and its battery while that reading is live (nil otherwise).
        public var scooterName = "", battery: Double?
        /// Bluetooth's own line when not linked (ble.displayMessage()).
        public var displayMessage: String?
        public init() {}
    }

    public struct Content: Equatable, Sendable {
        public var kind: Kind
        public var title: String
        public var text: String?
        /// The ride clock counts from here (setWhen + setUsesChronometer), nil when it doesn't show.
        public var clockStartWallMs: Int64?
        /// The saving ride's indeterminate bar.
        public var progressIndeterminate: Bool
        public var action: Action
        /// The action's button words, nil when no button shows (saving, arming, a test ending).
        public var actionLabel: String?
    }

    public static func content(_ f: Facts) -> Content {
        // boolean measuring = chargeMeasure.active() && !isChargeRecording() && !isRecording() && !phoneSaving();
        let measuring = f.measureActive && !f.chargeRecording && !f.recording && !f.phoneSaving
        // String testStatus = measuring || isRecording() || phoneSaving() ? null : scheduleTestStatus();
        let testStatus: String? = measuring || f.recording || f.phoneSaving ? nil : f.testStatus
        let testing = testStatus != nil
        // alarming = !measuring && !testing && alarmPlaying() && !isChargeRecording() && !isRecording() && !phoneSaving();
        let alarming = !measuring && !testing && f.alarming && !f.chargeRecording && !f.recording && !f.phoneSaving
        // watching = !measuring && !testing && alertWatchShown();
        let watching = !measuring && !testing && f.watching
        var kind: Kind
        var title: String
        if alarming { kind = .alarm; title = f.alarmTitle }
        else if watching { kind = .watching; title = f.watchTitle }
        else if measuring { kind = .measuring; title = t("service_notice_measuring") }
        else if testing { kind = .testing; title = t("service_notice_testing") }
        else if f.chargeRecording {
            kind = .chargeRecording
            title = t(f.chargeReconnecting ? "service_notice_charge_reconnecting" : "service_notice_charge_active")
        } else if f.phoneSaving { kind = .savingRide; title = t("service_notice_saving_ride") }
        else if f.recording {
            kind = f.recordingError == nil ? .rideActive : .rideAttention
            title = t(f.recordingError == nil ? "service_notice_ride_active" : "service_notice_ride_attention")
        }
        // Switched off but answering: Scooter off, as Home says. (ble.ready() is implied by the app's fact.)
        else if f.scooterOffShown { kind = .scooterOff; title = t("ble_status_scooter_off") }
        else if f.linked { kind = .connected; title = t("service_notice_connected") }
        else { kind = .idle; title = t("app_name") }

        // RideStore.Summary ride = isRecording() && recordingError == null && !isChargeRecording() && !phoneSaving() ? ... : null;
        let rideShown = f.recording && f.recordingError == nil && !f.chargeRecording && !f.phoneSaving
        var text: String?
        if alarming { text = f.alarmText }
        else if watching { text = f.watchText }
        else if measuring {
            text = f.measureArming ? t("service_test_arming") : TextCatalog.string("service_notice_measuring_text", String(f.measureMinutesLeft))
        } else if testing { text = TextCatalog.string("service_notice_testing_text", testStatus!) }
        else if f.chargeRecording { text = f.chargeStatus }
        else if f.phoneSaving { text = nil }
        else if f.recording {
            text = f.recordingError == nil ? (rideShown ? distanceText(f.rideDistanceKm, units: f.units) : nil) : f.recordingError
        } else if f.linked { text = connectedText(f.scooterName, f.battery) }
        else { text = f.displayMessage }

        // boolean sensorWarning = isRecording() && phoneStatus().startsWith("Phone sensor storage");
        if f.recording && f.sensorWarning {
            kind = .sensorsAttention
            title = t("service_notice_sensors_attention")
            text = t("service_notice_sensors_not_saving")
        }

        // if (ride != null && ride.startWallMs > 0) builder.setWhen(ride.startWallMs).setShowWhen(true).setUsesChronometer(true);
        let clock: Int64? = rideShown && f.rideStartWallMs > 0 ? f.rideStartWallMs : nil
        let testEnding = testing && f.testEnding
        let action: Action = alarming ? .stopChargeAlarm : watching ? .stopAlertWatch : measuring ? .scheduleChargeNow
            : testing ? .cancelScheduleTest : f.chargeRecording ? .stopChargeRecording : f.recording ? .stopRecording : .disconnect
        // if (!phoneSaving() && !(measuring && chargeMeasure.arming()) && !testEnding) builder.addAction(...)
        let shows = !f.phoneSaving && !(measuring && f.measureArming) && !testEnding
        let label: String? = !shows ? nil : t(alarming ? "service_action_stop" : watching ? "service_action_stop_watching"
            : measuring ? "service_action_schedule_now" : testing ? "service_action_cancel_test"
            : f.chargeRecording ? "service_action_stop_charge" : f.recording ? "service_action_stop_recording" : "service_action_disconnect")
        return Content(kind: kind, title: title, text: text, clockStartWallMs: clock, progressIndeterminate: f.phoneSaving,
                       action: action, actionLabel: label)
    }

    /// rideDistanceText: one decimal, in the units preference; nil without a distance.
    public static func distanceText(_ km: Double?, units: String) -> String? {
        guard let km else { return nil }
        return RideText.distance(km, units: units, decimals: 1).text
    }

    /// connectedText: "UT5 MAX · 82%", the name alone without a live battery reading, "Scooter" without a name.
    public static func connectedText(_ name: String, _ battery: Double?) -> String {
        let shown = name.isEmpty ? t("service_notice_scooter") : name
        guard let battery, battery.isFinite else { return shown }
        return TextCatalog.string("service_notice_scooter_battery", shown, String(JavaMath.round(battery)))
    }

    private static func t(_ key: String) -> String { TextCatalog.string(key) }
}
