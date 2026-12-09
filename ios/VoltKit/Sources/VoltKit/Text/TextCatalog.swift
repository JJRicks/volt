// The iPhone app's one text catalog (ios/README.md, "Text"): every word the app shows, keyed by Android's string names,
// read from Volt.xcstrings.json, which tools/l10n/gen_ios_catalog.py generates from Android's res/values*/strings*.xml and
// ios/Text/strings_ios.xml (the iPhone-only English) for all of Volt's languages.
//
// It renders as Android's T does (T.render, T.renderPlural and AndroidText): a key's text in the shown language, else
// its parent language's (pt-BR takes pt-PT's), else English; a plural's item by the CLDR rules of the language whose
// text is shown, "other" when that item is missing;
// numbered arguments in the translation's own order, numbers as plain ASCII digits (String.format with Locale.ROOT).
// ios/Parity/text-v1.json holds Java's output for every formatted key and plural in every language, and the tests
// replay it here.
//
// All of Android's languages are switched on (enabledLanguages), the same eleven as Android's res/xml/locales_config.xml.

import Foundation

/// One argument of a catalog text: Android's %N$s takes text, %N$d a whole number.
public enum TextArg: Equatable, Sendable {
    case text(String)
    case number(Int64)
}

/// What a caller may pass as an argument: text (String, Substring) or a whole number (any integer type).
public protocol TextArgument { var textArg: TextArg { get } }
extension String: TextArgument { public var textArg: TextArg { .text(self) } }
extension Substring: TextArgument { public var textArg: TextArg { .text(String(self)) } }
extension Int: TextArgument { public var textArg: TextArg { .number(Int64(self)) } }
extension Int64: TextArgument { public var textArg: TextArg { .number(self) } }
extension Int32: TextArgument { public var textArg: TextArg { .number(Int64(self)) } }
extension UInt8: TextArgument { public var textArg: TextArg { .number(Int64(self)) } }
extension TextArg: TextArgument { public var textArg: TextArg { self } }

public enum TextCatalog {
    /// The languages the app offers: Android's shipped ones (l10n/lang/*.tsv, beta or stable), in AppLanguages.tags'
    /// order, English first. gen_ios_catalog.py reads this list for the widget extension's table and Info.plist's.
    public static let enabledLanguages: [String] = ["en", "de", "fr", "it", "nl", "pl", "pt-BR", "pt-PT", "sv", "tr", "es"]
    /// The language the app shows: the one Settings › Language resolves to (AppLanguages.shown), when it is enabled,
    /// else English.
    public static var language: String {
        shownOverride ?? (enabledLanguages.contains(chosenLanguage) ? chosenLanguage : enabledLanguages[0])
    }
    /// The app sets this from Settings › Language (app_language) at launch and on every change.
    public static var chosenLanguage: String = "en"

    /// Tests (and later the language lane's previews): run `body` with another catalog language shown. Never offered
    /// to riders; not for concurrent use.
    static func withLanguage<Result>(_ language: String, _ body: () throws -> Result) rethrows -> Result {
        let saved = shownOverride
        shownOverride = language
        defer { shownOverride = saved }
        return try body()
    }
    private static var shownOverride: String?

    // MARK: Rendering in the shown language

    /// A string key's text with its arguments (Android's T.render).
    public static func string(_ key: String, _ args: TextArgument...) -> String {
        render(key, language: language, args: args.map(\.textArg))
    }

    /// A plural key's text for a quantity, with its arguments (Android's T.renderPlural). As on Android, the quantity
    /// only picks the item; pass it again as an argument where the text shows it.
    public static func plural(_ key: String, _ quantity: Int, _ args: TextArgument...) -> String {
        render(key, language: language, quantity: Int64(quantity), args: args.map(\.textArg))
    }

    /// True when the catalog has the key.
    public static func has(_ key: String) -> Bool { store().entries[key] != nil }

    // MARK: Rendering in any language (tests, and the language lane's previews)

