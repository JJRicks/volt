// tests/MaintenanceStoreTest.java on the iPhone: the per-scooter maintenance JSON (keys and backup rules, round trip,
// tolerant decoding, kept unknown fields, caps, the merge clear) and the manual table's shape, case for case. Java's
// refused Interval and Source constructors have no counterpart: the Swift table is a literal, and
// MaintenanceParityTests checks it entry for entry against Android's.

import XCTest
@testable import VoltKit

final class MaintenanceStoreTests: XCTestCase {
    private let wall: Int64 = 1_800_000_000_000, day: Int64 = 86_400_000
    private let utc = TimeZone(identifier: "UTC")!

    func testKeys() {
        XCTAssertEqual(MaintenanceStore.key("abc"), "maintenance_v1_abc")
        XCTAssertEqual(MaintenanceStore.seenKey("abc"), "maintenance_seen_abc")
        let main = PrefsRegistry.rule("app_settings", MaintenanceStore.key("abc-1"))
        let seen = PrefsRegistry.rule("app_settings", MaintenanceStore.seenKey("abc-1"))
        XCTAssertTrue(main?.category == .scooterPreferences && main?.type == .string && main?.profile(MaintenanceStore.key("abc-1")) == "abc-1"
                      && main?.rename(MaintenanceStore.key("abc-1"), to: "new") == MaintenanceStore.key("new"),
                      "reminders are Scooter preferences and remap with the scooter")
        XCTAssertTrue(seen != nil && seen?.category == nil && seen?.profile(MaintenanceStore.seenKey("abc-1")) == "abc-1",
                      "the notified bookkeeping stays on this phone")
    }

    private func sample() -> MaintenanceStore.Settings {
        var s = MaintenanceStore.Settings()
        s.on = true
        _ = s.distance.observe(2009.4, 32, wall - 40 * day)
        _ = s.distance.observe(2347.5, 32, wall)
        s.distance.resetWall = wall - 50 * day
        var brakes = MaintenancePolicy.create(id: "r1", task: MaintenanceDefaults.brakes, name: "", km: 300 * 1.609344, days: 0, months: 0,
                                              notify: true, baseWall: wall - 30 * day, baseAccKm: 100.25, nowWall: wall - 30 * day)!
        MaintenancePolicy.markDone(&brakes, doneWall: wall - 10 * day, accKmThen: 250.5, nowWall: wall - 10 * day)
        _ = MaintenancePolicy.snooze(&brakes, days: 7, nowWall: wall, accKmNow: 338.1, zone: utc)
        let custom = MaintenancePolicy.create(id: "r2", task: "", name: "Kickstand \"spring\" \\ check 🛴\n", km: nil, days: 0, months: 3,
                                              notify: false, baseWall: wall, baseAccKm: .nan, nowWall: wall)!
        _ = MaintenancePolicy.add(&s.reminders, brakes)
        _ = MaintenancePolicy.add(&s.reminders, custom)
        return s
    }

    func testRoundTrip() throws {
        let s = sample()
        let json = MaintenanceStore.encode(s)
        let back = MaintenanceStore.decode(json)
        XCTAssertEqual(MaintenanceStore.encode(back), json, "encode(decode(encode(s))) is stable")
        XCTAssertTrue(back.on && back.distance.lastRawKm == 2347.5 && back.distance.bits == 32 && back.distance.accumulatedKm == s.distance.accumulatedKm
                      && back.distance.lastWall == wall && back.distance.resetWall == wall - 50 * day, "the distance state round-trips")
        let b = try XCTUnwrap(back.find("r1")), c = try XCTUnwrap(back.find("r2"))
        XCTAssertEqual(back.reminders.count, 2)
        XCTAssertTrue(b.km == 300 * 1.609344 && b.baseAccKm == 250.5 && b.baseWall == wall - 10 * day && b.snoozeUntil == wall + 7 * day
                      && b.notify && b.task == MaintenanceDefaults.brakes, "km stay exact (300 mi), with the count start and snooze")
        XCTAssertTrue(b.events.count == 3 && b.events[0].type == MaintenancePolicy.added && b.events[0].accKm == 100.25
                      && b.events[2].type == MaintenancePolicy.snoozed, "history round-trips")
        XCTAssertTrue(c.km == nil && c.months == 3 && !c.notify && c.baseAccKm.isNaN && c.name == "Kickstand \"spring\" \\ check 🛴\n" && c.task.isEmpty,
                      "a free-text name is kept verbatim")
        let off = MaintenanceStore.decode(MaintenanceStore.encode(MaintenanceStore.Settings()))
        XCTAssertTrue(!off.on && off.reminders.isEmpty && !off.distance.hasBaseline && !off.distance.everRead, "an empty document stays empty")
        XCTAssertFalse(MaintenanceStore.encode(MaintenanceStore.Settings()).contains("lastRawKm"), "no baseline, no lastRawKm")
    }

