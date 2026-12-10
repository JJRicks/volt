// The crash-safe restore (BackupTransaction.java), and the recovery of the older full restore's transaction
// (AppDataArchive.recover). Ported line for line: the same folder layout in the work folder (transaction/ with
// scope.bin, additions.bin, previous/, incoming/ and the state marker), the same order of writes, flushes and moves,
// and the same named boundaries (`step`), so each side's tests describe the other.
//
//   apply:   plan again and refuse a changed one → closed database → free space → build (merged history, prefs.bin) →
//            transaction/scope.bin → previous/ (snapshot of only what the plan touches) → additions.bin → staging renamed
//            to incoming/ → everything flushed → state "active" → moves, root swaps, database, preferences → live
//            folders flushed → state "committed" → transaction removed.
//   failure: before "active", the transaction folder is removed (live data untouched); after it, rollback.
//   launch:  `recover` before any store opens: no marker → remove; "committed" → remove; "active" → roll back.
//
// The caller pauses every writer of app data (recorders, the history database, settings) before `apply`, and runs
// `BackupRecovery.atLaunch` before anything reads a setting, a scooter, a ride or a recording.
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What the restore needs from the app's live data (BackupArchive.Storage, the restore's half). The third pull request
/// gives the iPhone's stores; `BackupTestStore` (tests) gives a folder with faults.
public protocol BackupRestoreStorage: BackupStorage {
    /// Every namespace's settings as they are now (all five, empty when none).
    func preferences() throws -> BackupPrefs
    /// Replaces the given namespaces only, one at a time, each atomically and flushed to disk before the next.
    func setPreferences(_ value: BackupPrefs) throws
    /// AppDataArchive.syncDirectory: a folder's names durable (default: F_FULLFSYNC on the folder).
    func syncDirectory(_ directory: URL) throws
    /// Free bytes where `directory` lives.
    func usableSpace(_ directory: URL) -> Int64
    /// A named boundary of the transaction, for fault injection in tests; the app does nothing.
    func step(_ boundary: String) throws
    /// A rollback's write of the settings saved before the restore (BackupTransaction.rollback, LegacyRestore): the
    /// iPhone installs no set-aside owner key from them (#1029 r3 F01). Default: setPreferences.
    func rollBackPreferences(_ value: BackupPrefs) throws
    /// The iPhone's stores (AppBackupStorage): a restore joins a backup's set-aside text (profiles.unreadable) into this
    /// phone's and never drops it, nor the owner keys it names, so Replace everything needn't guard them, and a merge
    /// of Scooters brings the backup's text in (#1004 r2 F10, F11). Android's rule (false): Replace drops the text.
    var joinsSetAside: Bool { get }
}
public extension BackupRestoreStorage {
    var joinsSetAside: Bool { false }
    func rollBackPreferences(_ value: BackupPrefs) throws { try setPreferences(value) }
    func syncDirectory(_ directory: URL) throws { try Durable.syncDirectory(directory) }
    func usableSpace(_ directory: URL) -> Int64 { BackupSpace.usable(directory) }
    func step(_ boundary: String) throws {}
}
enum BackupSpace {
    static func usable(_ directory: URL) -> Int64 {
        // Java's File.getUsableSpace gives 0 when it can't tell, which refuses the restore; so does this.
        #if canImport(Darwin)
        if let important = (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage {
            return important
        }
        #endif
        let free = (try? FileManager.default.attributesOfFileSystem(forPath: directory.path))?[.systemFreeSize] as? NSNumber
        return free?.int64Value ?? 0
    }
}

/// BackupArchive.Plan: the effect the rider reviewed. `preferences` holds only the namespaces it changes.
public struct BackupPlan {
    public let prepared: BackupPrepared
    public let categories: [String]
    public let replace: Bool
    public let mapping: OrderedMap<String>
    public let historyMapping: OrderedMap<String>
    /// Paths below files/ to add, sidecars before their journal.
    public let additions: [String]
    /// The review's lines in English (Plan.lines), compared to tell a changed plan.
    public let lines: [String]
    /// The review as the screen shows it (Plan.messages): the same lines, each rendered in the shown language when read.
    public let messages: [BackupLine]
    public let preferences: BackupPrefs
    public let history: Bool
    /// This phone's recordings folders when planned (BackupArchive.recordingsSeen): what Replace everything removes.
    public let recordings: String

