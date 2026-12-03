// Port of ChargeEvidence.java: report diagnostics' charging evidence, one private file per saved scooter
// (no_backup/charge-evidence/<profile id> on Android; any folder the app gives here): the last ended charging intentions
// and schedule tests, a charging timeline, dense sample windows around a Volt-armed start and after a test, the schedule
// operations with their result ids, and readbacks that changed with no Volt write to explain them. Every value is a
// number or an enum ordinal. It never sends anything and never changes what the schedule does. The file's bytes are
// Java's (DataOutputStream, big-endian, CRC-32 trailer), so a file means the same on either phone.
//
// Threading differs from Android's (see the PR's differences): Java hands every call to one worker thread and schedules
// each scooter's write itself. Here every call runs inline, on the caller's one serial queue, and the writes wait in
// `due` until the caller runs writeDue() (at nextWrite()) or flush(); the spacing rules (at most one write every 5 s per
// scooter; an event within about 5 s, a dense sample within 15 s, the last-seen reading within 5 min) are Java's.
import Foundation

public final class ChargeEvidence: ChargeScheduleController.Journal {
    public static let INTENTIONS = 10, TESTS = 5, TIMELINE = 300, WINDOWS = 3, WINDOW_SAMPLES = 180, OPERATIONS = 100, CHANGES = 100
    public static let CHANGES_PER_MINUTE = 30
    public static let BEFORE_START_MS: Int64 = 30_000, AFTER_START_MS: Int64 = 5 * 60_000, AFTER_TEST_MS: Int64 = 5 * 60_000, DENSE_GAP_MS: Int64 = 2_000
    public static let SPACING_MS: Int64 = 5_000, EVENT_WRITE_MS: Int64 = 0, DENSE_WRITE_MS: Int64 = 15_000, LAST_SEEN_WRITE_MS: Int64 = 5 * 60_000
    public static let MOMENT_MS: Int64 = 30_000
    public static let READING_MAX_AGE_MS: Int64 = 20_000
    public static let MAX_FILE_BYTES = 256 * 1024
    public static let NONE = Int64.min
    static let MAGIC: Int32 = 0x56434556, VERSION: Int32 = 3, VERSION_2: Int32 = 2, VERSION_1: Int32 = 1, CRC_BYTES = 8
    static let MAX_WALL: Int64 = 0xffffffff * 1000, MAX_ELAPSED: Int64 = 1 << 50

    public static let S_WALL = 0, S_ELAPSED = 1, S_GENERATION = 2, S_CHARGING = 3, S_SOC = 4, S_MV = 5, S_MA = 6, S_W = 7, S_TEMP = 8,
                      S_ENABLED = 9, S_WIRE = 10, S_LOCK = 11, S_LIMIT = 12, S_VISIBLE = 13, S_COLUMNS = 14
    /// Timeline row kinds (ordinals are saved).
    public enum Kind: Int, CaseIterable, Sendable { case change, first, last, lastSaved }
    public static let T_KIND = 0, T_WALL = 1, T_ELAPSED = 2, T_CHARGING = 3, T_SOC = 4, T_MV = 5, T_MA = 6, T_W = 7, T_TEMP = 8, T_ENABLED = 9,
                      T_WIRE = 10, T_LOCK = 11, T_VISIBLE = 12, T_SKIPPED = 13, T_COLUMNS = 14
    public enum Window: Int, CaseIterable, Sendable { case start, testEnd }
    public static let W_KIND = 0, W_ANCHOR_WALL = 1, W_ANCHOR_ELAPSED = 2, W_COLUMNS = 3
    public static let D_WALL = 0, D_ELAPSED = 1, D_CHARGING = 2, D_SOC = 3, D_MV = 4, D_MA = 5, D_W = 6, D_ENABLED = 7, D_LOCK = 8, D_COLUMNS = 9
    public static let O_WALL = 0, O_ELAPSED = 1, O_OP = 2, O_RESULT = 3, O_WHY = 4, O_DURATION = 5, O_TEST_WALL = 6, O_TEST_OUTCOME = 7, O_COLUMNS = 8
    /// Readbacks watched for changes Volt did not make, with the command-log key that would explain each.
    public enum Watched: Int, CaseIterable, Sendable {
        case timedCharging, chargeStart, lock, chargeLimit
        public var key: String { ["timed_charging", "charge_start", "lock", "charge_limit"][rawValue] }
        public var column: Int { [S_ENABLED, S_WIRE, S_LOCK, S_LIMIT][rawValue] }
    }
    public static let C_WALL = 0, C_ELAPSED = 1, C_KEY = 2, C_OLD = 3, C_NEW = 4, C_OLD_WALL = 5, C_ACROSS = 6, C_COLUMNS = 7
    public static let END_OPEN: Int64 = -1, END_REPLACED: Int64 = 1000
    public static let I_ARMED = 0, I_MODE = 1, I_START = 2, I_DEADLINE = 3, I_WIRE = 4, I_OFFSET = 5, I_ARMED_SOC = 6, I_TARGET = 7, I_STARTED = 8,
                      I_END = 9, I_END_WALL = 10, I_END_MODE = 11, I_END_SOC = 12, I_END_ENABLED = 13, I_END_WIRE = 14, I_LOCK_ARMED = 15, I_LOCK_START = 16,
                      I_LOCK_END = 17, I_START_SEEN = 18, I_ARMED_READ = 19, I_START_READ = 20, I_END_READ = 21,
                      I_CHANGED = 22, I_CHANGED_MODE = 23, I_CHANGED_DEADLINE = 24, I_CHANGED_TARGET = 25, I_COLUMNS = 26, I_COLUMNS_V2 = 22, I_COLUMNS_V1 = 19
    public static let X_WALL = 0, X_START = 1, X_OUTCOME = 2, X_OFFSET = 3, X_PAUSED = 4, X_OFF = 5, X_WHY = 6, X_COLUMNS = 7
    public static let F_VALUE = 0, F_WALL = 1, F_ELAPSED = 2, F_SINCE = 3, F_COLUMNS = 4, F_COLUMNS_V2 = 3
    public static let OWN_WRITES = 20, OW_KEY = 0, OW_VALUE = 1, OW_WALL = 2, OW_RUN = 3, OW_COLUMNS = 4, OW_COLUMNS_V2 = 3
    public static let OWN_LOG_BEFORE_MS: Int64 = 2_000, OWN_LOG_AFTER_MS: Int64 = 120_000

