// The Live Activity's data, compiled into both the app and the VoltLive extension. The extension only draws: the app
// works out every word, number and symbol (VoltKit's OngoingNotice, Android's notice 71) and puts them here. No VoltKit,
// no Bluetooth, no settings on this side. The state stays far under ActivityKit's 4 KB.

import ActivityKit
import Foundation

struct VoltLiveAttributes: ActivityAttributes {
    /// The scooter it holds, "volt:<scooter id>". One activity per key.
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
        /// The button's narrower words, in order ("Stop recording", then "Stop", for "Stop charge recording"): drawn when
        /// the full words would make the lock screen card too tall (the narrow-label ladder); nil for none.
        var actionLabelNarrow: [String]? = nil
        /// What VoiceOver says for the button ("Stop recording, Ride recording is active").
        var actionAccessibility: String?
        /// Shown once iOS marks the activity stale (no update for a while: Volt is asleep or the link is lost) or the
        /// link is down: what is known, never a reading drawn as current. "7.5 mi · last seen 9:41 PM" while the link
        /// was up at the last update, "Disconnected" once it really dropped (a ride keeps its last-seen distance).
        var staleTitle: String
        var staleText: String
        /// The stale words' narrow rung ("3.0 mi · 21:58"), drawn when the full words would wrap; nil for none.
        var staleTextShort: String?
        /// A ride being recorded: its stale form keeps the title, the running clock and Stop recording (Android's notice
        /// keeps them whatever the link does); only the distance shows as not confirmed (staleText).
        var staleKeeps: Bool
        /// The scooter's link was down when this was sent: drawn as the stale form at once.
        var linkDown: Bool
        /// A ride whose link is down with an automatic end counting down: that end (the "Ride ended automatically"
        /// notice's time). The clock stops there, and the activity's stale date is set to it, so once it has come the
        /// stale form shows the ride ended (`endedTitle`, no Stop) even if Volt never runs again.
        var plannedEnd: Date?
        var endedTitle: String?
        /// The scooter's shown name (never a serial, an address or a key).
        var scooterName: String
        /// VoiceOver's reading of the whole activity (the ride's elapsed time included), with units in words; and of
        /// the stale form.
        var accessibility: String
        var staleAccessibility: String
        /// With a ride clock, VoiceOver's reading in two parts around the running time (drawn as a timer text, so the
        /// spoken time runs with the drawn one): before it, and after it (fresh and stale forms).
        var spokenBefore: String?
        var spokenAfter: String?
        var staleSpokenAfter: String?
        /// Live charging's bar (ChargeLiveUpdate, Android 16's ProgressStyle): the level on a 0-100 track, nil for no bar;
        /// the fill's role (ChargeLiveUpdate.Role: CHARGING red, HELD orange, STALE grey); the charge limit (the track
        /// past it greyed, its point green) and a battery alert's level (an orange point), nil for none.
        var barLevel: Int?
        var barRole: String?
        var barLimit: Int?
        var barAlert: Int?
        /// The dial (ChargeLiveDial): a fresh level while charging or waiting, and its number as shown ("72%"); nil
        /// when the level isn't known right now (no dial then: the title says what is known).
        var dialPercent: Int?
        var dialText: String?
    }
}
