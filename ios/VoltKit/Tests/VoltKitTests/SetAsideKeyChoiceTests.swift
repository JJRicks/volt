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

    /// F04 (P1), the review's case, as #1029 r2 F07 changed it: the previous version kept an older key-only text K1 and
    /// a full record with the current K2, and appended the phone's own K2 last. Back up still puts the phone's own key
    /// last, but order isn't provenance: the texts disagree, so neither ordering installs a key (never K1), every text is
    /// kept, and a later restore of the scooter's record with K2 goes through.
    func testAnOlderKeyOnlyTextNeverWinsOverTheBackupsOwnKey() throws {
        let other = UUID(uuidString: Self.otherID)!
        let stored = [Self.fullRecord(Self.otherID, Self.keyNow), Self.keyText(Self.otherID, Self.keyOld)]
        let orderings = try bothOrderings("older-key-only", stored: stored, own: Self.keyNow)
        XCTAssertEqual(orderings.map(\.1), [stored + [Self.keyText(Self.otherID, Self.keyNow)], stored + [Self.keyText(Self.otherID, Self.keyNow)]],
                       "both versions put the phone's own key last")
        for (name, texts) in orderings {
            let q = try restoreOnNewPhone(name, texts)
            XCTAssertNil(q.storage.keys.keyText(for: other), name)
            XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(q.secrets)), texts, "every text kept: \(name)")
            XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow), name)
            XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow, name)
        }
        // No full record: two key-only texts, the phone's own last in both orderings.
        for (name, texts) in try bothOrderings("older-key-only-plain", stored: [Self.keyText(Self.otherID, Self.keyOld)], own: Self.keyNow) {
            XCTAssertEqual(texts.last, Self.keyText(Self.otherID, Self.keyNow), name)
            XCTAssertNil(try restoreOnNewPhone(name, texts).storage.keys.keyText(for: other), name)
        }
        // The phone's own key equal to a stored text: the previous version didn't append it again, this one moves it last.
        let same = try bothOrderings("own-already-stored", stored: [Self.keyText(Self.otherID, Self.keyNow), Self.keyText(Self.otherID, Self.keyOld)], own: Self.keyNow)
        XCTAssertEqual(same.last?.1, [Self.keyText(Self.otherID, Self.keyOld), Self.keyText(Self.otherID, Self.keyNow)])
        XCTAssertNil(try restoreOnNewPhone("own-already-stored-this", same.last!.1).storage.keys.keyText(for: other))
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

// #1029 r2: a set-aside key is installed only when every text naming its scooter agrees on the key (F07: order isn't
// provenance), judged on every text the phone keeps after the join, not only the backup's (F03).
extension AppBackupStoresTests {
    func storedTexts(_ p: Phone) throws -> [String] { SavedScooterList.texts(try SavedScooterList.stored(p.secrets)) }

