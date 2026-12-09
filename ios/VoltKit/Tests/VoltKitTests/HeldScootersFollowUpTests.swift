// #1004 r2's P3 follow-ups (iPhone port J): owner keys no readable record names, and set-aside text, through Back up and
// restore. Each test names the finding it covers.

import Foundation
import XCTest
@testable import VoltKit

extension AppBackupStoresTests {
    static let otherID = "F0000000-0000-4000-8000-00000000000F"

    /// staged(p), with the backup's settings changed by `change` (a backup carrying set-aside text, for one).
    func staged(_ p: Phone, change: (inout BackupPrefs) -> Void) throws -> BackupPrepared {
        let plain = try staged(p)
        var prefs = plain.preferences
        change(&prefs)
        var table = OrderedMap<BackupSource>()
        for s in plain.sources { table.put(s.id, s) }
        let prepared = try BackupArchive.finish(p.storage, plain.kind, plain.directory, plain.data, plain.createdAtMs, plain.complete,
                                                plain.categories.keys, prefs, table, plain.fileCount, plain.totalBytes)
        prepared.appVersionCode = plain.appVersionCode
        return prepared
    }
    static func withUnreadable(_ texts: [String]) -> (inout BackupPrefs) -> Void {
        { prefs in
            var profiles = prefs["profiles"] ?? OrderedMap()
            profiles.put("unreadable", .string(SavedScooterList.text(texts)))
            prefs.put("profiles", profiles)
        }
    }
    static func keyText(_ id: String, _ key: String) -> String { "{\"id\":\"\(id)\",\"identity\":\"\(key)\"}" }

