// The app shell's logic (ios/VoltKit/Sources/VoltKit/App): saved-scooter matching, typed keys, the Keychain wrapper
// over an in-memory backend, the saved-scooter list, the dev key import (DEBUG), the scheduler's catch-up, the
// dashboard readings and the simulation scene.
import Foundation
import XCTest
@testable import VoltKit

final class OwnerKeyTextTests: XCTestCase {
    func testNormalizesTypedKeys() {
        XCTAssertEqual(OwnerKeyText.normalize("860012345678"), "860012345678")
        XCTAssertEqual(OwnerKeyText.normalize("ab:cd:ef:01:23:45"), "ABCDEF012345")
        XCTAssertEqual(OwnerKeyText.normalize(" ab-cd ef01 2345\n"), "ABCDEF012345")
        XCTAssertNil(OwnerKeyText.normalize("86001234567"))
        XCTAssertNil(OwnerKeyText.normalize("8600123456789"))
        XCTAssertNil(OwnerKeyText.normalize("86001234567g"))
        XCTAssertNil(OwnerKeyText.normalize("８６0012345678"))
        XCTAssertNil(OwnerKeyText.normalize(""))
        XCTAssertEqual(OwnerKeyText.digitCount("86 00 1"), 5)
    }
}

final class HardwareAddressTests: XCTestCase {
    func testParsesAndMatchesEitherOrder() throws {
        let a = try XCTUnwrap(HardwareAddress(text: "aa:bb:cc:dd:ee:ff"))
        XCTAssertEqual(a.text, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(HardwareAddress(text: "AA-BB-CC-DD-EE-FF"), a)
        XCTAssertEqual(HardwareAddress(text: " aabbccddeeff\n"), a)
        XCTAssertTrue(a.matches(try XCTUnwrap(HardwareAddress(text: "FF:EE:DD:CC:BB:AA"))))
        XCTAssertFalse(a.matches(try XCTUnwrap(HardwareAddress(text: "AA:BB:CC:DD:EE:00"))))
        XCTAssertNil(HardwareAddress(text: "AA:BB:CC:DD:EE"))
        XCTAssertNil(HardwareAddress(text: "AA:BB:CC:DD:EE:FG"))
        XCTAssertNil(HardwareAddress(text: "AABBCCDDEEF"))
        // Ten ASCII characters and an é: 12 bytes but 11 characters. Refused, never a crash.
        XCTAssertNil(HardwareAddress(text: "AABBCCDDEE\u{e9}"))
        XCTAssertNil(HardwareAddress(text: "AABBCCDDEE\u{e9}F"))
        XCTAssertNil(HardwareAddress(text: "ÄÄBBCCDDEEFF"))
        XCTAssertEqual(HardwareAddress(manufacturerData: [1, 0xea, 0x09, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff]), a)
        XCTAssertNil(HardwareAddress(manufacturerData: [1, 0xea, 0x09]))
        XCTAssertFalse("\(a)".contains("AA"), "an address never prints")
    }
}

final class ScooterMatcherTests: XCTestCase {
    let mine = UUID(), other = UUID()
    let address = HardwareAddress(text: "11:22:33:44:55:66")!
    let elsewhere = HardwareAddress(text: "99:22:33:44:55:66")!

    func saved(peripheral: UUID? = nil, address: HardwareAddress? = nil) -> SavedScooter {
        SavedScooter(peripheralID: peripheral, hardwareAddress: address?.text, advertisedPid: "25382")
    }

    func testIdentifierOrAddressMatches() {
        let s = saved(peripheral: mine, address: address)
        XCTAssertEqual(ScooterMatcher.basis(ScooterCandidate(peripheralID: mine, hardwareAddress: address), s), .identifierAndAddress)
        XCTAssertEqual(ScooterMatcher.basis(ScooterCandidate(peripheralID: mine), s), .identifier)
        XCTAssertEqual(ScooterMatcher.basis(ScooterCandidate(peripheralID: other, hardwareAddress: address), s), .address)
        // Reversed byte order is the same scooter (order unconfirmed on hardware).
        let reversed = HardwareAddress(bytes: address.bytes.reversed())!
        XCTAssertEqual(ScooterMatcher.basis(ScooterCandidate(peripheralID: other, hardwareAddress: reversed), s), .address)
        XCTAssertNil(ScooterMatcher.basis(ScooterCandidate(peripheralID: other), s))
    }

    func testDisagreeingAddressRulesOutEvenWithTheIdentifier() {
        let s = saved(peripheral: mine, address: address)
        XCTAssertNil(ScooterMatcher.basis(ScooterCandidate(peripheralID: mine, hardwareAddress: elsewhere), s))
        XCTAssertFalse(ScooterMatcher.mayOfferKey(of: s, to: ScooterCandidate(peripheralID: mine, hardwareAddress: elsewhere), among: [s]))
    }

