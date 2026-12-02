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
}

/// Android's words for the connection settings and the paused status, from the text catalog under Android's names.
public enum ConnectionWords {
    public static var section: String { TextCatalog.string("more_prefs_connection") }
    public static var autoConnect: String { TextCatalog.string("more_prefs_auto_connect") }
    public static var background: String { TextCatalog.string("more_prefs_background") }
    public static var backgroundSub: String { TextCatalog.string("more_prefs_background_sub") }
    /// BleController.suspend's status once the ten-second stop ends the connection.
    public static var paused: String { TextCatalog.string("ble_status_paused") }
    public static var disconnected: String { TextCatalog.string("ble_status_disconnected") }
}
