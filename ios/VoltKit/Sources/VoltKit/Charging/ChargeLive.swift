// Ports of Live charging's Android-free logic: ChargeLiveState.java (what the live card shows, its reposts and its
// dial's number), ChargeLiveUpdate.java (the bar with its segments and points, the chip, the paused recording's words)
// and ChargeLiveHold.java (the connection hold on the monotonic clock: when it arms, when it ends, the owner's Stops).
// Pure: the app passes its readings, clocks and the clock formatter, and drives a Live Activity from what comes back.
// Nothing here sends a scooter command; holding only keeps the reads Volt already makes.
//
// Not ported (Android 16's promotion of a notification into a Live Update has no iPhone counterpart; a Live Activity is
// requested, not promoted): ChargeLiveUpdate.promote, status, label, Look and Last.
import Foundation

// MARK: - ChargeLiveState

public struct ChargeLiveState: Sendable {
    public enum Kind: String, Sendable { case charging = "CHARGING", waiting = "WAITING", reconnecting = "RECONNECTING" }
    /// The lock screen choice; its id is what the preference stores.
    public enum Detail: String, CaseIterable, Sendable {
        case details, level, hidden
        public var id: String { rawValue }
        /// Unknown or missing text is details, the owner's default.
        public static func of(_ id: String?) -> Detail { Detail(rawValue: id ?? "") ?? .details }
    }
    /// What the status-bar chip shows: the battery level (default) or the finish time the card shows.
    public enum Chip: String, CaseIterable, Sendable {
        case level, finish
        public var id: String { rawValue }
        public static func of(_ id: String?) -> Chip { Chip(rawValue: id ?? "") ?? .level }
    }

    /// The facts one card is built from.
    public struct Input: Sendable {
        /// The battery level, the last one seen when not fresh; nil when none was seen.
        public var percent: Int?
        /// percent is an old reading (connected, but no fresh level came in); the dial won't show it.
        public var percentStale = false
        /// The scooter's own charge limit, or nil for a model without one (or none read yet).
        public var limit: Int?
        /// Minutes left to the limit (or to full without one); nil when not known.
        public var minutesLeft: Double?
        public var watts: Double?
        /// A Volt charge schedule is waiting to start; startWallMs is that start, doneByWallMs Charge done by's finish (0 for Scheduled charging).
        public var waiting = false
        public var startWallMs: Int64 = 0, doneByWallMs: Int64 = 0
        public var reconnecting = false
        public var scooter: String?
        public var detail: Detail = .details
        public var nowWall: Int64 = 0
        public init() {}
    }

    public let kind: Kind
    public let title, text: String
    public let subText, publicTitle, publicText, publicSubText: String?
    /// The bar: 0 to max (the limit, or 100), filled to progress; progress is -1 without a level.
    public let progress, max: Int
    /// Equal unless what the card shows changes (the power's value is left out; Reposts paces it). Java's list, as text.
    public let dedupeKey: [String]
    /// The charging power the card shows, in whole watts; nil when it shows none.
    public let watts: Int?
    public let detail: Detail
    /// The battery level shown (0 to 100), the last one seen while out of reach; nil without one.
    public let percent: Int?
    /// The level for the dial: a fresh reading while charging or waiting; nil when not known right now.
    public let dialPercent: Int?
    /// The title beside the dial: the target alone when the dial shows the level, or the plain title.
    public let dialTitle: String
    /// The finish time the card shows, as the phone's clock; nil when the card shows none.
    public let finish: String?

