// #1036 r1: text that must follow the language shown now. A control's name and caption are worded when read, never
// kept in the language that first read the catalogue (F08); a number and its unit split at the no-break space nine
// languages put between them (F10); Home's reading cards write their metric speeds and distances in the shown
// language's separators (F06). Round 2: Settings › Units' choices are worded when read too (r2 F04). English stays byte
// for byte as it was.

import Foundation
import XCTest
@testable import VoltKit

final class LanguageFollowupsTests: XCTestCase {
    private func text(_ key: String, _ language: String, _ args: [TextArg] = []) -> String {
        TextCatalog.render(key, language: language, args: args)
    }

    // MARK: F08

    func testControlNamesAndCaptionsFollowTheShownLanguage() {
        let expiry = ScooterCommands.find("lock_expiry")
        // The catalogue is read in English first, then shown in German: the German words, not the first ones.
        XCTAssertEqual(TextCatalog.withLanguage("en") { expiry.label }, text("controls_feature_lock_expiry", "en"))
        XCTAssertNotEqual(text("controls_feature_lock_expiry_about", "de"), text("controls_feature_lock_expiry_about", "en"))
        XCTAssertEqual(TextCatalog.withLanguage("de") { expiry.label }, text("controls_feature_lock_expiry", "de"))
        XCTAssertEqual(TextCatalog.withLanguage("de") { expiry.description }, text("controls_feature_lock_expiry_about", "de"))
        XCTAssertEqual(TextCatalog.withLanguage("tr") { expiry.description }, text("controls_feature_lock_expiry_about", "tr"))
        XCTAssertEqual(TextCatalog.withLanguage("en") { expiry.description }, text("controls_feature_lock_expiry_about", "en"))
        // A control with no caption has none in any language.
        XCTAssertEqual(TextCatalog.withLanguage("de") { ScooterCommands.find("pin").description }, "")
        // A light zone's pattern names the zone in the same language (ScooterCommands.lights).
        let pattern = ScooterCommands.find("line_pattern")
        let zone = text("controls_feature_line_lights", "de")
        XCTAssertEqual(TextCatalog.withLanguage("de") { pattern.label }, text("controls_feature_light_pattern", "de", [.text(zone)]))
        XCTAssertEqual(TextCatalog.withLanguage("de") { ScooterCommands.find("star_light").label }, text("controls_feature_star_lights", "de"))
        // Inside a sentence: lower-cased in English only (Feature.inSentence).
        XCTAssertEqual(TextCatalog.withLanguage("de") { expiry.inSentence }, text("controls_feature_lock_expiry", "de"))
        XCTAssertEqual(TextCatalog.withLanguage("en") { expiry.inSentence }, text("controls_feature_lock_expiry", "en").lowercased())
        // Every control, in every language: its own key's words, English as before.
        for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
            for language in ["en", "de", "fr"] {
                let shown = TextCatalog.withLanguage(language) { f.label }
                XCTAssertFalse(shown.isEmpty, f.key)
                let key = "controls_feature_" + f.key
                if TextCatalog.has(key) { XCTAssertEqual(shown, text(key, language), f.key) }
            }
        }
        // Search's English words stay English in any language (Android's searchText); the shown words follow it.
        XCTAssertEqual(TextCatalog.withLanguage("de") { expiry.searchText }, TextCatalog.withLanguage("en") { expiry.searchText })
        XCTAssertTrue(TextCatalog.withLanguage("de") { expiry.searchText }.hasPrefix(text("controls_feature_lock_expiry", "en") + " "))
    }

    // MARK: F10

    func testANumberAndItsUnitSplitAtALanguagesNoBreakSpace() {
        // German's fmt_quantity joins with a no-break space: Home's odometer is "439,37" large and "mi" small.
        let odometer = TextCatalog.withLanguage("de") { UnitWords.quantity("439,37", UnitWords.mi) }
        XCTAssertTrue(odometer.contains("\u{00A0}"), "German joins with a no-break space")
        XCTAssertEqual(ShownValue.gauge(odometer), ShownValue(number: "439,37", unit: TextCatalog.withLanguage("de") { UnitWords.mi }))
        // Both units: the metric reading is the second line, itself split.
        let dual = TextCatalog.withLanguage("de") { DisplayUnits.speed(25, units: "dual") }
        let parts = ShownValue.gauge(dual)
        XCTAssertEqual(parts.number, "15,5")
        XCTAssertEqual(parts.unit, TextCatalog.withLanguage("de") { UnitWords.mph })
        XCTAssertEqual(parts.secondaryParts.number, "25,0")
        XCTAssertEqual(parts.secondaryParts.unit, TextCatalog.withLanguage("de") { UnitWords.kmh })
        // A narrow no-break space too (ReadingUnits.firstSpace), and the last-space split (ReadingUnits.lastSpace).
        XCTAssertEqual(ShownValue.gauge("12\u{202F}km"), ShownValue(number: "12", unit: "km"))
        XCTAssertEqual(ShownValue.split("36,5\u{00A0}V"), ShownValue(number: "36,5", unit: "V"))
        // English as before.
        XCTAssertEqual(ShownValue.gauge("15.5 mph / 25.0 km/h"), ShownValue(number: "15.5", unit: "mph", secondary: "25.0 km/h"))
        XCTAssertEqual(ShownValue.gauge("Locked (1)"), ShownValue(number: "Locked (1)", unit: ""))
        XCTAssertEqual(ShownValue.split("36.5 V"), ShownValue(number: "36.5", unit: "V"))
    }

    // MARK: F06

    func testHomesReadingCardsWriteMetricQuantitiesInTheShownLanguage() {
        func home(_ key: String, _ value: String, _ number: Double?, _ units: String) -> String {
            ReadingText.liveStats(key: key, value: value, number: number, units: units, temperature: "c", worded: false)!
        }
        func q(_ number: String, _ unit: String, _ language: String) -> String {
            TextCatalog.withLanguage(language) { UnitWords.quantity(number, TextCatalog.string(unit)) }
        }
        // Kilometres: the stored speed and distance in German separators; English keeps the stored text.
        XCTAssertEqual(TextCatalog.withLanguage("de") { home("speed_kmh", "25.0 km/h", 25, "km") }, q("25,0", "units_kmh", "de"))
        XCTAssertEqual(TextCatalog.withLanguage("de") { home("odometer_km", "707.1 km", 707.1, "km") }, q("707,1", "units_km", "de"))
        XCTAssertEqual(TextCatalog.withLanguage("de") { home("speed_kmh", "25 km/h", 25, "km") }, q("25", "units_kmh", "de"))
        XCTAssertEqual(TextCatalog.withLanguage("en") { home("speed_kmh", "25.0 km/h", 25, "km") }, "25.0 km/h")
        XCTAssertEqual(TextCatalog.withLanguage("en") { home("odometer_km", "707.1 km", 707.1, "km") }, "707.1 km")
        // Both units: the metric half too.
        let dual = TextCatalog.withLanguage("de") { home("speed_kmh", "25.0 km/h", 25, "dual") }
        XCTAssertEqual(dual, TextCatalog.withLanguage("de") { UnitWords.statsDual(q("25,0", "units_kmh", "de"), q("15,53", "units_mph", "de")) })
        XCTAssertEqual(TextCatalog.withLanguage("en") { home("speed_kmh", "25.0 km/h", 25, "dual") },
                       TextCatalog.withLanguage("en") { UnitWords.statsDual("25.0 km/h", q("15.53", "units_mph", "en")) })
        // Not a speed or a distance: the stored text, as Android's Home shows it (no displayValue).
        XCTAssertEqual(TextCatalog.withLanguage("de") { home("voltage_v", "36.5 V", 36.5, "km") }, "36.5 V")
        XCTAssertEqual(TextCatalog.withLanguage("de") { home("lock_status", "Locked (1)", 1, "km") }, "Locked (1)")
        // Miles: converted as before.
        XCTAssertEqual(TextCatalog.withLanguage("de") { home("speed_kmh", "25.0 km/h", 25, "mi") }, q("15,53", "units_mph", "de"))
    }

    // MARK: r2 F04

    /// Settings › Units' choices are worded when read: opened in English, then in Turkish or German, the choices are that
    /// language's, never the first one's; the stored values never change (#1036 r2 F04).
    func testTheUnitsSettingsChoicesFollowTheShownLanguage() {
        func distance(_ language: String) -> [String] { TextCatalog.withLanguage(language) { UnitPreferences.unitsOptions.map(\.label) } }
        func temperature(_ language: String) -> [String] { TextCatalog.withLanguage(language) { UnitPreferences.temperatureOptions.map(\.label) } }
        let englishDistance = ["more_units_miles", "more_units_km", "more_units_both"].map { text($0, "en") }
        let englishTemperature = ["more_units_celsius", "more_units_fahrenheit"].map { text($0, "en") }
        XCTAssertEqual(distance("en"), englishDistance)
        XCTAssertEqual(temperature("en"), englishTemperature)
        for language in ["tr", "de"] {
            XCTAssertEqual(distance(language), ["more_units_miles", "more_units_km", "more_units_both"].map { text($0, language) }, language)
            XCTAssertEqual(temperature(language), ["more_units_celsius", "more_units_fahrenheit"].map { text($0, language) }, language)
            XCTAssertNotEqual(distance(language), englishDistance, language)
        }
        XCTAssertNotEqual(temperature("tr"), englishTemperature)
        // Back in English: English again, byte for byte.
        XCTAssertEqual(distance("en"), englishDistance)
        XCTAssertEqual(temperature("en"), englishTemperature)
        XCTAssertEqual(TextCatalog.withLanguage("de") { UnitPreferences.unitsOptions.map(\.value) }, ["mi", "km", "dual"])
        XCTAssertEqual(TextCatalog.withLanguage("de") { UnitPreferences.temperatureOptions.map(\.value) }, ["c", "f"])
    }
}