    /// The text of a key in a language: that language's text, else its parent's (shown), else English (with English
    /// plural rules), as Android serves values-pt, then res/values, for a key a language folder lacks.
    public static func render(_ key: String, language: String, quantity: Int64? = nil, args: [TextArg] = []) -> String {
        guard let entry = store(language).entries[key] else {
            assertionFailure("No text catalog key \(key)")
            return key
        }
        let (shown, value) = Self.shown(entry, language: language)
        switch value {
        case .text(let text):
            assert(quantity == nil, "\(key) is not a plural")
            return fill(text, args, key: key)
        case .plural(let items):
            guard let quantity else {
                assertionFailure("\(key) is a plural")
                return fill(items["other"] ?? "", args, key: key)
            }
            let item = items[pluralCategory(quantity, language: shown)] ?? items["other"] ?? ""
            return fill(item, args, key: key)
        }
    }

    /// A regional language's parent, whose text it shows for a key it lacks (Android's values-pt for values-pt-rBR).
    static let parents = ["pt-BR": "pt-PT"]

    /// The language whose value a key shows in a language, and that value: its own, else its parent's, else English.
    /// gen_ios_catalog.py copies a parent's string into the regional language, but leaves out an iPhone-only plural the
    /// regional folder lacks, so that plural is shown here by its parent's rules (as tests/ParityExportText.java does).
    static func shown(_ entry: [String: Value], language: String) -> (String, Value) {
        if let value = entry[language] { return (language, value) }
        if let parent = parents[language], let value = entry[parent] { return (parent, value) }
        return ("en", entry["en"]!)
    }

    /// A formatted key's text in the shown language as a Java format template ("%1$s · net"), for ports of Java code
    /// that fill templates themselves (Fmt.compose: RideFormatted.compose). %N$@ is %N$s again, %N$lld is %N$d.
    public static func template(_ key: String, language: String = TextCatalog.language) -> String {
        guard let entry = store(language).entries[key], case .text(let text)? = entry[language] ?? entry["en"] else {
            assertionFailure("No text catalog string \(key)")
            return key
        }
        return text.replacingOccurrences(of: "$@", with: "$s").replacingOccurrences(of: "$lld", with: "$d")
    }

    /// The languages in the catalog (English and the ten generated ones), switched on or not.
    public static var catalogLanguages: [String] { store().languages }

    /// All keys, sorted.
    public static var keys: [String] { store().entries.keys.sorted() }

    /// True when a key is a plural.
    public static func isPlural(_ key: String) -> Bool {
        if case .plural = store().entries[key]?["en"] { return true }
        return false
    }

    /// The raw catalog value of a key in a language, nil when that language lacks it: an Apple format string, or a
    /// plural's items by CLDR category.
    public static func value(_ key: String, language: String) -> Value? { store(language).entries[key]?[language] }

    /// CLDR's plural category of a whole number in one of Volt's languages (ICU's PluralRules.select, as Android picks
    /// a plural item). Integers only: Volt never passes a fraction.
    public static func pluralCategory(_ quantity: Int64, language: String) -> String {
        let n = quantity.magnitude, d = n % 10, h = n % 100
        let million = n != 0 && n % 1_000_000 == 0
        switch language {
        case "en", "de", "sv", "nl", "tr": return n == 1 ? "one" : "other"
        case "es", "it", "pt-PT": return n == 1 ? "one" : million ? "many" : "other"
        case "fr", "pt-BR": return n <= 1 ? "one" : million ? "many" : "other"
        case "pl": return n == 1 ? "one" : (2...4).contains(d) && !(12...14).contains(h) ? "few" : "many"
        default:
            assertionFailure("No plural rules for \(language)")
            return n == 1 ? "one" : "other"
        }
    }

    // MARK: The format string

    /// Fills an Apple format string the generator wrote: %% is a percent sign, %N$@ takes argument N as text and
    /// %N$lld as a number. A number shown as text is its plain digits, as Java's %s of a Long.
    static func fill(_ format: String, _ args: [TextArg], key: String) -> String {
        guard format.contains("%") else { return format }
        var out = ""
        var rest = Substring(format)
        while let at = rest.firstIndex(of: "%") {
            out += rest[..<at]
            rest = rest[rest.index(after: at)...]
            if rest.first == "%" {
                out += "%"
                rest = rest.dropFirst()
                continue
            }
            let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
            rest = rest.dropFirst(digits.count)
            guard let n = Int(digits), n >= 1, rest.first == "$" else {
                assertionFailure("\(key): bad placeholder in \(format)")
                return out + "%" + digits + rest
            }
            rest = rest.dropFirst()
            let wantsNumber: Bool
            if rest.hasPrefix("@") {
                wantsNumber = false
                rest = rest.dropFirst()
            } else if rest.hasPrefix("lld") {
                wantsNumber = true
                rest = rest.dropFirst(3)
            } else {
                assertionFailure("\(key): bad placeholder in \(format)")
                return out + "%" + digits + "$" + rest
            }
            guard n <= args.count else {
                assertionFailure("\(key): argument \(n) missing")
                continue
            }
            switch args[n - 1] {
            case .text(let text):
                assert(!wantsNumber, "\(key): argument \(n) is a number")
                out += text
            case .number(let number):
                out += String(number)
            }
        }
        return out + rest
    }