    func testAddressOnlySavedScooter() {
        // The dev import saves an address and no identifier yet.
        let s = saved(address: address)
        XCTAssertEqual(ScooterMatcher.basis(ScooterCandidate(peripheralID: other, hardwareAddress: address), s), .address)
        XCTAssertNil(ScooterMatcher.basis(ScooterCandidate(peripheralID: other), s))
        XCTAssertNil(ScooterMatcher.basis(ScooterCandidate(peripheralID: other, hardwareAddress: elsewhere), s))
    }

    func testKeyOfferRules() {
        let a = saved(peripheral: mine, address: address)
        let list = [a]
        let stranger = ScooterCandidate(peripheralID: other, hardwareAddress: elsewhere)
        XCTAssertEqual(ScooterMatcher.keyOffer(stranger, saved: list, addPick: nil), .refuse)
        XCTAssertEqual(ScooterMatcher.keyOffer(stranger, saved: [], addPick: nil), .refuse)
        // Only the scooter picked in Add, and only that one.
        XCTAssertEqual(ScooterMatcher.keyOffer(stranger, saved: list, addPick: other), .addPick)
        XCTAssertEqual(ScooterMatcher.keyOffer(stranger, saved: list, addPick: UUID()), .refuse)
        XCTAssertEqual(ScooterMatcher.keyOffer(ScooterCandidate(peripheralID: mine), saved: list, addPick: nil), .saved(a, .identifier))
    }

    func testAmbiguousMatchOffersNoKey() {
        // Two saved scooters at the same address (e.g. the byte order read both ways): never guess.
        let a = saved(address: address), b = saved(address: HardwareAddress(bytes: address.bytes.reversed())!)
        let c = ScooterCandidate(peripheralID: other, hardwareAddress: address)
        XCTAssertNil(ScooterMatcher.match(c, among: [a, b]))
        XCTAssertTrue(ScooterMatcher.isAmbiguous(c, among: [a, b]))
        XCTAssertEqual(ScooterMatcher.keyOffer(c, saved: [a, b], addPick: other), .refuse)
        XCTAssertFalse(ScooterMatcher.mayOfferKey(of: a, to: c, among: [a, b]))
        XCTAssertTrue(ScooterMatcher.mayOfferKey(of: a, to: c, among: [a]))
        // A stronger match settles it: the identifier and address together beat the address alone.
        let d = saved(peripheral: other, address: address)
        XCTAssertEqual(ScooterMatcher.match(c, among: [a, d])?.scooter, d)
        XCTAssertTrue(ScooterMatcher.mayOfferKey(of: d, to: c, among: [a, d]))
        XCTAssertFalse(ScooterMatcher.mayOfferKey(of: a, to: c, among: [a, d]))
    }

    func testStrongestMatchWins() {
        let byIdentifier = saved(peripheral: mine)
        let byBoth = saved(peripheral: mine, address: address)
        let found = ScooterMatcher.match(ScooterCandidate(peripheralID: mine, hardwareAddress: address), among: [byIdentifier, byBoth])
        XCTAssertEqual(found?.scooter, byBoth)
        XCTAssertEqual(found?.basis, .identifierAndAddress)
    }
}

final class OwnerKeyStoreTests: XCTestCase {
    func testKeysLiveInTheBackendOnly() throws {
        let backend = InMemorySecretBackend()
        let keys = OwnerKeyStore(backend: backend)
        let storage = InMemoryScooterListStorage()
        let scooters = SavedScooterStore(storage: storage)
        let s = SavedScooter(name: "Test")
        scooters.put(s)
        try keys.save("86:00:12:34:56:78", for: s.id)
        XCTAssertTrue(keys.hasKey(for: s.id))
        XCTAssertEqual(try backend.read(account: s.id.uuidString), Data("860012345678".utf8))
        let identity = try XCTUnwrap(keys.ownerIdentity(for: s.id))
        XCTAssertEqual(OutboundFrame.ownerCheck(identity, role: .owner).bytes,
                       OutboundFrame.ownerCheck(OwnerIdentity(hex: "860012345678")!, role: .owner).bytes)
        // The saved-scooter list never carries the key.
        let list = String(decoding: try XCTUnwrap(storage.data), as: UTF8.self)
        XCTAssertFalse(list.contains("860012345678"))
        XCTAssertThrowsError(try keys.save("not a key", for: s.id)) { XCTAssertEqual($0 as? SecretStoreError, .invalidKey) }
        try keys.remove(for: s.id)
        XCTAssertFalse(keys.hasKey(for: s.id))
        XCTAssertNil(keys.ownerIdentity(for: s.id))
    }
}

final class PendingKeyTests: XCTestCase {
    func testANewKeyWaitsForTheOwnerCheck() throws {
        let backend = InMemorySecretBackend()
        let keys = OwnerKeyStore(backend: backend)
        let id = UUID()
        try keys.save("860012345678", for: id)
        try keys.savePending("AAAAAAAAAAAA", for: id)
        XCTAssertTrue(keys.hasPending(for: id))
        XCTAssertEqual(keys.keyText(for: id), "860012345678", "the saved key is untouched")
        let offered = try XCTUnwrap(keys.keyForOwnerCheck(id))
        XCTAssertEqual(OutboundFrame.ownerCheck(offered, role: .owner).bytes,
                       OutboundFrame.ownerCheck(OwnerIdentity(hex: "AAAAAAAAAAAA")!, role: .owner).bytes, "the new key is tried")
        // Refused: discarded, the old key is still there.
        keys.discardPending(for: id)
        XCTAssertFalse(keys.hasPending(for: id))
        XCTAssertEqual(keys.keyText(for: id), "860012345678")
        // Accepted: promoted.
        try keys.savePending("ABCDEF012345", for: id)
        keys.promotePending(for: id)
        XCTAssertFalse(keys.hasPending(for: id))
        XCTAssertEqual(keys.keyText(for: id), "ABCDEF012345")
        // Forget's list: the saved key, then a different pending one; a pending copy of the saved key isn't listed twice.
        XCTAssertEqual(keys.keysForForget(id), ["ABCDEF012345"])
        try keys.savePending("860012345678", for: id)
        XCTAssertEqual(keys.keysForForget(id), ["ABCDEF012345", "860012345678"])
        XCTAssertEqual(keys.pendingKeyText(for: id), "860012345678")
        keys.discardPending(for: id)
        XCTAssertNil(keys.pendingKeyText(for: id))
        XCTAssertThrowsError(try keys.savePending("nope", for: id))
        try keys.savePending("ABCDEF012345", for: id)
        try keys.remove(for: id)
        XCTAssertTrue(backend.accounts.isEmpty, "remove drops the pending key too")
    }

