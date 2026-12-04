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

    private func row(current: Int?, enabled: Bool = true, note: String? = nil) -> ControlPanel.Row {
        ControlPanel.Row(key: "line_color", label: "Line lights color", about: "", kind: .choice, unit: "",
                         options: [ControlPanel.Option(value: 0, label: "Ice blue", english: "Ice blue"),
                                   ControlPanel.Option(value: 1, label: "Red", english: "Red")],
                         current: current, currentText: current.map { $0 == 0 ? "Ice blue" : "Red" }, enabled: enabled,
                         pendingValue: nil, note: note)
    }

    /// MainActivity.ControlRow.refresh for an inline choice (#807 review): usable, dimmed, tappable and the sub-line.
    func testInlineLook() {
        TextCatalog.withLanguage("en") {
            let live = InlineLook(row(current: 1))
            XCTAssertEqual(live, InlineLook(usable: true, tappable: true, lineDimmed: false, choicesOpacity: 1, sub: nil))
            // No value: "Not reported", whatever the note.
            XCTAssertEqual(InlineLook(row(current: nil, enabled: false, note: "Unconfirmed here")).sub, ControlsText.notReported)
            // Not usable (busy, discovery, no live value): disabled at half opacity, the note under the name.
            let busy = InlineLook(row(current: 1, enabled: false, note: "Wait for the current change to finish."))
            XCTAssertFalse(busy.usable); XCTAssertFalse(busy.tappable); XCTAssertEqual(busy.choicesOpacity, 0.5)
            XCTAssertEqual(busy.sub, "Wait for the current change to finish.")
            // Switched off: the line at 45%, the choices still take a tap (it says why).
            var off = row(current: 1, enabled: false, note: "Turn the scooter on"); off.offWords = "Turn the scooter on"
            let offLook = InlineLook(off)
            XCTAssertTrue(offLook.lineDimmed); XCTAssertTrue(offLook.tappable); XCTAssertEqual(offLook.choicesOpacity, 0.5)
            // Parked-only while riding: the line at 45%, the choices disabled.
            var parked = row(current: 1, enabled: false); parked.parkedBlocked = true
            XCTAssertTrue(InlineLook(parked).lineDimmed); XCTAssertFalse(InlineLook(parked).tappable)
            // A remembered value: said as last known in the sub-line and on the chosen choice.
            var remembered = row(current: 1, enabled: false); remembered.lastKnown = true
            XCTAssertEqual(InlineLook(remembered).sub, ControlsText.lastKnownValue("Red"))
            XCTAssertEqual(InlineLook.spokenValue(remembered, remembered.options[1]), ControlsText.lastKnownValue("Red"))
            XCTAssertEqual(InlineLook.spokenValue(remembered, remembered.options[0]), "")
            XCTAssertEqual(InlineLook.spokenValue(row(current: 1), row(current: 1).options[1]), "", "a live value is just selected")
        }
    }
}
