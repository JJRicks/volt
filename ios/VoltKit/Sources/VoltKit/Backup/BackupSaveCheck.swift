// Android's BackupSaveCheck (2.0.8, #998): a backup counts only once its saved file is checked. Saved backups are the
// evidence (KeyBackups) that lets Forget drop a scooter's owner key without "Save backup first", so a destination that
// keeps a truncated or damaged file must not leave that evidence behind.
//
// Two steps, so the password is held no longer than before:
//   written: while the password is still held, the encrypted copy in Volt's folder goes through a restore's own staging
//     (BackupArchive.stage: every record authenticated, the terminal record and no trailing bytes, before any ZIP
//     parsing; then bounded extraction and validation into a stage folder that is removed afterwards). Its categories,
//     completeness and the owner keys it holds must be what was written. The length and SHA-256 of the bytes staged are
//     kept, taken from the same read, so a later change to the copy can't move what the save is compared with. Before
//     staging, the work folder must have room for the decrypted ZIP and the files it unpacks, or it fails as "Not enough
//     free storage" (NoRoom).
//   matches: after the save sheet, the saved file is opened again and read to its end. Only a file of the checked length
//     and SHA-256 passes; one that can't be opened or read again fails too, and so does a provider that makes no
//     progress for stallMs (the read is abandoned).
// Only then are KeyBackups records written (evidence). Live data is never touched.
import Foundation

public enum BackupSaveCheck {
    /// What a checked copy proves: the length and SHA-256 of the bytes staged, and the KeyBackups records it may give.
    public struct Checked: Sendable {
        public let length: Int64
        let sha256: [UInt8]
        public let held: AppBackup.HeldKeys
    }
    /// No room in the work folder to stage the check's unpacked copy; the screen says "Not enough free storage".
    public struct NoRoom: Error {}

    static let block = 64 * 1024
    /// Room kept free beyond the unpacked copy while staging.
    public static let margin: Int64 = 16 * 1024 * 1024
    /// A read-back that makes no progress for this long is abandoned: nothing is recorded and Save stays offered.
    public static let stallMs: Int64 = 20_000

