// Notifications, part 1, on a stand-in notification center (FakeNoticeCenter) and injected clocks: the posting layer
// (one per kind and scooter, no repeats, withdrawals, never for a simulation), the permission's states and its one
// prompt, maintenance driven from maintenance-v1.json's golden notices, the planned due-by-time notice (noon, across a
// daylight-saving change, after a relaunch), a ride's automatic end (planned while suspended, withdrawn when the ride
// goes on), forgetting a scooter, and where a tap goes (also after a relaunch). Nothing here reaches iOS's center.

import UIKit
import XCTest
import VoltKit
import UserNotifications
@testable import Volt

/// iOS's notification center as the tests see it: what is showing, what waits for its time, and the prompt.
final class FakeNoticeCenter: NoticeCenter {
    var permissionNow: NoticePermission = .notAsked
    /// What the rider answers iOS's prompt.
    var answer: NoticePermission = .allowed
    private(set) var prompts = 0
    private(set) var delivered: [String: NoticeRequest] = [:]
    private(set) var pending: [String: NoticeRequest] = [:]
    private(set) var adds = 0
    var tapped: ((NoticeKind, String, String, String) -> Void)?
    /// iOS's first answer held back (it comes a moment after launch) until `answer()`.
    var holdPermission = false
    private var held: [(NoticePermission) -> Void] = []

    /// iOS's Sounds setting for Volt.
    var soundsOnNow = true
    func soundsOn(_ reply: @escaping (Bool) -> Void) { reply(soundsOnNow) }
    func permission(_ reply: @escaping (NoticePermission) -> Void) {
        if holdPermission { held.append(reply) } else { reply(permissionNow) }
    }
    func answerHeld() { holdPermission = false; let h = held; held = []; h.forEach { $0(permissionNow) } }
    /// The options each prompt asked for.
    private(set) var askedOptions: [UNAuthorizationOptions] = []
    func ask(_ options: UNAuthorizationOptions, _ reply: @escaping (Bool) -> Void) {
        askedOptions.append(options)
        prompts += 1
        if permissionNow == .notAsked { permissionNow = answer }
        reply(permissionNow == .allowed)
    }
    func add(_ r: NoticeRequest) {
        adds += 1
        if r.at == nil { delivered[r.id] = r } else { pending[r.id] = r }
    }
    func removeDelivered(_ ids: [String]) { for id in ids { delivered[id] = nil } }
    func removePending(_ ids: [String]) { for id in ids { pending[id] = nil } }
    func current(_ reply: @escaping ([String], [String]) -> Void) { reply(Array(delivered.keys), Array(pending.keys)) }

    /// iOS delivering every planned notice whose local time has come (in `zone`), replacing one with the same id.
    func fire(upTo wall: Int64, zone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        for (id, r) in pending {
            guard let at = r.at, let date = calendar.date(from: at), Int64(date.timeIntervalSince1970 * 1000) <= wall else { continue }
            pending[id] = nil
            var shown = NoticeRequest(kind: r.kind, scope: r.scope, title: r.title, body: r.body)
            shown.tag = r.tag
            delivered[id] = shown
        }
    }
    /// The rider taps a notice that is showing (auto-cancel).
    func tap(_ id: String) {
        guard let r = delivered.removeValue(forKey: id) else { return XCTFail("not showing: " + id) }
        tapped?(r.kind, r.scope, r.title, r.body)
    }
    var all: Set<String> { Set(delivered.keys).union(pending.keys) }
}