    /// F13, as #1029 r1 F04 changed it: a set-aside record and a Keychain key name the same scooter. Back up puts the
    /// phone's own key last (as the previous version did), and a restore never installs a key against a full record
    /// naming another: it installs neither, keeps both texts, and the scooter's own record can still bring its key.
    func testARecordAndTheKeychainKeyThatDisagreeInstallNeither() throws {
        let p = try phone("own-key-first")
        _ = try withScooterC(p)
        let older = "{\"id\":\"\(Self.otherID)\",\"name\":\"Old\",\"identity\":\"111111111111\",\"role\":0}"
        try p.secrets.write(Data(SavedScooterList.text([older]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        try p.storage.keys.save("222222222222", for: UUID(uuidString: Self.otherID)!)
        let prefs = try p.storage.preferences()
        guard case let .string(view)? = prefs["profiles"]?["unreadable"] else { return XCTFail("no set-aside text") }
        XCTAssertEqual(SavedScooterList.texts(view), [older, Self.keyText(Self.otherID, "222222222222")], "the Keychain's key last")
        for (name, texts) in [("own-key-new", SavedScooterList.texts(view)), ("own-key-first-order", [Self.keyText(Self.otherID, "222222222222"), older])] {
            let q = try phone(name)
            var restored = prefs
            Self.withUnreadable(texts)(&restored)
            try q.storage.setPreferences(restored)
            XCTAssertNil(q.storage.keys.keyText(for: UUID(uuidString: Self.otherID)!), name)
            XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(q.secrets)), texts, name)
        }
    }

    /// F12: a restore that fails after it wrote owner keys where the phone had none (a set-aside text's, and a new
    /// scooter's before its record) takes them out again on rollback; a key that was already here, or that the list being
    /// written back names, stays. A rollback's own writes aren't journalled.
    func testARolledBackRestoreTakesOutTheKeysItWrote() throws {
        let p = try phone("rollback-keys")
        let c = try withScooterC(p)
        let old = try p.storage.preferences()
        var incoming = old
        var profiles = incoming["profiles"]!
        guard case let .string(items)? = profiles["items"] else { return XCTFail() }
        profiles.put("items", .string(String(items.dropLast()) + ",{\"id\":\"\(A)\",\"name\":\"New\",\"identity\":\"\(keyA)\",\"role\":0}]"))
        profiles.put("unreadable", .string(SavedScooterList.text([Self.keyText(Self.otherID, "333333333333")])))
        incoming.put("profiles", profiles)
        try FileManager.default.createDirectory(at: p.storage.work.appendingPathComponent("transaction"), withIntermediateDirectories: true)
        struct Died: Error {}
        p.storage.boundary = { if $0 == "pending:profiles" { throw Died() } }
        XCTAssertThrowsError(try p.storage.setPreferences(incoming))
        let other = UUID(uuidString: Self.otherID)!, a = UUID(uuidString: A)!
        XCTAssertEqual(p.storage.keys.keyText(for: other), "333333333333", "written before the failure")
        XCTAssertEqual(p.storage.keys.keyText(for: a), keyA)
        p.storage.boundary = { _ in }
        // The rollback writes the snapshot back (BackupTransaction.rollback → setPreferences).
        var previous = BackupPrefs(); previous.put("profiles", old["profiles"]!)
        try p.storage.setPreferences(previous)
        XCTAssertNil(p.storage.keys.keyText(for: other), "the set-aside key it wrote is gone")
        XCTAssertNil(p.storage.keys.keyText(for: a), "the key written before its record is gone")
        XCTAssertEqual(p.storage.keys.keyText(for: c), keyC, "the phone's own key stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.storage.keyJournal.path), "the journal goes with the rollback")
        XCTAssertNil(try p.storage.preferences()["profiles"]?["unreadable"], "nothing left over for Back up")

        // A key already here before the restore is never journalled, and one the written-back list names stays.
        let q = try phone("rollback-kept")
        _ = try withScooterC(q)
        try q.storage.keys.save("444444444444", for: other)
        try FileManager.default.createDirectory(at: q.storage.work.appendingPathComponent("transaction"), withIntermediateDirectories: true)
        q.storage.boundary = { if $0 == "pending:profiles" { throw Died() } }
        XCTAssertThrowsError(try q.storage.setPreferences(incoming))
        q.storage.boundary = { _ in }
        var back = BackupPrefs(); back.put("profiles", incoming["profiles"]!)
        try q.storage.setPreferences(back)
        XCTAssertEqual(q.storage.keys.keyText(for: other), "444444444444", "never written over, never taken")
        XCTAssertEqual(q.storage.keys.keyText(for: a), keyA, "the list written back names A")
    }

    /// F14: a backup made while the list is held carries the owner's model answer an older restore left among the
    /// extras (it isn't lifted while held), so the scooter's answer isn't lost on a phone change.
    func testABackupMadeWhileHeldCarriesTheDeferredModelAnswer() throws {
        let p = try phone("held-answer")
        let c = try withScooterC(p)
        _ = try hold(p)
        p.defaults.set([c.uuidString: "{\"name_default\":true,\"owner_model\":\"GT5 Max\"}"], forKey: AppBackupStorage.EXTRAS)
        AppBackupStorage.liftOwnerModels(defaults: p.defaults, scooters: p.storage.scooters)
        guard case let .string(items)? = try p.storage.preferences()["profiles"]?["items"] else { return XCTFail() }
        XCTAssertTrue(items.contains("\"owner_model\":\"GT5 Max\""), items)
        XCTAssertEqual(items.components(separatedBy: "owner_model").count, 2, "written once")
        // The scooter's own answer wins over an extras copy.
        var s = p.storage.scooters.scooter(c)!
        s.ownerModel = "UT5 MAX"
        p.storage.scooters.put(s)
        guard case let .string(again)? = try p.storage.preferences()["profiles"]?["items"] else { return XCTFail() }
        XCTAssertTrue(again.contains("\"owner_model\":\"UT5 MAX\"") && !again.contains("GT5 Max"), again)
    }

    /// F15: a name typed while the list is held keeps its restored name_default flag (nameTyped waits); Set aside then
    /// clears the flag of every name that changed this session, so relaunch's liftOwnerModels doesn't clear the name and
    /// a backup writes it as typed. A scooter not renamed keeps its flag.
    func testSetAsideClearsTheDefaultFlagOfANameTypedWhileHeld() throws {
        let p = try phone("held-name")
        let c = try withScooterC(p)
        let b = UUID(uuidString: B)!
        p.storage.scooters.put(SavedScooter(id: b, name: "Scooter", hardwareAddress: "02:00:00:00:00:B0"))
        _ = try hold(p)
        p.defaults.set([c.uuidString: "{\"name_default\":true,\"owner_model\":\"GT5 Max\"}",
                        b.uuidString: "{\"name_default\":true}"], forKey: AppBackupStorage.EXTRAS)
        var s = p.storage.scooters.scooter(c)!
        s.name = "Typed"
        p.storage.scooters.put(s)
        AppBackupStorage.nameTyped(defaults: p.defaults, c, scooters: p.storage.scooters)
        XCTAssertTrue(AppBackupStorage.nameIsDefault(defaults: p.defaults, c), "waits while held")
        XCTAssertTrue(AppBackupStorage.setAside(p.storage.scooters, defaults: p.defaults, secrets: p.secrets))
        XCTAssertFalse(p.storage.scooters.held)
        XCTAssertFalse(AppBackupStorage.nameIsDefault(defaults: p.defaults, c), "the typed name is the rider's")
        XCTAssertTrue(AppBackupStorage.nameIsDefault(defaults: p.defaults, b), "not renamed: the flag stays")
        let q = try reopen(p, "held-name")
        AppBackupStorage.liftOwnerModels(defaults: q.defaults, scooters: q.storage.scooters)
        XCTAssertEqual(q.storage.scooters.scooter(c)?.name, "Typed")
        XCTAssertEqual(q.storage.scooters.scooter(c)?.ownerModel, "GT5 Max")
    }

    /// F11: after Volt is deleted and installed again, iOS keeps the Keychain's owner keys. Keys the chosen backup holds
    /// (same scooter, same key) aren't data, so Replace everything is the default; Replace isn't refused for keys it
    /// never deletes; one naming a backup's scooter with another key is refused at the review, nothing written.
    func testAReinstalledPhonesKeysTheBackupHoldsAreNoData() throws {
        let a = UUID(uuidString: A)!, other = UUID(uuidString: Self.otherID)!
        let p = try phone("reinstalled")
        try p.storage.keys.save(keyA, for: a)
        let prepared = try staged(p)
        XCTAssertTrue(BackupArchive.hasData(p.storage), "Android's rule counts the carried key")
        XCTAssertFalse(AppBackup.hasData(p.storage, prepared), "the backup holds A with this key")
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        try AppBackup.apply(p.storage, plan)
        XCTAssertEqual(p.storage.keys.keyText(for: a), keyA)
        XCTAssertEqual(Set(p.storage.scooters.scooters.map(\.id.uuidString)), [A, B])

        // A key for a scooter the backup doesn't hold: still data, and Replace keeps it (never guarded, never deleted).
        let q = try phone("reinstalled-other")
        try q.storage.keys.save("555555555555", for: other)
        let again = try staged(q)
        XCTAssertTrue(AppBackup.hasData(q.storage, again))
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertEqual(q.storage.keys.keyText(for: other), "555555555555", "Replace never deletes it")
        guard case let .string(view)? = try q.storage.preferences()["profiles"]?["unreadable"] else { return XCTFail() }
        XCTAssertEqual(SavedScooterList.texts(view), [Self.keyText(Self.otherID, "555555555555")], "and the next backup carries it")

        // Another key under the backup's scooter A: data, and Replace is refused before anything is written.
        let r = try phone("reinstalled-differs")
        try r.storage.keys.save("666666666666", for: a)
        let third = try staged(r)
        XCTAssertTrue(AppBackup.hasData(r.storage, third))
        let before = try snapshot(r)
        XCTAssertThrowsError(try AppBackup.plan(r.storage, third, BackupArchive.CATEGORIES, replace: true, chosen: nil)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_replace_owner_key_unsaved")
        }
        XCTAssertEqual(try snapshot(r), before)
        XCTAssertEqual(r.storage.keys.keyText(for: a), "666666666666")
        // Set-aside text the backup holds too isn't data either.
        let s = try phone("reinstalled-text")
        try s.secrets.write(Data(SavedScooterList.text(["kept text"]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        XCTAssertTrue(AppBackup.hasData(s.storage, try staged(s)))
        XCTAssertFalse(AppBackup.hasData(s.storage, try staged(s, change: Self.withUnreadable(["kept text"]))))
    }

    /// F10: a merge of Scooters brings in the backup's set-aside text after this phone's (none twice), and the owner key
    /// it carries goes where the phone has none.
    func testAMergeBringsInTheBackupsSetAsideText() throws {
        let p = try phone("merge-aside")
        _ = try withScooterC(p)
        try p.secrets.write(Data(SavedScooterList.text(["mine"]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let carried = Self.keyText(Self.otherID, "777777777777")
        let prepared = try staged(p, change: Self.withUnreadable(["mine", carried]))
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared))
        try AppBackup.apply(p.storage, plan)
        XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(p.secrets)), ["mine", carried])
        XCTAssertEqual(p.storage.keys.keyText(for: UUID(uuidString: Self.otherID)!), "777777777777")
        try assertNoKeyOutsideKeychain(p, [keyA, keyC, "777777777777"])
        // Without Scooters, nothing of it comes.
        let q = try phone("merge-aside-no-scooters")
        _ = try withScooterC(q)
        let again = try staged(q, change: Self.withUnreadable([carried]))
        let categories = BackupArchive.CATEGORIES.filter { $0 != "scooters" }
        var chosen = OrderedMap<String>()
        for d in try AppBackup.destinations(q.storage, again, categories) { chosen.put(d.source, BackupArchive.SKIP) }
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, categories, replace: false, chosen: chosen))
        XCTAssertNil(try SavedScooterList.stored(q.secrets))
        XCTAssertNil(q.storage.keys.keyText(for: UUID(uuidString: Self.otherID)!))
    }

    /// F16: Back up's Scooters row counts the scooters only set-aside text names, so it can be ticked when that is all
    /// there is: one per scooter ID (a held entry and its carried key are one), one per text naming none.
    func testScootersCountsSetAsideOnlyScooters() throws {
        let p = try phone("count-aside")
        try p.storage.keys.save("888888888888", for: UUID(uuidString: Self.otherID)!)
        XCTAssertEqual(try BackupArchive.inventory(p.storage)["scooters"]?[0], 0)
        XCTAssertEqual(try AppBackup.inventory(p.storage)["scooters"]?[0], 1)
        let q = try phone("count-held")
        _ = try withScooterC(q)
        _ = try hold(q)
        XCTAssertEqual(try AppBackup.inventory(q.storage)["scooters"]?[0], 3, "C, the Android record, the entry with its key")
        try q.secrets.write(Data(SavedScooterList.text(["not a record"]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        XCTAssertEqual(try AppBackup.inventory(q.storage)["scooters"]?[0], 4)
    }
}

extension AppBackupStoresTests {
    /// Android #966 item 2: Replace everything removes every recording on this phone, so a ride or charge saved (or
    /// still being written) after the review refuses it with CHANGED ("Saved data changed. Review again."), before
    /// anything is written; a merge removes none, so it isn't refused for that.
    func testReplaceEverythingRefusesARecordingSavedAfterTheReview() throws {
        for (folder, change) in [("rides", "new"), ("phone-rides", "new"), ("charge-recordings", "new"), ("rides", "grown")] {
            let p = try phone("changed-\(folder)-\(change)")
            let directory = p.storage.files.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let existing = directory.appendingPathComponent("kept.bin")
            if change == "grown" { try Data("start".utf8).write(to: existing) }
            let prepared = try staged(p)
            let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
            if change == "grown" { try Data("start, and a row more".utf8).write(to: existing) }
            else { try Data("a ride".utf8).write(to: directory.appendingPathComponent("saved-after.bin")) }
            let before = try snapshot(p)
            XCTAssertThrowsError(try AppBackup.apply(p.storage, plan), "\(folder) \(change)") {
                XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_saved_data_changed_review")
                XCTAssertEqual(($0 as? BackupError)?.code, .changed)
            }
            XCTAssertEqual(try snapshot(p), before)
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(change == "grown" ? "kept.bin" : "saved-after.bin").path))
            // Reviewed again, it goes through.
            try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        }
        // The rule itself: recordings count for Replace only.
        let p = try phone("changed-rule")
        let prepared = try staged(p)
        func plan(_ replace: Bool, _ recordings: String) -> BackupPlan {
            BackupPlan(prepared: prepared, categories: [], replace: replace, mapping: OrderedMap(), historyMapping: OrderedMap(), additions: [],
                       lines: [], preferences: BackupPrefs(), history: false, recordings: recordings)
        }
        XCTAssertFalse(plan(true, "rides:1:5:9;").same(plan(true, "rides:2:6:12;")))
        XCTAssertTrue(plan(false, "rides:1:5:9;").same(plan(false, "rides:2:6:12;")))
        XCTAssertTrue(plan(true, "rides:1:5:9;").same(plan(true, "rides:1:5:9;")))
        XCTAssertEqual(BackupArchive.recordingsSeen(p.storage), "rides:0:0:0;phone-rides:0:0:0;charge-recordings:0:0:0;")
    }

    /// #1029 r5: a phone whose only data is a simulated ride has data for the restore's choice too (as
    /// BackupArchive.hasData has since #1028), so Replace everything, which would remove it, is never preselected over
    /// it, though no backup counts it.
    func testASimulatedRideAloneIsThisPhonesData() throws {
        let p = try phone("simulated-only")
        let prepared = try staged(p)
        XCTAssertFalse(AppBackup.hasData(p.storage, prepared), "an empty phone")
        let lib = try RideLibrary(directory: p.storage.files.appendingPathComponent("rides"),
                                  heldDirectory: scratch.appendingPathComponent("simulated-only-held"))
        let wall: Int64 = 1_800_000_000_000
        _ = try lib.start(scooterId: "simulation", label: "Ride", wallMs: wall, monoMs: 0)
        _ = try lib.stop(wallMs: wall + 60_000, monoMs: 60_000)
        XCTAssertEqual(try BackupArchive.inventory(p.storage)["rides"]?[0], 0, "never counted for a backup")
        XCTAssertTrue(BackupArchive.hasData(p.storage))
        XCTAssertTrue(AppBackup.hasData(p.storage, prepared), "but this phone's data")
    }
}
