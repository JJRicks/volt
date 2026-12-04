// Android's readings history (src/com/jjricks/volt/TelemetryHistory.java) on the iPhone: the same SQLite file
// ("telemetry-history.db", schema version 1), the same statements, the same three resolutions (detail rows kept 7 days,
// minute buckets 30 days, day buckets 2 years), the same size limits (24 MiB of database, pruned oldest-first above
// 20 MiB used) and the same "latest" snapshot per scooter. Display data only: no connection decision reads it.
//
// One serial worker owns the connection (Android's single-thread executor); callbacks go back through `reply` (the
// main queue in the app). The clock is injected (Android reads System.currentTimeMillis at the same points).
// Apple platforms only: the Linux build has no SQLite headers. The pure parts (the catalog, units, which readings are
// averaged, the Java-style JSON of the snapshot) are in TelemetryHistoryRules.swift and run on Linux too.
#if canImport(SQLite3)
import Foundation
import SQLite3

public final class TelemetryHistory {
    public typealias Reading = HistoryReading
    public typealias Snapshot = HistorySnapshot
    public typealias Point = HistoryPoint

    public static let LIMIT_BYTES: Int64 = 50 * 1024 * 1024
    /// Leaves room for a rollback journal as large as the main database.
    static let DB_BYTES: Int64 = 24 * 1024 * 1024
    static let DAY: Int64 = 86_400_000
    public static let NAME = "telemetry-history.db"
    /// Android's SQLiteConnection (android_database_SQLiteConnection.cpp, BUSY_TIMEOUT_MS = 2500): a statement that
    /// meets another connection's lock on the file waits up to this long for it instead of failing at once. Without it a
    /// second TelemetryHistory on the same file (the app's model replaced by Back up & restore's, or tests' models)
    /// made a write fail with SQLITE_BUSY, and record() dropped it.
    static let BUSY_TIMEOUT_MS: Int32 = 2500

    // Storage states: English ids (Storage.status); HistoryStorage.statusText shows them.
    public static let STORED = "Stored on this phone"
    public static let UNAVAILABLE = "History storage unavailable"
    public static let UNAVAILABLE_LIVE = "History storage unavailable; live readings still work"
    public static let READ_FAILED = "Could not read history"
    public static let CLEARED = "History cleared"
    public static let CLEAR_FAILED = "Could not clear history"

    public struct Storage: Equatable {
        public let bytes: Int64, limitBytes: Int64, detailedRows: Int64, minuteRows: Int64, dailyRows: Int64
        public let status: String
    }

    public let file: URL
    let now: () -> Int64
    let worker: DispatchQueue
    var reply: (@escaping () -> Void) -> Void
    private var db: HistorySQL?
    private var previous: [String: Snapshot] = [:]
    private var sessions: [String: Int64] = [:]
    private let lock = NSLock()
    private var _status = STORED
    private var closed = false
    private var lastMaintenance: Int64 = 0

    public var status: String {
        get { lock.lock(); defer { lock.unlock() }; return _status }
        set { lock.lock(); _status = newValue; lock.unlock() }
    }

    /// `file` is the database (the app's: Application Support/databases/telemetry-history.db, where #718's backup reads
    /// it). `reply` runs each callback (the app passes the main queue); tests run them where they are.
    public init(file: URL, now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
                reply: @escaping (@escaping () -> Void) -> Void = { action in DispatchQueue.main.async(execute: action) }) {
        self.file = file
        self.now = now
        self.reply = reply
        worker = DispatchQueue(label: "telemetry-history")
        // A history closed on this file may still have work queued (AppSession.restart replaces the model at once): this
        // one runs nothing until that work and its close have run, as Android's next service starts only after
        // closeAndAwait. Otherwise an old write could land after this one's clear or its newer rows.
        Self.handOverLock.lock(); let before = Self.closing[Self.key(file)]; Self.handOverLock.unlock()
        if let before { worker.async { before.sync {} } }
    }

