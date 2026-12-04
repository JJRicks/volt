// Port of ChargeAlertPolicy.java: battery alerts (charge level, full, low) for scooters without a native charge limit.
// Opt-in (everything off by default, each delivery its own choice) and persistent (State's text survives reconnects and
// restarts, so one charge alerts once). It never sends a scooter command and never alerts on a setting change.
// Clock arithmetic wraps as Java's longs do (&-, &+): a damaged saved time never traps.
// Whether a model is offered alerts (Java's offered(DeviceDescriptor), CapabilityResolver) is the caller's input until
// the capability rules are ported. Notifications and the alarm are not here: step returns the event to deliver.
import Foundation

public final class ChargeAlertPolicy {
    public static let CHARGE_MIN = 50, CHARGE_MAX = 100, CHARGE_DEFAULT = 80, LOW_MIN = 5, LOW_MAX = 50, LOW_DEFAULT = 20, STEP = 5
    /// Full also counts when charging stops at 99%: chargers often end there.
    public static let FULL_FROM = 99
    /// Low re-arms only above its level plus this, so a reading hovering at the level alerts once.
    public static let LOW_REARM = 5
    public static let FRESH_MS: Int64 = 45_000, STOP_MS: Int64 = 3 * 60_000, RECONNECT_MS: Int64 = 2 * 60_000
    public static let HOLD_MS: Int64 = 12 * 60 * 60_000, SESSION_GAP_MS: Int64 = 12 * 60 * 60_000
    static let SEEN_STEP_MS: Int64 = 60_000

    public enum Event: String, Sendable { case none = "NONE", charge = "CHARGE", full = "FULL", low = "LOW", paused = "PAUSED", timeLimit = "TIME_LIMIT" }
    /// CONNECTED: this scooter is authenticated and ready; RECONNECTING: a recoverable loss being retried.
    public enum Link: String, Sendable { case connected = "CONNECTED", reconnecting = "RECONNECTING", lost = "LOST" }

    /// One scooter's choices. Everything is off by default, and each delivery is its own opt-in.
    public struct Settings: Equatable, Sendable {
        public static let OFF = Settings(false, CHARGE_DEFAULT, false, LOW_DEFAULT, false, false)
        public let charge, low, notify, alarm: Bool
        public let chargeAt, lowBelow: Int

        public init(_ charge: Bool, _ chargeAt: Int, _ low: Bool, _ lowBelow: Int, _ notify: Bool, _ alarm: Bool) {
            self.charge = charge; self.low = low; self.notify = notify; self.alarm = alarm
            self.chargeAt = snap(chargeAt, CHARGE_MIN, CHARGE_MAX); self.lowBelow = snap(lowBelow, LOW_MIN, LOW_MAX)
        }
        public func charge(_ on: Bool, _ at: Int) -> Settings { Settings(on, at, low, lowBelow, notify, alarm) }
        public func low(_ on: Bool, _ below: Int) -> Settings { Settings(charge, chargeAt, on, below, notify, alarm) }
        public func delivery(_ notify: Bool, _ alarm: Bool) -> Settings { Settings(charge, chargeAt, low, lowBelow, notify, alarm) }
        /// An alert needs a way to reach the owner: the alarm, or a notification the system will show.
        public func delivers(_ canNotify: Bool) -> Bool { alarm || notify && canNotify }
        public func any() -> Bool { charge || low }
        public func encode() -> String {
            "charge=\(bit(charge));at=\(chargeAt);low=\(bit(low));below=\(lowBelow);notify=\(bit(notify));alarm=\(bit(alarm))"
        }
        /// Unreadable text is everything off: an alert never turns itself on.
        public static func decode(_ text: String?) -> Settings {
            let f = fields(text)
            return Settings(f["charge"] == "1", number(f["at"], CHARGE_DEFAULT), f["low"] == "1", number(f["below"], LOW_DEFAULT),
                            f["notify"] == "1", f["alarm"] == "1")
        }
        public static func == (a: Settings, b: Settings) -> Bool { a.encode() == b.encode() }
    }

