// The home-screen widgets' data, compiled into both the app and the VoltLive extension. As with the Live Activity, the
// extension only draws: the app works out every word, number and colour (Home's own formatters) and writes them here,
// in the App Group's container, for the active scooter only. Two files live there and nothing else: the snapshot
// (JSON) and the model's photo (PNG). No key, serial, address or owner data: the scooter's shown name, its last known
// battery, charging and lock state, and when Volt last heard it.

import Foundation

struct VoltWidgetSnapshot: Codable, Equatable {
    static let version = 1
    var version = VoltWidgetSnapshot.version
    /// When the app wrote it.
    var written: Date
    /// Until when the readings are shown as current (the link was up as it was written); after it, the last-seen form.
    /// Nil when the link was already down: last seen at once.
    var freshUntil: Date?
    /// The scooter's shown name (never a serial or an address).
    var name: String
    var battery: Battery
    /// While the scooter charges (Clean Home's charging view); nil when it doesn't.
    var charging: Charging?
    var lock: Lock
    /// "Last seen …" for each stretch of time ahead: the app's own words (DisplayTime.recent) change only at midnight,
    /// so each entry starts at one, in order. Each holds its rungs, widest first.
    var seen: [Seen]
    /// The model's photo is in the container (photoFile), with its spoken description.
    var photo: Bool
    var photoLabel: String
    /// The fixed words the widgets draw, in Volt's language.
    var words: Words
    /// Until when the lock state is drawn as current: sooner than the readings in the background, so a Volt the system
    /// ended can't show a lock state as current for long. Nil: as `freshUntil` (older snapshots, or the link down).
    var lockFreshUntil: Date? = nil

    struct Battery: Codable, Equatable {
        /// The reported level, unrounded; nil when not reported.
        var percent: Double?
        /// The language's percent parts around the number ("", "67", "%").
        var before: String
        var amount: String
        var unit: String
        /// The range line's rungs ("about 20 mi / 32 km", "about 20 mi"), or Charging; empty for none.
        var line: [String]
        /// The cell's colours (BatteryCellLook.paints), light and dark, for the level as current and as last known.
        var light: Paints
        var dark: Paints
        var lightStale: Paints
        var darkStale: Paints
        /// What VoiceOver says, current and last known.
        var spoken: String
        var spokenStale: String
        /// False when the level is a kept one (Home's batteryLive: heard before this connection's first status), drawn
        /// as last known even while the link is up; nil (older snapshots) counts as current.
        var live: Bool? = nil
        /// What the range line and the spoken sentences were made from, so a kept snapshot can be worded again in the
        /// language shown now (#1036 r2 F03); nil in older snapshots, whose line and sentences stay as written.
        var source: Source? = nil
    }

    /// A battery part's words' source: the range's metric number (nil: none), the unit setting it was shown in, the
    /// range's own freshness, and whether the line says Charging.
    struct Source: Codable, Equatable {
        var rangeKm: Double?
        var units: String
        var rangeLive: Bool
        var charging: Bool
    }

    struct Paints: Codable, Equatable {
        var track, texture, fill, border, inkInside, inkAbove: UInt32
    }

    struct Charging: Codable, Equatable {
        /// The pill's rungs (Charging, Charging to 80%, Slowed: hot …) and its kind (ChargingPillKind's raw value).
        var pill: [String]
        var pillKind: String
        /// The level and the limit (0-100), as the charging view's bar draws them.
        var level: Double?
        var limit: Double?
        /// The time tile: its label rungs ("Time to full", "To full") and value rungs ("1 h 20 min", "1 h 20 m"), muted
        /// while it is an estimate still settling.
        var timeLabel: [String]
        var timeValue: [String]
        var timeMuted: Bool
        /// The time's state chip beside the dash (Low current), as Home's time tile shows it; nil for none.
        var timeTag: String? = nil
        var spoken: String
        /// What VoiceOver says for a kept level (the battery's last-known words); nil: `spoken`.
        var spokenStale: String? = nil
    }

