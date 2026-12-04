// Parity lane P4's words (All rides' record card, Recording settings' first card): the catalog under Android's keys.

import Foundation
import VoltKit

extension L {
    /// RidesScreen's record button on All rides.
    static var ridesStartRecording: String { TextCatalog.string("rides_start_recording") }
    /// MoreScreen.recording: the switch that lets Record rides automatically also start while Volt is in the background
    /// (HubText.recordInBackground), and the note under it (recordInBackgroundNote).
    static var recordInBackground: String { TextCatalog.string("hub_recording_auto_background") }
    static var recordInBackgroundNote: String { TextCatalog.string("hub_recording_auto_background_note") }
}