    /// What persists between connections: the current charge session and the low-battery latch.
    public final class State {
        var session = false, lowLatched = false
        /// firedAt: the highest level alerted this session (100 after Stop watching); 0 for none.
        var startPct = 0, bestPct = 0, firedAt = 0
        var seenWall: Int64 = 0
        /// The last wall-clock time a saved state may hold: 9999-12-31T23:59:59.999Z.
        static let MAX_SEEN_WALL_MS: Int64 = 253_402_300_799_999
        public init() {}
        public func encode() -> String {
            "session=\(bit(session));start=\(startPct);best=\(bestPct);fired=\(firedAt);seen=\(seenWall);low=\(bit(lowLatched))"
        }
        public static func decode(_ text: String?) -> State {
            let f = fields(text)
            let s = State()
            s.session = f["session"] == "1"; s.lowLatched = f["low"] == "1"
            s.startPct = clamp(number(f["start"], 0)); s.bestPct = clamp(number(f["best"], 0)); s.firedAt = clamp(number(f["fired"], 0))
            if let seen = f["seen"].flatMap(javaParseLong) {
                if seen >= 0 && seen <= State.MAX_SEEN_WALL_MS { s.seenWall = seen } else {
                    // A saved time outside the wall clock's range (before 1970, after 9999) is damaged: the saved
                    // session is dropped as Java's step would end it (end(): no session, no levels), and the time
                    // never reaches the step's clock arithmetic. iOS only: Java keeps the number, and its longs wrap.
                    s.session = false; s.startPct = 0; s.bestPct = 0; s.firedAt = 0
                }
            } else { s.session = false }
            if s.session && s.startPct > s.bestPct { s.session = false }
            return s
        }
    }

    public private(set) var settings: Settings
    public let state: State
    private var dirty = false, watchingNow = false, capped = false, paused = false
    private var stoppedSince: Int64 = 0, watchSince: Int64 = 0, lostSince: Int64 = 0
    /// iPhone only (not in the Java): when the current watch began on the wall clock, 0 when not watching. The app saves
    /// it beside the State, so a watch that iOS ended Volt during keeps its 12-hour limit when it comes back.
    public private(set) var watchWall: Int64 = 0
    /// iPhone only: a saved watch start (restoreWatch) for the next watch of this charge, and that charge's start level.
    private var restoredWall: Int64 = 0, restoredStart = -1
    private var lastPct: Int?
    private var lastFresh = false
    private var chargeBaseline = false, lowBaseline = false
    private var wasChargeOn: Bool?, wasLowOn: Bool?
    private var stepPct: Int?, stepState: Int?
    private var stepMono: Int64 = 0

    public init(_ settings: Settings?, _ state: State?) {
        self.settings = settings ?? Settings.OFF; self.state = state ?? State()
    }

    /// True once after the persisted State changed; the caller saves it then.
    public func takeDirty() -> Bool { let was = dirty; dirty = false; return was }
    /// A charge alert is armed for this charge: the caller may hold the connection (bounded by HOLD_MS).
    public func watching() -> Bool { watchingNow }
    /// When the current watch must end at the latest, on the monotonic clock; 0 when not watching.
    public func watchDeadline() -> Int64 { watchingNow ? watchSince &+ Self.HOLD_MS : 0 }
    /// The last battery percentage seen (fresh or not) and whether the latest step had it fresh.
    public func percent() -> Int? { lastPct }
    public func percentFresh() -> Bool { lastFresh }
    /// iPhone only (not in the Java): a charge alert is still due on the saved charge (the alert on, a charge session
    /// saved, its level neither alerted nor skipped, the watch not timed out), so its watch can come back with the link.
    public func chargePending() -> Bool { settings.charge && state.session && due(settings.chargeAt) && !capped }
    /// iPhone only: when a watch whose link is being retried pauses (the reconnect window's end, monotonic), so the app
    /// can plan the paused notice for that moment while iOS keeps Volt suspended; 0 when not watching or linked.
    public func pausedDeadline() -> Int64 { watchingNow && lostSince > 0 ? lostSince &+ Self.RECONNECT_MS : 0 }
    /// iPhone only: the watch start the app saved (watchWall) before iOS ended Volt, with the start level of the charge
    /// it belonged to (sessionStart). The next watch of that same charge counts its 12 hours from then; another charge,
    /// Stop watching, an alert, the alert switched off or the charge's end forgets it.
    public func restoreWatch(sinceWall: Int64, sessionStart: Int) {
        guard sinceWall > 0, state.session, state.startPct == sessionStart else { restoredWall = 0; restoredStart = -1; return }
        restoredWall = sinceWall; restoredStart = sessionStart
    }
    /// iPhone only: a restored watch start is still waiting for its watch (the app keeps it saved meanwhile).
    public var watchRestorePending: Bool { restoredWall > 0 }
    /// iPhone only: the charge in progress, by its start level (saved with the watch's start); nil with none.
    public var sessionStart: Int? { state.session ? state.startPct : nil }

