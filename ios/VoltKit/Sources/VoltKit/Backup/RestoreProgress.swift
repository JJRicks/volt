// How far one of the Restore screen's waits has got (RestoreProgress.java, 2.0.9): opening the file, the review, or the
// restore itself. The backup engine (BackupArchive, BackupPlanner, BackupTransaction) reports from its worker threads;
// the screen reads `now()` about ten times a second.
//
// The rules (Android's, as #1038 states them):
// - Each wait is one bar, from empty to full.
// - The engine plans the steps still ahead, each with a weight: about how long it takes, from the sizes it knows. Planning
//   again later (once the backup's own list of contents is read) splits only what is left of the bar.
// - A step fills its share by what it has done of its total (bytes or items). When the next planned step starts, every
//   step before it counts in full, so a skipped step jumps ahead and the bar never moves back.
// - A step the plan doesn't list shows its words, and the bar holds where it is.
// - A step with no total (a database check) has no count: the screen shows its words and a moving bar.
import Foundation

public final class RestoreProgress: @unchecked Sendable {
    /// The steps; each has its words on the screen. Several plan entries may share one.
    public enum Step: Int, Sendable { case idle, unpacking, rides, charges, history, matching, safetyCopy, saving }
    /// What a step's count shows: items (rides, files), bytes, or nothing (the bar still fills by it).
    public enum Unit: Sendable { case items, bytes, uncounted }
    /// Reports nothing: the engine's calls cost nothing where no screen is waiting (tests, startup recovery).
    public static let none = RestoreProgress(on: false)

    /// What the screen shows at one moment.
    public struct Now: Equatable, Sendable {
        public let step: Step
        public let unit: Unit
        public let done: Int64
        public let total: Int64
        public let fraction: Double
        public let serial: Int
        /// A count to show: a step with a known total that counts items or bytes.
        public var counted: Bool { total > 0 && unit != .uncounted }
    }

    /// A step's count, shared by the same step under a new plan (the work reporting into it keeps adding to this one).
    private final class Counter { var done: Int64 = 0 }
    private struct Entry {
        let id: Step, total: Int64, unit: Unit, entry: Int, serial: Int, counter: Counter
    }

    /// Weights are about how many milliseconds a step takes (only ratios count), Android's from its probe on a synthetic
    /// full backup (156 rides of 3.65 MB, 300 phone files, 20 charges), kept round: unpacking about 2 ms a megabyte;
    /// checking rides about 2; matching (a journal written for another scooter) about 4; the safety copy about 2; a
    /// readings history check about 5. An item counted rather than sized (comparing a ride, moving it in place) takes
    /// about `perItem` ms.
    public static func cost(_ step: Step, _ bytes: Int64) -> Int64 {
        guard bytes > 0 else { return 0 }
        let perMegabyte: Int64 = step == .matching ? 4 : step == .history ? 5 : 2
        return max(1, bytes / 1000 * perMegabyte / 1000)
    }
    public static let perItem: Int64 = 2

    private let on: Bool
    private let lock = NSLock()
    private var sourceSize: Int64 = -1
    private var steps: [Step] = []
    private var weights: [Int64] = []
    private var base = 0.0, floor = 0.0
    /// The last planned entry started; -1 before the first.
    private var cursor = -1
    private var isPlanned = false
    private var current = Entry(id: .idle, total: 0, unit: .uncounted, entry: -1, serial: 0, counter: Counter())
    /// Tests: each step as it ends, [id, done, total, unit], when set.
    var trail: [[Int64]]?
    /// Tests: the bar's value as each step starts, by step, when set.
    var starts: [(Step, Double)]?

    public convenience init() { self.init(on: true) }
    private init(on: Bool) { self.on = on }

    /// The size of the chosen file, when known: decrypting it fills the first part of the bar by it.
    public var sourceBytes: Int64 {
        get { lock.lock(); defer { lock.unlock() }; return sourceSize }
        set { lock.lock(); sourceSize = newValue; lock.unlock() }
    }

    /// True once a plan was given: the review's own plan stays out of the restore's (the restore plans first).
    public var planned: Bool { lock.lock(); defer { lock.unlock() }; return isPlanned }