    /// The last history closed on each file (by path), whose queue a new history on that file waits for.
    private static let handOverLock = NSLock()
    private static var closing: [String: DispatchQueue] = [:]
    private static func key(_ file: URL) -> String { file.standardizedFileURL.path }

    // MARK: the worker

    private func task(_ action: @escaping () -> Void) {
        lock.lock(); let open = !closed; lock.unlock()
        if open { worker.async(execute: action) }
    }

    /// Runs everything accepted so far (tests, and a backup that must see every write).
    public func drain() { worker.sync {} }

    /// Android's helper.getWritableDatabase(): opened (and created) on first use, configured as Database.onConfigure.
    func database() throws -> HistorySQL {
        if let db { return db }
        let opened = try HistorySQL.open(file)
        db = opened
        return opened
    }

    // MARK: the latest snapshot

    public func load(_ profile: String, _ callback: @escaping (Snapshot) -> Void) {
        task { [self] in
            var result = Snapshot.empty
            do { result = try loadNow(try database(), profile) } catch { status = Self.UNAVAILABLE }
            let delivered = result
            reply { callback(delivered) }
        }
    }

    /// `lenient`: a malformed snapshot (a hand-edited restore) reads as none, so the next write replaces it instead of
    /// failing every write for that scooter (#738 r1; Android's write throws on it). A database error still throws.
    private func loadNow(_ db: HistorySQL, _ profile: String, lenient: Bool = false) throws -> Snapshot {
        if let row = try db.query("SELECT data FROM latest WHERE profile=?", [.text(profile)]).first, let data = row[0].text {
            if lenient { return (try? HistoryJSON.decode(data)) ?? .empty }
            return try HistoryJSON.decode(data)
        }
        return .empty
    }

    /// At most once every five seconds from a real connected session (the caller's rule); the latest snapshot is kept
    /// whether or not history is enabled.
    public func record(_ profile: String?, _ snapshot: Snapshot, session: Int64, enabled: Bool) {
        #if DEBUG
        if recordsOff { return }
        #endif
        guard let profile, !profile.isEmpty else { return }
        task { [self] in
            do {
                let db = try database()
                try maintain(db, now(), force: false)
                try write(db, profile, snapshot, session, enabled)
                status = Self.STORED
            } catch {
                status = Self.UNAVAILABLE_LIVE
                do {
                    let db = try database()
                    try Self.prunePressure(db)
                    try write(db, profile, snapshot, session, enabled)
                    status = Self.STORED
                } catch {}
            }
        }
    }

    private func write(_ db: HistorySQL, _ profile: String, _ snapshot: Snapshot, _ session: Int64, _ enabled: Bool) throws {
        let prior = try previous[profile] ?? loadNow(db, profile, lenient: true)
        // A first report can race the async UI cache load; retain other saved metrics.
        var mergedReadings = prior.readings
        mergedReadings.putAll(snapshot.readings)
        var mergedFeatures = prior.features
        mergedFeatures.putAll(snapshot.features)
        let latest = Snapshot(readings: mergedReadings, features: mergedFeatures, capturedWallMs: snapshot.capturedWallMs)
        // One transaction per record, as Android's record (beginTransaction per call). The connection is always in
        // autocommit here in production, so this always opens and closes its own; the guard only lets the DEBUG
        // recordAll put many records in one transaction of its own (renders and tests).
        let own = db.autocommit
        if own { try db.exec("BEGIN EXCLUSIVE") }
        do {
            try db.exec("INSERT OR REPLACE INTO latest(profile,data) VALUES(?,?)", [.text(profile), .text(HistoryJSON.encode(latest))])
            if enabled {
                let pid = try Self.id(db, "profiles", "name", profile)
                let changedSession = sessions[profile] != session
                for r in snapshot.readings.values {
                    guard HistoryCatalog.known(r.key), let number = r.number, r.capturedWallMs > 0, r.live else { continue }
                    let before = prior.readings[r.key]
                    if !changedSession, let before, before.capturedWallMs == r.capturedWallMs { continue }
                    let kid = try Self.id(db, "keys", "name", r.key)
                    try db.exec("INSERT OR IGNORE INTO detail(pid,kid,wall,value,session) VALUES(?,?,?,?,?)",
                                [.int(pid), .int(kid), .int(r.capturedWallMs), .double(number), .int(session)])
                    let minute: Int64 = r.capturedWallMs / 60_000 * 60_000
                    let day: Int64 = r.capturedWallMs / Self.DAY * Self.DAY
                    try Self.aggregate(db, "minute", pid, kid, minute, r.capturedWallMs, number, session)
                    try Self.aggregate(db, "daily", pid, kid, day, r.capturedWallMs, number, session)
                }
            }
            if own { try db.exec("COMMIT") }
        } catch {
            if own { try? db.exec("ROLLBACK") }
            throw error
        }
        previous[profile] = latest
        sessions[profile] = session
    }

