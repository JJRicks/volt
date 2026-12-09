import XCTest
@testable import VoltKit

/// The setup screens' decisions (SetupFlow), against OnboardingScreen.java's: enterIdentity's update(), the QR code's
/// text through the same step, the connect checklist, and when the made-key popup is due. Keys are made up.
final class SetupFlowTests: XCTestCase {
    let key = "860012345678"

    func testPathsAreSetupWaysRouteWords() {
        // Every route the iPhone's ways page lists is a path, by SetupWays' word (#994).
        XCTAssertEqual(Set(SetupFlow.Path.allCases.map(\.rawValue)), Set(SetupWays.offered(.IPHONE)))
        XCTAssertEqual(SetupFlow.Path.account.rawValue, SetupWays.ACCOUNT)
        XCTAssertEqual(SetupFlow.Path.qr.rawValue, SetupWays.QR)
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

    // iPhone only: a typed character that would spoil a key being typed is put back, with "Only 0–9 and A–F." for one
    // that isn't hex; the next key typed is taken (the owner's hardware test: the field seemed stuck after the error).
    func testATypedCharacterThatIsntHexIsPutBack() {
        // As the field reports them: a key typed at the end, one put in at a place, a deletion, a paste over a range.
        func type(_ old: String, _ c: String) -> SetupFlow.Edit {
            SetupFlow.edit(old, offset: old.utf16.count, length: 0, replacement: c)
        }
        func backspace(_ old: String) -> SetupFlow.Edit { SetupFlow.edit(old, offset: old.utf16.count - 1, length: 1, replacement: "") }
        XCTAssertEqual(type("86", "G"), .refuse(hexOnly: true))
        XCTAssertEqual(type("", "O"), .refuse(hexOnly: true))
        XCTAssertEqual(SetupFlow.edit("8600 12", offset: 6, length: 0, replacement: "Z"), .refuse(hexOnly: true), "in the middle too")
        XCTAssertEqual(type("86", "0"), .take)
        XCTAssertEqual(type("86", " "), .take, "a separator")
        XCTAssertEqual(type("86", "a"), .take, "lower-case hex")
        XCTAssertEqual(type(key, "9"), .refuse(hexOnly: false), "a thirteenth digit, silently")
        XCTAssertEqual(backspace("86"), .take, "a deletion")
        // A paste (more than one character) goes in as on Android: a backup's text, or anything else.
        let backup = "{\"identity\": \"" + key + "\", \"role\": 1}"
        XCTAssertEqual(type("", backup), .take)
        XCTAssertEqual(type("86", " not a key"), .take)
        // Text the boxes don't show as typed: one Backspace clears it, since the rider can't see what is left.
        XCTAssertEqual(backspace("86 not a key"), .clear)
        XCTAssertEqual(backspace(backup), .clear)
        XCTAssertEqual(type("86 not a key", "z"), .take, "typing on after a paste")
        // #823 r1 F03: select all and paste the same text less one character is a paste, never a Backspace.
        let shorter = String(backup.dropLast())
        XCTAssertEqual(SetupFlow.edit(backup, offset: 0, length: backup.utf16.count, replacement: shorter), .take)
        XCTAssertEqual(SetupFlow.edit("86 not a key", offset: 0, length: 12, replacement: "86 not a ke"), .take)
        // A range past the text (never from UIKit) changes nothing in the rule.
        XCTAssertEqual(SetupFlow.edit("86", offset: 5, length: 1, replacement: ""), .take)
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
