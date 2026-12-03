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
// MaintenanceNotify.evaluate that posts, and planned again at launch, after every change and after every check. A
// background refresh (MaintenanceJob) runs Android's daily check when iOS allows one, which iOS doesn't promise. A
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
        notices.post(request(scope, due, at: nil))
    }

    func cancel(_ scope: String) { notices.withdrawShowing(.maintenance, scope) }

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
        for scope in scopes { planDue(scope) }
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

    /// The notice owed at the next moment a reminder falls due by time (or a snooze ends), planned for that moment; none
    /// owed, nothing planned. Never for a simulation (its scope is never saved).
    func planDue(_ scope: String) {
        guard !MaintenanceKeeper.simulation(scope) else { return }
        guard let next = nextDue(scope) else { notices.withdrawPlanned(.maintenance, scope); return }
        notices.plan(request(scope, next.due, at: MaintenanceNotices.fields(next.wall, zone: book.zone())))
    }

    /// The first moment after now at which a check would post for this scooter, with what would be due then.
    func nextDue(_ scope: String) -> (wall: Int64, due: [MaintenancePolicy.Reminder])? {
        let s = book.keeper.load(scope), now = book.now(), zone = book.zone()
        guard s.on else { return nil }
        let seen = MaintenanceNotify.decodeSeen(book.keeper.seen(scope))
        var moments: [Int64] = []
        for r in s.reminders where r.notify {
            if r.snoozeUntil > now { moments.append(r.snoozeUntil) }
            if r.byTime {
                let noon = MaintenanceNotices.noon(MaintenancePolicy.dueWall(r, zone), zone: zone)
                if noon > now { moments.append(noon) }
            }
        }
        for wall in Set(moments).sorted() {
            let result = MaintenanceNotify.evaluate(s, seen, wall, zone, quiet: false)
            if result.post { return (wall, result.due) }
        }
        return nil
    }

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
