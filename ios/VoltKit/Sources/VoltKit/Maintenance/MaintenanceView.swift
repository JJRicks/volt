// MaintenanceView.java: what the Maintenance page, its row and the Service card show, as pure functions of a scooter's
// document: the counts, the order of the lists, and the text of names, intervals, distances and what is left, in the
// catalog's words. Distances are stored in km and shown in the rider's units ("mi", "km" or "dual").
import Foundation

public enum MaintenanceView {
    public static let kmPerMile = 1.609344
    public static let unitsKm = "km", unitsDual = "dual"
    public static let distanceChips = [100, 300, 500, 1000]
    /// Time chips as (count, unit): 1 and 2 weeks, then 1, 3 and 6 months.
    public static let timeChips: [(Int, Int)] = [(1, 7), (2, 7), (1, 30), (3, 30), (6, 30)]
    public static let day = 1, week = 7, month = 30
    static let reminderId = "reminder"
    public static let odometerKey = "odometer_km"

    public struct Summary: Equatable, Sendable {
        public let on: Bool
        public let total: Int, due: Int, soon: Int
        public var dot: Bool { due > 0 }
    }

    public static func summary(_ s: MaintenanceStore.Settings?, _ nowWall: Int64, _ zone: TimeZone) -> Summary {
        guard let s, s.on else { return Summary(on: false, total: 0, due: 0, soon: 0) }
        var due = 0, soon = 0
        for r in s.reminders {
            let state = status(s, r, nowWall, zone).state
            if state == .due { due += 1 } else if state == .soon { soon += 1 }
        }
        return Summary(on: true, total: s.reminders.count, due: due, soon: soon)
    }

    public static func status(_ s: MaintenanceStore.Settings, _ r: MaintenancePolicy.Reminder, _ nowWall: Int64,
                              _ zone: TimeZone) -> MaintenancePolicy.Status {
        MaintenancePolicy.status(r, nowWall, s.distance.everRead ? s.distance.accumulatedKm : .nan, zone)
    }

    public static func dueNow(_ s: MaintenanceStore.Settings, _ nowWall: Int64, _ zone: TimeZone) -> [MaintenancePolicy.Reminder] {
        sorted(s, nowWall, zone, due: true)
    }

    public static func comingUp(_ s: MaintenanceStore.Settings, _ nowWall: Int64, _ zone: TimeZone) -> [MaintenancePolicy.Reminder] {
        sorted(s, nowWall, zone, due: false)
    }

    /// Collections.sort is stable: equal keys keep the document's order.
    private static func sorted(_ s: MaintenanceStore.Settings, _ nowWall: Int64, _ zone: TimeZone, due: Bool) -> [MaintenancePolicy.Reminder] {
        var keyed: [(Int, Double, MaintenancePolicy.Reminder)] = []
        for (i, r) in s.reminders.enumerated() {
            let st = status(s, r, nowWall, zone)
            if (st.state == .due) != due { continue }
            let order: Double = due ? -overdue(r, st) : st.state == .waiting ? 2.0 : -st.fraction
            keyed.append((i, order, r))
        }
        keyed.sort { a, b in a.1 != b.1 ? javaLess(a.1, b.1) : a.0 < b.0 }
        return keyed.map { $0.2 }
    }

    /// Double.compare's order (NaN last, -0 before 0).
    private static func javaLess(_ a: Double, _ b: Double) -> Bool {
        if a.isNaN { return false }
        if b.isNaN { return true }
        if a == b { return a.sign == .minus && b.sign == .plus }
        return a < b
    }

    private static func overdue(_ r: MaintenancePolicy.Reminder, _ st: MaintenancePolicy.Status) -> Double {
        var over = 0.0
        if let km = r.km, !st.kmLeft.isNaN { over = MaintenancePolicy.javaMax(over, -st.kmLeft / km) }
        if r.byTime {
            let span: Int = max(1, r.months > 0 ? r.months * 30 : r.days)
            over = MaintenancePolicy.javaMax(over, -Double(st.daysLeft) / Double(span))
        }
        return over
    }

    public static func doneCount(_ s: MaintenanceStore.Settings) -> Int {
        s.reminders.reduce(0) { $0 + $1.events.filter { $0.type == MaintenancePolicy.done }.count }
    }

    // MARK: Names