    /// Splits what is left of the bar among these steps, in order, by weight (any unit; only ratios count).
    public func plan(_ ids: [Step], _ shares: [Int64]) {
        guard on else { return }
        precondition(ids.count == shares.count)
        lock.lock(); defer { lock.unlock() }
        floor = max(floor, fraction(current))
        base = floor
        steps = ids; weights = shares; isPlanned = true; cursor = -1
        current = Entry(id: current.id, total: current.total, unit: current.unit, entry: -1, serial: current.serial, counter: current.counter)
    }

    /// Starts the next planned entry for this step (or an unplanned step: words only). A total of 0 or less: no count.
    public func step(_ id: Step, _ total: Int64, _ unit: Unit) {
        guard on else { return }
        lock.lock(); defer { lock.unlock() }
        let was = current
        trail?.append([Int64(was.id.rawValue), was.counter.done, was.total, Self.code(was.unit)])
        floor = max(floor, fraction(was))
        var entry = -2 - cursor
        if cursor + 1 < steps.count {
            for i in (cursor + 1)..<steps.count where steps[i] == id { entry = i; cursor = i; break }
        }
        current = Entry(id: id, total: total, unit: unit, entry: entry, serial: was.serial + 1, counter: Counter())
        floor = max(floor, fraction(current))
        starts?.append((id, floor))
    }

    /// Work done in the current step; any thread (the side-by-side checks report here).
    public func add(_ amount: Int64) {
        guard on, amount > 0 else { return }
        lock.lock(); current.counter.done += amount; lock.unlock()
    }

    /// The whole wait is done: the bar is full.
    public func finish() {
        guard on else { return }
        lock.lock(); defer { lock.unlock() }
        trail?.append([Int64(current.id.rawValue), current.counter.done, current.total, Self.code(current.unit)])
        steps = []; weights = []; base = 1; floor = 1; cursor = -1
        current = Entry(id: .idle, total: 0, unit: .uncounted, entry: -1, serial: current.serial + 1, counter: Counter())
    }

    /// What to show now; the fraction never goes back.
    public func now() -> Now {
        lock.lock(); defer { lock.unlock() }
        let s = current
        floor = max(floor, fraction(s))
        return Now(step: s.id, unit: s.unit, done: min(s.counter.done, max(0, s.total)), total: s.total, fraction: floor, serial: s.serial)
    }

    /// The bar for this step's progress. An entry of -2-k is an unplanned step after planned entry k (-1: before any):
    /// entries up to k count in full.
    private func fraction(_ s: Entry) -> Double {
        let sum = weights.reduce(Int64(0), +)
        guard sum > 0 else { return base }
        let whole = s.entry >= 0 ? s.entry : -1 - s.entry
        var before = 0.0
        for i in 0..<min(whole, weights.count) { before += Double(weights[i]) }
        if s.entry >= 0 && s.total > 0 { before += Double(weights[s.entry]) * min(1.0, Double(s.counter.done) / Double(s.total)) }
        return min(1.0, base + (1 - base) * before / Double(sum))
    }
    private static func code(_ unit: Unit) -> Int64 { unit == .items ? 0 : unit == .bytes ? 1 : 2 }

    /// Counts the bytes read through it into the current step (the encrypted file as it is decrypted).
    func counting(_ input: ByteSource) -> ByteSource {
        guard on else { return input }
        return ByteSource { [self] buffer in
            let n = try input.read(buffer)
            add(Int64(n))
            return n
        }
    }
}

/// A sink that counts what passes through it into a wait's current step (each file as it is unpacked).
final class CountingSink: ByteSink {
    let inner: ByteSink, progress: RestoreProgress
    init(_ inner: ByteSink, _ progress: RestoreProgress) { self.inner = inner; self.progress = progress }
    /// `inner` itself when nothing is following.
    static func wrap(_ inner: ByteSink, _ progress: RestoreProgress) -> ByteSink { progress === RestoreProgress.none ? inner : CountingSink(inner, progress) }
    func write(_ bytes: UnsafeRawBufferPointer) throws { try inner.write(bytes); progress.add(Int64(bytes.count)) }
}
