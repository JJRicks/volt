// Back up and restore beside a held saved-scooter list (design A, Android #993): Back up sets aside its own copy only,
// a merge restore is refused with nothing written, Replace everything is guarded over the set-aside text and sets the
// list aside before it writes, and the set-aside text lives in the Keychain, never in UserDefaults.

import Foundation
import XCTest
@testable import VoltKit

extension AppBackupStoresTests {
    static let heldID = "D0000000-0000-4000-8000-00000000000D", heldKey = "FEDCBA987654"
    /// An entry the list can't read with an owner key inside (an Android-shaped one), and one with no name whose Keychain
    /// key exists.
    static var heldEntries: [String] {
        ["{\"id\":\"E0000000-0000-4000-8000-00000000000E\",\"identity\":\"\(heldKey)\",\"role\":0}",
         "{\"id\":\"\(heldID)\",\"advertisedPid\":\"\"}"]
    }

    /// This phone's list with the two entries it can't read added after its own scooters; returns the stored bytes.
    func hold(_ p: Phone) throws -> Data {
        let mine = p.defaults.data(forKey: "savedScooters.v1") ?? Data("[]".utf8)
        var text = String(decoding: mine, as: UTF8.self)
        text.removeLast()
        let held = Data((text + (text.hasSuffix("[") ? "" : ",") + Self.heldEntries.joined(separator: ",") + "]").utf8)
        p.defaults.set(held, forKey: "savedScooters.v1")
        try p.storage.keys.save("0A0B0C0D0E0F", for: UUID(uuidString: Self.heldID)!)
        p.storage.scooters.reload()
        XCTAssertTrue(p.storage.scooters.held)
        return held
    }

    /// Back up while held: its view holds every readable scooter with its key in items and the rest in profiles.unreadable,
    /// exactly as Set aside then stores it; the phone's list stays byte for byte; Scooters counts the readable ones.
    func testBackUpWhileHeldSetsAsideItsOwnCopyOnly() throws {
        let p = try phone("held-backup")
        let c = try withScooterC(p)
        let held = try hold(p)
        let prefs = try p.storage.preferences()
        XCTAssertEqual(try BackupArchive.profiles(prefs).map(\.id), [c.uuidString])
        XCTAssertEqual(try BackupArchive.profiles(prefs).first?.identity, keyC)
        guard case let .string(view)? = prefs["profiles"]?["unreadable"] else { return XCTFail("no set-aside text") }
        XCTAssertEqual(SavedScooterList.texts(view), Self.heldEntries)
        XCTAssertEqual(p.defaults.data(forKey: "savedScooters.v1"), held, "the phone's list, byte for byte")
        XCTAssertTrue(try AppBackup.keepsUnreadable(p.storage), "Back up's note")
        XCTAssertEqual(try BackupArchive.inventory(p.storage)["scooters"]?[0], 1)
        XCTAssertTrue(BackupArchive.hasData(p.storage))
        // Set aside stores exactly the view, so a backup made while held covers what it moved.
        XCTAssertTrue(p.storage.scooters.setAside(p.secrets))
        XCTAssertEqual(try SavedScooterList.stored(p.secrets), view)
        XCTAssertEqual(try p.storage.preferences()["profiles"]?["unreadable"], .string(view))
        XCTAssertEqual(p.storage.keys.keyText(for: UUID(uuidString: Self.heldID)!), "0A0B0C0D0E0F", "no key dropped")
        try assertNoKeyOutsideKeychain(p, [keyC, Self.heldKey])
        // Only set-aside text is data too.
        let q = try phone("held-only")
        try q.secrets.write(Data(view.utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        XCTAssertTrue(BackupArchive.hasData(q.storage))
    }

    /// A merge restore into a held list is refused before anything is written (Android: the engine's own message).
    func testAMergeIntoAHeldListIsRefused() throws {
        let p = try phone("held-merge")
        _ = try withScooterC(p)
        let held = try hold(p)
        let prepared = try staged(p)
        let before = try snapshot(p)
        XCTAssertThrowsError(try AppBackup.destinations(p.storage, prepared, BackupArchive.CATEGORIES)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_saved_scooters_phone_cant_read")
        }
        XCTAssertThrowsError(try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: OrderedMap())) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_saved_scooters_phone_cant_read")
        }
        XCTAssertEqual(try snapshot(p), before)
        XCTAssertEqual(p.defaults.data(forKey: "savedScooters.v1"), held)
    }

