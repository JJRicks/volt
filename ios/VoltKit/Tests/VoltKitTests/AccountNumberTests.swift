// Android's tests/AccountNumberTest.java, ported case for case: the number a key from the NAVEE app carries, none for a
// made key, a shared scooter or a key no account sent, the iPhone's number-to-key rule (AccountNumberKey) run backwards
// so a shown number always turns back into the same key, and the number kept out of every text form. Synthetic keys and
// numbers only. The source checks (no log, report or store; only My scooters reads it) read the iPhone's own files.
import Foundation
import XCTest
@testable import VoltKit

final class AccountNumberTests: XCTestCase {
    /// Keys starting 88: the other ten hex digits read as decimal, any case.
    func testDerivation() {
        XCTAssertEqual(digits("88003B9ACA00"), "1000000000", "the brief's example: 88003B9ACA00 is 1000000000")
        XCTAssertEqual(digits("88003b9aca00"), "1000000000", "lower-case hex reads the same")
        XCTAssertEqual(digits("880000BC614E"), "12345678", "docs/iphone-account-number.md's example, backwards")
        XCTAssertEqual(digits("880000000001"), "1", "the smallest account number")
        XCTAssertEqual(digits("880005E30A78"), "98765432", "an ordinary 8-digit number")
        XCTAssertEqual(digits("88E8D4A50FFF"), "999999999999", "the largest number shown: 12 digits")
    }

    /// No number: not twelve hex digits, a top byte other than 88, 88 and zeros, or 13 digits and more.
    func testNotAccountKeys() {
        let keys: [String?] = [nil, "", "88", "8800000000", "88003B9ACA0", "88003B9ACA000", "88003B9ACA0G", "88:00:3B:9A:CA:00",
                               " 88003B9ACA00", "88003B9ACA00 ", "+88003B9ACA0", "880000000000", "88E8D4A51000", "88FFFFFFFFFF",
                               "000000000000", "003B9ACA0000", "873B9ACA0000", "893B9ACA0000", "FF003B9ACA00", "08003B9ACA00", "800000000001",
                               // iPhone: other scripts' digits and letters never read as hex.
                               "88003B9ACA0\u{FF10}", "\u{FF18}8003B9ACA00", "88003B9ACA0\u{0660}"]
        for key in keys { XCTAssertNil(AccountNumber.of(key), "no account number for \(String(describing: key))") }
        XCTAssertEqual(AccountNumber.NAVEE_ID_FLOOR, 1_000_000_000_000, "the 13-digit floor")
        XCTAssertEqual(AccountNumber.NAVEE_ID_FLOOR, AccountNumberKey.naveeIDFloor, "the floor is the account number route's")
    }

    /// Every number shown, made into a key by the account number route (AccountNumberKey, NAVEE's rule), gives back the
    /// same key; and every number from 1 to 10^12 - 1 shows from its key.
    func testRoundTrip() {
        var random = SeededRandom(seed: 20261208)
        let edges: [UInt64] = [1, 2, 255, 256, 65535, 12345678, 99999999, 100000000, 4294967295, 4294967296, 999999999999]
        for n in edges {
            XCTAssertEqual(digits(AccountNumberKey.key(number: n)), String(n), "number to key and back: \(n)")
            XCTAssertEqual(AccountNumberKey.key(String(n)).key, AccountNumberKey.key(number: n), "the typed route makes the same key: \(n)")
        }
        for _ in 0..<20000 {
            let n = 1 + random.next() % (AccountNumber.NAVEE_ID_FLOOR - 1)
            XCTAssertEqual(digits(AccountNumberKey.key(number: n)), String(n), "number to key and back: \(n)")
            let low = random.next() & 0xFF_FFFF_FFFF
            let hex = String(low, radix: 16, uppercase: true)
            let key = "88" + String(repeating: "0", count: 10 - hex.count) + hex
            if let shown = AccountNumber.of(key) {
                XCTAssertEqual(AccountNumberKey.key(shown.digits).key, key, "key to number and back, through the typed route: \(key)")
            } else {
                XCTAssertTrue(low == 0 || low >= AccountNumber.NAVEE_ID_FLOOR, "only zero and 13 digits hide: \(key)")
                XCTAssertNotEqual(AccountNumberKey.key(String(low)).key, key, "no typed number gives back a hidden key: \(key)")
            }
        }
    }