    /// Stage the encrypted copy at `file` as a restore would, compare it with what was written (categories, completeness,
    /// and the KeyBackups records the backup would make: empty without Scooters & setup keys), then discard the staging.
    /// Throws if the copy fails any of it; NoRoom before staging when the work folder hasn't room for `room`.
    public static func written(_ storage: AppBackupStorage, file: URL, password: String, categories: [String],
                               held: AppBackup.HeldKeys) throws -> Checked {
        // The work folder is measured where it will be (made as staging makes it; Android measures its nearest folder).
        try BackupFiles.mkdir(storage.work)
        Backup.platform.protectPrivateFolder(storage.work)
        if storage.usableSpace(storage.work) < (try room(storage, file: file, categories: categories)) { throw NoRoom() }
        let selected = Set(categories)
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: file) } catch { throw BackupError("backup_engine_backup_could_not_opened") }
        defer { try? handle.close() }
        let digest = Backup.platform.sha256()
        var count: Int64 = 0
        // Every byte read from the file is counted and digested once, at the source (bytes pushed back aren't read twice).
        let input = ByteSource { buffer in
            let data: Data
            do { data = try handle.read(upToCount: buffer.count) ?? Data() } catch { throw BackupError("backup_engine_backup_could_not_opened") }
            data.copyBytes(to: buffer.bindMemory(to: UInt8.self), count: data.count)
            data.withUnsafeBytes { digest.update($0) }
            count += Int64(data.count)
            return data.count
        }
        var prepared: BackupPrepared?
        defer { try? BackupArchive.discard(storage, prepared) }
        prepared = try BackupArchive.stage(storage, input, password: password)
        guard let staged = prepared else { throw BackupError("backup_engine_backup_incomplete_inconsistent_contents") }
        // A staged copy is read to its end; count the rest.
        var rest = [UInt8](repeating: 0, count: block)
        while try rest.withUnsafeMutableBytes({ try input.read($0) }) > 0 {}
        let complete = selected.isSuperset(of: BackupArchive.CATEGORIES)
        let present = Set(staged.categories.keys)
        let keys = try heldKeys(staged, selected)
        if staged.kind != "v2" || staged.complete != complete || present != selected || keys != held || count != BackupArchive.size(file) {
            throw BackupError("backup_engine_backup_incomplete_inconsistent_contents")
        }
        return Checked(length: count, sha256: digest.finish(), held: held)
    }

    /// Room the check needs: the decrypted ZIP beside the files it unpacks (no larger than the encrypted copy), those files
    /// at their plain size as the backup was written (BackupArchive.unpacked), and the margin.
    public static func room(_ storage: AppBackupStorage, file: URL, categories: [String]) throws -> Int64 {
        margin + max(0, BackupArchive.size(file)) + (try unpacked(storage, categories))
    }

    /// BackupArchive.unpacked: the plain bytes a backup of these categories holds, as write() packs them: a compressed
    /// charge journal at its exact plain length read through, a corrupt one at its own size, never its gzip size field.
    static func unpacked(_ storage: AppBackupStorage, _ categories: [String]) throws -> Int64 {
        let entries = try BackupArchive.collect(BackupSourceFiles(files: storage.files, database: storage.database), Set(categories))
        var total: Int64 = 0
        for entry in entries { total += entry.length }
        return total
    }

    /// The KeyBackups records the staged backup gives, only when it holds Scooters & setup keys: read by the rule Back up
    /// records with (AppBackup.heldKeys), so its owner keys and the fingerprint of any text set aside both count.
    static func heldKeys(_ prepared: BackupPrepared, _ selected: Set<String>) throws -> AppBackup.HeldKeys {
        selected.contains("scooters") ? try AppBackup.heldKeys(prepared.preferences) : .empty
    }

    /// The KeyBackups records to write: the checked copy's, only once the saved file matched it; otherwise none.
    public static func evidence(_ checked: Checked?, matched: Bool) -> AppBackup.HeldKeys {
        guard let checked, matched else { return .empty }
        return checked.held
    }

    // MARK: the read-back

    /// The monotonic time and the wait the read-back's watch uses (tests script both: no test waits for real time).
    public struct Clock: Sendable {
        public let nowMs: @Sendable () -> Int64
        /// Waits on the (locked) condition for up to `ms`.
        public let wait: @Sendable (NSCondition, Int64) -> Void
        public init(nowMs: @escaping @Sendable () -> Int64, wait: @escaping @Sendable (NSCondition, Int64) -> Void) {
            self.nowMs = nowMs; self.wait = wait
        }
        public static let system = Clock(nowMs: { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) },
                                         wait: { condition, ms in _ = condition.wait(until: Date(timeIntervalSinceNow: Double(ms) / 1000)) })
    }

    /// Read the saved file again to its end: true only when it has the checked copy's length and SHA-256. A file that
    /// can't be opened or read, fails part way, is shorter or longer, differs anywhere, a cancelled read, or one that
    /// stalls (no bytes for stallMs, opening included), is false. The read runs on its own thread, so a provider that
    /// blocks can't hold the caller past the stall limit; a read given up is abandoned (BackupSavedFile.abandon).
    public static func matches(_ saved: BackupSavedFile?, _ checked: Checked?, cancelled: @escaping @Sendable () -> Bool = { false },
                               stallMs: Int64 = stallMs, clock: Clock = .system) -> Bool {
        guard let saved, let checked else { return false }
        let job = ReadBack(saved: saved, checked: checked, cancelled: cancelled, clock: clock)
        let reader = Thread { job.run() }
        reader.start()
        job.condition.lock()
        while !job.done {
            let quiet = clock.nowMs() - job.progressAt
            if quiet >= stallMs || cancelled() { break }
            clock.wait(job.condition, max(1, min(stallMs - quiet, 500)))
        }
        if job.done { let result = job.result; job.condition.unlock(); return result }
        // Stalled or cancelled: the reader may still be blocked in the provider. No result counts from here.
        job.abandoned = true
        job.condition.unlock()
        saved.abandon()
        return false
    }

    /// The read-back itself, run on its own thread; every field is guarded by `condition`.
    final class ReadBack: @unchecked Sendable {
        let saved: BackupSavedFile, checked: Checked, cancelled: @Sendable () -> Bool, clock: Clock
        let condition = NSCondition()
        var done = false, result = false, abandoned = false
        var progressAt: Int64
        init(saved: BackupSavedFile, checked: Checked, cancelled: @escaping @Sendable () -> Bool, clock: Clock) {
            self.saved = saved; self.checked = checked; self.cancelled = cancelled; self.clock = clock
            progressAt = clock.nowMs()
        }
        /// A sign of life from the provider; false once the read was given up.
        private func progress() -> Bool {
            condition.lock(); defer { condition.unlock() }
            if abandoned { return false }
            progressAt = clock.nowMs()
            return true
        }
        func run() {
            var same = false
            let digest = Backup.platform.sha256()
            var total: Int64 = 0, stopped = false
            do {
                try saved.read(opened: { _ = self.progress() }, chunk: { bytes in
                    if !self.progress() || self.cancelled() { stopped = true; return false }
                    total += Int64(bytes.count)
                    if total > self.checked.length { stopped = true; return false }
                    digest.update(bytes)
                    return true
                })
                same = !stopped && total == checked.length && digest.finish() == checked.sha256
            } catch { same = false }
            condition.lock()
            if !abandoned { result = same; done = true }
            condition.broadcast()
            condition.unlock()
        }
    }
}

/// The saved file, opened again for BackupSaveCheck.matches.
public protocol BackupSavedFile: AnyObject, Sendable {
    /// Opens the saved file again and hands its bytes to `chunk` in order, to the end or until `chunk` returns false;
    /// `opened` once it is open. Throws when it can't be opened or read (a provider that refuses).
    func read(opened: () -> Void, chunk: (UnsafeRawBufferPointer) -> Bool) throws
    /// The read was given up (it stalled, or the page went away), called from another thread: stop a blocked open where
    /// possible. Nothing read after this counts.
    func abandon()
}

/// A saved file on a plain path (the tests; the app wraps its own around the provider's coordinated read).
public final class LocalSavedFile: BackupSavedFile, @unchecked Sendable {
    let url: URL
    public init(_ url: URL) { self.url = url }
    public func read(opened: () -> Void, chunk: (UnsafeRawBufferPointer) -> Bool) throws {
        try BackupSaveCheck.readFile(url, opened: opened, chunk: chunk)
    }
    public func abandon() {}
}

extension BackupSaveCheck {
    /// Reads a file in 64 KiB blocks to its end, or until `chunk` returns false.
    public static func readFile(_ url: URL, opened: () -> Void, chunk: (UnsafeRawBufferPointer) -> Bool) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        opened()
        while true {
            let more: Bool = try autoreleasepool {
                guard let data = try handle.read(upToCount: block), !data.isEmpty else { return false }
                return data.withUnsafeBytes { chunk($0) }
            }
            if !more { return }
        }
    }
}