    /// clock formats a wall time as the phone's clock (DisplayTime.clock).
    public static func of(_ input: Input, clock: (Int64) -> String) -> ChargeLiveState {
        let detail = input.detail
        let pct: Int? = input.percent.map { Swift.max(0, Swift.min(100, $0)) }
        let capped = input.limit != nil && input.limit! > 0 && input.limit! < 100
        let max = capped ? input.limit! : 100
        let kind: Kind = input.reconnecting ? .reconnecting : input.waiting ? .waiting : .charging
        var minutes: Int64 = 0
        if let m = input.minutesLeft, m.isFinite { minutes = Swift.max(0, ChargeViewJava.round(m)) }
        let eta = kind == .charging && minutes > 0
        var watts: Int?
        if let w = input.watts, w.isFinite, w >= 1 { watts = Int(Int32(truncatingIfNeeded: ChargeViewJava.round(w))) }
        let title: String, text: String, plain: String
        var done: String?, finish: String?
        func t(_ key: String, _ args: TextArgument...) -> String { TextCatalog.render(key, language: TextCatalog.language, args: args.map(\.textArg)) }
        let target = capped ? t("charging_alert_watch_title", String(max)) : t("charging_alert_watch_full")
        switch kind {
        case .reconnecting:
            title = pct == nil ? target : t("charge_live_title_last_seen", String(pct!))
            text = t("charge_live_text_reconnecting"); plain = text
        case .waiting:
            let start = clock(input.startWallMs)
            title = pct == nil ? t("charge_live_title_waiting_time", start) : t("charge_live_title_waiting", start, String(pct!))
            finish = input.doneByWallMs > 0 ? clock(input.doneByWallMs) : nil
            text = input.doneByWallMs > 0 ? t("charge_live_text_done_by", clock(input.doneByWallMs)) : t("charge_live_text_scheduled"); plain = text
        case .charging:
            title = pct == nil ? target : capped ? t("charge_live_title_limit", String(max), String(pct!)) : t("charge_live_title_full", String(pct!))
            let power: String? = watts.map { t("fmt_quantity", String($0), t("units_watt")) }
            if eta {
                // Owner, 2026-11-06: only the finish time and the power ("Done 10:42 PM · 412 W").
                let at = clock(input.nowWall &+ minutes &* 60_000)
                done = at; finish = at
                plain = t("charge_live_text_eta", at)
                text = power == nil ? plain : t("charge_live_text_eta_watts", at, power!)
            } else {
                plain = estimatingText()
                text = power == nil ? plain : t("charge_live_text_estimating_watts", power!)
            }
        }
        let name: String? = input.scooter?.isEmpty == false ? input.scooter : nil
        let publicTitle: String? = detail == .hidden ? nil : title
        let publicText: String? = detail == .hidden ? nil : detail == .level ? plain : text
        let publicSub: String? = detail == .details ? name : nil
        let progress = pct == nil ? -1 : Swift.min(max, pct!)
        let shownWatts: Int? = kind == .charging ? watts : nil
        let dialPercent: Int? = kind != .reconnecting && !input.percentStale ? pct : nil
        let dialTitle = dialPercent == nil ? title : kind == .waiting ? t("charge_live_title_waiting_time", clock(input.startWallMs)) : target
        let key = [kind.rawValue, pct.map(String.init) ?? "null", done ?? "null", String(max), String(input.startWallMs), String(input.doneByWallMs),
                   detail.rawValue.uppercased(), name ?? "null", String(shownWatts != nil), String(dialPercent != nil)]
        return ChargeLiveState(kind: kind, title: title, text: text, subText: name, publicTitle: publicTitle, publicText: publicText,
                               publicSubText: publicSub, progress: progress, max: max, dedupeKey: key, watts: shownWatts, detail: detail,
                               percent: pct, dialPercent: dialPercent, dialTitle: dialTitle, finish: finish)
    }

    /// When the shown card is reposted: at once when its dedupe key changes; for the power alone, when it moved by at
    /// least POWER_MIN_W and POWER_MIN_SHARE of the shown value, at most once per POWER_PACE_MS since the last post.
    public struct Reposts: Sendable {
        public static let POWER_MIN_W = 10
        public static let POWER_MIN_SHARE = 0.10
        public static let POWER_PACE_MS: Int64 = 30_000
        private var key: [String]?
        private var watts: Int?
        private var postedMs: Int64 = 0
        public init() {}

