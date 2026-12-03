// Maintenance reminders' logic, ported from Android (src/com/jjricks/volt/): MaintenanceDistance (the forward-only
// maintenance odometer), MaintenancePolicy (due, soon, snoozed, done), and MaintenanceCalendar (java.time's LocalDate
// arithmetic in the phone's zone, as the policy uses it). Pure: the clocks and the odometer come from the caller.
// ios/Parity/maintenance-v1.json (tests/ParityExportMaintenance.java) replays Java's scripts here.
import Foundation

/// Java's Math.round(double): the closest long, ties toward positive infinity (floor(x + 0.5), computed exactly).
func maintenanceJavaRound(_ x: Double) -> Double {
    if x.isNaN { return 0 }
    // Java saturates at the long's range (an infinite odometer reading shows Long.MAX_VALUE / 1000).
    if x >= Double(Int64.max) { return Double(Int64.max) }
    if x <= Double(Int64.min) { return Double(Int64.min) }
    let floor: Double = x.rounded(.down)
    let rest: Double = x - floor
    return rest >= 0.5 ? floor + 1 : floor
}

/// MaintenanceDistance.java: a forward-only maintenance odometer for one scooter.
public struct MaintenanceDistance: Equatable, Sendable {
    public static let bitsUnknown = 0, bits8 = 8, bits16 = 16, bits32 = 32
    public static let wrapWindow = 0.05, jitterKm = 0.2, writeStepKm = 0.1
    public static let staleMs: Int64 = 7 * 24 * 60 * 60 * 1000, freshnessWriteMs: Int64 = 6 * 60 * 60 * 1000

    public enum Kind: String, Sendable { case first = "FIRST", rebaseline = "REBASELINE", forward = "FORWARD", same = "SAME",
                                         wrap = "WRAP", reset = "RESET", ignored = "IGNORED" }
    public struct Outcome: Equatable, Sendable { public let kind: Kind; public let addedKm: Double }

    public var lastRawKm = Double.nan
    public var lastWall: Int64 = 0
    public var bits = 0
    public var accumulatedKm = 0.0
    public var resetWall: Int64 = 0
    public var floorRawKm = 0.0

    public init() {}

    public static func == (a: MaintenanceDistance, b: MaintenanceDistance) -> Bool {
        a.lastRawKm.bitPattern == b.lastRawKm.bitPattern && a.lastWall == b.lastWall && a.bits == b.bits
            && a.accumulatedKm == b.accumulatedKm && a.resetWall == b.resetWall && a.floorRawKm == b.floorRawKm
    }

    public var hasBaseline: Bool { !lastRawKm.isNaN }
    public var everRead: Bool { lastWall > 0 }
    public func stale(_ nowWall: Int64) -> Bool { everRead && nowWall - lastWall > Self.staleMs }

    public static func period(_ bits: Int) -> Double {
        if bits == bits8 { return 256 }
        if bits == bits16 { return 6553.6 }
        return 0
    }

    @discardableResult
    public mutating func observe(_ rawKm: Double, _ readingBits: Int, _ wall: Int64) -> Outcome {
        if rawKm.isNaN || rawKm.isInfinite || rawKm < 0 { return Outcome(kind: .ignored, addedKm: 0) }
        if !hasBaseline || readingBits != bits {
            let first = !hasBaseline && !everRead
            floorRawKm = hasBaseline ? rawKm : 0
            baseline(rawKm, readingBits, wall)
            return Outcome(kind: first ? .first : .rebaseline, addedKm: 0)
        }
        let step = Self.step(lastRawKm, bits, rawKm)
        if step == .forward || step == .same {
            let delta = Self.round(rawKm - lastRawKm)
            accumulatedKm = Self.round(accumulatedKm + delta); lastRawKm = rawKm; lastWall = max(lastWall, wall)
            return Outcome(kind: step, addedKm: delta)
        }
        if step == .ignored { lastWall = max(lastWall, wall); return Outcome(kind: .ignored, addedKm: 0) }
        if step == .wrap {
            let added = Self.wrapped(lastRawKm, bits, rawKm)
            accumulatedKm = Self.round(accumulatedKm + added); lastRawKm = rawKm; lastWall = max(lastWall, wall); floorRawKm = 0
            return Outcome(kind: .wrap, addedKm: added)
        }
        baseline(rawKm, readingBits, wall)
        resetWall = wall; floorRawKm = rawKm
        return Outcome(kind: .reset, addedKm: 0)
    }

