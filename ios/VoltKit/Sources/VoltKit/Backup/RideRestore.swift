// Restoring a `.voltrides` file on its own (RideArchive.plan, apply, recover and discard): add-only, by ride id, each
// ride moved to the scooter the rider chose. The transaction lives in the ride work folder (Android's
// no_backup/ride-transfer): paths.bin lists every file it installs with that file's identity, and the state marker is
// "active" while files move; recovery removes exactly those files (by identity) and nothing else.
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// RideArchive.Storage: the app's files folder and the ride transfer work folder.
public protocol RideRestoreStorage {
    var files: URL { get }
    var work: URL { get }
    /// A folder's names durable (default: F_FULLFSYNC on the folder).
    func sync(_ directory: URL) throws
    /// A durable file boundary, for fault injection in tests; the app does nothing.
    func copied(_ path: String) throws
}
public extension RideRestoreStorage {
    func sync(_ directory: URL) throws { try Durable.syncDirectory(directory) }
    func copied(_ path: String) throws {}
}

extension RideArchive {
    /// RideArchive.Plan.
    public struct Plan {
        public let prepared: Prepared
        public let paths: [String]
        public let mappings: OrderedMap<String>
        public let added, identical, conflicts: Int
    }

    /// Stages a `.voltrides` file for a ride-only restore.
    public static func stage(_ storage: RideRestoreStorage, file: URL) throws -> Prepared {
        try ensureIdle(storage)
        return try stage(work: storage.work, try ByteSource(file: file))
    }

    /// RideArchive.plan: every source scooter needs a destination; journals are re-associated in the private copy.
    public static func plan(_ storage: RideRestoreStorage, _ prepared: Prepared, _ mappings: OrderedMap<String>) throws -> Plan {
        try checkStage(storage, prepared); try ensureIdle(storage)
        var additions: [String] = []
        var added = 0, identical = 0, conflicts = 0
        for ride in prepared.rides {
            // The iPhone's simulated rides never move onto a real scooter (RideStore.simulationScooterId).
            let choice = RideStore.simulated(ride.scooterId) ? ride.scooterId : mappings[ride.scooterId]
            guard let mapped = choice, !mapped.isEmpty, mapped.utf16.count <= 160 else { throw BackupError("backup_engine_choose_destination_every_scooter") }
            let journal = try contained(prepared.directory, "rides/" + ride.id + ".csv")
            if try inspectJournal(journal).scooterId != mapped { try reassignJournal(journal, mapped) }
            var exists = false, equal = true
            let group = paths(ride.id)
            for path in group {
                let local = try contained(storage.files, path), incoming = try contained(prepared.directory, path)
                let localExists = FileManager.default.fileExists(atPath: local.path), incomingExists = FileManager.default.fileExists(atPath: incoming.path)
                if localExists {
                    exists = true
                    guard BackupFiles.isFile(local) else { throw BackupError("backup_engine_unexpected_recording_file") }
                }
                if localExists != incomingExists { equal = false }
                else if localExists {
                    let (localSize, localHash) = try digest(local), (incomingSize, incomingHash) = try digest(incoming)
                    if localSize != incomingSize || localHash != incomingHash { equal = false }
                }
            }
            if exists { if equal { identical += 1 } else { conflicts += 1 }; continue }
            added += 1
            for path in group where BackupFiles.isFile(try contained(prepared.directory, path)) { additions.append(path) }
        }
        // A group's sidecars are copied first; the journal makes a complete group visible last.
        return Plan(prepared: prepared, paths: additions, mappings: mappings, added: added, identical: identical, conflicts: conflicts)
    }

