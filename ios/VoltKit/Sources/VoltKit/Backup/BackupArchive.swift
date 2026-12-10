// Opening Android's backup files on the iPhone, read-only (BackupArchive.sniff and stage, AppDataArchive.extract):
// a version 2 category backup, the older full backup (version 1), a `.voltrides` file, a dashboard layout file and the
// older pairing-only owner file are recognised by their first bytes, never by name, then checked and decrypted into a
// private staging folder with every limit and refusal Android has. Staging changes no live data. The restore plan and
// its transaction (BackupArchive.plan, BackupTransaction) come in the next pull request and start from `BackupPrepared`.
import Foundation

// MARK: - What staging asks of the app

/// The readings history database (Android's SQLite `telemetry-history.db`), behind the three questions the backup code
/// asks of it. The iPhone answers them once it keeps that history; tests use `FakeHistoryDatabase`.
public protocol HistoryDatabase {
    /// Storage.validateDatabase: refuse a file that is not a readable history database.
    func validate(_ database: URL) throws
    /// Storage.historyProfiles: the profile IDs (`profiles.name` rows) of a validated database, in its order.
    func profiles(_ database: URL) throws -> [String]
    /// Storage.mergeHistory: a closed, checked and flushed copy of `live` (may be nil) plus `incoming`'s rows, remapped
    /// source → destination profile, this phone's rows winning; `live` is never touched. The restore validates it and
    /// flushes it again (F_FULLFSYNC) before it replaces the live database. Not used by staging.
    func merge(live: URL?, incoming: URL, mapping: [String: String], out: URL) throws
    /// A staged (private) copy's profile names renamed (AppBackup.canonicalize): `profiles.name` and `latest.profile`.
    func rename(_ database: URL, _ map: [String: String]) throws
}

/// Storage.dashboardLayout: a validated layout file as [dashboard, columns, slot 1, slot 2, slot 3] (nil = empty slot),
/// or nil when the JSON is not a dashboard layout file.
public protocol DashboardLayoutReader {
    func layout(_ json: String) throws -> [String?]?
}

/// Where staging works, and the app facts it checks against (BackupArchive.Storage, the parts staging uses).
public protocol BackupStorage {
    /// The app's files folder (Android's getFilesDir: rides/, phone-rides/, charge-recordings/).
    var files: URL { get }
    /// The history database's path.
    var database: URL { get }
    /// The private work folder (Android's no_backup/app-data-transfer): staging folders and the restore record.
    var work: URL { get }
    /// This app's version code; a backup from a newer Volt is refused.
    var versionCode: Int32 { get }
    var history: HistoryDatabase { get }
    var layouts: DashboardLayoutReader { get }
    /// Storage.validateProfiles: an extra check of a backup's `profiles.items` (none by default).
    func validateProfiles(_ items: String) throws
    /// Where this call reports how far it has got (the Restore screen's bar, 2.0.9); none by default.
    var progress: RestoreProgress { get }
    /// The iPhone's stores bring a backup's scooter IDs to the iPhone's spelling once staged (AppBackup.canonicalize):
    /// opening a file plans a share of its bar for that. False by default.
    var renamesProfiles: Bool { get }
}
public extension BackupStorage {
    func validateProfiles(_ items: String) throws {}
    var progress: RestoreProgress { .none }
    var renamesProfiles: Bool { false }
}

// MARK: - What staging returns

/// BackupArchive.Source: a scooter the backup knows by its profile ID.
public struct BackupSource: Equatable, Sendable {
    public let id, name, serial: String
}

/// BackupArchive.Recording: one staged ride (with its sidecars) or charge.
public struct BackupRecording: Equatable, Sendable {
    public let id, path, profile: String
    public let wall, mono: Int64
    public let readable: Bool
    /// Paths below files/, sidecars first, journal last.
    public let group: [String]
}

/// A stage's rides compared for another scooter without being written (BackupArchive.mappedDigest): by file, the digest
/// for one scooter of that file as it was (its identity, size and date). Any thread.
final class MappedDigests: @unchecked Sendable {
    private let lock = NSLock()
    private var known: [String: (key: String, digest: (Int64, [UInt8]))] = [:]
    func get(_ path: String, _ key: String) -> (Int64, [UInt8])? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = known[path], entry.key == key else { return nil }
        return entry.digest
    }
    func put(_ path: String, _ key: String, _ digest: (Int64, [UInt8])) { lock.lock(); known[path] = (key, digest); lock.unlock() }
}

/// BackupArchive.Prepared: a staged file and what it holds.
public final class BackupPrepared {
    /// v2, v1, rides, layout or owner.
    public let kind: String
    public let directory, data: URL
    public let createdAtMs: Int64
    public let complete: Bool
    /// The categories in the file, in registry order, with an item count for the preview.
    public let categories: OrderedMap<Int>
    public let sources: [BackupSource]
    public let preferences: BackupPrefs
    public let profiles: [BackupProfile]
    public let rides, charges: [BackupRecording]
    public let orphans: [String]
    public let history: [String]
    public let fileCount, preferenceCount: Int
    public let totalBytes: Int64
    /// The version code of the app that made the backup (v2); 0 where the format records none.
    public internal(set) var appVersionCode: Int32 = 0
    public internal(set) var consumed = false
    /// Rides a review compared for another scooter without writing them (BackupArchive.mappedDigest, #1042 r1 F03).
    let mapped = MappedDigests()
    public var encrypted: Bool { kind == "v2" || kind == "v1" }

