import XCTest
@testable import VoltKit

/// The setup screens' decisions (SetupFlow), against OnboardingScreen.java's: enterIdentity's update(), the QR code's
/// text through the same step, the connect checklist, and when the made-key popup is due. Keys are made up.
final class SetupFlowTests: XCTestCase {
    let key = "860012345678"

    func testPathsInTheIPhonesOrder() {
        XCTAssertEqual(SetupFlow.paths(), [.qr, .newKey, .restore, .ownerFile, .identity])
        XCTAssertEqual(SetupFlow.Path.ownerFile.rawValue, "backup", "Android's BACKUP path value")
        XCTAssertEqual(SetupFlow.Path.newKey.rawValue, "new_key", "Android's onboarding path value")
        XCTAssertEqual(SetupFlow.Path.identity.rawValue, "identity")
    }

    // enterIdentity's update(): Save once parsed; a backup's text says so; else "Only 0–9 and A–F" unless still typing.
    func testIdentityStepAsAndroidsUpdate() {
        let empty = SetupFlow.identity("")
        XCTAssertNil(empty.key); XCTAssertEqual(empty.status, .none); XCTAssertFalse(empty.invalid)
        let typing = SetupFlow.identity("8600 12")
        XCTAssertNil(typing.key); XCTAssertEqual(typing.status, .none); XCTAssertEqual(typing.display, "860012")
        for spaced in ["8600 1234 5678", "86:00:12:34:56:78", "86-00-12-34-56-78", " 860012345678 ", "860012345678".lowercased()] {
            let s = SetupFlow.identity(spaced)
            XCTAssertEqual(s.key, key, spaced); XCTAssertEqual(s.status, .none, spaced); XCTAssertEqual(s.display, key)
        }
        let wrong = SetupFlow.identity("8600 12G4")
        XCTAssertNil(wrong.key); XCTAssertEqual(wrong.status, .hexOnly); XCTAssertTrue(wrong.invalid)
        let tooLong = SetupFlow.identity("8600123456789")
        XCTAssertNil(tooLong.key); XCTAssertEqual(tooLong.status, .hexOnly)
        let backup = SetupFlow.identity("{\"identity\": \"" + key + "\", \"role\": 0}")
        XCTAssertEqual(backup.key, key); XCTAssertEqual(backup.status, .backupOwner); XCTAssertEqual(backup.display, key)
        XCTAssertEqual(backup.role, 0)
        // A shared rider's key: taken as Android takes it (OnboardingScreen's identity step), with role 1 and its words.
        let shared = SetupFlow.identity("{\"identity\": \"" + key + "\", \"role\": 1}")
        XCTAssertEqual(shared.key, key); XCTAssertEqual(shared.status, .backupShared); XCTAssertEqual(shared.role, 1)
        // Typed or pasted hex, and a backup line without a role, are the owner's (Android: optInt("role", 0)).
        XCTAssertEqual(SetupFlow.identity("8600 1234 5678").role, 0)
        XCTAssertEqual(SetupFlow.identity("{\"identity\": \"" + key + "\"}").role, 0)
        // Each identity case agrees with OwnerIdentityParser.identityStep, which the Java parity covers.
        for raw in ["", "86", "8600 1234 5678", "zz", "{\"identity\": \"" + key + "\"}", "{\"identity\": \"" + key + "\", \"role\": 1}"] {
            let step = OwnerIdentityParser.identityStep(raw), s = SetupFlow.identity(raw)
            XCTAssertEqual(s.display, step.display); XCTAssertEqual(s.invalid, step.invalid)
            XCTAssertEqual(s.key != nil, step.parsed != nil); XCTAssertEqual(s.role, step.parsed?.role ?? 0)
        }
    }

    // A QR code's text goes through the identity step exactly as typed or pasted text.
    func testQRTextUsesTheIdentityStep() {
        XCTAssertEqual(SetupFlow.qrText("8600 1234 5678"), "8600 1234 5678")
        XCTAssertEqual(SetupFlow.qrText("{\"identity\": \"" + key + "\"}").map { SetupFlow.identity($0).key }, key)
        XCTAssertNil(SetupFlow.qrText("https://example.com/not-a-key"))
        XCTAssertNil(SetupFlow.qrText("8600"))
        XCTAssertNil(SetupFlow.qrText(String(repeating: " ", count: OwnerIdentityParser.maxInput) + key))
    }

    func testChecklistRows() {
        XCTAssertEqual(SetupFlow.rows(.looking), [.inProgress, .notYet, .notYet, .notYet])
        XCTAssertEqual(SetupFlow.rows(.connecting), [.done, .inProgress, .notYet, .notYet])
        XCTAssertEqual(SetupFlow.rows(.checking), [.done, .done, .inProgress, .notYet])
        XCTAssertEqual(SetupFlow.rows(.opening), [.done, .done, .done, .inProgress])
        XCTAssertEqual(SetupFlow.rows(.ready), [.done, .done, .done, .done])
    }

    // MadeKeyPrompt.due on the iPhone: a made key's record, a serial saved (the scooter accepted it), not shown yet.
    func testMadeKeyPopupDueOnlyAfterTheScooterAccepted() {
        let id = "p1", mac = "02:00:00:00:00:01", serial = "N2538000US0000001"
        XCTAssertTrue(SetupFlow.madeKeyDue(record: mac, profileId: id, key: key, savedAddress: mac, serial: serial, shownFor: nil))
        // Add saved the scan's address, but no owner check passed yet: not due.
        XCTAssertFalse(SetupFlow.madeKeyDue(record: mac, profileId: id, key: key, savedAddress: mac, serial: nil, shownFor: nil))
        XCTAssertFalse(SetupFlow.madeKeyDue(record: NewOwnerKey.MADE, profileId: id, key: key, savedAddress: mac, serial: "", shownFor: nil))
        // Accepted with no advertised address: still due.
        XCTAssertTrue(SetupFlow.madeKeyDue(record: NewOwnerKey.OFFERED, profileId: id, key: key, savedAddress: nil, serial: serial, shownFor: nil))
        // Not a made key, or shown already for this scooter.
        XCTAssertFalse(SetupFlow.madeKeyDue(record: nil, profileId: id, key: key, savedAddress: mac, serial: serial, shownFor: nil))
        XCTAssertFalse(SetupFlow.madeKeyDue(record: mac, profileId: id, key: key, savedAddress: mac, serial: serial, shownFor: id))
        XCTAssertTrue(SetupFlow.madeKeyDue(record: mac, profileId: id, key: key, savedAddress: mac, serial: serial, shownFor: "p0"))
        XCTAssertFalse(SetupFlow.madeKeyDue(record: mac, profileId: id, key: "not a key", savedAddress: mac, serial: serial, shownFor: nil))
    }

    // Option C: Continue needs "Scooter isn't in the NAVEE app"; the parked tick never gates (NewKeyGate).
    func testOptionCGate() {
        XCTAssertFalse(NewKeyGate.continueEnabled(storeReady: true, notInNaveeTicked: false))
        XCTAssertTrue(NewKeyGate.continueEnabled(storeReady: true, notInNaveeTicked: true))
        let made = NewOwnerKey.generate()
        XCTAssertEqual(made.count, 12); XCTAssertTrue(made.hasPrefix("88"))
        XCTAssertEqual(SetupFlow.identity(made).key, made, "a made key is one the identity step takes")
    }
}
