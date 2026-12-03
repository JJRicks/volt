// Port of RidingChipFit.java: how many riding-mode chips a row (or Trace's column) can show, and how tight they must get
// to do it. A narrow row gives up its decoration before it gives up a reading: letter spacing, then the names shorten
// (full, short, icon), then decorative icons, then padding, and only then the last chip. The rung applies to the whole
// row. Text is never shrunk or broken: a chip shows whole or not at all, and nothing here returns a text scale for a
// fit. Measured widths go in as numbers (closures), decisions come out.
//
// Marks: [chip][step], nil where a chip has no such step; a chip with no names at all is nil; a chip that names itself
// lists only its decorative icon (iconMark). Contents: each chip's content id.

public struct RidingChipFit: Equatable, Sendable {
    public static let FULL = 0, NO_SPACING = 1, SHORT_NAMES = 2, ICON_NAMES = 3, NO_ICONS = 4, TIGHT = 5, RUNGS = 6
    public static let NAME_FULL = 0, NAME_SHORT = 1, NAME_ICON = 2

    /// A chip's whole width at a rung and name step (-1 for a chip without names).
    public typealias Widths = (_ chip: Int, _ rung: Int, _ step: Int) -> Int
    public typealias Marks = [[String?]?]

    /// How many chips show; a later chip is lower priority.
    public let count: Int
    /// The rung the shown chips use.
    public let rung: Int
    /// Which chips show, by position.
    public let shown: [Bool]
    /// Each shown chip's name step at that rung; -1 for the rest.
    public let steps: [Int]
    /// The chips shown in their compact form.
    public let compact: [Bool]

    init(_ count: Int, _ rung: Int, _ shown: [Bool], _ steps: [Int], _ compact: [Bool]? = nil) {
        self.count = count; self.rung = rung; self.shown = shown; self.steps = steps
        self.compact = compact ?? [Bool](repeating: false, count: shown.count)
    }

    /// True when a chip showing its compact form must be fitted again because its full value changed.
    public static func refitsCompact(_ compactShown: Bool, _ was: String?, _ now: String?) -> Bool { compactShown && was != now }

    /// A row or column where some chips have a compact form (see the Java).
    public static func stepping(_ marks: Marks, _ contents: [String?], full: @escaping Widths, compact: @escaping Widths, canStep: [Bool]?,
                                stacked: Bool, gap: Int, room: Int) -> RidingChipFit {
        stepping(marks.count, fitter(marks, contents, stacked, gap, room), full, compact, canStep, false)
    }
    /// stepping, then every chip with a compact form tries it when more chips show that way.
    public static func steadyStepping(_ marks: Marks, _ contents: [String?], full: @escaping Widths, compact: @escaping Widths, canStep: [Bool]?,
                                      stacked: Bool, gap: Int, room: Int) -> RidingChipFit {
        stepping(marks.count, fitter(marks, contents, stacked, gap, room), full, compact, canStep, true)
    }

    typealias Fitter = (@escaping Widths) -> RidingChipFit
    private static func fitter(_ marks: Marks, _ contents: [String?], _ stacked: Bool, _ gap: Int, _ room: Int) -> Fitter {
        { w in stacked ? column(marks, contents, w, room) : row(marks, contents, w, gap, room) }
    }

    private static func stepping(_ of: Int, _ fitter: Fitter, _ full: @escaping Widths, _ compact: @escaping Widths, _ canStep: [Bool]?,
                                 _ steady: Bool) -> RidingChipFit {
        let plain = fitter(full)
        guard let canStep else { return plain }
        var dropped = [Bool](repeating: false, count: of), every = [Bool](repeating: false, count: of)
        for chip in 0..<of { every[chip] = canStep[chip]; dropped[chip] = canStep[chip] && !plain.shown[chip] }
        var fit = count(dropped) == 0 ? plain : withCompact(fitter, full, compact, dropped)
        if steady && count(every) > count(dropped) && fit.count < of {
            let all = withCompact(fitter, full, compact, every)
            if all.count > fit.count { fit = all }
        }
        return fit
    }