    public init(prepared: BackupPrepared, categories: [String], replace: Bool, mapping: OrderedMap<String>, historyMapping: OrderedMap<String>,
                additions: [String], lines: [String], messages: [BackupLine]? = nil, preferences: BackupPrefs, history: Bool, recordings: String = "") {
        self.prepared = prepared; self.categories = categories; self.replace = replace; self.mapping = mapping
        self.historyMapping = historyMapping; self.additions = additions; self.lines = lines; self.preferences = preferences; self.history = history
        self.messages = messages ?? lines.map(BackupLine.text)
        self.recordings = recordings
    }
    /// Plan.same: the same effect on the same live data, so an approval still describes what apply will do. Replace
    /// everything removes every recording here, so a ride or charge saved, or still being written, since the review needs
    /// a fresh one; a merge removes none (its lines already count what it adds against what is here). Android #966.
    public func same(_ other: BackupPlan?) -> Bool {
        guard let other else { return false }
        return replace == other.replace && additions == other.additions && lines == other.lines && preferences == other.preferences
            && historyMapping == other.historyMapping && history == other.history && (!replace || recordings == other.recordings)
    }
}

/// BackupArchive.plan: builds the plan for a staged file against the live data (ported in its own pull request).
public protocol BackupPlanner {
    func plan(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared, categories: [String], replace: Bool, mapping: OrderedMap<String>) throws -> BackupPlan
}

public enum BackupTransaction {
    public static let MARGIN: Int64 = 64 * 1024 * 1024
    static let FOLDERS = ["rides", "phone-rides", "charge-recordings"]
    static let DATABASE = "telemetry-history.db"

