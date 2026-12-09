// Saved scooters Volt can't read: hold, then set aside (SavedScooterHold.swift; Android #993, design A). The kinds of
// damage, each at the first, middle and last place among two readable scooters: the others are read and work, the stored
// bytes are never written back while held, Set aside keeps every byte (the list's or the Keychain's) and drops no owner
// key, and a clean list behaves as before.

import Foundation
import XCTest
@testable import VoltKit

final class SavedScooterHoldTests: XCTestCase {
    let g1 = SavedScooter(id: UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!, name: "First", hardwareAddress: "02:00:00:00:00:0A",
                          advertisedPid: "25382", serial: "N2538000US0000001")
    let g2 = SavedScooter(id: UUID(uuidString: "B0000000-0000-4000-8000-00000000000B")!, hardwareAddress: "02:00:00:00:00:0B")
    static let damagedID = "D0000000-0000-4000-8000-00000000000D"

    func entry(_ s: SavedScooter) -> String { String(decoding: try! JSONEncoder().encode(s), as: UTF8.self) }
    func list(_ parts: [String]) -> Data { Data(("[" + parts.joined(separator: ",") + "]").utf8) }

    /// One entry Volt can't read, by kind (A6-DESIGN.md section 0, as the iPhone's list can hold them).
    var damaged: [(kind: String, text: String)] {
        let id = Self.damagedID
        let deep = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        return [
            ("J text", "\"x\""), ("J number", "5"), ("J null", "null"), ("J list", "[]"), ("J object", "{}"),
            ("K no name", "{\"id\":\"\(id)\",\"advertisedPid\":\"\"}"),
            ("K key inside", "{\"id\":\"\(id)\",\"identity\":\"0123456789AB\",\"role\":0}"),
            ("bad ID", "{\"id\":\"not-a-uuid\",\"name\":\"\",\"advertisedPid\":\"\"}"),
            ("R wrong type", "{\"id\":\"\(id)\",\"name\":5,\"advertisedPid\":\"\"}"),
            ("U duplicate", "{\"id\":\"\(g1.id.uuidString)\",\"name\":\"Twin\",\"advertisedPid\":\"\"}"),
            ("N not finite", "{\"id\":\"\(id)\",\"name\":\"\",\"advertisedPid\":\"\",\"x\":NaN}"),
            ("D too deep", "{\"id\":\"\(id)\",\"name\":\"\",\"advertisedPid\":\"\",\"deep\":\(deep)}"),
        ]
    }
    /// Text that isn't one complete list (W): nothing in it is read.
    var whole: [(kind: String, bytes: Data)] {
        [("truncated", Data(("[" + entry(g1) + ",{\"id\":").utf8)), ("an object", Data("{}".utf8)), ("not JSON", Data("not json".utf8)),
         ("after the list", Data(("[" + entry(g1) + "] x").utf8)), ("not UTF-8", Data([0x5B, 0xFF, 0xFE, 0x5D])),
         ("10,000 deep", Data((String(repeating: "[", count: 10_000) + String(repeating: "]", count: 10_000)).utf8)),
         ("unclosed deep", Data(String(repeating: "[{\"a\":", count: 5_000).utf8))]
    }
    /// Each damaged entry at the first, middle and last place.
    func placed(_ bad: String) -> [(place: String, data: Data)] {
        [("first", list([bad, entry(g1), entry(g2)])), ("middle", list([entry(g1), bad, entry(g2)])), ("last", list([entry(g1), entry(g2), bad]))]
    }

    func testAHeldListReadsEveryOtherEntryInOrder() {
        for d in damaged {
            for (place, data) in placed(d.text) {
                let store = SavedScooterStore(storage: InMemoryScooterListStorage(data))
                XCTAssertTrue(store.held, "\(d.kind) \(place)")
                XCTAssertEqual(store.scooters.map(\.id), [g1.id, g2.id], "\(d.kind) \(place)")
                if d.kind != "U duplicate" || place != "first" { XCTAssertEqual(store.scooter(g1.id), g1, "\(d.kind) \(place)") }
                else { XCTAssertEqual(store.scooter(g1.id)?.name, "Twin", "the first of each ID") }
            }
        }
        for w in whole {
            let store = SavedScooterStore(storage: InMemoryScooterListStorage(w.bytes))
            XCTAssertTrue(store.held, w.kind)
            XCTAssertTrue(store.scooters.isEmpty, w.kind)
        }
    }