final class NotificationsTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Boise")!
    private var suite: String!
    private var defaults: UserDefaults!
    private var center: FakeNoticeCenter!

    override func setUp() {
        suite = "volt-notifications-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        center = FakeNoticeCenter()
    }
    override func tearDown() {
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        defaults.removePersistentDomain(forName: suite)
    }

    private func notices(_ permission: NoticePermission = .allowed) -> Notices {
        center.permissionNow = permission
        return Notices(center: center, defaults: defaults)
    }
    private func request(_ kind: NoticeKind = .chargeDone, _ scope: String = "A", _ body: String = "text") -> NoticeRequest {
        NoticeRequest(kind: kind, scope: scope, title: "Title", body: body)
    }
    private func wall(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0) -> Int64 {
        var c = Calendar(identifier: .gregorian); c.timeZone = zone
        return Int64(c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!.timeIntervalSince1970 * 1000)
    }

    // MARK: the posting layer

    func testOnePerKindAndScooterNoRepeatsAndWithdrawals() {
        let n = notices()
        n.post(request())
        n.post(request())
        XCTAssertEqual(center.adds, 1, "the same notice already showing is not posted again")
        n.post(request(.chargeDone, "A", "newer"))
        XCTAssertEqual(center.delivered.count, 1, "replaced, never a second one")
        XCTAssertEqual(center.delivered["volt.charge_done.A"]?.body, "newer")
        n.post(request(.chargeDone, "B"))
        n.post(request(.missedStart, "A"))
        XCTAssertEqual(center.all, ["volt.charge_done.A", "volt.charge_done.B", "volt.missed_start.A"])
        n.withdraw(.chargeDone, "A")
        XCTAssertEqual(center.all, ["volt.charge_done.B", "volt.missed_start.A"])
        // Swiped away by the rider: the next time Volt looks, the same notice may post again.
        center.removeDelivered(["volt.charge_done.B"])
        n.refresh()
        n.post(request(.chargeDone, "B"))
        XCTAssertNotNil(center.delivered["volt.charge_done.B"])
        // Forgetting a scooter withdraws every notice about it, showing or planned.
        var planned = request(.maintenance, "A"); planned.at = DateComponents(year: 2027, month: 1, day: 1, hour: 12)
        n.plan(planned)
        n.forget("A")
        XCTAssertEqual(center.all, ["volt.charge_done.B"])
    }

    func testASimulationNeverPostsOrPlans() {
        let n = notices()
        n.post(request(.chargeDone, "simulation:1:25462"))
        n.post(request(.maintenance, "simulation" + UUID().uuidString))
        var planned = request(.autoStop, "simulation:2:"); planned.at = DateComponents(year: 2027, month: 1, day: 1, hour: 12)
        n.plan(planned)
        n.post(request(.chargeDone, ""))
        XCTAssertTrue(center.all.isEmpty)
        XCTAssertEqual(center.adds, 0)
    }

    // MARK: permission

    @MainActor func testPermissionNotAskedThenAllowedAskedOnceOnly() {
        let n = notices(.notAsked)
        XCTAssertEqual(center.prompts, 0, "never asked at launch")
        n.post(request())
        XCTAssertTrue(center.all.isEmpty, "not asked yet: nothing posts")
        XCTAssertFalse(n.asked)
        var heard: Bool?
        n.askFromTap { heard = $0 }
        XCTAssertEqual(heard, true)
        XCTAssertEqual(n.permission, .allowed)
        n.askFromTap()
        // Asked already: Allow opens iOS's Settings for Volt instead, through SubPageAway's opener, recorded here. The real
        // one sent Volt to the background for the rest of the app suite: every later render drew Canvas blank.
        var opened: [URL] = []
        let away = SubPageAway.shared, savedOpen = away.open
        away.open = { opened.append($0) }
        defer { away.open = savedOpen; away.resetForTests() }
        n.allowTapped()
        XCTAssertEqual(opened, [URL(string: UIApplication.openNotificationSettingsURLString)!], "Settings, not a second prompt")
        XCTAssertEqual(center.prompts, 1, "iOS's prompt once, ever")
        XCTAssertEqual(center.askedOptions, [[.alert, .sound]], "alerts and sounds (the battery alarm's), no badge")
        n.post(request())
        XCTAssertFalse(center.delivered["volt.charge_done.A"]?.sound ?? true, "a notice that sets no sound stays quiet")
        XCTAssertEqual(center.all, ["volt.charge_done.A"])
        // A relaunch (a new layer over the same settings) never asks again either.
        let again = Notices(center: center, defaults: defaults)
        again.askFromTap()
        XCTAssertEqual(center.prompts, 1)
    }

    func testDeniedThenAllowedInSettingsWhileOpen() {
        center.answer = .denied
        let n = notices(.notAsked)
        n.askFromTap()
        XCTAssertEqual(n.permission, .denied)
        n.post(request())
        XCTAssertTrue(center.all.isEmpty, "denied: nothing posts")
        // The rider allows Volt in iOS's Settings and comes back: Volt reads it again on its return.
        center.permissionNow = .allowed
        n.refresh()
        XCTAssertEqual(n.permission, .allowed)
        n.post(request())
        XCTAssertEqual(center.all, ["volt.charge_done.A"])
        // And turned off again: iOS hides them; Volt believes nothing is showing and posts nothing.
        center.permissionNow = .denied
        n.refresh()
        n.post(request(.chargeDone, "A", "other"))
        XCTAssertEqual(center.delivered["volt.charge_done.A"]?.body, "text")
        XCTAssertEqual(center.prompts, 1)
    }

    // MARK: maintenance, from the golden cases

    private final class Prefs: MaintenanceKeeper.Storage {
        var values: [String: String] = [:]
        func read(_ key: String) -> String? { values[key] }
        func write(_ key: String, _ value: String) { values[key] = value }
        func remove(_ key: String) { values[key] = nil }
    }

    /// maintenance-v1.json's steps that check, replayed through the app's poster: each golden "post s ids" leaves s's
    /// notice showing with those reminders (title count, first name), each "cancel s" leaves none, and nothing else
    /// appears. Steps that change the document go through the keeper as the VoltKit replay does.
    func testMaintenanceNoticesFollowTheGoldenCases() throws {
        let url = Bundle(for: NotificationsTests.self).url(forResource: "maintenance-v1", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Parity/maintenance-v1.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let scripts = try XCTUnwrap(json["scripts"] as? [[String: Any]])
        var checked = 0, posts = 0, cancels = 0
        for script in scripts {
            let zone = TimeZone(identifier: script["zone"] as! String)!
            center = FakeNoticeCenter()
            let n = notices()
            let prefs = Prefs()
            let book = MaintenanceBook(storage: prefs)
            var clock: Int64 = 1_772_000_000_000
            book.now = { clock }
            book.zone = { zone }
            let poster = MaintenanceNotices(notices: n, book: book, name: { _ in "Scoot" }, saved: { [] })
            let keeper = book.keeper
            var scope = ""
            for step in script["steps"] as! [[String: Any]] {
                let line = step["step"] as! String
                let p = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                func raw(_ t: String) -> Double { t == "NaN" ? .nan : Double(t)! }
                switch p[0] {
                case "scope": scope = p[1]
                case "at": clock = Int64(p[1])!
                case "on": clock = Int64(p[2])!; let on = p[1] == "1"; keeper.update(scope) { $0.on = on }
                case "add":
                    let now = Int64(p[9])!; clock = now
                    let task = p[1] == "-" ? "" : p[1], name = p[2] == "-" ? "" : p[2].replacingOccurrences(of: "_", with: " ")
                    let km: Double? = p[3] == "-" ? nil : Double(p[3])
                    keeper.update(scope) { x in
                        _ = MaintenanceView.add(&x, task: task, name: name, km: km, days: Int(p[4])!, months: Int(p[5])!, notify: p[6] == "1",
                                                baseWall: Int64(p[7])!, typedRawKm: raw(p[8]), nowWall: now)
                    }
                case "obs": clock = Int64(p[3])!; keeper.observe(scope, raw(p[1]), Int(p[2])!, clock)
                case "done":
                    clock = Int64(p[4])!
                    let doneWall = Int64(p[2])!, r = raw(p[3]), now = clock
                    keeper.update(scope) { x in
                        guard let i = x.index(p[1]) else { return }
                        let at = MaintenanceView.baseline(x.distance, r)
                        if at.kind != .ok { return }
                        MaintenancePolicy.markDone(&x.reminders[i], doneWall: doneWall, accKmThen: at.accKm, nowWall: now)
                    }
                case "snooze":
                    clock = Int64(p[3])!
                    let now = clock
                    keeper.update(scope) { x in
                        guard let i = x.index(p[1]) else { return }
                        let acc: Double = x.distance.everRead ? x.distance.accumulatedKm : .nan
                        MaintenancePolicy.snooze(&x.reminders[i], days: Int(p[2])!, nowWall: now, accKmNow: acc, zone: zone)
                    }
                case "edit":
                    keeper.update(scope) {
                        MaintenanceView.edit(&$0, id: p[1], task: p[2] == "-" ? "" : p[2], name: p[3] == "-" ? "" : p[3].replacingOccurrences(of: "_", with: " "),
                                             km: p[4] == "-" ? nil : Double(p[4]), days: Int(p[5])!, months: Int(p[6])!, notify: p[7] == "1")
                    }
                case "del": keeper.update(scope) { x in x.reminders.removeAll { $0.id == p[1] } }
                case "check":
                    clock = Int64(p[2])!
                    MaintenanceNotify.check(keeper, scope, clock, zone, quiet: p[1] == "1", live: { true }, poster: poster)
                case "job":
                    clock = Int64(p[1])!
                    MaintenanceNotify.replan(keeper, [scope], clock, zone, live: { true }, poster: poster)
                case "flush": keeper.flush(scope)
                case "forget": keeper.forget(p[1])
                case "move":
                    let key = MaintenanceStore.key(scope)
                    if let v = prefs.values[key] { prefs.values[key] = MaintenanceStore.movedToAnotherScooter(key, v) }
                case "raw": prefs.values[MaintenanceStore.key(scope)] = String(line.dropFirst(4)).replacingOccurrences(of: "\u{1}", with: " ")
                default: XCTFail(line)
                }
                let golden = step["notices"] as? [String] ?? []
                for g in golden {
                    let parts = g.split(separator: " ").map(String.init)
                    let id = NoticeRequest.id(.maintenance, parts[1])
                    checked += 1
                    if parts[0] == "post" {
                        posts += 1
                        let ids = parts[2].split(separator: ",").map(String.init)
                        let shown = try XCTUnwrap(center.delivered[id], line)
                        let s = keeper.load(parts[1])
                        let due = ids.compactMap { rid in s.reminders.first { $0.id == rid } }
                        XCTAssertEqual(shown.title, L.maintenanceNoticeTitle(ids.count, name: "Scoot"), line)
                        XCTAssertEqual(shown.body, L.maintenanceNoticeText(due), line)
                    } else {
                        cancels += 1
                        XCTAssertNil(center.delivered[id], line)
                    }
                }
                // Nothing showing that the golden steps didn't post.
                for id in center.delivered.keys { XCTAssertTrue(id.hasPrefix("volt.maintenance."), id) }
            }
        }
        XCTAssertEqual(checked, 14)
        XCTAssertGreaterThan(posts, 0)
        XCTAssertGreaterThan(cancels, 0)
    }

    // MARK: maintenance due by time while Volt isn't running

    private func timeBook(_ storage: Prefs, now: @escaping () -> Int64) -> MaintenanceBook {
        let book = MaintenanceBook(storage: storage)
        book.now = now
        book.zone = { [zone] in zone }
        return book
    }

    func testADueDayIsPlannedAtNoonAcrossDaylightSavingAndAfterARelaunch() {
        let storage = Prefs()
        var now = wall(2026, 2, 15)
        let book = timeBook(storage, now: { now })
        let n = notices()
        var jobs: [Bool] = []
        let poster = MaintenanceNotices(notices: n, book: book, name: { _ in "Scoot" }, saved: { ["A"] })
        poster.jobNeeded = { jobs.append($0) }
        book.keeper.update("A") { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 30, months: 0, notify: true, baseWall: now, typedRawKm: .nan, nowWall: now)
        }
        poster.plan()
        let id = NoticeRequest.id(.maintenance, "A")
        XCTAssertEqual(planned("A").count, 1)
        let at = planned("A").first?.at
        // Feb 15 + 30 days = Mar 17, after the change to daylight time on Mar 8: still noon local.
        XCTAssertEqual(at?.month, 3); XCTAssertEqual(at?.day, 17); XCTAssertEqual(at?.hour, 12); XCTAssertEqual(at?.minute, 0)
        XCTAssertNil(at?.timeZone, "local fields: noon wherever the phone is that day")
        XCTAssertEqual(planned("A").first?.title, L.maintenanceNoticeTitle(1, name: "Scoot"))
        XCTAssertEqual(jobs.last, true, "a time reminder asks for the daily check")
        XCTAssertTrue(center.delivered.isEmpty)
        // A relaunch: a new poster over the same storage plans the same notice, once.
        let again = MaintenanceNotices(notices: n, book: timeBook(storage, now: { now }), name: { _ in "Scoot" }, saved: { ["A"] })
        let before = center.pending
        again.plan()
        XCTAssertEqual(center.pending, before)
        // iOS shows it at noon on the day; Volt opens a day later and its check finds it due: one notice, replaced in place.
        center.fire(upTo: wall(2026, 3, 17, 12, 0), zone: zone)
        XCTAssertEqual(center.delivered.count, 1)
        now = wall(2026, 3, 18)
        poster.check("A")
        XCTAssertEqual(Array(center.delivered.keys), [id], "Volt's check stands for the one iOS showed: one notice")
        XCTAssertTrue(planned("A").isEmpty, "nothing more is due later")
        // Marked done on the page: the quiet check takes the notice back and plans the next one.
        book.keeper.listener = { scope, forgotten in poster.changed(scope, forgotten: forgotten) }
        book.keeper.update("A") { s in MaintenancePolicy.markDone(&s.reminders[0], doneWall: now, accKmThen: .nan, nowWall: now) }
        XCTAssertNil(center.delivered[id], "a reminder marked done doesn't leave its notice behind")
        XCTAssertEqual(planned("A").first?.at?.month, 4)
        XCTAssertEqual(planned("A").first?.at?.day, 17)
        // Deleted: nothing planned, and the daily check is dropped.
        book.keeper.update("A") { $0.reminders.removeAll() }
        XCTAssertTrue(center.all.isEmpty)
        XCTAssertEqual(jobs.last, false)
        // Forgotten: nothing left about it.
        book.keeper.update("A") { s in
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 30, months: 0, notify: true, baseWall: now, typedRawKm: .nan, nowWall: now)
        }
        XCTAssertFalse(center.all.isEmpty)
        book.keeper.forget("A")
        XCTAssertTrue(center.all.isEmpty)
    }

    func testASnoozeEndIsPlannedAtItsTime() {
        let storage = Prefs()
        var now = wall(2026, 5, 1)
        let book = timeBook(storage, now: { now })
        let n = notices()
        let poster = MaintenanceNotices(notices: n, book: book, name: { _ in "" }, saved: { ["A"] })
        book.keeper.update("A") { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 7, months: 0, notify: true, baseWall: now, typedRawKm: .nan, nowWall: now)
        }
        now = wall(2026, 5, 9, 18, 30)
        poster.check("A")
        let id = NoticeRequest.id(.maintenance, "A")
        XCTAssertEqual(center.delivered[id]?.title, L.maintenanceNoticeTitle(1, name: ""), "due: posted, with no name")
        book.keeper.update("A") { s in MaintenancePolicy.snooze(&s.reminders[0], days: 3, nowWall: now, accKmNow: .nan, zone: zone) }
        poster.changed("A", forgotten: false)
        XCTAssertNil(center.delivered[id], "snoozed: the notice goes")
        let at = planned("A").first?.at
        XCTAssertEqual(at?.day, 12); XCTAssertEqual(at?.hour, 18); XCTAssertEqual(at?.minute, 30)
    }

    /// The planned maintenance notices of a scooter, nearest first.
    private func planned(_ scope: String) -> [NoticeRequest] {
        let prefix = NoticeRequest.id(.maintenance, scope) + "@"
        return center.pending.filter { $0.key.hasPrefix(prefix) }.sorted { $0.key < $1.key }.map(\.value)
    }

    /// #721 r1 gate 1: every future due moment is planned, each with what is due then; the launch after they showed
    /// leaves one notice for the scooter.
    func testEveryFutureDueMomentIsPlannedAndOneNoticeRemainsAfterTheNextLaunch() {
        let storage = Prefs()
        var now = wall(2026, 4, 3)
        let book = timeBook(storage, now: { now })
        let n = notices()
        let poster = MaintenanceNotices(notices: n, book: book, name: { _ in "Scoot" }, saved: { ["A"] })
        book.keeper.update("A") { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 2, months: 0, notify: true, baseWall: now, typedRawKm: .nan, nowWall: now)
            _ = MaintenanceView.add(&s, task: "lights", name: "", km: nil, days: 7, months: 0, notify: true, baseWall: now + 1, typedRawKm: .nan, nowWall: now + 1)
        }
        poster.plan()
        let plans = planned("A")
        XCTAssertEqual(plans.map { $0.at?.day }, [5, 10], "the 5th and the 10th, both")
        XCTAssertEqual(plans.map(\.title), [L.maintenanceNoticeTitle(1, name: "Scoot"), L.maintenanceNoticeTitle(2, name: "Scoot")],
                       "each says what is due then")
        // Volt stays closed from the 3rd to the 12th: iOS shows both.
        center.fire(upTo: wall(2026, 4, 12), zone: zone)
        XCTAssertEqual(center.delivered.count, 2)
        // The next launch (a new layer over the same center): one notice stands for the scooter.
        now = wall(2026, 4, 12)
        let n2 = Notices(center: center, defaults: defaults)
        let poster2 = MaintenanceNotices(notices: n2, book: timeBook(storage, now: { now }), name: { _ in "Scoot" }, saved: { ["A"] })
        n2.maintenance = poster2
        n2.tidy(saved: ["A"]) { fired in
            for scope in fired { poster2.check(scope) }
            poster2.plan()
        }
        XCTAssertEqual(Array(center.delivered.keys), [NoticeRequest.id(.maintenance, "A")])
        XCTAssertEqual(center.delivered.values.first?.title, L.maintenanceNoticeTitle(2, name: "Scoot"))
        XCTAssertTrue(center.pending.isEmpty)
    }

    /// #731 F07: a plan made in Denver that iOS showed at noon in New York (its local fields) is superseded there, by the
    /// local time it carries, so one notice stands.
    func testAPlanShownAfterAZoneChangeIsSupersededThere() {
        let storage = Prefs()
        var now = wall(2026, 4, 3)
        let book = timeBook(storage, now: { now })
        let poster = MaintenanceNotices(notices: notices(), book: book, name: { _ in "Scoot" }, saved: { ["A"] })
        book.keeper.update("A") { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 2, months: 0, notify: true, baseWall: now, typedRawKm: .nan, nowWall: now)
        }
        poster.plan()
        XCTAssertEqual(planned("A").map { $0.at?.hour }, [12], "noon, local")
        // Volt ends; the rider flies to New York; iOS shows the plan at noon there; Volt opens five minutes later.
        let newYork = TimeZone(identifier: "America/New_York")!
        var ny = Calendar(identifier: .gregorian); ny.timeZone = newYork
        let after = Int64(ny.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 12, minute: 5))!.timeIntervalSince1970 * 1000)
        center.fire(upTo: after, zone: newYork)
        XCTAssertEqual(center.delivered.count, 1)
        now = after
        let n2 = Notices(center: center, defaults: defaults)
        let book2 = timeBook(storage, now: { now })
        book2.zone = { newYork }
        let poster2 = MaintenanceNotices(notices: n2, book: book2, name: { _ in "Scoot" }, saved: { ["A"] })
        n2.maintenance = poster2
        n2.tidy(saved: ["A"]) { fired in
            for scope in fired { poster2.check(scope) }
            poster2.plan()
        }
        XCTAssertEqual(Array(center.delivered.keys), [NoticeRequest.id(.maintenance, "A")], "one notice for the scooter")
    }

    /// #739 r1 F07: a plan iOS showed has come whatever the clock says, so a clock moved back (the autumn change, or by
    /// hand) doesn't keep it beside the notice Volt posts.
    func testAPlanShownBeforeTheClockMovedBackIsSuperseded() {
        let storage = Prefs()
        var now = wall(2026, 4, 3)
        let book = timeBook(storage, now: { now })
        let poster = MaintenanceNotices(notices: notices(), book: book, name: { _ in "Scoot" }, saved: { ["A"] })
        book.keeper.update("A") { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 2, months: 0, notify: true, baseWall: now, typedRawKm: .nan, nowWall: now)
        }
        poster.plan()
        XCTAssertEqual(planned("A").map { $0.at?.hour }, [12])
        center.fire(upTo: wall(2026, 4, 5, 12, 5), zone: zone)
        XCTAssertEqual(center.delivered.count, 1, "shown at noon")
        // The clock is moved back to 11:10 before Volt opens again.
        now = wall(2026, 4, 5, 11, 10)
        let n2 = Notices(center: center, defaults: defaults)
        let poster2 = MaintenanceNotices(notices: n2, book: timeBook(storage, now: { now }), name: { _ in "Scoot" }, saved: { ["A"] })
        n2.maintenance = poster2
        n2.tidy(saved: ["A"]) { fired in
            for scope in fired { poster2.check(scope) }
            poster2.plan()
        }
        XCTAssertEqual(Array(center.delivered.keys), [NoticeRequest.id(.maintenance, "A")], "one notice for the scooter")
    }

    /// #731 F08: a maintenance plan an earlier build made under the untagged id is withdrawn at launch (and planned again,
    /// tagged), so marking the reminder done takes it back.
    func testAnUntaggedMaintenancePlanFromAnEarlierBuildIsWithdrawn() {
        let storage = Prefs()
        let now = wall(2026, 4, 3)
        let n = notices()
        let book = timeBook(storage, now: { now })
        let poster = MaintenanceNotices(notices: n, book: book, name: { _ in "" }, saved: { ["A"] })
        n.maintenance = poster
        book.keeper.update("A") { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 2, months: 0, notify: true, baseWall: now, typedRawKm: .nan, nowWall: now)
        }
        // The earlier build's plan: the untagged id, pending.
        center.add(NoticeRequest(kind: .maintenance, scope: "A", title: "Title", body: "", at: MaintenanceNotices.fields(wall(2026, 4, 5, 12), zone: zone)))
        let old = NoticeRequest.id(.maintenance, "A")
        XCTAssertNotNil(center.pending[old])
        n.tidy(saved: ["A"]) { _ in poster.plan() }
        XCTAssertNil(center.pending[old], "the untagged plan goes")
        XCTAssertEqual(planned("A").count, 1, "planned again, tagged")
        // Done: nothing left to fire.
        book.keeper.update("A") { $0.reminders.removeAll() }
        poster.changed("A", forgotten: false)
        XCTAssertTrue(center.all.isEmpty)
    }

    /// Inside iOS's limit, shared fairly: each scooter gets its share, the rest goes to the nearest moments.
    func testThePlanStaysInsideTheBudgetSharedBetweenScooters() {
        let saved = MaintenanceNotices.budget
        defer { MaintenanceNotices.budget = saved }
        MaintenanceNotices.budget = 4
        let storage = Prefs()
        let now = wall(2026, 4, 3)
        let book = timeBook(storage, now: { now })
        let poster = MaintenanceNotices(notices: notices(), book: book, name: { _ in "" }, saved: { ["A", "B", "C"] })
        for (k, scope) in ["A", "B", "C"].enumerated() {
            book.keeper.update(scope) { s in
                s.on = true
                for (i, days) in [2 + k, 9, 20].enumerated() {
                    _ = MaintenanceView.add(&s, task: ["brakes", "lights", "steering"][i], name: "", km: nil, days: days, months: 0,
                                            notify: true, baseWall: now + Int64(i), typedRawKm: .nan, nowWall: now + Int64(i))
                }
            }
        }
        poster.plan()
        XCTAssertEqual(center.pending.count, 4)
        for scope in ["A", "B", "C"] { XCTAssertGreaterThanOrEqual(planned(scope).count, 1, scope) }
        XCTAssertEqual(planned("A").map { $0.at?.day }, [5, 12], "the spare one is the nearest left: A's 12th")
    }

    /// #721 r1 gate 4: the first plan waits for iOS's first answer.
    func testTheFirstPlanWaitsForIOSsAnswer() throws {
        let storage = InMemoryScooterListStorage()
        let book = MaintenanceBook(storage: UserDefaultsMaintenanceStorage(defaults))
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0D", advertisedPid: SimulationScene.advertisedPid)
        let scope = scooter.id.uuidString
        let real = Int64(Date().timeIntervalSince1970 * 1000), day: Int64 = 86_400_000
        // Due three days ago, seen then with notifications off; snoozed for a day two days ago: the snooze has ended.
        book.keeper.update(scope) { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 7, months: 0, notify: true, baseWall: real - 10 * day,
                                    typedRawKm: .nan, nowWall: real - 10 * day)
        }
        center.permissionNow = .denied
        MaintenanceNotify.check(book.keeper, scope, real - 3 * day, .current, quiet: false, live: { true },
                                poster: MaintenanceNotices(notices: Notices(center: center, defaults: defaults), book: book, name: { _ in "" }, saved: { [] }))
        book.keeper.update(scope) { s in MaintenancePolicy.snooze(&s.reminders[0], days: 1, nowWall: real - 2 * day, accKmNow: .nan, zone: .current) }
        let seenBefore = book.keeper.seen(scope)
        // Allowed in Settings since; Volt launches and iOS answers a moment later.
        center.permissionNow = .allowed
        center.holdPermission = true
        AppModel.makeNoticeCenter = { [center] in center! }
        let model = AppModel(storage: storage, secrets: InMemorySecretBackend(), settings: defaults, policyClock: ManualScheduler())
        model.store.put(scooter)
        XCTAssertEqual(model.maintenance.keeper.seen(scope), seenBefore, "nothing checked before the answer")
        XCTAssertTrue(center.delivered.isEmpty)
        center.answerHeld()
        XCTAssertEqual(center.delivered[NoticeRequest.id(.maintenance, scope)]?.title, L.maintenanceNoticeTitle(1, name: model.displayName(scooter)),
                       "the ended snooze's check posts once iOS has said yes")
    }

    // MARK: a ride's automatic end

    func testARideEndPlannedWhileSuspendedWithdrawnWhenTheRideGoesOn() {
        let n = notices()
        var visible = true
        let rides = RideNotices(notices: n, scope: { "A" }, visible: { visible }, zone: { [zone] in zone })
        let deadline = wall(2026, 6, 1, 17, 5)
        rides.countdown(deadline)
        XCTAssertTrue(center.all.isEmpty, "in front: Volt's own tick ends it on time")
        visible = false
        rides.wentOffScreen()
        let id = NoticeRequest.id(.autoStop, "A")
        XCTAssertEqual(center.pending[id]?.title, L.rideEndedAutoTitle)
        XCTAssertEqual(center.pending[id]?.at?.hour, 17); XCTAssertEqual(center.pending[id]?.at?.minute, 5)
        rides.countdown(nil)
        XCTAssertTrue(center.all.isEmpty, "the ride went on: withdrawn")
        // Counting again out of sight, and iOS keeps Volt suspended past the deadline: it shows.
        rides.countdown(deadline)
        center.fire(upTo: deadline, zone: zone)
        XCTAssertEqual(center.delivered[id]?.title, L.rideEndedAutoTitle)
        // The next wake ends the ride as of its deadline: Android's notice replaces it.
        rides.stopped(reason: RideStore.stopAutoNoMotion, ride: nil, discarded: false)
        XCTAssertEqual(center.delivered[id]?.title, L.rideAutoStopTitle)
        XCTAssertEqual(center.delivered[id]?.body, TextCatalog.string("service_ride_no_motion"))
        XCTAssertEqual(center.delivered.count, 1)
        // A new ride withdraws it.
        rides.began()
        XCTAssertTrue(center.all.isEmpty)
        // #721 r1 gate 5: a plan from an earlier run survives a launch that recovers nothing (a background refresh).
        rides.countdown(deadline)
        let later = Notices(center: center, defaults: defaults)
        later.tidy(saved: ["A"])
        XCTAssertNotNil(center.pending[id], "left for recovery")
        rides.countdown(nil)
        // Too short to keep: nothing says it was saved, and the planned notice goes.
        rides.countdown(deadline)
        center.fire(upTo: deadline, zone: zone)
        rides.stopped(reason: RideStore.stopAutoParked, ride: nil, discarded: true)
        XCTAssertTrue(center.all.isEmpty)
        // The rider's own stop and a charge's end say nothing.
        rides.stopped(reason: "", ride: nil, discarded: false)
        rides.stopped(reason: RideStore.stopCharging, ride: nil, discarded: false)
        XCTAssertTrue(center.all.isEmpty)
    }

    func testRideNoticeTextsFollowRideAutoStopText() {
        let quiet = RideStore.quietStopReason(disconnectCode: 8, phoneBluetoothOff: false)
        XCTAssertEqual(L.rideAutoStopText(reason: RideStore.stopAutoParked, ride: nil, shownEnd: nil), TextCatalog.string("service_ride_bluetooth_lost"))
        XCTAssertEqual(L.rideAutoStopText(reason: quiet, ride: nil, shownEnd: nil), TextCatalog.string("service_ride_quiet_lost"))
        XCTAssertEqual(L.rideAutoStopText(reason: RideStore.switchedOffStopReason(), ride: nil, shownEnd: nil), TextCatalog.string("service_ride_switched_off"))
        XCTAssertEqual(L.rideAutoStopText(reason: RideStore.stopAutoNoMotion, ride: nil, shownEnd: "5:05 PM"), TextCatalog.string("service_ride_no_motion"))
    }

    // MARK: taps, and the app's wiring

    private func makeModel(storage: InMemoryScooterListStorage) -> AppModel {
        AppModel.makeNoticeCenter = { [center] in center! }
        center.permissionNow = .allowed
        return AppModel(storage: storage, secrets: InMemorySecretBackend(), settings: defaults, policyClock: ManualScheduler())
    }

    /// A language change plans the maintenance reminders already handed to iOS again, in the new language: one that
    /// comes later, with no other replan between, says the new words; its moment and its count stay (#1036 r2 F01).
    func testALanguageChangePlansTheRemindersAlreadyHandedToIOSInIt() throws {
        let storage = InMemoryScooterListStorage()
        let model = makeModel(storage: storage)
        var a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0A", advertisedPid: SimulationScene.advertisedPid)
        a.name = "Alpha"
        model.store.put(a)
        model.select(a.id)
        _ = model.notices // the wiring: a changed reminder is planned at once
        let scope = a.id.uuidString
        let now = model.maintenance.now()
        model.maintenance.keeper.update(scope) { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 2, months: 0, notify: true, baseWall: now,
                                    typedRawKm: .nan, nowWall: now)
        }
        let prefix = NoticeRequest.id(.maintenance, scope) + "@"
        func planned() -> [NoticeRequest] { center.pending.filter { $0.key.hasPrefix(prefix) }.sorted { $0.key < $1.key }.map(\.value) }
        let english = try XCTUnwrap(planned().first)
        XCTAssertEqual(planned().count, 1)
        XCTAssertEqual(english.title, L.maintenanceNoticeTitle(1, name: "Alpha"))
        TextCatalog.chosenLanguage = "de"
        defer { TextCatalog.chosenLanguage = AppLanguages.english }
        model.languageChanged()
        let german = try XCTUnwrap(planned().first)
        XCTAssertEqual(planned().count, 1, "planned again, not twice")
        XCTAssertEqual(german.title, L.maintenanceNoticeTitle(1, name: "Alpha"))
        XCTAssertNotEqual(german.title, english.title)
        XCTAssertNotEqual(german.body, english.body)
        XCTAssertEqual(german.at, english.at)
        XCTAssertEqual(german.id, english.id)
    }

    func testATapOpensThePageForTheRightScooterAlsoAfterARelaunch() {
        let storage = InMemoryScooterListStorage()
        var model = makeModel(storage: storage)
        XCTAssertEqual(center.prompts, 0, "launch never asks")
        var a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0A", advertisedPid: SimulationScene.advertisedPid)
        a.name = "Alpha"
        var b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0B", advertisedPid: SimulationScene.advertisedPid)
        b.name = "Bravo"
        model.store.put(a); model.store.put(b)
        model.select(a.id)
        let router = Router()
        let aScope = a.id.uuidString, bScope = b.id.uuidString
        model.notices.post(NoticeRequest(kind: .maintenance, scope: aScope, title: "t", body: "b"))
        model.notices.post(NoticeRequest(kind: .maintenance, scope: bScope, title: "t", body: "b"))
        center.tap(NoticeRequest.id(.maintenance, aScope))
        NoticeTaps.route(model.notices.opened!, model: model, router: router)
        XCTAssertEqual(router.path, [.service, .maintenance], "the selected scooter's: Service › Maintenance reminders")
        router.path = []
        center.tap(NoticeRequest.id(.maintenance, bScope))
        NoticeTaps.route(model.notices.opened!, model: model, router: router)
        XCTAssertEqual(router.path, [], "another scooter's: never switches")
        XCTAssertEqual(model.rides.message?.text, L.maintenanceNoticeOther("Bravo"))
        XCTAssertEqual(model.activeScooter?.id, a.id)
        // Volt ended and opened again by a tap: the new model hears it and routes it.
        model.notices.post(NoticeRequest(kind: .maintenance, scope: aScope, title: "t", body: "b"))
        model = makeModel(storage: storage)
        center.tap(NoticeRequest.id(.maintenance, aScope))
        let opened = try? XCTUnwrap(model.notices.opened)
        XCTAssertEqual(opened?.scope, aScope)
        if let opened { NoticeTaps.route(opened, model: model, router: router) }
        XCTAssertEqual(router.path, [.service, .maintenance])
        // #721 r1 gates 2 and 3: a schedule-test tap clears open sheets and, in a process with no result (iOS ended
        // Volt), shows the result from the notice's own words, for the scooter it is about.
        model.select(a.id)
        router.maintenanceSheet = .add(nil)
        router.settingsSheet = .language
        router.path = []
        model.notices.post(NoticeRequest(kind: .scheduleTest, scope: aScope, title: "Scheduled charging works", body: "The result."))
        center.tap(NoticeRequest.id(.scheduleTest, aScope))
        NoticeTaps.route(model.notices.opened!, model: model, router: router)
        XCTAssertNil(router.maintenanceSheet); XCTAssertNil(router.settingsSheet)
        XCTAssertEqual(router.path, [.battery])
        XCTAssertEqual(model.chargeSchedule.testDialog?.title, "Scheduled charging works")
        XCTAssertEqual(model.chargeSchedule.testDialog?.text, "The result.")
        model.select(b.id)
        XCTAssertNil(model.chargeSchedule.testDialog, "never on another scooter's page")
        // A scooter no longer saved: Volt as it was.
        router.path = []
        NoticeTaps.route(Notices.Opened(kind: .maintenance, scope: UUID().uuidString), model: model, router: router)
        XCTAssertEqual(router.path, [])
    }

    /// #835 r1: a maintenance or schedule-test tap also closes Record this charge's question (a sheet over the whole
    /// app), so the page it opens, and the schedule test's result dialog, aren't left behind it.
    @MainActor func testANoticeRouteClosesRecordThisChargesQuestion() {
        let model = makeModel(storage: InMemoryScooterListStorage())
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0A", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(a)
        model.select(a.id)
        let router = Router()
        for (kind, page) in [(NoticeKind.maintenance, [Route.service, .maintenance]), (.scheduleTest, [Route.battery])] {
            router.path = [.battery, .batteryHistory]
            router.chargeRecordAsking = true
            model.notices.post(NoticeRequest(kind: kind, scope: a.id.uuidString, title: "t", body: "b"))
            center.tap(NoticeRequest.id(kind, a.id.uuidString))
            NoticeTaps.route(model.notices.opened!, model: model, router: router)
            model.notices.opened = nil
            XCTAssertFalse(router.chargeRecordAsking, "\(kind): the question closed")
            XCTAssertTrue(router.sheets.isEmpty, "\(kind)")
            XCTAssertEqual(router.path, page, "\(kind)")
        }
        // Another scooter's maintenance notice routes nowhere, so the question stays.
        let b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0B", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(b)
        router.chargeRecordAsking = true
        model.notices.post(NoticeRequest(kind: .maintenance, scope: b.id.uuidString, title: "t", body: "b"))
        center.tap(NoticeRequest.id(.maintenance, b.id.uuidString))
        NoticeTaps.route(model.notices.opened!, model: model, router: router)
        XCTAssertTrue(router.chargeRecordAsking, "no route: the question stays")
    }

    /// #798 r1: a notice's route beats an expired return (MainActivity.showMaintenanceFromNotice → clearAway). iOS hands
    /// the tap over before the scene is active again, so the route lands first and the return must not close it.
    @MainActor func testANoticeRouteBeatsAnExpiredReturn() {
        let model = makeModel(storage: InMemoryScooterListStorage())
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0A", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(a)
        model.select(a.id)
        let router = Router()
        let away = SubPageAway.shared
        let savedNow = away.now
        var clock: Int64 = 1_000_000
        away.now = { clock }
        away.resetForTests()
        defer { away.now = savedNow; away.resetForTests() }
        for kind in [NoticeKind.maintenance, .scheduleTest] {
            router.path = [.settings, .units]
            away.phaseChanged(from: .active, to: .background, router: router)
            XCTAssertNotNil(away.awayAt, "left over a sub-page: the clock runs")
            clock += 120_000
            model.notices.post(NoticeRequest(kind: kind, scope: a.id.uuidString, title: "t", body: "b"))
            center.tap(NoticeRequest.id(kind, a.id.uuidString))
            NoticeTaps.route(model.notices.opened!, model: model, router: router)
            model.notices.opened = nil
            let routed = router.path
            XCTAssertNil(away.awayAt, "the route stops the clock")
            away.phaseChanged(from: .background, to: .active, router: router)
            XCTAssertEqual(router.path, routed, "\(kind): the notice's page stays, though two minutes passed")
        }
        XCTAssertEqual(router.path, [.battery])
    }

    func testForgettingAScooterWithdrawsItsNoticesAndTheBookChecksAtItsPoints() {
        let storage = InMemoryScooterListStorage()
        let model = makeModel(storage: storage)
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0C", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(a)
        let s = a.id.uuidString
        model.notices.post(NoticeRequest(kind: .chargeDone, scope: s, title: "t", body: "b"))
        model.notices.post(NoticeRequest(kind: .missedStart, scope: s, title: "t", body: "b"))
        model.notices.post(NoticeRequest(kind: .maintenance, scope: s, title: "t", body: "b"))
        XCTAssertTrue(model.forget(a.id), "a scooter without a key goes at once")
        XCTAssertTrue(center.all.isEmpty, "forgetting a scooter withdraws all its notices")
        // The book's check points: the first reading of a connection, a reading that changed the count, the end.
        var points: [String] = []
        let book = MaintenanceBook(storage: Prefs())
        book.checkPoint = { scope, ended in points.append((ended ? "end " : "check ") + scope) }
        book.observe("X", km: 10, bits: 32)
        book.observe("X", km: 10, bits: 32)
        book.flush()
        XCTAssertEqual(points, ["check X", "end X"], "reminders off: only the first reading and the end")
    }
}
