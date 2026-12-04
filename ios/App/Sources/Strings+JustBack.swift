// Clean Home's Just back moment's words (HubText's Just back section), under Android's keys.

import Foundation
import VoltKit

extension L {
    /// HubText.justBackEnded: "Ride ended just now", "Ride ended 12 minutes ago".
    static func justBackEnded(_ minutes: Int64) -> String {
        minutes < 1 ? TextCatalog.string("home_just_back_ended_now") : TextCatalog.plural("home_just_back_ended_minutes", Int(minutes), Int(minutes))
    }
    /// HubText.justBackClose: the round X's name.
    static var justBackClose: String { TextCatalog.string("home_just_back_close") }
    /// The three tiles' names: Ride time, Avg speed, Battery.
    static var justBackRideTime: String { TextCatalog.string("riding_label_ride_time") }
    static var justBackAvgSpeed: String { TextCatalog.string("rides_tile_avg_speed") }
    static var justBackBattery: String { TextCatalog.string("hub_just_back_battery") }
    /// HubText.justBackRideTimeValue: "45s", "24m", "1h 02m" (whole units, rounded down).
    static func justBackRideTimeValue(_ ms: Int64) -> String {
        let seconds = max(0, ms) / 1000
        if seconds < 60 { return TextCatalog.string("hub_just_back_time_seconds", String(seconds)) }
        let minutes = seconds / 60
        if minutes < 60 { return TextCatalog.string("hub_just_back_time_minutes", String(minutes)) }
        let rest = minutes % 60
        return TextCatalog.string("hub_just_back_time_hours", String(minutes / 60), (rest < 10 ? "0" : "") + String(rest))
    }
    /// HubText.justBackRideTimeSpoken: "45 seconds", "20 minutes", "1 hour", "1 hour 2 minutes".
    static func justBackRideTimeSpoken(_ ms: Int64) -> String {
        let seconds = Int(max(0, ms) / 1000)
        if seconds < 60 { return TextCatalog.plural("hub_just_back_time_spoken_seconds", seconds, seconds) }
        let minutes = seconds / 60
        if minutes < 60 { return TextCatalog.plural("hub_just_back_time_spoken_minutes", minutes, minutes) }
        let hours = minutes / 60, rest = minutes % 60
        let spokenHours = TextCatalog.plural("hub_just_back_time_spoken_hours", hours, hours)
        return rest == 0 ? spokenHours
            : TextCatalog.string("hub_just_back_time_spoken_hours_minutes", spokenHours, TextCatalog.plural("hub_just_back_time_spoken_minutes", rest, rest))
    }
    /// HubText.justBackSpoken: "Ride ended 12 minutes ago, 6.2 mi. Opens the ride."
    static func justBackSpoken(_ minutes: Int64, distance: String) -> String {
        minutes < 1 ? TextCatalog.string("hub_just_back_spoken_now", distance)
            : TextCatalog.plural("hub_just_back_spoken_minutes", Int(minutes), Int(minutes), distance)
    }
    /// HubText.momentRide: Settings › Home style's switch for Just back.
    static var momentRide: String { TextCatalog.string("home_moment_ride") }
}