    /// BackupTransaction.apply. The plan is built again first; a different one (saved data changed since the review) is
    /// refused with CHANGED, too little space with NO_SPACE, both before anything is written.
    public static func apply(_ storage: BackupRestoreStorage, _ approved: BackupPlan?, planner: BackupPlanner) throws {
        guard let approved else { throw BackupError("backup_engine_review_backup_first") }
        let prepared = approved.prepared
        // The restore's bar (2.0.9): the check that nothing changed since the review, the history merge, the safety copy
        // (this phone's data, for a rollback) and putting the backup in place: the added files counted, then the last
        // writes (the folders, readings history, settings and flushes) without a count, so the bar is full only once it
        // commits (Android #1040).
        let progress = storage.progress
        var copying: Int64 = 0
        if approved.replace { for folder in FOLDERS { copying += Durable.size(storage.files.appendingPathComponent(folder)) } }
        if approved.history && BackupFiles.isFile(storage.database) { copying += max(0, BackupArchive.size(storage.database)) }
        let merging = approved.history && !approved.replace
            ? RestoreProgress.cost(.history, max(0, BackupArchive.size(prepared.data.appendingPathComponent("database/" + DATABASE))) + max(0, BackupArchive.size(storage.database))) : 0
        progress.plan([.matching, .rides, .charges, .history, .safetyCopy, .saving, .saving],
                      [Int64(prepared.rides.count + prepared.charges.count) + 1, (Int64(prepared.rides.count) + 1) * RestoreProgress.perItem,
                       (Int64(prepared.charges.count) + 1) * RestoreProgress.perItem, merging, RestoreProgress.cost(.safetyCopy, copying),
                       (Int64(approved.additions.count) + 1) * RestoreProgress.perItem, 24 * RestoreProgress.perItem])
        let current = try planner.plan(storage, prepared, categories: approved.categories, replace: approved.replace, mapping: approved.mapping)
        guard current.same(approved) else { throw BackupError("backup_engine_saved_data_changed_review", code: .changed) }
        try checkDatabaseClosed(storage)
        let database = storage.database
        let incomingDatabase = prepared.data.appendingPathComponent("database/" + DATABASE)
        let databaseExisted = BackupFiles.isFile(database), history = approved.history
        let roots = approved.replace ? FOLDERS : []
        let live = try storage.preferences()
        var previousPrefs = BackupPrefs()
        // In the registry's order whatever the plan's order: scope.bin lists these names and rollback requires them equal
        // to the snapshot's, which BackupPreferences.encode writes in that order.
        for name in BackupPreferences.namespaces where approved.preferences[name] != nil { previousPrefs.put(name, live[name] ?? OrderedMap()) }
        var previousBytes = try BackupPreferences.encode(previousPrefs, namespaces: previousPrefs.keys)
        defer { previousBytes.wipe() }
        // Free space for the merged copy and the rollback snapshot, checked before any write.
        var need = MARGIN + 2 * Int64(previousBytes.count)
        if history && databaseExisted { need += BackupArchive.size(database) * (approved.replace ? 1 : 2) }
        if history && !approved.replace && BackupFiles.isFile(incomingDatabase) { need += BackupArchive.size(incomingDatabase) }
        for root in roots { need += Durable.size(storage.files.appendingPathComponent(root)) }
        if storage.usableSpace(storage.work) < need { throw BackupError("backup_engine_not_enough_free_storage", code: .noSpace) }
        let merged = prepared.directory.appendingPathComponent("merged.db")
        do {
            if history && !approved.replace {
                progress.step(.history, 0, .uncounted)
                try storage.history.merge(live: databaseExisted ? database : nil, incoming: incomingDatabase, mapping: approved.historyMapping.dictionary, out: merged)
                try storage.history.validate(merged)
                // Closed, checked and flushed before it can replace the live database.
                try Durable.syncFile(merged)
            }
            var bytes = try BackupPreferences.encode(approved.preferences, namespaces: approved.preferences.keys)
            try Durable.writeFile(prepared.directory.appendingPathComponent("prefs.bin"), &bytes)
            try storage.step("build")
        } catch {
            try? BackupFiles.deleteTree(merged)
            throw io(error, "backup_engine_restore_could_not_be_prepared")
        }
        let transaction = storage.work.appendingPathComponent("transaction")
        let previous = transaction.appendingPathComponent("previous"), incoming = transaction.appendingPathComponent("incoming")
        try BackupArchive.ensureNoTransaction(storage)
        // Created exclusively: two restores can never share one record (mkdir(2) fails when it exists).
        guard mkdir(transaction.path, 0o700) == 0 else {
            throw BackupError(errno == EEXIST ? "backup_engine_reopen_volt_finish_recovering" : "backup_engine_could_not_prepare_restore")
        }
        var active = false
        do {
            var scope = JavaDataWriter()
            scope.writeInt(2); scope.writeBoolean(approved.replace); scope.writeBoolean(history); scope.writeBoolean(databaseExisted)
            scope.writeInt(Int32(roots.count)); for root in roots { try scope.writeUTF(root) }
            scope.writeInt(Int32(previousPrefs.count)); for name in previousPrefs.keys { try scope.writeUTF(name) }
            var scopeBytes = scope.bytes
            try Durable.writeFile(transaction.appendingPathComponent("scope.bin"), &scopeBytes)
            progress.step(.safetyCopy, copying, .bytes)
            try BackupFiles.mkdir(previous)
            var snapshot = previousBytes
            try Durable.writeFile(previous.appendingPathComponent("prefs.bin"), &snapshot)
            if history && databaseExisted {
                try Durable.copyFile(database, previous.appendingPathComponent("database/" + DATABASE), limit: BackupArchive.HISTORY_BYTES, progress: progress)
            }
            // Copied side by side, each copy still flushed; the snapshot is whole before anything below runs.
            try RestoreWorkers.with { copies in
                for root in roots {
                    let from = storage.files.appendingPathComponent(root), to = previous.appendingPathComponent("files/" + root)
                    try BackupFiles.mkdir(to)
                    for child in try listing(from) {
                        copies.run { try Durable.copyFile(from.appendingPathComponent(child), to.appendingPathComponent(child), limit: BackupContainer.MAX_FILE_BYTES, progress: progress) }
                    }
                }
            }
            var data = prepared.directory.appendingPathComponent("data")
            var additions = JavaDataWriter()
            additions.writeInt(Int32(approved.additions.count))
            for path in approved.additions {
                try additions.writeUTF(path)
                try additions.writeUTF(try Durable.identity(try BackupFiles.contained(data, "files/" + path)))
            }
            var additionBytes = additions.bytes
            try Durable.writeFile(transaction.appendingPathComponent("additions.bin"), &additionBytes)
            do { try FileManager.default.moveItem(at: prepared.directory, to: incoming) } catch { throw BackupError("backup_engine_could_not_prepare_restore") }
            prepared.consumed = true
            // The whole snapshot and its parent chain are durable before live writes are allowed.
            try syncDirectories(storage, transaction)
            try storage.syncDirectory(storage.work)
            try storage.syncDirectory(storage.work.deletingLastPathComponent())
            try storage.syncDirectory(storage.work.deletingLastPathComponent().deletingLastPathComponent())
            try storage.step("snapshot")
            try state(storage, transaction, "active"); active = true
            try storage.step("active")
            data = incoming.appendingPathComponent("data")
            progress.step(.saving, Int64(approved.additions.count), .items)
            for path in approved.additions {
                let target = storage.files.appendingPathComponent(path), source = try BackupFiles.contained(data, "files/" + path)
                try BackupFiles.mkdir(target.deletingLastPathComponent())
                let owned = try Durable.identity(source)
                try Durable.makeLive(source)
                // Same file system; never replaces an existing name (nor one differing only in case), and the file keeps its identity.
                try Durable.moveNew(source, target)
                guard owned == (try Durable.identity(target)) else { throw BackupError("backup_engine_recording_storage_changed_during") }
                try storage.step("move:" + path)
                progress.add(1)
            }
            // The rest has no count: Saving's words stay, and the bar moves on its own until the restore commits (#1038 F06).
            progress.step(.saving, 0, .uncounted)
            for root in roots {
                let target = storage.files.appendingPathComponent(root), source = data.appendingPathComponent("files/" + root)
                try BackupFiles.deleteTree(target)
                if isDirectory(source) {
                    try Durable.makeLive(source)
                    do { try FileManager.default.moveItem(at: source, to: target) } catch { throw BackupError("backup_engine_could_not_prepare_restore") }
                } else { try BackupFiles.mkdir(target) }
                try storage.step("root:" + root)
            }
            if history {
                for suffix in ["-journal", "-wal", "-shm"] { try BackupFiles.deleteTree(URL(fileURLWithPath: database.path + suffix)) }
                let replacement = approved.replace ? data.appendingPathComponent("database/" + DATABASE) : incoming.appendingPathComponent("merged.db")
                if BackupFiles.isFile(replacement) {
                    try BackupFiles.mkdir(database.deletingLastPathComponent())
                    try Durable.makeLive(replacement)
                    try Durable.replace(replacement, database)
                } else { try BackupFiles.deleteTree(database) }
                try storage.step("database")
            }
            if !approved.preferences.isEmpty { try storage.setPreferences(approved.preferences) }
            try storage.step("preferences")
            try syncLive(storage)
            try storage.step("live-sync")
            try storage.step("commit")
            try state(storage, transaction, "committed")
        } catch {
            if active {
                do { try rollback(storage, transaction) } catch { throw BackupError("common_restore_failed") }
            } else { try? BackupFiles.deleteTree(transaction) }
            throw io(error, "backup_engine_restore_failed_data_kept")
        }
        // A committed restore stays committed if removing its private recovery copy fails; startup cleans it.
        do { try storage.step("cleanup"); try BackupFiles.deleteTree(transaction) } catch {}
    }

