// #1029 r1 (iPhone port J): which set-aside owner key a restore installs (F04), Don't restore on a merge (F05), and a
// Scooters backup holding only set-aside keys (F03). Lockout class: no path installs a wrong owner key, blocks the
// right one, or leaves a backup that looks like it holds a key it can't restore.

import Foundation
import XCTest
@testable import VoltKit

extension AppBackupStoresTests {
    static let keyOld = "111111111111", keyNow = "222222222222"

    static func fullRecord(_ id: String, _ key: String, name: String = "Old") -> String {
        "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"identity\":\"\(key)\",\"role\":0}"
    }

    /// The set-aside text the previous version's Back up wrote (main at e98abfd1, AppBackupStorage.unreadableView): the
    /// stored texts, then the phone's own Keychain key texts not already among them.
    static func previousVersionView(_ stored: [String], _ own: [String]) -> [String] { stored + own.filter { !stored.contains($0) } }

    /// A source phone whose Keychain holds `own` for the other scooter (no record names it) and whose set-aside text is
    /// `stored`; returns the texts each version's Back up writes: [previous version, this version].
    func bothOrderings(_ name: String, stored: [String], own: String?) throws -> [(String, [String])] {
        let p = try phone(name)
        _ = try withScooterC(p)
        if !stored.isEmpty { try p.secrets.write(Data(SavedScooterList.text(stored).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT) }
        var ownTexts: [String] = []
        if let own { try p.storage.keys.save(own, for: UUID(uuidString: Self.otherID)!); ownTexts = [Self.keyText(Self.otherID, own)] }
        let view = try p.storage.preferences()["profiles"]?["unreadable"]
        guard case let .string(now)? = view else { XCTFail("no set-aside text"); return [] }
        return [(name + "-previous", Self.previousVersionView(stored, ownTexts)), (name + "-this", SavedScooterList.texts(now))]
    }

    /// Replace everything on a new phone from the golden backup carrying `texts` as its set-aside text; returns the phone.
    func restoreOnNewPhone(_ name: String, _ texts: [String]) throws -> Phone {
        let q = try phone(name)
        let prepared = try staged(q, change: Self.withUnreadable(texts))
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        return q
    }

    /// A later Replace everything from a backup holding the other scooter as a readable record with `key`: refused when
    /// the phone already holds another key for it.
    func laterRestoreOfTheRecord(_ q: Phone, key: String) throws {
        let prepared = try staged(q) { prefs in
            var profiles = prefs["profiles"]!
            guard case let .string(items)? = profiles["items"] else { return }
            profiles.put("items", .string(String(items.dropLast()) + ",{\"id\":\"\(Self.otherID)\",\"name\":\"Back\",\"identity\":\"\(key)\",\"role\":0}]"))
            prefs.put("profiles", profiles)
        }
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
    }

    /// F04 (P1), the review's case: the previous version kept an older key-only text K1 and a full record with the
    /// current K2, and appended the phone's own K2 last. Both orderings install K2, never K1, and a later restore of the
    /// scooter's record with K2 goes through.
    func testAnOlderKeyOnlyTextNeverWinsOverTheBackupsOwnKey() throws {
        let other = UUID(uuidString: Self.otherID)!
        let stored = [Self.fullRecord(Self.otherID, Self.keyNow), Self.keyText(Self.otherID, Self.keyOld)]
        let orderings = try bothOrderings("older-key-only", stored: stored, own: Self.keyNow)
        XCTAssertEqual(orderings.map(\.1), [stored + [Self.keyText(Self.otherID, Self.keyNow)], stored + [Self.keyText(Self.otherID, Self.keyNow)]],
                       "both versions put the phone's own key last")
        for (name, texts) in orderings {
            let q = try restoreOnNewPhone(name, texts)
            XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow, name)
            XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(q.secrets)), texts, "every text kept: \(name)")
            XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow), name)
            XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow, name)
        }
        // No full record: two key-only texts, the phone's own last in both orderings.
        for (name, texts) in try bothOrderings("older-key-only-plain", stored: [Self.keyText(Self.otherID, Self.keyOld)], own: Self.keyNow) {
            XCTAssertEqual(texts.last, Self.keyText(Self.otherID, Self.keyNow), name)
            XCTAssertEqual(try restoreOnNewPhone(name, texts).storage.keys.keyText(for: other), Self.keyNow, name)
        }
        // The phone's own key equal to a stored text: the previous version didn't append it again, this one moves it last.
        let same = try bothOrderings("own-already-stored", stored: [Self.keyText(Self.otherID, Self.keyNow), Self.keyText(Self.otherID, Self.keyOld)], own: Self.keyNow)
        XCTAssertEqual(same.last?.1, [Self.keyText(Self.otherID, Self.keyOld), Self.keyText(Self.otherID, Self.keyNow)])
        XCTAssertEqual(try restoreOnNewPhone("own-already-stored-this", same.last!.1).storage.keys.keyText(for: other), Self.keyNow)
    }

    /// F04: a key is never installed against a full record naming the same scooter with another key, and full records that
    /// disagree install nothing. Every text stays set aside, so nothing is lost and nothing is wrong.
    func testASetAsideKeyThatCantBeDecidedIsntInstalled() throws {
        let other = UUID(uuidString: Self.otherID)!
        let cases: [(String, [String], String?)] = [
            // An older set-aside record and the phone's own key differ (#1004 r2 F13's case): either may be the stale one.
            ("record-vs-own", [Self.fullRecord(Self.otherID, Self.keyOld)], Self.keyNow),
            // The previous version's dedupe: the phone's own K2 already stored before an older K1, beside a record with K2.
            ("record-vs-last-key-only", [Self.fullRecord(Self.otherID, Self.keyNow), Self.keyText(Self.otherID, Self.keyNow), Self.keyText(Self.otherID, Self.keyOld)], nil),
            ("records-disagree", [Self.fullRecord(Self.otherID, Self.keyOld), Self.fullRecord(Self.otherID, Self.keyNow)], nil),
        ]
        for (name, stored, own) in cases {
            for (variant, texts) in try bothOrderings(name, stored: stored, own: own) {
                let q = try restoreOnNewPhone(variant, texts)
                XCTAssertNil(q.storage.keys.keyText(for: other), variant)
                XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(q.secrets)), texts, "every text kept: \(variant)")
                // Nothing blocks the right key later: the record's own restore installs it.
                XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow), variant)
                XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow, variant)
            }
        }
        // Records that agree, with or without a matching key-only text, install their key; a key already here stays.
        for (name, texts) in [("records-agree", [Self.fullRecord(Self.otherID, Self.keyNow), Self.fullRecord(Self.otherID, Self.keyNow, name: "Older")]),
                              ("record-and-own", [Self.fullRecord(Self.otherID, Self.keyNow), Self.keyText(Self.otherID, Self.keyNow)])] {
            XCTAssertEqual(try restoreOnNewPhone(name, texts).storage.keys.keyText(for: other), Self.keyNow, name)
        }
        let r = try phone("key-already-here")
        try r.storage.keys.save(Self.keyOld, for: other)
        let prepared = try staged(r, change: Self.withUnreadable([Self.keyText(Self.otherID, Self.keyNow)]))
        try AppBackup.apply(r.storage, try AppBackup.plan(r.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(r, prepared)))
        XCTAssertEqual(r.storage.keys.keyText(for: other), Self.keyOld, "never written over")
    }

    /// F05: a merge where the rider chose Don't restore for a scooter writes no key for it, and its set-aside text stays
    /// out as on Android (a merge brings in none of the backup's set-aside text); other set-aside scooters still come.
    func testDontRestoreKeepsTheScootersSetAsideKeyOut() throws {
        let a = UUID(uuidString: A)!, other = UUID(uuidString: Self.otherID)!
        let p = try phone("merge-skip")
        _ = try withScooterC(p)
        let aText = Self.keyText(A, Self.keyOld), carried = Self.keyText(Self.otherID, Self.keyNow)
        let prepared = try staged(p, change: Self.withUnreadable([aText, carried]))
        var chosen = try suggested(p, prepared)
        XCTAssertNotNil(chosen[A])
        chosen.put(A, BackupArchive.SKIP)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen))
        XCTAssertNil(p.storage.scooters.scooter(a))
        XCTAssertNil(p.storage.keys.keyText(for: a), "no key for the scooter not restored")
        XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(p.secrets)), [carried], "its text stays out; the other comes")
        XCTAssertEqual(p.storage.keys.keyText(for: other), Self.keyNow)
        // Restoring A later from a backup with its real key isn't blocked.
        let again = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, again, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, again)))
        XCTAssertEqual(p.storage.keys.keyText(for: a), keyA)
    }

    /// F03: a phone with only an owner key no record names backs up Scooters alone; that partial backup's Scooters row
    /// counts it at restore, and restoring it on a new phone brings the key back.
    func testASetAsideOnlyScootersBackupRestoresOnANewPhone() throws {
        let other = UUID(uuidString: Self.otherID)!
        // A text naming a readable profile of the same backup doesn't count twice; one naming no scooter counts once.
        let r = try phone("aside-count")
        XCTAssertEqual(try staged(r).categories["scooters"], 2)
        XCTAssertEqual(try staged(r, change: Self.withUnreadable([Self.keyText(A, keyA), Self.keyText(Self.otherID, Self.keyNow), "not a record"])).categories["scooters"], 4)
        // The file round trip needs the backup encryption (Apple platforms only).
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("aside-only-source")
        try p.storage.keys.save(Self.keyNow, for: other)
        XCTAssertEqual(try AppBackup.inventory(p.storage)["scooters"]?[0], 1)
        let file = scratch.appendingPathComponent("aside-only.voltbackup")
        try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: ["scooters"], now: Date(timeIntervalSince1970: 1_800_000_000))
        let q = try phone("aside-only-new")
        let again = try AppBackup.stage(q.storage, file: file, password: "a long backup password")
        XCTAssertFalse(again.complete)
        XCTAssertEqual(again.categories["scooters"], 1, "Scooters can be chosen")
        XCTAssertFalse(AppBackup.hasData(q.storage, again))
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, ["scooters"], replace: false, chosen: OrderedMap()))
        XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow, "the key is back")
        XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(q.secrets)), [Self.keyText(Self.otherID, Self.keyNow)])
        try assertNoKeyOutsideKeychain(q, [Self.keyNow])
    }
}