    init(kind: String, directory: URL, data: URL, created: Int64, complete: Bool, categories: OrderedMap<Int>, sources: [BackupSource],
         preferences: BackupPrefs, profiles: [BackupProfile], rides: [BackupRecording], charges: [BackupRecording], orphans: [String],
         history: [String], files: Int, bytes: Int64) {
        self.kind = kind; self.directory = directory; self.data = data; createdAtMs = created; self.complete = complete
        self.categories = categories; self.sources = sources; self.preferences = preferences; self.profiles = profiles
        self.rides = rides; self.charges = charges; self.orphans = orphans; self.history = history
        fileCount = files; totalBytes = bytes
        preferenceCount = preferences.entries.reduce(0) { $0 + $1.value.count }
    }
}

// MARK: - Recognising and staging

public enum BackupArchive {
    public static let FORMAT = "volt-app-data", LAYOUT_SOURCE = "layout-file", NO_SCOOTER = "unconfigured"
    public static let VERSION: Int32 = 2
    static let MAX_MANIFEST = 1024 * 1024, MAX_LAYOUT = 1024 * 1024, MAX_OWNER = 16 * 1024
    static let HISTORY_BYTES: Int64 = 64 * 1024 * 1024
    /// BackupRegistry.CATEGORIES, in order.
    public static let CATEGORIES = ["scooters", "dashboards", "preferences", "rides", "charges", "history", "scooter-preferences"]
    static let REGISTRY_VERSION: Int32 = 1
    static let MANIFEST = "manifest.bin", UNASSIGNED = "prefs/unassigned.bin", DATABASE = "database/telemetry-history.db"

    /// What a picked file is, from its first bytes.
    public enum Kind: Int, Sendable { case unsupported = 0, encrypted = 1, rideFile = 2, layoutFile = 3 }

    /// BackupArchive.sniff: "VOLTBKP" is an encrypted backup, a ZIP header a ride file, a "{" after an optional byte
    /// order mark and white space a layout or owner file; anything else is not Volt's.
    public static func sniff(_ head: [UInt8]) -> Kind {
        let length = head.count
        if length >= 7 && Array(head[0..<7]) == Array("VOLTBKP".utf8) { return .encrypted }
        if length >= 4 && head[0] == 0x50 && head[1] == 0x4b && head[2] == 3 && head[3] == 4 { return .rideFile }
        var i = length >= 3 && head[0] == 0xef && head[1] == 0xbb && head[2] == 0xbf ? 3 : 0
        while i < length && [0x20, 0x09, 0x0d, 0x0a].contains(head[i]) { i += 1 }
        return i < length && head[i] == 0x7b ? .layoutFile : .unsupported
    }

    /// Before a picked file is copied into the app (#724 r2 F05): what its first bytes and size already refuse, as staging
    /// would refuse it, so a large file that only looks like Volt's isn't copied first. A ride backup's ZIP opens with
    /// its manifest (RideArchive.stage's first entry); a layout or pairing file is at most MAX_LAYOUT bytes. An error key,
    /// or nil to copy it.
    public static func refusedBeforeCopy(_ head: [UInt8], size: Int64?) -> String? {
        switch sniff(head) {
        case .unsupported: return "backup_engine_choose_volt_backup_file"
        case .encrypted: return nil
        case .layoutFile: return (size ?? 0) > Int64(MAX_LAYOUT) ? "backup_engine_backup_exceeds_supported_storage" : nil
        case .rideFile:
            let name = Array(RideArchive.MANIFEST.utf8)
            guard head.count >= 30 + name.count, Int(head[26]) | Int(head[27]) << 8 == name.count,
                  Array(head[30..<(30 + name.count)]) == name else { return "backup_engine_choose_volt_ride_backup" }
            return nil
        }
    }

    /// Stages a picked file. A password is needed only for an encrypted backup. On any failure the staging folder is
    /// removed before the error is thrown; a finished staging is removed by `discard`.
    public static func stage(_ storage: BackupStorage, file: URL, password: String?) throws -> BackupPrepared {
        try stage(storage, try ByteSource(file: file), password: password)
    }
    public static func stage(_ storage: BackupStorage, stream: InputStream, password: String?) throws -> BackupPrepared {
        try stage(storage, ByteSource(stream: stream), password: password)
    }
    static func stage(_ storage: BackupStorage, _ input: ByteSource, password: String?) throws -> BackupPrepared {
        try ensureNoTransaction(storage)
        let head = try input.readUpTo(64)
        input.unread(head)
        switch sniff(head) {
        case .encrypted: return try encrypted(storage, input, password)
        case .rideFile: return try rides(storage, input)
        case .layoutFile: return try jsonFile(storage, input)
        case .unsupported: throw BackupError("backup_engine_choose_volt_backup_file")
        }
    }

    /// BackupArchive.discard: removes an unconsumed staging folder (it holds decrypted owner keys).
    public static func discard(_ storage: BackupStorage, _ prepared: BackupPrepared?) throws {
        guard let prepared, !prepared.consumed, BackupFiles.isStage(storage, prepared.directory) else { return }
        try BackupFiles.deleteTree(prepared.directory)
        prepared.consumed = true
    }

    static func ensureNoTransaction(_ storage: BackupStorage) throws {
        if FileManager.default.fileExists(atPath: storage.work.appendingPathComponent("transaction").path) {
            throw BackupError("backup_engine_reopen_volt_finish_recovering")
        }
    }
    static func newStage(_ storage: BackupStorage) throws -> URL {
        try BackupFiles.mkdir(storage.work)
        Backup.platform.protectPrivateFolder(storage.work)
        let directory = storage.work.appendingPathComponent("stage-" + UUID().uuidString.lowercased())
        try BackupFiles.mkdir(directory)
        Backup.platform.protectPrivateFolder(directory)
        return directory
    }
    /// BackupArchive.failed: remove the half-staged folder, then report the original failure.
    static func failed(_ directory: URL, _ failure: Error) -> Error {
        try? BackupFiles.deleteTree(directory)
        return failure is BackupError ? failure : BackupError("backup_engine_backup_could_not_opened")
    }

