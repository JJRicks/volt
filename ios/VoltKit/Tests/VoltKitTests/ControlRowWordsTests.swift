// A control row's phone-width words against MainActivity.shortLabel, valueText, inlineChoice and swatchColor (an
// Android activity the JVM suite doesn't compile, so the cases follow the Java line by line).
import XCTest
@testable import VoltKit

final class ControlRowWordsTests: XCTestCase {
    func testNames() {
        TextCatalog.withLanguage("en") {
            XCTAssertEqual(ControlRowWords.name("line_pattern", label: "Line lights pattern"), "Pattern")
            XCTAssertEqual(ControlRowWords.name("star_color", label: "Star lights color"), "Color")
            XCTAssertEqual(ControlRowWords.name("line_boost_color", label: "Line lights boost color"), "Boost color")
            XCTAssertEqual(ControlRowWords.name("charge_limit", label: "x"), "Charge limit")
            XCTAssertEqual(ControlRowWords.name("charge_start", label: "x"), "Charge start")
            XCTAssertEqual(ControlRowWords.name("display_units", label: "Dashboard units"), "Scooter display units")
            XCTAssertEqual(ControlRowWords.name("cruise_control", label: "Cruise control"), "Cruise control")
        }
    }

    func testValues() {
        TextCatalog.withLanguage("en") {
            XCTAssertEqual(ControlRowWords.value("display_units", 0, label: "Miles / mph"), "Miles")
            XCTAssertEqual(ControlRowWords.value("display_units", 1, label: "Kilometers / km/h"), "Kilometers")
            XCTAssertEqual(ControlRowWords.value("display_units", 2, label: "Other"), "Other")
            XCTAssertEqual(ControlRowWords.value("lock_expiry", 1, label: "6 hours"), "6 h")
            XCTAssertEqual(ControlRowWords.value("lock_expiry", 2, label: "12 hours"), "12 h")
            XCTAssertEqual(ControlRowWords.value("lock_expiry", 3, label: "24 hours"), "24 h")
            XCTAssertEqual(ControlRowWords.value("lock_expiry", 0, label: "Off"), "Off")
            XCTAssertEqual(ControlRowWords.value("lock_expiry", 9, label: "48 hours"), "48 h", "label.replace(\" hours\", \" h\")")
            XCTAssertEqual(ControlRowWords.value("range_algorithm", 1, label: "Eco", followsRidingMode: true), "Auto (drive mode)")
            XCTAssertEqual(ControlRowWords.value("range_algorithm", 1, label: "Eco"), "Eco")
            XCTAssertEqual(ControlRowWords.value("cruise_control", 1, label: "On"), "On")
        }
    }

    func testInlineAndSwatches() {
        XCTAssertTrue(ControlRowWords.inline("line_pattern", choice: true))
        XCTAssertTrue(ControlRowWords.inline("star_color", choice: true))
        XCTAssertFalse(ControlRowWords.inline("line_lights", choice: false), "a switch stays a switch")
        XCTAssertFalse(ControlRowWords.inline("display_units", choice: true))
        XCTAssertEqual(ControlRowWords.swatch("Red"), .accent)
        XCTAssertEqual(ControlRowWords.swatch("Ice blue"), .blue)
        XCTAssertEqual(ControlRowWords.swatch("Blue"), .deepBlue)
        XCTAssertEqual(ControlRowWords.swatch("Green"), .ok)
        XCTAssertEqual(ControlRowWords.swatch("Purple"), .purple)
        XCTAssertEqual(ControlRowWords.swatch("Rainbow"), .rainbow)
        XCTAssertEqual(ControlRowWords.swatch("White"), .muted)
    }
}
