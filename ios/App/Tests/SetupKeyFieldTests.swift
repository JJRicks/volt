import SwiftUI
import UIKit
import XCTest
@testable import Volt
import VoltKit

/// The key step's field (SetupKeyField) keystroke by keystroke, through its own delegate: a typed character that isn't
/// hex shows "Only 0–9 and A–F." and the field takes typing again (the owner's hardware test, Dec 4). Keys are made up.
@MainActor
final class SetupKeyFieldTests: XCTestCase {
    private let key = "860012345678"
    private var text = ""
    private var focused = false
    private var hexRefused = false
    private var field = UITextField()
    private var coordinator: SetupKeyField.Coordinator!

    override func setUp() {
        super.setUp()
        text = ""; focused = false; hexRefused = false
        field = UITextField()
        let view = SetupKeyField(text: Binding(get: { self.text }, set: { self.text = $0 }),
                                 focused: Binding(get: { self.focused }, set: { self.focused = $0 }),
                                 hexRefused: Binding(get: { self.hexRefused }, set: { self.hexRefused = $0 }),
                                 label: "", value: "")
        coordinator = view.makeCoordinator()
        field.delegate = coordinator
    }

    /// One keystroke (or paste) at the end, as UIKit sends it: the delegate first, then the change if it was allowed.
    private func type(_ s: String) {
        let old = field.text ?? ""
        guard coordinator.textField(field, shouldChangeCharactersIn: NSRange(location: old.utf16.count, length: 0),
                                    replacementString: s) else { return }
        field.text = old + s
        coordinator.edited(field)
    }

    private func deleteBackward() {
        let old = field.text ?? ""
        guard !old.isEmpty else { return }
        let range = NSRange(location: old.utf16.count - 1, length: 1)
        guard coordinator.textField(field, shouldChangeCharactersIn: range, replacementString: "") else { return }
        field.text = String(old.dropLast())
        coordinator.edited(field)
    }

    private var status: SetupFlow.Status { hexRefused ? .hexOnly : SetupFlow.identity(text).status }

    func testAWrongLetterShowsTheErrorAndTypingGoesOn() {
        type("8"); type("6")
        type("G")
        XCTAssertEqual(text, "86", "the boxes still show 86")
        XCTAssertEqual(field.text, "86")
        XCTAssertEqual(status, .hexOnly, "Only 0–9 and A–F.")
        XCTAssertEqual(SetupIdentityView.status(status)?.text, SetupText.hexOnly)
        XCTAssertEqual(SetupFlow.identity(text).display, "86")
        for c in "0012345678" { type(String(c)) }
        XCTAssertEqual(text, key)
        XCTAssertEqual(status, .none, "the error goes with the next key typed")
        XCTAssertEqual(SetupFlow.identity(text).key, key, "Save and continue is on")
        type("0")
        XCTAssertEqual(text, key, "a thirteenth digit is refused")
        XCTAssertEqual(status, .none, "without the error")
    }

    func testSeveralWrongLettersInARowLeaveTheKeyAsTyped() {
        for c in "86GHO0" { type(String(c)) }
        XCTAssertEqual(text, "860")
        XCTAssertEqual(status, .none)
        type("Z")
        XCTAssertEqual(status, .hexOnly)
        deleteBackward()
        XCTAssertEqual(text, "86", "a deletion is taken")
        XCTAssertEqual(status, .none)
    }

    func testAPasteGoesInAndOneDeletionClearsTextTheBoxesCantShow() {
        type("{\"identity\": \"" + key + "\", \"role\": 1}")
        XCTAssertEqual(status, .backupShared, "a shared rider's backup line, as on Android")
        XCTAssertEqual(SetupFlow.identity(text).key, key)
        deleteBackward()
        XCTAssertEqual(text, "", "the rest goes: the boxes can't show it")
        XCTAssertEqual(field.text, "")
        type("86 not a key")
        XCTAssertEqual(status, .hexOnly, "pasted text that isn't a key")
        deleteBackward()
        XCTAssertEqual(text, "")
        XCTAssertEqual(status, .none)
    }

    /// #823 r1 F03: select all, then paste the same text less one character: a paste, taken whole, never a Backspace
    /// that clears.
    func testSelectAllAndPasteIsNeverReadAsBackspace() {
        let backup = "{\"identity\": \"" + key + "\", \"role\": 1}"
        type(backup)
        let shorter = String(backup.dropLast())
        let all = NSRange(location: 0, length: backup.utf16.count)
        XCTAssertTrue(coordinator.textField(field, shouldChangeCharactersIn: all, replacementString: shorter))
        field.text = shorter
        coordinator.edited(field)
        XCTAssertEqual(text, shorter, "taken as pasted, not cleared")
    }

    func testFocusFollowsTheField() {
        coordinator.textFieldDidBeginEditing(field)
        XCTAssertTrue(focused)
        coordinator.textFieldDidEndEditing(field)
        XCTAssertFalse(focused)
    }
}