    // MARK: encrypted backups

    private static func encrypted(_ storage: BackupStorage, _ input: ByteSource, _ password: String?) throws -> BackupPrepared {
        try BackupContainer.requirePassword(password)
        let directory = try newStage(storage)
        let progress = storage.progress
        // Decrypting takes the first tenth of the bar; the rest is planned once the backup's own list of contents is read.
        progress.plan([.unpacking, .unpacking], [1, 9])
        progress.step(.unpacking, progress.sourceBytes, .uncounted)
        do {
            let payload = directory.appendingPathComponent("payload.zip")
            // Authenticate every record, including the terminal record, before interpreting ZIP input. The payload is this
            // stage's own temporary copy, read back at once and removed: no flush (a stage never outlives a restart).
            let sink = try FileSink(creating: payload)
            do { try BackupContainer.decrypt(progress.counting(input), sink, password: password!); try sink.close(sync: false) } catch { try? sink.close(sync: false); throw error }
            let data = directory.appendingPathComponent("data")
            try BackupFiles.mkdir(data)
            let format: String
            do {
                let zip = ZipReader(try ByteSource(file: payload))
                guard let first = try zip.nextEntry(), !first.isDirectory, first.name == MANIFEST else { throw BackupError("backup_engine_not_supported_volt_app") }
                var manifest = JavaDataReader(try BackupFiles.readBounded(zip, MAX_MANIFEST))
                format = try manifest.readUTF()
            }
            let result: BackupPrepared
            if format == "volt-full-app-data" {
                let legacy = try extractV1(storage, payload, data)
                result = try finish(storage, "v1", directory, data, legacy.created, true, CATEGORIES, legacy.preferences, nil, legacy.count, legacy.total)
            } else if format == FORMAT {
                result = try extractV2(storage, payload, directory, data)
            } else { throw BackupError("backup_engine_unsupported_backup_format") }
            do { try FileManager.default.removeItem(at: payload) } catch { throw BackupError("backup_engine_could_not_remove_temporary_backup") }
            return result
        } catch { throw failed(directory, error) }
    }

    /// AppDataArchive.extract: the older full backup (manifest, every preference, the recording files, the database).
    static func extractV1(_ storage: BackupStorage, _ archive: URL, _ data: URL) throws -> (created: Int64, total: Int64, count: Int, preferences: BackupPrefs) {
        var seen = Set<String>(), folded = Set<String>()
        var total: Int64 = 0, count = 0
        var prefs: BackupPrefs?
        let zip = ZipReader(try ByteSource(file: archive))
        guard let first = try zip.nextEntry(), first.name == MANIFEST, !first.isDirectory else { throw BackupError("backup_engine_not_supported_volt_app") }
        var input = JavaDataReader(try BackupFiles.readBounded(zip, 256))
        guard try input.readUTF() == "volt-full-app-data", try input.readInt() == 1 else { throw BackupError("backup_engine_unsupported_backup_format") }
        let created = try input.readLong(), version = try input.readInt(), expectedCount = try input.readInt(), expectedBytes = try input.readLong()
        if input.read() != -1 || created <= 0 || version <= 0 || version > storage.versionCode || expectedCount < 0 || Int(expectedCount) > BackupContainer.MAX_ENTRIES
            || expectedBytes < 0 || expectedBytes > BackupContainer.MAX_BYTES {
            throw BackupError("backup_engine_backup_needs_compatible_newer")
        }
        seen.insert(MANIFEST)
        // The older format lists no sizes per kind: the rides' check is planned by every byte (Android #1038 r1 F01: the
        // unpack is counted here too, so the bar never waits at the first tenth).
        let progress = storage.progress
        planChecks(progress, unpack: expectedBytes, rides: expectedBytes, charges: 0, history: 0, renaming: storage.renamesProfiles)
        progress.step(.unpacking, expectedBytes, .bytes)
        let syncs = RestoreWorkers()
        defer { syncs.close() }
        while let entry = try zip.nextEntry() {
            let name = entry.name
            if !seen.insert(name).inserted || entry.isDirectory || (name != "preferences.bin" && !BackupFiles.allowedFile(name)) || !folded.insert(name.lowercased()).inserted {
                throw BackupError("backup_engine_backup_contains_unsupported_duplicate")
            }
            if seen.count > BackupContainer.MAX_ENTRIES + 2 { throw BackupError("backup_engine_backup_contains_too_many") }
            if name == "preferences.bin" {
                var bytes = try BackupFiles.readBounded(zip, BackupPreferences.MAX_PREFERENCES)
                defer { bytes.wipe() }
                total = try BackupContainer.addBounded(total, Int64(bytes.count), BackupContainer.MAX_BYTES)
                progress.add(Int64(bytes.count))
                prefs = try BackupPreferences.decode(bytes)
            } else {
                let target = try BackupFiles.contained(data, name)
                let copied = try BackupFiles.extract(zip, to: target, limit: min(BackupFiles.fileLimit(name), BackupContainer.MAX_BYTES - total),
                                                     progress: progress, syncs: syncs)
                total = try BackupContainer.addBounded(total, copied, BackupContainer.MAX_BYTES)
                count += 1
            }
        }
        try syncs.await()
        guard let prefs, count == Int(expectedCount), total == expectedBytes else { throw BackupError("backup_engine_backup_incomplete_inconsistent_contents") }
        try BackupPreferences.validateTypes(prefs)
        let db = data.appendingPathComponent(DATABASE)
        if FileManager.default.fileExists(atPath: db.path) { try storage.history.validate(db) }
        return (created, total, count, prefs)
    }