    func testForgetGate() {
        XCTAssertTrue(ForgetGate.mayForget(hasKey: false, ownerConfirmedSaved: false))
        XCTAssertFalse(ForgetGate.mayForget(hasKey: true, ownerConfirmedSaved: false))
        XCTAssertTrue(ForgetGate.mayForget(hasKey: true, ownerConfirmedSaved: true))
    }
}

final class SavedScooterStoreTests: XCTestCase {
    func testPersistsAndRecords() throws {
        let storage = InMemoryScooterListStorage()
        let store = SavedScooterStore(storage: storage)
        let address = HardwareAddress(text: "11:22:33:44:55:66")!
        let s = SavedScooter(hardwareAddress: address.text)
        store.put(s)
        let peripheral = UUID()
        store.record(s.id, peripheralID: peripheral, address: HardwareAddress(text: "66:55:44:33:22:11"), advertisedPid: "25382",
                     serial: "N25380000US000001")
        let reloaded = SavedScooterStore(storage: storage)
        let r = try XCTUnwrap(reloaded.scooter(s.id))
        XCTAssertEqual(r.peripheralID, peripheral)
        XCTAssertEqual(r.hardwareAddress, address.text, "a known address is kept")
        XCTAssertEqual(r.serial, "N25380000US000001")
        XCTAssertEqual(r.modelName, "UT5 MAX")
        XCTAssertEqual(reloaded.scooter(at: HardwareAddress(text: "66:55:44:33:22:11")!)?.id, s.id)
        store.record(s.id, advertisedPid: "", serial: "")
        XCTAssertEqual(store.scooter(s.id)?.serial, "N25380000US000001", "nothing never overwrites a known value")
        store.remove(s.id)
        XCTAssertTrue(SavedScooterStore(storage: storage).scooters.isEmpty)
    }
}

#if DEBUG
final class DevKeyImportTests: XCTestCase {
    var documents: URL!