    /// Replace everything over a held list: refused while the text Set aside would move holds an owner key no saved
    /// backup holds; allowed once a backup holding exactly that text was recorded; then the list is set aside before the
    /// restore writes, so its text reaches the Keychain byte for byte and no owner key is dropped.
    func testReplaceEverythingOverAHeldListIsGuardedAndSetsItAside() throws {
        let p = try phone("held-replace")
        let c = try withScooterC(p)
        _ = try hold(p)
        let settings = UserDefaultsPrefStorage(p.defaults)
        settings.set(.string(KeyBackups.value(KeyBackups.fingerprint(c.uuidString, keyC), 1)), "app_settings", KeyBackups.key(c.uuidString))
        let prepared = try staged(p)
        XCTAssertThrowsError(try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil),
                             "the key in the text set aside") { XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_replace_owner_key_unsaved") }
        guard case let .string(view)? = try p.storage.preferences()["profiles"]?["unreadable"] else { return XCTFail() }
        settings.set(.string(KeyBackups.value(KeyBackups.fingerprint(unreadable: "[\"other\"]"), 1)), "app_settings", KeyBackups.UNREADABLE)
        XCTAssertThrowsError(try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil), "another text's record")
        settings.set(.string(KeyBackups.value(KeyBackups.fingerprint(unreadable: view), 1_800_000_000_000)), "app_settings", KeyBackups.UNREADABLE)
        let plan = try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        try AppBackup.apply(p.storage, plan)
        let q = try reopen(p, "held-replace")
        XCTAssertFalse(q.storage.scooters.held)
        XCTAssertEqual(q.storage.scooters.scooters.map(\.id.uuidString), [A, B])
        XCTAssertEqual(try SavedScooterList.stored(q.secrets), view, "set aside byte for byte, kept through the Replace")
        XCTAssertEqual(q.storage.keys.keyText(for: UUID(uuidString: Self.heldID)!), "0A0B0C0D0E0F", "the set-aside entry's key stays")
        try assertNoKeyOutsideKeychain(q, [keyA, keyC, Self.heldKey])
    }

    /// A key whose record this phone can't read is in no backup and no guard sees it: a restore never writes another
    /// key over it (held, or after Set aside); the same key again is no change.
    func testARestoreNeverWritesOverTheKeyOfARecordSetAside() throws {
        for setAside in [false, true] {
            let p = try phone("held-orphan-\(setAside)")
            _ = try withScooterC(p)
            _ = try hold(p)
            if setAside { XCTAssertTrue(p.storage.scooters.setAside(p.secrets)) }
            var prefs = try p.storage.preferences()
            var profiles = prefs["profiles"]!
            guard case let .string(items)? = profiles["items"] else { return XCTFail() }
            func with(_ key: String) -> BackupValue {
                .string(String(items.dropLast()) + ",{\"id\":\"\(Self.heldID)\",\"name\":\"Back\",\"identity\":\"\(key)\",\"role\":0}]")
            }
            profiles.put("items", with("112233445566"))
            prefs.put("profiles", profiles)
            XCTAssertThrowsError(try p.storage.setPreferences(prefs), "setAside \(setAside)") {
                XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_replace_owner_key_unsaved")
            }
            XCTAssertEqual(p.storage.keys.keyText(for: UUID(uuidString: Self.heldID)!), "0A0B0C0D0E0F", "setAside \(setAside)")
            profiles.put("items", with("0A0B0C0D0E0F"))
            prefs.put("profiles", profiles)
            XCTAssertNoThrow(try p.storage.setPreferences(prefs), "the same key")
            XCTAssertEqual(p.storage.keys.keyText(for: UUID(uuidString: Self.heldID)!), "0A0B0C0D0E0F")
        }
    }

    /// A Back up while held records the set-aside text's fingerprint, its file carries the text, and a restore of it on
    /// another phone keeps the text in that phone's Keychain.
    func testABackupMadeWhileHeldCarriesTheTextAndRecordsIt() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("held-write")
        _ = try withScooterC(p)
        _ = try hold(p)
        guard case let .string(view)? = try p.storage.preferences()["profiles"]?["unreadable"] else { return XCTFail() }
        let file = scratch.appendingPathComponent("held.voltbackup")
        try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES,
                            now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(UserDefaultsPrefStorage(p.defaults).value("app_settings", KeyBackups.UNREADABLE, as: .string),
                       .string(KeyBackups.fingerprint(unreadable: view) + "1800000000000"))
        XCTAssertTrue(p.storage.scooters.held, "the phone's list is untouched")
        let q = try phone("held-copy")
        let again = try AppBackup.stage(q.storage, file: file, password: "a long backup password")
        XCTAssertEqual(again.preferences["profiles"]?["unreadable"], .string(view))
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertEqual(try SavedScooterList.stored(q.secrets), view)
        try assertNoKeyOutsideKeychain(q, [keyC, Self.heldKey])
    }

    /// The set-aside text a restore brings (Android's profiles.unreadable, which may hold owner keys) goes to the Keychain
    /// only: never among the settings, carried values or an interrupted write's pending copy (#993 r1 F02). Texts already
    /// here stay, and one already here isn't added twice.
    func testSetAsideTextGoesToTheKeychainOnly() throws {
        let p = try phone("set-aside")
        let c = try withScooterC(p)
        let first = "{\"identity\":\"\(keyA)\",\"role\":0}"
        try p.secrets.write(Data(SavedScooterList.text(["mine"]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        var prefs = try p.storage.preferences()
        var profiles = prefs["profiles"] ?? OrderedMap()
        profiles.put("unreadable", .string(SavedScooterList.text([first, "mine"])))
        prefs.put("profiles", profiles)
        try p.storage.setPreferences(prefs)
        XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(p.secrets)), ["mine", first])
        XCTAssertEqual(try p.storage.preferences()["profiles"]?["unreadable"], .string(SavedScooterList.text(["mine", first])))
        XCTAssertEqual(p.storage.keys.keyText(for: c), keyC, "the phone's own scooter and key stay")
        try assertNoKeyOutsideKeychain(p, [keyA, keyC])
        XCTAssertFalse(AppBackupStorage.stripped("profiles", profiles).contains("unreadable"), "the pending copy leaves it out too")
        XCTAssertTrue(PrefsRegistry.Profiles.unreadable.rule.secret, "Prefs never reads or writes it")
    }
}