    /// BackupArchive.extract: a version 2 category backup.
    static func extractV2(_ storage: BackupStorage, _ archive: URL, _ directory: URL, _ data: URL) throws -> BackupPrepared {
        var prefs = BackupPrefs()
        var declared = OrderedMap<Pair>(), actual = OrderedMap<Pair>()
        var table = OrderedMap<BackupSource>()
        var total: Int64 = 0, entries = 0, fileCount = 0
        let zip = ZipReader(try ByteSource(file: archive))
        _ = try zip.nextEntry()
        var input = JavaDataReader(try BackupFiles.readBounded(zip, MAX_MANIFEST))
        guard try input.readUTF() == FORMAT, try input.readInt() == VERSION else { throw BackupError("backup_engine_unsupported_backup_format") }
        let created = try input.readLong(), app = try input.readInt(), registry = try input.readInt(), complete = try input.readBoolean()
        if created <= 0 || app <= 0 || app > storage.versionCode || registry <= 0 || registry > REGISTRY_VERSION { throw BackupError("backup_engine_backup_needs_newer_app") }
        let categories = try input.readInt()
        guard categories >= 1, Int(categories) <= CATEGORIES.count else { throw BackupError("backup_engine_backup_invalid_metadata") }
        for _ in 0..<categories {
            let id = try input.readUTF(), items = try input.readInt(), bytes = try input.readLong()
            if !CATEGORIES.contains(id) || items < 0 || Int(items) > BackupContainer.MAX_ENTRIES || bytes < 0 || bytes > BackupContainer.MAX_BYTES
                || declared.put(id, Pair(Int64(items), bytes)) != nil { throw BackupError("backup_engine_backup_invalid_categories") }
        }
        if complete && declared.count != CATEGORIES.count { throw BackupError("backup_engine_backup_invalid_categories") }
        let profiles = try input.readInt()
        guard profiles >= 0, Int(profiles) <= BackupProfiles.MAX_PROFILES else { throw BackupError("backup_engine_backup_invalid_scooters") }
        for _ in 0..<profiles {
            let id = try input.readUTF(), name = try input.readUTF(), serial = try input.readUTF()
            if id.isEmpty || id.utf16.count > 128 || name.utf16.count > 200 || serial.utf16.count > 128 || table.put(id, BackupSource(id: id, name: name, serial: serial)) != nil {
                throw BackupError("backup_engine_backup_invalid_scooters")
            }
        }
        let expectedEntries = try input.readInt(), expectedBytes = try input.readLong()
        if input.read() != -1 || expectedEntries < 0 || Int(expectedEntries) > BackupContainer.MAX_ENTRIES || expectedBytes < 0 || expectedBytes > BackupContainer.MAX_BYTES {
            throw BackupError("backup_engine_backup_invalid_metadata")
        }
        let progress = storage.progress
        let renaming = renames(storage, table.keys)
        planChecks(progress, unpack: expectedBytes, rides: declared["rides"]?.bytes ?? 0, charges: declared["charges"]?.bytes ?? 0, history: declared["history"]?.bytes ?? 0,
                   renaming: renaming)
        progress.step(.unpacking, expectedBytes, .bytes)
        // Each unpacked file is flushed to storage on another thread while the next is written; all are flushed before
        // staging goes on (syncs.await), as each was before the next one started.
        let syncs = RestoreWorkers()
        defer { syncs.close() }
        var seen: Set<String> = [MANIFEST], folded: Set<String> = [MANIFEST]
        while let entry = try zip.nextEntry() {
            let name = entry.name
            entries += 1
            // Java's names are case-sensitive; the iPhone's file system is not, so two names that differ only in case
            // would land on one file. They are refused as a repeated entry (see "Differences from Android").
            if !seen.insert(name).inserted || entry.isDirectory || entries > Int(expectedEntries) || !folded.insert(name.lowercased()).inserted {
                throw BackupError("backup_engine_backup_contains_unsupported_duplicate")
            }
            let category: String?, length: Int64
            if name == UNASSIGNED || name.hasPrefix("prefs/") {
                let units = Array(name.utf16)
                category = name == UNASSIGNED ? nil : String(decoding: units[6..<max(6, units.count - 4)], as: UTF16.self)
                if let category { guard name == "prefs/" + category + ".bin", declared.contains(category) else { throw BackupError("backup_engine_backup_contains_unsupported_entry") } }
                else if !complete { throw BackupError("backup_engine_backup_contains_unsupported_entry") }
                var bytes = try BackupFiles.readBounded(zip, BackupPreferences.MAX_PREFERENCES)
                defer { bytes.wipe() }
                length = Int64(bytes.count)
                progress.add(length)
                for (namespace, values) in try BackupPreferences.decode(bytes, subset: true).entries {
                    var merged = prefs[namespace] ?? OrderedMap<BackupValue>()
                    for (key, value) in values.entries where merged.put(key, value) != nil { throw BackupError("backup_engine_backup_repeats_app_preference") }
                    prefs.put(namespace, merged)
                }
            } else {
                category = fileCategory(name)
                guard let category, declared.contains(category) else { throw BackupError("backup_engine_backup_contains_unsupported_out") }
                length = try BackupFiles.extract(zip, to: try BackupFiles.contained(data, name),
                                                 limit: min(BackupFiles.fileLimit(name), BackupContainer.MAX_BYTES - total), progress: progress, syncs: syncs)
                fileCount += 1
            }
            total = try BackupContainer.addBounded(total, length, BackupContainer.MAX_BYTES)
            if let category { let sum = actual[category] ?? Pair(0, 0); actual.put(category, Pair(sum.items + 1, sum.bytes + length)) }
        }
        try syncs.await()
        if entries != Int(expectedEntries) || total != expectedBytes { throw BackupError("backup_engine_backup_incomplete_inconsistent_contents") }
        for (category, want) in declared.entries where (actual[category] ?? Pair(0, 0)) != want {
            throw BackupError("backup_engine_backup_incomplete_inconsistent_contents")
        }
        // A file whose scooter table names no scooter (each one forgotten, its rides kept) planned no renaming: when its
        // rides name one in Android's spelling, the rest of the bar is planned again with Matching's share, so the bar
        // isn't full while they're written for the iPhone's spelling (#1042 r1 F01).
        if !renaming && table.isEmpty && ridesRename(storage, data.appendingPathComponent("files/rides")) {
            planChecks(progress, unpack: 0, rides: declared["rides"]?.bytes ?? 0, charges: declared["charges"]?.bytes ?? 0, history: declared["history"]?.bytes ?? 0,
                       renaming: true)
        }
        let prepared = try finish(storage, "v2", directory, data, created, complete, declared.keys, prefs, table, fileCount, total)
        prepared.appVersionCode = app
        return prepared
    }
    struct Pair: Equatable, Sendable { let items: Int64, bytes: Int64; init(_ i: Int64, _ b: Int64) { items = i; bytes = b } }

