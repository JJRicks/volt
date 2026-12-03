// Ports of LearnedCurveChart.java (What Volt has learned about one charger: a learned curve's Summary as the card draws
// and words it) and LearnedCurveWords.java (the catalog's words for it, LearnedCurveCard.Words). Pure: the card hands in
// ChargeLibrary's learning snapshot summaries (Curve.summary) and draws the runs, minutes and words that come back.
import Foundation

public struct LearnedCurveChart: Sendable {
    public typealias Coverage = ChargeSessionStore.Summary.Coverage

    /// A stretch of percents [from, to), 0 to 100.
    public struct Run: Equatable, Sendable, CustomStringConvertible {
        public let from, to: Int
        public let coverage: Coverage
        public init(from: Int, to: Int, coverage: Coverage) { self.from = from; self.to = to; self.coverage = coverage }
        public var length: Int { to - from }
        public var description: String { "\(coverage.rawValue) \(from)-\(to)" }
    }
    /// Where a gap is (LearnedCurveChart.Where).
    public enum Where: String, Sendable { case below = "BELOW", above = "ABOVE", between = "BETWEEN", temperature = "TEMPERATURE", disagree = "DISAGREE" }
    public struct Gap: Equatable, Sendable, CustomStringConvertible {
        public let `where`: Where
        public let from, to: Int
        public var description: String { "\(`where`.rawValue) \(from)-\(to)" }
    }
    /// Why a curve with recordings has no usable percent.
    public enum Why: String, Sendable { case disagree = "DISAGREE", temperature = "TEMPERATURE", tooLittle = "TOO_LITTLE" }
    /// Inside gaps and disagreeing stretches listed by name each; the rest are counted.
    public static let LISTED = 2
    /// Learned minutes under which a percent inside the jump is drawn as the jump (ChargeSessionStore.JUMP_HELD_MS).
    public static let JUMP_BRISK = Double(ChargeSessionStore.JUMP_HELD_MS) / 60000
    /// The speed axis' room over the slowest learned 1%.
    public static let HEADROOM = 1.05
    static let NICE: [Double] = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]

    public let charger: ChargeSessionStore.Charger
    /// Recordings behind the curve (Summary.qualifiedSessions).
    public let recordings: Int
    /// Minutes for each 1%, 0% to 99%, as drawn; NaN where nothing usable is learned, or the percent is drawn as the jump.
    public let minutes: [Double]
    /// Equal coverage in a row, 0% to 100%, in order.
    public let runs: [Run]
    /// Stretches with usable minutes (one recording or two agreeing), in order.
    public let learned: [Run]
    /// The words' gaps: below, the listed inside gaps, above, the listed too cold or hot stretches, then the listed disagreeing ones.
    public let gaps: [Gap]
    /// Gaps past LISTED of each kind, not in gaps.
    public let unlisted: Int
    /// The lowest finish recording's start, rounded down to a whole percent; -1 for none.
    public let finishFrom: Int
    /// The top of the speed axis (niceCeiling over the largest learned minutes plus headroom); 0 for none.
    public let scaleMax: Double
    /// The percent of the slowest learned 1%; -1 for none.
    public let slowest: Int
    /// The top learned stretch's minutes to full when it reaches 100%, else NaN; from toFullFrom (-1 for none).
    public let toFullMinutes: Double
    public let toFullFrom: Int
    /// Whether a recording measured some percent outside the fast charger's learning temperatures.
    public let outsideTemperature: Bool
    /// The scooter's own percent jump; -1 for none.
    public let jumpFrom, jumpTo: Int
    /// Per percent, 0% to 99%: a recording measured it outside the learning temperatures.
    public let outsideAt: [Bool]

    init(_ summary: ChargeSessionStore.Summary) {
        charger = summary.charger; recordings = summary.qualifiedSessions
        let jumps = summary.jumpFrom >= 0 && summary.jumpTo > summary.jumpFrom && summary.jumpTo <= 100
        let jumpFrom = jumps ? summary.jumpFrom : -1, jumpTo = jumps ? summary.jumpTo : -1
        self.jumpFrom = jumpFrom; self.jumpTo = jumpTo
        var minutes = [Double](repeating: .nan, count: 100)
        var outsideAt = [Bool](repeating: false, count: 100)
        var all: [Run] = []
        var start = 0
        var current: Coverage?
        var largest = 0.0
        var slow = -1
        var outside = false
        for bin in 0..<100 {
            let b: ChargeSessionStore.Summary.Bin? = bin < summary.bins.count ? summary.bins[bin] : nil
            var coverage: Coverage = b?.coverage ?? .none
            var usable = false
            if let b, Self.usable(coverage), let m = b.minutes, m.isFinite, m > 0 { usable = true }
            if !usable && Self.usable(coverage) { coverage = .none }
            if coverage == .jump && !jumps { coverage = .none }
            // Drawn as the jump (owner's pick, option B): a percent inside the jump passed briskly too is part of the jump
            // on the strip and draws no speed. The Summary and every estimate keep it as learned.
            if usable && jumps && bin > jumpFrom && bin < jumpTo && b!.minutes! < Self.JUMP_BRISK { usable = false; coverage = .jump }
            minutes[bin] = usable ? b!.minutes! : .nan
            outsideAt[bin] = b?.outsideTemperature ?? false
            outside = outside || outsideAt[bin]
            if usable && b!.minutes! > largest { largest = b!.minutes!; slow = bin }
            if coverage != current {
                if let current { all.append(Run(from: start, to: bin, coverage: current)) }
                start = bin; current = coverage
            }
        }
        all.append(Run(from: start, to: 100, coverage: current!))
        self.minutes = minutes; self.outsideAt = outsideAt
        runs = all; slowest = slow; outsideTemperature = outside
        scaleMax = largest > 0 ? Self.niceCeiling(largest * Self.HEADROOM) : 0
        var stretches: [Run] = []
        for run in all where Self.usable(run.coverage) {
            if let last = stretches.last, last.to == run.from {
                stretches[stretches.count - 1] = Run(from: last.from, to: run.to, coverage: .provisional)
            } else {
                stretches.append(Run(from: run.from, to: run.to, coverage: .provisional))
            }
        }
        learned = stretches
        var words: [Gap] = []
        var hidden = 0
        if !stretches.isEmpty {
            // Each gap is a stretch no recording covers (NONE) and nothing more; a NONE run splits where its percents
            // change between measured-too-cold-or-hot and missing.
            var above: Gap?
            var inside = 0, temperature = 0
            var outsideWords: [Gap] = []
            for run in all where run.coverage == .none {
                var from = run.from
                while from < run.to {
                    let measured = outsideAt[from]
                    var to = from + 1
                    while to < run.to && outsideAt[to] == measured { to += 1 }
                    if measured {
                        if temperature < Self.LISTED { outsideWords.append(Gap(where: .temperature, from: from, to: to)) } else { hidden += 1 }
                        temperature += 1
                    } else if from == 0 {
                        words.append(Gap(where: .below, from: 0, to: to))
                    } else if to == 100 {
                        above = Gap(where: .above, from: from, to: 100)
                    } else {
                        if inside < Self.LISTED { words.append(Gap(where: .between, from: from, to: to)) } else { hidden += 1 }
                        inside += 1
                    }
                    from = to
                }
            }
            if let above { words.append(above) }
            words.append(contentsOf: outsideWords)
        }
        var disagree = 0
        for run in all where run.coverage == .disagreeing {
            if disagree < Self.LISTED { words.append(Gap(where: .disagree, from: run.from, to: run.to)) } else { hidden += 1 }
            disagree += 1
        }
        gaps = words
        unlisted = hidden
        var finish = -1
        for at in summary.finishStarts where at.isFinite && at >= 0 && at < 100 { finish = Int(at.rounded(.down)); break }
        finishFrom = finish
        if let top = stretches.last, top.to == 100 {
            var total = 0.0
            for bin in top.from..<100 { total += minutes[bin] }
            toFullMinutes = total; toFullFrom = top.from
        } else {
            toFullMinutes = .nan; toFullFrom = -1
        }
    }

    /// The chart of one learned curve; nil for none.
    public static func of(_ summary: ChargeSessionStore.Summary?) -> LearnedCurveChart? { summary.map(LearnedCurveChart.init) }

    /// The charts to show, stock first: one per charger with a curve that has a recording; empty when nothing is learned.
    public static func of(_ summaries: [ChargeSessionStore.Summary?]?) -> [LearnedCurveChart] {
        guard let summaries else { return [] }
        var charts: [LearnedCurveChart] = []
        for charger in ChargeSessionStore.Charger.allCases {
            for summary in summaries {
                if let summary, summary.charger == charger, summary.qualifiedSessions > 0 { charts.append(LearnedCurveChart(summary)) }
            }
        }
        return charts
    }

    /// Why nothing is usable (only for a chart with none).
    public func why() -> Why {
        for run in runs where run.coverage == .disagreeing { return .disagree }
        return outsideTemperature ? .temperature : .tooLittle
    }
    public func any() -> Bool { !learned.isEmpty }
    public func learnedFrom() -> Int { learned.first?.from ?? -1 }
    public func learnedTo() -> Int { learned.last?.to ?? -1 }
    public func jumps() -> Bool { jumpFrom >= 0 }
    /// Coverage kinds the strip shows, in the legend's order, each once.
    public func legend() -> [Coverage] {
        var shown: [Coverage] = []
        for kind in [Coverage.none, .provisional, .robust, .disagreeing, .jump] where runs.contains(where: { $0.coverage == kind }) {
            shown.append(kind)
        }
        return shown
    }
    /// A change worth redrawing: what the card shows, as one string (Java's exact text).
    public func signature() -> String {
        let runList = runs.map(\.description).joined(separator: ", ")
        var parts: [String] = [charger.rawValue, String(recordings), String(finishFrom), "[" + runList + "]" + String(outsideTemperature), String(jumpFrom) + "-" + String(jumpTo)]
        parts.append(outsideAt.map { $0 ? "1" : "0" }.joined())
        var out = parts.joined(separator: ":")
        for m in minutes { out += "," + (m.isNaN ? "-" : String(ChargeViewJava.round(m * 100))) }
        return out
    }

    static func usable(_ coverage: Coverage) -> Bool { coverage == .provisional || coverage == .robust }

    /// The smallest NICE step times a power of ten at or above value (value > 0): 13.9 gives 15, 9.4 gives 10.
    /// Uses log10 and pow (exact for these powers of ten on both platforms' libm; the cases check it).
    public static func niceCeiling(_ value: Double) -> Double {
        let power = pow(10, log10(value).rounded(.down))
        for step in NICE where step * power >= value - 1e-9 * power { return Double(ChargeViewJava.round(step * power * 1e6)) / 1e6 }
        return 10 * power
    }
}