    #if DEBUG
    /// Tests only, set when the model is made and never changed after: record() and recordAll() keep nothing. For app
    /// tests that drive long simulated time and never read the history (Dec 4 2026: one of them wrote ~600 MB of
    /// per-record transactions). Never set by the app; false leaves record() exactly as in a release build.
    public var recordsOff = false

    /// Renders and tests only: each (snapshot, session) recorded as record() would record it, in order, the same rows, in a single
    /// transaction (Dec 4 2026: the Data & history renders' 2,000 made-up snapshots, one transaction each, wrote about
    /// 100 KB of journal and pages per snapshot, about 0.6 GB per test run). Never used for real readings.
    public func recordAll(_ profile: String?, _ snapshots: [(snapshot: Snapshot, session: Int64)], enabled: Bool) {
        guard !recordsOff, let profile, !profile.isEmpty, !snapshots.isEmpty else { return }
        task { [self] in
            do {
                let db = try database()
                let (before, beforeSession) = (previous[profile], sessions[profile])
                try db.exec("BEGIN EXCLUSIVE")
                do {
                    // record()'s steps for each snapshot, maintenance included, inside the one transaction.
                    for (snapshot, session) in snapshots {
                        try maintain(db, now(), force: false)
                        try write(db, profile, snapshot, session, enabled)
                    }
                    try db.exec("COMMIT")
                } catch {
                    try? db.exec("ROLLBACK")
                    (previous[profile], sessions[profile]) = (before, beforeSession)
                    throw error
                }
                status = Self.STORED
            } catch {
                status = Self.UNAVAILABLE_LIVE
            }
        }
    }

    /// Tests: whether the connection is outside a transaction (SQLite's autocommit), read on the worker.
    func autocommitNow() throws -> Bool { try worker.sync { try database().autocommit } }
    #endif

    static func id(_ db: HistorySQL, _ table: String, _ column: String, _ text: String) throws -> Int64 {
        if let row = try db.query("SELECT id FROM " + table + " WHERE " + column + "=?", [.text(text)]).first, let id = row[0].int {
            return id
        }
        try db.exec("INSERT INTO " + table + "(" + column + ") VALUES(?)", [.text(text)])
        return db.lastRowID
    }