        /// True when the card should be posted again now. It records nothing: posted() does.
        public func due(_ live: ChargeLiveState, _ nowMs: Int64) -> Bool {
            key == nil || live.dedupeKey != key! || Self.powerMoved(watts, live.watts, nowMs &- postedMs)
        }
        /// A post went out at nowMs carrying this card, or no card (nil): the new baseline.
        public mutating func posted(_ live: ChargeLiveState?, _ nowMs: Int64) {
            guard let live else { key = nil; watts = nil; return }
            key = live.dedupeKey; watts = live.watts; postedMs = nowMs
        }
        /// Forget the last post: the next check posts.
        public mutating func reset() { key = nil }

        static func powerMoved(_ shown: Int?, _ now: Int?, _ sinceMs: Int64) -> Bool {
            guard let shown, let now else { return shown != now }
            let moved = abs(now - shown)
            return sinceMs >= POWER_PACE_MS && moved >= POWER_MIN_W && Double(moved) >= POWER_MIN_SHARE * Double(shown)
        }
    }

    /// The dial's number and its text size.
    public struct DialFit: Equatable, Sendable {
        public let text: String
        public let size: Float
    }

    /// The dial's number, narrow-label style: the percent at full size, smaller only down to floor, and past that the
    /// bare number rather than tiny text or a broken one (Java's rule; see the PR's notes on text size).
    public static func dialFit(_ percent: String, _ bare: String, size: Float, floor: Float, room: Float, width: (String) -> Double) -> DialFit {
        let wide = width(percent)
        if wide <= Double(room) { return DialFit(text: percent, size: size) }
        let fitted = Float(Double(size * room) / wide)
        if fitted >= floor { return DialFit(text: percent, size: fitted) }
        let bareWide = width(bare)
        return DialFit(text: bare, size: bareWide <= Double(room) ? size : Float(Double(size * room) / bareWide))
    }

    /// The card's one action: it ends Volt's hold and lets the connection go, and never touches charging.
    public static func actionLabel() -> String { TextCatalog.string("charge_live_action_disconnect") }
    /// "Estimating time left".
    public static func estimatingText() -> String { TextCatalog.string("charge_live_text_estimating") }
}

// MARK: - ChargeLiveUpdate

/// The live card's bar (segments and points as colour roles), the chip's text, and the paused recording's words.
public struct ChargeLiveUpdate: Sendable {
    /// The bar's length: segments add up to it, so a percent is a position.
    public static let MAX = 100

    public enum Role: String, Sendable {
        /// Charging toward the target: Volt red. HELD: a schedule holds the charge (orange). STALE: out of reach (grey).
        /// PAST_LIMIT: past the charge limit. LIMIT: the charge limit. ALERT: a battery alert's level.
        case charging = "CHARGING", held = "HELD", stale = "STALE", pastLimit = "PAST_LIMIT", limit = "LIMIT", alert = "ALERT"
    }
    public struct Segment: Equatable, Sendable { public let length: Int; public let role: Role }
    public struct Point: Equatable, Sendable { public let position: Int; public let role: Role }

    public let segments: [Segment]
    public let points: [Point]
    /// The tracker's position, 0 to MAX; indeterminate when no level was ever read.
    public let progress: Int
    public let indeterminate: Bool
    /// The chip's text ("72%", or the finish time with Chip.finish), or nil with neither.
    public let shortCritical: String?

    /// The bar for one card. alertAt is a battery alert's level (models without a charge limit only), or nil.
    public static func of(_ live: ChargeLiveState, alertAt: Int?, chip: ChargeLiveState.Chip = .level) -> ChargeLiveUpdate {
        let level = levelBar(live, alertAt)
        let finish = chip == .finish ? live.finish : nil
        guard let finish else { return level }
        return ChargeLiveUpdate(segments: level.segments, points: level.points, progress: level.progress, indeterminate: level.indeterminate,
                                shortCritical: finish)
    }