    /// Nothing is written while held: a change to a scooter read lasts this session, a new scooter and Forget are
    /// refused, and the stored bytes stay as they were through every write path.
    func testAHeldListIsNeverWrittenBack() {
        for d in damaged {
            for (place, data) in placed(d.text) {
                let label = "\(d.kind) \(place)"
                let storage = InMemoryScooterListStorage(data)
                let store = SavedScooterStore(storage: storage)
                var changes = 0
                store.onChange = { changes += 1 }
                var renamed = g2
                renamed.name = "Renamed"
                XCTAssertTrue(store.put(renamed), label)
                XCTAssertEqual(store.scooter(g2.id)?.name, "Renamed", "kept for the session: \(label)")
                XCTAssertFalse(store.put(SavedScooter(hardwareAddress: "02:00:00:00:00:0C")), "no new scooter: \(label)")
                XCTAssertFalse(store.remove(g1.id), "no Forget: \(label)")
                store.record(g1.id, peripheralID: UUID(), advertisedPid: "23452", serial: "SERIAL-NEW")
                store.found(g2.id, at: HardwareAddress(text: "02:00:00:00:00:0E")!)
                store.reload()
                XCTAssertEqual(store.scooter(g2.id)?.name, "Renamed", "a reload of the same bytes keeps the session: \(label)")
                XCTAssertEqual(store.scooter(g1.id)?.serial, "SERIAL-NEW", label)
                XCTAssertEqual(store.scooters.count, 2, label)
                XCTAssertEqual(storage.data, data, "the stored bytes, byte for byte: \(label)")
                XCTAssertGreaterThan(changes, 0, "the app still hears each change: \(label)")
                XCTAssertTrue(store.held, label)
                let fresh = SavedScooterStore(storage: storage)
                XCTAssertTrue(fresh.held, label)
                XCTAssertNotEqual(fresh.scooter(g2.id)?.name, "Renamed", "lost at a restart, as Android's: \(label)")
            }
        }
        for w in whole {
            let storage = InMemoryScooterListStorage(w.bytes)
            let store = SavedScooterStore(storage: storage)
            XCTAssertFalse(store.put(g1), w.kind)
            XCTAssertFalse(store.remove(g1.id), w.kind)
            XCTAssertEqual(storage.data, w.bytes, w.kind)
        }
    }

    /// Set aside: the list is clean and holds every scooter read; every entry not read (and every read entry with a field
    /// Volt doesn't know) is in the Keychain's set-aside text byte for byte, or the whole text when it isn't a list; the
    /// owner key of an entry set aside stays in the Keychain; a second Set aside changes nothing.
    func testSetAsideKeepsEveryByteAndEveryKey() throws {
        let damagedKey = "FEDCBA987654"
        var cases: [(String, Data)] = []
        for d in damaged { for (place, data) in placed(d.text) { cases.append(("\(d.kind) \(place)", data)) } }
        for w in whole { cases.append((w.kind, w.bytes)) }
        for (label, data) in cases {
            let storage = InMemoryScooterListStorage(data)
            let secrets = InMemorySecretBackend()
            let keys = OwnerKeyStore(backend: secrets)
            try keys.save(damagedKey, for: UUID(uuidString: Self.damagedID)!)
            try keys.save("0123456789AB", for: g1.id)
            let store = SavedScooterStore(storage: storage, secrets: secrets)
            let read = store.scooters
            XCTAssertTrue(store.setAside(), label)
            XCTAssertFalse(store.held, label)
            let after = SavedScooterList.read(storage.data)
            XCTAssertFalse(after.held, "the list is clean: \(label)")
            XCTAssertEqual(after.scooters, read, "every scooter read stays: \(label)")
            XCTAssertEqual(store.scooters, read, label)
            let aside = SavedScooterList.texts(try SavedScooterList.stored(secrets))
            XCTAssertFalse(aside.isEmpty, label)
            // Every original entry is in the list as it was read, or in the set-aside text exactly as stored.
            if let entries = SavedScooterList.split([UInt8](data)) {
                for e in entries {
                    let text = SavedScooterList.text(e)
                    let kept = SavedScooterList.decode(e).map { s in after.scooters.contains(s) && !aside.contains(text) } ?? false
                    XCTAssertTrue(kept || aside.contains(text), "\(text.prefix(60)) kept: \(label)")
                    if SavedScooterList.decode(e) == nil || after.scooters.filter({ $0 == SavedScooterList.decode(e) }).isEmpty {
                        XCTAssertTrue(aside.contains(text), "byte for byte: \(label)")
                    }
                }
            } else {
                XCTAssertEqual(aside, [SavedScooterList.text([UInt8](data))], "the whole text: \(label)")
                let back: Data? = String(data: data, encoding: .utf8) != nil ? Data(aside[0].utf8) : aside[0].data(using: .isoLatin1)
                XCTAssertEqual(back, data, "every byte comes back: \(label)")
            }
            XCTAssertEqual(keys.keyText(for: UUID(uuidString: Self.damagedID)!), damagedKey, "no key dropped: \(label)")
            XCTAssertEqual(keys.keyText(for: g1.id), "0123456789AB", label)
            // Again: nothing changes.
            let list = storage.data, text = try SavedScooterList.stored(secrets)
            XCTAssertTrue(store.setAside(), label)
            XCTAssertEqual(storage.data, list, label)
            XCTAssertEqual(try SavedScooterList.stored(secrets), text, label)
            // Then the list works normally.
            XCTAssertTrue(store.put(SavedScooter(hardwareAddress: "02:00:00:00:00:0C")), label)
            XCTAssertTrue(store.remove(g2.id), label)
            XCTAssertEqual(SavedScooterList.read(storage.data).scooters.count, read.count + 1 - (read.contains { $0.id == g2.id } ? 1 : 0), label)
        }
    }

