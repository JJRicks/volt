// Android's readings history database on the iPhone (AppDataBackup.AndroidStorage's validateDatabase, historyProfiles and
// mergeHistory; TelemetryHistory's schema and retention), on SQLite. Apple platforms only: the Linux test build has no
// SQLite headers, so the restore tests there use FixtureHistoryDatabase and SQLiteHistoryTests skip.
//
// A backup's database is validated before anything opens it read-write: the 16-byte header, then opened read-only for
// version 1, an intact integrity check, only Android's tables and their exact columns. The merge works on a copy, never
// on the live file, and the copy is closed, checked and flushed before it is returned.
#if canImport(SQLite3)
import Foundation
import SQLite3

public struct SQLiteHistoryDatabase: HistoryDatabase {
    /// The wall clock retention prunes against (TelemetryHistory.applyRetention's `now`); tests pass a fixed one.
    public var now: () -> Int64
    public init(now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) { self.now = now }

    static let DB_BYTES: Int64 = 24 * 1024 * 1024, DAY: Int64 = 86_400_000
    static let REQUIRED: [(String, String)] = [
        ("latest", "profile,data"), ("profiles", "id,name"), ("keys", "id,name"), ("detail", "pid,kid,wall,value,session"),
        ("minute", "pid,kid,bucket,total,samples,last_value,first_wall,last_wall,first_session,last_session,gaps"),
        ("daily", "pid,kid,bucket,total,samples,last_value,first_wall,last_wall,first_session,last_session,gaps"),
    ]

    public func validate(_ database: URL) throws {
        let header = (try? ByteSource(file: database).readUpTo(16)) ?? []
        guard header == Array("SQLite format 3".utf8) + [0] else { throw BackupError("backup_engine_backup_history_database_invalid") }
        do {
            let db = try Connection(database, readOnly: true)
            guard try db.int("PRAGMA user_version") == 1, try db.text("PRAGMA integrity_check") == "ok" else { throw BackupError("backup_engine_backup_history_database_damaged") }
            let names = Set(Self.REQUIRED.map(\.0))
            for row in try db.rows("SELECT type,name,sql FROM sqlite_master WHERE type IN ('table','view','trigger')") {
                let type = row[0] ?? "", name = row[1] ?? "", sql = row[2]
                if type != "table" || sql == nil || !sql!.uppercased().hasPrefix("CREATE TABLE") || (!names.contains(name) && name != "android_metadata") {
                    throw BackupError("backup_engine_backup_history_database_unsupported")
                }
            }
            for (table, columns) in Self.REQUIRED {
                let found = try db.rows("PRAGMA table_info(" + table + ")").map { $0[1] ?? "" }.joined(separator: ",")
                guard found == columns else { throw BackupError("backup_engine_backup_history_database_missing") }
            }
        } catch let e as BackupError { throw e } catch { throw BackupError("backup_engine_backup_history_database_could_not_verified") }
    }

    public func profiles(_ database: URL) throws -> [String] {
        var result: [String] = []
        do {
            let db = try Connection(database, readOnly: true)
            for row in try db.rows("SELECT name FROM profiles UNION SELECT profile FROM latest") {
                guard result.count <= BackupProfiles.MAX_PROFILES else { break }
                if let name = row[0], !result.contains(name) { result.append(name) }
            }
        } catch { throw BackupError("backup_engine_backup_history_database_could_not_read") }
        if result.count > BackupProfiles.MAX_PROFILES { throw BackupError("backup_engine_backup_history_too_many") }
        return result
    }

    /// AndroidStorage.mergeHistory: a closed merged copy; this phone's rows win on every UNIQUE key, the backup's rows
    /// added under the mapped profile, the newest last-seen snapshot kept, then history's own retention.
    public func merge(live: URL?, incoming: URL, mapping: [String: String], out: URL) throws {
        for suffix in ["", "-journal"] { try? FileManager.default.removeItem(at: URL(fileURLWithPath: out.path + suffix)) }
        try BackupFiles.mkdir(out.deletingLastPathComponent())
        try Durable.copyFile(live ?? incoming, out, limit: BackupArchive.HISTORY_BYTES)
        do {
            let db = try Connection(out, readOnly: false)
            if live == nil { for table in ["latest", "detail", "minute", "daily", "profiles", "keys"] { try db.exec("DELETE FROM " + table) } }
            try db.exec("ATTACH DATABASE ? AS b", [incoming.path])
            var newest: [String: (Int64, String)] = [:]
            try db.exec("BEGIN")
            do {
                try db.exec("INSERT OR IGNORE INTO keys(name) SELECT name FROM b.keys")
                for (source, target) in mapping.sorted(by: { $0.key < $1.key }) {
                    try db.exec("INSERT OR IGNORE INTO profiles(name) VALUES(?)", [target])
                    guard let to = try db.optionalInt("SELECT id FROM profiles WHERE name=?", [target]) else { throw BackupError("backup_engine_readings_history_could_not_merged") }
                    if let from = try db.optionalInt("SELECT id FROM b.profiles WHERE name=?", [source]) {
                        try db.exec("INSERT OR IGNORE INTO detail(pid,kid,wall,value,session) SELECT ?,k.id,d.wall,d.value,d.session FROM b.detail d JOIN b.keys bk ON bk.id=d.kid JOIN keys k ON k.name=bk.name WHERE d.pid=?", [String(to), String(from)])
                        for table in ["minute", "daily"] {
                            try db.exec("INSERT OR IGNORE INTO " + table + "(pid,kid,bucket,total,samples,last_value,first_wall,last_wall,first_session,last_session,gaps) SELECT ?,k.id,r.bucket,r.total,r.samples,r.last_value,r.first_wall,r.last_wall,r.first_session,r.last_session,r.gaps FROM b." + table + " r JOIN b.keys bk ON bk.id=r.kid JOIN keys k ON k.name=bk.name WHERE r.pid=?", [String(to), String(from)])
                        }
                    }
                    // Last-seen readings: this phone's snapshot wins, else the newest backup snapshot.
                    if let data = try db.rows("SELECT data FROM b.latest WHERE profile=?", [source]).first?[0] ?? nil {
                        var wall: Int64 = 0
                        if let o = try? BackupJson.object(BackupJson.parse(data, 16)), let w = o["wall"]?.number { wall = OdometerRecord.javaLong(w) }
                        if newest[target] == nil || newest[target]!.0 < wall { newest[target] = (wall, data) }
                    }
                }
                for (target, latest) in newest.sorted(by: { $0.key < $1.key }) { try db.exec("INSERT OR IGNORE INTO latest(profile,data) VALUES(?,?)", [target, latest.1]) }
                try db.exec("COMMIT")
            } catch { try? db.exec("ROLLBACK"); throw error }
            try db.exec("DETACH DATABASE b")
            try retention(db, now())
            try db.exec("PRAGMA incremental_vacuum")
            db.close()
        } catch let e as BackupError { throw e } catch { throw BackupError("backup_engine_readings_history_could_not_merged") }
        let journal = URL(fileURLWithPath: out.path + "-journal")
        if BackupArchive.size(journal) > 0 { throw BackupError("backup_engine_readings_history_could_not_merged") }
        try? FileManager.default.removeItem(at: journal)
        if BackupArchive.size(out) > Self.DB_BYTES { throw BackupError("backup_engine_readings_history_too_large") }
        try Durable.syncFile(out)
    }