    override func setUpWithError() throws {
        documents = FileManager.default.temporaryDirectory.appendingPathComponent("volt-dev-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: documents.appendingPathComponent("dev-import"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: documents) }

    /// Writes in this test so far: each write gets its own modification time.
    private var writes = 0

    /// Writes a dev-import file and gives it a modification time no earlier write in this test had. DevKeyImport knows a
    /// refused key.txt again by its size and modification time, and Linux stamps files from a coarse clock (one tick is
    /// 1-4 ms): on a fast machine a same-length key.txt rewritten within one tick of a refusal looked like the refused
    /// file and was wrongly refused again. A real developer's next file comes much later.
    private func write(_ name: String, _ text: String) throws {
        let url = documents.appendingPathComponent("dev-import/" + name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        writes += 1
        let modified = Date(timeIntervalSince1970: 1_800_000_000 + Double(writes))
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    /// Files kept under dev-import/refused/ whose name ends with this (each refusal gets its own prefix).
    private func refused(_ suffix: String) -> [String] {
        let folder = documents.appendingPathComponent("dev-import/refused")
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(suffix) }.sorted()
    }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: documents.appendingPathComponent("dev-import/" + name).path)
    }

    func testImportsSavesToTheKeychainAndDeletesBothFiles() throws {
        try write("key.txt", "860012345678\nsecond line ignored\n")
        try write("mac.txt", "11:22:33:44:55:66\n")
        let scooters = SavedScooterStore(storage: InMemoryScooterListStorage())
        let backend = InMemorySecretBackend()
        var logs: [String] = []
        let outcome = DevKeyImport.run(documents: documents, scooters: scooters, keys: OwnerKeyStore(backend: backend)) { logs.append($0) }
        guard case .imported(let id) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(logs, ["dev key imported"])
        XCTAssertFalse(exists("key.txt"))
        XCTAssertFalse(exists("mac.txt"))
        XCTAssertEqual(scooters.scooters.count, 1)
        XCTAssertEqual(scooters.scooter(id)?.hardwareAddress, "11:22:33:44:55:66")
        XCTAssertEqual(try backend.read(account: id.uuidString), Data("860012345678".utf8))
    }

    func testImportsForAnExistingScooterAtThatAddress() throws {
        let scooters = SavedScooterStore(storage: InMemoryScooterListStorage())
        let existing = SavedScooter(name: "Mine", hardwareAddress: "66:55:44:33:22:11")
        scooters.put(existing)
        try write("key.txt", "abcdef012345")
        try write("mac.txt", "11:22:33:44:55:66")
        let outcome = DevKeyImport.run(documents: documents, scooters: scooters, keys: OwnerKeyStore(backend: InMemorySecretBackend())) { _ in }
        XCTAssertEqual(outcome, .imported(existing.id))
        XCTAssertEqual(scooters.scooters.count, 1)
    }

    func testNeverReplacesAWorkingKey() throws {
        let scooters = SavedScooterStore(storage: InMemoryScooterListStorage())
        let keys = OwnerKeyStore(backend: InMemorySecretBackend())
        let existing = SavedScooter(name: "Mine", hardwareAddress: "66:55:44:33:22:11")
        scooters.put(existing)
        try keys.save("860012345678", for: existing.id)
        // A different (maybe mistyped) import waits for the owner check, like Add's new key.
        try write("key.txt", "abcdef012345")
        try write("mac.txt", "11:22:33:44:55:66")
        var logs: [String] = []
        XCTAssertEqual(DevKeyImport.run(documents: documents, scooters: scooters, keys: keys) { logs.append($0) }, .pending(existing.id))
        XCTAssertEqual(logs, ["dev key imported"])
        XCTAssertEqual(keys.keyText(for: existing.id), "860012345678", "the working key stays")
        XCTAssertEqual(keys.pendingKeyText(for: existing.id), "ABCDEF012345")
        XCTAssertFalse(exists("key.txt"))
        // The same import again keeps waiting; another one never replaces a key already waiting (it can't be shown here).
        try FileManager.default.createDirectory(at: documents.appendingPathComponent("dev-import"), withIntermediateDirectories: true)
        try write("key.txt", "ABCDEF012345")
        try write("mac.txt", "11:22:33:44:55:66")
        XCTAssertEqual(DevKeyImport.run(documents: documents, scooters: scooters, keys: keys) { _ in }, .pending(existing.id))
        try FileManager.default.createDirectory(at: documents.appendingPathComponent("dev-import"), withIntermediateDirectories: true)
        try write("key.txt", "111111111111")
        try write("mac.txt", "11:22:33:44:55:66")
        guard case .refused = DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, log: { _ in }) else {
            return XCTFail("a waiting key was replaced")
        }
        XCTAssertEqual(keys.pendingKeyText(for: existing.id), "ABCDEF012345")
        XCTAssertEqual(keys.keyText(for: existing.id), "860012345678")
        XCTAssertFalse(exists("key.txt"), "never retried automatically")
        XCTAssertEqual(refused("-key.txt").count, 1, "a refused import's files are kept aside")
        // The working key itself while a different key waits: refused too (the waiting key is never dropped unseen).
        try write("key.txt", "860012345678")
        try write("mac.txt", "11:22:33:44:55:66")
        guard case .refused = DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, log: { _ in }) else {
            return XCTFail("the saved key's import ignored the waiting key")
        }
        XCTAssertEqual(keys.pendingKeyText(for: existing.id), "ABCDEF012345")
        XCTAssertEqual(refused("-key.txt").count, 2, "never over the earlier one")
        XCTAssertFalse(exists("key.txt"))
        // With nothing waiting, the working key itself: nothing changes.
        keys.discardPending(for: existing.id)
        try write("key.txt", "860012345678")
        try write("mac.txt", "11:22:33:44:55:66")
        XCTAssertEqual(DevKeyImport.run(documents: documents, scooters: scooters, keys: keys) { _ in }, .imported(existing.id))
        XCTAssertEqual(keys.keyText(for: existing.id), "860012345678")
        XCTAssertFalse(exists("key.txt"))
    }