    /// A stop after the Keychain's write and before the list's: the next Set aside adds nothing twice.
    func testASetAsideTheListDidntFollowIsntDoubled() throws {
        let bad = damaged[5].text
        let data = list([entry(g1), bad])
        let storage = InMemoryScooterListStorage(data)
        let secrets = InMemorySecretBackend()
        let first = try XCTUnwrap(SavedScooterList.setAside(data, earlier: []))
        try secrets.write(Data(SavedScooterList.text(first.aside).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let store = SavedScooterStore(storage: storage, secrets: secrets)
        XCTAssertTrue(store.held)
        XCTAssertTrue(store.setAside())
        XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(secrets)), [bad])
        // Two identical entries in one list are both kept.
        let twice = list([entry(g1), bad, bad])
        XCTAssertEqual(SavedScooterList.setAside(twice, earlier: [])?.aside, [bad, bad])
        // A second, later damage is added after the first.
        let later = try XCTUnwrap(SavedScooterList.setAside(list([entry(g1), "7"]), earlier: [bad]))
        XCTAssertEqual(later.aside, [bad, "7"])
    }

    /// The Keychain refusing (or none to write to): nothing changes, the list stays held.
    func testASetAsideThatCantBeWrittenChangesNothing() throws {
        let data = list([entry(g1), "5"])
        let storage = InMemoryScooterListStorage(data)
        XCTAssertFalse(SavedScooterStore(storage: storage).setAside(), "no Keychain")
        let store = SavedScooterStore(storage: storage, secrets: RefusingSecrets())
        XCTAssertFalse(store.setAside())
        XCTAssertTrue(store.held)
        XCTAssertEqual(storage.data, data)
    }

    /// Set aside keeps this session's changes to the scooters read, and saves them.
    func testSetAsideSavesThisSessionsChanges() throws {
        let storage = InMemoryScooterListStorage(list([entry(g1), "5", entry(g2)]))
        let store = SavedScooterStore(storage: storage, secrets: InMemorySecretBackend())
        var renamed = g1
        renamed.name = "Renamed"
        store.put(renamed)
        XCTAssertTrue(store.setAside())
        XCTAssertEqual(SavedScooterStore(storage: storage).scooter(g1.id)?.name, "Renamed")
    }

    /// A clean list (missing, blank, [] or Volt's own writing) behaves exactly as before.
    func testACleanListIsUnchanged() {
        for data in [nil, Data(), Data("  ".utf8), Data("[]".utf8), Data(" [ ] ".utf8)] as [Data?] {
            let storage = InMemoryScooterListStorage(data)
            let store = SavedScooterStore(storage: storage)
            XCTAssertFalse(store.held)
            XCTAssertTrue(store.scooters.isEmpty)
            XCTAssertTrue(store.put(g1))
            // As read back: JSONEncoder's key order isn't fixed on Linux.
            XCTAssertEqual(SavedScooterList.read(storage.data).scooters, [g1])
        }
        let written = try! JSONEncoder().encode([g1, g2])
        let storage = InMemoryScooterListStorage(written)
        let store = SavedScooterStore(storage: storage)
        XCTAssertFalse(store.held)
        XCTAssertEqual(store.scooters, [g1, g2])
        XCTAssertTrue(store.setAside(), "nothing to set aside")
        XCTAssertEqual(storage.data, written)
        XCTAssertTrue(store.remove(g1.id))
        XCTAssertEqual(SavedScooterList.read(storage.data).scooters, [g2])
        // A pretty-printed list (other spacing) is clean too, and an entry with an unknown field.
        let spaced = Data("[\n  \(entry(g1)) ,\n\(entry(g2).dropLast()),\"future\":1}\n]\n".utf8)
        XCTAssertFalse(SavedScooterStore(storage: InMemoryScooterListStorage(spaced)).held)
    }