    /// RideArchive.apply: the reviewed plan, built again and compared; then every file moved under the transaction.
    public static func apply(_ storage: RideRestoreStorage, _ approved: Plan?) throws {
        guard let approved else { throw BackupError("backup_engine_review_backup_first") }
        let current = try plan(storage, approved.prepared, approved.mappings)
        guard current.paths == approved.paths, current.identical == approved.identical, current.conflicts == approved.conflicts else {
            throw BackupError("backup_engine_saved_rides_changed_review")
        }
        if current.paths.isEmpty { try discard(storage, current.prepared); return }
        let transaction = storage.work.appendingPathComponent("transaction")
        // Created exclusively: two ride restores can never share one record (mkdir(2) fails when it exists).
        guard mkdir(transaction.path, 0o700) == 0 else {
            throw BackupError(errno == EEXIST ? "backup_engine_reopen_volt_finish_ride" : "backup_engine_could_not_prepare_ride")
        }
        var active = false
        do {
            var list = JavaDataWriter()
            list.writeInt(Int32(current.paths.count))
            for path in current.paths { try list.writeUTF(path); try list.writeUTF(try Durable.identity(try contained(current.prepared.directory, path))) }
            var bytes = list.bytes
            try Durable.writeFile(transaction.appendingPathComponent("paths.bin"), &bytes)
            let incoming = transaction.appendingPathComponent("incoming")
            do { try FileManager.default.moveItem(at: current.prepared.directory, to: incoming) } catch { throw BackupError("backup_engine_could_not_prepare_ride") }
            current.prepared.consumed = true
            for folder in ["rides", "phone-rides"] {
                let directory = incoming.appendingPathComponent(folder)
                if FileManager.default.fileExists(atPath: directory.path) { try storage.sync(directory) }
            }
            try storage.sync(incoming); try storage.sync(transaction); try storage.sync(storage.work); try storage.sync(storage.work.deletingLastPathComponent())
            try state(storage, transaction, "active"); active = true
            for path in current.paths {
                let target = try contained(storage.files, path)
                try BackupFiles.mkdir(target.deletingLastPathComponent())
                let source = try contained(incoming, path)
                let owned = try Durable.identity(source)
                try Durable.makeLive(source)
                // The private data directories share a file system: a complete staged file moves into place without
                // replacing an existing name (or one differing only in case); its identity survives.
                try Durable.moveNew(source, target)
                guard owned == (try Durable.identity(target)) else { throw BackupError("backup_engine_recording_storage_changed_during") }
                try storage.copied(path)
            }
            try syncLive(storage)
            try state(storage, transaction, "committed")
        } catch {
            if active {
                do { try rollback(storage, transaction) } catch { throw BackupError("backup_engine_restore_interrupted_reopen_volt") }
            } else { try? BackupFiles.deleteTree(transaction) }
            throw error is BackupError ? error : BackupError("backup_engine_ride_backup_could_not_processed")
        }
        current.prepared.consumed = true
        try? BackupFiles.deleteTree(transaction)
        try? BackupFiles.deleteTree(current.prepared.directory)
    }

