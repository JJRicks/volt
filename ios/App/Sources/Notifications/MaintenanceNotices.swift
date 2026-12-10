// Android's MaintenanceNotices (the Poster for MaintenanceNotify) and ScooterService's maintenance check points, on the
// posting layer: one notice per scooter (tag = scope), posted from the reminders as they are when it posts.
//
// When a check runs (ScooterService): the first odometer reading of a connection, any reading that changed what is
// counted, a ride's end, the connection's end (a simulation's notice goes with it instead), a quiet check after the page
// changed a scooter's reminders, and MaintenanceNotify.replan at launch and after every change.
//
// What iOS can't do and how it's handled: Android's daily job checks every scooter once a day even when Volt isn't
// open. A suspended iPhone app runs nothing, so a reminder that falls due by time is planned in advance: one notification
// per scooter for the moment the next one falls due (noon of its due day, or a snooze's end), worked out by the same
// MaintenanceNotify.evaluate that posts, and planned again at launch, after every change, after every check and after a
// language change (AppModel.languageChanged: the new words). A background refresh (MaintenanceJob) runs Android's daily
// check when iOS allows one, which iOS doesn't promise. A
// reminder due by distance can only fall due with an odometer reading, so it posts at the next connection, as on Android.

import Foundation
import VoltKit

final class MaintenanceNotices: MaintenanceNotify.Poster {
    private let notices: Notices
    private let book: MaintenanceBook
    /// The scooter's shown name ("" when it has none, or isn't saved).
    private let name: (_ profile: String) -> String
    /// The saved scooters' ids, in Android's ScooterProfiles order.
    private let saved: () -> [String]
    /// Told whether a daily check is still needed (MaintenanceJob plans or cancels its background refresh).
    var jobNeeded: ((Bool) -> Void)?

    init(notices: Notices, book: MaintenanceBook, name: @escaping (String) -> String, saved: @escaping () -> [String]) {
        self.notices = notices; self.book = book; self.name = name; self.saved = saved
    }

    // MARK: MaintenanceNotify.Poster

    func post(_ scope: String, _ due: [MaintenancePolicy.Reminder]) {
        guard !due.isEmpty else { return }
        notices.supersedePlanned(.maintenance, scope, due: come)
        notices.post(request(scope, due, at: nil))
    }

    func cancel(_ scope: String) {
        notices.supersedePlanned(.maintenance, scope, due: come)
        notices.withdrawShowing(.maintenance, scope)
    }

    func request(_ scope: String, _ due: [MaintenancePolicy.Reminder], at: DateComponents?) -> NoticeRequest {
        NoticeRequest(kind: .maintenance, scope: scope,
                      title: L.maintenanceNoticeTitle(due.count, name: name(MaintenanceKeeper.profileOf(scope))),
                      body: L.maintenanceNoticeText(due), at: at)
    }

    // MARK: the check points

    /// ScooterService.checkMaintenance: a simulation's scope is checked quietly (what its ride made due shows on the page,
    /// never in the list).
    func check(_ scope: String) {
        guard !scope.isEmpty else { return }
        MaintenanceNotify.check(book.keeper, scope, book.now(), book.zone(), quiet: MaintenanceKeeper.simulation(scope),
                                live: { true }, poster: self)
        planDue(scope)
    }

    /// The connection fed by `scope` ended (observeMaintenance's flush).
    func connectionEnded(_ scope: String) {
        guard !scope.isEmpty else { return }
        if MaintenanceKeeper.simulation(scope) { cancel(scope) } else { check(scope) }
    }

    /// ScooterService.maintenanceChanged: the page changed a scope's reminders (a quiet check: what is due counts as seen,
    /// its notice goes), or a scooter was forgotten (its notices go, its simulation's too); then the plan.
    func changed(_ scope: String, forgotten: Bool) {
        if forgotten {
            notices.forget(scope)
            notices.forget(MaintenanceKeeper.simulationScope(scope))
        } else {
            MaintenanceNotify.check(book.keeper, scope, book.now(), book.zone(), quiet: true, live: { true }, poster: self)
        }
        plan()
    }

    /// MaintenanceNotices.plan: a snooze that ended unchecked is checked first (replan), then each scooter's next due
    /// moment is planned, and the daily check is asked for or dropped.
    @discardableResult
    func plan() -> Bool {
        let scopes = saved()
        let needed = MaintenanceNotify.replan(book.keeper, scopes, book.now(), book.zone(), live: { true }, poster: self)
        planAll()
        jobNeeded?(needed)
        return needed
    }

    /// The daily job (MaintenanceNotices.checkAll): every saved scooter, then the plan. Returns how many posted.
    @discardableResult
    func checkAll() -> Int {
        var posted = 0
        for scope in saved() where MaintenanceNotify.check(book.keeper, scope, book.now(), book.zone(), quiet: false,
                                                           live: { true }, poster: self) { posted += 1 }
        plan()
        return posted
    }

    /// How many of iOS's 64 pending notifications (for the whole app) maintenance may hold: the rest leaves room for a
    /// ride's planned end and a margin.
    static var budget = 60