    static func aggregate(_ db: HistorySQL, _ table: String, _ pid: Int64, _ kid: Int64, _ bucket: Int64, _ wall: Int64,
                          _ value: Double, _ session: Int64) throws {
        // UPDATE then INSERT (Android 8's SQLite has no UPSERT).
        try db.exec("UPDATE " + table + " SET total=total+?,samples=samples+1,last_value=?,last_wall=?,gaps=CASE"
                    + " WHEN last_session!=? THEN 1 ELSE gaps END,last_session=? WHERE pid=? AND kid=? AND bucket=?",
                    [.double(value), .double(value), .int(wall), .int(session), .int(session), .int(pid), .int(kid), .int(bucket)])
        if try db.int("SELECT changes()") > 0 { return }
        try db.exec("INSERT INTO " + table + "(pid,kid,bucket,total,samples,last_value,first_wall,last_wall,first_session,last_session,gaps)"
                    + " VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                    [.int(pid), .int(kid), .int(bucket), .double(value), .int(1), .double(value), .int(wall), .int(wall),
                     .int(session), .int(session), .int(0)])
    }

    // MARK: reading it back

    /// Adaptive resolution and at most about 600 points. Missing connection intervals stay gaps.
    public func query(_ profile: String?, _ key: String, from fromWall: Int64, to toWall: Int64, _ callback: @escaping ([Point]) -> Void) {
        task { [self] in
            var result: [Point] = []
            do {
                if HistoryCatalog.known(key), let profile, toWall > fromWall {
                    result = try queryNow(try database(), profile, key, max(0, fromWall), toWall)
                }
            } catch { status = Self.READ_FAILED }
            let delivered = result
            reply { callback(delivered) }
        }
    }

    /// Numeric keys with retained samples for this scooter, including keys absent from latest.
    public func recordedKeys(_ profile: String?, _ callback: @escaping ([String]) -> Void) {
        task { [self] in
            var keys: [String] = []
            do {
                if let profile {
                    let sql = "SELECT DISTINCT k.name FROM keys k JOIN ("
                        + "SELECT kid FROM detail WHERE pid=(SELECT id FROM profiles WHERE name=?) UNION "
                        + "SELECT kid FROM minute WHERE pid=(SELECT id FROM profiles WHERE name=?) UNION "
                        + "SELECT kid FROM daily WHERE pid=(SELECT id FROM profiles WHERE name=?)) d ON k.id=d.kid"
                    for row in try database().query(sql, [.text(profile), .text(profile), .text(profile)]) {
                        if let name = row[0].text, HistoryCatalog.known(name), !keys.contains(name) { keys.append(name) }
                    }
                }
            } catch { status = Self.READ_FAILED }
            let result = keys
            reply { callback(result) }
        }
    }

    /// A zero window means all retained history, with resolution by its actual age.
    public func queryWindow(_ profile: String?, _ key: String, windowMs: Int64, to toWall: Int64, _ callback: @escaping ([Point]) -> Void) {
        task { [self] in
            var result: [Point] = []
            do {
                if HistoryCatalog.known(key), let profile, toWall > 0, windowMs >= 0 {
                    let db = try database()
                    var from: Int64 = windowMs > 0 ? max(0, toWall - windowMs) : Int64.max
                    if windowMs == 0 {
                        for table in ["detail", "minute", "daily"] { from = min(from, try Self.firstWall(db, table, profile, key, 0, toWall)) }
                    }
                    if from <= toWall { result = try queryNow(db, profile, key, max(0, from - 1), toWall) }
                }
            } catch { status = Self.READ_FAILED }
            let delivered = result
            reply { callback(delivered) }
        }
    }

    private func queryNow(_ db: HistorySQL, _ profile: String, _ key: String, _ from: Int64, _ to: Int64) throws -> [Point] {
        let span: Int64 = to - from
        let oldestAge: Int64 = max(0, now() - from)
        var table: String
        if span <= 12 * 3_600_000 && oldestAge < 7 * Self.DAY { table = "detail" }
        else if span <= 30 * Self.DAY && oldestAge < 30 * Self.DAY { table = "minute" }
        else { table = "daily" }
        // Size pressure can evict a fine tier before its age limit: prefer a surviving coarser tier when it retains an
        // earlier part of the requested interval.
        var first = try Self.firstWall(db, table, profile, key, from, to)
        if table == "detail" {
            let minuteFirst = try Self.firstWall(db, "minute", profile, key, from, to)
            if minuteFirst < first { table = "minute"; first = minuteFirst }
        }
        if table != "daily" {
            let dailyFirst = try Self.firstWall(db, "daily", profile, key, from, to)
            if dailyFirst < first { table = "daily" }
        }
        let resolution: Int64 = table == "detail" ? 5000 : table == "minute" ? 60_000 : Self.DAY
        let wallColumn = table == "detail" ? "d.wall" : "d.last_wall"
        var sql = table == "detail"
            ? "SELECT d.wall,d.value,1,d.value,d.session,d.session,0 FROM detail d"
            : "SELECT d.last_wall,d.total,d.samples,d.last_value,d.first_session,d.last_session,d.gaps FROM " + table + " d"
        sql += " JOIN profiles p ON p.id=d.pid JOIN keys k ON k.id=d.kid WHERE p.name=? AND k.name=? AND "
            + wallColumn + ">=? AND " + wallColumn + "<=? ORDER BY " + wallColumn
        var out: [Point] = []
        let width: Int64 = max(resolution, (span + 600) / 600)
        var bucket: Int64 = -1, lastWall: Int64 = 0, lastSession: Int64 = 0, pointWall: Int64 = 0
        var total = 0.0, last = 0.0
        var count: Int64 = 0
        var gap = true
        let averaged = HistoryCatalog.averaged(key)
        for row in try db.query(sql, [.text(profile), .text(key), .text(String(from)), .text(String(to))]) {
            let wall = row[0].long, nextBucket: Int64 = (wall - from) / width
            let firstSession = row[4].long, endSession = row[5].long
            let boundary = lastWall == 0 || firstSession != lastSession || wall - lastWall > resolution * 3 || row[6].long != 0
            if bucket >= 0 && nextBucket != bucket {
                let denominator = Double(max(1, count))
                out.append(Point(wallMs: pointWall, value: averaged ? total / denominator : last, gapBefore: gap))
                total = 0
                count = 0
                gap = boundary
            } else if boundary { gap = true }
            bucket = nextBucket
            pointWall = wall
            total += row[1].double
            count += row[2].long
            last = row[3].double
            lastWall = wall
            lastSession = endSession
        }
        if count > 0 { out.append(Point(wallMs: pointWall, value: averaged ? total / Double(count) : last, gapBefore: gap)) }
        return out
    }

    static func firstWall(_ db: HistorySQL, _ table: String, _ profile: String, _ key: String, _ from: Int64, _ to: Int64) throws -> Int64 {
        let wall = table == "detail" ? "d.wall" : "d.last_wall"
        let rows = try db.query("SELECT MIN(" + wall + ") FROM " + table + " d JOIN profiles p ON p.id=d.pid JOIN keys k ON k.id=d.kid"
                                + " WHERE p.name=? AND k.name=? AND " + wall + ">=? AND " + wall + "<=?",
                                [.text(profile), .text(key), .text(String(from)), .text(String(to))])
        return rows.first?[0].int ?? Int64.max
    }

    // MARK: storage, clearing, retention

    public func storage(_ callback: @escaping (Storage) -> Void) {
        task { [self] in
            var detail: Int64 = 0, minute: Int64 = 0, daily: Int64 = 0
            do {
                let db = try database()
                try maintain(db, now(), force: false)
                detail = try db.int("SELECT COUNT(*) FROM detail")
                minute = try db.int("SELECT COUNT(*) FROM minute")
                daily = try db.int("SELECT COUNT(*) FROM daily")
            } catch { status = Self.UNAVAILABLE }
            let result = Storage(bytes: bytes(), limitBytes: Self.LIMIT_BYTES, detailedRows: detail, minuteRows: minute,
                                 dailyRows: daily, status: status)
            reply { callback(result) }
        }
    }

    /// nil clears every scooter. Last-known readings and timelines both go.
    public func clear(_ profile: String?, _ completion: @escaping () -> Void) {
        task { [self] in
            do {
                let db = try database()
                if let profile {
                    for table in ["detail", "minute", "daily"] {
                        var removed: Int64
                        repeat {
                            try db.exec("DELETE FROM " + table + " WHERE rowid IN (SELECT rowid FROM " + table
                                        + " WHERE pid IN (SELECT id FROM profiles WHERE name=?) LIMIT 1000)", [.text(profile)])
                            removed = try db.int("SELECT changes()")
                        } while removed > 0
                    }
                    try db.exec("DELETE FROM latest WHERE profile=?", [.text(profile)])
                    try db.exec("DELETE FROM profiles WHERE name=?", [.text(profile)])
                    previous[profile] = nil
                    sessions[profile] = nil
                    try db.exec("PRAGMA incremental_vacuum")
                } else {
                    db.close()
                    self.db = nil
                    if !Self.deleteDatabase(file) && FileManager.default.fileExists(atPath: file.path) {
                        throw HistorySQL.Failure.io
                    }
                    previous.removeAll()
                    sessions.removeAll()
                    _ = try database()
                }
                status = Self.CLEARED
            } catch { status = Self.CLEAR_FAILED }
            reply(completion)
        }
    }

    /// SQLiteDatabase.deleteDatabase: the file, its journal, -shm and -wal, and any master journals.
    static func deleteDatabase(_ file: URL) -> Bool {
        let fm = FileManager.default
        var deleted = (try? fm.removeItem(at: file)) != nil
        for suffix in ["-journal", "-shm", "-wal"] { deleted = ((try? fm.removeItem(atPath: file.path + suffix)) != nil) || deleted }
        let folder = file.deletingLastPathComponent(), prefix = file.lastPathComponent + "-mj"
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        return deleted
    }

    func bytes() -> Int64 {
        var total: Int64 = 0
        for suffix in ["", "-journal", "-wal", "-shm"] {
            if let size = (try? FileManager.default.attributesOfItem(atPath: file.path + suffix))?[.size] as? NSNumber { total += size.int64Value }
        }
        return total
    }

    private func maintain(_ db: HistorySQL, _ now: Int64, force: Bool) throws {
        if !force && now - lastMaintenance < 60_000 && bytes() < 22 * 1024 * 1024 { return }
        try Self.applyRetention(db, now)
        lastMaintenance = now
    }

    /// The retention rules (also applied to a restore's merged copy before it replaces history).
    static func applyRetention(_ db: HistorySQL, _ now: Int64) throws {
        let rules: [(String, String, Int64)] = [("detail", "wall", now - 7 * DAY), ("minute", "bucket", now - 30 * DAY),
                                                 ("daily", "bucket", now - 730 * DAY)]
        for (table, column, cutoff) in rules {
            for _ in 0..<32 {
                // Android binds an Object[] argument by type: a Java String here (Long.toString).
                try db.exec("DELETE FROM " + table + " WHERE rowid IN (SELECT rowid FROM " + table + " WHERE " + column + "<? LIMIT 1000)",
                            [.text(String(cutoff))])
                if try db.int("SELECT changes()") == 0 { break }
            }
        }
        try prunePressure(db)
        try db.exec("PRAGMA incremental_vacuum(256)")
    }

    static func prunePressure(_ db: HistorySQL) throws {
        var i = 0
        while i < 32, try usedBytes(db) > 20 * 1024 * 1024 {
            var removed = false
            for table in ["detail", "minute", "daily"] {
                let time = table == "detail" ? "wall" : "bucket"
                try db.exec("DELETE FROM " + table + " WHERE rowid IN (SELECT rowid FROM " + table + " ORDER BY " + time + " LIMIT 2000)")
                removed = try db.int("SELECT changes()") > 0
                if removed { break }
            }
            if !removed { break }
            i += 1
        }
    }

    static func usedBytes(_ db: HistorySQL) throws -> Int64 {
        let pages = try db.int("PRAGMA page_count"), free = try db.int("PRAGMA freelist_count"), size = try db.int("PRAGMA page_size")
        return max(0, pages - free) * size
    }

    /// Runs the retention rules now, as maintenance would (tests, and the Data & history page's storage line).
    func retainNow() throws { try Self.applyRetention(try database(), now()) }

    // MARK: backups

    private var suspended = false
    /// A backup or restore is about to copy or replace the file (ScooterService.prepareDataMaintenance closes it): what
    /// was accepted runs, the connection closes, and new work waits until resumeAfterBackup. The snapshots this
    /// instance remembered are dropped, so a restored file's are read afresh.
    ///
    /// The queue is held inside the same block that closes the connection, so nothing queued behind the close can run
    /// before the resume (Android's closeAndAwait stops taking work before its close runs). Holding it after the block
    /// returned left a gap: a write queued meanwhile reopened the file and wrote into it while a backup copied it.
    public func pauseForBackup() {
        lock.lock()
        if suspended || closed { lock.unlock(); return }
        suspended = true
        lock.unlock()
        worker.sync { db?.close(); db = nil; previous.removeAll(); worker.suspend() }
        afterPauseClosed?()
    }
    /// Tests: runs on the pausing thread as soon as pauseForBackup's close has returned.
    var afterPauseClosed: (() -> Void)?

    public func resumeAfterBackup() {
        lock.lock()
        guard suspended else { lock.unlock(); return }
        suspended = false
        lock.unlock()
        worker.resume()
    }

    // MARK: closing

    /// Accepts no more work; what was accepted runs, then the connection closes. A pause is lifted, so its held work
    /// runs and the close is reached (a history on the same file opened later waits for both).
    public func close() {
        lock.lock()
        if closed { lock.unlock(); return }
        closed = true
        let held = suspended
        suspended = false
        lock.unlock()
        worker.async { [self] in db?.close(); db = nil }
        Self.handOverLock.lock(); Self.closing[Self.key(file)] = worker; Self.handOverLock.unlock()
        if held { worker.resume() }
    }

    public var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    /// Drains accepted reads and writes and closes SQLite before a backup copies or a restore replaces the file. Off the
    /// main thread only.
    public func closeAndWait() {
        dispatchPrecondition(condition: .notOnQueue(.main))
        close()
        worker.sync {}
    }
}

