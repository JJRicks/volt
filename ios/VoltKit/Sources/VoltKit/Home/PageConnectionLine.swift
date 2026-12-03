// The connection line in a page's header (Android's HubPages.headerConnectionLine and MainActivity's connectionTitle):
// between the back link and the title, shown only while the scooter is not connected, never on Settings and its pages.
// Home keeps its own line (HomeStatusLine). Its words: "Connecting" with a spinner, "Disconnected · last seen 2:49 AM"
// with the narrow ladder MainActivity.connectionRungs gives, and a tap opens the connection's details.

import Foundation

extension HubPages {
    /// headerConnectionLine: Home always shows its own line; Settings and its pages never; any other page only while not
    /// connected (ready), so a connected page's header is the back link and the title.
    public static func headerConnectionLine(_ page: String?, connected: Bool) -> Bool {
        let id = canonical(page)
        if id == home { return true }
        if appPage(id) { return false }
        return !connected
    }
}

public enum PageConnectionLine {
    /// The state word: connecting (MainActivity's main_lock_connecting, beside its spinner) or disconnected.
    public static func state(connecting: Bool) -> String {
        TextCatalog.string(connecting ? "main_lock_connecting" : "ble_status_disconnected")
    }

    /// The line's ladder, full line first (MainActivity.connectionRungs for a line that isn't connected): the words
    /// "last seen" drop before the time does, then the time, then the short word. `lastSeen` is the shown time (recent).
    public static func rungs(connecting: Bool, lastSeen: String?) -> [String] {
        let state = state(connecting: connecting)
        if connecting { return [state] }
        guard let lastSeen, !lastSeen.isEmpty else { return [state, TextCatalog.string("ble_status_disconnected_short")] }
        return [TextCatalog.string("main_status_last_seen", state, lastSeen), TextCatalog.string("main_status_last_seen_short", state, lastSeen),
                state, TextCatalog.string("ble_status_disconnected_short")]
    }

    /// The spoken form: the state, the last connection's full date and time when not connecting, and "Connection details".
    public static func spoken(connecting: Bool, lastSeenFull: String?) -> String {
        let state = state(connecting: connecting)
        if !connecting, let lastSeenFull, !lastSeenFull.isEmpty { return TextCatalog.string("main_status_description_last", state, lastSeenFull) }
        return TextCatalog.string("main_status_description", state)
    }
}