    public static func step(_ lastRawKm: Double, _ bits: Int, _ rawKm: Double) -> Kind {
        let delta = round(rawKm - lastRawKm)
        if delta > 0 { return .forward }
        if delta == 0 { return .same }
        if -delta <= jitterKm { return .ignored }
        let p = period(bits)
        let top: Double = p * (1 - wrapWindow)
        let bottom: Double = p * wrapWindow
        if p > 0 && lastRawKm >= top && rawKm <= bottom { return .wrap }
        return .reset
    }

    public static func wrapped(_ lastRawKm: Double, _ bits: Int, _ rawKm: Double) -> Double {
        round(period(bits) - lastRawKm + rawKm)
    }

    /// Math.round(km * 1000) / 1000.0.
    public static func round(_ km: Double) -> Double { maintenanceJavaRound(km * 1000) / 1000.0 }

    private mutating func baseline(_ rawKm: Double, _ readingBits: Int, _ wall: Int64) {
        lastRawKm = rawKm; bits = readingBits; lastWall = max(lastWall, wall)
    }

    public mutating func clearBaseline() { lastRawKm = .nan }

    public enum Backdate: String, Sendable { case ok = "OK", noBaseline = "NO_BASELINE", invalid = "INVALID", ahead = "AHEAD",
                                             beforeReset = "BEFORE_RESET" }
    public struct AtRaw: Sendable { public let kind: Backdate; public let accKm: Double }

    public func accumulatedAtRaw(_ rawKm: Double) -> AtRaw {
        if !hasBaseline { return AtRaw(kind: .noBaseline, accKm: .nan) }
        if rawKm.isNaN || rawKm.isInfinite || rawKm < 0 { return AtRaw(kind: .invalid, accKm: .nan) }
        if rawKm > lastRawKm { return AtRaw(kind: .ahead, accKm: .nan) }
        if rawKm < floorRawKm { return AtRaw(kind: .beforeReset, accKm: .nan) }
        return AtRaw(kind: .ok, accKm: Self.round(accumulatedKm - (lastRawKm - rawKm)))
    }

    public func worthSaving(_ saved: MaintenanceDistance?) -> Bool {
        guard let saved else { return true }
        if saved.bits != bits || saved.resetWall != resetWall || saved.hasBaseline != hasBaseline || saved.floorRawKm != floorRawKm { return true }
        if lastWall - saved.lastWall >= Self.freshnessWriteMs { return true }
        return abs(accumulatedKm - saved.accumulatedKm) >= Self.writeStepKm - 1e-9
    }
}

/// java.time's LocalDate arithmetic as MaintenancePolicy uses it: a wall time's calendar day in a zone, days and
/// months added (a month end clamps: Jan 31 + 1 month is Feb 28 or 29), and a day's start in the zone (after a
/// daylight-saving gap at midnight, the first moment that exists).
public struct MaintenanceDay: Equatable, Comparable, Sendable {
    public let year: Int, month: Int, day: Int

    public static func < (a: MaintenanceDay, b: MaintenanceDay) -> Bool { a.epochDay < b.epochDay }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    /// Instant.ofEpochMilli(wall).atZone(zone).toLocalDate().
    public init(wall: Int64, zone: TimeZone) {
        let date = Date(timeIntervalSince1970: Double(wall) / 1000)
        let parts = Self.calendar(zone).dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 1970; month = parts.month ?? 1; day = parts.day ?? 1
    }

