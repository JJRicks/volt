// What Android's ScooterService feeds the readings history (observeTelemetry and persistHistory): while the saved
// scooter is connected, every reading whose source report is new is taken with the wall time of that report; at most
// every five seconds (and at once when the link ends, the scooter changes or the clocks jump apart by more than two
// seconds) the snapshot goes to TelemetryHistory.record, each reading marked observed only while it is fresh by its own
// rule (freshnessMs). A connection is one history session; the counter starts at a random number with the app, as
// Android's does with its service (ScooterService: new Random().nextLong() & Long.MAX_VALUE), so sessions of two launches
// never share a number. Pure: the caller passes the readings, the clocks and where records go. The latest snapshot is kept
// whether or not history is on; "history_enabled" (default on) decides only the timelines.
import Foundation

public final class HistoryObserver {
    /// Where a snapshot goes (TelemetryHistory.record).
    public typealias Record = (_ profile: String, _ snapshot: HistorySnapshot, _ session: Int64, _ enabled: Bool) -> Void

    private let record: Record
    private let enabled: () -> Bool
    private var cache: [String: HistorySnapshot] = [:]
    private var connected = false
    private var observedProfile = ""
    private var observedSources: [String: Int64] = [:]
    private var session: Int64 = 0
    private var sessionCounter: Int64 = 0
    /// nil: nothing written yet this connection (Android's 0 on its uptime clock).
    private var lastWrite: Int64?
    private var lastClocks: (wall: Int64, mono: Int64)?
    private var dirty = false
    private var clearCutoff: [String: Int64] = [:]

    /// `firstCounter`: where the session counter starts (random, as Android's; tests pass a fixed one).
    public init(enabled: @escaping () -> Bool, firstCounter: Int64 = Int64.random(in: 0...Int64.max), record: @escaping Record) {
        self.enabled = enabled
        self.record = record
        sessionCounter = firstCounter & Int64.max
    }

    /// Java's ++ on a long: wraps instead of trapping.
    private func nextSession() -> Int64 {
        sessionCounter = sessionCounter &+ 1
        return sessionCounter
    }

    /// The current history session (tests).
    public var currentSession: Int64 { session }

    /// observeTelemetry. `metrics` with their report times on the session's monotonic clock (`monoNow`); `profile`
    /// nil or `linkUp` false: not a valid connection (the link ended, or another scooter). Simulations never come here.
    public func observe(profile: String?, linkUp: Bool, metrics: [Metric], features: [String: Int] = [:], monoNow: Int64, wallNow: Int64) {
        guard let profile, !profile.isEmpty, linkUp else {
            if connected { persist(force: true, monoNow: monoNow) }
            connected = false
            observedSources.removeAll()
            return
        }
        if !connected || profile != observedProfile {
            persist(force: true, monoNow: monoNow)
            observedProfile = profile
            connected = true
            observedSources.removeAll()
            session = nextSession()
            lastWrite = nil
        }
        var readings = cache[profile]?.readings ?? OrderedMap()
        var kept = cache[profile]?.features ?? OrderedMap()
        let cutoff = clearCutoff[profile] ?? -1
        var updated = false
        if let last = lastClocks, abs((wallNow - last.wall) - (monoNow - last.mono)) > 2000 {
            persist(force: true, monoNow: monoNow)
            session = nextSession()
        }
        lastClocks = (wallNow, monoNow)
        for m in metrics {
            guard m.updatedMs >= 0, m.updatedMs > cutoff, m.updatedMs <= monoNow, let value = m.value else { continue }
            let seen = observedSources[m.key], prior = readings[m.key]
            let number = m.numericValue.flatMap { $0.isFinite ? $0 : nil }
            if seen == m.updatedMs, let prior, prior.value == value, prior.number == number { continue }
            observedSources[m.key] = m.updatedMs
            readings.put(m.key, HistoryReading(key: m.key, label: m.label, group: m.group, value: value, unit: HistoryCatalog.unitFor(m.key),
                                               number: number, capturedWallMs: max(1, wallNow - (monoNow - m.updatedMs)), live: true))
            updated = true
        }
        for (key, value) in features.sorted(by: { $0.key < $1.key }) where key != "pin" && kept[key] != value {
            kept.put(key, value)
            updated = true
        }
        if updated {
            cache[profile] = HistorySnapshot(readings: readings, features: kept, capturedWallMs: wallNow)
            dirty = true
        }
        persist(force: false, monoNow: monoNow)
    }

    /// persistHistory: at most every five seconds unless forced; each reading observed while fresh.
    private func persist(force: Bool, monoNow: Int64) {
        guard dirty, !observedProfile.isEmpty else { return }
        if !force, let lastWrite, monoNow - lastWrite < 5000 { return }
        if let snapshot = cache[observedProfile] {
            var readings = OrderedMap<HistoryReading>()
            for r in snapshot.readings.values {
                let source = observedSources[r.key]
                let observed = source.map { monoNow >= $0 && monoNow - $0 <= HistoryCatalog.freshnessMs(r.key) } ?? false
                readings.put(r.key, HistoryReading(key: r.key, label: r.label, group: r.group, value: r.value, unit: r.unit, number: r.number,
                                                   capturedWallMs: r.capturedWallMs, live: observed))
            }
            record(observedProfile, HistorySnapshot(readings: readings, features: snapshot.features, capturedWallMs: snapshot.capturedWallMs),
                   session, enabled())
        }
        dirty = false
        lastWrite = monoNow
    }

    /// clearHistory's side here: readings reported before the clear are never written again for those scooters (nil:
    /// every scooter).
    public func cleared(_ profile: String?, monoNow: Int64) {
        let profiles = profile.map { [$0] } ?? Array(Set(cache.keys).union([observedProfile]).filter { !$0.isEmpty })
        for id in profiles {
            clearCutoff[id] = monoNow
            cache[id] = nil
        }
        if profile == nil || profile == observedProfile {
            observedSources.removeAll()
            dirty = false
        }
    }
}