    /// Alerts fire on reaching a level, never on choosing one.
    public func settings(_ next: Settings?) {
        guard let next, next != settings else { return }
        if next.charge && (!settings.charge || next.chargeAt != settings.chargeAt) && state.session && state.bestPct >= next.chargeAt
            && state.firedAt < next.chargeAt {
            state.firedAt = next.chargeAt; dirty = true
        }
        chargeBaseline = chargeBaseline || next.charge; lowBaseline = lowBaseline || next.low
        settings = next
        if !next.charge || !next.notify && !next.alarm { idle() }
    }
    /// Stop watching: no charge alert for the rest of this charge; the next charge alerts as usual.
    public func skip() {
        if state.session && state.firedAt < 100 { state.firedAt = 100; dirty = true }
        watchingNow = false; watchSince = 0; watchWall = 0; restoredWall = 0
    }
    /// The owner opened Volt: a paused or timed-out watch may hold again.
    public func resume() { capped = false; paused = false }
    /// Not evaluated (alerts off, a model with a charge limit, sample data): nothing is watched meanwhile.
    public func idle() { watchingNow = false; watchSince = 0; watchWall = 0; restoredWall = 0 }

    /// One evaluation (see the Java). offered: the model has no native charge limit. canNotify: an alert would show.
    public func step(_ nowMono: Int64, _ nowWall: Int64, _ offered: Bool, _ canNotify: Bool, _ link: Link,
                     _ charging: Double?, _ chargingMono: Int64, _ percent: Double?, _ percentMono: Int64) -> Event {
        var event = Event.none
        let connected = link == .connected
        let chargeOn = offered && settings.charge && settings.delivers(canNotify), lowOn = offered && settings.low && settings.delivers(canNotify)
        let pct: Int? = connected && Self.fresh(percent, percentMono, nowMono) && percent! >= 0 && percent! <= 100 ? Int(chRound(percent!)) : nil
        let state01: Int? = connected && Self.fresh(charging, chargingMono, nowMono) && (charging! == 0 || charging! == 1) ? Int(charging!) : nil
        if let pct { lastPct = pct }
        lastFresh = pct != nil
        if let was = wasChargeOn, chargeOn && !was { chargeBaseline = true }
        if let was = wasLowOn, lowOn && !was { lowBaseline = true }
        wasChargeOn = chargeOn; wasLowOn = lowOn
        let continuous = stepPct != nil && stepState != nil && stepMono > 0 && nowMono >= stepMono && nowMono &- stepMono <= Self.FRESH_MS
        let basePct = continuous ? stepPct : pct, baseState = continuous ? stepState : state01
        if (lowBaseline || chargeBaseline), let basePct, let baseState {
            if lowBaseline {
                let under = basePct < settings.lowBelow
                if under != state.lowLatched { state.lowLatched = under; dirty = true }
                lowBaseline = false
            }
            if chargeBaseline {
                let reached = baseState == 1 ? basePct >= settings.chargeAt : settings.chargeAt == 100 && basePct >= Self.FULL_FROM
                if state.session && reached && state.firedAt < settings.chargeAt { state.firedAt = settings.chargeAt; dirty = true }
                chargeBaseline = false
            }
        }
        stepPct = pct != nil && state01 != nil ? pct : nil; stepState = stepPct != nil ? state01 : nil; stepMono = nowMono
        if connected { lostSince = 0; paused = false } else if lostSince == 0 { lostSince = nowMono }
        if let pct, let state01 {
            if state.session && (nowWall &- state.seenWall > Self.SESSION_GAP_MS || nowWall < state.seenWall &- Self.SEEN_STEP_MS) { end() }
            if state.session && pct < state.bestPct - 1 { end() }
            if state01 == 1 {
                stoppedSince = 0
                if !state.session { begin(pct, nowWall) }
                seen(pct, nowWall)
                if chargeOn && pct >= settings.chargeAt && due(settings.chargeAt) { event = fire(settings.chargeAt) }
            } else if state.session {
                seen(pct, nowWall)
                if chargeOn && settings.chargeAt == 100 && pct >= Self.FULL_FROM && due(100) { event = fire(100) }
                if stoppedSince == 0 || nowMono < stoppedSince { stoppedSince = nowMono }
                else if nowMono &- stoppedSince > Self.STOP_MS { end() }
            }
            if state01 == 0 && lowOn && !state.lowLatched && pct < settings.lowBelow {
                state.lowLatched = true; dirty = true; if event == .none { event = .low }
            }
        }
        if let pct, state.lowLatched, pct > settings.lowBelow + Self.LOW_REARM { state.lowLatched = false; dirty = true }
        var want = chargeOn && state.session && due(settings.chargeAt) && !capped && !paused
            && (stoppedSince == 0 || nowMono &- stoppedSince <= Self.STOP_MS)
        if want && !connected && (link == .lost || nowMono &- lostSince > Self.RECONNECT_MS) {
            want = false
            if watchingNow { paused = true; if event == .none { event = .paused } }
        }
        if want && watchSince == 0 {
            watchSince = nowMono; watchWall = nowWall
            // iPhone only: a watch that began before iOS ended Volt keeps its start (watchSince stays non-zero), only on
            // the charge it was saved with.
            if restoredWall > 0 && restoredWall <= nowWall && state.session && state.startPct == restoredStart {
                let since: Int64 = nowMono &- (nowWall &- restoredWall)
                watchSince = since == 0 ? -1 : since
                watchWall = restoredWall
            }
            restoredWall = 0
        }
        if want && (nowMono &- watchSince >= Self.HOLD_MS || nowMono < watchSince) {
            want = false; capped = true; if event == .none { event = .timeLimit }
        }
        if !want { watchSince = 0; watchWall = 0 }
        watchingNow = want
        return event
    }

