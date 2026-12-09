// Ported from Volt's Fmt.java: display-tier numbers. Data (journals, CSV, JSON, logs, Telemetry values) never comes
// here: it keeps JavaFormat.fixed's plain ASCII.
//
// While the shown language is English (Fmt.legacy), every call site formats exactly as before languages: with the
// locale its Java call passes as "legacy" (Locale.US or Locale.ROOT: ASCII; Locale.getDefault(): the phone's own
// separators and digits). In another language, the language's format locale (DisplayLocale: the language plus the
// phone's region when the languages match, Latin digits).
//
// Numbers are Java's String.format: rounded half up (JavaFormat.fixed), an ASCII minus and plus whatever the locale, the
// locale's decimal separator, and with grouping ("%,…") the locale's grouping separator every three digits. Java's
// Formatter groups every number with a grouping separator, so Spanish writes "1.234" where Apple's NumberFormatter
// writes "1234" (CLDR's minimum grouping digits): only the locale's symbols are taken from Foundation, never its
// number formats.

import Foundation

public enum Fmt {
    /// The locale a Java call site passes as legacy: Locale.US, Locale.ROOT or Locale.getDefault().
    public enum Legacy: Sendable { case us, root, phone }

    /// Java's Fmt.legacy(): the shown language is English, so every call site keeps its legacy locale.
    public static var legacy: Bool { TextCatalog.language == AppLanguages.english }

    /// The number symbols a call site formats with now (Fmt.locale(legacy)'s DecimalFormatSymbols).
    public static func symbols(_ legacy: Legacy) -> NumberSymbols {
        symbols(legacy, language: TextCatalog.language, current: Locale.current)
    }

    /// symbols(_:) with the shown language and the phone's locale spelled out (tests).
    public static func symbols(_ legacy: Legacy, language: String, current: Locale) -> NumberSymbols {
        if language == AppLanguages.english {
            return legacy == .phone ? NumberSymbols.of(current) : .ascii
        }
        return NumberSymbols.display(language: language, current: current)
    }

    // MARK: Numbers (Fmt.decimal, signedDecimal, grouped, groupedInteger, integer)

    /// value with a fixed number of decimals (0 to 6), rounded half up, without grouping: String.format(locale,
    /// "%.<decimals>f", value). "2.5" in English, "2,5" in German.
    public static func decimal(_ legacy: Legacy, _ value: Double, _ decimals: Int) -> String {
        symbols(legacy).decimal(value, decimals)
    }

    /// value with its sign always shown ("+2.5", "-0.25", "+0"), as decimal: String.format(locale, "%+.<decimals>f").
    public static func signedDecimal(_ legacy: Legacy, _ value: Double, _ decimals: Int) -> String {
        symbols(legacy).signedDecimal(value, decimals)
    }

    /// value with grouping separators and a fixed number of decimals (0 to 6), rounded half up: "%,.<decimals>f".
    public static func grouped(_ legacy: Legacy, _ value: Double, _ decimals: Int) -> String {
        symbols(legacy).grouped(value, decimals)
    }

    /// A whole number with grouping separators: "%,d". "12,345" in English, "12.345" in German.
    public static func groupedInteger(_ legacy: Legacy, _ value: Int64) -> String {
        symbols(legacy).groupedInteger(value)
    }

    /// A whole number without grouping, as Java's string concatenation writes it: the same in every shipped language
    /// (Latin digits).
    public static func integer(_ value: Int64) -> String { String(value) }
}

/// One locale's number symbols as Java's Formatter uses them: the decimal separator, the grouping separator (every
/// three digits) and the zero digit (Latin digits are "0").
public struct NumberSymbols: Equatable, Sendable {
    public var decimalSeparator: String
    public var groupingSeparator: String
    /// The locale's zero digit; the other digits follow it (Java's DecimalFormatSymbols.getZeroDigit).
    public var zero: Unicode.Scalar

    public init(decimalSeparator: String, groupingSeparator: String, zero: Unicode.Scalar = "0") {
        self.decimalSeparator = decimalSeparator
        self.groupingSeparator = groupingSeparator
        self.zero = zero
    }

    /// Locale.US and Locale.ROOT: "1,234.5".
    public static let ascii = NumberSymbols(decimalSeparator: ".", groupingSeparator: ",")

