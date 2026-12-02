// The scooter line-up, for the owner to say which scooter a report is about (scooters report only a numeric model
// ID). Ported from Volt's NaveeModels.java (named for what it holds, not the brand). Parity: controls-v1.json
// ("lineup"). English only: Java's search in another language (displayFold) waits for the languages.

public enum ScooterModels {
    public struct Series: Sendable {
        public let name: String
        /// English (search, the tests).
        public let about: String
        public let models: [String]
    }

    public static let series: [Series] = [
        ("UT", ["UT3 Pro", "UT3 Max", "UT5 Max", "UT5 Ultra", "UT5 Ultra X"]),
        ("NT", ["NT3 Max", "NT5 Max", "NT5 Max+", "NT5 Ultra", "NT5 Ultra X"]),
        ("XT", ["XT5 Max", "XT5 Pro", "XT5 Ultra"]),
        ("N", ["N40", "N65", "N65i", "N65i II"]),
        ("ST", ["ST3", "ST3 Pro", "ST5 Pro", "ST5 Max"]),
        ("GT", ["GT3", "GT3 Pro", "GT3 Max", "GT5 Pro", "GT5 Max"]),
        ("G", ["G5", "G5 Pro", "G5 Max"]),
        ("S", ["S2", "S40", "S60", "S65", "S65C"]),
        ("V", ["V3 Pro", "V25", "V25 Pro", "V25i Pro", "V25i Pro II", "V40", "V40 Pro", "V40i", "V40i Pro", "V40i Pro II", "V40N", "V45i",
               "V50", "V50i Pro", "V50i Pro II", "V60i Pro"]),
        ("EasyRide", ["E20 (EasyRide 20)", "E20 Lite", "E25 Go", "E25 Pro (EasyRide 25 Pro)", "E45 Pro", "E60 Pro"]),
        ("K", ["K100", "K100 Pro", "K100 Max", "K100 Plus"]),
    ].map { Series(name: $0.0, about: ControlsText.seriesAbout[$0.0]!, models: $0.1) }

    public static let maxTyped = 40

    public static func all() -> [String] { series.flatMap { $0.models } }

    /// Lower case without spaces, hyphens, underscores or brackets: "ut5max", "UT5 MAX" and "ut-5 max" all match.
    public static func fold(_ text: String?) -> String {
        guard let text else { return "" }
        // Java's \s is [ \t\n\x0B\f\r].
        let dropped: Set<Character> = [" ", "\t", "\n", "\u{0B}", "\u{0C}", "\r", "-", "_", "(", ")"]
        return String(text.lowercased().filter { !dropped.contains($0) })
    }

    /// Models whose name, or whose series' name or description, contains the query; all models for an empty one.
    public static func search(_ query: String?) -> [String] {
        let q = fold(query)
        var out: [String] = []
        for s in series {
            for m in s.models where q.isEmpty || fold(m).contains(q) || fold(s.about).contains(q) || fold(s.name + "series").hasPrefix(q) {
                out.append(m)
            }
        }
        return out
    }

    /// The listed model this text names exactly (ignoring case and spacing), or nil.
    public static func exact(_ text: String?) -> String? {
        let q = fold(text)
        if q.isEmpty { return nil }
        for m in all() where fold(m) == q || fold(withoutBrackets(m)) == q { return m }
        return nil
    }
    /// Java's replaceAll("\\s*\\(.*\\)", ""): the bracketed part (greedy, to the last ")") and the spaces before it.
    private static func withoutBrackets(_ m: String) -> String {
        guard let open = m.firstIndex(of: "("), let close = m.lastIndex(of: ")"), open < close else { return m }
        var start = open
        while start > m.startIndex, m[m.index(before: start)].isWhitespace { start = m.index(before: start) }
        return String(m[..<start]) + String(m[m.index(after: close)...])
    }

    public static func seriesOf(_ model: String) -> Series? { series.first { $0.models.contains(model) } }

    /// A write-in name, trimmed to printable text and a short length; "" when nothing usable is left.
    public static func typed(_ text: String?) -> String {
        guard let text else { return "" }
        var scalars = String.UnicodeScalarView()
        var lastSpace = false
        for u in text.unicodeScalars {
            // \p{Cntrl} becomes a space, then \s+ collapses to one space.
            let space = u.value < 0x20 || u.value == 0x7f || u == " "
            if space { if !lastSpace { scalars.append(" ") }; lastSpace = true } else { scalars.append(u); lastSpace = false }
        }
        let clean = javaTrim(String(scalars))
        let utf16 = Array(clean.utf16)
        return utf16.count > maxTyped ? javaTrim(String(decoding: utf16[0..<maxTyped], as: UTF16.self)) : clean
    }
    private static func javaTrim(_ s: String) -> String {
        var u = Array(s.utf16)
        while let f = u.first, f <= 0x20 { u.removeFirst() }
        while let l = u.last, l <= 0x20 { u.removeLast() }
        return String(decoding: u, as: UTF16.self)
    }

    /// What the owner said this scooter is: a listed model, a name they typed, or not sure.
    public struct Choice: Equatable, Sendable {
        public enum Source: String, Sendable { case list = "LIST", typed = "TYPED", unsure = "UNSURE" }
        public let source: Source
        public let name: String
        public static func listed(_ model: String) -> Choice? { seriesOf(model) == nil ? nil : Choice(source: .list, name: model) }
        /// A typed name that matches a listed model counts as picking it.
        public static func typedName(_ text: String?) -> Choice {
            if let match = exact(text) { return Choice(source: .list, name: match) }
            let clean = typed(text)
            return clean.isEmpty ? unsure : Choice(source: .typed, name: clean)
        }
        public static let unsure = Choice(source: .unsure, name: "")
        public var known: Bool { source != .unsure }
    }
}