    struct Lock: Codable, Equatable {
        enum State: String, Codable { case locked, unlocked, unknown }
        var state: State
        /// Locked, Unlocked, or the no-reading dash.
        var words: String
        /// False when the state is a kept one (the lock bar's live), drawn as last known even while the link is up.
        var live: Bool? = nil
    }

    struct Seen: Codable, Equatable {
        var from: Date
        var rungs: [String]
    }

    struct Words: Codable, Equatable {
        var battery: String
        var charging: String
        var lock: String
        /// The open-Volt line under the lock state ("Lock bar").
        var lockOpens: String
        /// The no-reading dash.
        var none: String
        /// "Last known", spoken after a kept value (the lock).
        var lastKnown: String? = nil
    }

    /// The "last seen" rungs at `date`, or none while the readings are current.
    func seenRungs(at date: Date) -> [String] {
        if let freshUntil, date < freshUntil { return [] }
        return seen.last { $0.from <= date }?.rungs ?? seen.first?.rungs ?? []
    }

    /// Whether the readings are drawn as current at `date`.
    func fresh(at date: Date) -> Bool { freshUntil.map { date < $0 } ?? false }
}

/// One drawing of the widgets: the snapshot as it reads at `date`.
struct VoltWidgetMoment: Equatable {
    let date: Date
    let snapshot: VoltWidgetSnapshot?
    var fresh: Bool { snapshot?.fresh(at: date) ?? false }
    /// The level drawn as current: the snapshot is, and the level was heard on this connection.
    var batteryFresh: Bool { fresh && snapshot?.battery.live != false }
    /// The lock state drawn as current, likewise, and only until its own (shorter) freshness ends.
    var lockFresh: Bool {
        guard fresh, let s = snapshot, s.lock.live != false else { return false }
        return s.lockFreshUntil.map { date < $0 } ?? true
    }
    /// The lock's "last seen": the snapshot's once the lock isn't current for its time running out (a kept lock state,
    /// whose time isn't known, has none while the readings are current).
    var lockSeen: [String] {
        guard let s = snapshot, !lockFresh else { return [] }
        if !fresh { return seen }
        if s.lock.live == false { return [] }
        return s.seen.last { $0.from <= date }?.rungs ?? s.seen.first?.rungs ?? []
    }
    var seen: [String] { snapshot?.seenRungs(at: date) ?? [] }
}

enum VoltWidgetTimeline {
    /// The moments from `now`: now, then each time the drawing changes (the readings turn last known, the "last seen"
    /// words change at a midnight). The timeline ends after the last; the app reloads it whenever it writes again.
    static func moments(_ snapshot: VoltWidgetSnapshot?, now: Date) -> [VoltWidgetMoment] {
        guard let snapshot else { return [VoltWidgetMoment(date: now, snapshot: nil)] }
        var dates: [Date] = [now]
        if let fresh = snapshot.freshUntil, fresh > now { dates.append(fresh) }
        if let lock = snapshot.lockFreshUntil, lock > now { dates.append(lock) }
        dates += snapshot.seen.map(\.from).filter { $0 > now }
        return Array(Set(dates)).sorted().map { VoltWidgetMoment(date: $0, snapshot: snapshot) }
    }
}

/// The App Group container: where the app writes and the extension reads.
enum VoltWidgetStore {
    static let snapshotFile = "widget-snapshot.json"
    static let photoFile = "widget-photo.png"
    /// The widgets' kinds (WidgetCenter.reloadTimelines).
    static let batteryKind = "VoltBattery", chargingKind = "VoltCharging", lockKind = "VoltLock"
    /// The App Group, from the Info.plist (VoltAppGroup: group.$(VOLT_BUNDLE_ID)).
    static var groupID: String? { Bundle.main.object(forInfoDictionaryKey: "VoltAppGroup") as? String }
    static func container() -> URL? {
        guard let id = groupID, !id.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }

    static func read(_ folder: URL?) -> VoltWidgetSnapshot? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent(snapshotFile)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let snapshot = try? decoder.decode(VoltWidgetSnapshot.self, from: data), snapshot.version == VoltWidgetSnapshot.version else { return nil }
        return snapshot
    }

    static func encode(_ snapshot: VoltWidgetSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }
}