    /// BackupTransaction.needsRecovery: anything left in the work folder (a transaction or a staging).
    public static func needsRecovery(_ storage: BackupStorage) -> Bool {
        guard FileManager.default.fileExists(atPath: storage.work.path) else { return false }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: storage.work.path) else { return true }
        return !names.isEmpty
    }

    /// BackupTransaction.recover: run before any store opens. True if a restore was rolled back. Repeatable: a recovery
    /// interrupted anywhere ends in the same place when run again.
    @discardableResult
    public static func recover(_ storage: BackupRestoreStorage) throws -> Bool {
        let work = storage.work
        guard FileManager.default.fileExists(atPath: work.path) || BackupFiles.isLink(work) else { return false }
        guard isDirectory(work), !BackupFiles.isLink(work), (try? FileManager.default.contentsOfDirectory(atPath: work.path)) != nil else {
            throw BackupError("backup_engine_restore_recovery_folder_unavailable")
        }
        let transaction = work.appendingPathComponent("transaction")
        let exists = FileManager.default.fileExists(atPath: transaction.path) || BackupFiles.isLink(transaction)
        // Version 1 full restores (and a category restore that died before its scope existed).
        if exists && !FileManager.default.fileExists(atPath: transaction.appendingPathComponent("scope.bin").path) { return try LegacyRestore.recover(storage) }
        var recovered = false
        if exists {
            guard isDirectory(transaction), !BackupFiles.isLink(transaction) else { throw BackupError("backup_engine_restore_recovery_record_unavailable") }
            let marker = transaction.appendingPathComponent("state")
            if !FileManager.default.fileExists(atPath: marker.path) { try BackupFiles.deleteTree(transaction) } // Live data was never touched.
            else {
                let value = String(decoding: try readFile(marker, 32), as: UTF8.self)
                if value == "committed" { try BackupFiles.deleteTree(transaction) }
                else if value == "active" { try rollback(storage, transaction); recovered = true }
                else { throw BackupError("backup_engine_restore_recovery_record_unreadable_keep") }
            }
        }
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: work.path) else { throw BackupError("backup_engine_restore_recovery_folder_cannot_read") }
        for name in children {
            if BackupFiles.matches(BackupFiles.whole("stage-[a-f0-9-]{36}"), name) { try BackupFiles.deleteTree(work.appendingPathComponent(name)) }
            else { throw BackupError("backup_engine_unexpected_restore_recovery_file") }
        }
        return recovered
    }

    static func rollback(_ storage: BackupRestoreStorage, _ transaction: URL) throws {
        var scope = JavaDataReader(try readFile(transaction.appendingPathComponent("scope.bin"), 4096))
        guard try scope.readInt() == 2 else { throw BackupError("backup_engine_restore_recovery_record_unreadable_keep") }
        let replace = try scope.readBoolean(), history = try scope.readBoolean(), databaseExisted = try scope.readBoolean()
        var roots: [String] = [], namespaces: [String] = []
        var count = Int(try scope.readInt())
        guard count >= 0, count <= FOLDERS.count else { throw BackupError("backup_engine_restore_recovery_record_unreadable") }
        for _ in 0..<count {
            let root = try scope.readUTF()
            guard FOLDERS.contains(root), !roots.contains(root) else { throw BackupError("backup_engine_restore_recovery_record_unreadable") }
            roots.append(root)
        }
        count = Int(try scope.readInt())
        guard count >= 0, count <= BackupPreferences.namespaces.count else { throw BackupError("backup_engine_restore_recovery_record_unreadable") }
        for _ in 0..<count {
            let name = try scope.readUTF()
            guard BackupPreferences.namespaces.contains(name), !namespaces.contains(name) else { throw BackupError("backup_engine_restore_recovery_record_unreadable") }
            namespaces.append(name)
        }
        guard scope.read() == -1 else { throw BackupError("backup_engine_restore_recovery_record_unreadable") }
        if replace && roots.count != FOLDERS.count { throw BackupError("backup_engine_restore_recovery_record_unreadable") }
        let previous = transaction.appendingPathComponent("previous")
        var prefsBytes = try readFile(previous.appendingPathComponent("prefs.bin"), BackupPreferences.MAX_PREFERENCES)
        let prefs = try BackupPreferences.decode(prefsBytes, subset: true)
        prefsBytes.wipe()
        guard prefs.keys == namespaces else { throw BackupError("backup_engine_restore_recovery_record_unreadable") }
        var additions = OrderedMap<String>()
        var list = JavaDataReader(try readFile(transaction.appendingPathComponent("additions.bin"), 16 * 1024 * 1024))
        count = Int(try list.readInt())
        guard count >= 0, count <= BackupContainer.MAX_ENTRIES else { throw BackupError("backup_engine_invalid_restore_recovery_list") }
        for _ in 0..<count {
            let path = try list.readUTF(), owned = try list.readUTF()
            guard BackupFiles.allowedFile("files/" + path), !owned.isEmpty, owned.utf16.count <= 512, additions.put(path, owned) == nil else {
                throw BackupError("backup_engine_invalid_restore_recovery_path")
            }
        }
        guard list.read() == -1 else { throw BackupError("backup_engine_invalid_restore_recovery_list") }
        // A committed rename can succeed before its directory sync fails: re-arm before any rollback write.
        try state(storage, transaction, "active")
        // Discard staged new data first so recovery can reclaim space for the old data.
        try BackupFiles.deleteTree(transaction.appendingPathComponent("incoming"))
        for path in additions.keys.reversed() {
            let file = try BackupFiles.contained(storage.files, path)
            // Only a file this restore installed is removed; anything unrelated at that name stays.
            if FileManager.default.fileExists(atPath: file.path), (try? Durable.identity(file)) == additions[path] {
                do { try FileManager.default.removeItem(at: file) } catch { throw BackupError("backup_engine_could_not_roll_back_interrupted_restore") }
            }
        }
        for root in roots {
            let target = storage.files.appendingPathComponent(root), source = previous.appendingPathComponent("files/" + root)
            try BackupFiles.deleteTree(target); try BackupFiles.mkdir(target)
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: source.path) else { throw BackupError("backup_engine_restore_snapshot_incomplete_keep") }
            for child in children { try Durable.copyFile(source.appendingPathComponent(child), target.appendingPathComponent(child), limit: BackupContainer.MAX_FILE_BYTES) }
            try Durable.makeLive(target)
        }
        if history {
            let database = storage.database
            for suffix in ["", "-journal", "-wal", "-shm"] { try BackupFiles.deleteTree(URL(fileURLWithPath: database.path + suffix)) }
            if databaseExisted {
                try Durable.copyFile(previous.appendingPathComponent("database/" + DATABASE), database, limit: BackupArchive.HISTORY_BYTES)
                try Durable.makeLive(database)
            }
        }
        if !prefs.isEmpty { try storage.rollBackPreferences(prefs) }
        try syncLive(storage)
        try state(storage, transaction, "committed")
        try BackupFiles.deleteTree(transaction)
    }

    /// File syncs alone don't persist names: the live folders are durable before `committed`.
    static func syncLive(_ storage: BackupRestoreStorage) throws {
        for folder in FOLDERS {
            let url = storage.files.appendingPathComponent(folder)
            if FileManager.default.fileExists(atPath: url.path) { try storage.syncDirectory(url) }
        }
        try storage.syncDirectory(storage.files)
        let databases = storage.database.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: databases.path) { try storage.syncDirectory(databases) }
        try storage.syncDirectory(storage.files.deletingLastPathComponent())
    }
    /// The state marker: written to state.tmp, flushed, renamed over `state`, and the folder flushed, so the marker
    /// never claims more than is on disk.
    static func state(_ storage: BackupRestoreStorage, _ transaction: URL, _ value: String) throws {
        let temporary = transaction.appendingPathComponent("state.tmp")
        var bytes = Array(value.utf8)
        try Durable.writeFile(temporary, &bytes)
        guard rename(temporary.path, transaction.appendingPathComponent("state").path) == 0 else { throw BackupError("backup_engine_could_not_save_restore") }
        try storage.syncDirectory(transaction)
    }
    /// AppDataArchive.syncDirectories: every folder below, deepest first; a link is refused.
    static func syncDirectories(_ storage: BackupRestoreStorage, _ directory: URL) throws {
        if BackupFiles.isLink(directory) { throw BackupError("backup_engine_unexpected_restore_storage_link") }
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { throw BackupError("backup_engine_restore_storage_cannot_read") }
        for child in children where isDirectory(directory.appendingPathComponent(child)) { try syncDirectories(storage, directory.appendingPathComponent(child)) }
        try storage.syncDirectory(directory)
    }
    static func checkDatabaseClosed(_ storage: BackupStorage) throws {
        for suffix in ["-journal", "-wal", "-shm"] where BackupArchive.size(URL(fileURLWithPath: storage.database.path + suffix)) > 0 {
            throw BackupError("backup_engine_history_still_open_close")
        }
    }
    static func readFile(_ url: URL, _ maximum: Int) throws -> [UInt8] { try BackupFiles.readBounded(try ByteSource(file: url), maximum) }
    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }
    /// A folder's names, or none when it doesn't exist; one that exists but can't be listed is refused.
    static func listing(_ folder: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { throw BackupError("backup_engine_recording_folder_could_not_read") }
        return names
    }
    static func io(_ error: Error, _ key: String) -> Error { error is BackupError ? error : BackupError(key) }
}