    func testAPendingOnlyScooterTakesTheSameKeyAsItsSavedKey() throws {
        // An interrupted Forget of an older build could leave only a pending key.
        let scooters = SavedScooterStore(storage: InMemoryScooterListStorage())
        let keys = OwnerKeyStore(backend: InMemorySecretBackend())
        let existing = SavedScooter(name: "Mine", hardwareAddress: "66:55:44:33:22:11")
        scooters.put(existing)
        try keys.savePending("ABCDEF012345", for: existing.id)
        try write("key.txt", "111111111111")
        try write("mac.txt", "11:22:33:44:55:66")
        guard case .refused = DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, log: { _ in }) else {
            return XCTFail("a pending-only key was bypassed")
        }
        XCTAssertNil(keys.keyText(for: existing.id))
        try write("key.txt", "ABCDEF012345")
        try write("mac.txt", "11:22:33:44:55:66")
        XCTAssertEqual(DevKeyImport.run(documents: documents, scooters: scooters, keys: keys) { _ in }, .imported(existing.id))
        XCTAssertEqual(keys.keyText(for: existing.id), "ABCDEF012345")
        XCTAssertFalse(keys.hasPending(for: existing.id))
    }

    func testForgetDeletesThePendingSlotFirst() throws {
        final class FailingSecondDelete: SecretBackend {
            var items: [String: Data] = [:]
            var deletes = 0
            func read(account: String) throws -> Data? { items[account] }
            func write(_ data: Data, account: String) throws { items[account] = data }
            func delete(account: String) throws {
                deletes += 1
                if deletes == 2 { throw SecretStoreError.keychain(-1) }
                items[account] = nil
            }
        }
        let backend = FailingSecondDelete()
        let keys = OwnerKeyStore(backend: backend)
        let id = UUID()
        try keys.save("860012345678", for: id)
        try keys.savePending("ABCDEF012345", for: id)
        XCTAssertThrowsError(try keys.remove(for: id))
        // Interrupted after the first delete: the saved key is left, never a pending key on its own.
        XCTAssertFalse(keys.hasPending(for: id))
        XCTAssertEqual(keys.keyText(for: id), "860012345678")
    }

    func testRefusesBadFilesAndMovesThemAside() throws {
        for (key, mac) in [("86001234567", "11:22:33:44:55:66"), ("86:00:12:34:56:78", "11:22:33:44:55:66"),
                           ("860012345678", "not an address"), ("860012345678", "")] {
            try write("key.txt", key)
            if !mac.isEmpty { try write("mac.txt", mac) }
            let backend = InMemorySecretBackend()
            var logs: [String] = []
            let outcome = DevKeyImport.run(documents: documents, scooters: SavedScooterStore(storage: InMemoryScooterListStorage()),
                                           keys: OwnerKeyStore(backend: backend)) { logs.append($0) }
            guard case .refused = outcome else { return XCTFail("\(key) \(mac): \(outcome)") }
            XCTAssertTrue(backend.accounts.isEmpty)
            XCTAssertFalse(exists("key.txt"), "never retried automatically")
            XCTAssertEqual(refused("-key.txt").count, 1, "kept aside")
            XCTAssertEqual(refused("-mac.txt").count, mac.isEmpty ? 0 : 1)
            try? FileManager.default.removeItem(at: documents.appendingPathComponent("dev-import/refused"))
            try? FileManager.default.removeItem(at: documents.appendingPathComponent("dev-import/" + DevKeyImport.refusedMarkerName))
            XCTAssertFalse(logs.joined().contains("8600"), "no key in the log")
            try FileManager.default.createDirectory(at: documents.appendingPathComponent("dev-import"), withIntermediateDirectories: true)
        }
    }

    func testTwoRefusalsInARowKeepBothKeys() throws {
        let backend = InMemorySecretBackend()
        for key in ["86001234567", "ABCDEF01234"] { // both one character short
            try write("key.txt", key)
            try write("mac.txt", "11:22:33:44:55:66")
            guard case .refused = DevKeyImport.run(documents: documents, scooters: SavedScooterStore(storage: InMemoryScooterListStorage()),
                                                   keys: OwnerKeyStore(backend: backend), log: { _ in }) else { return XCTFail(key) }
        }
        let kept = refused("-key.txt")
        XCTAssertEqual(kept.count, 2)
        let texts = Set(kept.compactMap { try? String(contentsOf: documents.appendingPathComponent("dev-import/refused/" + $0), encoding: .utf8) })
        XCTAssertEqual(texts, ["86001234567", "ABCDEF01234"], "both keys survive")
        XCTAssertTrue(backend.accounts.isEmpty)
    }

    func testARefusedFileThatCantMoveStaysAndIsntRetried() throws {
        final class NoMoves: FileManager {
            override func moveItem(at srcURL: URL, to dstURL: URL) throws { throw CocoaError(.fileWriteNoPermission) }
        }
        let scooters = SavedScooterStore(storage: InMemoryScooterListStorage())
        let keys = OwnerKeyStore(backend: InMemorySecretBackend())
        let existing = SavedScooter(name: "Mine", hardwareAddress: "66:55:44:33:22:11")
        scooters.put(existing)
        try keys.save("860012345678", for: existing.id)
        try keys.savePending("ABCDEF012345", for: existing.id)
        try write("key.txt", "111111111111")
        try write("mac.txt", "11:22:33:44:55:66")
        let files = NoMoves()
        guard case .refused = DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, fileManager: files, log: { _ in }) else {
            return XCTFail("imported over a waiting key")
        }
        XCTAssertTrue(exists("key.txt"), "never deleted when it can't be moved")
        // The reason goes away, but the same file isn't tried again by itself: the marker, not its presence, says so.
        keys.discardPending(for: existing.id)
        guard case .refused = DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, fileManager: files, log: { _ in }) else {
            return XCTFail("a refused file was retried")
        }
        XCTAssertNil(keys.pendingKeyText(for: existing.id))
        XCTAssertEqual(keys.keyText(for: existing.id), "860012345678")
        XCTAssertTrue(exists("key.txt"))
        // A new key.txt is tried.
        try FileManager.default.removeItem(at: documents.appendingPathComponent("dev-import/key.txt"))
        try write("key.txt", "860012345678")
        XCTAssertEqual(DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, fileManager: files) { _ in }, .imported(existing.id))
    }

    /// #693 r3: a full disk, where neither the refused marker nor the move aside can be written: the refusal is kept in
    /// memory for the run and logged, so the same key.txt isn't tried again; nothing is deleted.
    func testARefusalNeitherMarkedNorMovedIsRememberedForTheRun() throws {
        final class FullDisk: FileManager {
            override func moveItem(at srcURL: URL, to dstURL: URL) throws { throw CocoaError(.fileWriteOutOfSpace) }
            override func createFile(atPath path: String, contents data: Data?, attributes attr: [FileAttributeKey: Any]? = nil) -> Bool { false }
        }
        let scooters = SavedScooterStore(storage: InMemoryScooterListStorage())
        let keys = OwnerKeyStore(backend: InMemorySecretBackend())
        let existing = SavedScooter(name: "Mine", hardwareAddress: "66:55:44:33:22:11")
        scooters.put(existing)
        try keys.save("860012345678", for: existing.id)
        try keys.savePending("ABCDEF012345", for: existing.id)
        try write("key.txt", "111111111111")
        try write("mac.txt", "11:22:33:44:55:66")
        let files = FullDisk()
        var logs: [String] = []
        guard case .refused = DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, fileManager: files, log: { logs.append($0) }) else {
            return XCTFail("imported over a waiting key")
        }
        XCTAssertFalse(exists(DevKeyImport.refusedMarkerName), "no marker could be written")
        XCTAssertTrue(exists("key.txt"), "never deleted")
        XCTAssertTrue(logs.contains { $0.contains("couldn't mark or move") }, "logged")
        XCTAssertFalse(logs.contains { $0.contains("111111111111") }, "never the key")
        // The reason goes away, but the same file isn't tried again in this run.
        keys.discardPending(for: existing.id)
        guard case .refused = DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, fileManager: files, log: { _ in }) else {
            return XCTFail("a refused file was retried")
        }
        XCTAssertEqual(keys.keyText(for: existing.id), "860012345678")
        XCTAssertNil(keys.pendingKeyText(for: existing.id))
        // A new key.txt is tried.
        try FileManager.default.removeItem(at: documents.appendingPathComponent("dev-import/key.txt"))
        try write("key.txt", "860012345678")
        XCTAssertEqual(DevKeyImport.run(documents: documents, scooters: scooters, keys: keys, fileManager: files) { _ in }, .imported(existing.id))
    }

    func testNothingWithoutAKeyFile() throws {
        try write("mac.txt", "11:22:33:44:55:66")
        var logs: [String] = []
        XCTAssertEqual(DevKeyImport.run(documents: documents, scooters: SavedScooterStore(storage: InMemoryScooterListStorage()),
                                        keys: OwnerKeyStore(backend: InMemorySecretBackend())) { logs.append($0) }, .nothing)
        XCTAssertTrue(logs.isEmpty)
    }
}
#endif