    static func fileCategory(_ name: String) -> String? {
        guard BackupFiles.allowedFile(name) else { return nil }
        if name == DATABASE { return "history" }
        return name.hasPrefix("files/charge-recordings/") ? "charges" : "rides"
    }

    // MARK: ride, layout and owner files

    private static func rides(_ storage: BackupStorage, _ input: ByteSource) throws -> BackupPrepared {
        try BackupFiles.mkdir(storage.work)
        // A ride file unpacks and checks each ride in RideArchive.stage before its sizes are known here: Unpacking's words
        // and, with no total, a bar that moves on its own; the checks below then count (Android #1040, #1038 F02). A count
        // of the file's bytes would read full while staging still checks every ride.
        let progress = storage.progress
        progress.step(.unpacking, 0, .uncounted)
        let rides = try RideArchive.stage(work: storage.work, input)
        // A file naming no scooter: its rides' own (#1042 r1 F01, as a category backup's).
        planChecks(progress, unpack: 0, rides: rides.bytes, charges: 0, history: 0,
                   renaming: renames(storage, rides.profiles.keys) || (rides.profiles.isEmpty && ridesRename(storage, rides.directory.appendingPathComponent("rides"))))
        do {
            let data = rides.directory.appendingPathComponent("data"), files = data.appendingPathComponent("files")
            try BackupFiles.mkdir(files)
            var count = 0
            for folder in ["rides", "phone-rides"] {
                let from = rides.directory.appendingPathComponent(folder)
                if FileManager.default.fileExists(atPath: from.path) {
                    try FileManager.default.moveItem(at: from, to: files.appendingPathComponent(folder))
                    count += (try? FileManager.default.contentsOfDirectory(atPath: files.appendingPathComponent(folder).path).count) ?? 0
                }
            }
            var table = OrderedMap<BackupSource>()
            for (id, name) in rides.profiles.entries where !RideStore.simulated(id) { table.put(id, BackupSource(id: id, name: name, serial: "")) }
            return try finish(storage, "rides", rides.directory, data, rides.createdAtMs, false, ["rides"], BackupPrefs(), table, count, rides.bytes)
        } catch { throw failed(rides.directory, error) }
    }

    private static func jsonFile(_ storage: BackupStorage, _ input: ByteSource) throws -> BackupPrepared {
        let bytes = try BackupFiles.readBounded(input, MAX_LAYOUT)
        guard var json = JavaText.strictUTF8(bytes) else { throw BackupError("backup_engine_choose_volt_backup_file") }
        if json.hasPrefix("\u{FEFF}") { json.removeFirst() }
        // Strict parsing rejects duplicate keys and excessive nesting before either layout parsing or credentials are
        // considered. File names never select an import mode.
        let parsed = try BackupJson.object(BackupJson.parse(json, 12))
        if parsed["format"] == .string("navee-offline-owner-v1") { return try owner(storage, parsed, bytes.count) }
        return try layout(storage, json, bytes.count)
    }

    private static func layout(_ storage: BackupStorage, _ json: String, _ length: Int) throws -> BackupPrepared {
        guard let layout = try storage.layouts.layout(json), layout.count == 5, let dashboard = layout[0], let columnsText = layout[1] else {
            throw BackupError("backup_engine_not_dashboard_layout_file")
        }
        guard let columns = javaParseInt(columnsText) else { throw BackupError("backup_engine_not_dashboard_layout_file") }
        var app = OrderedMap<BackupValue>()
        app.put("dashboard_columns", .int(columns))
        app.put("dashboard_v1_" + LAYOUT_SOURCE, .string(dashboard))
        for i in 0..<3 { if let slot = layout[2 + i] { app.put("dashboard_slot_v1_" + LAYOUT_SOURCE + "_\(i)", .string(slot)) } }
        // An imported empty third slot is intentional; keep the example from being reseeded.
        app.put("dashboard_empty_example_v1_" + LAYOUT_SOURCE, .boolean(layout[4] == nil))
        var prefs = BackupPrefs(); prefs.put("app_settings", app)
        var table = OrderedMap<BackupSource>()
        table.put(LAYOUT_SOURCE, BackupSource(id: LAYOUT_SOURCE, name: "Layout file", serial: ""))
        let directory = try newStage(storage)
        do {
            let data = directory.appendingPathComponent("data"); try BackupFiles.mkdir(data)
            return try finish(storage, "layout", directory, data, 0, false, ["dashboards"], prefs, table, 0, Int64(length))
        } catch { throw failed(directory, error) }
    }

