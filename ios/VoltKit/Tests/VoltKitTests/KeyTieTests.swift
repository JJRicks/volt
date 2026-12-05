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

    /// #843 r1: an address tie whose recorded identifier is seen advertising another address is another scooter: the
    /// addresses decide whenever both sides have one; the identifier only where the sighting has no address.
    func testAConflictingAddressIsElsewhereEvenUnderTheTiedIdentifier() {
        let conflicting = KeyTie.Seen(advertised: otherMac, peripheral: id)
        XCTAssertFalse(KeyTie.matches(mac, conflicting, tiedPeripheral: id.uuidString))
        XCTAssertTrue(KeyTie.elsewhere(record: mac, conflicting, tiedPeripheral: id.uuidString))
        XCTAssertEqual(KeyTie.offerAddress(record: mac, conflicting, tiedPeripheral: id.uuidString), otherMac)
        XCTAssertEqual(NewOwnerKey.offer(mac, savedMac: nil, address: otherMac), .ELSEWHERE, "nothing goes to it")
        // The saved profile's own address for this identifier conflicts too: still elsewhere.
        XCTAssertTrue(KeyTie.elsewhere(record: mac, KeyTie.Seen(advertised: nil, peripheral: id, savedPeripheral: id, savedAddress: otherMac),
                                       tiedPeripheral: id.uuidString))
        // The address-less rescan of the tied scooter still matches (F03).
        XCTAssertTrue(KeyTie.matches(mac, KeyTie.Seen(advertised: nil, peripheral: id), tiedPeripheral: id.uuidString))
        XCTAssertFalse(KeyTie.elsewhere(record: mac, KeyTie.Seen(advertised: nil, peripheral: id), tiedPeripheral: id.uuidString))
    }

    /// #843 r1 P3: a "peripheral I" tie and the same scooter under a new identifier J, advertising the address its
    /// profile saved with I: the same scooter. Another address, or a profile that never saved I, isn't.
    func testAnIdentifierTieFollowsTheScooterToANewIdentifierByItsSavedAddress() {
        let renamed = KeyTie.Seen(advertised: mac, peripheral: otherID, savedPeripheral: id, savedAddress: mac)
        XCTAssertTrue(KeyTie.matches(byID, renamed, tiedPeripheral: nil))
        XCTAssertEqual(KeyTie.offerAddress(record: byID, renamed, tiedPeripheral: nil), byID)
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: otherMac, peripheral: otherID, savedPeripheral: id, savedAddress: mac),
                                      tiedPeripheral: nil))
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: mac, peripheral: otherID, savedPeripheral: otherID, savedAddress: mac),
                                      tiedPeripheral: nil))
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: nil, peripheral: otherID, savedPeripheral: id, savedAddress: mac),
                                      tiedPeripheral: nil), "no address advertised: a new identifier proves nothing")
        XCTAssertEqual(KeyTie.identifier(byID), id.uuidString)
        XCTAssertEqual(KeyTie.identifier(byID.uppercased()), id.uuidString.uppercased())
        XCTAssertNil(KeyTie.identifier(mac))
        XCTAssertNil(KeyTie.identifier(NewOwnerKey.peripheralAddress("")))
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

    /// #843 r2: a "peripheral I" tie and its identifier advertising another address than the one known for I (kept
    /// beside the tie, or the profile's while it still holds I) is another scooter; no address known, or the same one,
    /// still matches.
    func testAnIdentifierTieRefusesItsIdentifierAdvertisingAnotherAddress() {
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: otherMac, peripheral: id), tiedPeripheral: id.uuidString, tiedAddress: mac))
        XCTAssertTrue(KeyTie.elsewhere(record: byID, KeyTie.Seen(advertised: otherMac, peripheral: id, savedPeripheral: id, savedAddress: mac),
                                       tiedPeripheral: nil))
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: mac, peripheral: id), tiedPeripheral: id.uuidString, tiedAddress: mac))
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: otherMac, peripheral: id), tiedPeripheral: nil), "nothing known: F02")
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: nil, peripheral: id), tiedPeripheral: id.uuidString, tiedAddress: mac))
    }

    /// #843 r2: the I→J rule reads the address kept beside the tie, not the profile, which Add and setup's reuse rewrite
    /// to the new sighting first: a stranger J saved into the profile with its own address never matches.
    func testTheNewIdentifierRuleReadsTheAddressKeptBesideTheTie() {
        let rewritten = KeyTie.Seen(advertised: otherMac, peripheral: otherID, savedPeripheral: otherID, savedAddress: otherMac)
        XCTAssertTrue(KeyTie.elsewhere(record: byID, rewritten, tiedPeripheral: id.uuidString, tiedAddress: mac))
        let renamed = KeyTie.Seen(advertised: mac, peripheral: otherID, savedPeripheral: otherID, savedAddress: mac)
        XCTAssertTrue(KeyTie.matches(byID, renamed, tiedPeripheral: id.uuidString, tiedAddress: mac), "the same scooter, new identifier")
        XCTAssertFalse(KeyTie.matches(byID, renamed, tiedPeripheral: id.uuidString, tiedAddress: nil), "nothing known for I")
    }

    /// #869 r1: the stores are written only for the tied scooter, so after a "peripheral I" tie follows it to J (J and
    /// its address A kept beside the tie), J is the tie's scooter as much as I: J seen again matches, with A or with no
    /// address (a relaunch reconnect), and I or J advertising another address is refused.
    func testAnIdentifierTieKeepsItsScooterAfterFollowingItToANewIdentifier() {
        let third = UUID()
        let j = otherID.uuidString
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: mac, peripheral: otherID), tiedPeripheral: j, tiedAddress: mac))
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: nil, peripheral: otherID), tiedPeripheral: j, tiedAddress: mac))
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: otherMac, peripheral: otherID), tiedPeripheral: j, tiedAddress: mac))
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: otherMac, peripheral: id), tiedPeripheral: j, tiedAddress: mac),
                       "I advertising another address is still another scooter")
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: nil, peripheral: id), tiedPeripheral: j, tiedAddress: mac))
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: mac, peripheral: third), tiedPeripheral: j, tiedAddress: mac),
                      "yet another identifier advertising the known address")
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: otherMac, peripheral: third), tiedPeripheral: j, tiedAddress: mac))
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: nil, peripheral: third), tiedPeripheral: j, tiedAddress: mac))
        // The profile saved J with its address (Add's rewrite) and nothing kept beside the tie's address: J's address is
        // known through the profile, so J advertising another address is refused.
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: otherMac, peripheral: otherID, savedPeripheral: otherID, savedAddress: mac),
                                      tiedPeripheral: j))
    }

    /// #869 r1, as the connection writes the stores: the tie matches J by I's address, J moves beside the tie with it,
    /// and then a second J connection still matches while I advertising B is refused.
    func testTheStoresAfterTheMoveKeepTheTiedScooter() {
        let defaults = UserDefaults(suiteName: "KeyTieTests-\(UUID().uuidString)")!
        KeyTie.setTiedPeripheral(defaults: defaults, "p", id, address: mac)
        func matches(_ seen: KeyTie.Seen) -> Bool {
            KeyTie.matches(byID, seen, tiedPeripheral: KeyTie.tiedPeripheral(defaults: defaults, "p"),
                           tiedAddress: KeyTie.tiedAddress(defaults: defaults, "p"))
        }
        let moved = KeyTie.Seen(advertised: mac, peripheral: otherID)
        XCTAssertTrue(matches(moved))
        KeyTie.setTiedPeripheral(defaults: defaults, "p", otherID, address: mac) // ScooterConnection.madeKeyRefusal
        XCTAssertEqual(KeyTie.tiedAddress(defaults: defaults, "p"), mac)
        XCTAssertTrue(matches(moved), "a second J connection")
        XCTAssertTrue(matches(KeyTie.Seen(advertised: nil, peripheral: otherID)), "J reconnecting with no address heard")
        KeyTie.setTiedPeripheral(defaults: defaults, "p", otherID) // that reconnect keeps J's address
        XCTAssertFalse(matches(KeyTie.Seen(advertised: otherMac, peripheral: id)), "I advertising B after the move")
        XCTAssertTrue(KeyTie.elsewhere(record: byID, KeyTie.Seen(advertised: otherMac, peripheral: id),
                                       tiedPeripheral: KeyTie.tiedPeripheral(defaults: defaults, "p"),
                                       tiedAddress: KeyTie.tiedAddress(defaults: defaults, "p")))
    }

    /// Forget and a confirmed release: both stores lose the profile's entries, and only that profile's.
    func testForgetClearsBothStoresForTheProfile() {
        let defaults = UserDefaults(suiteName: "KeyTieTests-\(UUID().uuidString)")!
        KeyTie.setTiedPeripheral(defaults: defaults, "p", id, address: mac)
        KeyTie.setTiedPeripheral(defaults: defaults, "q", otherID, address: otherMac)
        KeyTie.forget(defaults: defaults, "p")
        XCTAssertNil(KeyTie.tiedPeripheral(defaults: defaults, "p"))
        XCTAssertNil(KeyTie.tiedAddress(defaults: defaults, "p"))
        XCTAssertEqual(KeyTie.tiedPeripheral(defaults: defaults, "q"), otherID.uuidString)
        XCTAssertEqual(KeyTie.tiedAddress(defaults: defaults, "q"), otherMac)
        KeyTie.forget(defaults: defaults, "q")
        XCTAssertNil(defaults.object(forKey: KeyTie.PERIPHERALS))
        XCTAssertNil(defaults.object(forKey: KeyTie.ADDRESSES))
    }

    /// #909 r1: a profile with no identifier lends its address to nothing. A restore drops the identifier whenever the
    /// backup's address differs from this phone's and keeps this phone's tie, so that address may be another scooter's.
    /// What follows a tie is the address kept beside it.
    func testAProfileWithNoIdentifierLendsNothing() {
        let x = UUID(), y = UUID(), k = UUID()
        let yMac = "02:00:00:00:00:41", aMac = "02:00:00:00:00:42"
        // Opus's trace: Y refused, then a "peripheral X" tie heard no address (X kept, no address); a Y-era backup
        // restored the profile with Y's address. Y in range is not the tied scooter.
        let tieX = NewOwnerKey.peripheralAddress(x.uuidString)
        XCTAssertTrue(KeyTie.elsewhere(record: tieX, KeyTie.Seen(advertised: yMac, peripheral: y, savedPeripheral: nil, savedAddress: yMac),
                                       tiedPeripheral: x.uuidString, tiedAddress: nil))
        // Terra's trace: B under I may hold the key (I kept, no address); an older backup restored A's address. A in range
        // is not the tied scooter.
        XCTAssertTrue(KeyTie.elsewhere(record: byID, KeyTie.Seen(advertised: aMac, peripheral: k, savedPeripheral: nil, savedAddress: aMac),
                                       tiedPeripheral: id.uuidString, tiedAddress: nil))
        // Nothing kept at all: still nothing lent (main's rule).
        XCTAssertFalse(KeyTie.matches(byID, KeyTie.Seen(advertised: aMac, peripheral: k, savedPeripheral: nil, savedAddress: aMac),
                                      tiedPeripheral: nil))
        // The address kept beside the tie follows it to a new identifier, whatever the restored profile says.
        XCTAssertTrue(KeyTie.matches(byID, KeyTie.Seen(advertised: mac, peripheral: k, savedPeripheral: nil, savedAddress: aMac),
                                     tiedPeripheral: id.uuidString, tiedAddress: mac))
    }

    func testTheAddressKeptBesideTheIdentifier() {
        let defaults = UserDefaults(suiteName: "KeyTieTests-\(UUID().uuidString)")!
        KeyTie.setTiedPeripheral(defaults: defaults, "p", id)
        XCTAssertNil(KeyTie.tiedAddress(defaults: defaults, "p"))
        KeyTie.setTiedPeripheral(defaults: defaults, "p", id, address: mac)
        XCTAssertEqual(KeyTie.tiedAddress(defaults: defaults, "p"), mac)
        KeyTie.setTiedPeripheral(defaults: defaults, "p", id)
        XCTAssertEqual(KeyTie.tiedAddress(defaults: defaults, "p"), mac, "none heard: the same identifier keeps it")
        KeyTie.setTiedPeripheral(defaults: defaults, "p", otherID)
        XCTAssertNil(KeyTie.tiedAddress(defaults: defaults, "p"), "a new identifier drops the old one's address")
        KeyTie.setTiedPeripheral(defaults: defaults, "p", otherID, address: otherMac)
        KeyTie.setTiedPeripheral(defaults: defaults, "p", nil)
        XCTAssertNil(defaults.object(forKey: KeyTie.PERIPHERALS))
        XCTAssertNil(defaults.object(forKey: KeyTie.ADDRESSES))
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