    static func levelBar(_ live: ChargeLiveState, _ alertAt: Int?) -> ChargeLiveUpdate {
        let fill: Role = live.kind == .reconnecting ? .stale : live.kind == .waiting ? .held : .charging
        var segments: [Segment] = [], points: [Point] = []
        if live.max > 0 && live.max < MAX {
            segments.append(Segment(length: live.max, role: fill))
            segments.append(Segment(length: MAX - live.max, role: .pastLimit))
            points.append(Point(position: live.max, role: .limit))
        } else {
            segments.append(Segment(length: MAX, role: fill))
            if let alertAt, alertAt > 0, alertAt < MAX { points.append(Point(position: alertAt, role: .alert)) }
        }
        let progress = live.percent.map { Swift.max(0, Swift.min(MAX, $0)) } ?? 0
        let chip = live.percent == nil ? nil : TextCatalog.string("fmt_percent", String(progress))
        return ChargeLiveUpdate(segments: segments, points: points, progress: progress, indeterminate: live.percent == nil, shortCritical: chip)
    }

    /// A running recording's charge has stopped (its charger paused, or Volt's schedule holds it on a card that isn't
    /// already the schedule's wait): the card would still read as charging.
    public static func recordingStopped(chargerPaused: Bool, schedulePaused: Bool, kind: ChargeLiveState.Kind) -> Bool {
        chargerPaused || (schedulePaused && kind != .waiting)
    }

    /// What the card and its lock screen version say.
    public struct Words: Equatable, Sendable {
        public let title: String
        public let text: String
        public let publicTitle, publicText: String?
    }

    /// The card's own words, except while the recording has stopped charging: then the recording's title (with the
    /// level from levelTitle when known and not reconnecting) and its status. A hidden lock screen still shows none.
    public static func words(_ live: ChargeLiveState, recordingStopped: Bool, recordingTitle: String, levelTitle: ((Int) -> String)?,
                             recordingStatus: String) -> Words {
        if !recordingStopped { return Words(title: live.title, text: live.text, publicTitle: live.publicTitle, publicText: live.publicText) }
        let hidden = live.publicTitle == nil
        let title = levelTitle == nil || live.kind == .reconnecting || live.percent == nil ? recordingTitle : levelTitle!(live.percent!)
        return Words(title: title, text: recordingStatus, publicTitle: hidden ? nil : title, publicText: hidden ? nil : recordingStatus)
    }

    /// The level title words() takes for a paused recording: "Charge recording · 72%".
    public static func recordingLevelTitle(_ level: Int) -> String { TextCatalog.string("charge_live_title_recording", String(level)) }
}

// MARK: - ChargeLiveHold

/// Live charging's connection hold, on the monotonic clock. It arms only when the owner leaves Volt while the selected
/// scooter is connected and charging (or a Volt schedule is due), and ends on a lost link, a finished or unplugged
/// charge, a gap in the readings, the 12-hour limit, the setting going off, or the owner's Stop.
public final class ChargeLiveHold {
    public static let RECONNECT_MS: Int64 = 18_000
    public static let HOLD_MS: Int64 = 12 * 60 * 60_000
    public static let UNPLUG_MS: Int64 = 5_000
    public static let STOP_MS: Int64 = ChargeAlertPolicy.STOP_MS
    public static let FULL_FROM = ChargeAlertPolicy.FULL_FROM
    public static let MAX_STOPS = 8

    public enum End: String, Sendable {
        case none = "NONE", off = "OFF", stopped = "STOPPED", lost = "LOST", timeLimit = "TIME_LIMIT", finished = "FINISHED", chargerOff = "CHARGER_OFF"
    }

