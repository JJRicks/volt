// What the Restore screen shows of a wait (BackupActivity.tick, 2.0.9): the bar, the step's words and its count, read
// from a RestoreProgress about ten times a second. Pure, with the clock passed in, so tests script the time.
//
// - A step's words show when it starts, but no sooner than 1.5 s after the last ones (a short step may never show); its
//   count shows only under its own words. A step with the same words as the shown ones takes their place at once.
// - A step without a total that runs over 0.6 s (a database check, the last writes) has no fraction to show: the bar moves
//   on its own until the next step, and keeps its value for when it stops.
// - The bar never moves back (RestoreProgress.now).
import Foundation

public struct RestoreBar: Equatable, Sendable {
    /// Words show no sooner than this after the last ones (ms); so VoiceOver hears a step at most this often.
    public static let wordsEvery: Int64 = 1500
    /// A step with no total switches to the moving bar after this long (ms).
    public static let movingAfter: Int64 = 600
    /// How often the screen reads the wait (s).
    public static let tick = 0.1

    public struct Count: Equatable, Sendable {
        public let done: Int64, total: Int64
        public let bytes: Bool
        public init(done: Int64, total: Int64, bytes: Bool) { self.done = done; self.total = total; self.bytes = bytes }
    }

    /// The bar's value, 0...1 (held while `moving`).
    public private(set) var fraction = 0.0
    /// No measurable total: the bar moves on its own.
    public private(set) var moving = false
    /// The step whose words show; nil before the first.
    public private(set) var words: RestoreProgress.Step?
    /// That step's count, when it has one.
    public private(set) var count: Count?
    /// Bumped each time new words show (what VoiceOver hears).
    public private(set) var wordsSerial = 0

    private var shownSerial = -1, stepSerial = -1
    private var wordsAt: Int64?
    private var stepAt: Int64 = 0

    public init() {}

    /// One look at the wait at `ms` (any steady clock, in milliseconds).
    public mutating func tick(_ now: RestoreProgress.Now, at ms: Int64) {
        if now.serial != stepSerial { stepSerial = now.serial; stepAt = ms }
        if now.serial != shownSerial && now.step != .idle {
            if now.step == words {
                // The same words go on (the last writes after the moves, both Saving): nothing new to say or wait for.
                shownSerial = now.serial
            } else if wordsAt.map({ ms - $0 >= Self.wordsEvery }) ?? true {
                shownSerial = now.serial; wordsAt = ms; words = now.step; wordsSerial += 1
            }
        }
        if now.serial == shownSerial { count = now.counted ? Count(done: now.done, total: now.total, bytes: now.unit == .bytes) : nil }
        moving = now.total <= 0 && ms - stepAt >= Self.movingAfter
        if !moving { fraction = now.fraction }
    }

    /// A step's words: the category's own name for the per-category steps.
    public static func words(_ step: RestoreProgress.Step) -> String? {
        switch step {
        case .idle: return nil
        case .unpacking: return TextCatalog.string("backup_step_unpacking")
        case .rides: return BackupScreenText.label("rides")
        case .charges: return BackupScreenText.label("charges")
        case .history: return BackupScreenText.label("history")
        case .matching: return TextCatalog.string("backup_step_matching")
        case .safetyCopy: return TextCatalog.string("backup_step_safety_copy")
        case .saving: return TextCatalog.string("backup_step_saving")
        }
    }
    /// "42 of 156", "240 MB of 651 MB": items with the shown language's grouping, sizes as `size` writes them.
    public static func count(_ count: Count, locale: Locale, size: (Int64) -> String) -> String {
        func amount(_ value: Int64) -> String {
            if count.bytes { return size(value) }
            let number = NumberFormatter()
            number.locale = locale
            number.numberStyle = .decimal
            number.usesGroupingSeparator = true
            return number.string(from: NSNumber(value: value)) ?? String(value)
        }
        return TextCatalog.string("backup_step_count", amount(count.done), amount(count.total))
    }
}