    /// A value of another type where the list belongs (damage) is held, never read as empty and written over.
    func testAWrongTypedListIsHeld() throws {
        let suite = "volt-held-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for value in ["garbage", 5, ["a": 1]] as [Any] {
            defaults.set(value, forKey: "savedScooters.v1")
            let store = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults), secrets: InMemorySecretBackend())
            XCTAssertTrue(store.held, "\(value)")
            XCTAssertFalse(store.put(g1))
            XCTAssertFalse(defaults.object(forKey: "savedScooters.v1") is Data, "not written over: \(value)")
            XCTAssertTrue(store.setAside())
            XCTAssertTrue(store.put(g1))
        }
        // A list kept as text reads as that text.
        defaults.set(String(decoding: list([entry(g1)]), as: UTF8.self), forKey: "savedScooters.v1")
        let store = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults))
        XCTAssertFalse(store.held)
        XCTAssertEqual(store.scooters, [g1])
    }

    /// Back up's view of the set-aside text is exactly what Set aside then stores, so a backup made while held covers it.
    func testBackUpsViewIsWhatSetAsideStores() throws {
        let data = list([entry(g1), damaged[6].text, entry(g2)])
        let earlier = SavedScooterList.text(["older"])
        let view = try XCTUnwrap(SavedScooterList.backupView(data, stored: earlier))
        XCTAssertEqual(SavedScooterList.texts(view), ["older", damaged[6].text])
        let secrets = InMemorySecretBackend()
        try secrets.write(Data(earlier.utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
        let store = SavedScooterStore(storage: InMemoryScooterListStorage(data), secrets: secrets)
        XCTAssertTrue(store.setAside())
        XCTAssertEqual(try SavedScooterList.stored(secrets), view)
        XCTAssertEqual(SavedScooterList.backupView(try JSONEncoder().encode([g1, g2]), stored: view), view, "after Set aside: the same")
        XCTAssertNil(SavedScooterList.backupView(try JSONEncoder().encode([g1]), stored: nil), "clean, none set aside")
    }

    /// The set-aside text's own reading: a JSON list of strings; anything else is kept whole.
    func testTheTextsSetAside() {
        XCTAssertEqual(SavedScooterList.texts(nil), [])
        XCTAssertEqual(SavedScooterList.texts(" "), [])
        XCTAssertEqual(SavedScooterList.texts("[\"a\",\"b\\\"c\"]"), ["a", "b\"c"])
        XCTAssertEqual(SavedScooterList.texts("[\"a\",5]"), ["[\"a\",5]"])
        XCTAssertEqual(SavedScooterList.texts("{oops"), ["{oops"])
        let texts = ["{\"id\":\"x\"}", "line\nbreak", "ünïcödé"]
        XCTAssertEqual(SavedScooterList.texts(SavedScooterList.text(texts)), texts)
    }

    /// The Replace guard's key scan (Android's KeyBackups.anyKeys): twelve hex digits however quoted, never a profile
    /// ID's last group, each key once.
    func testTheGuardFindsKeysHoweverQuoted() {
        func keys(_ text: String) -> [String] { KeyBackups.unreadable(text).map(\.identity) }
        XCTAssertEqual(keys("{'identity':'0123456789ab'}"), ["0123456789ab"])
        XCTAssertEqual(keys("{\\\"identity\\\":\\\"0123456789AB\\\"}"), ["0123456789AB"])
        XCTAssertEqual(keys("identity: 0123456789AB;"), ["0123456789AB"])
        XCTAssertEqual(keys("{\"id\":\"D0000000-0000-4000-8000-00000000000D\"}"), [], "a profile ID's tail isn't a key")
        XCTAssertEqual(keys("\"0123456789AB\" and 0123456789ab"), ["0123456789AB"], "once")
        XCTAssertEqual(keys("0123456789ABC"), [], "thirteen digits")
    }
}

/// A Keychain that refuses every write.
final class RefusingSecrets: SecretBackend {
    struct Refused: Error {}
    func read(account: String) throws -> Data? { nil }
    func write(_ data: Data, account: String) throws { throw Refused() }
    func delete(account: String) throws { throw Refused() }
}
