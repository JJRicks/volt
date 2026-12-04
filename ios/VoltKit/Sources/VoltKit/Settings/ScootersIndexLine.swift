// Settings' My scooters line (MoreScreen.scootersLine, refreshProfiles): with no saved scooter, how to begin; else the
// scooter's name and its connection in Android's three words, "UT5 MAX · connected", "· connecting" or "· not
// connected". While simulating, the name is the simulated model's (display only; the stored name is untouched).

public enum ScootersIndexLine {
    /// BleController's state as the line names it: ready, DISCONNECTED, or anything between (connecting).
    public enum Link: Equatable, Sendable { case connected, connecting, disconnected }

    /// MoreScreen.scootersLine: more_index_add with none saved, else more_index_status(name, link).
    public static func text(none: Bool, name: String, link: Link) -> String {
        if none { return TextCatalog.string("more_index_add") }
        return TextCatalog.string("more_index_status", name, words(link))
    }

    /// refreshProfiles' link: more_link_connected, more_link_disconnected or more_link_connecting.
    public static func words(_ link: Link) -> String {
        switch link {
        case .connected: return TextCatalog.string("more_link_connected")
        case .disconnected: return TextCatalog.string("more_link_disconnected")
        case .connecting: return TextCatalog.string("more_link_connecting")
        }
    }
}