/// A connection with Android's settings and typed arguments, as SQLiteDatabase binds them (a Java String as text, a
/// Long as an integer, a Double as a real).
final class HistorySQL {
    enum Value { case int(Int64), double(Double), text(String), null }
    struct Cell {
        let raw: Value
        var text: String? { if case .text(let s) = raw { return s }; if case .int(let i) = raw { return String(i) }; return nil }
        var int: Int64? { if case .int(let i) = raw { return i }; if case .double(let d) = raw { return Int64(d) }; return nil }
        /// Cursor.getLong: a NULL reads 0.
        var long: Int64 { int ?? 0 }
        /// Cursor.getDouble: a NULL reads 0.
        var double: Double { if case .double(let d) = raw { return d }; if case .int(let i) = raw { return Double(i) }; return 0 }
    }
    enum Failure: Error { case open, statement(Int32), io, configuration }

    private var handle: OpaquePointer?
    private static let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init(_ handle: OpaquePointer?) { self.handle = handle }
    deinit { close() }

    /// SQLiteOpenHelper with Database's settings: rollback journal (DELETE, never WAL), incremental auto-vacuum, temp
    /// store in memory, synchronous NORMAL, at most DB_BYTES; version 1 created on first open, any other refused.
    static func open(_ file: URL) throws -> HistorySQL {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            throw Failure.open
        }
        sqlite3_busy_timeout(handle, TelemetryHistory.BUSY_TIMEOUT_MS)
        let db = HistorySQL(handle)
        guard try db.query("PRAGMA journal_mode=DELETE").first?[0].text?.lowercased() == "delete" else { throw Failure.configuration }
        try db.exec("PRAGMA auto_vacuum=INCREMENTAL")
        try db.exec("PRAGMA temp_store=MEMORY")
        try db.exec("PRAGMA synchronous=NORMAL")
        // SQLiteDatabase.setMaximumSize: whole pages, rounded up.
        let pageSize = try db.int("PRAGMA page_size")
        var pages: Int64 = TelemetryHistory.DB_BYTES / pageSize
        if TelemetryHistory.DB_BYTES % pageSize != 0 { pages += 1 }
        _ = try db.query("PRAGMA max_page_count = " + String(pages))
        let version = try db.int("PRAGMA user_version")
        if version == 0 {
            try db.exec("BEGIN EXCLUSIVE")
            do {
                try db.exec("CREATE TABLE latest(profile TEXT PRIMARY KEY,data TEXT NOT NULL)")
                try db.exec("CREATE TABLE profiles(id INTEGER PRIMARY KEY,name TEXT UNIQUE NOT NULL)")
                try db.exec("CREATE TABLE keys(id INTEGER PRIMARY KEY,name TEXT UNIQUE NOT NULL)")
                try db.exec("CREATE TABLE detail(pid INTEGER,kid INTEGER,wall INTEGER,value REAL,session INTEGER,UNIQUE(pid,kid,wall))")
                try db.exec("CREATE INDEX detail_time ON detail(wall)")
                for table in ["minute", "daily"] {
                    try db.exec("CREATE TABLE " + table + "(pid INTEGER,kid INTEGER,bucket INTEGER,total REAL,samples INTEGER,"
                                + "last_value REAL,first_wall INTEGER,last_wall INTEGER,first_session INTEGER,last_session INTEGER,"
                                + "gaps INTEGER,UNIQUE(pid,kid,bucket))")
                    try db.exec("CREATE INDEX " + table + "_time ON " + table + "(bucket)")
                }
                try db.exec("PRAGMA user_version=1")
                try db.exec("COMMIT")
            } catch {
                try? db.exec("ROLLBACK")
                throw error
            }
        } else if version != 1 {
            throw Failure.configuration
        }
        return db
    }

    func close() { if handle != nil { sqlite3_close(handle); handle = nil } }

    var lastRowID: Int64 { sqlite3_last_insert_rowid(handle) }
    /// Outside any transaction (SQLite's autocommit mode).
    var autocommit: Bool { sqlite3_get_autocommit(handle) != 0 }

    #if DEBUG
    /// Tests: every statement this connection runs from now on, in order, as written (sqlite3_trace_v2).
    private(set) var statements: [String] = []
    func traceStatements() {
        statements = []
        sqlite3_trace_v2(handle, UInt32(SQLITE_TRACE_STMT), { _, context, _, sql in
            if let context, let sql { Unmanaged<HistorySQL>.fromOpaque(context).takeUnretainedValue().statements.append(String(cString: sql.assumingMemoryBound(to: CChar.self))) }
            return 0
        }, Unmanaged.passUnretained(self).toOpaque())
    }
    #endif

    @discardableResult
    func query(_ sql: String, _ args: [Value] = []) throws -> [[Cell]] {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK else { sqlite3_finalize(statement); throw Failure.statement(prepared) }
        defer { sqlite3_finalize(statement) }
        for (i, a) in args.enumerated() {
            let index = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(statement, index, v)
            case .double(let v): sqlite3_bind_double(statement, index, v)
            case .text(let v): sqlite3_bind_text(statement, index, v, -1, Self.TRANSIENT)
            case .null: sqlite3_bind_null(statement, index)
            }
        }
        var rows: [[Cell]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw Failure.statement(step) }
            var row: [Cell] = []
            for c in 0..<sqlite3_column_count(statement) {
                switch sqlite3_column_type(statement, c) {
                case SQLITE_INTEGER: row.append(Cell(raw: .int(sqlite3_column_int64(statement, c))))
                case SQLITE_FLOAT: row.append(Cell(raw: .double(sqlite3_column_double(statement, c))))
                case SQLITE_NULL: row.append(Cell(raw: .null))
                default: row.append(Cell(raw: .text(sqlite3_column_text(statement, c).map { String(cString: $0) } ?? "")))
                }
            }
            rows.append(row)
        }
        return rows
    }

    func exec(_ sql: String, _ args: [Value] = []) throws { try query(sql, args) }
    func int(_ sql: String) throws -> Int64 { try query(sql).first?.first?.int ?? 0 }
}
#endif