    func testTolerant() throws {
        let deep = "{" + String(repeating: "\"a\":{", count: 20) + "1" + String(repeating: "}", count: 20) + "}"
        for bad: String? in [nil, "", "garbage", "[]", "{\"on\":true", "{\"on\":true,\"on\":false}", "\"text\"", "7", "{\"on\":true}x", deep] {
            let s = MaintenanceStore.decode(bad)
            XCTAssertTrue(!s.on && s.reminders.isEmpty, "unreadable is off with no reminders: \(bad ?? "nil")")
        }
        var huge = "{\"on\":true,\"pad\":\""
        while huge.utf16.count <= MaintenanceStore.maxLength { huge += "xxxxxxxxxx" }
        huge += "\"}"
        XCTAssertFalse(MaintenanceStore.decode(huge).on, "an oversized document is unreadable")
        let typed = MaintenanceStore.decode("{\"on\":\"yes\",\"distance\":{\"lastRawKm\":\"5\",\"accKm\":-3,\"bits\":12,\"lastWall\":-9},\"reminders\":7}")
        XCTAssertTrue(!typed.on && !typed.distance.hasBaseline && typed.distance.accumulatedKm == 0 && typed.distance.bits == 0
                      && typed.distance.lastWall == 0 && typed.reminders.isEmpty, "wrong field types fall back field by field")
        let good = "{\"id\":\"ok\",\"task\":\"brakes\",\"name\":\"\",\"km\":100.0,\"days\":0,\"months\":0,\"notify\":true,\"baseAccKm\":5.0,\"baseWall\":\(wall),\"snoozeUntil\":0,\"events\":["
            + "{\"t\":\"done\",\"wall\":\(wall)},{\"t\":\"\",\"wall\":5},{\"t\":\"done\",\"wall\":-1},7,{\"t\":\"done\",\"wall\":\(wall + 1),\"accKm\":\"x\"}]}"
        let badReminders = ["7", "{}", "{\"id\":\"x\",\"task\":\"\",\"name\":\"\",\"km\":10.0,\"baseWall\":\(wall)}",
                            "{\"id\":\"x\",\"task\":\"brakes\",\"km\":-1.0,\"baseWall\":\(wall)}",
                            "{\"id\":\"x\",\"task\":\"brakes\",\"km\":\"10\",\"baseWall\":\(wall)}",
                            "{\"id\":\"x\",\"task\":\"brakes\",\"days\":3,\"months\":2,\"baseWall\":\(wall)}",
                            "{\"id\":\"x\",\"task\":\"brakes\",\"days\":3}",
                            "{\"id\":\"x\",\"task\":\"brakes\",\"days\":3.5,\"baseWall\":\(wall)}"]
        let mixed = MaintenanceStore.decode("{\"v\":1,\"on\":true,\"reminders\":[" + badReminders.joined(separator: ",") + "," + good + "," + good + "]}")
        XCTAssertTrue(mixed.on && mixed.reminders.count == 1 && mixed.reminders[0].id == "ok", "a malformed reminder is dropped, the good one (once) kept")
        let ok = mixed.reminders[0]
        XCTAssertTrue(ok.events.count == 2 && ok.events[1].accKm.isNaN, "a malformed event is dropped; an unreadable distance becomes unknown")
        let unknownTask = MaintenanceStore.decode("{\"on\":true,\"reminders\":[{\"id\":\"f\",\"task\":\"chain_lube\",\"name\":\"\",\"days\":30,\"baseWall\":\(wall)}]}")
        XCTAssertTrue(unknownTask.reminders.count == 1 && unknownTask.reminders[0].task == "chain_lube", "a task id from a newer version is kept")
    }

    func testUnknownFields() {
        let newer = "{\"v\":2,\"on\":true,\"future\":{\"deep\":[1,2.5,null,true,\"x\"]},\"distance\":{\"accKm\":12.5,\"lastRawKm\":99.9,\"bits\":16,\"lastWall\":\(wall),\"source\":\"uwb\"},"
            + "\"reminders\":[{\"id\":\"a\",\"task\":\"lights\",\"name\":\"\",\"days\":7,\"baseWall\":\(wall),\"colour\":\"red\",\"events\":[{\"t\":\"skipped\",\"wall\":\(wall),\"why\":\"rain\"}]}]}"
        let s = MaintenanceStore.decode(newer)
        XCTAssertTrue(s.on && s.reminders.count == 1 && s.distance.accumulatedKm == 12.5, "a newer document is read for what this version knows")
        let again = MaintenanceStore.encode(s)
        for kept in ["\"future\":{\"deep\":[1,2.5,null,true,\"x\"]}", "\"colour\":\"red\"", "\"why\":\"rain\"", "\"source\":\"uwb\"", "\"t\":\"skipped\""] {
            XCTAssertTrue(again.contains(kept), "unknown fields are kept: \(kept) in \(again)")
        }
        XCTAssertEqual(MaintenanceStore.encode(MaintenanceStore.decode(again)), again, "and stay stable")
    }

