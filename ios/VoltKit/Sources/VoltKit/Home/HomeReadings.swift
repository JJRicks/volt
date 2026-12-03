// Ported from Volt's src/com/jjricks/volt/HomeReadings.java: the battery card's two small overview readings (Settings ›
// Home style › Overview readings), per scooter under Android's keys home_reading_1_v1_<profile id> and
// home_reading_2_v1_<profile id>. The choices are Telemetry's own catalogue narrowed to the live ride and battery
// readings that fit a small slot. Parity: ios/Parity/home-v1.json ("readings").

import Foundation

public enum HomeReadings {
    public static let firstPrefix = "home_reading_1_v1_", secondPrefix = "home_reading_2_v1_"
    public static let odometer = "odometer_km", driveMode = "driving_mode"
    /// The two slots' defaults, in order: what the card showed before the choice existed.
    public static let defaults = [odometer, driveMode]
    public static let count = 2
    /// Ride and battery readings left out: the card's own two, and those whose value is a long text.
    private static let leftOut: Set<String> = ["battery_percent", "remaining_range_km", "stored_trips", "high_temperature_duration",
                                               "battery_manufactured"]

    /// Every reading a slot can hold: the ride readings (Drive mode beside the odometer), then the battery readings.
    public static let catalog: [String] = {
        var ride: [String] = [], battery: [String] = []
        for metric in Telemetry().metrics {
            if leftOut.contains(metric.key) || metric.label.contains("(raw") { continue }
            if metric.group == Telemetry.groupRide {
                ride.append(metric.key)
                if metric.key == odometer { ride.append(driveMode) }
            } else if metric.group == Telemetry.groupBattery {
                battery.append(metric.key)
            }
        }
        if !ride.contains(driveMode) { ride.append(driveMode) }
        return ride + battery
    }()

    public static func offered(_ key: String?) -> Bool { key.map { catalog.contains($0) } ?? false }

    /// The group a reading is listed under in the picker: Drive mode with the ride readings.
    public static func group(_ key: String?) -> String? {
        guard let key else { return nil }
        if key == driveMode { return Telemetry.groupRide }
        return Telemetry().metrics.first { $0.key == key }?.group
    }

    public static func key(_ slot: Int, _ profileId: String) -> String { (slot == 0 ? firstPrefix : secondPrefix) + profileId }

    /// The two to show from what is stored: each slot's reading where a slot can hold it, else its default; never one twice.
    public static func resolve(_ first: String?, _ second: String?) -> [String] {
        let one: String = offered(first) ? first! : defaults[0]
        var two: String = offered(second) && second! != one ? second! : defaults[1]
        if two == one { two = defaults[0] }
        return [one, two]
    }

    /// A scooter's two from its stored values (stored reads a key, nil when absent); no scooter: the defaults.
    public static func load(_ stored: ((String) -> String?)?, _ profileId: String?) -> [String] {
        guard let profileId, !profileId.isEmpty, let stored else { return defaults }
        return resolve(stored(key(0, profileId)), stored(key(1, profileId)))
    }

    /// The two after picking reading for slot: a reading the other slot shows changes places with this slot's.
    public static func choose(_ current: [String]?, _ slot: Int, _ reading: String?) -> [String] {
        let now: [String] = current.map { $0.count == count ? resolve($0[0], $0[1]) : defaults } ?? defaults
        guard slot >= 0, slot < count, let reading, offered(reading) else { return now }
        var next = now
        let other = 1 - slot
        if reading == next[other] { next[other] = next[slot] }
        next[slot] = reading
        return next
    }
}