    static let U32: Int64 = 0xffffffff
    static let SAMPLE_RANGE: [[Int64]] = [[0, MAX_WALL], [0, MAX_ELAPSED], [0, Int64(Int32.max)], [0, 1], [0, 100], [0, 250_000], [-1_000_000, 1_000_000],
                                          [-100_000, 100_000], [-80, 200], [0, 1], [0, U32], [0, 1], [0, 100], [0, 1]]
    static let TIMELINE_RANGE: [[Int64]] = [[0, Int64(Kind.allCases.count - 1)], [0, MAX_WALL], [0, MAX_ELAPSED], [0, 1], [0, 100], [0, 250_000],
                                            [-1_000_000, 1_000_000], [-100_000, 100_000], [-80, 200], [0, 1], [0, U32], [0, 1], [0, 1], [0, Int64(Int32.max)]]
    static let WINDOW_RANGE: [[Int64]] = [[0, Int64(Window.allCases.count - 1)], [0, MAX_WALL], [0, MAX_ELAPSED]]
    static let DENSE_RANGE: [[Int64]] = [[0, MAX_WALL], [0, MAX_ELAPSED], [0, 1], [0, 100], [0, 250_000], [-1_000_000, 1_000_000], [-100_000, 100_000], [0, 1], [0, 1]]
    static let OPERATION_RANGE: [[Int64]] = [[0, MAX_WALL], [0, MAX_ELAPSED], [0, Int64(ChargeScheduleController.Op.allCases.count - 1)],
                                             [0, Int64(ChargeScheduleController.Result.allCases.count - 1)],
                                             [0, Int64(ChargeScheduleController.Interruption.allCases.count - 1)], [0, 7 * 24 * 3600_000],
                                             [0, MAX_WALL], [0, Int64(ChargeScheduleTest.Outcome.allCases.count - 1)]]
    static let CHANGE_RANGE: [[Int64]] = [[0, MAX_WALL], [0, MAX_ELAPSED], [0, Int64(Watched.allCases.count - 1)], [0, U32], [0, U32], [0, MAX_WALL], [0, 1]]
    static let INTENTION_RANGE: [[Int64]] = [[0, MAX_WALL], [0, 2], [0, MAX_WALL], [0, MAX_WALL], [0, U32], [-18 * 3600, 18 * 3600], [0, 100], [0, 100], [0, 1],
                                             [END_OPEN, END_REPLACED], [0, MAX_WALL], [0, 2], [0, 100], [0, 1], [0, U32], [0, 1], [0, 1], [0, 1], [0, 1],
                                             [0, MOMENT_MS], [0, MOMENT_MS], [0, MOMENT_MS], [0, MAX_WALL], [0, 2], [0, MAX_WALL], [0, 100]]
    static let TEST_RANGE: [[Int64]] = [[0, MAX_WALL], [0, MAX_WALL], [0, Int64(ChargeScheduleTest.Outcome.allCases.count - 1)], [-86_400, 86_400], [0, 1], [0, 1],
                                        [0, Int64(ChargeScheduleController.Interruption.allCases.count - 1)]]
    static let FRESH_RANGE: [[Int64]] = [[0, U32], [0, MAX_WALL], [0, MAX_ELAPSED], [0, MAX_WALL]]
    static let OWN_RANGE: [[Int64]] = [[0, Int64(Watched.allCases.count - 1)], [0, U32], [0, MAX_WALL], [0, MAX_WALL]]

    /// One row, shared by reference as Java shares its long[] (a moment waiting on a row fills that row where it is).
    public final class Row {
        public internal(set) var c: [Int64]
        init(_ c: [Int64]) { self.c = c }
        init(filled count: Int) { c = [Int64](repeating: NONE, count: count) }
        subscript(_ i: Int) -> Int64 { get { c[i] } set { c[i] = newValue } }
        func clone() -> Row { Row(c) }
    }

    /// The values a moment records from its sample.
    enum Moment: CaseIterable {
        case arming, start, end
        var read: Int { [I_ARMED_READ, I_START_READ, I_END_READ][index] }
        var columns: [Int] { [[I_ARMED_SOC, I_LOCK_ARMED], [I_LOCK_START], [I_END_SOC, I_END_ENABLED, I_END_WIRE, I_LOCK_END]][index] }
        var from: [Int] { [[S_SOC, S_LOCK], [S_LOCK], [S_SOC, S_ENABLED, S_WIRE, S_LOCK]][index] }
        private var index: Int { self == .arming ? 0 : self == .start ? 1 : 2 }
        func clear(_ row: Row) { row[read] = NONE; for c in columns { row[c] = NONE } }
        func any(_ s: [Int64]) -> Bool { from.contains { s[$0] != NONE } }
        func fill(_ row: Row, _ s: [Int64], _ afterMs: Int64) { row[read] = afterMs; for (i, c) in columns.enumerated() { row[c] = s[from[i]] } }
    }
    struct Waiting { let row: Row; let moment: Moment; let at: Int64; let generation: Int }

    /// One scooter's evidence.
    public final class Book {
        public internal(set) var intentions: [Row] = [], tests: [Row] = [], timeline: [Row] = [], operations: [Row] = [], changes: [Row] = []
        public internal(set) var windows: [Row] = []
        public internal(set) var windowSamples: [[Row]] = []
        public internal(set) var open: Row?, lastSeen: Row?
        public internal(set) var lastSeenPending = false
        public internal(set) var fresh: [Row?] = [nil, nil, nil, nil]
        public internal(set) var own: [Row] = []
        // Memory only.
        var liveGeneration = -1
        var firstPending = false
        var liveSinceWall = NONE
        var waiting: [Waiting] = []
        var lastPendingKey: String?
        var lastPendingValue = NONE
        var lastPendingRow: Row?
        var freshGeneration = [-1, -1, -1, -1]
        var lastCharging = NONE, skipped: Int64 = 0, testEndWall = NONE, testEndElapsed = NONE
        var recentChanges: [Int64] = []
        public internal(set) var healthy = true

