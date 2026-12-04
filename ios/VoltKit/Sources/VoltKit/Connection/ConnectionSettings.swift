// Android's connection settings and their words (MoreScreen's My scooters › Connection & recording), under Android's
// preference names and defaults so a later backup restore maps one to one. The words come from the text catalog and are
// checked against Android's by ios/Parity/connection-v1.json.

import Foundation

public enum ConnectionSettings {
    /// Android's auto_connect: connect to the active scooter when Volt opens. On by default.
    public static let autoConnectKey = PrefsRegistry.App.autoConnect.name
    public static let autoConnectDefault = PrefsRegistry.App.autoConnect.defaultValue!
    /// Android's background_connection (ScooterService.BACKGROUND_CONNECTION): stay connected out of sight. Off by default.
    public static let backgroundConnectionKey = PrefsRegistry.App.backgroundConnection.name
    public static let backgroundConnectionDefault = PrefsRegistry.App.backgroundConnection.defaultValue!

    /// Read through the settings store (Prefs), as auto_connect is.
    public static func backgroundConnection(_ defaults: UserDefaults) -> Bool {
        Prefs(UserDefaultsPrefStorage(defaults)).get(PrefsRegistry.App.backgroundConnection) ?? backgroundConnectionDefault
    }

    // MARK: Telemetry refresh (Android's poll_interval_ms)

    /// MoreScreen.telemetryRate's choices, in its order: 2, 5 and 10 seconds.
    public static let refreshChoicesMs: [Int] = [2000, 5000, 10000]
    /// The stored value as BleController and MoreScreen read it (getInt("poll_interval_ms", 2000)): whatever is stored,
    /// Android's default when nothing is.
    public static func refreshMs(_ defaults: UserDefaults) -> Int {
        Prefs(UserDefaultsPrefStorage(defaults)).get(PrefsRegistry.App.pollIntervalMs) ?? 2000
    }
    /// The owner's choice, saved under Android's key at once (MoreScreen.telemetryRate's putInt).
    public static func setRefreshMs(_ defaults: UserDefaults, _ ms: Int) {
        Prefs(UserDefaultsPrefStorage(defaults)).set(PrefsRegistry.App.pollIntervalMs, ms)
    }
    /// The choice the dialog selects: the one equal to the stored value, else the first (MoreScreen.telemetryRate).
    public static func refreshChoice(_ storedMs: Int) -> Int { refreshChoicesMs.firstIndex(of: storedMs) ?? 0 }
    /// The row's value: whole seconds of the stored value (Fmt.integer(poll_interval_ms / 1000)) and the unit.
    public static func refreshValue(_ storedMs: Int) -> String {
        TextCatalog.string("fmt_quantity", String(storedMs / 1000), TextCatalog.string("more_unit_second"))
    }
    /// BleController.pollTick: the battery reads go out when this long has passed since the last ones, the stored value
    /// bounded to 2 to 10 s, and every 2 s while a recording (a ride, a charge, a measuring hold) runs. Read at every
    /// tick, so a change applies at the next one. The status read (0x70) goes out at every tick whatever it says.
    public static func batteryReadIntervalMs(storedMs: Int, recording: Bool) -> Int64 {
        if recording { return 2000 }
        return Int64(max(2000, min(10000, storedMs)))
    }
}

/// Android's words for the connection settings and the paused status, from the text catalog under Android's names.
public enum ConnectionWords {
    public static var section: String { TextCatalog.string("more_prefs_connection") }
    public static var autoConnect: String { TextCatalog.string("more_prefs_auto_connect") }
    public static var background: String { TextCatalog.string("more_prefs_background") }
    public static var backgroundSub: String { TextCatalog.string("more_prefs_background_sub") }
    /// BleController.suspend's status once the ten-second stop ends the connection.
    public static var paused: String { TextCatalog.string("ble_status_paused") }
    /// The Telemetry refresh row and its dialog (MoreScreen.telemetryRate): the title, the note, the three choices.
    public static var refresh: String { TextCatalog.string("more_prefs_refresh") }
    public static var refreshRides: String { TextCatalog.string("more_refresh_rides") }
    public static var refreshChoices: [String] {
        [TextCatalog.string("more_refresh_2"), TextCatalog.string("more_refresh_5"), TextCatalog.string("more_refresh_10")]
    }
    public static var disconnected: String { TextCatalog.string("ble_status_disconnected") }
}
