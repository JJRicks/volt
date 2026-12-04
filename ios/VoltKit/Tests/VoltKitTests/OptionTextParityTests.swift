// Replays the option-name cases (ios/Parity/option-text-v1.json, written by tests/ParityExportOptionText.java): the
// message ScooterCommands.shown picks for each English option or value label must be OptionText.message's, key,
// quantity and arguments alike; every one renders back to its English; and a shown language renders through it.
// Also Settings' My scooters line (MoreScreen.scootersLine), from the catalog's English.
import Foundation
import XCTest
@testable import VoltKit

final class OptionTextParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("option-text-v1.json") }

    private func message(_ any: Any?) -> OptionText.Message? {
        guard let m = any as? [String: Any] else { return nil }
        let args: [OptionText.Arg] = (m["args"] as! [[String: Any]]).map { a in
            if let text = a["text"] as? String { return .text(text) }
            if let n = a["number"] as? NSNumber { return .number(n.int64Value) }
            return .message(message(a["message"])!)
        }
        return OptionText.Message(m["key"] as! String, quantity: (m["quantity"] as? NSNumber)?.int64Value, args)
    }

    func testOptionKeysMatchAndroidsOrder() throws {
        XCTAssertEqual(OptionText.optionKeys, try json()["optionKeys"] as? [String])
    }

    func testEveryCaseMatchesShown() throws {
        let cases = try XCTUnwrap(try json()["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 400)
        for c in cases {
            let english = c["english"] as! String
            let expected = message(c["message"])
            XCTAssertEqual(OptionText.message(english), expected, english)
            // Shown in English, every option reads as its English (the catalogue's data and the screen agree).
            XCTAssertEqual(TextCatalog.withLanguage("en") { OptionText.shown(english) }, english, english)
        }
    }

    func testShownLanguageRendersThroughTheCatalog() {
        TextCatalog.withLanguage("de") {
            XCTAssertEqual(OptionText.shown("Ice blue"), TextCatalog.render("controls_option_ice_blue", language: "de"))
            XCTAssertEqual(OptionText.shown("6 hours"), TextCatalog.render("controls_option_hours", language: "de", quantity: 6, args: [.text("6")]))
            // Default (80%): the percent inside renders in the same language.
            let percent = TextCatalog.render("fmt_percent", language: "de", args: [.text("80")])
            XCTAssertEqual(OptionText.shown("Default (80%)"), TextCatalog.render("controls_option_default", language: "de", args: [.text(percent)]))
            // The scooter's own names show as they are.
            XCTAssertEqual(OptionText.shown("Turbo"), "Turbo")
        }
        let lights = ScooterCommands.find("line_color")
        XCTAssertEqual(lights.optionLabel(0), lights.options[0])
    }

    func testScootersIndexLine() {
        XCTAssertEqual(ScootersIndexLine.text(none: true, name: "UT5 MAX", link: .connected), "Add a scooter to begin")
        XCTAssertEqual(ScootersIndexLine.text(none: false, name: "UT5 MAX", link: .connected), "UT5 MAX · connected")
        XCTAssertEqual(ScootersIndexLine.text(none: false, name: "Commuter", link: .disconnected), "Commuter · not connected")
        XCTAssertEqual(ScootersIndexLine.text(none: false, name: "Commuter", link: .connecting), "Commuter · connecting")
    }
}