    func testCaps() {
        var list = ""
        for i in 0..<45 {
            if i > 0 { list += "," }
            list += "{\"id\":\"r\(i)\",\"task\":\"lights\",\"name\":\"\",\"days\":7,\"baseWall\":\(wall),\"events\":["
            for e in 0..<30 { list += (e > 0 ? "," : "") + "{\"t\":\"done\",\"wall\":\(wall + Int64(e))}" }
            list += "]}"
        }
        let s = MaintenanceStore.decode("{\"on\":true,\"reminders\":[" + list + "]}")
        XCTAssertTrue(s.reminders.count == MaintenancePolicy.maxReminders && s.reminders[29].id == "r29", "decoding keeps the first 30 reminders")
        XCTAssertTrue(s.reminders[0].events.count == MaintenancePolicy.maxEvents && s.reminders[0].events[0].wall == wall + 10, "and the last 20 events")
        let json = MaintenanceStore.encode(s)
        XCTAssertLessThan(json.utf16.count, 64 * 1024, "a full document stays small")
        var over = MaintenanceStore.decode(json)
        for i in 0..<5 {
            over.reminders.append(MaintenancePolicy.create(id: "x\(i)", task: "", name: "Extra", km: nil, days: 7, months: 0, notify: true,
                                                           baseWall: wall, baseAccKm: .nan, nowWall: wall)!)
        }
        XCTAssertEqual(MaintenanceStore.decode(MaintenanceStore.encode(over)).reminders.count, MaintenancePolicy.maxReminders, "never past the cap")
    }

    func testMerge() {
        let json = MaintenanceStore.encode(sample())
        let moved = MaintenanceStore.movedToAnotherScooter(MaintenanceStore.key("p"), json)
        var s = MaintenanceStore.decode(moved)
        let before = MaintenanceStore.decode(json)
        XCTAssertTrue(!s.distance.hasBaseline && s.distance.everRead && s.distance.accumulatedKm == before.distance.accumulatedKm && s.reminders.count == 2,
                      "moved onto another scooter: the raw baseline goes, the count and reminders stay")
        XCTAssertEqual(moved, json.replacingOccurrences(of: "\"lastRawKm\":2347.5,", with: ""), "nothing else changes")
        XCTAssertEqual(MaintenanceStore.movedToAnotherScooter(MaintenanceStore.key("p"), moved), moved, "no baseline: unchanged")
        XCTAssertEqual(MaintenanceStore.movedToAnotherScooter(MaintenanceStore.key("p"), "garbage"), "garbage", "unreadable text is passed on")
        XCTAssertEqual(MaintenanceStore.movedToAnotherScooter("charge_alerts_p", json), json, "other keys are untouched")
        _ = s.distance.observe(50.0, 32, wall + day)
        XCTAssertEqual(s.distance.accumulatedKm, before.distance.accumulatedKm, "the next reading on the new scooter adds nothing")
    }

    /// Java's String.format prints a value that isn't finite as a word; JavaFormat.fixed must too, never trap (#715 review).
    func testFixedOfNonFiniteIsJavas() {
        XCTAssertEqual(JavaFormat.fixed(.nan, 1), "NaN")
        XCTAssertEqual(JavaFormat.fixed(.infinity, 0), "Infinity")
        XCTAssertEqual(JavaFormat.fixed(-.infinity, 2), "-Infinity")
        XCTAssertEqual(JavaFormat.fixed(1.25, 1), "1.3")
    }

    func testDefaults() {
        XCTAssertTrue(MaintenanceDefaults.forModel(nil).kind == .unknownModel && MaintenanceDefaults.forModel(" ").kind == .unknownModel, "no model name")
        XCTAssertTrue(MaintenanceDefaults.tasks.count == 8 && Set(MaintenanceDefaults.tasks).count == 8, "eight stable suggested task ids")
        for task in MaintenanceDefaults.tasks {
            XCTAssertTrue(task.range(of: "^[a-z_]{1,16}$", options: .regularExpression) != nil, "short stable task ids: \(task)")
        }
    }