    /// TelemetryHistory.applyRetention: detail 7 days, minute 30, daily 730, in batches; then pressure pruning.
    func retention(_ db: Connection, _ now: Int64) throws {
        for (table, column, days) in [("detail", "wall", Int64(7)), ("minute", "bucket", 30), ("daily", "bucket", 730)] {
            for _ in 0..<32 {
                try db.exec("DELETE FROM " + table + " WHERE rowid IN (SELECT rowid FROM " + table + " WHERE " + column + "<? LIMIT 1000)", [String(now - days * Self.DAY)])
                if try db.int("SELECT changes()") == 0 { break }
            }
        }
        for _ in 0..<32 where try usedBytes(db) > 20 * 1024 * 1024 {
            var removed = false
            for table in ["detail", "minute", "daily"] {
                let time = table == "detail" ? "wall" : "bucket"
                try db.exec("DELETE FROM " + table + " WHERE rowid IN (SELECT rowid FROM " + table + " ORDER BY " + time + " LIMIT 2000)")
                removed = try db.int("SELECT changes()") > 0
                if removed { break }
            }
            if !removed { break }
        }
        try db.exec("PRAGMA incremental_vacuum(256)")
    }
    private func usedBytes(_ db: Connection) throws -> Int64 {
        max(0, try db.int("PRAGMA page_count") - db.int("PRAGMA freelist_count")) * (try db.int("PRAGMA page_size"))
    }

    public func rename(_ database: URL, _ map: [String: String]) throws {
        do {
            let db = try Connection(database, readOnly: false)
            try db.exec("BEGIN")
            for (from, to) in map.sorted(by: { $0.key < $1.key }) {
                try db.exec("UPDATE profiles SET name=? WHERE name=?", [to, from])
                try db.exec("UPDATE latest SET profile=? WHERE profile=?", [to, from])
            }
            try db.exec("COMMIT")
            db.close()
        } catch { throw BackupError("backup_engine_readings_history_could_not_merged") }
        try Durable.syncFile(database)
    }

    /// A small SQLite connection: text parameters, text results.
    final class Connection {
        private var db: OpaquePointer?
        init(_ url: URL, readOnly: Bool) throws {
            let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
            guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK else { sqlite3_close(db); db = nil; throw BackupError("backup_engine_backup_history_database_could_not_read") }
        }
        deinit { close() }
        func close() { if db != nil { sqlite3_close(db); db = nil } }
        private static let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func rows(_ sql: String, _ args: [String] = []) throws -> [[String?]] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw BackupError("backup_engine_readings_history_could_not_merged") }
            defer { sqlite3_finalize(statement) }
            for (i, a) in args.enumerated() { sqlite3_bind_text(statement, Int32(i + 1), a, -1, Self.TRANSIENT) }
            var result: [[String?]] = []
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW else { throw BackupError("backup_engine_readings_history_could_not_merged") }
                var row: [String?] = []
                for c in 0..<sqlite3_column_count(statement) {
                    row.append(sqlite3_column_text(statement, c).map { String(cString: $0) })
                }
                result.append(row)
            }
            return result
        }
        func exec(_ sql: String, _ args: [String] = []) throws { _ = try rows(sql, args) }
        func int(_ sql: String) throws -> Int64 { Int64(try rows(sql).first?.first.flatMap { $0 } ?? "0") ?? 0 }
        func text(_ sql: String) throws -> String? { try rows(sql).first?.first ?? nil }
        func optionalInt(_ sql: String, _ args: [String]) throws -> Int64? { (try rows(sql, args).first?.first ?? nil).flatMap { Int64($0) } }
    }
}
#endif