    public static func taskName(_ task: String) -> String {
        switch task {
        case MaintenanceDefaults.tirePressure: return t("maintenance_task_tire_pressure")
        case MaintenanceDefaults.tireTread: return t("maintenance_task_tire_tread")
        case MaintenanceDefaults.brakes: return t("maintenance_task_brakes")
        case MaintenanceDefaults.boltsFolding: return t("maintenance_task_bolts_folding")
        case MaintenanceDefaults.steering: return t("maintenance_task_steering")
        case MaintenanceDefaults.lights: return t("maintenance_task_lights")
        case MaintenanceDefaults.cleanDry: return t("maintenance_task_clean_dry")
        case MaintenanceDefaults.batteryStorage: return t("maintenance_task_battery_storage")
        default: return ""
        }
    }

    public static func name(_ r: MaintenancePolicy.Reminder) -> String {
        let task = taskName(r.task)
        return task.isEmpty ? r.name : task
    }

    // MARK: Distances

    public static func miles(_ units: String) -> Bool { units != unitsKm }
    public static func toKm(_ typed: Double, _ units: String) -> Double { miles(units) ? typed * kmPerMile : typed }
    public static func fromKm(_ km: Double, _ units: String) -> Double { miles(units) ? km / kmPerMile : km }
    public static func unit(_ units: String) -> String { miles(units) ? UnitWords.mi : UnitWords.km }

    public static func distance(_ km: Double, _ units: String) -> String {
        let metric = UnitWords.quantity(number(km), UnitWords.km)
        let imperial = UnitWords.quantity(number(km / kmPerMile), UnitWords.mi)
        if units == unitsKm { return metric }
        return units == unitsDual ? UnitWords.dual(imperial, metric) : imperial
    }

    public static func odometer(_ km: Double, _ units: String) -> String {
        let metric = UnitWords.quantity(grouped(km, 1), UnitWords.km)
        let imperial = UnitWords.quantity(grouped(km / kmPerMile, 1), UnitWords.mi)
        if units == unitsKm { return metric }
        return units == unitsDual ? UnitWords.dual(imperial, metric) : imperial
    }

    private static func number(_ value: Double) -> String {
        let a = abs(value)
        let whole = abs(a - a.rounded(.toNearestOrEven)) < 0.05
        return grouped(a, whole || a >= 100 ? 0 : 1)
    }

    public static func editNumber(_ value: Double) -> String {
        let whole = abs(value - value.rounded(.toNearestOrEven)) < 0.05
        return JavaFormat.fixed(value, whole ? 0 : 1)
    }

    /// editNumber with the decimal mark of the locale the field is parsed in (Android's editNumber in fieldLocale, #967):
    /// "310,7" where Save reads a comma, so a prefilled distance is never read back as 3107.
    public static func editNumber(_ value: Double, decimalSeparator: String) -> String {
        let plain: String = editNumber(value)
        return decimalSeparator == "." ? plain : plain.replacingOccurrences(of: ".", with: decimalSeparator)
    }

    /// The distance Save writes, in km (NaN when the field isn't a number): the reminder's own distance while the field
    /// still shows the text it was filled with, so an edit that leaves it alone never rounds it to one decimal (#715
    /// review, Android's distanceKm, #967); otherwise the typed number in the rider's units. `filled` is nil when the field
    /// started empty or a shortcut chip has set it since: a shortcut is a change, even when its label equals the rounded
    /// prefill. `parse` reads the field in its locale (NaN when it isn't a number).
    public static func distanceKm(_ typed: String, filled: String?, filledKm: Double?, units: String, parse: (String) -> Double) -> Double {
        if let filled, let filledKm, filled == typed { return filledKm }
        let value: Double = parse(typed)
        return value.isNaN ? .nan : toKm(value, units)
    }