final class DispatchSessionSchedulerTests: XCTestCase {
    func testCatchUpRunsOverdueWorkInOrder() {
        var now: Int64 = 1_000
        let scheduler = DispatchSessionScheduler(queue: DispatchQueue(label: "never-drained"), clock: { now })
        var ran: [String] = []
        scheduler.after(2_000) { ran.append("poll") }
        scheduler.after(500) { ran.append("gap") }
        scheduler.after(3_500) { ran.append("timeout") }
        scheduler.runDue()
        XCTAssertEqual(ran, [])
        // The app was suspended; a notification wakes it 2.5 s later.
        now += 2_500
        scheduler.runDue()
        XCTAssertEqual(ran, ["gap", "poll"])
        XCTAssertEqual(scheduler.pendingCount, 1)
        XCTAssertEqual(scheduler.awakeMs, scheduler.nowMs, "one injected clock serves both")
        scheduler.cancelAll()
        now += 5_000
        scheduler.runDue()
        XCTAssertEqual(ran, ["gap", "poll"])
    }
}

final class DispatchClockTests: XCTestCase {
    func testDefaultClocksAreSessionClocks() {
        let scheduler = DispatchSessionScheduler(queue: DispatchQueue(label: "never-drained"))
        let continuous = SessionClock.continuousMs(), awake = SessionClock.awakeMs()
        XCTAssertLessThanOrEqual(abs(scheduler.nowMs - continuous), 50, "nowMs counts through sleep (continuous)")
        XCTAssertLessThanOrEqual(abs(scheduler.awakeMs - awake), 50, "awakeMs stops in sleep")
        XCTAssertGreaterThanOrEqual(scheduler.nowMs, scheduler.awakeMs)
    }
}