    private func due(_ level: Int) -> Bool { state.firedAt < level && state.startPct < (level >= 100 ? Self.FULL_FROM : level) }
    private func fire(_ level: Int) -> Event {
        restoredWall = 0
        state.firedAt = level; dirty = true; return level >= 100 ? .full : .charge
    }
    private func begin(_ pct: Int, _ wall: Int64) {
        state.session = true; state.startPct = pct; state.bestPct = pct; state.firedAt = 0; state.seenWall = wall; dirty = true
        capped = false; watchSince = 0; watchWall = 0; restoredWall = 0
    }
    private func end() {
        restoredWall = 0
        if state.session { dirty = true }
        state.session = false; state.startPct = 0; state.bestPct = 0; state.firedAt = 0; stoppedSince = 0; capped = false
    }
    private func seen(_ pct: Int, _ wall: Int64) {
        if pct > state.bestPct { state.bestPct = pct; dirty = true }
        if Self.javaAbs(wall &- state.seenWall) >= Self.SEEN_STEP_MS { state.seenWall = wall; dirty = true }
    }
    static func fresh(_ value: Double?, _ mono: Int64, _ now: Int64) -> Bool {
        guard let value else { return false }
        return value.isFinite && mono > 0 && now >= mono && now &- mono <= FRESH_MS
    }

    /// Java's offered(DeviceDescriptor): a model Volt has evidence for whose charge limit isn't a known encoding (it has
    /// no native limit, so the app offers alerts instead).
    public static func offered(_ d: DeviceDescriptor?) -> Bool { SimulatorModels.chargeAlertsOffered(d) }

