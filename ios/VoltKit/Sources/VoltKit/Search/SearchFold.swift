// Ported from Volt's SearchFold.java (a search box's folding), NaveeModels.displayFold (Live Stats' and Hub search's
// fold for text in the shown language) and StatsLabels.matchesShown / folded (whether a shown name holds a query).
// Display matching only: a folded string is compared and dropped, never shown, stored or logged.
//
// While Volt is English (TextCatalog.language "en", Java's Fmt.legacy()) the folds are lower case by the root locale,
// so what a search finds does not change; in another language, lower case by the display locale (Turkish "I" is "ı",
// "İ" is "i"), then accents stripped.

import Foundation

public enum SearchFold {
    /// Java's Fmt.legacy(): the shown language is English.
    public static var legacy: Bool { TextCatalog.language == AppLanguages.english }

    /// Java's Fmt.locale(Locale.ROOT): the display locale in another language, the root locale in English.
    public static var locale: Locale { legacy ? root : caseLocale }

    /// Java's Locale.ROOT for case: no language's special rules.
    public static let root = Locale(identifier: "")

    /// SearchFold.fold in the shown language.
    public static func fold(_ text: String) -> String { fold(text, locale: locale, legacy: legacy) }

    /// SearchFold.fold with its choices spelled out: lower case by `locale`; unless legacy, then NFD with every
    /// combining mark (non-spacing, spacing and enclosing) dropped.
    public static func fold(_ text: String, locale: Locale, legacy: Bool) -> String {
        let lower = text.lowercased(with: locale)
        if legacy { return lower }
        var out = String.UnicodeScalarView()
        for scalar in lower.decomposedStringWithCanonicalMapping.unicodeScalars where !isMark(scalar) { out.append(scalar) }
        return String(out)
    }

    /// SearchFold.holds in the shown language: text, an English name, holds the already folded query.
    public static func holds(_ text: String, _ foldedQuery: String) -> Bool { holds(text, foldedQuery, locale: locale, legacy: legacy) }

    /// SearchFold.holds with its choices spelled out. An English name also keeps its root reading: Turkish lower-cases
    /// "PIN" to "pın", and the "pin" typed there still finds it.
    public static func holds(_ text: String, _ foldedQuery: String, locale: Locale, legacy: Bool) -> Bool {
        fold(text, locale: locale, legacy: legacy).contains(foldedQuery) || fold(text, locale: root, legacy: legacy).contains(foldedQuery)
    }

    /// A name and its group, with a space between them so a query can span both.
    public static func holds(_ name: String, group: String, _ foldedQuery: String) -> Bool { holds(name + " " + group, foldedQuery) }

    /// The same for names in the shown language: in English they add nothing.
    public static func holdsShown(_ name: String, group: String, _ foldedQuery: String) -> Bool {
        !legacy && fold(name + " " + group).contains(foldedQuery)
    }

    // MARK: NaveeModels.displayFold and StatsLabels.matchesShown

    /// NaveeModels.displayFold: lower case by the display locale, accents stripped (a non-spacing mark goes only when it
    /// sits on a Latin, Greek or Cyrillic letter: Devanagari vowel signs, Thai tone marks and Japanese dakuten are letters
    /// of their words), recomposed, then ScooterModels.fold (no spaces, hyphens, underscores or brackets).
    public static func displayFold(_ text: String?) -> String {
        guard let text else { return "" }
        let split = text.lowercased(with: displayLocale).decomposedStringWithCanonicalMapping
        var out = String.UnicodeScalarView()
        var accented = false
        for scalar in split.unicodeScalars {
            if scalar.properties.generalCategory == .nonspacingMark {
                if accented { continue }
            } else {
                accented = accentedScript(scalar)
            }
            out.append(scalar)
        }
        return ScooterModels.fold(String(out).precomposedStringWithCanonicalMapping)
    }

    /// Java's Fmt.displayLocale() as far as case goes: the shown language's own locale (only the language decides how
    /// letters lower-case; a locale built with a numbering system loses Turkish's dotted and dotless i).
    static var displayLocale: Locale { caseLocale }
    private static var caseLocale: Locale { Locale(identifier: TextCatalog.language) }

    /// StatsLabels.matchesShown: in a language other than English, whether any shown name holds the query, both folded
    /// as displayFold folds; an empty query matches nothing. English finds by its own words instead.
    public static func matchesShown(_ query: String, _ shown: [String?]) -> Bool { !legacy && folded(query, shown) }

    /// StatsLabels.folded: whether any of shown holds query, both displayFold-ed.
    public static func folded(_ query: String, _ shown: [String?]) -> Bool {
        let needle = displayFold(query.trimmingCharacters(in: javaTrim))
        if needle.isEmpty { return false }
        return shown.contains { $0.map { displayFold($0).contains(needle) } ?? false }
    }

    /// Java's String.trim: every code point up to U+0020.
    static let javaTrim = CharacterSet(charactersIn: Unicode.Scalar(UInt8(0))...Unicode.Scalar(UInt8(0x20)))

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    /// Whether a letter is of the Latin, Greek or Cyrillic script (Java's Character.UnicodeScript), by the blocks those
    /// scripts' letters sit in: Swift has no script property. Marks, digits, spaces and punctuation are none of them.
    static func accentedScript(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.properties.isAlphabetic else { return false }
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0xAA, 0xBA, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F, 0x250...0x2AF, 0x1D00...0x1D7F,
             0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xAB30...0xAB6F, 0xFB00...0xFB06, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
            return true   // Latin
        case 0x370...0x3FF, 0x1F00...0x1FFF:
            return true   // Greek
        case 0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F:
            return true   // Cyrillic
        default:
            return false
        }
    }
}