    /// What the app sees at one moment. charging and percent are nil unless connected and fresh.
    public struct Facts: Sendable {
        public let enabled, connected, scheduled: Bool
        public let charging: Bool?
        public let percent, limit: Int?
        /// The selected scooter's profile id ("" for none).
        public let profile: String
        public init(enabled: Bool, connected: Bool, charging: Bool?, scheduled: Bool, percent: Int?, limit: Int?, profile: String? = nil) {
            self.enabled = enabled; self.connected = connected; self.charging = charging; self.scheduled = scheduled
            self.percent = percent; self.limit = limit; self.profile = profile ?? ""
        }
    }

    /// A Stop that still counts: which scooter, the best level seen since, and how long ago it was pressed.
    public struct Stopped: Equatable, Sendable { public let profile: String; public let best: Int; public let ageMs: Int64 }
    private struct Stop { var best: Int; var at: Int64; var offSince: Int64 = 0 }

    private(set) public var active = false
    private var reconnectingFlag = false
    private var since: Int64 = 0, lostSince: Int64 = 0, offSince: Int64 = 0, silentSince: Int64 = 0
    /// By profile id, oldest Stop first.
    private var stops: [(String, Stop)] = []

    public init() {}

    public var reconnecting: Bool { active && reconnectingFlag }
    /// When the hold must end at the latest (monotonic); 0 when not holding.
    public var deadline: Int64 { active ? since + Self.HOLD_MS : 0 }
    /// The next moment step() must run even without a new reading; 0 for none.
    public var nextCheck: Int64 {
        if !active { return 0 }
        let cap = since + Self.HOLD_MS
        if reconnectingFlag { return Swift.min(cap, lostSince + Self.RECONNECT_MS + 1) }
        var due = cap
        if offSince != 0 { due = Swift.min(due, offSince + Self.UNPLUG_MS + 1) }
        if silentSince != 0 { due = Swift.min(due, silentSince + Self.STOP_MS + 1) }
        return due
    }

    /// The owner left Volt. Returns whether the hold armed.
    @discardableResult public func leave(_ nowMono: Int64, _ f: Facts) -> Bool {
        observeStopped(nowMono, f)
        let stopped = index(f.profile) != nil
        active = f.enabled && f.connected && !stopped && (f.charging == true || f.scheduled)
        if active { since = nowMono; lostSince = 0; offSince = 0; silentSince = 0; reconnectingFlag = false }
        return active
    }
    /// Volt is open again: nothing to hold. A Stop for this charge still counts.
    public func shown() { active = false; reconnectingFlag = false }
    /// The owner opened Volt: nothing to hold, and the selected scooter's Stop is over.
    public func opened(_ profile: String?) { shown(); if let i = index(profile ?? "") { stops.remove(at: i) } }
    /// The owner's Stop on the card for the scooter with this profile id, at nowMono.
    public func stop(_ percent: Int?, profile: String? = nil, nowMono: Int64 = 0) {
        active = false; reconnectingFlag = false
        put(profile ?? "", percent ?? -1, nowMono)
    }
    /// Every Stop that still counts, oldest first, for the app to store.
    public func stopped(_ nowMono: Int64) -> [Stopped] {
        prune(nowMono)
        return stops.map { Stopped(profile: $0.0, best: $0.1.best, ageMs: nowMono - $0.1.at) }
    }
    /// A new app process takes back a stored Stop pressed ageMs ago; one older than HOLD_MS (or from the future) is over.
    public func restoreStopped(_ profile: String?, best: Int, ageMs: Int64, nowMono: Int64) {
        guard ageMs >= 0, ageMs < Self.HOLD_MS, let profile, !profile.isEmpty else { return }
        put(profile, best < 0 || best > 100 ? -1 : best, nowMono - ageMs)
    }

    private func index(_ profile: String) -> Int? { stops.firstIndex { $0.0 == profile } }
    private func put(_ profile: String, _ best: Int, _ at: Int64) {
        if let i = index(profile) { stops.remove(at: i) }
        stops.append((profile, Stop(best: best, at: at)))
        while stops.count > Self.MAX_STOPS { stops.removeFirst() }
    }
    private func prune(_ nowMono: Int64) { stops.removeAll { nowMono < $0.1.at || nowMono - $0.1.at >= Self.HOLD_MS } }