    public init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }

    /// Days since 1970-01-01 (LocalDate.toEpochDay), by the civil-calendar algorithm.
    public var epochDay: Int {
        let y: Int = month <= 2 ? year - 1 : year
        let era: Int = (y >= 0 ? y : y - 399) / 400
        let yoe: Int = y - era * 400
        let m: Int = month > 2 ? month - 3 : month + 9
        let doy: Int = (153 * m + 2) / 5 + day - 1
        let doe: Int = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public init(epochDay: Int) {
        let z: Int = epochDay + 719_468
        let era: Int = (z >= 0 ? z : z - 146_096) / 146_097
        let doe: Int = z - era * 146_097
        let yoe: Int = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy: Int = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp: Int = (5 * doy + 2) / 153
        let d: Int = doy - (153 * mp + 2) / 5 + 1
        let m: Int = mp < 10 ? mp + 3 : mp - 9
        self.init(year: yoe + era * 400 + (m <= 2 ? 1 : 0), month: m, day: d)
    }

    public func plusDays(_ n: Int) -> MaintenanceDay { MaintenanceDay(epochDay: epochDay + n) }

    public func plusMonths(_ n: Int) -> MaintenanceDay {
        let total: Int = year * 12 + (month - 1) + n
        let y: Int = total >= 0 ? total / 12 : (total - 11) / 12
        let m: Int = total - y * 12 + 1
        return MaintenanceDay(year: y, month: m, day: min(day, Self.length(y, m)))
    }

    static func length(_ year: Int, _ month: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// LocalDate.atStartOfDay(zone).toInstant().toEpochMilli().
    public func startWall(_ zone: TimeZone) -> Int64 {
        let c = Self.calendar(zone)
        var parts = DateComponents()
        parts.year = year; parts.month = month; parts.day = day; parts.hour = 12
        guard let noon = c.date(from: parts) else { return 0 }
        let start: Date = c.startOfDay(for: noon)
        return Int64((start.timeIntervalSince1970 * 1000).rounded())
    }

    /// ChronoUnit.DAYS.between(from, to).
    public static func between(_ from: MaintenanceDay, _ to: MaintenanceDay) -> Int { to.epochDay - from.epochDay }
}

/// MaintenancePolicy.java: reminders and when they are due.
public enum MaintenancePolicy {
    public static let maxReminders = 30, maxEvents = 20, maxName = 80, maxId = 64, maxDays = 3650, maxMonths = 120
    public static let maxKm = 100_000.0, soon = 0.8, maxOdometerKm = 1e9
    public static let snoozeDays = [1, 3, 7]
    public static let added = "added", done = "done", snoozed = "snoozed"

    public struct Event: Equatable, Sendable {
        public let type: String
        public let wall: Int64
        public let accKm: Double
        /// Fields a newer version wrote; kept as they are.
        public var extra: OrderedMap<BackupJsonValue>

        public init(_ type: String, _ wall: Int64, _ accKm: Double, extra: OrderedMap<BackupJsonValue> = OrderedMap()) {
            self.type = type; self.wall = wall; self.accKm = accKm; self.extra = extra
        }

        public static func == (a: Event, b: Event) -> Bool {
            a.type == b.type && a.wall == b.wall && a.accKm.bitPattern == b.accKm.bitPattern && a.extra == b.extra
        }
    }

    public struct Reminder: Equatable, Sendable {
        public var id = "", task = "", name = ""
        public var km: Double?
        public var days = 0, months = 0
        public var notify = false
        public var baseAccKm = Double.nan
        public var baseWall: Int64 = 0
        public var snoozeUntil: Int64 = 0
        public var events: [Event] = []
        public var extra = OrderedMap<BackupJsonValue>()

        public init() {}

        public var byDistance: Bool { km != nil }
        public var byTime: Bool { days > 0 || months > 0 }

        public static func == (a: Reminder, b: Reminder) -> Bool {
            a.id == b.id && a.task == b.task && a.name == b.name && a.km == b.km && a.days == b.days && a.months == b.months
                && a.notify == b.notify && a.baseAccKm.bitPattern == b.baseAccKm.bitPattern && a.baseWall == b.baseWall
                && a.snoozeUntil == b.snoozeUntil && a.events == b.events && a.extra == b.extra
        }
    }

    public enum State: String, Sendable { case ok = "OK", soon = "SOON", due = "DUE", snoozed = "SNOOZED", waiting = "WAITING" }

    public struct Status: Sendable {
        public let state: State
        public let fraction: Double, kmLeft: Double
        public let dueWall: Int64
        public let daysLeft: Int
    }

    public static func valid(_ r: Reminder) -> Bool {
        if r.id.isEmpty || r.id.utf16.count > maxId || r.name.utf16.count > maxName { return false }
        if r.task.isEmpty && r.name.trimmingCharacters(in: javaTrimmed).isEmpty { return false }
        if let km = r.km, !(km > 0 && km <= maxKm) { return false }
        if r.days < 0 || r.months < 0 || r.days > maxDays || r.months > maxMonths || (r.days > 0 && r.months > 0) { return false }
        if !r.byDistance && !r.byTime { return false }
        if r.baseAccKm.isInfinite || abs(r.baseAccKm) > maxOdometerKm { return false }
        return r.baseWall > 0 && r.snoozeUntil >= 0
    }

    /// String.trim(): every character up to U+0020.
    public static let javaTrimmed = CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20))

    public static func create(id: String, task: String?, name: String?, km: Double?, days: Int, months: Int, notify: Bool,
                              baseWall: Int64, baseAccKm: Double, nowWall: Int64) -> Reminder? {
        var r = Reminder()
        r.id = id; r.task = task ?? ""; r.name = cut(name ?? ""); r.km = km; r.days = days; r.months = months
        r.notify = notify; r.baseWall = min(baseWall, nowWall); r.baseAccKm = baseAccKm
        guard valid(r) else { return nil }
        record(&r, Event(added, nowWall, baseAccKm))
        return r
    }

    @discardableResult
    public static func settle(_ reminders: inout [Reminder], _ accumulatedKm: Double) -> Bool {
        if accumulatedKm.isNaN || accumulatedKm.isInfinite { return false }
        var changed = false
        for i in reminders.indices where pending(reminders[i]) { reminders[i].baseAccKm = accumulatedKm; changed = true }
        return changed
    }

    public static func pending(_ r: Reminder) -> Bool { r.byDistance && r.baseAccKm.isNaN }

    @discardableResult
    public static func add(_ reminders: inout [Reminder], _ r: Reminder) -> Bool {
        if reminders.count >= maxReminders { return false }
        if reminders.contains(where: { $0.id == r.id }) { return false }
        reminders.append(r)
        return true
    }

    public static func status(_ r: Reminder, _ nowWall: Int64, _ accumulatedKm: Double, _ zone: TimeZone) -> Status {
        var distanceFraction = Double.nan, kmLeft = Double.nan, timeFraction = Double.nan
        var dueWall: Int64 = 0
        var daysLeft = 0
        if let km = r.km, !accumulatedKm.isNaN, !r.baseAccKm.isNaN {
            let gone: Double = max(0, accumulatedKm - r.baseAccKm)
            kmLeft = MaintenanceDistance.round(km - gone)
            distanceFraction = kmLeft <= 0 ? 1 : gone / km
        }
        if r.byTime {
            dueWall = Self.dueWall(r, zone)
            daysLeft = MaintenanceDay.between(MaintenanceDay(wall: nowWall, zone: zone), MaintenanceDay(wall: dueWall, zone: zone))
            if nowWall >= dueWall { timeFraction = 1 } else {
                let done = Double(nowWall - r.baseWall)
                let span = Double(dueWall - r.baseWall)
                timeFraction = max(0, done / span)
            }
        }
        var fraction: Double
        if distanceFraction.isNaN { fraction = timeFraction }
        else if timeFraction.isNaN { fraction = distanceFraction }
        else { fraction = javaMax(distanceFraction, timeFraction) }
        if fraction.isNaN { return Status(state: .waiting, fraction: 0, kmLeft: kmLeft, dueWall: dueWall, daysLeft: daysLeft) }
        fraction = min(1, fraction)
        var state: State = fraction >= 1 ? .due : fraction >= soon ? .soon : .ok
        if state == .due && nowWall < r.snoozeUntil { state = .snoozed }
        return Status(state: state, fraction: fraction, kmLeft: kmLeft, dueWall: dueWall, daysLeft: daysLeft)
    }

    /// Math.max for doubles (NaN wins; Java's own rule).
    static func javaMax(_ a: Double, _ b: Double) -> Double { a.isNaN || b.isNaN ? .nan : Swift.max(a, b) }

    public static func dueWall(_ r: Reminder, _ zone: TimeZone) -> Int64 {
        let base = MaintenanceDay(wall: r.baseWall, zone: zone)
        let due: MaintenanceDay = r.months > 0 ? base.plusMonths(r.months) : base.plusDays(r.days)
        return due.startWall(zone)
    }

    public static func markDone(_ r: inout Reminder, doneWall: Int64, accKmThen: Double, nowWall: Int64) {
        let when = min(doneWall, nowWall)
        r.baseWall = when; r.baseAccKm = accKmThen; r.snoozeUntil = 0
        record(&r, Event(done, when, accKmThen))
    }

    /// Snooze for one of snoozeDays (false for any other length): calendar days in the zone from now, the clock time kept.
    @discardableResult
    public static func snooze(_ r: inout Reminder, days: Int, nowWall: Int64, accKmNow: Double, zone: TimeZone) -> Bool {
        guard snoozeDays.contains(days) else { return false }
        let c = MaintenanceDay.calendar(zone)
        let now = Date(timeIntervalSince1970: Double(nowWall) / 1000)
        let until: Date = c.date(byAdding: .day, value: days, to: now) ?? now
        r.snoozeUntil = Int64((until.timeIntervalSince1970 * 1000).rounded())
        record(&r, Event(snoozed, nowWall, accKmNow))
        return true
    }

    public static func record(_ r: inout Reminder, _ e: Event) {
        var at = r.events.count
        while at > 0 && r.events[at - 1].wall > e.wall { at -= 1 }
        r.events.insert(e, at: at)
        while r.events.count > maxEvents { r.events.removeFirst() }
    }

    /// Text cut to maxName UTF-16 units without splitting a surrogate pair.
    public static func cut(_ text: String) -> String {
        let units = Array(text.utf16)
        if units.count <= maxName { return text }
        var end = maxName
        if UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
        return String(decoding: units[0..<end], as: UTF16.self)
    }
}
