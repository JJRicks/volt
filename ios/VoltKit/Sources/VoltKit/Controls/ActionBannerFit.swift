// ActionBannerFit.java's banner rule (the "Last seen (disconnected)" banner with Connect, and every row built the same
// way): the pill always shows its whole label at its own padding, and sits beside the banner's words while their
// longest word still fits on a line beside it; otherwise it goes under the words, so neither the label nor a word is
// cut. Pure; checked against the Java in ios/Parity/controls-ui-v1.json ("actionBannerFit").

public enum ActionBannerFit {
    /// The pill's own padding a side (pt = dp): the label never comes closer to the pill's ends.
    public static let pillPad: Double = 16
    /// The pill's narrowest, so a short label still reads as a button.
    public static let pillMin: Double = 64
    /// The gap between the words and the pill beside them.
    public static let gap: Double = 8

    /// The pill's width for a label `label` wide: the label with its padding, never under the pill's narrowest.
    public static func pill(_ label: Double, pad: Double = pillPad, minimum: Double = pillMin) -> Double {
        Swift.max(Swift.max(0, minimum), Swift.max(0, label) + 2 * Swift.max(0, pad))
    }

    /// The widest single word of a text (split at white space), measured by `width`; 0 for an empty text.
    public static func longestWord(_ text: String, width: (String) -> Double) -> Double {
        var widest: Double = 0
        for word in text.split(whereSeparator: { $0.isWhitespace }) where !word.isEmpty {
            widest = Swift.max(widest, width(String(word)))
        }
        return widest
    }

    /// The text's longest word (the one longestWord measures widest): what a layout measures for the decision.
    public static func longestWordText(_ text: String, width: (String) -> Double) -> String {
        var widest: (word: String, width: Double) = ("", 0)
        for word in text.split(whereSeparator: { $0.isWhitespace }) where !word.isEmpty {
            let w = width(String(word))
            if w > widest.width { widest = (String(word), w) }
        }
        return widest.word
    }

    /// Whether the pill goes under the words: the room beside it (less the pill and the gap) is narrower than the words'
    /// longest word. Words that fit beside it wrap there as they need.
    public static func actionBelow(room: Double, pill: Double, gap: Double = gap, longestWord: Double) -> Bool {
        room - Swift.max(0, pill) - Swift.max(0, gap) < longestWord
    }
}