    /// Every future moment a reminder falls due by time (or a snooze ends), each planned with what would be due then
    /// (#721 r1 gate 1: a second reminder due later, while Volt stays closed, is announced on its day too). Nearest first,
    /// inside `budget`, shared fairly between the saved scooters: each gets an equal share first, what is left goes to
    /// the nearest moments of any. Never for a simulation (its scope is never saved). `scope` is kept for the callers'
    /// sake: the share needs every scooter, so all are planned again.
    func planDue(_ scope: String) { planAll() }

    func planAll() {
        let scopes = saved().filter { !MaintenanceKeeper.simulation($0) }
        var lists: [(scope: String, moments: [(wall: Int64, due: [MaintenancePolicy.Reminder])])] = []
        for scope in scopes { lists.append((scope, moments(scope))) }
        let budget = MaintenanceNotices.budget
        let quota = Swift.max(1, budget / Swift.max(1, scopes.count))
        var chosen: [(scope: String, wall: Int64, due: [MaintenancePolicy.Reminder])] = []
        var rest: [(scope: String, wall: Int64, due: [MaintenancePolicy.Reminder])] = []
        for list in lists {
            for (i, m) in list.moments.enumerated() {
                if i < quota { chosen.append((list.scope, m.wall, m.due)) } else { rest.append((list.scope, m.wall, m.due)) }
            }
        }
        chosen.sort { $0.wall < $1.wall }
        if chosen.count > budget { chosen = Array(chosen.prefix(budget)) }
        rest.sort { $0.wall < $1.wall }
        chosen += rest.prefix(Swift.max(0, budget - chosen.count))
        let zone = book.zone()
        var keep = Set<String>()
        for c in chosen {
            var r = request(c.scope, c.due, at: MaintenanceNotices.fields(c.wall, zone: zone))
            r.tag = MaintenanceNotices.tag(c.wall, zone: zone)
            keep.insert(r.id)
            notices.plan(r)
        }
        // Planned moments no longer owed go; ones whose time has come wait for the next check to supersede them.
        for id in notices.plannedIDs where id.hasPrefix("volt.maintenance.") && !keep.contains(id) {
            if let at = id.firstIndex(of: "@"), come(id[id.index(after: at)...]) { continue }
            notices.withdrawPlanned(id: id)
        }
    }

    /// The next moment a check would post for this scooter, with what would be due then (tests).
    func nextDue(_ scope: String) -> (wall: Int64, due: [MaintenancePolicy.Reminder])? { moments(scope).first }

    /// Each future moment a check would post for this scooter, with what would be due then: the bookkeeping a check
    /// would write at one moment is the one the next moment starts from, so each says only what is new by then.
    func moments(_ scope: String) -> [(wall: Int64, due: [MaintenancePolicy.Reminder])] {
        let s = book.keeper.load(scope), now = book.now(), zone = book.zone()
        guard s.on else { return [] }
        var seen = MaintenanceNotify.decodeSeen(book.keeper.seen(scope))
        var walls: [Int64] = []
        for r in s.reminders where r.notify {
            if r.snoozeUntil > now { walls.append(r.snoozeUntil) }
            if r.byTime {
                let noon = MaintenanceNotices.noon(MaintenancePolicy.dueWall(r, zone), zone: zone)
                if noon > now { walls.append(noon) }
            }
        }
        var out: [(wall: Int64, due: [MaintenancePolicy.Reminder])] = []
        for wall in Set(walls).sorted() {
            let result = MaintenanceNotify.evaluate(s, seen, wall, zone, quiet: false)
            if result.post { out.append((wall, result.due)); seen = result.seen }
        }
        return out
    }

    /// A plan's tag: its local date and time ("L" and yyyyMMddHHmmss), the fields iOS fires it at in whatever zone the
    /// phone is in then. Whether its time has come is judged on those fields, as iOS judges it, so a plan made in
    /// Denver that iOS showed in New York is superseded there (#731 F07).
    static func tag(_ wall: Int64, zone: TimeZone) -> String {
        let c = fields(wall, zone: zone)
        func pad(_ v: Int?, _ width: Int) -> String {
            let s = String(v ?? 0)
            return String(repeating: "0", count: Swift.max(0, width - s.count)) + s
        }
        return "L" + pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + pad(c.hour, 2) + pad(c.minute, 2) + pad(c.second, 2)
    }

    /// Whether a plan's tag has come by `now` in `zone`: local fields against local now; a numeric tag (an earlier
    /// build's absolute time) against now.
    static func tagCome(_ tag: Substring, now: Int64, zone: TimeZone) -> Bool {
        if tag.hasPrefix("L") { return tag <= Substring(MaintenanceNotices.tag(now, zone: zone)) }
        if let at = Int64(tag) { return at <= now }
        return false
    }
    private func come(_ tag: Substring) -> Bool { MaintenanceNotices.tagCome(tag, now: book.now(), zone: book.zone()) }

    /// Noon of the day a wall time falls on (never in a daylight-saving gap; Android's picked days count from noon too).
    static func noon(_ wall: Int64, zone: TimeZone) -> Int64 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(wall) / 1000))
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        return Int64(noon.timeIntervalSince1970 * 1000)
    }

    /// A wall time as local date and time fields with no zone: the notification comes at that local time in whatever zone
    /// the phone is in then, as Android's daily check works in the phone's zone of the day.
    static func fields(_ wall: Int64, zone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: Double(wall) / 1000))
        return c
    }
}
