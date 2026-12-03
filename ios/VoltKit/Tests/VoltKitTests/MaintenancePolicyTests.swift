// tests/MaintenancePolicyTest.java on the iPhone: reminder status (distance, time, either), SOON at 80 %, snooze, done,
// calendar arithmetic (month ends, a leap day, daylight saving, the phone's zone) and the caps, case for case. Java's
// IllegalArgumentException is create's nil and snooze's false here.

import XCTest
@testable import VoltKit

final class MaintenancePolicyTests: XCTestCase {
    private let denver = TimeZone(identifier: "America/Denver")!, utc = TimeZone(identifier: "UTC")!
    private let hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    private func at(_ zone: TimeZone, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Int64 {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let date = c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        return Int64(date.timeIntervalSince1970 * 1000)
    }

    private func create(_ id: String, _ task: String, _ name: String, _ km: Double?, _ days: Int, _ months: Int,
                        _ base: Int64, _ acc: Double, _ now: Int64) -> MaintenancePolicy.Reminder? {
        MaintenancePolicy.create(id: id, task: task, name: name, km: km, days: days, months: months, notify: true,
                                 baseWall: base, baseAccKm: acc, nowWall: now)
    }

    private func distanceReminder(_ now: Int64) -> MaintenancePolicy.Reminder {
        create("r1", MaintenanceDefaults.brakes, "", 300.0, 0, 0, now, 1000, now)!
    }

    func testDistance() {
        let now = at(denver, 2026, 11, 6, 9, 0)
        let r = distanceReminder(now)
        XCTAssertTrue(r.byDistance && !r.byTime && r.events.count == 1 && r.events[0].type == MaintenancePolicy.added, "Added recorded")
        var s = MaintenancePolicy.status(r, now, 1000, denver)
        XCTAssertTrue(s.state == .ok && s.fraction == 0 && near(s.kmLeft, 300) && s.dueWall == 0, "fresh: OK")
        s = MaintenancePolicy.status(r, now, 1239.9, denver)
        XCTAssertTrue(s.state == .ok && near(s.kmLeft, 60.1), "under 80 %: OK")
        s = MaintenancePolicy.status(r, now, 1240, denver)
        XCTAssertTrue(s.state == .soon && near(s.fraction, 0.8), "80 %: SOON")
        s = MaintenancePolicy.status(r, now, 1300, denver)
        XCTAssertTrue(s.state == .due && s.fraction == 1 && s.kmLeft == 0, "the interval reached: DUE")
        s = MaintenancePolicy.status(r, now, 1450, denver)
        XCTAssertTrue(s.state == .due && s.fraction == 1 && near(s.kmLeft, -150), "past it: still DUE")
        XCTAssertEqual(MaintenancePolicy.status(r, now, .nan, denver).state, .waiting, "the odometer never read: waiting")
        let miles = MaintenancePolicy.create(id: "m", task: "", name: "Chain-free belt look", km: 300 * 1.609344, days: 0, months: 0,
                                             notify: false, baseWall: now, baseAccKm: 0, nowWall: now)!
        XCTAssertEqual(MaintenancePolicy.status(miles, now, 300 * 1.609344, denver).state, .due, "miles come due exactly")
        let before = create("bd", MaintenanceDefaults.brakes, "", 500.0, 0, 0, now, -1000, now)!
        let sb = MaintenancePolicy.status(before, now, 0, denver)
        XCTAssertTrue(sb.state == .due && near(sb.kmLeft, -500), "a backdated base counts its whole distance")
    }

    func testTime() {
        let base = at(denver, 2026, 11, 1, 18, 30)
        let r = create("t", MaintenanceDefaults.tirePressure, "", nil, 14, 0, base, .nan, base)!
        let due = at(denver, 2026, 11, 15, 0, 0)
        XCTAssertEqual(MaintenancePolicy.dueWall(r, denver), due, "due from the start of the due day")
        var s = MaintenancePolicy.status(r, base, .nan, denver)
        XCTAssertTrue(s.state == .ok && s.daysLeft == 14 && s.dueWall == due && s.kmLeft.isNaN, "works without the odometer")
        s = MaintenancePolicy.status(r, at(denver, 2026, 11, 12, 12, 0), .nan, denver)
        XCTAssertTrue(s.state == .soon && s.daysLeft == 3, "past 80 %: SOON")
        s = MaintenancePolicy.status(r, due - 1, .nan, denver)
        XCTAssertTrue(s.state == .soon && s.daysLeft == 1, "the day before: not yet due")
        s = MaintenancePolicy.status(r, due, .nan, denver)
        XCTAssertTrue(s.state == .due && s.daysLeft == 0, "midnight of the due day: DUE")
        s = MaintenancePolicy.status(r, due + 3 * day + hour, .nan, denver)
        XCTAssertTrue(s.state == .due && s.daysLeft == -3, "overdue by three days")
    }

    func testEither() {
        let base = at(utc, 2026, 1, 10, 12, 0)
        let r = create("e", MaintenanceDefaults.boltsFolding, "", 250.0, 0, 1, base, 100, base)!
        XCTAssertTrue(r.byDistance && r.byTime, "Either has both parts")
        var s = MaintenancePolicy.status(r, base + day, 350, utc)
        XCTAssertTrue(s.state == .due && s.daysLeft > 0, "the distance part first")
        s = MaintenancePolicy.status(r, at(utc, 2026, 2, 10, 0, 0), 120, utc)
        XCTAssertTrue(s.state == .due && near(s.kmLeft, 230), "the month first")
        s = MaintenancePolicy.status(r, base + day, 310, utc)
        XCTAssertTrue(s.state == .soon && near(s.fraction, 0.84), "the larger part sets the progress")
        s = MaintenancePolicy.status(r, base + day, .nan, utc)
        XCTAssertTrue(s.state == .ok && s.kmLeft.isNaN, "Either still counts its time without the odometer")
    }

    func testSnooze() {
        let now = at(denver, 2026, 11, 6, 9, 0)
        var r = distanceReminder(now)
        XCTAssertEqual(MaintenancePolicy.status(r, now, 1300, denver).state, .due)
        XCTAssertTrue(MaintenancePolicy.snooze(&r, days: 3, nowWall: now, accKmNow: 1300, zone: denver))
        XCTAssertTrue(r.snoozeUntil == at(denver, 2026, 11, 9, 9, 0) && r.events.last?.type == MaintenancePolicy.snoozed, "3 calendar days")
        XCTAssertEqual(MaintenancePolicy.status(r, now + day, 1350, denver).state, .snoozed, "snooze hides DUE")
        XCTAssertEqual(MaintenancePolicy.status(r, r.snoozeUntil, 1350, denver).state, .due, "DUE again when the snooze ends")
        var soon = distanceReminder(now)
        _ = MaintenancePolicy.snooze(&soon, days: 1, nowWall: now, accKmNow: 1000, zone: denver)
        XCTAssertEqual(MaintenancePolicy.status(soon, now + hour, 1250, denver).state, .soon, "a snooze never hides SOON")
        XCTAssertEqual(MaintenancePolicy.status(soon, now + 2 * hour, 1300, denver).state, .snoozed, "coming due during a snooze stays hidden")
        let beforeDst = at(denver, 2026, 10, 31, 20, 0)
        var dst = distanceReminder(beforeDst)
        _ = MaintenancePolicy.snooze(&dst, days: 7, nowWall: beforeDst, accKmNow: 1300, zone: denver)
        XCTAssertTrue(dst.snoozeUntil == at(denver, 2026, 11, 7, 20, 0) && dst.snoozeUntil - beforeDst == 7 * day + hour,
                      "a week across the DST change ends at the same clock time")
        for bad in [0, 2, 14, -1] {
            var copy = dst
            XCTAssertFalse(MaintenancePolicy.snooze(&copy, days: bad, nowWall: beforeDst, accKmNow: 0, zone: denver), "only 1, 3 or 7: \(bad)")
            XCTAssertEqual(copy, dst, "a refused snooze changes nothing")
        }
    }

    func testDone() {
        let now = at(denver, 2026, 11, 6, 9, 0)
        var r = distanceReminder(now)
        _ = MaintenancePolicy.snooze(&r, days: 1, nowWall: now, accKmNow: 1300, zone: denver)
        MaintenancePolicy.markDone(&r, doneWall: now + hour, accKmThen: 1305, nowWall: now + hour)
        XCTAssertTrue(r.baseAccKm == 1305 && r.baseWall == now + hour && r.snoozeUntil == 0, "done restarts the count and ends the snooze")
        XCTAssertEqual(MaintenancePolicy.status(r, now + hour, 1305, denver).state, .ok)
        XCTAssertEqual(r.events.last?.type, MaintenancePolicy.done)
        var t = create("t", MaintenanceDefaults.tirePressure, "", nil, 14, 0, now, .nan, now)!
        let august = at(denver, 2026, 8, 20, 10, 0)
        MaintenancePolicy.markDone(&t, doneWall: august, accKmThen: .nan, nowWall: now)
        XCTAssertTrue(t.baseWall == august && MaintenancePolicy.status(t, now, .nan, denver).state == .due, "a backdated done counts from its date")
        XCTAssertTrue(t.events[0].wall == august && t.events[0].type == MaintenancePolicy.done, "history stays in time order")
        MaintenancePolicy.markDone(&t, doneWall: now + 10 * day, accKmThen: .nan, nowWall: now)
        XCTAssertEqual(t.baseWall, now, "a done in the future is taken as now")
        let past = create("p", "", "New tires", nil, 0, 6, august, .nan, now)!
        XCTAssertTrue(past.baseWall == august && past.events[0].wall == now, "Added is when it was added")
    }

    func testCalendar() {
        let jan31 = create("m", MaintenanceDefaults.lights, "", nil, 0, 1, at(denver, 2026, 1, 31, 15, 0), .nan, at(denver, 2026, 1, 31, 15, 0))!
        XCTAssertEqual(MaintenancePolicy.dueWall(jan31, denver), at(denver, 2026, 2, 28, 0, 0), "a month from Jan 31 is Feb 28")
        let leap = create("m", MaintenanceDefaults.lights, "", nil, 0, 1, at(denver, 2028, 1, 31, 15, 0), .nan, at(denver, 2028, 1, 31, 15, 0))!
        XCTAssertEqual(MaintenancePolicy.dueWall(leap, denver), at(denver, 2028, 2, 29, 0, 0), "and Feb 29 in a leap year")
        let quarter = create("q", MaintenanceDefaults.cleanDry, "", nil, 0, 3, at(denver, 2026, 11, 30, 8, 0), .nan, at(denver, 2026, 11, 30, 8, 0))!
        XCTAssertEqual(MaintenancePolicy.dueWall(quarter, denver), at(denver, 2027, 2, 28, 0, 0), "three months from Nov 30 is Feb 28")
        let march = at(denver, 2026, 3, 1, 23, 30)
        let spring = create("s", MaintenanceDefaults.brakes, "", nil, 14, 0, march, .nan, march)!
        XCTAssertEqual(MaintenancePolicy.dueWall(spring, denver), at(denver, 2026, 3, 15, 0, 0), "across spring forward: the calendar day")
        XCTAssertEqual(MaintenancePolicy.status(spring, at(denver, 2026, 3, 14, 23, 59), .nan, denver).daysLeft, 1, "calendar days in the zone")
        XCTAssertNotEqual(MaintenancePolicy.dueWall(spring, utc), MaintenancePolicy.dueWall(spring, denver), "the zone decides the due day")
    }

    func testCaps() {
        let now = at(utc, 2026, 11, 6, 9, 0)
        var r = create("h", MaintenanceDefaults.tirePressure, "", nil, 7, 0, now, .nan, now)!
        for i in 0..<40 { MaintenancePolicy.markDone(&r, doneWall: now + Int64(i) * day, accKmThen: .nan, nowWall: now + Int64(i) * day) }
        XCTAssertTrue(r.events.count == MaintenancePolicy.maxEvents && r.events[0].wall == now + 20 * day && r.events[19].wall == now + 39 * day,
                      "history keeps the last 20 events")
        var list: [MaintenancePolicy.Reminder] = []
        for i in 0..<30 { XCTAssertTrue(MaintenancePolicy.add(&list, create("r\(i)", MaintenanceDefaults.lights, "", nil, 30, 0, now, .nan, now)!)) }
        XCTAssertTrue(!MaintenancePolicy.add(&list, create("r30", MaintenanceDefaults.lights, "", nil, 30, 0, now, .nan, now)!) && list.count == 30,
                      "a 31st reminder is refused")
        list.remove(at: 29)
        XCTAssertFalse(MaintenancePolicy.add(&list, create("r0", "", "Duplicate id", nil, 30, 0, now, .nan, now)!), "a duplicate id is refused")
        let longName = String(repeating: "a", count: 79) + "🛴" + "tail"
        let named = create("n", "", longName, nil, 30, 0, now, .nan, now)!
        XCTAssertTrue(named.name.utf16.count == 79 && named.name == String(repeating: "a", count: 79), "cut without splitting an emoji")
        XCTAssertNil(create("x", "", "  ", nil, 30, 0, now, .nan, now), "a custom reminder needs a name")
        XCTAssertNil(create("x", MaintenanceDefaults.brakes, "", nil, 0, 0, now, .nan, now), "a distance or a time")
        XCTAssertNil(create("x", MaintenanceDefaults.brakes, "", nil, 14, 1, now, .nan, now), "days or months, not both")
        XCTAssertNil(create("x", MaintenanceDefaults.brakes, "", -5.0, 0, 0, now, 0, now), "a negative distance is refused")
        XCTAssertNil(create("x", MaintenanceDefaults.brakes, "", .nan, 0, 0, now, 0, now), "a NaN distance is refused")
        XCTAssertNil(create("", MaintenanceDefaults.brakes, "", 10.0, 0, 0, now, 0, now), "a reminder needs an id")
    }
}
