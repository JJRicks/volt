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

    private func write(_ name: String, _ text: String) throws {
        try text.write(to: documents.appendingPathComponent("dev-import/" + name), atomically: true, encoding: .utf8)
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

    func testRefusesBadFilesButStillDeletesThem() throws {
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
            XCTAssertFalse(exists("key.txt"))
            XCTAssertFalse(exists("mac.txt"))
            XCTAssertFalse(logs.joined().contains("8600"), "no key in the log")
            try FileManager.default.createDirectory(at: documents.appendingPathComponent("dev-import"), withIntermediateDirectories: true)
        }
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
        scheduler.cancelAll()
        now += 5_000
        scheduler.runDue()
        XCTAssertEqual(ran, ["gap", "poll"])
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
        let r = DashboardReadings(telemetry: session.telemetry, nowMs: clock.nowMs)
        XCTAssertEqual(r.batteryPercent, 74)
        XCTAssertEqual(r.voltage.number, "52.0")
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
            switch frame.kind { case .ownerCheck, .challengeReply, .read: break }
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

    func testStaleChargingReadingsStopCounting() {
        let t = Telemetry()
        var battery = [UInt8](repeating: 0, count: 14)
        battery[13] = 1 // charging state (data 12)
        t.accept(cmd: 0x72, dataWithStatus: battery, elapsedMs: 1_000)
        XCTAssertEqual(DashboardReadings(telemetry: t, nowMs: 1_000 + 7_000).charging, true)
        XCTAssertEqual(DashboardReadings(telemetry: t, nowMs: 1_000 + 7_001).charging, false)
    }
}
