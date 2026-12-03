// The Live Activity's data, compiled into both the app and the VoltLive extension. The extension only draws: the app
// works out every word, number and symbol (VoltKit's OngoingNotice, Android's notice 71) and puts them here. No VoltKit,
// no Bluetooth, no settings on this side. The state stays far under ActivityKit's 4 KB.

import ActivityKit
import Foundation

struct VoltLiveAttributes: ActivityAttributes {
    /// What the activity is for, and its one owner: "ride:<ride id>" or "hold:<scooter id>". One activity per key.
    var key: String

    struct ContentState: Codable, Hashable {
        /// OngoingNotice.Kind's raw value (the icon and the layout follow it).
        var kind: String
        /// SF Symbol for the state, chosen by the app.
        var symbol: String
        var title: String
        var text: String?
        /// The ride clock counts up from here; nil when no clock shows.
        var clockStart: Date?
        /// A ride's phone data being saved: an indeterminate bar, no button.
        var saving: Bool
        /// The compact form's one reading ("7.5 mi", "82%", "7 min"); nil to show the clock or nothing.
        var reading: String?
        /// The one action (OngoingNotice.Action's raw value) and its button words; no button when the label is nil.
        var action: String
        var actionLabel: String?
        /// What VoiceOver says for the button ("Stop recording, Ride recording is active").
        var actionAccessibility: String?
        /// Shown once iOS marks the activity stale (Volt stopped running: the link is lost and iOS suspended it), in
        /// Android's words for a lost link; no reading is shown as current then, and the clock stops running.
        var staleTitle: String
        var staleText: String
        /// The scooter's shown name (never a serial, an address or a key).
        var scooterName: String
        /// VoiceOver's reading of the whole activity, with units in words.
        var accessibility: String
    }
}
