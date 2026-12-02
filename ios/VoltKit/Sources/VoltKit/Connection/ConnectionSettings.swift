// Android's connection settings and their words (MoreScreen's My scooters › Connection & recording), under Android's
// preference names and defaults so a later backup restore maps one to one. English only for now; the words are checked
// against Android's catalog by ios/Parity/connection-v1.json.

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
}

/// Android's English for the connection settings and the paused status.
public enum ConnectionWords {
    /// more_prefs_connection
    public static let section = "Connection & recording"
    /// more_prefs_auto_connect
    public static let autoConnect = "Connect automatically"
    /// more_prefs_background
    public static let background = "Stay connected in background"
    /// more_prefs_background_sub
    public static let backgroundSub = "Recordings stay connected, and so do Live charging and charge alerts during a charge"
    /// ble_status_paused: BleController.suspend's status once the ten-second stop ends the connection.
    public static let paused = "Paused in background"
    /// ble_status_disconnected
    public static let disconnected = "Disconnected"
}