    /// Old owner exports hold one access key, not app data: staged as a Scooters-only profile.
    private static func owner(_ storage: BackupStorage, _ json: OrderedMap<BackupJsonValue>, _ length: Int) throws -> BackupPrepared {
        guard length <= MAX_OWNER else { throw BackupError("backup_engine_pairing_file_too_large") }
        let allowed: Set<String> = ["format", "owner_identity", "role", "name", "scooter_address", "scooter_serial", "model_name", "captured_at_utc", "note"]
        guard json.keys.allSatisfy(allowed.contains) else { throw BackupError("backup_engine_pairing_file_contains_unsupported") }
        let identity = try ownerText(json, "owner_identity", 12, true).uppercased()
        guard BackupProfiles.hex12(identity) else { throw BackupError("backup_engine_pairing_file_invalid_owner_identity") }
        guard let roleValue = json["role"]?.number, roleValue == 0 || roleValue == 1 else { throw BackupError("backup_engine_pairing_file_invalid_owner_role") }
        let role = Int(roleValue)
        let model = JavaText.trim(try ownerText(json, "model_name", 80, false))
        _ = try ownerText(json, "captured_at_utc", 64, false); _ = try ownerText(json, "note", 1024, false)
        var name = JavaText.trim(try ownerText(json, "name", 80, false))
        if name.isEmpty { name = model.isEmpty ? "Scooter" : model }
        let mac = try ownerText(json, "scooter_address", 17, false).uppercased()
        if !mac.isEmpty && !validMac(mac) { throw BackupError("backup_engine_pairing_file_invalid_bluetooth") }
        let serial = try ownerText(json, "scooter_serial", 128, false)
        // Without hardware identifiers each import needs a fresh source ID (the user resolves same-account imports).
        let id = mac.isEmpty && serial.isEmpty ? UUID().uuidString.lowercased()
            : nameUUID(Array(("volt-owner-v1\0" + identity + "\0\(role)\0" + mac + "\0" + serial.uppercased()).utf8))
        let raw = "{\"id\":" + BackupJson.quote(id) + ",\"name\":" + BackupJson.quote(name) + ",\"identity\":" + BackupJson.quote(identity)
            + ",\"role\":\(role),\"mac\":" + BackupJson.quote(mac) + ",\"serial\":" + BackupJson.quote(serial) + ",\"lastConnected\":0}"
        var profile = OrderedMap<BackupValue>()
        profile.put("items", .string("[" + raw + "]")); profile.put("active", .string(id))
        var prefs = BackupPrefs(); prefs.put("profiles", profile)
        let directory = try newStage(storage)
        do {
            let data = directory.appendingPathComponent("data"); try BackupFiles.mkdir(data)
            return try finish(storage, "owner", directory, data, 0, false, ["scooters"], prefs, nil, 0, Int64(length))
        } catch { throw failed(directory, error) }
    }
    private static func ownerText(_ json: OrderedMap<BackupJsonValue>, _ key: String, _ max: Int, _ required: Bool) throws -> String {
        if !json.contains(key) && !required { return "" }
        guard case let .string(value)? = json[key], value.utf16.count <= max, !value.utf16.contains(where: { $0 < 0x20 || $0 == 0x7f }) else {
            // Java's own English (a plain IOException, not a catalog message).
            throw BackupError.io("The pairing file has an invalid " + key.replacingOccurrences(of: "_", with: " ") + ".")
        }
        return value
    }
    private static func validMac(_ mac: String) -> Bool {
        let u = Array(mac.utf16)
        guard u.count == 17 else { return false }
        for (i, c) in u.enumerated() {
            if i % 3 == 2 { if c != 0x3a { return false } }
            else if !((c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46)) { return false }
        }
        return true
    }
    /// UUID.nameUUIDFromBytes: an MD5 name-based (version 3) UUID, as Java prints it.
    static func nameUUID(_ bytes: [UInt8]) -> String {
        var md5 = Backup.platform.md5(bytes)
        md5[6] = (md5[6] & 0x0f) | 0x30
        md5[8] = (md5[8] & 0x3f) | 0x80
        let hex = md5.map { String(format: "%02x", $0) }.joined()
        let h = Array(hex)
        return String(h[0..<8]) + "-" + String(h[8..<12]) + "-" + String(h[12..<16]) + "-" + String(h[16..<20]) + "-" + String(h[20..<32])
    }
    static func javaParseInt(_ text: String) -> Int32? {
        var digits = Substring(text)
        if digits.first == "+" || digits.first == "-" { digits = digits.dropFirst() }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int32(text.hasPrefix("+") ? String(text.dropFirst()) : text)
    }

    // MARK: describing what was staged

