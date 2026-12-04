// KeyTie: one identity check for a key's tie (#831 r2): a scooter matches its tie by address or by this phone's
// identifier, old one-form records still read, and a different peripheral with no address never matches.
// Addresses and identifiers are made up.
import XCTest
@testable import VoltKit

final class KeyTieTests: XCTestCase {
    let mac = "02:00:00:00:00:01", otherMac = "02:00:00:00:00:02"
    let id = UUID(), otherID = UUID()
    var byID: String { NewOwnerKey.peripheralAddress(id.uuidString) }

    func testTheSameScooterSeenEitherWay() {
        // Tied by address, seen by address (either case).
        XCTAssertTrue(KeyTie.matches(mac, KeyTie.Seen(advertised: mac.lowercased(), peripheral: id), tiedPeripheral: nil))
        // F02: tied by identifier ("peripheral <id>"), then its address is learned and advertised.
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: mac, peripheral: id), tiedPeripheral: nil))
        // F03: tied by address, then a rescan hears no address: the identifier kept beside the tie.
        XCTAssertTrue(KeyTie.matches(mac, KeyTie.Seen(advertised: nil, peripheral: id), tiedPeripheral: id.uuidString))
        // An old record (address only, nothing kept beside it): the saved profile's address for its own identifier.
        XCTAssertTrue(KeyTie.matches(mac, KeyTie.Seen(advertised: nil, peripheral: id, savedPeripheral: id, savedAddress: mac),
                                     tiedPeripheral: nil))
    }

    func testAnotherScooterNeverMatches() {
        // A different peripheral with no address: no form of it is the tie's.
        let other = KeyTie.Seen(advertised: nil, peripheral: otherID, savedPeripheral: id, savedAddress: mac)
        XCTAssertNil(other.address, "the saved address belongs to the saved identifier only")
        XCTAssertFalse(KeyTie.matches(mac, other, tiedPeripheral: id.uuidString))
        XCTAssertTrue(KeyTie.elsewhere(record: mac, other, tiedPeripheral: id.uuidString))
        // Another address, another identifier.
        XCTAssertFalse(KeyTie.matches(mac, KeyTie.Seen(advertised: otherMac, peripheral: otherID), tiedPeripheral: id.uuidString))
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: mac, peripheral: otherID), tiedPeripheral: nil))
        // No tie: nothing to match, and never "elsewhere".
        XCTAssertFalse(KeyTie.matches("", KeyTie.Seen(advertised: mac, peripheral: id), tiedPeripheral: nil))
        XCTAssertFalse(KeyTie.elsewhere(record: NewOwnerKey.MADE, KeyTie.Seen(advertised: mac, peripheral: id), tiedPeripheral: nil))
        XCTAssertFalse(KeyTie.elsewhere(record: NewOwnerKey.OFFERED, KeyTie.Seen(advertised: mac, peripheral: id), tiedPeripheral: nil))
    }

    /// The address handed to NewOwnerKey.offerTo and refusedBy (Android's string rules): the tie itself for the same
    /// scooter, so they see it as the tied one; else the sighting's own form, and an untied record ties to that.
    func testTheOfferAddressKeepsTheRecordsOneForm() {
        let seenNoAddress = KeyTie.Seen(advertised: nil, peripheral: id)
        XCTAssertEqual(KeyTie.offerAddress(record: mac, seenNoAddress, tiedPeripheral: id.uuidString), mac)
        XCTAssertEqual(NewOwnerKey.offer(mac, savedMac: nil, address: KeyTie.offerAddress(record: mac, seenNoAddress,
                                                                                         tiedPeripheral: id.uuidString)), .SEND)
        XCTAssertEqual(NewOwnerKey.afterRefusal(mac, address: KeyTie.offerAddress(record: mac, seenNoAddress,
                                                                                  tiedPeripheral: id.uuidString)),
                       NewOwnerKey.OFFERED, "a refusal from the same scooter unties it")
        XCTAssertEqual(KeyTie.offerAddress(record: byID, KeyTie.Seen(advertised: mac, peripheral: id), tiedPeripheral: nil), byID)
        // Untied or never offered: the sighting's own form, address first.
        XCTAssertEqual(KeyTie.offerAddress(record: NewOwnerKey.MADE, KeyTie.Seen(advertised: mac, peripheral: id), tiedPeripheral: nil), mac)
        XCTAssertEqual(KeyTie.offerAddress(record: NewOwnerKey.OFFERED, seenNoAddress, tiedPeripheral: nil), byID)
        // Another scooter: its own form, which offer() then refuses as ELSEWHERE.
        let other = KeyTie.Seen(advertised: nil, peripheral: otherID)
        XCTAssertEqual(NewOwnerKey.offer(mac, savedMac: nil, address: KeyTie.offerAddress(record: mac, other, tiedPeripheral: id.uuidString)),
                       .ELSEWHERE)
    }

    func testTheIdentifierStore() {
        let defaults = UserDefaults(suiteName: "KeyTieTests-\(UUID().uuidString)")!
        XCTAssertNil(KeyTie.tiedPeripheral(defaults: defaults, "p"))
        KeyTie.setTiedPeripheral(defaults: defaults, "p", id)
        XCTAssertEqual(KeyTie.tiedPeripheral(defaults: defaults, "p"), id.uuidString)
        KeyTie.setTiedPeripheral(defaults: defaults, "p", nil)
        XCTAssertNil(defaults.object(forKey: KeyTie.PERIPHERALS))
    }
}