    private static func withCompact(_ fitter: Fitter, _ full: @escaping Widths, _ compact: @escaping Widths, _ use: [Bool]) -> RidingChipFit {
        let fit = fitter { chip, rung, step in use[chip] ? compact(chip, rung, step) : full(chip, rung, step) }
        let shownCompact = (0..<use.count).map { use[$0] && fit.shown[$0] }
        return RidingChipFit(fit.count, fit.rung, fit.shown, fit.steps, shownCompact)
    }

    static func first(_ count: Int, _ of: Int) -> [Bool] { (0..<of).map { $0 < count } }
    static func count(_ set: [Bool]) -> Int { set.filter { $0 }.count }

    /// Each chip's name step at a rung against the chips in set; -1 outside it.
    public static func steps(_ marks: Marks, _ contents: [String?], _ set: [Bool], _ rung: Int) -> [Int] {
        (0..<marks.count).map { set[$0] ? nameStep(marks, contents, set, $0, rung) : -1 }
    }

    /// A row with fixed widths ([rung][chip]) and no names to work out.
    public static func choose(_ widths: [[Int]], gap: Int, room: Int) -> RidingChipFit {
        let of = widths[FULL].count
        return row([[String?]?](repeating: nil, count: of), [String?](repeating: nil, count: of), { chip, rung, _ in widths[rung][chip] }, gap, room)
    }

    /// Keeps as many chips as fit at any rung, and among those takes the widest rung.
    public static func row(_ marks: Marks, _ contents: [String?], _ widths: Widths, _ gap: Int, _ room: Int) -> RidingChipFit {
        let of = marks.count
        var count = of
        while count > 0 {
            let set = first(count, of)
            for rung in FULL..<RUNGS {
                let steps = steps(marks, contents, set, rung)
                var used = Int64(gap) * (Int64(count) - 1)
                for chip in 0..<count { used += Int64(widths(chip, rung, steps[chip])) }
                if used <= Int64(room) { return RidingChipFit(count, rung, set, steps) }
            }
            count -= 1
        }
        let none = first(0, of)
        return RidingChipFit(0, FULL, none, steps(marks, contents, none, FULL))
    }

    /// A column with fixed widths and no names to work out.
    public static func stack(_ widths: [[Int]], room: Int) -> RidingChipFit {
        let of = widths[FULL].count
        return column([[String?]?](repeating: nil, count: of), [String?](repeating: nil, count: of), { chip, rung, _ in widths[rung][chip] }, room)
    }

    /// Chips stacked in a column (Trace's), each as wide as room at most.
    public static func column(_ marks: Marks, _ contents: [String?], _ widths: Widths, _ room: Int) -> RidingChipFit {
        column(marks, contents, widths, room, Int.max)
    }

    private static func widestColumnRung(_ marks: Marks, _ contents: [String?], _ widths: Widths, _ set: [Bool], _ room: Int) -> Int {
        if count(set) == 0 { return FULL }
        for rung in FULL..<RUNGS {
            let steps = steps(marks, contents, set, rung)
            var all = true
            var chip = 0
            while chip < set.count && all { all = !set[chip] || widths(chip, rung, steps[chip]) <= room; chip += 1 }
            if all { return rung }
        }
        return -1
    }

    /// The step of the name ladder a rung asks for.
    public static func nameStep(_ rung: Int) -> Int { rung <= NO_SPACING ? NAME_FULL : rung == SHORT_NAMES ? NAME_SHORT : NAME_ICON }

    /// The name step a chip takes at a rung (see the Java); -1 for a chip without names. set nil: every chip.
    public static func nameStep(_ marks: Marks, _ contents: [String?], _ set: [Bool]?, _ chip: Int, _ rung: Int) -> Int {
        guard let own = marks[chip], own.count > NAME_FULL, own[NAME_FULL] != nil else { return -1 }
        var step = Swift.min(nameStep(rung), own.count - 1)
        while step > NAME_FULL && (own[step] == nil || taken(marks, contents, set, chip, own[step]!, rung)) { step -= 1 }
        return step
    }