    /// The level the dashboard counts down to while charging (the charge alert's, until the battery reaches it).
    public static func countdownLevel(_ offered: Bool, _ settings: Settings?, _ percent: Double?) -> Int? {
        guard offered, let settings, settings.charge, settings.chargeAt < 100 else { return nil }
        guard let percent, percent.isFinite, percent >= 0, percent <= 100 else { return nil }
        return chRound(percent) >= Int64(settings.chargeAt) ? nil : settings.chargeAt
    }

    /// What Home's Charge alerts shortcut shows: nil without charge alerts, 0 when off, else its level (100 is Full).
    public static func shortcutLevel(_ offered: Bool, _ settings: Settings?) -> Int? {
        if !offered { return nil }
        guard let settings, settings.charge else { return 0 }
        return settings.chargeAt
    }

    /// The low-battery alert's level while it is the only alert on; nil otherwise.
    public static func shortcutLow(_ offered: Bool, _ settings: Settings?) -> Int? {
        guard offered, let settings, !settings.charge, settings.low else { return nil }
        return settings.lowBelow
    }

    // Notification wording, through ChargingText.
    public static func levelText(_ level: Int) -> String { ChargingText.alertLevel(level) }
    public static func watchTitle(_ target: Int) -> String { ChargingText.alertWatchTitle(target) }
    /// "42% now · alert at 80%"; a stale reading says "Last seen" instead of passing for live.
    public static func watchText(_ percent: Int?, _ fresh: Bool, _ target: Int) -> String { ChargingText.alertWatchText(percent, fresh, target) }
    /// Determinate progress on a 0-target bar; -1 hides the bar when nothing was seen.
    public static func watchProgress(_ percent: Int?, _ target: Int) -> Int {
        guard let percent else { return -1 }
        return max(0, min(target, percent))
    }
    public static func alertTitle(_ event: Event, _ level: Int) -> String { ChargingText.alertTitle(event, level) }
    public static func alertText(_ event: Event, _ scooter: String, _ percent: Int) -> String {
        ChargingText.alertText(event, scooter, percent, hours: Int(HOLD_MS / 3_600_000))
    }

    static func snap(_ value: Int, _ min: Int, _ max: Int) -> Int {
        let v = Swift.max(min, Swift.min(max, value))
        // Java's Math.round(float): floor(x + 0.5f) in float arithmetic.
        return min + Int((Float(v - min) / Float(STEP) + Float(0.5)).rounded(.down)) * STEP
    }
    /// Java's Math.abs on a long: Long.MIN_VALUE stays itself (negative) instead of trapping.
    static func javaAbs(_ value: Int64) -> Int64 { value == Int64.min ? value : abs(value) }
    static func clamp(_ value: Int) -> Int { max(0, min(100, value)) }
    static func bit(_ value: Bool) -> String { value ? "1" : "0" }
    static func number(_ text: String?, _ fallback: Int) -> Int {
        guard let text, let value = javaParseLong(text), value >= Int64(Int32.min), value <= Int64(Int32.max) else { return fallback }
        return Int(value)
    }
    /// Java's Long.parseLong: an optional sign and ASCII digits only.
    static func javaParseLong(_ text: String) -> Int64? {
        var digits = Substring(text)
        if digits.first == "+" || digits.first == "-" { digits = digits.dropFirst() }
        guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return Int64(text.first == "+" ? String(text.dropFirst()) : text)
    }
    static func fields(_ text: String?) -> [String: String] {
        var out: [String: String] = [:]
        guard let text else { return out }
        for part in ChargingEstimate.javaSplit(text, ";") {
            guard let at = part.firstIndex(of: "="), at > part.startIndex else { continue }
            let key = ChargingEstimate.javaTrim(String(part[..<at])), value = ChargingEstimate.javaTrim(String(part[part.index(after: at)...]))
            out[key] = value
        }
        return out
    }
}

extension ChargingEstimate {
    /// Java's String.split with a literal one-character separator: trailing empty strings are dropped.
    static func javaSplit(_ text: String, _ separator: Character) -> [String] {
        var parts = text.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        while parts.count > 1 && parts.last!.isEmpty { parts.removeLast() }
        if parts == [""] { return [""] }
        return parts
    }
}