    /// BackupArchive.finish: validate everything staged and describe it. Unreadable recordings are kept for an exact
    /// Replace everything but are never merged.
    static func finish(_ storage: BackupStorage, _ kind: String, _ directory: URL, _ data: URL, _ created: Int64, _ complete: Bool, _ present: [String],
                       _ preferences: BackupPrefs, _ table: OrderedMap<BackupSource>?, _ fileCount: Int, _ totalBytes: Int64,
                       checked: [BackupRecording]? = nil) throws -> BackupPrepared {
        var prefs = BackupPrefs()
        for name in BackupPreferences.namespaces { prefs.put(name, preferences[name] ?? OrderedMap()) }
        for name in preferences.keys where !BackupPreferences.namespaces.contains(name) { throw BackupError("backup_engine_backup_unsupported_preference_group") }
        try BackupPreferences.validateTypes(prefs)
        let items = prefs["profiles"]?["items"]
        let profiles = try BackupProfiles.parse(items, modelEvidence: true)
        if case let .string(text)? = items { try storage.validateProfiles(text) }
        var sources = table ?? OrderedMap<BackupSource>()
        for p in profiles where !sources.contains(p.id) { sources.put(p.id, BackupSource(id: p.id, name: p.name, serial: p.serial)) }
        var charges: [BackupRecording] = [], orphans: [String] = []
        let files = data.appendingPathComponent("files")
        var rideIds = Set<String>()
        let progress = storage.progress
        let rides: [BackupRecording]
        if let checked {
            // Rides this stage already checked (AppBackup.canonicalize, which checked again what it rewrote).
            rides = checked
            for ride in checked { rideIds.insert(ride.id.lowercased()) }
        } else {
            let names = BackupFiles.sortedNames(files.appendingPathComponent("rides"))
            progress.step(.rides, Int64(names.count), .items)
            // Each ride is checked on one of a few threads (its files' text, then its journal), into its own slot: the
            // list keeps the folder's name order, as one ride after another gave it.
            let slots = RideSlots(names.count)
            try RestoreWorkers.with { workers in
                for (index, name) in names.enumerated() {
                    let id = String(decoding: Array(name.utf16).dropLast(4), as: UTF16.self)
                    rideIds.insert(id.lowercased())
                    workers.run {
                        slots.put(index, checkRide(files, id: id, name: name))
                        progress.add(1)
                    }
                }
            }
            rides = slots.all
        }
        for name in BackupFiles.sortedNames(files.appendingPathComponent("phone-rides")) {
            let units = Array(name.utf16)
            let id = units.count > 36 ? String(decoding: units[0..<36], as: UTF16.self) : ""
            if !BackupFiles.isUUID(id) || !BackupFiles.isPhoneName(name) || !rideIds.contains(id.lowercased()) { orphans.append("phone-rides/" + name) }
        }
        var chargeIds = Set<String>()
        let chargeNames = BackupFiles.sortedNames(files.appendingPathComponent("charge-recordings"))
        // Charges are counted the first time they are checked (canonicalize's second look has no step of its own).
        let counting = checked == nil
        if counting { progress.step(.charges, Int64(chargeNames.count), .items) }
        for name in chargeNames {
            defer { if counting { progress.add(1) } }
            let id = String(decoding: Array(name.utf16).prefix(36), as: UTF16.self)
            guard chargeIds.insert(id.lowercased()).inserted else { throw BackupError("backup_engine_backup_repeats_charge_recording") }
            let url = files.appendingPathComponent("charge-recordings/" + name)
            // A backup holds plain journals; anything else in one is no charge Volt merges.
            var journal: ChargeSessionStore.Journal?
            if let bytes = try? Data(contentsOf: url, options: .alwaysMapped), !ChargeGzip.compressed(bytes) { journal = ChargeLibrary.inspectJournal(bytes) }
            let path = "charge-recordings/" + name
            if let journal {
                // Charge pruning keeps the newest by modification time; date a restored journal by its start.
                if journal.startedWall > 0 {
                    try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(journal.startedWall) / 1000)], ofItemAtPath: url.path)
                }
                charges.append(BackupRecording(id: id, path: path, profile: journal.profile, wall: journal.startedWall, mono: journal.startedMono, readable: true, group: [path]))
            } else {
                charges.append(BackupRecording(id: id, path: path, profile: "", wall: 0, mono: 0, readable: false, group: [path]))
            }
        }
        var history: [String] = []
        let database = data.appendingPathComponent(DATABASE)
        let hasDatabase = FileManager.default.fileExists(atPath: database.path)
        if hasDatabase {
            progress.step(.history, 0, .uncounted)
            try storage.history.validate(database)
            for id in try storage.history.profiles(database) where !history.contains(id) { history.append(id) }
        }
        // The iPhone's simulated rides (RideStore.simulationScooterId) belong to no scooter: never a "Saved scooter" source.
        for source in referenced(prefs, profiles, rides, charges, history) where !sources.contains(source) && !RideStore.simulated(source) {
            sources.put(source, BackupSource(id: source, name: "Saved scooter", serial: ""))
        }
        var categories = OrderedMap<Int>()
        for category in CATEGORIES where present.contains(category) {
            let count: Int
            switch category {
            case "scooters":
                // The iPhone's restore brings a backup's set-aside text and its owner keys back (joinsSetAside), so its
                // Scooters row counts the scooters only that text names, as Back up's does (#1029 r1 F03).
                count = profiles.count + ((storage as? BackupRestoreStorage)?.joinsSetAside == true ? AppBackup.setAsideOnly(prefs, profiles.map(\.id)) : 0)
            case "dashboards", "scooter-preferences": count = perProfile(prefs, category).count
            case "preferences": count = subset(prefs, category)["app_settings"]?.count ?? 0
            case "rides": count = rides.count
            case "charges": count = charges.count
            default: count = hasDatabase ? max(1, history.count) : 0
            }
            categories.put(category, count)
        }
        return BackupPrepared(kind: kind, directory: directory, data: data, created: created, complete: complete, categories: categories,
                              sources: sources.keys.map { sources[$0]! }, preferences: prefs, profiles: profiles, rides: rides, charges: charges,
                              orphans: orphans, history: history, files: fileCount, bytes: totalBytes)
    }

    /// One staged ride, checked as finish does: every file's text, then its journal's replay. Unreadable: listed, never
    /// merged. Any thread.
    static func checkRide(_ files: URL, id: String, name: String) -> BackupRecording {
        let group = RideArchive.paths(id).filter { BackupFiles.isFile(files.appendingPathComponent($0)) }
        var summary: RideStore.Summary?
        do {
            for path in group { try RideArchive.validateText(files.appendingPathComponent(path), scooter: path.hasPrefix("rides/"), motion: path.hasSuffix("-motion.csv")) }
            summary = try RideArchive.inspectStaged(files.appendingPathComponent("rides/" + name))
            if let s = summary, s.scooterId.isEmpty || s.scooterId.utf16.count > 160 { summary = nil }
        } catch { summary = nil }
        guard let s = summary else { return BackupRecording(id: id, path: "rides/" + name, profile: "", wall: 0, mono: 0, readable: false, group: group) }
        // The journal's own START clocks, as the phone's rides are keyed (rideStart): the replay reads an out-of-range
        // start as unset (RideJournal.replayStartWall), the identity keeps it raw.
        let start = BackupArchive.rideStart(files.appendingPathComponent("rides/" + name))
        return BackupRecording(id: id, path: "rides/" + name, profile: s.scooterId, wall: start?.wallMs ?? s.startWallMs,
                               mono: start?.monotonicMs ?? s.startMonotonicMs, readable: true, group: group)
    }
    /// One result a task, each in its place, filled from any thread.
    final class Slots<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var slots: [T?]
        init(_ count: Int) { slots = Array(repeating: nil, count: count) }
        func put(_ index: Int, _ value: T) { lock.lock(); slots[index] = value; lock.unlock() }
        var all: [T] { lock.lock(); defer { lock.unlock() }; return slots.map { $0! } }
    }
    /// The checked rides, each in its place in the folder's order, filled from any thread.
    final class RideSlots: @unchecked Sendable {
        private let lock = NSLock()
        private var slots: [BackupRecording?]
        init(_ count: Int) { slots = Array(repeating: nil, count: count) }
        func put(_ index: Int, _ ride: BackupRecording) { lock.lock(); slots[index] = ride; lock.unlock() }
        var all: [BackupRecording] { lock.lock(); defer { lock.unlock() }; return slots.map { $0! } }
    }
    /// The rest of opening a file's bar: unpacking (a full backup) and checking each kind, by size; then, where the
    /// storage renames scooter IDs and `renaming` says the file needs it, the rides written again for the iPhone's
    /// spelling and the history checked again (AppBackup.canonicalize).
    static func planChecks(_ progress: RestoreProgress, unpack: Int64, rides: Int64, charges: Int64, history: Int64, renaming: Bool = false) {
        progress.plan([.unpacking, .rides, .charges, .history, .matching, .history],
                      [RestoreProgress.cost(.unpacking, unpack), RestoreProgress.cost(.rides, rides), RestoreProgress.cost(.charges, charges), RestoreProgress.cost(.history, history),
                       renaming ? RestoreProgress.cost(.matching, rides) : 0, renaming ? RestoreProgress.cost(.history, history) : 0])
    }
    /// Whether any ride journal in this folder names a scooter in another spelling than the iPhone's (by its START, as
    /// rideStart reads it); the first one tells.
    static func ridesRename(_ storage: BackupStorage, _ folder: URL) -> Bool {
        guard storage.renamesProfiles else { return false }
        return BackupFiles.sortedNames(folder).contains { (name: String) -> Bool in
            guard let start = rideStart(folder.appendingPathComponent(name)) else { return false }
            return renames(storage, [start.scooterId])
        }
    }
    /// Whether any of these scooter IDs is a UUID written in another spelling than the iPhone's (Android's lower case).
    static func renames(_ storage: BackupStorage, _ ids: [String]) -> Bool {
        storage.renamesProfiles && ids.contains { UUID(uuidString: $0).map { $0.uuidString } != nil && UUID(uuidString: $0)!.uuidString != $0 }
    }

    /// BackupArchive.referenced with every category: backup scooters whose data a restore would place.
    static func referenced(_ prefs: BackupPrefs, _ profiles: [BackupProfile], _ rides: [BackupRecording], _ charges: [BackupRecording], _ history: [String]) -> [String] {
        var result: [String] = []
        func add(_ id: String) { if !result.contains(id) { result.append(id) } }
        profiles.forEach { add($0.id) }
        for category in ["dashboards", "scooter-preferences"] { perProfile(prefs, category).forEach(add) }
        rides.filter(\.readable).forEach { add($0.profile) }
        charges.filter(\.readable).forEach { add($0.profile) }
        history.forEach(add)
        return result
    }
    /// BackupArchive.subset: keys of one category, by namespace; every namespace is present.
    static func subset(_ prefs: BackupPrefs, _ category: String) -> BackupPrefs {
        var result = BackupPrefs()
        for name in BackupPreferences.namespaces {
            var values = OrderedMap<BackupValue>()
            for (key, value) in prefs[name]?.entries ?? [] where PrefsRegistry.rule(name, key)?.category?.rawValue == category { values.put(key, value) }
            result.put(name, values)
        }
        return result
    }
    /// BackupArchive.perProfile: scooter IDs with entries of a per-scooter category (never the no-scooter layout).
    static func perProfile(_ prefs: BackupPrefs, _ category: String) -> [String] {
        var result: [String] = []
        for name in BackupPreferences.namespaces {
            for key in prefs[name]?.keys ?? [] {
                guard let rule = PrefsRegistry.rule(name, key), rule.category?.rawValue == category, rule.perProfile, let id = rule.profile(key) else { continue }
                if !result.contains(id) { result.append(id) }
            }
        }
        return result.filter { $0 != NO_SCOOTER }
    }
}