    // MARK: The catalog file

    /// A key's value in one language.
    public enum Value: Equatable, Sendable {
        case text(String)
        case plural([String: String])
    }

    struct Store {
        var entries: [String: [String: Value]] = [:]
        var languages: [String] = []
    }

    /// The catalog with English and `languages` (and their parents) read: the shown language by default. The file is
    /// read on first use, and again only when a language not read yet is asked for (a language change in Settings, a
    /// test or preview in another language). PRIMETIME-GAPS Q6: reading every language took 84 ms on an M-series Mac
    /// (optimised; 26 ms of it JSONSerialization), English and one language 49 ms; older iPhones are slower, and the
    /// read lands in cold launch and the Bluetooth background relaunch.
    static func store(_ languages: String...) -> Store {
        loader.store(languages.isEmpty ? [language] : languages)
    }
    private static let loader = Loader()

    final class Loader: @unchecked Sendable {
        private let lock = NSLock()
        private var loaded: Store?
        private var read: Set<String> = []

        func store(_ wanted: [String]) -> Store {
            var needed: Set<String> = ["en"]
            for language in wanted {
                needed.insert(language)
                if let parent = TextCatalog.parents[language] { needed.insert(parent) }
            }
            lock.lock()
            defer { lock.unlock() }
            if let loaded, needed.isSubset(of: read) { return loaded }
            needed.formUnion(read)
            let store = TextCatalog.readFile(keeping: needed)
            loaded = store
            read = needed
            return store
        }
    }

    /// The file is a String Catalog stored as .json, so Xcode copies it as is: its String Catalog compiler wants every
    /// plural to take its count from a format argument, and Android's quantity is separate.
    static func readFile(keeping languages: Set<String>?) -> Store {
        guard let url = Bundle.module.url(forResource: "Volt.xcstrings", withExtension: "json"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let store = parse(data, keeping: languages) else {
            assertionFailure("Volt.xcstrings.json is missing or unreadable")
            return Store()
        }
        return store
    }

    /// The String Catalog's JSON: strings › key › localizations › language › stringUnit.value, or
    /// variations.plural › category › stringUnit.value. `keeping` (nil: all) names the languages whose values are read;
    /// `languages` lists every language the file has either way.
    static func parse(_ data: Data, keeping kept: Set<String>? = nil) -> Store? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = root["strings"] as? [String: Any] else { return nil }
        var store = Store()
        var languages = Set<String>()
        store.entries.reserveCapacity(strings.count)
        for (key, raw) in strings {
            guard let record = raw as? [String: Any],
                  let localizations = record["localizations"] as? [String: Any] else { continue }
            var values: [String: Value] = [:]
            for (language, rawValue) in localizations {
                languages.insert(language)
                if let kept, !kept.contains(language) { continue }
                guard let object = rawValue as? [String: Any] else { continue }
                if let unit = object["stringUnit"] as? [String: Any], let text = unit["value"] as? String {
                    values[language] = .text(text)
                } else if let variations = object["variations"] as? [String: Any],
                          let plural = variations["plural"] as? [String: Any] {
                    var items: [String: String] = [:]
                    for (category, item) in plural {
                        if let unit = (item as? [String: Any])?["stringUnit"] as? [String: Any],
                           let text = unit["value"] as? String {
                            items[category] = text
                        }
                    }
                    values[language] = .plural(items)
                }
            }
            store.entries[key] = values
        }
        store.languages = ["en"] + languages.subtracting(["en"]).sorted()
        return store
    }
}