final class DashboardReadingsTests: XCTestCase {
    func testSimulationSceneFillsTheDashboard() {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        scene.scooter.session = session
        session.linkReady()
        for _ in 0..<6 { clock.advance(1_000); scene.step() }
        clock.advance(100)
        XCTAssertEqual(session.state, .ready)
        let r = DashboardReadings(telemetry: session.telemetry, nowMs: clock.nowMs, linkUp: true)
        XCTAssertEqual(r.batteryPercent, 74)
        XCTAssertEqual(r.voltage.number, "51.8", "the charge curve's bulk voltage at 74%")
        XCTAssertEqual(r.voltage.unit, "V")
        XCTAssertEqual(r.current.raw.map { $0 < 0 }, true, "charging current is negative")
        XCTAssertNotNil(r.power.number)
        XCTAssertEqual(r.speed.number, "0.0")
        XCTAssertEqual(r.range.number, "31")
        XCTAssertEqual(r.odometer.number, "707.1")
        XCTAssertEqual(r.lock, .locked)
        XCTAssertEqual(r.charging, true)
        XCTAssertEqual(r.groups.map(\.name), ["Battery", "Ride", "Settings", "Device", "Diagnostics"])
        XCTAssertTrue(r.groups.allSatisfy { $0.metrics.allSatisfy { $0.value != nil } })
        // Only reads, owner check and challenge replies were ever written.
        for frame in scene.scooter.written {
            switch frame.kind {
            case .ownerCheck, .challengeReply, .read: break
            case .change, .pinRead: XCTFail("the app shell never sends a change: \(frame)")
            }
        }
    }

    func testNothingYet() {
        let r = DashboardReadings.empty
        XCTAssertNil(r.batteryPercent)
        XCTAssertFalse(r.voltage.available)
        XCTAssertEqual(r.lock, .unknown)
        XCTAssertNil(r.charging)
        XCTAssertTrue(r.groups.isEmpty || r.groups.allSatisfy { $0.metrics.isEmpty == false })
    }

    private func battery(chargingState: UInt8, milliamps: UInt32, at ms: Int64, into t: Telemetry) {
        var b = [UInt8](repeating: 0, count: 14)
        b[2] = 70
        for i in 0..<4 { b[3 + i] = UInt8((51_000 >> (8 * i)) & 255) }
        for i in 0..<4 { b[7 + i] = UInt8((milliamps >> (8 * UInt32(i))) & 255) }
        b[13] = chargingState // charging state (data 12)
        t.accept(cmd: 0x72, dataWithStatus: b, elapsedMs: ms)
    }

