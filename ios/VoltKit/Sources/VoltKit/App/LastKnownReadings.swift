// The saved scooter's last readings, kept on the phone so Home shows them dimmed ("Disconnected · last seen …") after
// a disconnect, a pause in the background or an app restart, until it connects again. Android keeps them per profile
// in TelemetryHistory's "latest" table (ScooterService.observeTelemetry/persistHistory: at most every five seconds
// while connected, and at once when the link ends; independent of Stats history being on), and shows them grey
// (displayReadings). Display data only: no connection decision ever reads them.

import Foundation

public struct LastKnownReadings: Codable, Equatable {
    public struct Entry: Codable, Equatable {
        public let key: String
        public let value: String
        public let number: Double?
        public let sourceCmd: Int
    }

    /// When they were captured (wall clock, ms): "last seen".
    public let capturedWallMs: Int64
    public let entries: [Entry]

    /// ScooterService.persistHistory's five seconds between writes while connected.
    public static let writeIntervalMs: Int64 = 5_000

    public init(capturedWallMs: Int64, entries: [Entry]) {
        self.capturedWallMs = capturedWallMs
        self.entries = entries
    }

    /// Every reading the session has a value for.
    public init(telemetry: Telemetry, capturedWallMs: Int64) {
        self.capturedWallMs = capturedWallMs
        entries = telemetry.metrics.compactMap { m in
            m.value.map { Entry(key: m.key, value: $0, number: m.numericValue.flatMap { $0.isFinite ? $0 : nil }, sourceCmd: m.sourceCmd) }
        }
    }

    /// A Telemetry holding them as last known (never live).
    public func telemetry() -> Telemetry {
        let t = Telemetry()
        for e in entries { t.restoreLastKnown(e.key, value: e.value, numeric: e.number, sourceCmd: e.sourceCmd) }
        return t
    }

    public var capturedDate: Date { Date(timeIntervalSince1970: Double(capturedWallMs) / 1000) }
}

/// Where they're kept: one entry per saved scooter in the app's settings (Android keeps them on the device too, beside
/// Stats history).
public struct LastKnownStore {
    public let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }

    public static func key(_ scooter: UUID) -> String { "last_known_" + scooter.uuidString }

    public func load(_ scooter: UUID) -> LastKnownReadings? {
        guard let data = defaults.data(forKey: LastKnownStore.key(scooter)) else { return nil }
        return try? JSONDecoder().decode(LastKnownReadings.self, from: data)
    }

    public func save(_ readings: LastKnownReadings, for scooter: UUID) {
        guard let data = try? JSONEncoder().encode(readings) else { return }
        defaults.set(data, forKey: LastKnownStore.key(scooter))
    }

    public func remove(_ scooter: UUID) { defaults.removeObject(forKey: LastKnownStore.key(scooter)) }
}
