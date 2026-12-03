import XCTest
@testable import VoltKit

/// #727's review P3s (F04, F01, F03, F06), fixed in the setup screens' first commit. Addresses and keys are made up.
final class SetupFollowUpTests: XCTestCase {
    final class Store: NewOwnerKey.Records {
        var map: [String: String] = [:]
        func get(_ key: String) -> String? { map[key] }
        func write(_ key: String, _ value: String?) throws -> Bool { map[key] = value; return true }
    }

    let scanned = "C0:FF:EE:00:00:01", other = "C0:FF:EE:00:00:02", profile = "p-made"

    // F04: the iPhone saves the scan's address when a scooter is added, before the owner check. That address isn't
    // an accepted one, so a made key's first offer still ties the key, and a dropped first link leaves the tie.
    func testDroppedFirstLinkStillTiesTheMadeKey() {
        let store = Store(), key = NewOwnerKey.key(profile)
        XCTAssertTrue(NewOwnerKey.recordNew(store, profileId: profile))
        // Added from the scan: an address, no serial yet (no owner check has passed).
        let trusted = NewOwnerKey.acceptedAddress(saved: scanned, serial: nil)
        XCTAssertNil(trusted)
        XCTAssertEqual(NewOwnerKey.offerTo(store, profileId: profile, savedMac: trusted, address: scanned), .SEND)
        XCTAssertEqual(NewOwnerKey.tie(store.get(key)), scanned)
        // The first link drops before any answer: no refusal, no serial. The key may be on that scooter now, so it goes
        // nowhere else, even though the profile still has no serial.
        let again = NewOwnerKey.acceptedAddress(saved: scanned, serial: "")
        XCTAssertEqual(NewOwnerKey.offerTo(store, profileId: profile, savedMac: again, address: other), .ELSEWHERE)
        XCTAssertEqual(NewOwnerKey.offerTo(store, profileId: profile, savedMac: again, address: scanned), .SEND)
        // Without F04's rule the scan's address would have skipped the tie and the key could go anywhere.
        let fresh = Store()
        XCTAssertTrue(NewOwnerKey.recordNew(fresh, profileId: profile))
        XCTAssertEqual(NewOwnerKey.offerTo(fresh, profileId: profile, savedMac: scanned, address: other), .SEND)
        XCTAssertEqual(fresh.get(key), NewOwnerKey.MADE)
        // Once accepted (a serial saved), the profile's address rules, as on Android.
        XCTAssertEqual(NewOwnerKey.acceptedAddress(saved: scanned, serial: "SYNTHETIC00000001"), scanned)
        // Accepted where the advertisement carried no address: still accepted (the serial stands in).
        XCTAssertEqual(NewOwnerKey.acceptedAddress(saved: nil, serial: "SYNTHETIC00000001"), "SYNTHETIC00000001")
    }

    func testPrefRecordsKeepTheTieInAppSettings() throws {
        let storage = MemoryPrefStorage(), records = NewOwnerKey.PrefRecords(Prefs(storage)), key = NewOwnerKey.key(profile)
        XCTAssertNil(records.get(key))
        XCTAssertTrue(NewOwnerKey.recordNew(records, profileId: profile))
        XCTAssertEqual(storage.value("app_settings", key, as: .string), .string(NewOwnerKey.MADE))
        XCTAssertEqual(NewOwnerKey.offerTo(records, profileId: profile, savedMac: nil, address: scanned), .SEND)
        XCTAssertEqual(records.get(key), scanned)
        XCTAssertTrue(try records.write(key, nil))
        XCTAssertNil(records.get(key))
    }