    private let scheduled = ["GT3", "GT3 Pro", "GT3 Max", "ST3", "ST3 Pro", "V25i Pro II", "V40i Pro II", "V50i Pro II", "K100", "K100 Pro",
                             "K100 Max", "S40", "S60", "V40i Pro", "V50i Pro", "V40i", "V40 Pro", "V25", "V25i Pro", "S65C", "UT5 Max"]
    private let pressure = ["S40", "S60", "V40i Pro", "V50i Pro", "V40i", "V40 Pro", "V25", "V25i Pro", "S65C"]
    private let battery = ["GT3", "GT3 Pro", "GT3 Max", "ST3", "ST3 Pro", "V25i Pro II", "V40i Pro II", "V50i Pro II", "K100", "K100 Pro", "K100 Max"]

    func testManuals() {
        var seen = Set<String>()
        for i in MaintenanceDefaults.table {
            XCTAssertTrue(scheduled.contains(i.model), "only models whose manual has a schedule: \(i.model)")
            XCTAssertTrue(seen.insert(i.model + "/" + i.task).inserted, "one entry per task per model: \(i.model) \(i.task)")
            XCTAssertTrue(i.source.title.hasPrefix("NAVEE ") && i.source.edition == (i.model == "UT5 Max" ? "\u{2014}" : "2026-03")
                          && i.source.page.range(of: "^\\d{2}$", options: .regularExpression) != nil, "every entry cites its manual and page: \(i.model)")
        }
        for model in scheduled {
            let r = MaintenanceDefaults.forModel(model)
            XCTAssertEqual(r.kind, .listed, model)
            let tasks = Set(r.intervals.map { $0.task })
            XCTAssertTrue(tasks.isSuperset(of: [MaintenanceDefaults.tireTread, MaintenanceDefaults.boltsFolding, MaintenanceDefaults.brakes,
                                                MaintenanceDefaults.steering]), "every schedule's shared rows: \(model)")
            XCTAssertEqual(tasks.contains(MaintenanceDefaults.tirePressure), pressure.contains(model), "tire pressure: \(model)")
            XCTAssertEqual(tasks.contains(MaintenanceDefaults.batteryStorage), battery.contains(model), "battery storage: \(model)")
            XCTAssertTrue(!tasks.contains(MaintenanceDefaults.lights) && !tasks.contains(MaintenanceDefaults.cleanDry), "no lights or cleaning: \(model)")
        }
        for model in ["UT5 Ultra X", "N65i", "GT5 Max", "G5 Pro", "V3 Pro", "S65"] {
            XCTAssertEqual(MaintenanceDefaults.forModel(model).kind, .notListed, "searched, nothing stated: \(model)")
        }
        let gt3Max = MaintenanceDefaults.forModel("GT3 MAX")
        XCTAssertTrue(gt3Max.kind == .listed && gt3Max.intervals.count == 5, "the upper-case name finds the GT3 Max schedule")
        for i in gt3Max.intervals {
            switch i.task {
            case MaintenanceDefaults.brakes: XCTAssertTrue(i.km == 500.0 && i.months == 6 && i.days == 0 && i.source.page == "10")
            case MaintenanceDefaults.tireTread: XCTAssertTrue(i.km == 500.0 && i.months == 6 && i.source.page == "09")
            case MaintenanceDefaults.boltsFolding: XCTAssertTrue(i.km == nil && i.months == 3)
            case MaintenanceDefaults.steering: XCTAssertTrue(i.km == 1000.0 && i.months == 12)
            case MaintenanceDefaults.batteryStorage: XCTAssertTrue(i.km == nil && i.days == 60)
            default: XCTFail("unexpected GT3 Max task \(i.task)")
            }
        }
        let ut5Max = MaintenanceDefaults.forModel("UT5 MAX")
        XCTAssertTrue(ut5Max.kind == .listed && ut5Max.intervals.count == 4, "the UT5 Max lists the four rows of pp. 14-15")
        for i in ut5Max.intervals {
            XCTAssertTrue(i.source.title == "NAVEE UT5 Max printed manual"
                          && i.source.edition.range(of: "[\\p{L}\\d]", options: .regularExpression) == nil, "a mark, no word to translate")
            switch i.task {
            case MaintenanceDefaults.tireTread: XCTAssertTrue(i.km == 500.0 && i.months == 6 && i.source.page == "14")
            case MaintenanceDefaults.boltsFolding: XCTAssertTrue(i.km == nil && i.months == 3 && i.source.page == "14")
            case MaintenanceDefaults.brakes: XCTAssertTrue(i.km == 500.0 && i.months == 6 && i.source.page == "15")
            case MaintenanceDefaults.steering: XCTAssertTrue(i.km == 1000.0 && i.months == 12 && i.source.page == "15")
            default: XCTFail("unexpected UT5 Max task \(i.task)")
            }
        }
        for i in MaintenanceDefaults.forModel("V40 Pro").intervals where i.task == MaintenanceDefaults.tirePressure {
            XCTAssertTrue(i.km == nil && i.months == 1 && i.source.page == "05", "V40 Pro tire pressure: every month, p. 05")
        }
    }
}