    private static func taken(_ marks: Marks, _ contents: [String?], _ set: [Bool]?, _ chip: Int, _ mark: String, _ rung: Int) -> Bool {
        for other in 0..<marks.count {
            guard other != chip, let theirs = marks[other] else { continue }
            if let set, !set[other] { continue }
            if contents[other] != nil && contents[other] == contents[chip] { continue }
            let decorative = theirs.count <= NAME_FULL || theirs[NAME_FULL] == nil
            if decorative && rung >= NO_ICONS { continue }
            for m in theirs where m == mark { return true }
        }
        return false
    }

    /// A mark for an icon, apart from any name a translation could give.
    public static func iconMark(_ key: String?) -> String? { key.map { "\u{0000}icon:" + $0 } }

    // ---------------------------------------------------------------- the steady row

    public static let SIZE_NORMAL = 0, SIZE_MEDIUM = 1, SIZE_LARGE = 2, SIZES = 3
    /// Each size's scale of the three-chip text and icons: a larger chip text where it costs no chip and no name, never
    /// smaller than the three-chip size (the Java's float values).
    public static let SIZE_SCALE: [Float] = [1, 1.2, 1.4]

    public static func largestSize(_ filled: Int) -> Int { filled <= 1 ? SIZE_LARGE : filled == 2 ? SIZE_MEDIUM : SIZE_NORMAL }

    public typealias SizedWidths = (_ size: Int, _ chip: Int, _ rung: Int, _ step: Int) -> Int

    public struct Sized: Equatable, Sendable {
        public let size: Int
        public let fit: RidingChipFit
    }

    /// A row fitted at the largest size it may use that shows as much as the three-chip size would.
    public static func sized(_ marks: Marks, _ contents: [String?], full: @escaping SizedWidths, compact: @escaping SizedWidths, canStep: [Bool]?,
                             largest: Int, gap: Int, room: Int) -> Sized {
        func at(_ w: @escaping SizedWidths, _ size: Int) -> Widths { { chip, rung, step in w(size, chip, rung, step) } }
        let base = steadyStepping(marks, contents, full: at(full, SIZE_NORMAL), compact: at(compact, SIZE_NORMAL), canStep: canStep,
                                  stacked: false, gap: gap, room: room)
        var size = Swift.min(largest, SIZES - 1)
        while size > SIZE_NORMAL {
            let fit = steadyStepping(marks, contents, full: at(full, size), compact: at(compact, size), canStep: canStep, stacked: false, gap: gap, room: room)
            if fit.shown == base.shown && fit.rung <= base.rung && count(fit.compact) <= count(base.compact) { return Sized(size: size, fit: fit) }
            size -= 1
        }
        return Sized(size: SIZE_NORMAL, fit: base)
    }

    /// The shown chips' widths once they fill the row: each takes an equal part of what's left (the first the odd pixels).
    public static func spread(_ widths: [Int], gap: Int, room: Int) -> [Int] {
        var out = widths
        let n = widths.count
        if n == 0 { return out }
        var used = Int64(gap) * (Int64(n) - 1)
        for w in widths { used += Int64(w) }
        let extra = Int64(room) - used
        if extra <= 0 || room == Int(Int32.max) { return out }
        let each = extra / Int64(n), odd = extra % Int64(n)
        for i in 0..<n { out[i] += Int(each + (Int64(i) < odd ? 1 : 0)) }
        return out
    }

    /// How many chips of one height stack in a column this tall (Int32.max for no height).
    public static func stackable(chipHeight: Int, gap: Int, height: Int) -> Int {
        if chipHeight <= 0 { return Int(Int32.max) }
        if height < chipHeight { return 0 }
        return 1 + (height - chipHeight) / Swift.max(1, chipHeight + gap)
    }