        func copy() -> Book {
            let b = Book()
            b.intentions = intentions.map { $0.clone() }; b.tests = tests.map { $0.clone() }; b.timeline = timeline.map { $0.clone() }
            b.operations = operations.map { $0.clone() }; b.changes = changes.map { $0.clone() }; b.windows = windows.map { $0.clone() }
            b.windowSamples = windowSamples.map { $0.map { $0.clone() } }
            b.open = open?.clone(); b.lastSeen = lastSeen?.clone(); b.lastSeenPending = lastSeenPending
            b.fresh = fresh.map { $0?.clone() }; b.own = own.map { $0.clone() }
            b.healthy = healthy
            return b
        }
    }
    public struct Snapshot { public let loaded: Bool; public let book: Book }

    /// What ChargeEvidence reads of the command log (CommandLog's records): a session header, or a command event.
    public enum LogRecord: Sendable {
        case session(wallMs: Int64, simulated: Bool)
        case command(Command)
    }
    public struct Command: Sendable {
        public let wallMs: Int64
        /// CommandLog.Kind.READ (a status read), not a write.
        public let read: Bool
        public let key: String
        public let value: Int64?, time: Int64?
        public let outcome: CommandOutcome
        public init(wallMs: Int64, read: Bool, key: String, value: Int64?, time: Int64?, outcome: CommandOutcome) {
            self.wallMs = wallMs; self.read = read; self.key = key; self.value = value; self.time = time; self.outcome = outcome
        }
    }
    /// CommandLog.Outcome, by Java's name.
    public enum CommandOutcome: String, Sendable {
        case ack = "ACK", rejected = "REJECTED", timeout = "TIMEOUT", refused = "REFUSED", cancelled = "CANCELLED", readbackSame = "READBACK_SAME"
        case readbackOther = "READBACK_OTHER", unconfirmed = "UNCONFIRMED", interrupted = "INTERRUPTED", unexpectedValue = "UNEXPECTED_VALUE"
    }

    private let dir: URL
    private let commands: () -> [LogRecord]?
    private let wall: () -> Int64, elapsed: () -> Int64
    private var books: [String: Book] = [:]
    /// When each scooter last went to disk (elapsed), and when its next write is due.
    private var lastWrite: [String: Int64] = [:]
    private(set) var due: [String: Int64] = [:]
    private var offeredScope: String?
    private var offered: [Int64]?

    public init(dir: URL, commands: @escaping () -> [LogRecord]?, wall: @escaping () -> Int64, elapsed: @escaping () -> Int64) {
        self.dir = dir; self.commands = commands; self.wall = wall; self.elapsed = elapsed
    }