    /// A locale's symbols from Foundation (read once per locale).
    public static func of(_ locale: Locale) -> NumberSymbols {
        cache.symbols(locale.identifier) { read(locale) }
    }

    /// Fmt.displayLocale's symbols for a shown language and the phone's locale (Latin digits).
    public static func display(language: String, current: Locale) -> NumberSymbols {
        cache.symbols("display|" + language + "|" + current.identifier) {
            var symbols = read(DisplayLocale.locale(language: language, current: current))
            symbols.zero = "0"
            return symbols
        }
    }

    static func read(_ locale: Locale) -> NumberSymbols {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        let decimal = formatter.decimalSeparator.flatMap { $0.isEmpty ? nil : $0 } ?? locale.decimalSeparator ?? "."
        let grouping = formatter.groupingSeparator.flatMap { $0.isEmpty ? nil : $0 } ?? locale.groupingSeparator ?? ","
        formatter.usesGroupingSeparator = false
        let zeroText = formatter.string(from: 0) ?? "0"
        let zero = zeroText.unicodeScalars.count == 1 ? zeroText.unicodeScalars.first! : "0"
        return NumberSymbols(decimalSeparator: decimal, groupingSeparator: grouping, zero: zero)
    }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: NumberSymbols] = [:]

        func symbols(_ key: String, _ make: () -> NumberSymbols) -> NumberSymbols {
            lock.lock()
            if let found = known[key] { lock.unlock(); return found }
            lock.unlock()
            let made = make()
            lock.lock()
            known[key] = made
            lock.unlock()
            return made
        }
    }

    // MARK: Java's Formatter with these symbols

    /// "%.Nf": half up, no grouping.
    public func decimal(_ value: Double, _ decimals: Int) -> String {
        localize(Self.java(value, decimals), grouping: false)
    }

    /// "%+.Nf": a plus sign on a value that isn't negative (NaN has no sign, as in Java).
    public func signedDecimal(_ value: Double, _ decimals: Int) -> String {
        let text = decimal(value, decimals)
        return value.isNaN || text.hasPrefix("-") ? text : "+" + text
    }

    /// "%,.Nf": half up, grouped.
    public func grouped(_ value: Double, _ decimals: Int) -> String {
        localize(Self.java(value, decimals), grouping: true)
    }

    /// "%,d".
    public func groupedInteger(_ value: Int64) -> String {
        localize(String(value), grouping: true)
    }

    static func clamp(_ decimals: Int) -> Int { Swift.max(0, Swift.min(6, decimals)) }

    /// String.format(Locale.US, "%.Nf", value): JavaFormat.fixed, and Java's minus on a negative zero ("-0.0").
    static func java(_ value: Double, _ decimals: Int) -> String {
        let text = JavaFormat.fixed(value, clamp(decimals))
        return value == 0 && value.sign == .minus ? "-" + text : text
    }

    /// Java's Formatter.localizedMagnitude over an ASCII number ("-1234.5", "NaN", "Infinity"): its digits from the
    /// zero digit, its point as the decimal separator, its whole part grouped by three when asked. A sign stays ASCII.
    func localize(_ ascii: String, grouping: Bool) -> String {
        // Java writes NaN and Infinity as words, whatever the locale: only a text ending in a digit is a number.
        guard let last = ascii.unicodeScalars.last, ("0"..."9").contains(last) else { return ascii }
        if self == .ascii && !grouping { return ascii }
        let negative = ascii.hasPrefix("-")
        let body = negative ? ascii.dropFirst() : Substring(ascii)
        let point = body.firstIndex(of: ".")
        let whole = point.map { body[..<$0] } ?? body
        let fraction = point.map { body[body.index(after: $0)...] }
        var out = negative ? "-" : ""
        let count = whole.count
        for (i, digit) in whole.enumerated() {
            if grouping && i > 0 && (count - i) % 3 == 0 { out += groupingSeparator }
            out.unicodeScalars.append(self.digit(digit))
        }
        if let fraction {
            out += decimalSeparator
            for digit in fraction { out.unicodeScalars.append(self.digit(digit)) }
        }
        return out
    }

    private func digit(_ ascii: Character) -> Unicode.Scalar {
        guard zero != "0", let value = ascii.wholeNumberValue, let scalar = Unicode.Scalar(zero.value + UInt32(value)) else {
            return ascii.unicodeScalars.first!
        }
        return scalar
    }
}
