// tests/MaintenanceBackupTest.java on the iPhone, as far as the iPhone's backup engine goes: it has no restore or merge
// plan yet (BackupArchive stages, BackupRewrite rewrites), so the restore and merge are checked on what they do to a
// document: the backup rules (Scooter preferences that remap with the scooter; the notified bookkeeping never backed
// up), a Replace everything (the bytes, kept exactly), a merge onto another profile (movedToAnotherScooter: the raw
// baseline goes, the count stays, nothing else changes), and the reminders added before any reading (owner, Nov 11).

import XCTest
@testable import VoltKit

final class MaintenanceBackupTests: XCTestCase {
    private let wall: Int64 = 1_800_000_000_000
    private let utc = TimeZone(identifier: "UTC")!

    private func document(_ firstKm: Double, _ lastKm: Double, _ id: String) -> String {
        var s = MaintenanceStore.Settings()
        s.on = true
        _ = s.distance.observe(firstKm, 32, wall - 1000)
        _ = s.distance.observe(lastKm, 32, wall)
        _ = MaintenancePolicy.add(&s.reminders, MaintenancePolicy.create(id: id, task: MaintenanceDefaults.brakes, name: "", km: 300.0, days: 0,
                                                                         months: 0, notify: true, baseWall: wall, baseAccKm: s.distance.accumulatedKm, nowWall: wall)!)
        return MaintenanceStore.encode(s)
    }

    func testRulesAndMerge() {
        let main = PrefsRegistry.rule("app_settings", MaintenanceStore.key("a"))
        let seen = PrefsRegistry.rule("app_settings", MaintenanceStore.seenKey("a"))
        XCTAssertEqual(main?.category, .scooterPreferences, "the reminders are backed up as Scooter preferences")
        XCTAssertTrue(seen != nil && seen?.category == nil, "the notified bookkeeping is never backed up")
        let forA = document(1000, 1250.5, "ra"), forB = document(40, 41, "rb")
        XCTAssertEqual(MaintenanceStore.decode(forA).distance.lastRawKm, 1250.5, "the same profile keeps its raw baseline")
        XCTAssertEqual(MaintenanceStore.encode(MaintenanceStore.decode(forB)), forB, "a scooter restored under its own id keeps its document exactly")
        let movedText = MaintenanceStore.movedToAnotherScooter(MaintenanceStore.key("c"), forA)
        var moved = MaintenanceStore.decode(movedText)
        let was = MaintenanceStore.decode(forA)
        XCTAssertTrue(moved.find("ra") != nil && moved.on, "the backup's reminders move with the scooter")
        XCTAssertTrue(!moved.distance.hasBaseline && moved.distance.accumulatedKm == was.distance.accumulatedKm && moved.distance.everRead,
                      "onto another profile: the raw baseline goes, the count stays")
        XCTAssertEqual(movedText, forA.replacingOccurrences(of: "\"lastRawKm\":1250.5,", with: ""), "nothing else in the document changes")
        _ = moved.distance.observe(77.7, 32, wall + 1)
        XCTAssertEqual(moved.distance.accumulatedKm, was.distance.accumulatedKm, "the mapped scooter's first reading adds nothing")
    }

    func testOfflineAdded() throws {
        var s = MaintenanceStore.Settings()
        s.on = true
        _ = MaintenancePolicy.add(&s.reminders, MaintenancePolicy.create(id: "oil", task: "", name: "Oil the hinge", km: 300.0, days: 0, months: 0,
                                                                         notify: true, baseWall: wall, baseAccKm: .nan, nowWall: wall)!)
        _ = MaintenancePolicy.add(&s.reminders, MaintenancePolicy.create(id: "bell", task: "", name: "Check the bell", km: nil, days: 0, months: 2,
                                                                         notify: true, baseWall: wall, baseAccKm: .nan, nowWall: wall)!)
        let offline = MaintenanceStore.encode(s)
        XCTAssertEqual(MaintenanceStore.encode(MaintenanceStore.decode(offline)), offline, "reminders added before any reading restore exactly")
        let moved = MaintenanceStore.movedToAnotherScooter(MaintenanceStore.key("c"), offline)
        XCTAssertEqual(moved, offline, "onto another scooter: nothing was read, so nothing is dropped")
        var back = MaintenanceStore.decode(moved)
        let oilBefore = try XCTUnwrap(back.find("oil")), bellBefore = try XCTUnwrap(back.find("bell"))
        XCTAssertTrue(back.reminders.count == 2 && MaintenancePolicy.pending(oilBefore) && !MaintenancePolicy.pending(bellBefore), "the distance one waits")
        _ = back.distance.observe(4321.0, 32, wall + 86_400_000)
        XCTAssertTrue(MaintenancePolicy.settle(&back.reminders, back.distance.accumulatedKm), "the first reading afterwards settles it")
        let oil = try XCTUnwrap(back.find("oil"))
        let st = MaintenancePolicy.status(oil, wall + 86_400_000, back.distance.accumulatedKm, utc)
        XCTAssertTrue(st.state == .ok && st.kmLeft == 300, "not due at the first connection: the whole 300 km left")
        XCTAssertTrue(oil.baseWall == wall && back.find("bell")?.baseWall == wall, "no count start was reset")
    }
}
