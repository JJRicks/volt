// The text catalog against Volt's Java (ios/Parity/text-v1.json, tests/ParityExportText.java): every formatted key and
// plural in every language gives Java's text, and every plain key's text in every language matches by a SHA-256 per key.
#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import XCTest
@testable import VoltKit

final class TextCatalogParityTests: XCTestCase {
    func testEveryCaseMatchesJava() throws {
        let json = try Parity.load("text-v1.json")
        let languages = json["languages"] as! [String]
        XCTAssertEqual(Set(languages), Set(TextCatalog.catalogLanguages), "the catalog's languages are Android's")
        var checked = 0, failures = 0
        var withCases: [String: Set<String>] = [:]
        for item in json["cases"] as! [[String: Any]] {
            let lang = item["lang"] as! String, key = item["key"] as! String
            let signature = item["args"] as! String
            let quantity = (item["quantity"] as? NSNumber)?.int64Value
            let got = TextCatalog.render(key, language: lang, quantity: quantity, args: Self.args(signature, quantity))
            withCases[lang, default: []].insert(key)
            if got != item["expect"] as! String {
                failures += 1
                if failures <= 20 {
                    XCTFail("\(lang) \(key) q=\(quantity.map(String.init) ?? "-"): got \(got.debugDescription), Java \((item["expect"] as! String).debugDescription)")
                }
            }
            checked += 1
        }
        XCTAssertEqual(failures, 0)
        XCTAssertGreaterThan(checked, 20_000)

        let plain = try XCTUnwrap(json["plainKeys"] as? [String: String], "text-v1.json has no plainKeys (an old file: run tests/parity-export.sh)")
        XCTAssertEqual(Self.plainMismatches(plain, languages: languages, withCases: withCases), [])
        XCTAssertGreaterThan(plain.count, 3_000)
    }

    /// The plain keys (neither plural nor a case in any language) against Java's: each key's SHA-256 over
    /// "<lang>\t<text>\n" in the file's language order. A key Java has and the catalog lacks is "missing <key>", one the
    /// catalog has and Java lacks "extra <key>", and a key whose text differs names the key with its text per language.
    static func plainMismatches(_ plain: [String: String], languages: [String], withCases: [String: Set<String>]) -> [String] {
        let keys = TextCatalog.keys.filter { key in !TextCatalog.isPlural(key) && !languages.contains { withCases[$0]?.contains(key) ?? false } }
        var problems: [String] = []
        for key in Set(plain.keys).subtracting(keys).sorted() { problems.append("missing \(key)") }
        for key in Set(keys).subtracting(plain.keys).sorted() { problems.append("extra \(key)") }
        for key in keys.sorted() {
            guard let want = plain[key] else { continue }
            var lines = ""
            for lang in languages { lines += lang + "\t" + TextCatalog.render(key, language: lang) + "\n" }
            if SHA256.hash(data: Data(lines.utf8)).map({ String(format: "%02x", $0) }).joined() != want {
                problems.append("text \(key): " + languages.map { "\($0)=\(TextCatalog.render(key, language: $0).debugDescription)" }.joined(separator: " "))
            }
        }
        return Array(problems.prefix(20)) + (problems.count > 20 ? ["... \(problems.count - 20) more"] : [])
    }

    /// The per-key check names what differs: a key whose text changed, a key the catalog lost, a key Java doesn't have.
    func testPlainMismatchesNameTheKey() throws {
        let json = try Parity.load("text-v1.json")
        let languages = json["languages"] as! [String]
        var withCases: [String: Set<String>] = [:]
        for item in json["cases"] as! [[String: Any]] { withCases[item["lang"] as! String, default: []].insert(item["key"] as! String) }
        let plain = try XCTUnwrap(json["plainKeys"] as? [String: String], "text-v1.json has no plainKeys (an old file: run tests/parity-export.sh)")
        let key = try XCTUnwrap(plain.keys.sorted().first { $0.hasPrefix("common_") } ?? plain.keys.sorted().first)
        var changed = plain; changed[key] = String(repeating: "0", count: 64)
        XCTAssertEqual(Self.plainMismatches(changed, languages: languages, withCases: withCases).map { String($0.prefix(5 + key.count)) }, ["text \(key)"])
        var lost = plain; lost["volt_test_no_such_key"] = plain[key]
        XCTAssertEqual(Self.plainMismatches(lost, languages: languages, withCases: withCases), ["missing volt_test_no_such_key"])
        var extra = plain; extra[key] = nil
        XCTAssertEqual(Self.plainMismatches(extra, languages: languages, withCases: withCases), ["extra \(key)"])
    }