    /// F03: Replace everything joins the phone's set-aside texts with the backup's, and chooses from the joined list: a
    /// full record the phone already keeps stops a different key-only key from being installed, so the scooter's own
    /// record isn't refused later.
    func testAReplaceChoosesFromTheTextsThePhoneAlreadyKeeps() throws {
        let other = UUID(uuidString: Self.otherID)!
        let record = Self.fullRecord(Self.otherID, Self.keyNow), older = Self.keyText(Self.otherID, Self.keyOld)
        let q = try restoreOnNewPhone("two-restores", [record, older])
        XCTAssertNil(q.storage.keys.keyText(for: other), "the record's K2 and the key-only K1 disagree")
        XCTAssertEqual(try storedTexts(q), [record, older])
        // Replace everything with an older backup carrying only the key-only K1.
        let prepared = try staged(q, change: Self.withUnreadable([older]))
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertNil(q.storage.keys.keyText(for: other), "the record the phone keeps still disagrees: nothing installed")
        XCTAssertEqual(try storedTexts(q), [record, older], "every text kept, none twice")
        // The scooter's own record with K2 is not refused, and brings its key.
        XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow))
        XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow)
        try assertNoKeyOutsideKeychain(q, [Self.keyOld, Self.keyNow])
    }

    /// F07, the review's merge chain: phone Q keeps a key-only (X, K2) and has no Keychain key for X; the backup from P
    /// holds [(X, K1), (X, K2)], P's own key last. The planner's join puts Q's texts first ([K2, K1]), so the last
    /// key-only text is the older K1: nothing is installed, every text is kept, and X's record with K2 isn't refused.
    func testAMergesJoinNeverInstallsAnOlderKeyOnlyText() throws {
        let other = UUID(uuidString: Self.otherID)!
        let own = Self.keyText(Self.otherID, Self.keyNow), older = Self.keyText(Self.otherID, Self.keyOld)
        let q = try phone("merge-chain")
        try q.secrets.write(Data(SavedScooterList.text([own]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let prepared = try staged(q, change: Self.withUnreadable([older, own]))
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(q, prepared)))
        XCTAssertNil(q.storage.keys.keyText(for: other), "K2 and K1 disagree: nothing installed, never the older K1")
        XCTAssertEqual(try storedTexts(q), [own, older], "this phone's text first, the backup's after, every text kept")
        XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow))
        XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow)
    }

    /// F07, the previous version's order: its Back up didn't append the phone's own key again when an identical text
    /// was already stored, so the own K2 can come BEFORE an older K1, with or without a full record. Neither version's
    /// file installs a key there; a later restore of the record with K2 goes through.
    func testAPreviousVersionsOrderNeverInstallsAnOlderKey() throws {
        let other = UUID(uuidString: Self.otherID)!
        let own = Self.keyText(Self.otherID, Self.keyNow), older = Self.keyText(Self.otherID, Self.keyOld)
        let cases: [(String, [String])] = [
            ("own-stored-first", [own, older]),
            ("own-stored-first-with-record", [Self.fullRecord(Self.otherID, Self.keyNow), own, older]),
            ("older-key-only-and-record", [Self.fullRecord(Self.otherID, Self.keyNow), older]),
        ]
        for (name, stored) in cases {
            for (variant, texts) in try bothOrderings(name, stored: stored, own: Self.keyNow) {
                let q = try restoreOnNewPhone(variant, texts)
                XCTAssertNil(q.storage.keys.keyText(for: other), variant)
                XCTAssertEqual(try storedTexts(q), texts, "every text kept: \(variant)")
                XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow), variant)
                XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow, variant)
            }
        }
        // A text naming the scooter with something that isn't a valid owner key disagrees too.
        let broken = "{\"id\":\"\(Self.otherID)\",\"name\":\"Old\",\"identity\":\"not a key\",\"role\":0}"
        XCTAssertNil(try restoreOnNewPhone("broken-key", [broken, own]).storage.keys.keyText(for: other))
    }

    /// The agreeing cases still install: every text naming the scooter names the same key (a keyless record names
    /// none), on a new phone, through a merge's join, and through a Replace that joins the phone's own texts.
    func testSetAsideTextsThatAgreeStillInstallTheirKey() throws {
        let other = UUID(uuidString: Self.otherID)!
        let own = Self.keyText(Self.otherID, Self.keyNow), record = Self.fullRecord(Self.otherID, Self.keyNow)
        let keyless = "{\"id\":\"\(Self.otherID)\",\"name\":\"Old\",\"identity\":\"\",\"role\":0}"
        for (name, texts) in [("one-key-only", [own]), ("record-then-key", [record, own]), ("key-then-record", [own, record]),
                              ("keyless-record", [keyless, own]), ("lower-case", [Self.keyText(Self.otherID, "abcdefabcdef"), Self.keyText(Self.otherID, "AB:CD:EF:AB:CD:EF")])] {
            let q = try restoreOnNewPhone(name, texts)
            XCTAssertEqual(q.storage.keys.keyText(for: other), name == "lower-case" ? "ABCDEFABCDEF" : Self.keyNow, name)
            XCTAssertEqual(try storedTexts(q), texts, name)
        }
        // A merge: the phone keeps the same key-only text the backup carries.
        let m = try phone("merge-agree")
        _ = try withScooterC(m)
        try m.secrets.write(Data(SavedScooterList.text([own]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let merged = try staged(m, change: Self.withUnreadable([record, own]))
        try AppBackup.apply(m.storage, try AppBackup.plan(m.storage, merged, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(m, merged)))
        XCTAssertEqual(m.storage.keys.keyText(for: other), Self.keyNow)
        XCTAssertEqual(try storedTexts(m), [own, record])
        // A Replace: the phone keeps a record with K2, the backup carries the key-only K2.
        let r = try phone("replace-agree")
        try r.secrets.write(Data(SavedScooterList.text([record]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let replaced = try staged(r, change: Self.withUnreadable([own]))
        try AppBackup.apply(r.storage, try AppBackup.plan(r.storage, replaced, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertEqual(r.storage.keys.keyText(for: other), Self.keyNow)
        XCTAssertEqual(try storedTexts(r), [record, own])
        // A scooter only the phone's own texts name isn't touched by a Replace whose backup doesn't name it.
        let s = try phone("replace-unnamed")
        try s.secrets.write(Data(SavedScooterList.text([record]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let unnamed = try staged(s, change: Self.withUnreadable(["not a record"]))
        try AppBackup.apply(s.storage, try AppBackup.plan(s.storage, unnamed, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertNil(s.storage.keys.keyText(for: other), "as before: a Replace installs keys only for scooters its backup's text names")
        XCTAssertEqual(try storedTexts(s), [record, "not a record"])
    }
}

// #1029 r3: a set-aside key only for a scooter the chosen backup's own text names (a text the phone already keeps asks for
// nothing; F03), only when nothing the phone keeps disagrees, the held list included (F02), and never while rolling back
// (F01). The rule and the whole path table: work/ios-port/208-port-j-STATE.md, r3.
extension AppBackupStoresTests {
    static let asideY = "A1000000-0000-4000-8000-0000000000A1"

    /// Runs `plan` on another thread and stops it for good at the `scooters` boundary: Volt killed mid-restore.
    func dieMidRestore(_ p: Phone, _ plan: BackupPlan) {
        let died = DispatchSemaphore(value: 0)
        p.storage.boundary = { b in if b == "scooters" { died.signal(); while true { sleep(3600) } } }
        Thread { try? AppBackup.apply(p.storage, plan) }.start()
        died.wait()
    }

    /// F01: a rollback puts the phone back and installs no set-aside key, even for a scooter only the phone's own old text
    /// names (an unrelated Replace that fails, or that Volt dies in).
    func testRecoveringAnInterruptedRestoreInstallsNoSetAsideKey() throws {
        let other = UUID(uuidString: Self.otherID)!
        let old = Self.keyText(Self.otherID, Self.keyOld)
        // A restore that fails once (#1029 r4 F07: only once, so the rollback itself completes): rolled back at once.
        // It had written A's key (before A's record) and Y's set-aside key (its backup's new text): both taken out, the
        // backup's text cut back, the phone's own text kept.
        let f = try phone("rollback-failed")
        let a = UUID(uuidString: A)!, y = UUID(uuidString: Self.asideY)!, brought = Self.keyText(Self.asideY, "333333333333")
        try f.secrets.write(Data(SavedScooterList.text([old]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let failing = try AppBackup.plan(f.storage, try staged(f, change: Self.withUnreadable([brought])), BackupArchive.CATEGORIES, replace: true, chosen: nil)
        struct Died: Error {}
        var atFailure: [String?]? = nil
        f.storage.boundary = { b in
            guard b == "scooters", atFailure == nil else { return }
            atFailure = [f.storage.keys.keyText(for: a), f.storage.keys.keyText(for: y)]
            throw Died()
        }
        XCTAssertThrowsError(try AppBackup.apply(f.storage, failing)) {
            XCTAssertNotEqual(($0 as? BackupError)?.key, "common_restore_failed", "the rollback itself completed")
        }
        f.storage.boundary = { _ in }
        XCTAssertEqual(atFailure, [keyA, "333333333333"], "the restore had written both keys before it failed")
        XCTAssertNil(f.storage.keys.keyText(for: a), "the record's key it wrote is taken out")
        XCTAssertNil(f.storage.keys.keyText(for: y), "the set-aside key it wrote is taken out")
        XCTAssertNil(f.storage.keys.keyText(for: other), "the rollback installs nothing")
        XCTAssertEqual(try storedTexts(f), [old], "the phone's text kept, the backup's cut back")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.storage.keyJournal.deletingLastPathComponent().path), "the rollback finished")
        // Volt killed mid-restore: recovery at the next launch.
        let p = try phone("rollback-crash")
        try p.secrets.write(Data(SavedScooterList.text([old]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        dieMidRestore(p, try AppBackup.plan(p.storage, try staged(p), BackupArchive.CATEGORIES, replace: true, chosen: nil))
        let q = try reopen(p, "rollback-crash")
        XCTAssertTrue(try BackupRecovery.atLaunch(q.storage, rides: q.storage.rides))
        XCTAssertNil(q.storage.keys.keyText(for: other), "recovery installs nothing")
        XCTAssertEqual(try storedTexts(q), [old], "and keeps the text")
        XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow))
        XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow)
        // The rule on its own: recovery whose written-back text the phone no longer keeps (the set-aside item removed
        // while Volt was dead) writes the text back and still installs nothing.
        let r = try phone("rollback-new-text")
        try r.secrets.write(Data(SavedScooterList.text([old]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        dieMidRestore(r, try AppBackup.plan(r.storage, try staged(r), BackupArchive.CATEGORIES, replace: true, chosen: nil))
        try r.secrets.delete(account: SavedScooterList.UNREADABLE_ACCOUNT)
        let s = try reopen(r, "rollback-new-text")
        XCTAssertTrue(try BackupRecovery.atLaunch(s.storage, rides: s.storage.rides))
        XCTAssertNil(s.storage.keys.keyText(for: other))
        XCTAssertEqual(try storedTexts(s), [old], "the text is written back")
    }

    /// F03: a merge's settings start from this phone's, so its set-aside text arrives with the phone's own texts; only
    /// texts the chosen backup brings that the phone doesn't keep may ask for a key. Replace alike: a text identical to
    /// one the phone keeps asks for nothing.
    func testAMergeInstallsNoKeyFromThePhonesOwnOldText() throws {
        let other = UUID(uuidString: Self.otherID)!, y = UUID(uuidString: Self.asideY)!
        let old = Self.keyText(Self.otherID, Self.keyOld), brought = Self.keyText(Self.asideY, "333333333333")
        for (name, theirs) in [("merge-no-text", [String]()), ("merge-adds-y", [brought])] {
            let p = try phone(name)
            try p.secrets.write(Data(SavedScooterList.text([old]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
            let prepared = theirs.isEmpty ? try staged(p) : try staged(p, change: Self.withUnreadable(theirs))
            try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
            XCTAssertNil(p.storage.keys.keyText(for: other), name)
            XCTAssertEqual(try storedTexts(p), [old] + theirs, name)
            XCTAssertEqual(p.storage.keys.keyText(for: y), theirs.isEmpty ? nil : "333333333333", "the backup's own new text still brings its key: \(name)")
            XCTAssertNoThrow(try laterRestoreOfTheRecord(p, key: Self.keyNow), name)
            XCTAssertEqual(p.storage.keys.keyText(for: other), Self.keyNow, name)
        }
        let q = try phone("replace-same-text")
        try q.secrets.write(Data(SavedScooterList.text([old]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let same = try staged(q, change: Self.withUnreadable([old]))
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, same, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertNil(q.storage.keys.keyText(for: other), "the phone already kept that text without its key")
        XCTAssertEqual(try storedTexts(q), [old])
    }

    /// F02: the held list's records are set aside by the same Replace (writeScooters, after the key is chosen), so they
    /// count in the agreement: a held X record with K2 against the backup's key-only K1 installs nothing; an agreeing
    /// held record still lets the key in. P3 F05: an identity of only separators disagrees too.
    func testAHeldRecordCountsInTheKeyAgreement() throws {
        let other = UUID(uuidString: Self.otherID)!
        let heldX = "{\"id\":\"\(Self.otherID)\",\"identity\":\"\(Self.keyNow)\",\"role\":0}"
        let cases: [(String, String, String?)] = [("held-disagrees", Self.keyText(Self.otherID, Self.keyOld), nil),
                                                  ("held-agrees", Self.keyText(Self.otherID, Self.keyNow), Self.keyNow)]
        for (name, theirs, expected) in cases {
            let p = try phone(name)
            p.defaults.set(Data(("[" + heldX + "]").utf8), forKey: "savedScooters.v1")
            p.storage.scooters.reload()
            XCTAssertTrue(p.storage.scooters.held, name)
            let prepared = try staged(p, change: Self.withUnreadable([theirs]))
            try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
            XCTAssertEqual(p.storage.keys.keyText(for: other), expected, name)
            let kept = try storedTexts(p)
            XCTAssertEqual(kept.first, theirs, name)
            XCTAssertEqual(kept.count, 2, "the held record is set aside beside it: \(name)")
            XCTAssertNoThrow(try laterRestoreOfTheRecord(p, key: Self.keyNow), name)
            XCTAssertEqual(p.storage.keys.keyText(for: other), Self.keyNow, name)
        }
        let dashes = "{\"id\":\"\(Self.otherID)\",\"name\":\"Old\",\"identity\":\"--\",\"role\":0}"
        XCTAssertNil(try restoreOnNewPhone("separators-only", [dashes, Self.keyText(Self.otherID, Self.keyOld)]).storage.keys.keyText(for: other))
    }
}

// #1029 r4: a kept text too broken to read as one scooter's entry but naming the scooter's ID disagrees (F01); the
// table's rows each reached by a test (F04 Keychain guard on a Replace, F05 kept texts in a Replace's agreement, F08
// reinstall with the key and its text); a rolled-back Replace over a held list keeps no text of the backup's (F03).
extension AppBackupStoresTests {
    /// Replace everything from staged(p) carrying `texts` as its set-aside text.
    func replaceBringing(_ p: Phone, _ texts: [String]) throws {
        let prepared = try staged(p, change: Self.withUnreadable(texts))
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
    }
    /// A phone whose saved-scooter list is `bytes`, held (Volt can't keep it as it is).
    func heldPhone(_ name: String, _ bytes: String) throws -> Phone {
        let p = try phone(name)
        p.defaults.set(Data(bytes.utf8), forKey: "savedScooters.v1")
        p.storage.scooters.reload()
        XCTAssertTrue(p.storage.scooters.held, name)
        return p
    }

    /// F01: a held list too broken to split is set aside whole, one text no entry can be read from; if it holds X's ID
    /// (any case) it may name another key for X, so a backup's key-only X/K1 installs nothing and every text is kept. A
    /// broken text that doesn't hold X's ID doesn't block X. The same for a broken text in the set-aside account.
    func testABrokenKeptTextNamingTheScooterCountsAsADisagreement() throws {
        let other = UUID(uuidString: Self.otherID)!
        let theirs = Self.keyText(Self.otherID, Self.keyOld)
        func truncated(_ id: String) -> String { "[{\"id\":\"\(id)\",\"identity\":\"\(Self.keyNow)\",\"role\":0},{\"id\":\"" }
        let cases: [(String, String, String?)] = [("held-truncated", truncated(Self.otherID), nil),
                                                  ("held-truncated-lower-case", truncated(Self.otherID.lowercased()), nil),
                                                  ("held-truncated-names-y", truncated(Self.asideY), Self.keyOld)]
        for (name, bytes, expected) in cases {
            let p = try heldPhone(name, bytes)
            try replaceBringing(p, [theirs])
            XCTAssertEqual(p.storage.keys.keyText(for: other), expected, name)
            XCTAssertEqual(try storedTexts(p), [theirs, bytes], "the held list set aside whole, beside the backup's text: \(name)")
            if expected == nil {
                XCTAssertNoThrow(try laterRestoreOfTheRecord(p, key: Self.keyNow), name)
                XCTAssertEqual(p.storage.keys.keyText(for: other), Self.keyNow, "X's own record still brings its key: \(name)")
            }
        }
        // A set-aside account that isn't a list of texts is kept as one text, too.
        let broken = "{\"id\":\"\(Self.otherID)\",\"identity\":\"\(Self.keyNow)"
        for (name, stored, expected) in [("aside-broken", broken, nil as String?), ("aside-broken-names-y", "{\"id\":\"\(Self.asideY)\",\"ide", Self.keyOld)] {
            let p = try phone(name)
            try p.secrets.write(Data(stored.utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
            try replaceBringing(p, [theirs])
            XCTAssertEqual(p.storage.keys.keyText(for: other), expected, name)
            XCTAssertEqual(try storedTexts(p), [stored, theirs], name)
        }
    }

    /// F05: a Replace that newly brings a key-only X/K1 while the phone keeps X with K2 (a full record, or a key-only
    /// text) installs nothing: the phone's kept texts are in the agreement. X's record with K2 still brings its key.
    func testAReplaceBringingAnotherKeyThanAKeptTextInstallsNothing() throws {
        let other = UUID(uuidString: Self.otherID)!
        let older = Self.keyText(Self.otherID, Self.keyOld)
        for (name, kept) in [("kept-record", Self.fullRecord(Self.otherID, Self.keyNow)), ("kept-key-only", Self.keyText(Self.otherID, Self.keyNow))] {
            let q = try phone(name)
            try q.secrets.write(Data(SavedScooterList.text([kept]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
            try replaceBringing(q, [older])
            XCTAssertNil(q.storage.keys.keyText(for: other), "K1 is new to the phone but disagrees with the K2 it keeps: \(name)")
            XCTAssertEqual(try storedTexts(q), [kept, older], name)
            XCTAssertNoThrow(try laterRestoreOfTheRecord(q, key: Self.keyNow), name)
            XCTAssertEqual(q.storage.keys.keyText(for: other), Self.keyNow, name)
        }
    }

    /// F04: a Replace whose backup newly brings X/K2, every text agreeing, while the Keychain already holds K1 for X (no
    /// record names it): the key is never written over; the text is kept.
    func testAReplaceNeverWritesOverAKeyTheKeychainHolds() throws {
        let other = UUID(uuidString: Self.otherID)!
        let r = try phone("replace-key-already-here")
        try r.storage.keys.save(Self.keyOld, for: other)
        try replaceBringing(r, [Self.keyText(Self.otherID, Self.keyNow)])
        XCTAssertEqual(r.storage.keys.keyText(for: other), Self.keyOld, "never written over")
        XCTAssertEqual(try storedTexts(r), [Self.keyText(Self.otherID, Self.keyNow)])
    }

    /// F08: after Volt is deleted and installed again, the Keychain keeps X's key and its set-aside text alike; a Replace
    /// from a backup carrying the same text isn't refused, asks for nothing, and X's key stays.
    func testAReinstalledPhonesKeyAndItsTextSurviveAReplace() throws {
        let other = UUID(uuidString: Self.otherID)!
        let text = Self.keyText(Self.otherID, Self.keyNow)
        let s = try phone("reinstalled-key-and-text")
        try s.storage.keys.save(Self.keyNow, for: other)
        try s.secrets.write(Data(SavedScooterList.text([text]).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let prepared = try staged(s, change: Self.withUnreadable([text]))
        XCTAssertFalse(AppBackup.hasData(s.storage, prepared), "the backup holds the same key and text")
        try AppBackup.apply(s.storage, try AppBackup.plan(s.storage, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil))
        XCTAssertEqual(s.storage.keys.keyText(for: other), Self.keyNow, "the key stays")
        XCTAssertEqual(try storedTexts(s), [text])
    }

    /// F03 (P3): a Replace over a held list that fails once, after the held list is set aside, rolls back to the
    /// phone's texts and the held list's without the backup's text, as it takes out the key it installed: the retry's
    /// text is new to the phone again and brings its key.
    func testARetryAfterARolledBackReplaceOverAHeldListBringsTheKey() throws {
        let other = UUID(uuidString: Self.otherID)!
        let heldX = "{\"id\":\"\(Self.otherID)\",\"identity\":\"\(Self.keyNow)\",\"role\":0}"
        let theirs = Self.keyText(Self.otherID, Self.keyNow)
        let p = try heldPhone("held-rollback-retry", "[" + heldX + "]")
        let failing = try AppBackup.plan(p.storage, try staged(p, change: Self.withUnreadable([theirs])), BackupArchive.CATEGORIES, replace: true, chosen: nil)
        struct Died: Error {}
        var atFailure: (String?, [String])? = nil
        p.storage.boundary = { b in
            guard b == "scooters", atFailure == nil else { return }
            atFailure = (p.storage.keys.keyText(for: other), try self.storedTexts(p))
            throw Died()
        }
        XCTAssertThrowsError(try AppBackup.apply(p.storage, failing)) {
            XCTAssertNotEqual(($0 as? BackupError)?.key, "common_restore_failed", "the rollback itself completed")
        }
        p.storage.boundary = { _ in }
        XCTAssertEqual(atFailure?.0, Self.keyNow, "the restore had installed X's key")
        XCTAssertEqual(atFailure?.1, [theirs, heldX], "and set the held list aside after the backup's text")
        XCTAssertNil(p.storage.keys.keyText(for: other), "the key it installed is taken out")
        XCTAssertEqual(try storedTexts(p), [heldX], "the held list's text kept; the backup's goes with its key")
        try replaceBringing(p, [theirs])
        XCTAssertEqual(p.storage.keys.keyText(for: other), Self.keyNow, "the retry brings the key")
        XCTAssertEqual(try storedTexts(p), [heldX, theirs])
        // Volt killed at the same point: recovery at the next launch cuts the text back alike.
        let c = try heldPhone("held-crash-retry", "[" + heldX + "]")
        dieMidRestore(c, try AppBackup.plan(c.storage, try staged(c, change: Self.withUnreadable([theirs])), BackupArchive.CATEGORIES, replace: true, chosen: nil))
        let d = try reopen(c, "held-crash-retry")
        XCTAssertTrue(try BackupRecovery.atLaunch(d.storage, rides: d.storage.rides))
        XCTAssertNil(d.storage.keys.keyText(for: other), "recovery takes the key out")
        XCTAssertEqual(try storedTexts(d), [heldX], "and the backup's text with it")
        try replaceBringing(d, [theirs])
        XCTAssertEqual(d.storage.keys.keyText(for: other), Self.keyNow, "the retry brings the key")
    }
}
