// Parity lane P4's words (All rides' record card, Recording settings' first card): the catalog under Android's keys.

import Foundation
import VoltKit

extension L {
    /// RidesScreen's record button on All rides.
    static var ridesStartRecording: String { TextCatalog.string("rides_start_recording") }
    /// RidesScreen's start label while the last ride's phone files are still being written.
    static var ridesSavingSensors: String { TextCatalog.string("rides_saving_sensors_button") }
    /// MoreScreen.recording: the switch that lets Record rides automatically also start while Volt is in the background
    /// (HubText.recordInBackground), and the note under it (recordInBackgroundNote).
    static var recordInBackground: String { TextCatalog.string("hub_recording_auto_background") }
    /// iPhone wording (#775 r1 F01): such a ride's route starts once Volt comes on screen (PhoneSensors.cameOnScreen, for
    /// a ride iOS relaunched in the background), where Android's never gets one.
    static var recordInBackgroundNote: String { TextCatalog.string("ios_recording_auto_background_note") }
}