    // F01: addresses match in either byte order (HardwareAddress.matches) until the advertised order is confirmed.
    func testAddressesMatchInEitherByteOrder() {
        let forward = "11:22:33:44:55:66", reversed = "66:55:44:33:22:11", lower = "11:22:33:44:55:66".lowercased()
        XCTAssertTrue(FindNearby.sameAddress(forward, reversed))
        XCTAssertTrue(FindNearby.sameAddress(forward, lower))
        XCTAssertFalse(FindNearby.sameAddress(forward, "11:22:33:44:55:67"))
        XCTAssertFalse(FindNearby.sameAddress("not an address", "NOT AN ADDRESS X"))
        XCTAssertTrue(FindNearby.ordinaryConnect(savedMac: forward, picked: reversed))
        XCTAssertEqual(FindNearby.pick(savedMac: forward, savedSerial: "S", picked: reversed, savedElsewhere: false, confirmed: false), .CONNECT)
        var t = FindNearby.Timeouts()
        t.attempt("p1")
        t.failed("p1", attemptMac: reversed, savedMac: forward, reason: .CONNECT_TIMEOUT, neverConnected: false)
        XCTAssertEqual(t.count("p1"), 1)
        let sheet = FindNearby.sheet([FindNearby.Heard(mac: reversed, rssi: -50, pid: "9999", savedElsewhere: false)],
                                     savedMac: forward, family: "2546")
        XCTAssertEqual(sheet.preselected, reversed)
        XCTAssertEqual(sheet.hidden, 0)
        let tied = forward
        XCTAssertEqual(NewOwnerKey.offer(tied, savedMac: "", address: reversed), .SEND)
        XCTAssertEqual(NewOwnerKey.afterRefusal(tied, address: reversed), NewOwnerKey.OFFERED)
    }

    // F03: a matching serial saves the new address only once the link is ready (its status read arrived), and never
    // when another saved scooter has this address or serial.
    func testFindSavesOnlyWhenReadyAndNotAnotherScooters() {
        let serial = "SYNTHETIC00000001"
        let reply = [UInt8(0)] + Array(serial.utf8)
        func find(statusRead: Bool, otherSaved: Bool) -> FindNearby.Find {
            FindNearby.findOutcome(savedMac: scanned, savedSerial: serial, picked: other, savedElsewhere: false, confirmed: true,
                                   ownerCheck: .passed, serialReply: reply, statusRead: statusRead, otherSaved: otherSaved)
        }
        XCTAssertTrue(find(statusRead: true, otherSaved: false).savesAddress)
        XCTAssertEqual(find(statusRead: false, otherSaved: false).outcome, .MATCH)
        XCTAssertFalse(find(statusRead: false, otherSaved: false).savesAddress)
        XCTAssertEqual(find(statusRead: true, otherSaved: true).outcome, .OTHER_SAVED)
        XCTAssertFalse(find(statusRead: true, otherSaved: true).savesAddress)
    }

    // F06: an oversized input is refused before it is copied; the limit itself still parses.
    func testOversizedInputRefusedFirst() {
        let key = "8812345678AB"
        let atLimit = key + String(repeating: " ", count: OwnerIdentityParser.maxInput - key.utf16.count)
        XCTAssertEqual(try OwnerIdentityParser.parse(atLimit).identity, key)
        XCTAssertThrowsError(try OwnerIdentityParser.parse(atLimit + " ")) {
            XCTAssertEqual($0 as? OwnerIdentityParser.Refusal, .emptyOrTooLarge)
        }
    }

    // Find it nearby's save: record() never replaces a known address; found(at:) does, after the serial check.
    func testFoundReplacesTheSavedAddress() {
        let store = SavedScooterStore(storage: InMemoryScooterListStorage())
        let s = SavedScooter(hardwareAddress: "02:00:00:00:00:09", serial: "N2538000US0000001")
        store.put(s)
        let moved = HardwareAddress(text: "02:00:00:00:00:01")!
        store.record(s.id, address: moved)
        XCTAssertEqual(store.scooter(s.id)?.hardwareAddress, "02:00:00:00:00:09")
        store.found(s.id, at: moved)
        XCTAssertEqual(store.scooter(s.id)?.hardwareAddress, "02:00:00:00:00:01")
    }
}