    /// One evaluation; any End other than none has just ended the hold.
    public func step(_ nowMono: Int64, _ f: Facts) -> End {
        observeStopped(nowMono, f)
        if !active { return .none }
        if !f.enabled { return end(.off) }
        if nowMono < since || nowMono - since >= Self.HOLD_MS { return end(.timeLimit) }
        if !f.connected {
            if !reconnectingFlag { reconnectingFlag = true; lostSince = nowMono }
            if nowMono < lostSince || nowMono - lostSince > Self.RECONNECT_MS { return end(.lost) }
            return .none
        }
        reconnectingFlag = false; lostSince = 0
        if f.charging == true || f.scheduled { offSince = 0; silentSince = 0; return .none }
        if f.charging == false, let p = f.percent, p >= Self.finishAt(f.limit) { return end(.finished) }
        if f.charging == false {
            // A fresh reading: the charger really is off, so only the short unplug window is left.
            silentSince = 0
            if offSince == 0 || nowMono < offSince { offSince = nowMono } else if nowMono - offSince > Self.UNPLUG_MS { return end(.chargerOff) }
            return .none
        }
        // Connected with no fresh reading (a gap, not an unplug): the off count stops, the longer tolerance runs.
        offSince = 0
        if silentSince == 0 || nowMono < silentSince { silentSince = nowMono } else if nowMono - silentSince > Self.STOP_MS { return end(.chargerOff) }
        return .none
    }

    /// The level a stopped charge has reached its target at: the limit less one point, or 99% without one.
    public static func finishAt(_ limit: Int?) -> Int {
        guard let limit, limit < 100 else { return FULL_FROM }
        return Swift.max(0, limit - 1)
    }

    private func end(_ why: End) -> End { active = false; reconnectingFlag = false; offSince = 0; silentSince = 0; lostSince = 0; return why }

    /// A stopped charge is over once charging stays off (nothing scheduled) past STOP_MS, or the level drops two points.
    private func observeStopped(_ nowMono: Int64, _ f: Facts) {
        prune(nowMono)
        guard f.connected, let i = index(f.profile) else { return }
        var stop = stops[i].1
        if let p = f.percent, stop.best >= 0, p < stop.best - 1 { stops.remove(at: i); return }
        if let p = f.percent, p > stop.best { stop.best = p }
        if f.charging == false && !f.scheduled {
            if stop.offSince == 0 || nowMono < stop.offSince { stop.offSince = nowMono } else if nowMono - stop.offSince > Self.STOP_MS { stops.remove(at: i); return }
        } else if f.charging == true {
            stop.offSince = 0
        }
        stops[i].1 = stop
    }

    /// Whether the card shows: during a charge recording always (unless a schedule test's status comes first);
    /// otherwise only while the hold runs and nothing ranked above it shows.
    public static func cardShown(chargeRecording: Bool, scheduleTest: Bool, rideOrSaving: Bool, measuring: Bool, alarm: Bool,
                                 alertWatch: Bool, hold: Bool) -> Bool {
        if chargeRecording { return !scheduleTest || rideOrSaving }
        if rideOrSaving || measuring || scheduleTest || alarm || alertWatch { return false }
        return hold
    }

    /// Whether a battery alert already announced this finish, so the done notice would repeat it.
    public static func alreadyAnnounced(fullAlert: Bool, chargeAlert: Bool, alertLevel: Int, doneLevel: Int, sameScooter: Bool,
                                        thisCharge: Bool, showing: Bool) -> Bool {
        if !sameScooter || !thisCharge || !showing { return false }
        return fullAlert || (chargeAlert && alertLevel >= doneLevel)
    }
}