    /// column with at most limit chips.
    public static func column(_ marks: Marks, _ contents: [String?], _ widths: Widths, _ room: Int, _ limit: Int) -> RidingChipFit {
        let of = marks.count
        var set = [Bool](repeating: false, count: of)
        for chip in 0..<of {
            if count(set) >= limit { break }
            set[chip] = true
            if widestColumnRung(marks, contents, widths, set, room) < 0 { set[chip] = false }
        }
        let rung = Swift.max(FULL, widestColumnRung(marks, contents, widths, set, room))
        return RidingChipFit(count(set), rung, set, steps(marks, contents, set, rung))
    }

    /// steadyStepping for a column of at most limit chips.
    public static func steppingColumn(_ marks: Marks, _ contents: [String?], full: @escaping Widths, compact: @escaping Widths, canStep: [Bool]?,
                                      room: Int, limit: Int) -> RidingChipFit {
        stepping(marks.count, { w in column(marks, contents, w, room, limit) }, full, compact, canStep, true)
    }

    // ---------------------------------------------------------------- forms, samples and what a chip keeps

    public static let FORM_FULL = 0, FORM_TIGHT = 1, FORM_COMPACT = 2, FORMS = 3

    public static func form(_ rung: Int, _ compactPlanned: Bool) -> Int { compactPlanned ? FORM_COMPACT : rung == TIGHT ? FORM_TIGHT : FORM_FULL }

    /// The text a chip draws in a form (see the Java).
    public static func drawn(_ form: Int, _ full: String?, _ tight: String?, _ compact: String?) -> String? {
        if form == FORM_COMPACT { return compact == nil ? full : nil }
        if form == FORM_TIGHT, let tight { return tight }
        return full
    }

    /// True when a value drawn in a form is wider than every sample of that form.
    public static func widens(_ drawnWidth: Float, _ form: Int, _ widestByForm: [Float]?) -> Bool {
        guard let widestByForm, form >= 0, form < widestByForm.count else { return false }
        return drawnWidth > widestByForm[form]
    }

    public static let USUAL_PACK_LOW_C = -9.0, USUAL_PACK_HIGH_C = 48.0
    public static let USUAL_TWO_FIGURES = 88

    public typealias Measure = (String) -> Float

    /// What a chip is sized from, by form, and what it keeps beyond that for the rest of the ride (RidingChipFit.Reserve).
    public final class Reserve {
        public private(set) var pastUsual = false
        public private(set) var kept: [String] = []
        private var measuredFor: [[String]]?
        private var measuredWidest: [Float]?

        public init() {}

        /// The samples to size the chip from, [form][].
        public func samples(_ usual: [[String]]?, _ strict: [[String]]) -> [[String]] {
            (0..<FORMS).map { form in
                var all: [String] = []
                if usual == nil || pastUsual { all += strict[form] }
                if let usual { all += usual[form] }
                return all + kept
            }
        }

        /// The widest of each form's samples, measured again only when the samples change.
        public func widest(_ samples: [[String]], _ measure: Measure) -> [Float] {
            if let measuredWidest, measuredFor == samples { return measuredWidest }
            var out = [Float](repeating: 0, count: FORMS)
            for form in 0..<FORMS { for v in samples[form] { out[form] = RidingChipFit.javaMax(out[form], measure(v)) } }
            measuredFor = samples; measuredWidest = out
            return out
        }

        /// Sees the text the chip would draw in each form; true when the samples changed (fit again, once).
        public func see(_ drawn: [String?], _ usual: [[String]]?, _ strict: [[String]], _ measure: Measure, digits: String?, widestDigit: Int) -> Bool {
            if !wider(drawn, samples(usual, strict), measure) { return false }
            if usual != nil { pastUsual = true }
            for form in 0..<FORMS {
                guard let value = drawn[form], RidingChipFit.widens(measure(value), form, widest(samples(usual, strict), measure)) else { continue }
                let wide = RidingChipFit.widened(value, digits, widestDigit)!
                let keep = measure(wide) >= measure(value) ? wide : value
                if !kept.contains(keep) { kept.append(keep) }
            }
            return true
        }