    /// String.format(Locale.US, "%,.Nf"): Java's rounding, then commas every three digits.
    public static func grouped(_ value: Double, _ decimals: Int) -> String {
        let plain = JavaFormat.fixed(value, max(0, min(6, decimals)))
        var sign = "", body = Substring(plain)
        if body.hasPrefix("-") { sign = "-"; body = body.dropFirst() }
        let parts = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integer = Array(parts[0])
        var out = ""
        for (i, c) in integer.enumerated() {
            if i > 0 && (integer.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return sign + out + (parts.count > 1 ? "." + parts[1] : "")
    }

    // MARK: Intervals and what is left

    public static func interval(_ r: MaintenancePolicy.Reminder, _ units: String) -> String {
        let dist = r.km.map { distance($0, units) } ?? ""
        if !r.byTime { return t("maintenance_every_distance", dist) }
        let count: Int = r.months > 0 ? r.months : r.days % week == 0 ? r.days / week : r.days
        let unit: Int = r.months > 0 ? month : r.days % week == 0 ? week : day
        if r.byDistance {
            if count == 1 {
                return t(unit == month ? "maintenance_every_month_or" : unit == week ? "maintenance_every_week_or" : "maintenance_every_day_or", dist)
            }
            let key = unit == month ? "maintenance_every_months_or" : unit == week ? "maintenance_every_weeks_or" : "maintenance_every_days_or"
            return TextCatalog.plural(key, count, count, dist)
        }
        if count == 1 { return t(unit == month ? "maintenance_every_month" : unit == week ? "maintenance_every_week" : "maintenance_every_day") }
        let key = unit == month ? "maintenance_every_months" : unit == week ? "maintenance_every_weeks" : "maintenance_every_days"
        return TextCatalog.plural(key, count, count)
    }

    // MARK: Manual intervals

    public static func suggestion(_ interval: MaintenanceDefaults.Interval) -> MaintenancePolicy.Reminder {
        var r = MaintenancePolicy.Reminder()
        r.task = interval.task; r.name = ""; r.km = interval.km; r.days = interval.days; r.months = interval.months; r.notify = true
        return r
    }

    public static func source(_ s: MaintenanceDefaults.Source) -> String { t("maintenance_manual_source", s.title, s.edition, s.page) }

    public static func specValue(_ spec: MaintenanceDefaults.Spec?) -> String {
        guard let value = spec?.value else { return "" }
        if value.kind == .psiRange {
            return t("maintenance_spec_pressure", printed(value.first), printed(value.second), bar(value.first), bar(value.second))
        }
        return t("maintenance_spec_torque", printed(value.first), printed(value.second))
    }

    public static func instruction(_ i: MaintenanceDefaults.Instruction) -> String {
        switch i {
        case .inflate: return t("maintenance_how_inflate")
        case .tread: return t("maintenance_how_tread")
        case .stemScrew: return t("maintenance_how_stem_screw")
        case .brakeNut: return t("maintenance_how_brake_nut")
        case .brakeDisc: return t("maintenance_how_brake_disc")
        case .brakeBoth: return t("maintenance_how_brake_both")
        case .steering: return t("maintenance_how_steering")
        case .battery: return t("maintenance_how_battery")
        }
    }

    private static func printed(_ n: MaintenanceDefaults.Printed) -> String { JavaFormat.fixed(n.doubleValue, n.scale) }
    private static func bar(_ psi: MaintenanceDefaults.Printed) -> String { JavaFormat.fixed(MaintenanceDefaults.psiToBar(psi).doubleValue, 1) }

    public static func hasTask(_ s: MaintenanceStore.Settings, _ task: String) -> Bool { s.reminders.contains { $0.task == task } }

    public static func count(_ count: Int, _ unit: Int) -> String {
        TextCatalog.plural(unit == month ? "maintenance_count_months" : unit == week ? "maintenance_count_weeks" : "maintenance_count_days", count, count)
    }

    /// What is left: "84 mi left", "18 days left", "Due today", "3 days overdue", "Waiting for the odometer",
    /// "Snoozed until Nov 9". `date` formats a wall time (the caller's formatter).
    public static func left(_ r: MaintenancePolicy.Reminder, _ st: MaintenancePolicy.Status, _ units: String, _ nowWall: Int64,
                            date: (Int64) -> String) -> String {
        if st.state == .waiting { return t("maintenance_waiting") }
        if st.state == .snoozed { return t("maintenance_snoozed_until", date(r.snoozeUntil)) }
        if namesDistance(r, st, nowWall) {
            return st.kmLeft > 0 ? t("maintenance_distance_left", distance(st.kmLeft, units)) : t("maintenance_distance_over", distance(-st.kmLeft, units))
        }
        let days = st.daysLeft
        if days > 0 { return TextCatalog.plural("maintenance_days_left", days, days) }
        if days == 0 { return t("maintenance_due_today") }
        return TextCatalog.plural("maintenance_days_over", -days, -days)
    }

    public static func namesDistance(_ r: MaintenancePolicy.Reminder, _ st: MaintenancePolicy.Status, _ nowWall: Int64) -> Bool {
        let known = r.byDistance && !st.kmLeft.isNaN
        let distanceFraction: Double = known ? 1 - st.kmLeft / (r.km ?? 1) : -.infinity
        let timeFraction: Double = r.byTime ? self.timeFraction(r, st, nowWall) : -.infinity
        return known && distanceFraction >= timeFraction
    }

    private static func timeFraction(_ r: MaintenancePolicy.Reminder, _ st: MaintenancePolicy.Status, _ nowWall: Int64) -> Double {
        let span = st.dueWall - r.baseWall
        return span <= 0 ? 1 : Double(nowWall - r.baseWall) / Double(span)
    }

    public static func dueOdometer(_ s: MaintenanceStore.Settings, _ st: MaintenancePolicy.Status) -> Double {
        if !s.distance.hasBaseline || st.kmLeft.isNaN { return .nan }
        return MaintenanceDistance.round(s.distance.lastRawKm + st.kmLeft)
    }

    public static func baseline(_ d: MaintenanceDistance, _ typedRawKm: Double) -> MaintenanceDistance.AtRaw {
        if typedRawKm.isNaN { return MaintenanceDistance.AtRaw(kind: .ok, accKm: d.everRead ? d.accumulatedKm : .nan) }
        return d.accumulatedAtRaw(typedRawKm)
    }

    public enum DistanceNote: String, Sendable { case none = "NONE", nextConnection = "NEXT_CONNECTION", stale = "STALE" }

    public static func distanceNote(_ d: MaintenanceDistance, _ existing: MaintenancePolicy.Reminder?, _ nowWall: Int64) -> DistanceNote {
        if !d.everRead || (existing.map(MaintenancePolicy.pending) ?? false) { return .nextConnection }
        return d.stale(nowWall) ? .stale : .none
    }

    public static func dueDate(_ r: MaintenancePolicy.Reminder, _ zone: TimeZone) -> Int64 { r.byTime ? MaintenancePolicy.dueWall(r, zone) : 0 }

    // MARK: History

    public struct Line: Equatable, Sendable { public let type: String; public let wall: Int64; public let kmSincePreviousDone: Double
        public static func == (a: Line, b: Line) -> Bool { a.type == b.type && a.wall == b.wall && a.kmSincePreviousDone.bitPattern == b.kmSincePreviousDone.bitPattern }
    }

    public static func history(_ r: MaintenancePolicy.Reminder) -> [Line] {
        var lines: [Line] = []
        var lastDone = Double.nan
        var anyDone = false
        for e in r.events {
            var since = Double.nan
            if e.type == MaintenancePolicy.done {
                if anyDone && !lastDone.isNaN && !e.accKm.isNaN { since = MaintenanceDistance.round(e.accKm - lastDone) }
                anyDone = true; lastDone = e.accKm
            }
            lines.insert(Line(type: e.type, wall: e.wall, kmSincePreviousDone: since), at: 0)
        }
        return lines
    }

    public static func eventName(_ type: String) -> String {
        if type == MaintenancePolicy.done { return t("maintenance_event_done") }
        if type == MaintenancePolicy.snoozed { return t("maintenance_event_snoozed") }
        if type == MaintenancePolicy.added { return t("maintenance_event_added") }
        return ""
    }

    public static func rowValue(_ summary: Summary) -> String {
        if !summary.on { return t("common_off") }
        return summary.due > 0 ? TextCatalog.plural("maintenance_row_due", summary.due, summary.due)
            : TextCatalog.plural("maintenance_row_count", summary.total, summary.total)
    }

    public static func newId(_ s: MaintenanceStore.Settings, _ nowWall: Int64) -> String {
        var n = max(1, nowWall)
        while s.find(reminderId + String(n)) != nil { n += 1 }
        return reminderId + String(n)
    }

    // MARK: The add and edit sheets' save

    /// The add sheet's save. Returns why an earlier reading was refused, or nil when saved (or already at the most).
    @discardableResult
    public static func add(_ x: inout MaintenanceStore.Settings, task: String, name: String, km: Double?, days: Int, months: Int,
                           notify: Bool, baseWall: Int64, typedRawKm: Double, nowWall: Int64) -> MaintenanceDistance.Backdate? {
        let at = baseline(x.distance, typedRawKm)
        if at.kind != .ok { return at.kind }
        guard let r = MaintenancePolicy.create(id: newId(x, nowWall), task: task, name: name, km: km, days: days, months: months,
                                               notify: notify, baseWall: baseWall, baseAccKm: at.accKm, nowWall: nowWall) else { return nil }
        MaintenancePolicy.add(&x.reminders, r)
        return nil
    }

    public static func edit(_ x: inout MaintenanceStore.Settings, id: String, task: String, name: String, km: Double?, days: Int,
                            months: Int, notify: Bool) {
        guard let i = x.index(id) else { return }
        x.reminders[i].task = task; x.reminders[i].name = MaintenancePolicy.cut(name); x.reminders[i].km = km
        x.reminders[i].days = days; x.reminders[i].months = months; x.reminders[i].notify = notify
        if x.reminders[i].byDistance && x.reminders[i].baseAccKm.isNaN && x.distance.everRead {
            x.reminders[i].baseAccKm = x.distance.accumulatedKm
        }
    }

    static func t(_ key: String, _ args: TextArgument...) -> String {
        TextCatalog.render(key, language: TextCatalog.language, args: args.map(\.textArg))
    }
}