/// AppDataArchive.recover: the older full restore's transaction (no scope.bin), still rolled back by its own rules.
enum LegacyRestore {
    static func recover(_ storage: BackupRestoreStorage) throws -> Bool {
        let work = storage.work
        if FileManager.default.fileExists(atPath: work.path) && (!BackupTransaction.isDirectory(work) || BackupFiles.isLink(work)
            || (try? FileManager.default.contentsOfDirectory(atPath: work.path)) == nil) { throw BackupError("backup_engine_restore_recovery_folder_unavailable") }
        let transaction = work.appendingPathComponent("transaction")
        var recovered = false
        if FileManager.default.fileExists(atPath: transaction.path) {
            guard BackupTransaction.isDirectory(transaction), !BackupFiles.isLink(transaction) else { throw BackupError("backup_engine_restore_recovery_record_unavailable") }
            // A version 2 category transaction lists its scope; only BackupTransaction may roll it back.
            if FileManager.default.fileExists(atPath: transaction.appendingPathComponent("scope.bin").path) { throw BackupError("backup_engine_restore_recovery_record_needs_app") }
            let state = transaction.appendingPathComponent("state")
            if !FileManager.default.fileExists(atPath: state.path) { try BackupFiles.deleteTree(transaction) } // Snapshot was incomplete; live data was never touched.
            else {
                let value = String(decoding: try BackupTransaction.readFile(state, 32), as: UTF8.self)
                if value == "committed" { try BackupFiles.deleteTree(transaction) }
                else if value == "active" { try rollback(storage, transaction); recovered = true }
                else { throw BackupError("backup_engine_restore_recovery_record_unreadable_keep") }
            }
        }
        let children = try? FileManager.default.contentsOfDirectory(atPath: work.path)
        if children == nil && FileManager.default.fileExists(atPath: work.path) { throw BackupError("backup_engine_restore_recovery_folder_cannot_read") }
        for name in children ?? [] {
            if BackupFiles.matches(BackupFiles.whole("stage-[a-f0-9-]{36}"), name) { try BackupFiles.deleteTree(work.appendingPathComponent(name)) }
            else { throw BackupError("backup_engine_unexpected_restore_recovery_file") }
        }
        return recovered
    }
    private static func rollback(_ storage: BackupRestoreStorage, _ transaction: URL) throws {
        let previous = transaction.appendingPathComponent("previous")
        let prefs = try BackupPreferences.decode(try BackupTransaction.readFile(previous.appendingPathComponent("preferences.bin"), BackupPreferences.MAX_PREFERENCES))
        // A committed rename can succeed before its directory sync fails. Re-arm recovery durably before rollback writes.
        try BackupTransaction.state(storage, transaction, "active")
        // Discard staged new data first so recovery can reclaim enough disk space for the old data.
        try BackupFiles.deleteTree(transaction.appendingPathComponent("incoming"))
        try replace(storage, previous, prefs)
        try BackupTransaction.state(storage, transaction, "committed")
        try BackupFiles.deleteTree(transaction)
    }
    /// AppDataArchive.replace: every recording folder, the database and all settings from `source`.
    private static func replace(_ storage: BackupRestoreStorage, _ source: URL, _ prefs: BackupPrefs) throws {
        for name in BackupTransaction.FOLDERS { try BackupFiles.deleteTree(storage.files.appendingPathComponent(name)) }
        for suffix in ["", "-journal", "-wal", "-shm"] { try BackupFiles.deleteTree(URL(fileURLWithPath: storage.database.path + suffix)) }
        for name in BackupTransaction.FOLDERS {
            let target = storage.files.appendingPathComponent(name)
            try BackupFiles.mkdir(target)
            let from = source.appendingPathComponent("files/" + name)
            for file in (try? FileManager.default.contentsOfDirectory(atPath: from.path)) ?? [] {
                try Durable.copyFile(from.appendingPathComponent(file), target.appendingPathComponent(file), limit: BackupContainer.MAX_FILE_BYTES)
            }
            try Durable.makeLive(target)
        }
        let db = source.appendingPathComponent("database/" + BackupTransaction.DATABASE)
        if FileManager.default.fileExists(atPath: db.path) { try Durable.copyFile(db, storage.database, limit: 64 * 1024 * 1024); try Durable.makeLive(storage.database) }
        try storage.rollBackPreferences(prefs)
        for name in BackupTransaction.FOLDERS { try storage.syncDirectory(storage.files.appendingPathComponent(name)) }
        try storage.syncDirectory(storage.files)
        let databaseDirectory = storage.database.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: databaseDirectory.path) { try storage.syncDirectory(databaseDirectory) }
        try storage.syncDirectory(storage.files.deletingLastPathComponent())
    }
}

extension OrderedMap where Value == String {
    var dictionary: [String: String] { var d: [String: String] = [:]; for (k, v) in entries { d[k] = v }; return d }
}