        private func wider(_ drawn: [String?], _ samples: [[String]], _ measure: Measure) -> Bool {
            let widest = widest(samples, measure)
            var form = 0
            while form < FORMS && form < drawn.count {
                if let d = drawn[form], RidingChipFit.widens(measure(d), form, widest) { return true }
                form += 1
            }
            return false
        }
    }

    /// Java's Math.max(float, float): NaN wins, and 0 beats -0.
    static func javaMax(_ a: Float, _ b: Float) -> Float {
        if a.isNaN { return a }
        if b.isNaN { return b }
        if a == 0 && b == 0 { return a.sign == .minus ? b : a }
        return a >= b ? a : b
    }

    /// Trace's column room (see the Java).
    public static func columnRoom(base: Int, size: Int, widest: [Int]) -> Int {
        var room = base
        for w in widest where w > base { room = Swift.max(room, Swift.min(size, w)) }
        return room
    }

    /// Trace's column: the rung a steady chip that widened keeps its width at (RidingChipFit.Hold).
    public final class Hold {
        private var held = -1, base = 0, size = 0
        public init() {}
        public func rung(base: Int, size: Int, fitRung: Int, widened: Bool) -> Int {
            if held >= 0 && (base != self.base || size != self.size) { held = -1 }
            if widened {
                self.base = base; self.size = size
                held = held < 0 ? fitRung : Swift.min(held, fitRung)
            }
            return held < 0 ? fitRung : Swift.min(held, fitRung)
        }
    }

    /// The text a chip draws in each form.
    public static func drawnByForm(_ full: String?, _ tight: String?, _ compact: String?) -> [String?] {
        (0..<FORMS).map { drawn($0, full, tight, compact) }
    }

    /// A chip's no-reading text: the dash with the unit the reading's values carry where the language puts it.
    public static func emptyValue(_ dash: String, prefix: String?, suffix: String?) -> String {
        let after = suffix ?? "", before = prefix ?? ""
        if !javaTrim(after).isEmpty { return dash + after }
        if unitLike(before) { return before + dash }
        return dash
    }
    /// String.trim(): every UTF-16 unit up to a space off both ends.
    static func javaTrim(_ s: String) -> String {
        let units = Array(s.utf16)
        var a = 0, b = units.count
        while a < b && units[a] <= 0x20 { a += 1 }
        while b > a && units[b - 1] <= 0x20 { b -= 1 }
        return String(decoding: units[a..<b], as: UTF16.self)
    }

    /// True for text holding a letter or "other punctuation" (%, ‰): a unit. By UTF-16 unit, as Java's char tests.
    static func unitLike(_ text: String) -> Bool {
        for unit in text.utf16 {
            guard let scalar = Unicode.Scalar(unit) else { continue }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .otherPunctuation: return true
            default: continue
            }
        }
        return false
    }

    /// The widest of a language's ten figures by their drawn widths: its index, the first of equal widths, or -1.
    public static func widestDigit(_ widths: [Float]?) -> Int {
        guard let widths, widths.count == 10 else { return -1 }
        var at = 0
        for d in 1..<10 where widths[d] > widths[at] { at = d }
        return widths[at] > 0 ? at : -1
    }

    /// A reading's text with every figure set to the font's widest one (digits: the language's ten, one UTF-16 unit each).
    public static func widened(_ text: String?, _ digits: String?, _ widest: Int) -> String? {
        guard let text else { return nil }
        guard let digits, digits.utf16.count == 10, widest >= 0, widest <= 9 else { return text }
        let figures = Array(digits.utf16)
        let wide = figures[widest]
        return String(decoding: text.utf16.map { figures.contains($0) ? wide : $0 }, as: UTF16.self)
    }
}
