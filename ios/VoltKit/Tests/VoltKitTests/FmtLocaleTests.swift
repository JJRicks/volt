// Fmt's numbers per language (Java's Fmt.decimal, signedDecimal, grouped and groupedInteger over String.format). The
// expected texts are Java's String.format in each language's display locale (Fmt.displayLocale: Latin digits), as
// tests/l10n/FmtSignedTest and FmtLegacyTest check them on Android's side. French groups with U+202F, as Android's
// ICU and Apple's (CLDR 34 on) do; a JDK 11 on a desktop still has CLDR 33's U+00A0.

import Foundation
import XCTest
@testable import VoltKit

final class FmtLocaleTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    /// language: (decimal 1234.55 to 1, signed -0.04 to 1, grouped -1234567.125 to 2, groupedInteger 1234567).
    private let expected: [String: (String, String, String, String)] = [
        "de": ("1234,6", "-0,0", "-1.234.567,13", "1.234.567"),
        "es": ("1234,6", "-0,0", "-1.234.567,13", "1.234.567"),
        "fr": ("1234,6", "-0,0", "-1\u{202F}234\u{202F}567,13", "1\u{202F}234\u{202F}567"),
        "it": ("1234,6", "-0,0", "-1.234.567,13", "1.234.567"),
        "nl": ("1234,6", "-0,0", "-1.234.567,13", "1.234.567"),
        "pl": ("1234,6", "-0,0", "-1\u{00A0}234\u{00A0}567,13", "1\u{00A0}234\u{00A0}567"),
        "pt-BR": ("1234,6", "-0,0", "-1.234.567,13", "1.234.567"),
        "pt-PT": ("1234,6", "-0,0", "-1\u{00A0}234\u{00A0}567,13", "1\u{00A0}234\u{00A0}567"),
        "sv": ("1234,6", "-0,0", "-1\u{00A0}234\u{00A0}567,13", "1\u{00A0}234\u{00A0}567"),
        "tr": ("1234,6", "-0,0", "-1.234.567,13", "1.234.567"),
    ]

    func testEveryLanguageFormatsAsJava() {
        XCTAssertEqual(Set(expected.keys), Set(AppLanguages.tags).subtracting(["en"]), "one row per shipped language")
        for (language, row) in expected {
            for legacy in [Fmt.Legacy.us, .root, .phone] {
                let symbols = Fmt.symbols(legacy, language: language, current: us)
                XCTAssertEqual(symbols.decimal(1234.55, 1), row.0, language)
                XCTAssertEqual(symbols.signedDecimal(-0.04, 1), row.1, language + ": a small negative keeps its minus")
                XCTAssertEqual(symbols.grouped(-1234567.125, 2), row.2, language + ": half up, grouped")
                XCTAssertEqual(symbols.groupedInteger(1234567), row.3, language)
            }
        }
    }

    func testShownLanguageDecides() {
        TextCatalog.withLanguage("de") {
            XCTAssertFalse(Fmt.legacy)
            XCTAssertEqual(Fmt.decimal(.us, 2.5, 1), "2,5")
            XCTAssertEqual(Fmt.signedDecimal(.us, 2.5, 1), "+2,5")
            XCTAssertEqual(Fmt.signedDecimal(.us, -0.25, 2), "-0,25")
            XCTAssertEqual(Fmt.grouped(.root, 12345.5, 1), "12.345,5")
            XCTAssertEqual(Fmt.groupedInteger(.us, 12345), "12.345")
            XCTAssertEqual(Fmt.integer(12345), "12345", "Fmt.integer never groups")
            XCTAssertEqual(Fmt.decimal(.us, 12, 0), "12", "a whole number has no separator")
        }
        TextCatalog.withLanguage("en") {
            XCTAssertTrue(Fmt.legacy)
            XCTAssertEqual(Fmt.decimal(.us, 2.5, 1), "2.5")
            XCTAssertEqual(Fmt.groupedInteger(.us, 12345), "12,345")
        }
    }

    /// FmtLegacyTest: in English every call site keeps its legacy locale. Locale.US and Locale.ROOT are ASCII whatever
    /// the phone; Locale.getDefault() is the phone's own.
    func testEnglishKeepsLegacyLocales() {
        for phone in ["en_US", "en_GB", "en_IN", "de_DE", "fr_FR"] {
            let current = Locale(identifier: phone)
            for legacy in [Fmt.Legacy.us, .root] {
                let symbols = Fmt.symbols(legacy, language: "en", current: current)
                XCTAssertEqual(symbols, .ascii, phone)
                XCTAssertEqual(symbols.decimal(2.5, 1), "2.5", phone)
                XCTAssertEqual(symbols.grouped(1234567.125, 2), "1,234,567.13", phone)
            }
        }
        XCTAssertEqual(Fmt.symbols(.phone, language: "en", current: Locale(identifier: "de_DE")).decimal(2.5, 1), "2,5")
        XCTAssertEqual(Fmt.symbols(.phone, language: "en", current: Locale(identifier: "en_US")).decimal(2.5, 1), "2.5")
        XCTAssertEqual(Fmt.symbols(.phone, language: "en", current: Locale(identifier: "de_DE")).groupedInteger(1234), "1.234")
    }

    /// Fmt.displayLocale takes the phone's region when the languages match: Swiss German writes a decimal point and
    /// groups with an apostrophe (Apple's data has U+0027, CLDR's and Android's U+2019: each phone's own); Mexican
    /// Spanish writes "1,234.5".
    func testRegionFollowsThePhone() {
        let swiss = Fmt.symbols(.us, language: "de", current: Locale(identifier: "de_CH"))
        XCTAssertEqual(swiss.decimal(1234.55, 1), "1234.6")
        XCTAssertTrue(["'", "\u{2019}"].contains(swiss.groupingSeparator), swiss.groupingSeparator)
        let g = swiss.groupingSeparator
        XCTAssertEqual(swiss.groupedInteger(1234567), "1" + g + "234" + g + "567")
        let mexico = Fmt.symbols(.us, language: "es", current: Locale(identifier: "es_MX"))
        XCTAssertEqual(mexico.grouped(1234.5, 1), "1,234.5")
        let brazil = Fmt.symbols(.us, language: "pt-BR", current: Locale(identifier: "pt_PT"))
        XCTAssertEqual(brazil.groupedInteger(1234567), "1.234.567", "a regional language keeps its own region")
    }

    /// Java's Formatter: half up, an ASCII sign, the words for what isn't finite, a negative zero with its minus.
    func testJavaEdges() {
        let de = Fmt.symbols(.us, language: "de", current: us)
        XCTAssertEqual(de.decimal(2.5, 0), "3", "half up")
        XCTAssertEqual(de.decimal(0.125, 2), "0,13", "Java rounds the shortest decimal form")
        XCTAssertEqual(de.decimal(-0.0, 1), "-0,0")
        XCTAssertEqual(de.signedDecimal(-0.0, 1), "-0,0")
        XCTAssertEqual(de.signedDecimal(0, 0), "+0")
        XCTAssertEqual(de.decimal(.nan, 1), "NaN")
        XCTAssertEqual(de.signedDecimal(.nan, 1), "NaN")
        XCTAssertEqual(de.signedDecimal(.infinity, 1), "+Infinity")
        XCTAssertEqual(de.grouped(-.infinity, 1), "-Infinity")
        XCTAssertEqual(de.decimal(2.5, 9), "2,500000", "decimals clamp to 6")
        XCTAssertEqual(de.groupedInteger(-1234), "-1.234")
        XCTAssertEqual(de.groupedInteger(123), "123")
        XCTAssertEqual(NumberSymbols.ascii.signedDecimal(1234.5, 0), "+1235", "half up, no grouping")
        XCTAssertEqual(NumberSymbols.ascii.decimal(-0.0, 1), "-0.0", "Java's String.format(\"%.1f\", -0.0)")
    }

    /// A phone whose own digits aren't Latin: Locale.getDefault() in English formats with them (Java's zero digit),
    /// and a shipped language forces Latin digits.
    func testPhoneDigits() {
        let arabic = NumberSymbols(decimalSeparator: "\u{066B}", groupingSeparator: "\u{066C}", zero: "\u{0660}")
        XCTAssertEqual(arabic.grouped(-1234567.125, 2), "-\u{0661}\u{066C}\u{0662}\u{0663}\u{0664}\u{066C}\u{0665}\u{0666}\u{0667}\u{066B}\u{0661}\u{0663}")
        XCTAssertEqual(Fmt.symbols(.us, language: "de", current: Locale(identifier: "ar_EG")).zero, "0")
    }
}
