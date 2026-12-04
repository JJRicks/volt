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
        /// When this reading last arrived (wall ms), as Android's saved reading keeps its own capturedWallMs (#779 r1
        /// F04/F11); nil in a snapshot kept before it was written: the snapshot's time then.
        public let capturedWallMs: Int64?

        public init(key: String, value: String, number: Double?, sourceCmd: Int, capturedWallMs: Int64? = nil) {
            self.key = key; self.value = value; self.number = number; self.sourceCmd = sourceCmd; self.capturedWallMs = capturedWallMs
        }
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

    /// Every reading the session has a value for, each dated by `wallOf` (its own arrival) where it gives a time.
    public init(telemetry: Telemetry, capturedWallMs: Int64, wallOf: ((Metric) -> Int64?)? = nil) {
        self.capturedWallMs = capturedWallMs
        entries = telemetry.metrics.compactMap { m in
            m.value.map { Entry(key: m.key, value: $0, number: m.numericValue.flatMap { $0.isFinite ? $0 : nil }, sourceCmd: m.sourceCmd,
                                capturedWallMs: wallOf?(m).flatMap { DisplayTime.shows($0) ? $0 : nil }) }
        }
    }

    /// Each kept reading's own time (wall ms), for the ones that have a shown one (DisplayTime.shows).
    public var times: [String: Int64] {
        var out: [String: Int64] = [:]
        for e in entries { if let t = e.capturedWallMs, DisplayTime.shows(t), out[e.key] == nil { out[e.key] = t } }
        return out
    }

    /// Whether any reading carries a number (a snapshot taken before the first reports has none).
    public var hasReadings: Bool { entries.contains { $0.number != nil } }

    /// These readings over older ones, key by key, as TelemetryHistory's write merges the latest snapshot: a key this
    /// session hasn't reported keeps its older value.
    public func merged(over older: LastKnownReadings?) -> LastKnownReadings {
        guard let older else { return self }
        let mine = Set(entries.map(\.key))
        return LastKnownReadings(capturedWallMs: max(capturedWallMs, older.capturedWallMs),
                                 entries: entries + older.entries.filter { !mine.contains($0.key) })
    }

    /// Each kept number is bounded by what it is. Every scooter reading comes from a wire field of at most four bytes
    /// (Telemetry.unsigned's widths are 2 and 4), scaled down or not at all, so none can exceed 2^32 in magnitude: a
    /// scheduled charge's Unix time (about 1.8e9) fits, 1e100 doesn't. A percentage lies in 0...100. Anything else (a
    /// damaged snapshot) is dropped on restore rather than shown, or converted with a trap.
    public static let wireFieldMax = 4_294_967_296.0

    static func valid(_ e: Entry) -> Bool {
        guard let n = e.number else { return true }
        guard n.isFinite, abs(n) <= wireFieldMax else { return false }
        if e.key.hasSuffix("_percent") { return n >= 0 && n <= 100 }
        return true
    }

    /// A Telemetry holding them as last known (never live). Out-of-range values are dropped (valid).
    public func telemetry() -> Telemetry {
        let t = Telemetry()
        for e in entries where LastKnownReadings.valid(e) {
            t.restoreLastKnown(e.key, value: e.value, numeric: e.number, sourceCmd: e.sourceCmd)
        }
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

    /// Merges over what's kept (merged(over:)); a snapshot with no readings never replaces a fuller one.
    public func save(_ readings: LastKnownReadings, for scooter: UUID) {
        guard readings.hasReadings else { return }
        guard let data = try? JSONEncoder().encode(readings.merged(over: load(scooter))) else { return }
        defaults.set(data, forKey: LastKnownStore.key(scooter))
    }

    public func remove(_ scooter: UUID) { defaults.removeObject(forKey: LastKnownStore.key(scooter)) }
    /// Every scooter's, saved or not (Clear all readings history).
    public func removeAll() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("last_known_") { defaults.removeObject(forKey: key) }
    }
}