    func testReadingLabelsMatchJava() throws {
        let json = try Parity.load("text-v1.json")
        var checked = 0
        for item in json["readingLabels"] as! [[String: Any]] {
            let lang = item["lang"] as! String
            if let group = item["group"] as? String {
                XCTAssertEqual(TextCatalog.withLanguage(lang) { ScooterReadingLabels.group(group) }, item["expect"] as? String, "\(lang) \(group)")
            } else {
                let key = item["key"] as! String, fallback = item["fallback"] as! String
                let got = TextCatalog.withLanguage(lang) {
                    [ScooterReadingLabels.full(key, fallback: fallback), ScooterReadingLabels.label(key, fallback: fallback),
                     ScooterReadingLabels.compact(key, fallback: fallback)]
                }
                XCTAssertEqual(got, [item["full"] as! String, item["label"] as! String, item["expect"] as! String], "\(lang) \(key)")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 1000)
    }

    /// The same arguments as ParityExportText.args: "«n»" for text, 100 + n for a number, a plural's first number its quantity.
    static func args(_ signature: String, _ quantity: Int64?) -> [TextArg] {
        var first = true
        return signature.enumerated().map { i, kind in
            if kind == "s" { return .text("\u{00ab}\(i + 1)\u{00bb}") }
            defer { first = false }
            if let quantity, first { return .number(quantity) }
            return .number(Int64(100 + i + 1))
        }
    }

    /// Every key the Swift sources name exists in the catalog, as a plural where they call plural() and a string
    /// elsewhere (Java's T fails such a key at compile time; here a missing one would assert at run time).
    func testEverySourceKeyIsInTheCatalog() throws {
        let ios = Parity.folder.deletingLastPathComponent()
        let pattern = try NSRegularExpression(pattern: #"TextCatalog\.(string|plural|template)\("([a-z0-9_]+)""#)
        var seen = 0
        for top in ["App/Sources", "VoltKit/Sources"] {
            let root = ios.appendingPathComponent(top)
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
            for case let url as URL in files where url.pathExtension == "swift" {
                let text = try String(contentsOf: url, encoding: .utf8)
                for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let call = String(text[Range(m.range(at: 1), in: text)!]), key = String(text[Range(m.range(at: 2), in: text)!])
                    XCTAssertTrue(TextCatalog.has(key), "\(url.lastPathComponent): no catalog key \(key)")
                    XCTAssertEqual(TextCatalog.isPlural(key), call == "plural", "\(url.lastPathComponent): \(key) called as \(call)")
                    seen += 1
                }
            }
        }
        XCTAssertGreaterThan(seen, 200)
        for key in [ChargeLabel.Key.waitingData, .notCharging, .waitingReadings, .outOfRange, .capacityUnknown, .waitingBattery,
                    .estimatingShort, .noEstimate, .currentRate, .highSpeedReference, .stockReference, .pastCharges,
                    .chargerMismatch, .rateBased, .estimating] {
            XCTAssertTrue(TextCatalog.has(key.rawValue), key.rawValue)
        }
    }

    /// Android's eleven languages are switched on (res/xml/locales_config.xml), English first, in AppLanguages' order.
    /// An iPhone-only key a language still lacks (one added in English since the last translation run) shows English.
    func testAndroidsLanguagesAreSwitchedOn() {
        XCTAssertEqual(TextCatalog.enabledLanguages, AppLanguages.tags)
        XCTAssertEqual(TextCatalog.enabledLanguages.first, "en")
        XCTAssertEqual(Set(TextCatalog.catalogLanguages), Set(TextCatalog.enabledLanguages))
        XCTAssertEqual(AppLanguages.choices(AppLanguages.iosStatuses()).count, 11, "nothing is In progress")
        XCTAssertTrue(AppLanguages.offered(), "Settings shows its Language row")
    }

    func testFormatRules() {
        XCTAssertEqual(TextCatalog.fill("%2$@ then %1$@", [.text("a"), .text("b")], key: "t"), "b then a")
        XCTAssertEqual(TextCatalog.fill("%1$lld%% of %2$@", [.number(-5), .text("x")], key: "t"), "-5% of x")
        XCTAssertEqual(TextCatalog.fill("%1$@ km", [.number(12)], key: "t"), "12 km", "a number shown as text is its digits")
        XCTAssertEqual(TextCatalog.fill("100%%", [], key: "t"), "100%")
        XCTAssertEqual(TextCatalog.fill("no placeholders", [.text("unused")], key: "t"), "no placeholders")
    }

    func testPluralRulesFollowTheShownLanguage() {
        // pl: one, few (2-4 except 12-14), many; fr and pt-BR count 0 as one; a million is many in es, fr, it and pt.
        XCTAssertEqual([1, 2, 5, 12, 22, 25, 112].map { TextCatalog.pluralCategory($0, language: "pl") },
                       ["one", "few", "many", "many", "few", "many", "many"])
        XCTAssertEqual(TextCatalog.pluralCategory(0, language: "fr"), "one")
        XCTAssertEqual(TextCatalog.pluralCategory(0, language: "pt-BR"), "one")
        XCTAssertEqual(TextCatalog.pluralCategory(0, language: "pt-PT"), "other")
        XCTAssertEqual(TextCatalog.pluralCategory(1_000_000, language: "es"), "many")
        XCTAssertEqual(TextCatalog.pluralCategory(1_000_000, language: "en"), "other")
        XCTAssertEqual(TextCatalog.pluralCategory(-1, language: "en"), "one")
    }

    func testARegionalLanguageShowsItsParentsPluralByTheParentsRules() {
        // gen_ios_catalog.py leaves out a pt-BR plural that only values-pt has: pt-BR then shows pt-PT's items by
        // pt-PT's rules (0 is "other" there, "one" in pt-BR), as Java's parity export does.
        let entry: [String: TextCatalog.Value] = ["en": .plural(["one": "%1$lld charge", "other": "%1$lld charges"]),
                                                  "pt-PT": .plural(["one": "%1$lld carga", "other": "%1$lld cargas"])]
        let (shown, value) = TextCatalog.shown(entry, language: "pt-BR")
        XCTAssertEqual(shown, "pt-PT")
        XCTAssertEqual(value, entry["pt-PT"])
        XCTAssertEqual(TextCatalog.pluralCategory(0, language: shown), "other")
        XCTAssertEqual(TextCatalog.shown(entry, language: "pt-PT").0, "pt-PT")
        XCTAssertEqual(TextCatalog.shown(entry, language: "fr").0, "en", "no parent: English")
        XCTAssertEqual(TextCatalog.shown(["en": .text("A"), "pt-BR": .text("B")], language: "pt-BR").1, .text("B"))
    }

    /// Volt's integer plural rules against Apple's own CLDR data (a .stringsdict rendered by Foundation for each locale),
    /// for 0 to 200 and a few large numbers: an independent check of the rules both phones' cases share.
    func testPluralRulesMatchApplesCLDR() throws {
        #if !canImport(Darwin)
        // Apple's stringsdict plural engine is what this checks; swift-corelibs-foundation 6.1 crashes in it on Linux.
        throw XCTSkip("Apple's plural rules: Linux CI skips it; the app job runs it on macOS.")
        #endif
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("volt-plural-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        // No "zero" item: Foundation serves it for 0 in every language, whatever CLDR says (none of Volt's languages has it).
        let categories = ["one", "two", "few", "many", "other"]
        var rule: [String: Any] = ["NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": "lld"]
        for c in categories { rule[c] = c }
        let dict: [String: Any] = ["k": ["NSStringLocalizedFormatKey": "%#@n@", "n": rule]]
        let locales = ["en": "en", "de": "de", "es": "es", "fr": "fr", "it": "it", "nl": "nl", "pl": "pl", "pt-BR": "pt_BR",
                       "pt-PT": "pt_PT", "sv": "sv", "tr": "tr"]
        var mismatches: [String] = []
        for (tag, locale) in locales.sorted(by: { $0.key < $1.key }) {
            let lproj = folder.appendingPathComponent("\(tag).lproj")
            try FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: lproj.appendingPathComponent("Localizable.stringsdict"))
            let bundle = try XCTUnwrap(Bundle(path: folder.path))
            let path = try XCTUnwrap(bundle.path(forResource: "Localizable", ofType: "stringsdict", inDirectory: nil,
                                                 forLocalization: tag))
            let format = try XCTUnwrap(Bundle(path: (path as NSString).deletingLastPathComponent))
                .localizedString(forKey: "k", value: nil, table: nil)
            for n in Array(0...200) + [1000, 10_000, 100_000, 1_000_000, 2_000_000] {
                let apple = String(format: format, locale: Locale(identifier: locale), Int64(n))
                let ours = TextCatalog.pluralCategory(Int64(n), language: tag)
                if apple != ours { mismatches.append("\(tag) \(n): Apple \(apple), Volt \(ours)") }
            }
        }
        XCTAssertEqual(mismatches.prefix(20), [], "\(mismatches.count) mismatches")
    }
}