    func testChargingFollowsAndroidsChargingStateRule() {
        // A live charging_state of 1: Charging.
        let t = Telemetry()
        battery(chargingState: 1, milliamps: 0x8000_0000 | 2_160, at: 1_000, into: t)
        XCTAssertEqual(DashboardReadings(telemetry: t, nowMs: 1_000, linkUp: true).charging, true)
        // Riding: a large current but charging_state 0. Never Charging (the scooter-off rule's current test isn't used).
        let ride = Telemetry()
        battery(chargingState: 0, milliamps: 8_000, at: 1_000, into: ride)
        XCTAssertEqual(DashboardReadings(telemetry: ride, nowMs: 1_000, linkUp: true).charging, false)
        let riding = Telemetry()
        battery(chargingState: 0, milliamps: 0x8000_0000 | 8_000, at: 1_000, into: riding)
        XCTAssertEqual(DashboardReadings(telemetry: riding, nowMs: 1_000, linkUp: true).charging, false)
        // Other non-zero states are not charging on Android's Home either.
        let two = Telemetry()
        battery(chargingState: 2, milliamps: 0, at: 1_000, into: two)
        XCTAssertEqual(DashboardReadings(telemetry: two, nowMs: 1_000, linkUp: true).charging, false)
    }

    func testStaleEvidenceMakesNoChargingClaim() {
        let t = Telemetry()
        battery(chargingState: 1, milliamps: 0, at: 1_000, into: t)
        XCTAssertEqual(DashboardReadings(telemetry: t, nowMs: 1_000 + 15_000, linkUp: true).charging, true)
        // Older than its 15 s rule: no claim at all, not "Not charging".
        XCTAssertNil(DashboardReadings(telemetry: t, nowMs: 1_000 + 15_001, linkUp: true).charging)
        // The link down: no claim either, however fresh.
        XCTAssertNil(DashboardReadings(telemetry: t, nowMs: 1_000, linkUp: false).charging)
    }

    func testEachReadingAgesByItsOwnRule() {
        let t = Telemetry()
        battery(chargingState: 0, milliamps: 1_000, at: 1_000, into: t)
        // A ride report with speed at 2 s; then only battery reads keep arriving.
        var ride = [UInt8](repeating: 0, count: 19)
        ride[3] = 0xc8 // 20.0 km/h
        t.accept(cmd: 0x92, dataWithStatus: ride, elapsedMs: 2_000)
        battery(chargingState: 0, milliamps: 1_000, at: 16_500, into: t)
        let r = DashboardReadings(telemetry: t, nowMs: 17_500, linkUp: true)
        XCTAssertEqual(r.speed.number, "20.0")
        XCTAssertFalse(r.speed.live, "a speed 15.5 s old isn't current")
        XCTAssertTrue(r.voltage.live)
        XCTAssertTrue(r.batteryLive)
        XCTAssertFalse(r.liveKeys.contains("speed_kmh"))
        XCTAssertTrue(r.liveKeys.contains("voltage_v"))
        // Link down: the values stay, none is live.
        let down = DashboardReadings(telemetry: t, nowMs: 17_500, linkUp: false)
        XCTAssertEqual(down.voltage.number, r.voltage.number)
        XCTAssertFalse(down.voltage.live)
        XCTAssertTrue(down.liveKeys.isEmpty)
    }

    func testFreshnessRules() {
        // TelemetryHistory.freshnessMs, by group and key.
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "lock_status", group: Telemetry.groupSettings), 60_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "meter_version", group: Telemetry.groupDevice), 300_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "battery_manufactured", group: Telemetry.groupBattery), 300_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "rated_capacity_ah", group: Telemetry.groupBattery), 300_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "battery_health_percent", group: Telemetry.groupBattery), 300_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "health_adjusted_capacity_ah", group: Telemetry.groupBattery), 300_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "charge_cycles", group: Telemetry.groupBattery), 300_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "battery_serial_raw", group: Telemetry.groupDevice), 300_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "speed_kmh", group: Telemetry.groupRide), 15_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "charging_state", group: Telemetry.groupBattery), 15_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "response_70", group: Telemetry.groupDiagnostics), 15_000)
        XCTAssertEqual(ReadingFreshness.freshnessMs(key: "unknown", group: nil), 15_000)
        // StatusCadence.live
        XCTAssertFalse(ReadingFreshness.live(readMs: 0, nowMs: 5, freshMs: 15_000))
        XCTAssertFalse(ReadingFreshness.live(readMs: 10, nowMs: 5, freshMs: 15_000))
        XCTAssertTrue(ReadingFreshness.live(readMs: 10, nowMs: 15_010, freshMs: 15_000))
        XCTAssertFalse(ReadingFreshness.live(readMs: 10, nowMs: 15_011, freshMs: 15_000))
    }

    func testUnsignedCurrentShowsAsMagnitude() {
        let t = Telemetry()
        battery(chargingState: 0, milliamps: 0x8000_0000 | 2_000, at: 1_000, into: t)
        XCTAssertEqual(DashboardReadings(telemetry: t, nowMs: 1_000, linkUp: true).current.number, "-2.0")
        let unsigned = DashboardReadings(telemetry: t, nowMs: 1_000, linkUp: true, currentSigned: false)
        XCTAssertEqual(unsigned.current.number, "2.0")
        XCTAssertFalse(unsigned.currentSigned)
    }
}