    /// A saved scooter's id: the file name. Simulated scopes ("simulation:…") never qualify.
    public static func scope(_ scope: String?) -> Bool {
        guard let scope, !scope.isEmpty, scope.utf8.count <= 64 else { return false }
        return scope.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D }
    }
    static func pendingKey(_ key: String?) -> Bool {
        guard let key, !key.isEmpty, key.utf8.count <= 40 else { return false }
        return key.utf8.allSatisfy { ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x5F }
    }

    // MARK: Calls (Java's main-thread side)

    /// One reading from the current authenticated link (S_* columns, NONE for unknown); pending is the write in flight and
    /// pendingValue the value it asks for, or nil. Never called for a simulated link. Out-of-range values become unknown.
    public func offer(_ scope: String, _ sample: [Int64], pending: String?, pendingValue: Int64?) {
        guard Self.scope(scope), sample.count == Self.S_COLUMNS else { return }
        var s = sample
        for i in 0..<Self.S_COLUMNS where s[i] != Self.NONE && (s[i] < Self.SAMPLE_RANGE[i][0] || s[i] > Self.SAMPLE_RANGE[i][1]) { s[i] = Self.NONE }
        if s[Self.S_WALL] == Self.NONE || s[Self.S_ELAPSED] == Self.NONE || s[Self.S_GENERATION] == Self.NONE { return }
        // An unchanged reading within a second adds nothing.
        if pending == nil, scope == offeredScope, let o = offered, s[Self.S_GENERATION] == o[Self.S_GENERATION], s[Self.S_ELAPSED] >= o[Self.S_ELAPSED],
           s[Self.S_ELAPSED] - o[Self.S_ELAPSED] < 1000, Self.same(s, o) { return }
        offeredScope = scope; offered = s
        let key = Self.pendingKey(pending) ? pending : nil
        let value: Int64 = key == nil || pendingValue == nil || pendingValue! < 0 || pendingValue! > Self.U32 ? Self.NONE : pendingValue!
        self.sample(book(scope), scope, s, key, value)
    }

    /// The link to this scooter ended: its last reading closes the connection on the timeline.
    public func unlinked(_ scope: String) {
        guard Self.scope(scope) else { return }
        offered = nil
        let b = book(scope)
        b.waiting.removeAll(); b.lastPendingKey = nil; b.lastPendingRow = nil
        if b.liveGeneration < 0 { return }
        Self.closeLink(b, .last); b.liveGeneration = -1; b.liveSinceWall = Self.NONE
        dirty(scope, Self.EVENT_WRITE_MS)
    }

    /// Loads a scooter's file ahead of a report.
    public func prefetch(_ scope: String) { if Self.scope(scope) { _ = book(scope) } }

    /// App start: drops the files of scooters no longer saved, loads every saved scooter's file and hands over its
    /// schedule record as the controller stored it (records: profile id to the controller's encoding, or nil).
    public func open(_ saved: [String], records: ((String) -> String?)?) {
        prune(saved)
        for scope in saved where Self.scope(scope) {
            let now = wall()
            let b = book(scope)
            guard let encoded = records?(scope) else { continue }
            let d = ChargeScheduleController.diagnostics(encoded)
            if record(b, d, now) { dirty(scope, Self.EVENT_WRITE_MS) }
        }
    }

    public func saved(_ scope: String, _ d: ChargeScheduleController.Diagnostics) {
        guard Self.scope(scope) else { return }
        let now = wall()
        let b = book(scope)
        if record(b, d, now) { dirty(scope, Self.EVENT_WRITE_MS) }
    }

    public func operation(_ scope: String, _ op: ChargeScheduleController.Op, _ result: ChargeScheduleController.Result,
                          _ why: ChargeScheduleController.Interruption?, _ durationMs: Int64, _ testWallMs: Int64,
                          _ testOutcome: ChargeScheduleTest.Outcome?) {
        guard Self.scope(scope) else { return }
        let now = wall(), mono = elapsed()
        let opIndex = Int64(ChargeScheduleController.Op.allCases.firstIndex(of: op)!)
        let resultIndex = Int64(ChargeScheduleController.Result.allCases.firstIndex(of: result)!)
        let whyIndex: Int64 = why.map { Int64(ChargeScheduleController.Interruption.allCases.firstIndex(of: $0)!) } ?? Self.NONE
        let duration = Swift.min(Swift.max(0, durationMs), Self.OPERATION_RANGE[Self.O_DURATION][1])
        let row = [now, mono, opIndex, resultIndex, whyIndex, duration, testWallMs > 0 ? testWallMs : Self.NONE, testOutcome.map { Int64($0.ordinal) } ?? Self.NONE]
        guard Self.valid(row, Self.OPERATION_RANGE) else { return }
        let b = book(scope)
        Self.add(&b.operations, Row(row), Self.OPERATIONS)
        if op == .testEnd {
            for t in b.tests where t[Self.X_WALL] == testWallMs && why != nil { t[Self.X_WHY] = whyIndex }
            b.testEndWall = now; b.testEndElapsed = mono
        }
        dirty(scope, Self.EVENT_WRITE_MS)
    }

    /// Forgetting a scooter removes its evidence.
    public func forget(_ scope: String) {
        guard Self.scope(scope) else { return }
        books[scope] = nil; due[scope] = nil; lastWrite[scope] = nil
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(scope))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(scope + ".tmp"))
    }

    /// Removes files of scooters no longer saved (keep: the saved profile ids).
    public func prune(_ keep: [String]) {
        let kept = Set(keep)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names {
            let scope = name.hasSuffix(".tmp") ? String(name.dropLast(4)) : name
            if kept.contains(scope) { continue }
            books[scope] = nil; due[scope] = nil
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    /// A copy for the report file; loaded is false until this scooter's file was read.
    public func snapshot(_ scope: String) -> Snapshot {
        guard Self.scope(scope), let b = books[scope] else { return Snapshot(loaded: false, book: Book()) }
        return Snapshot(loaded: true, book: b.copy())
    }

    /// The elapsed time the next write is due at, or nil with none waiting.
    public func nextWrite() -> Int64? { due.values.min() }
    /// Writes every scooter whose write is due by now (the elapsed clock).
    public func writeDue() {
        let now = elapsed()
        for (scope, at) in due.sorted(by: { $0.key < $1.key }) where at <= now { write(scope) }
    }
    /// Writes everything pending now (tests and the app's end).
    public func flush() { for scope in due.keys.sorted() { write(scope) } }

    static func same(_ a: [Int64], _ b: [Int64]) -> Bool {
        for i in S_CHARGING..<S_COLUMNS where a[i] != b[i] { return false }
        return true
    }

    // MARK: The rules (Java's worker side)

    func book(_ scope: String) -> Book {
        if let b = books[scope] { return b }
        let loaded = Self.read(dir.appendingPathComponent(scope))
        var reconciled = false
        // A last reading saved before the process ended joins the timeline now.
        if loaded.lastSeenPending, let last = loaded.lastSeen {
            Self.add(&loaded.timeline, Self.row(.lastSaved, last.c, 0), Self.TIMELINE); loaded.lastSeenPending = false; reconciled = true
        }
        // A test still running in the file was cut off when that process ended.
        for t in loaded.tests where t[Self.X_OUTCOME] == Int64(ChargeScheduleTest.Outcome.running.ordinal) {
            t[Self.X_OUTCOME] = Int64(ChargeScheduleTest.Outcome.interrupted.ordinal)
            if t[Self.X_WHY] == Self.NONE { t[Self.X_WHY] = Int64(ChargeScheduleController.Interruption.allCases.firstIndex(of: .processEnded)!) }
            reconciled = true
        }
        books[scope] = loaded
        if reconciled && loaded.healthy { dirty(scope, Self.EVENT_WRITE_MS) }
        return loaded
    }

    private func sample(_ b: Book, _ scope: String, _ s: [Int64], _ pending: String?, _ pendingValue: Int64) {
        var delay = Self.LAST_SEEN_WRITE_MS
        let generation = Int(truncatingIfNeeded: s[Self.S_GENERATION])
        if b.liveGeneration != generation {
            if b.liveGeneration >= 0 { Self.closeLink(b, .last) }
            b.liveGeneration = generation; b.liveSinceWall = s[Self.S_WALL]; b.recentChanges.removeAll(); b.firstPending = true
            b.lastPendingKey = nil; b.lastPendingRow = nil
        }
        // The connection's first reading that says whether it is charging.
        if b.firstPending {
            if s[Self.S_CHARGING] != Self.NONE {
                Self.add(&b.timeline, Self.row(.first, s, Self.takeSkipped(b)), Self.TIMELINE); b.lastCharging = s[Self.S_CHARGING]; b.firstPending = false
                delay = Self.EVENT_WRITE_MS
            }
        } else if s[Self.S_CHARGING] != Self.NONE && s[Self.S_CHARGING] != b.lastCharging {
            b.lastCharging = s[Self.S_CHARGING]
            let now = s[Self.S_ELAPSED]
            while let first = b.recentChanges.first, now - first >= 60_000 || now < first { b.recentChanges.removeFirst() }
            if b.recentChanges.count < Self.CHANGES_PER_MINUTE {
                b.recentChanges.append(now); Self.add(&b.timeline, Self.row(.change, s, Self.takeSkipped(b)), Self.TIMELINE); delay = Self.EVENT_WRITE_MS
            } else {
                b.skipped += 1
            }
        }
        b.lastSeen = Row(s); b.lastSeenPending = true
        if Self.moments(b, s) { delay = Swift.min(delay, Self.EVENT_WRITE_MS) }
        if Self.dense(b, s) { delay = Swift.min(delay, Self.DENSE_WRITE_MS) }
        if changes(b, s, pending, pendingValue) { delay = Self.EVENT_WRITE_MS }
        dirty(scope, delay)
    }

    /// Fills the moments this sample answers; a moment whose window passed, or whose connection ended, stays unknown.
    static func moments(_ b: Book, _ s: [Int64]) -> Bool {
        var changed = false
        var kept: [Waiting] = []
        for w in b.waiting {
            if s[S_GENERATION] != Int64(w.generation) || s[S_WALL] - w.at > MOMENT_MS { continue }
            if s[S_WALL] < w.at || !w.moment.any(s) { kept.append(w); continue }
            w.moment.fill(w.row, s, s[S_WALL] - w.at); changed = true
        }
        b.waiting = kept
        if let o = b.open, o[I_START_SEEN] == 0, o[I_START] != NONE, s[S_WALL] >= o[I_START] {
            let upAcross = b.liveSinceWall != NONE && b.liveSinceWall <= o[I_START]
            if !upAcross || s[S_WALL] - o[I_START] > MOMENT_MS { o[I_START_SEEN] = 1; changed = true }
            else if Moment.start.any(s) { Moment.start.fill(o, s, s[S_WALL] - o[I_START]); o[I_START_SEEN] = 1; changed = true }
        }
        return changed
    }

    /// Waits for a moment's sample on the connection that was up at it (generation < 0: none was), after clearing its values.
    static func await(_ b: Book, _ row: Row, _ moment: Moment, _ at: Int64, _ generation: Int) {
        moment.clear(row)
        b.waiting.removeAll { $0.row === row && $0.moment == moment }
        if generation >= 0 && at > 0 && at != NONE { b.waiting.append(Waiting(row: row, moment: moment, at: at, generation: generation)) }
    }

    /// Records a watched write in flight on this scooter's link, once per write; true when one was added or moved.
    static func ownWrite(_ b: Book, _ s: [Int64], _ pending: String?, _ pendingValue: Int64) -> Bool {
        guard let w = watched(pending), pendingValue != NONE else { b.lastPendingKey = nil; b.lastPendingRow = nil; return false }
        let value: Int64 = w == .lock ? (pendingValue != 0 ? 1 : 0) : pendingValue
        let run = b.fresh[w.rawValue]?[F_SINCE] ?? NONE
        if pending == b.lastPendingKey && value == b.lastPendingValue, let row = b.lastPendingRow {
            if row[OW_RUN] == run { return false }
            row[OW_RUN] = run; return true
        }
        b.lastPendingKey = pending; b.lastPendingValue = value
        let row = Row([Int64(w.rawValue), value, s[S_WALL], run])
        b.lastPendingRow = row
        add(&b.own, row, OWN_WRITES)
        return true
    }
    static func watched(_ key: String?) -> Watched? { key.flatMap { k in Watched.allCases.first { $0.key == k } } }
    static func takeSkipped(_ b: Book) -> Int64 { let n = b.skipped; b.skipped = 0; return n }
    /// The last reading of a connection that ended, once.
    static func closeLink(_ b: Book, _ kind: Kind) {
        if let last = b.lastSeen, b.lastSeenPending { add(&b.timeline, row(kind, last.c, takeSkipped(b)), TIMELINE) }
        b.lastSeenPending = false
    }
    static func row(_ kind: Kind, _ s: [Int64], _ skipped: Int64) -> Row {
        Row([Int64(kind.rawValue), s[S_WALL], s[S_ELAPSED], s[S_CHARGING], s[S_SOC], s[S_MV], s[S_MA], s[S_W], s[S_TEMP], s[S_ENABLED], s[S_WIRE],
             s[S_LOCK], s[S_VISIBLE], skipped])
    }

    /// One sample per status poll, at least DENSE_GAP_MS apart, into each window open now.
    static func dense(_ b: Book, _ s: [Int64]) -> Bool {
        var added = false
        if let o = b.open, o[I_MODE] != 0, o[I_START] > 0, s[S_WALL] >= o[I_START] - BEFORE_START_MS, s[S_WALL] <= o[I_START] + AFTER_START_MS {
            added = denseInto(b, .start, o[I_START], NONE, s) || added
        }
        // A start window runs its own five minutes even after its intention ended.
        var i = 0
        while i < b.windows.count {
            let w = b.windows[i]
            if w[W_KIND] == Int64(Window.start.rawValue) && s[S_WALL] >= w[W_ANCHOR_WALL] - BEFORE_START_MS && s[S_WALL] <= w[W_ANCHOR_WALL] + AFTER_START_MS {
                added = denseInto(b, .start, w[W_ANCHOR_WALL], NONE, s) || added
            }
            i += 1
        }
        if b.testEndElapsed != NONE && s[S_ELAPSED] >= b.testEndElapsed && s[S_ELAPSED] - b.testEndElapsed <= AFTER_TEST_MS {
            added = denseInto(b, .testEnd, b.testEndWall, b.testEndElapsed, s) || added
        }
        return added
    }
    static func denseInto(_ b: Book, _ kind: Window, _ anchorWall: Int64, _ anchorElapsed: Int64, _ s: [Int64]) -> Bool {
        var index = -1
        for (i, w) in b.windows.enumerated() where w[W_KIND] == Int64(kind.rawValue) && w[W_ANCHOR_WALL] == anchorWall { index = i }
        if index < 0 {
            b.windows.append(Row([Int64(kind.rawValue), anchorWall, anchorElapsed])); b.windowSamples.append([])
            while b.windows.count > WINDOWS { b.windows.removeFirst(); b.windowSamples.removeFirst() }
            index = b.windows.count - 1
        }
        let samples = b.windowSamples[index]
        if samples.count >= WINDOW_SAMPLES { return false }
        if let last = samples.last?[D_ELAPSED], s[S_ELAPSED] >= last, s[S_ELAPSED] - last < DENSE_GAP_MS { return false }
        b.windowSamples[index].append(Row([s[S_WALL], s[S_ELAPSED], s[S_CHARGING], s[S_SOC], s[S_MV], s[S_MA], s[S_W], s[S_ENABLED], s[S_LOCK]]))
        return true
    }

    /// Changes Volt did not make: each watched fresh readback against the last fresh one (see ChargeEvidence.java).
    private func changes(_ b: Book, _ s: [Int64], _ pending: String?, _ pendingValue: Int64) -> Bool {
        var found: [[Int64]] = [], ended: [(Int64, Int64)] = []
        for w in Watched.allCases {
            let value = s[w.column]
            if value == Self.NONE { continue }
            if let last = b.fresh[w.rawValue], last[Self.F_VALUE] == value {
                last[Self.F_WALL] = s[Self.S_WALL]; last[Self.F_ELAPSED] = s[Self.S_ELAPSED]
                b.freshGeneration[w.rawValue] = Int(truncatingIfNeeded: s[Self.S_GENERATION]); continue
            }
            if let last = b.fresh[w.rawValue] {
                let asked: Int64 = w == .lock ? (pendingValue != 0 ? 1 : 0) : pendingValue
                let writing = w.key == pending && pendingValue != Self.NONE && asked == value
                let across = b.freshGeneration[w.rawValue] != Int(truncatingIfNeeded: s[Self.S_GENERATION])
                if !writing {
                    found.append([s[Self.S_WALL], s[Self.S_ELAPSED], Int64(w.rawValue), last[Self.F_VALUE], value, last[Self.F_WALL], across ? 1 : 0, last[Self.F_SINCE]])
                }
                ended.append((Int64(w.rawValue), last[Self.F_SINCE]))
            }
            b.fresh[w.rawValue] = Row([value, s[Self.S_WALL], s[Self.S_ELAPSED], s[Self.S_WALL]])
            b.freshGeneration[w.rawValue] = Int(truncatingIfNeeded: s[Self.S_GENERATION])
        }
        let added = Self.ownWrite(b, s, pending, pendingValue)
        var any = false
        if !found.isEmpty {
            let own = b.own.map { $0.c }
            var log: [LogRecord]?
            for f in found {
                if log == nil { log = commands() ?? [] }
                let w = Watched(rawValue: Int(f[Self.C_KEY]))!
                if Self.explainedBy(log!, own, w, f[Self.C_NEW], f[7]) != nil { continue }
                Self.add(&b.changes, Row(Array(f.prefix(Self.C_COLUMNS))), Self.CHANGES)
                any = true
            }
        }
        for r in ended {
            let before = b.own.count
            b.own.removeAll { $0[Self.OW_KEY] == r.0 && $0[Self.OW_RUN] == r.1 && $0 !== b.lastPendingRow }
            if b.own.count != before { any = true }
        }
        return any || added
    }

    /// Whether Volt wrote this control and value to this scooter, in flight during the run of readings that began at run.
    public static func voltWrote(_ log: [LogRecord], _ own: [[Int64]], _ w: Watched, _ value: Int64, _ run: Int64) -> Bool {
        explainedBy(log, own, w, value, run) != nil
    }
    static func explainedBy(_ log: [LogRecord], _ own: [[Int64]], _ w: Watched, _ value: Int64, _ run: Int64) -> [Int64]? {
        if run == NONE { return nil }
        for o in own where o[OW_KEY] == Int64(w.rawValue) && o[OW_VALUE] == value && o[OW_RUN] == run {
            if !loggedNotApplied(log, w, value, o[OW_WALL]) { return o }
        }
        return nil
    }
    /// The log entries of this write (same control and value, real connection, near its time) all say it never applied.
    static func loggedNotApplied(_ log: [LogRecord], _ w: Watched, _ value: Int64, _ ownWallMs: Int64) -> Bool {
        var simulated = false, any = false
        for r in log {
            switch r {
            case .session(_, let isSimulated): simulated = isSimulated
            case .command(let c):
                if simulated || c.read || c.key != w.key || c.wallMs < ownWallMs - OWN_LOG_BEFORE_MS || c.wallMs > ownWallMs + OWN_LOG_AFTER_MS { continue }
                let same: Bool = w == .chargeStart ? c.time == nil || c.time! == value
                    : c.value == nil || (w == .lock ? ((c.value! != 0 ? 1 : 0) == value) : c.value! == value)
                if !same { continue }
                any = true
                if c.outcome != .refused && c.outcome != .rejected && c.outcome != .cancelled { return false }
            }
        }
        return any
    }

    /// Intentions and tests from a saved schedule record; true when anything changed.
    func record(_ b: Book, _ d: ChargeScheduleController.Diagnostics, _ now: Int64) -> Bool {
        typealias S = Self
        var changed = false
        if d.mode != 0 && d.startWallMs > 0 {
            if let open = b.open, open[S.I_START] != d.startWallMs {
                open[S.I_END] = S.END_REPLACED; open[S.I_END_WALL] = now; S.await(b, open, .end, now, d.generation)
                S.add(&b.intentions, open, S.INTENTIONS); b.open = nil; changed = true
            }
            let armed: Int64 = d.armedWallMs > 0 ? d.armedWallMs : S.NONE
            let before = b.open?.c
            let mode = Int64(d.mode), deadline: Int64 = d.deadlineWallMs > 0 ? d.deadlineWallMs : S.NONE
            let target: Int64 = d.target.map { Int64($0) } ?? S.NONE
            let arming = b.open == nil || b.open![S.I_ARMED] != armed
            let o: Row
            if let existing = b.open { o = existing } else {
                o = Row(filled: S.I_COLUMNS); o[S.I_END] = S.END_OPEN; o[S.I_START_SEEN] = 0; b.open = o
            }
            if arming {
                o[S.I_ARMED] = armed; S.await(b, o, .arming, armed, d.generation)
                o[S.I_MODE] = mode; o[S.I_DEADLINE] = deadline; o[S.I_TARGET] = target
                o[S.I_CHANGED] = S.NONE; o[S.I_CHANGED_MODE] = S.NONE; o[S.I_CHANGED_DEADLINE] = S.NONE; o[S.I_CHANGED_TARGET] = S.NONE
            } else {
                let current = o[S.I_CHANGED] == S.NONE ? [o[S.I_MODE], o[S.I_DEADLINE], o[S.I_TARGET]]
                    : [o[S.I_CHANGED_MODE], o[S.I_CHANGED_DEADLINE], o[S.I_CHANGED_TARGET]]
                if current[0] != mode || current[1] != deadline || current[2] != target {
                    o[S.I_CHANGED] = now; o[S.I_CHANGED_MODE] = mode; o[S.I_CHANGED_DEADLINE] = deadline; o[S.I_CHANGED_TARGET] = target
                }
            }
            o[S.I_START] = d.startWallMs; o[S.I_WIRE] = d.wireStart > 0 ? d.wireStart : S.NONE
            o[S.I_OFFSET] = d.clockOffsetSeconds.map { Int64($0) } ?? S.NONE
            o[S.I_STARTED] = d.started ? 1 : 0
            changed = before == nil || before! != o.c || changed
            if !S.valid(o.c, S.INTENTION_RANGE) { b.open = nil; return changed }
        }
        if d.outcome != .none && d.outcomeWallMs > 0 {
            var seen = false
            for r in b.intentions { seen = seen || (r[S.I_END] != S.END_REPLACED && r[S.I_END_WALL] == d.outcomeWallMs) }
            if !seen {
                var o: Row
                if let open = b.open, open[S.I_START] == d.outcomeStartWallMs { o = open } else {
                    o = Row(filled: S.I_COLUMNS); o[S.I_START] = d.outcomeStartWallMs > 0 ? d.outcomeStartWallMs : S.NONE; o[S.I_START_SEEN] = 0
                    // Java unboxes the record's target here (a record always carries one).
                    o[S.I_TARGET] = d.target.map { Int64($0) } ?? S.NONE
                }
                o[S.I_END] = Int64(d.outcome.ordinal); o[S.I_END_WALL] = d.outcomeWallMs; o[S.I_END_MODE] = Int64(d.outcomeMode)
                S.await(b, o, .end, d.outcomeWallMs, d.generation)
                if o === b.open { b.open = nil }
                if S.valid(o.c, S.INTENTION_RANGE) { S.add(&b.intentions, o, S.INTENTIONS) }
                changed = true
            }
        }
        if d.testOutcome != .none && d.testWallMs > 0 {
            var t: Row?
            for r in b.tests where r[S.X_WALL] == d.testWallMs { t = r }
            let next: [Int64] = [d.testWallMs, d.testStartWallMs, Int64(d.testOutcome.ordinal), d.testOffsetSeconds.map { Int64($0) } ?? S.NONE,
                                 d.testPaused ? 1 : 0, d.testScheduleOff.map { Int64($0) } ?? S.NONE, t?[S.X_WHY] ?? S.NONE]
            if S.valid(next, S.TEST_RANGE) && (t == nil || t!.c != next) {
                if let t { t.c = next } else { S.add(&b.tests, Row(next), S.TESTS) }
                changed = true
            }
        }
        return changed
    }
    static func add(_ list: inout [Row], _ row: Row, _ cap: Int) { list.append(row); while list.count > cap { list.removeFirst() } }

    // MARK: Storage

    /// Schedules this scooter's write: no sooner than 5 s after its last one, and no later than delayMs from now.
    private func dirty(_ scope: String, _ delayMs: Int64) {
        let now = elapsed()
        let at = Swift.max(now + delayMs, lastWrite[scope].map { $0 + Self.SPACING_MS } ?? now)
        if let current = due[scope], current <= at { return }
        due[scope] = at
    }
    private func write(_ scope: String) {
        due[scope] = nil; lastWrite[scope] = elapsed()
        guard let b = books[scope] else { return }
        let bytes = Self.encode(b)
        var ok = true
        do { try Self.store(dir.appendingPathComponent(scope), bytes) } catch { ok = false }
        books[scope]?.healthy = ok
    }

    public static func encode(_ b: Book) -> Data {
        var out = Data()
        func int(_ v: Int32) { withUnsafeBytes(of: v.bigEndian) { out.append(contentsOf: $0) } }
        func long(_ v: Int64) { withUnsafeBytes(of: v.bigEndian) { out.append(contentsOf: $0) } }
        func rows(_ rows: [[Int64]], _ columns: Int) {
            let count = UInt16(truncatingIfNeeded: rows.count)
            withUnsafeBytes(of: count.bigEndian) { out.append(contentsOf: $0) }
            out.append(UInt8(truncatingIfNeeded: columns))
            for r in rows { for i in 0..<columns { long(r[i]) } }
        }
        int(MAGIC); int(VERSION)
        var intentions = b.intentions.map { $0.c }
        if let open = b.open { intentions.append(open.c) }
        rows(intentions, I_COLUMNS); rows(b.tests.map { $0.c }, X_COLUMNS); rows(b.timeline.map { $0.c }, T_COLUMNS)
        rows(b.operations.map { $0.c }, O_COLUMNS); rows(b.changes.map { $0.c }, C_COLUMNS)
        rows(b.windows.map { $0.c }, W_COLUMNS)
        for w in b.windowSamples { rows(w.map { $0.c }, D_COLUMNS) }
        rows(b.fresh.map { f in f.map { Array($0.c.prefix(F_COLUMNS)) } ?? [Int64](repeating: NONE, count: F_COLUMNS) }, F_COLUMNS)
        rows(b.lastSeen.map { [$0.c] } ?? [], S_COLUMNS)
        out.append(b.lastSeenPending ? 1 : 0)
        rows(b.own.map { $0.c }, OW_COLUMNS)
        let crc = UInt64(ChargeEvidenceCRC.crc32(out))
        withUnsafeBytes(of: crc.bigEndian) { out.append(contentsOf: $0) }
        return out
    }

    /// A missing file is an empty book; a corrupt, oversized or unknown one reads as empty and unhealthy. Never throws.
    static func read(_ file: URL) -> Book {
        guard FileManager.default.fileExists(atPath: file.path) else { return Book() }
        // The size first, as Java's file.length() check: an oversized file is never loaded.
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? -1
        if size <= Int64(MAX_FILE_BYTES), size >= Int64(8 + CRC_BYTES), let data = try? Data(contentsOf: file),
           data.count <= MAX_FILE_BYTES, data.count >= 8 + CRC_BYTES, let b = decode(data) { return b }
        let empty = Book(); empty.healthy = false
        return empty
    }

    /// Java's decode: nil where Java throws (a damaged, unknown or out-of-range file).
    public static func decode(_ all: Data) -> Book? {
        let bytes = [UInt8](all)
        guard bytes.count <= MAX_FILE_BYTES, bytes.count >= 8 + CRC_BYTES else { return nil }
        let body = Array(bytes[0..<(bytes.count - CRC_BYTES)])
        var stored: UInt64 = 0
        for i in 0..<CRC_BYTES { stored = stored << 8 | UInt64(bytes[bytes.count - CRC_BYTES + i]) }
        guard stored == UInt64(ChargeEvidenceCRC.crc32(Data(body))) else { return nil }
        var at = 0
        func byte() -> UInt8? { guard at < body.count else { return nil }; defer { at += 1 }; return body[at] }
        func int() -> Int32? {
            guard at + 4 <= body.count else { return nil }
            var v: UInt32 = 0; for _ in 0..<4 { v = v << 8 | UInt32(body[at]); at += 1 }
            return Int32(bitPattern: v)
        }
        func long() -> Int64? {
            guard at + 8 <= body.count else { return nil }
            var v: UInt64 = 0; for _ in 0..<8 { v = v << 8 | UInt64(body[at]); at += 1 }
            return Int64(bitPattern: v)
        }
        func rows(_ columns: Int, _ cap: Int, _ ranges: [[Int64]]) -> [[Int64]]? {
            guard let hi = byte(), let lo = byte(), let stored = byte() else { return nil }
            let count = Int(hi) << 8 | Int(lo)
            guard Int(stored) == columns, count <= cap else { return nil }
            var out: [[Int64]] = []
            for _ in 0..<count {
                var r: [Int64] = []
                for _ in 0..<columns { guard let v = long() else { return nil }; r.append(v) }
                guard valid(r, ranges) else { return nil }
                out.append(r)
            }
            return out
        }
        let b = Book()
        guard let magic = int(), let version = int(), magic == MAGIC, version == VERSION || version == VERSION_2 || version == VERSION_1 else { return nil }
        var intentions: [[Int64]] = []
        if version == VERSION_2 {
            guard let read = rows(I_COLUMNS_V2, INTENTIONS + 1, Array(INTENTION_RANGE.prefix(I_COLUMNS_V2))) else { return nil }
            for r in read { intentions.append(r + [Int64](repeating: NONE, count: I_COLUMNS - I_COLUMNS_V2)) }
        } else if version == VERSION_1 {
            guard let read = rows(I_COLUMNS_V1, INTENTIONS + 1, Array(INTENTION_RANGE.prefix(I_COLUMNS_V1))) else { return nil }
            for r in read {
                let wide = Row(r + [Int64](repeating: NONE, count: I_COLUMNS - I_COLUMNS_V1))
                for m in Moment.allCases { m.clear(wide) }
                intentions.append(wide.c)
            }
        } else {
            guard let read = rows(I_COLUMNS, INTENTIONS + 1, INTENTION_RANGE) else { return nil }
            intentions = read
        }
        for r in intentions {
            if r[I_END] == END_OPEN { if b.open != nil { return nil }; b.open = Row(r) } else { b.intentions.append(Row(r)) }
        }
        if b.intentions.count > INTENTIONS { return nil }
        guard let tests = rows(X_COLUMNS, TESTS, TEST_RANGE), let timeline = rows(T_COLUMNS, TIMELINE, TIMELINE_RANGE),
              let operations = rows(O_COLUMNS, OPERATIONS, OPERATION_RANGE), let changes = rows(C_COLUMNS, CHANGES, CHANGE_RANGE),
              let windows = rows(W_COLUMNS, WINDOWS, WINDOW_RANGE) else { return nil }
        b.tests = tests.map(Row.init); b.timeline = timeline.map(Row.init); b.operations = operations.map(Row.init)
        b.changes = changes.map(Row.init); b.windows = windows.map(Row.init)
        for _ in windows { guard let samples = rows(D_COLUMNS, WINDOW_SAMPLES, DENSE_RANGE) else { return nil }; b.windowSamples.append(samples.map(Row.init)) }
        var fresh: [[Int64]] = []
        if version == VERSION {
            guard let read = rows(F_COLUMNS, Watched.allCases.count, FRESH_RANGE) else { return nil }
            fresh = read
        } else {
            // No record of when a run began: it begins at its last reading.
            guard let read = rows(F_COLUMNS_V2, Watched.allCases.count, Array(FRESH_RANGE.prefix(F_COLUMNS_V2))) else { return nil }
            for r in read { fresh.append(r + [r[F_WALL]]) }
        }
        guard fresh.count == Watched.allCases.count else { return nil }
        for (i, f) in fresh.enumerated() { b.fresh[i] = f[F_VALUE] == NONE ? nil : Row(f) }
        guard let last = rows(S_COLUMNS, 1, SAMPLE_RANGE), let pendingByte = byte() else { return nil }
        b.lastSeen = last.first.map(Row.init)
        b.lastSeenPending = pendingByte != 0 && b.lastSeen != nil
        if version == VERSION {
            guard let own = rows(OW_COLUMNS, OWN_WRITES, OWN_RANGE) else { return nil }
            b.own = own.map(Row.init)
        } else if version == VERSION_2 {
            // An own write the old rule still counted (issued at most 5 s before the last reading) belongs to that run.
            guard let own = rows(OW_COLUMNS_V2, OWN_WRITES, Array(OWN_RANGE.prefix(OW_COLUMNS_V2))) else { return nil }
            for r in own {
                // valid() lets an unknown key (NONE) through; Java's (int) cast would read row 0. A key outside the
                // watched list makes the book unhealthy here instead (#723 review F03).
                guard r[OW_KEY] >= 0, r[OW_KEY] < Int64(Watched.allCases.count) else { return nil }
                let f = b.fresh[Int(r[OW_KEY])]
                let run: Int64 = f != nil && r[OW_WALL] >= f![F_WALL] - 5_000 ? f![F_SINCE] : NONE
                b.own.append(Row(r + [run]))
            }
        }
        if at != body.count { return nil }
        return b
    }

    /// Each value unknown (NONE) or inside its column's range.
    public static func valid(_ row: [Int64], _ ranges: [[Int64]]) -> Bool {
        if row.count != ranges.count { return false }
        for (i, v) in row.enumerated() where v != NONE && (v < ranges[i][0] || v > ranges[i][1]) { return false }
        return true
    }

    static func store(_ file: URL, _ bytes: Data) throws {
        if bytes.count > MAX_FILE_BYTES { throw CocoaError(.fileWriteOutOfSpace) }
        let parent = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let temporary = parent.appendingPathComponent(file.lastPathComponent + ".tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try bytes.write(to: temporary)
        if rename(temporary.path, file.path) != 0 { throw CocoaError(.fileWriteUnknown) }
    }
}

/// CRC-32 (IEEE 802.3, java.util.zip.CRC32's), table-driven.
enum ChargeEvidenceCRC {
    static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for byte in data { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}
