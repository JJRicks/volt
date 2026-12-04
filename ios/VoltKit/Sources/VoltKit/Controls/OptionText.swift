// Control option names in the shown language (ScooterCommands.shown, Feature.optionLabel and valueText,
// FeatureVariant.text). The catalogue's options and value labels stay English (they're data: logs, guided tests, the
// Off match); a screen shows them through here. A catalogue option's English ("Ice blue", "Always on", "Miles / mph")
// shows through its catalog entry (ScooterCommands.Options), and the English of a number template filled with the one
// number it holds ("25 km/h", "80%", "80 %", "6 hours", "Sound 2", "Default (80%)") through that template. Anything else
// (the scooter's own names: Eco, Turbo) shows as it is.
// Parity: ios/Parity/option-text-v1.json (tests/ParityExportOptionText.java).

public enum OptionText {
    /// A catalog message: its key, a plural's quantity, and its arguments in placeholder order (Android's Msg).
    public struct Message: Equatable, Sendable {
        public let key: String
        public let quantity: Int64?
        public let args: [Arg]

        public init(_ key: String, quantity: Int64? = nil, _ args: [Arg] = []) {
            self.key = key
            self.quantity = quantity
            self.args = args
        }

        /// The text in a language (Msg.render; a message argument renders in the same language).
        public func render(language: String = TextCatalog.language) -> String {
            let filled: [TextArg] = args.map { $0.textArg(language: language) }
            return TextCatalog.render(key, language: language, quantity: quantity, args: filled)
        }
    }

    /// One argument: text, a whole number, or another message.
    public indirect enum Arg: Equatable, Sendable {
        case text(String)
        case number(Int64)
        case message(Message)

        func textArg(language: String) -> TextArg {
            switch self {
            case .text(let s): return .text(s)
            case .number(let n): return .number(n)
            case .message(let m): return .text(m.render(language: language))
            }
        }
    }

    /// ScooterCommands.Options.IDS: the catalogue's option words, in Android's order.
    public static let optionKeys = ["common_off", "common_on", "controls_option_low", "controls_option_medium", "controls_option_high",
                                    "controls_option_miles", "controls_option_kilometers", "controls_option_theoretical",
                                    "controls_option_actual_riding", "controls_option_d_mode_estimate", "controls_option_sport_estimate",
                                    "controls_option_eco_estimate", "controls_option_single_motor", "controls_option_dual_motor",
                                    "controls_option_always_on", "controls_option_follow_headlights", "controls_option_breathing",
                                    "controls_option_follow_headlight", "controls_option_ice_blue", "controls_option_red",
                                    "controls_option_blue", "controls_option_green", "controls_option_purple", "controls_option_rainbow"]

    /// Options.BY_ENGLISH: each option key by its English text (no two share one).
    static let byEnglish: [String: String] = {
        var map: [String: String] = [:]
        for key in optionKeys {
            let english = TextCatalog.render(key, language: "en")
            // Options.BY_ENGLISH refuses two keys with one English (the parity cases check the keys are Android's).
            if map[english] == nil { map[english] = key }
        }
        return map
    }()

    /// ScooterCommands.shown's message for an English option or value label; nil when it shows as it is (verbatim).
    public static func message(_ english: String) -> Message? {
        if let key = byEnglish[english] { return Message(key) }
        let n = number(english)
        guard n >= 0 else { return nil }
        let digits = String(n)
        let percent = Message("fmt_percent", [.text(digits)])
        let candidates: [Message] = [
            Message("fmt_quantity", [.text(digits), .message(Message("units_kmh"))]),
            percent,
            Message("controls_option_percent_spaced", [.text(digits)]),
            Message("controls_option_hours", quantity: n, [.text(digits)]),
            Message("controls_option_sound", [.text(digits)]),
            Message("controls_option_default", [.message(percent)]),
        ]
        for candidate in candidates where candidate.render(language: "en") == english { return candidate }
        // Msg.verbatim(digits): the bare number, which shows as it is.
        return nil
    }

    /// ScooterCommands.shown: the English option or value label in the shown language.
    public static func shown(_ english: String) -> String {
        message(english)?.render() ?? english
    }

    /// ScooterCommands.number: the one run of digits in the text, or -1 with none, more than one, or past Int32.
    static func number(_ text: String) -> Int64 {
        var n: Int64 = -1
        var runs = 0
        var inRun = false
        for unit in text.utf16 {
            // Java's Character.isDigit and Character.digit(c, 10) on each UTF-16 unit: a decimal digit (Nd) of any script.
            let value: Int64? = Unicode.Scalar(unit).flatMap { scalar in
                scalar.properties.generalCategory == .decimalNumber ? scalar.properties.numericValue.map { Int64($0) } : nil
            }
            let digit = value != nil
            if digit && !inRun { runs += 1; n = 0 }
            if let value { n = n * 10 + value }
            if n > Int64(Int32.max) { return -1 }
            inRun = digit
        }
        return runs == 1 ? n : -1
    }
}

extension ScooterCommands.Feature {
    /// Feature.optionLabel: option `index`'s name in the shown language (options keep the English).
    public func optionLabel(_ index: Int) -> String { OptionText.shown(options[index]) }

    /// Feature.valueText: valueLabel in the shown language.
    public func valueText(_ value: Int) -> String { OptionText.shown(valueLabel(value)) }
}

extension FeatureVariant {
    /// FeatureVariant.text: label(value) in the shown language; label keeps the English (guided-test notes, logs).
    public func text(_ value: Int) -> String { OptionText.shown(label(value)) }
}
