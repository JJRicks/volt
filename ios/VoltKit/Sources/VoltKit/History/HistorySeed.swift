// Two small rules around the readings history that the app's pages follow (#738's review leftovers):
// - Home's last readings come from the history's "latest" snapshot when the phone's own cache has none (a restored
//   backup, an install that cleared its settings), as Android's display cache loads them from TelemetryHistory.load
//   (ScooterService.ensureDisplayCache).
// - A storage figure on screen is asked for again at most every so often while its page shows (MoreScreen's
//   refreshHistoryStorage: 10 s; StatsScreen's refreshStoredSize: 60 s), never while an answer is still pending.
import Foundation

extension LastKnownReadings {
    /// The history's latest snapshot as Home's last readings: every reading with a value, as last known, each dated by
    /// its own capture time (the snapshot's where it has none). nil when it holds no number (nothing Home could show),
    /// as LastKnownStore.save never keeps one.
    public init?(history snapshot: HistorySnapshot) {
        let entries: [Entry] = snapshot.readings.values.compactMap { r in
            guard let value = r.value else { return nil }
            return Entry(key: r.key, value: value, number: r.number, sourceCmd: -1,
                         capturedWallMs: DisplayTime.shows(r.capturedWallMs) ? r.capturedWallMs : nil)
        }
        let seeded = LastKnownReadings(capturedWallMs: snapshot.capturedWallMs, entries: entries)
        guard seeded.hasReadings else { return nil }
        self = seeded
    }
}

/// When to ask the history for its storage again (MoreScreen.refreshHistoryStorage, StatsScreen.refreshStoredSize).
public struct HistoryRefreshGate: Equatable, Sendable {
    /// MoreScreen: Data & history's storage card.
    public static let storageCardMs: Int64 = 10_000
    /// StatsScreen: the Data & history link's size under Data's sections.
    public static let linkMs: Int64 = 60_000

    public let intervalMs: Int64
    /// The monotonic time of the last ask (0: never asked), and whether its answer is still to come.
    public private(set) var checkedMs: Int64 = 0
    public private(set) var pending = false

    public init(intervalMs: Int64) { self.intervalMs = intervalMs }

    /// Whether to ask now; when true, the ask is counted as made (pending until `answered`).
    public mutating func ask(nowMs: Int64) -> Bool {
        if pending { return false }
        if checkedMs > 0 && nowMs - checkedMs < intervalMs { return false }
        checkedMs = Swift.max(1, nowMs)
        pending = true
        return true
    }

    public mutating func answered() { pending = false }

    /// After a clear: the next ask goes at once (MoreScreen sets historyStorageChecked = 0).
    public mutating func reset() { checkedMs = 0 }
}