    /// A key Volt made never shows a number, by its route word or by its record alone.
    func testMadeKeys() {
        var random = SeededRandom(seed: 42)
        let records = [NewOwnerKey.MADE, NewOwnerKey.OFFERED, "C0:FF:EE:12:34:56"]
        for _ in 0..<500 {
            let key = NewOwnerKey.generate(using: &random)
            XCTAssertNil(AccountNumber.of(key, role: 0, keyRoute: KeyRoute.MADE, madeRecord: nil), "a made key (route word) has no account number")
            for record in records {
                XCTAssertNil(AccountNumber.of(key, role: 0, keyRoute: "", madeRecord: record), "a made key (record only): \(record)")
                XCTAssertNil(AccountNumber.of(key, role: 0, keyRoute: KeyRoute.MADE, madeRecord: record), "a made key (both)")
                XCTAssertNil(AccountNumber.of(key, role: 0, keyRoute: KeyRoute.TYPED, madeRecord: record), "a record marks a made key whatever the word")
            }
        }
        XCTAssertNil(AccountNumber.of("88003B9ACA00", role: 0, keyRoute: KeyRoute.MADE, madeRecord: nil), "an account-shaped made key shows nothing")
    }

    /// Captured, typed, picked from a file, restored, saved before routes or from the account number route: it shows.
    func testOtherRoutes() {
        var words: [String?] = KeyRoute.ROUTES.filter { $0 != KeyRoute.MADE }
        words += ["", nil, "account_id", "a_newer_route"]
        for word in words {
            let shown = AccountNumber.of("88003B9ACA00", role: 0, keyRoute: word, madeRecord: nil)
            XCTAssertEqual(shown?.digits, "1000000000", "a key from the NAVEE app shows its number: \(String(describing: word))")
            XCTAssertTrue(AccountNumber.of("000000000000", role: 0, keyRoute: word, madeRecord: nil) == nil
                          && AccountNumber.of("FF003B9ACA00", role: 0, keyRoute: word, madeRecord: nil) == nil,
                          "a key no account sent shows nothing: \(String(describing: word))")
        }
    }

    /// Owner scooters only (#959 review, F05): a shared scooter's key is the sharing owner's account.
    func testSharedScooters() {
        for word in [KeyRoute.TYPED, KeyRoute.SHIZUKU, KeyRoute.CHROME_USB, KeyRoute.HELPER_FILE, "", KeyRoute.ACCOUNT_ID] {
            XCTAssertNotNil(AccountNumber.of("88003B9ACA00", role: 0, keyRoute: word, madeRecord: nil), "an owner's key from the NAVEE app: \(word)")
            XCTAssertNil(AccountNumber.of("88003B9ACA00", role: 1, keyRoute: word, madeRecord: nil), "a shared scooter shows no number: \(word)")
        }
        for role in [-1, 2, 7] { XCTAssertNil(AccountNumber.of("88003B9ACA00", role: role, keyRoute: KeyRoute.TYPED, madeRecord: nil), "an unknown role: \(role)") }
        XCTAssertNil(AccountNumber.of("88003B9ACA00", role: 1, keyRoute: KeyRoute.MADE, madeRecord: NewOwnerKey.MADE), "shared and made: nothing")
    }

    /// Joined into a string, interpolated, printed or dumped, the number is "hidden"; only digits gives it.
    func testHiddenInText() {
        let shown = AccountNumber.of("880005E30A78")!
        var dumped = ""
        dump(shown, to: &dumped)
        let texts = [String(describing: shown), "\(shown)", String(reflecting: shown), "\([shown])", "\(["n": shown])",
                     String(describing: Optional(shown)), dumped]
        for text in texts {
            XCTAssertTrue(!text.contains("98765432") && !text.contains("5E30A78") && !text.contains("5e30a78"), "a text form carries the number: \(text)")
        }
        XCTAssertTrue(String(describing: shown).contains("hidden"))
        XCTAssertEqual(shown, AccountNumber.of("880005e30a78"), "equal by number")
        XCTAssertNotEqual(shown, AccountNumber.of("880000BC614E"))
    }