/// The catalog's words for Charge history & recordings' What Volt has learned cards (LearnedCurveWords.java, Android's
/// LearnedCurveCard.Words), in the shown language.
public enum LearnedCurveWords {
    public typealias Coverage = ChargeSessionStore.Summary.Coverage
    public static func title(_ charger: ChargeSessionStore.Charger) -> String {
        TextCatalog.string(charger == .highSpeed ? "stats_charge_high_speed_charger" : "stats_charge_stock_charger")
    }
    /// "From 2 recordings".
    public static func recordings(_ count: Int) -> String { TextCatalog.plural("more_learned_recordings", count, count) }
    /// The speed axis' name: "Minutes per 1%".
    public static func axis() -> String { TextCatalog.string("more_learned_axis") }
    /// The axis' top value: "5 min" (whole, or one decimal: niceCeiling's steps).
    public static func minutes(_ value: Double) -> String { minutes(value, locale: formatLocale()) }
    /// With the locale Java's Fmt.decimal(Locale.getDefault(), …) formats in: "2.5 min", "2,5 min" (#723 review F05).
    public static func minutes(_ value: Double, locale: Locale) -> String {
        let whole = abs(value - value.rounded(.toNearestOrEven)) < 1e-6
        return TextCatalog.string("stats_charge_duration_minutes", whole ? String(ChargeViewJava.round(value)) : decimal(value, 1, locale))
    }
    /// Fmt.locale(Locale.getDefault()): the phone's locale while English is shown (Fmt.legacy()), else the shown
    /// language's display locale (Fmt.displayLocale).
    static func formatLocale() -> Locale {
        let shown = TextCatalog.language
        return shown == "en" ? Locale.current : DisplayLocale.locale(language: shown, current: Locale.current)
    }
    /// Fmt.decimal: String.format(locale, "%.Nf", value): Java's half-up rounding, the locale's decimal separator, no grouping.
    static func decimal(_ value: Double, _ decimals: Int, _ locale: Locale) -> String {
        let text = JavaFormat.fixed(value, decimals)
        let separator = locale.decimalSeparator ?? "."
        return separator == "." ? text : text.replacingOccurrences(of: ".", with: separator)
    }
    /// An axis label: "50%".
    public static func percent(_ value: Int) -> String { TextCatalog.string("fmt_percent", String(value)) }
    /// The legend's name for a kind of coverage.
    public static func kind(_ kind: Coverage) -> String {
        switch kind {
        case .provisional: return TextCatalog.string("more_learned_kind_one")
        case .robust: return TextCatalog.string("more_learned_kind_agree")
        case .disagreeing: return TextCatalog.string("more_learned_kind_disagree")
        case .jump: return TextCatalog.string("more_learned_kind_jump")
        case .none: return TextCatalog.string("more_learned_kind_none")
        }
    }
    public static func finish() -> String { TextCatalog.string("more_learned_kind_finish") }
    /// "Learned 18–100%".
    public static func learned(_ from: Int, _ to: Int) -> String { TextCatalog.string("more_learned_span", String(from), String(to)) }
    /// "A finish recording from 46%".
    public static func finishFrom(_ from: Int) -> String { TextCatalog.string("more_learned_finish_from", String(from)) }
    /// "The scooter's % jumps from 83% to 95%".
    public static func jump(_ from: Int, _ to: Int) -> String { TextCatalog.string("more_learned_jump", String(from), String(to)) }
    public static func gap(_ gap: LearnedCurveChart.Gap) -> String {
        switch gap.where {
        case .below: return TextCatalog.string("more_learned_gap_below", String(gap.to))
        case .above: return TextCatalog.string("more_learned_gap_above", String(gap.from))
        case .disagree: return TextCatalog.string("more_learned_gap_disagree", String(gap.from), String(gap.to))
        case .temperature: return TextCatalog.string("more_learned_gap_temperature", String(gap.from), String(gap.to))
        case .between: return TextCatalog.string("more_learned_gap_between", String(gap.from), String(gap.to))
        }
    }
    /// "And 2 more gaps".
    public static func more(_ count: Int) -> String { TextCatalog.plural("more_learned_gap_more", count, count) }
    /// "From 18% to full: 3 h 10 min".
    public static func toFull(_ from: Int, _ minutes: Double) -> String {
        let whole = ChargeViewJava.round(minutes)
        let duration = whole >= 60 ? TextCatalog.string("stats_charge_duration_hours", String(whole / 60), String(whole % 60))
            : TextCatalog.string("stats_charge_duration_minutes", String(whole))
        return TextCatalog.string("more_learned_to_full", String(from), duration)
    }
    /// Spoken coverage: "1 recording, 18 to 45%".
    public static func spokenRun(_ kind: Coverage, _ from: Int, _ to: Int) -> String {
        TextCatalog.string("more_learned_spoken_run", self.kind(kind), String(from), String(to))
    }
    public static func emptyTitle() -> String { TextCatalog.string("more_learned_empty_title") }
    public static func empty() -> String { TextCatalog.string("more_learned_empty") }
    public static func unusable() -> String { TextCatalog.string("more_learned_none_usable") }
    public static func temperature() -> String { TextCatalog.string("more_learned_temperature") }
    public static func tooLittle() -> String { TextCatalog.string("more_learned_too_little") }
}