    public static func needsRecovery(_ storage: RideRestoreStorage) -> Bool {
        guard FileManager.default.fileExists(atPath: storage.work.path) else { return false }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: storage.work.path) else { return true }
        return !names.isEmpty
    }
    /// RideArchive.recover: before the ride store opens.
    public static func recover(_ storage: RideRestoreStorage) throws {
        let work = storage.work
        guard FileManager.default.fileExists(atPath: work.path) else { return }
        try regularDirectory(work)
        let transaction = work.appendingPathComponent("transaction")
        if FileManager.default.fileExists(atPath: transaction.path) {
            try regularDirectory(transaction)
            let marker = transaction.appendingPathComponent("state")
            if !FileManager.default.fileExists(atPath: marker.path) { try BackupFiles.deleteTree(transaction) }
            else {
                guard BackupFiles.isFile(marker) else { throw BackupError("backup_engine_unexpected_recording_file") }
                let value = String(decoding: try BackupTransaction.readFile(marker, 32), as: UTF8.self)
                if value == "committed" { try BackupFiles.deleteTree(transaction) }
                else if value == "active" { try rollback(storage, transaction) }
                else { throw BackupError("backup_engine_ride_restore_recovery_needs_attention") }
            }
        }
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: work.path) else { throw BackupError("backup_engine_ride_restore_storage_unavailable") }
        for name in children {
            guard BackupFiles.matches(BackupFiles.whole("stage-[a-f0-9-]{36}"), name) else { throw BackupError("backup_engine_unexpected_ride_restore_recovery") }
            try BackupFiles.deleteTree(work.appendingPathComponent(name))
        }
    }
    public static func discard(_ storage: RideRestoreStorage, _ prepared: Prepared?) throws {
        guard let prepared, !prepared.consumed else { return }
        try checkStage(storage, prepared)
        try BackupFiles.deleteTree(prepared.directory)
        prepared.consumed = true
    }

    private static func rollback(_ storage: RideRestoreStorage, _ transaction: URL) throws {
        var paths = OrderedMap<String>()
        let record = transaction.appendingPathComponent("paths.bin")
        guard BackupFiles.isFile(record) else { throw BackupError("backup_engine_unexpected_recording_file") }
        var input = JavaDataReader(try BackupTransaction.readFile(record, MAX_MANIFEST))
        let count = Int(try input.readInt())
        guard count >= 1, count <= MAX_RIDES * 3 else { throw BackupError("backup_engine_invalid_ride_recovery_list") }
        for _ in 0..<count {
            let path = try input.readUTF(), owned = try input.readUTF()
            guard allowed(path), !owned.isEmpty, owned.utf16.count <= 512, paths.put(path, owned) == nil else { throw BackupError("backup_engine_invalid_ride_recovery_path") }
        }
        guard input.read() == -1 else { throw BackupError("backup_engine_invalid_ride_recovery_list") }
        // If the committed flush failed, re-arm the marker before deleting any newly installed files.
        try state(storage, transaction, "active")
        for (path, owned) in paths.entries {
            let file = try contained(storage.files, path)
            if FileManager.default.fileExists(atPath: file.path), (try? Durable.identity(file)) == owned {
                do { try FileManager.default.removeItem(at: file) } catch { throw BackupError("backup_engine_could_not_roll_back_interrupted_ride") }
            }
        }
        try syncLive(storage)
        try state(storage, transaction, "committed")
        try BackupFiles.deleteTree(transaction)
    }
    private static func syncLive(_ storage: RideRestoreStorage) throws {
        for folder in ["rides", "phone-rides"] {
            let url = storage.files.appendingPathComponent(folder)
            if FileManager.default.fileExists(atPath: url.path) { try storage.sync(url) }
        }
        try storage.sync(storage.files)
    }
    private static func state(_ storage: RideRestoreStorage, _ transaction: URL, _ value: String) throws {
        let temporary = transaction.appendingPathComponent("state.tmp")
        var bytes = Array(value.utf8)
        try Durable.writeFile(temporary, &bytes)
        guard rename(temporary.path, transaction.appendingPathComponent("state").path) == 0 else { throw BackupError("backup_engine_could_not_save_ride") }
        try storage.sync(transaction)
    }
    private static func checkStage(_ storage: RideRestoreStorage, _ prepared: Prepared) throws {
        guard !prepared.consumed, BackupFiles.matches(BackupFiles.whole("stage-[a-f0-9-]{36}"), prepared.directory.lastPathComponent),
              prepared.directory.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
                == storage.work.resolvingSymlinksInPath().standardizedFileURL.path else { throw BackupError("backup_engine_choose_ride_backup_again") }
        try regularDirectory(prepared.directory)
    }
    private static func ensureIdle(_ storage: RideRestoreStorage) throws {
        if FileManager.default.fileExists(atPath: storage.work.appendingPathComponent("transaction").path) { throw BackupError("backup_engine_reopen_volt_finish_ride") }
    }
    private static func regularDirectory(_ url: URL) throws {
        guard BackupTransaction.isDirectory(url), !BackupFiles.isLink(url) else { throw BackupError("backup_engine_ride_backup_storage_unavailable") }
    }

    /// RideStore.reassignJournal: the first accepted START record's scooter replaced, written beside as `.mapping`,
    /// flushed, checked and renamed over the journal. Records are read one at a time.
    static func reassignJournal(_ source: URL, _ profile: String) throws { try reassignJournal(from: source, into: source, profile) }
    /// The journal at `source` (a stage's kept original, 2.0.9) rewritten for `profile` into `destination`'s place. The
    /// rows are gathered into 1 MiB blocks before they are written (one write per record took seconds a ride on a phone).
    /// With `own`: true when writing the result back for `own` gives `source` byte for byte (its START named `own`, and its
    /// bytes are its records as csvRow writes them, which a journal Volt wrote always is), so a stage needn't keep the
    /// source to get it back (#1042 r1 F03). Checked before the rename, by digest: false whenever it can't tell.
    @discardableResult
    static func reassignJournal(from source: URL, into destination: URL, _ profile: String, reversibleTo own: String? = nil) throws -> Bool {
        guard !profile.isEmpty, profile.utf16.count <= 160 else { throw BackupError("backup_engine_choose_destination_every_scooter") }
        let temporary = URL(fileURLWithPath: source.path + ".mapping")
        let mapped: Mapped
        do {
            mapped = try mapRecords(source, profile, canonical: own != nil) { (write: (ByteSink) throws -> Void) throws -> Void in
                let sink = try FileSink(creating: temporary)
                do { try write(sink); try sink.close() } catch { try? sink.close(sync: false); throw error }
            }
        } catch { try? FileManager.default.removeItem(at: temporary); throw error is BackupError ? error : notAssociated() }
        var reversible = false
        if let own, mapped.scooter == own, let canonical = mapped.canonical, let raw = try? digest(source) { reversible = raw == canonical }
        guard mapped.scooter != nil, (try? inspectStaged(temporary))?.scooterId == profile, rename(temporary.path, destination.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw notAssociated()
        }
        return reversible
    }
    /// The size and SHA-256 (digest's) of the journal reassignJournal would write for `profile`, written nowhere: a ride
    /// this phone has already is compared as it would be restored, without a second copy in the stage (#1042 r1 F03).
    /// Refused as reassignJournal refuses a journal with no START to name. reassignJournal's last check (the written file
    /// replays to its STOP, naming `profile`) has no file to read here; staging lists only journals that replay to their
    /// STOP, and the ride is never added (this phone has it), so a review compares it rather than refusing.
    static func reassignedDigest(_ source: URL, _ profile: String) throws -> (Int64, [UInt8]) {
        guard !profile.isEmpty, profile.utf16.count <= 160 else { throw BackupError("backup_engine_choose_destination_every_scooter") }
        var result: (Int64, [UInt8])?
        do {
            let mapped = try mapRecords(source, profile, canonical: false) { (write: (ByteSink) throws -> Void) throws -> Void in
                let sink = HashingSink()
                try write(sink)
                result = sink.finish()
            }
            guard mapped.scooter != nil, let result else { throw notAssociated() }
            return result
        } catch { throw error is BackupError ? error : notAssociated() }
    }
    /// Java's plain IOException for a ride that couldn't be written for another scooter.
    private static func notAssociated() -> BackupError { BackupError.io("Could not associate the restored ride.") }
    /// What mapRecords met: the replaced START's own scooter (nil: none was replaced) and, when asked, the size and SHA-256
    /// of the records written back as they were.
    struct Mapped { var scooter: String?; var canonical: (Int64, [UInt8])? }
    /// The records of `source`, the first accepted START's scooter replaced by `profile`, written in 1 MiB blocks into the
    /// sink `open` gives (once more from the start, into a new sink, when the journal isn't valid UTF-8 and is read again
    /// the usual way). `canonical`: also the digest of each record as csvRow writes it unchanged.
    private static func mapRecords(_ source: URL, _ profile: String, canonical: Bool, _ open: ((ByteSink) throws -> Void) throws -> Void) throws -> Mapped {
        var result = Mapped()
        /// One read of the whole journal: as bytes (`strict`, RideJournal.forEachStagedRecord) or the usual way.
        func pass(strict: Bool) throws {
            result = Mapped()
            let hash = canonical ? Backup.platform.sha256() : nil
            var size: Int64 = 0
            try open { (sink: ByteSink) throws -> Void in
                let blocks = BufferedSink(sink)
                let take: ([String]) throws -> Void = { (record: [String]) throws -> Void in
                    var row = RideJournal.csvRow(record)
                    if let hash { row.withUTF8 { (bytes: UnsafeBufferPointer<UInt8>) -> Void in hash.update(UnsafeRawBufferPointer(bytes)); size += Int64(bytes.count) } }
                    if result.scooter == nil && RideJournal.acceptedStart(record) {
                        var r = record
                        result.scooter = r[6]
                        r[6] = profile
                        try blocks.append(RideJournal.csvRow(r))
                    } else { try blocks.append(row) }
                }
                if strict { try RideJournal.forEachStagedRecord(in: source, take) } else { try RideJournal.forEachRecord(in: source, take) }
                try blocks.flush()
            }
            if let hash { result.canonical = (size, hash.finish()) }
        }
        // Read as bytes; a journal that isn't valid UTF-8 is read again the usual way.
        do { try pass(strict: true) } catch RideJournal.StagedRead.notUTF8 { try pass(strict: false) }
        return result
    }
}

/// Counts and hashes what is written to it (a journal's digest, as RideArchive.digest gives a file's).
final class HashingSink: ByteSink {
    private let hash = Backup.platform.sha256()
    private var size: Int64 = 0
    func write(_ bytes: UnsafeRawBufferPointer) throws { hash.update(bytes); size += Int64(bytes.count) }
    func finish() -> (Int64, [UInt8]) { (size, hash.finish()) }
}