    /// Never stored, logged or reported: AccountNumber has no log, print, store or file call; only My scooters asks for
    /// it, and only its account row reads the digits (to show them and to copy them).
    func testNoLogging() throws {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let own = code(try String(contentsOf: ios.appendingPathComponent("VoltKit/Sources/VoltKit/Setup/AccountNumber.swift"), encoding: .utf8))
        for banned in ["print(", "NSLog", "os_log", "Logger", "UserDefaults", "Prefs", "FileManager", "write(", "Diagnostics", "Report", "ConnectionEventLog"] {
            XCTAssertFalse(own.contains(banned), "AccountNumber has no \(banned)")
        }
        let app = ios.appendingPathComponent("App/Sources")
        guard FileManager.default.fileExists(atPath: app.path) else { return } // The Linux check carries the package alone.
        var users: [String] = []
        var digitsLines: [String] = []
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = code(try String(contentsOf: url, encoding: .utf8))
            guard text.contains("AccountNumber.") || text.contains("AccountNumber?") || text.contains("accountNumber(") else { continue }
            users.append(url.lastPathComponent)
            for line in text.split(separator: "\n") where line.contains(".digits") { digitsLines.append(String(line)) }
        }
        XCTAssertEqual(Set(users), ["ScooterCards.swift", "ScootersView.swift"], "only My scooters asks for the account number")
        XCTAssertEqual(digitsLines.count, 2, "in those files the digits are read in two places, shown and copied: \(digitsLines)")
        for line in digitsLines {
            XCTAssertTrue(line.contains("Text(verbatim:") || line.contains("UIPasteboard") || line.contains("plainText.identifier"),
                          "the digits go only on screen or to Copy: \(line)")
        }
        let view = try String(contentsOf: app.appendingPathComponent("Views/ScootersView.swift"), encoding: .utf8)
        XCTAssertFalse(view.contains("isSecureTextEntry") || view.contains("privacySensitive"), "no screenshot blocking (owner's rule)")
    }

    // MARK: helpers

    private func digits(_ key: String, file: StaticString = #filePath, line: UInt = #line) -> String? {
        let shown = AccountNumber.of(key)
        XCTAssertNotNil(shown, "an account number for \(key)", file: file, line: line)
        return shown?.digits
    }

    /// Source without its comments, so a note that names a word isn't taken for a call.
    private func code(_ source: String) -> String {
        var out = source.replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "//[^\n]*", with: "", options: .regularExpression)
        return out
    }
}

/// A small deterministic source (SplitMix64) for the round trips.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Android #991's account line (AccountNumberTest.lineLayout's cases): the digits never break; Show/Hide and Copy sit
/// beside them only while all of it fits, else they go below.
final class AccountLineRuleTests: XCTestCase {
    func testButtonsGoBelowOnlyWhenTheyDontFit() {
        let gap = 8
        XCTAssertFalse(AccountNumber.buttonsBelow(width: 280, value: 100, buttons: [60, 60], gap: gap), "fits beside: 236 <= 280")
        XCTAssertTrue(AccountNumber.buttonsBelow(width: 280, value: 135, buttons: [80, 85], gap: gap), "large text: 316 > 280")
        XCTAssertFalse(AccountNumber.buttonsBelow(width: 236, value: 100, buttons: [60, 60], gap: gap), "exactly the width fits")
        XCTAssertTrue(AccountNumber.buttonsBelow(width: 235, value: 100, buttons: [60, 60], gap: gap), "one point short goes below")
        XCTAssertFalse(AccountNumber.buttonsBelow(width: 280, value: 200, buttons: [72], gap: gap), "hidden: dots and Show only")
        XCTAssertFalse(AccountNumber.buttonsBelow(width: 280, value: 280, buttons: [], gap: gap), "no buttons: never below")
        XCTAssertTrue(AccountNumber.buttonsBelow(width: 100, value: 300, buttons: [10], gap: gap), "digits wider than the line")
        XCTAssertTrue(AccountNumber.buttonsBelow(width: Int.max - 10, value: Int.max - 10, buttons: [Int.max], gap: gap), "no overflow")
    }
}
