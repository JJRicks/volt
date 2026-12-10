// Durability for the restore transaction (BackupTransaction, AppDataArchive.syncDirectory and the files it writes):
// a file's bytes and a folder's names are on disk before the code that relies on them goes on.
//
// On Apple platforms fsync(2) only hands the data to the drive, which may keep it in its own cache and write it later
// or out of order; a power loss can still lose it. fcntl(F_FULLFSYNC) also asks the drive to flush that cache, and is
// what Apple documents for data that must survive. So every sync here is F_FULLFSYNC, falling back to fsync only where
// the file system refuses F_FULLFSYNC (it returns an error rather than doing less). Linux (tests only) uses fsync.
// A folder is synced through a descriptor of the folder itself, which makes its new, renamed and removed names durable.
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum Durable {
    /// What the tests watch: each file flushed (by path), each file given the live protection class.
    enum Event: Equatable { case flushed(String), live(String) }
    /// Test seam only (nil in the app).
    nonisolated(unsafe) static var observer: ((Event) -> Void)?
    private static let observing = NSLock()
    /// Tells the observer, one event at a time: a restore flushes and copies files on several threads (2.0.9).
    static func notify(_ event: Event) {
        guard observer != nil else { return }
        observing.lock(); defer { observing.unlock() }
        observer?(event)
    }

    /// Flushes an open descriptor to stable storage.
    static func sync(_ fd: Int32) -> Bool {
        #if canImport(Darwin)
        if fcntl(fd, F_FULLFSYNC) == 0 { return true }
        #endif
        return fsync(fd) == 0
    }
    /// AppDataArchive.syncDirectory: a folder's entries on disk; never a link, never a file.
    static func syncDirectory(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue, !BackupFiles.isLink(url) else {
            throw BackupError("backup_engine_restore_storage_cannot_synchronized")
        }
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw BackupError("backup_engine_restore_storage_cannot_synchronized") }
        defer { close(fd) }
        guard sync(fd) else { throw BackupError("backup_engine_restore_storage_cannot_synchronized") }
    }
    /// A written file's bytes on disk (Java's getFD().sync()).
    static func syncFile(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0, sync(fd) else {
            if fd >= 0 { close(fd) }
            throw BackupError("backup_engine_there_not_enough_available")
        }
        close(fd)
        notify(.flushed(url.path))
    }
    /// A file (or every file in a folder, and the folder) moving into live storage gets the live class: readable after
    /// the first unlock, so the recorders can open restored rides and charges with the phone locked. Staging's
    /// completeUnlessOpen would otherwise travel with the file, as a rename keeps a file's class.
    static func makeLive(_ url: URL) throws {
        if BackupTransaction.isDirectory(url) && !BackupFiles.isLink(url) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { throw BackupError("backup_engine_restore_storage_cannot_read") }
            for name in names.sorted() { try makeLive(url.appendingPathComponent(name)) }
        }
        try Backup.platform.protectLive(url)
        notify(.live(url.path))
    }
    /// Writes a whole small file and syncs it, then wipes the caller's bytes (BackupTransaction.writeFile).
    static func writeFile(_ url: URL, _ bytes: inout [UInt8]) throws {
        defer { bytes.wipe() }
        let sink = try FileSink(creating: url)
        do { try sink.write(bytes); try sink.close() } catch { try? sink.close(sync: false); throw error }
    }
    /// AppDataArchive.copyFile: a regular file copied in blocks within its limit, synced. Once opened, the destination is
    /// this copy's: a copy cut short (no space, over the limit, a failed sync) is removed, so no half file is left where a
    /// retry or the next start's recovery would find it, or hold its space (Android #985 item 3). A destination it never
    /// opened (a missing source, a folder it can't make) is untouched.
    /// `progress` counts the bytes as they are copied (the safety copy's step).
    static func copyFile(_ from: URL, _ to: URL, limit: Int64, progress: RestoreProgress = .none) throws {
        guard BackupFiles.isFile(from) else { throw BackupError("backup_engine_restore_file_unavailable") }
        let source = try ByteSource(file: from)
        try BackupFiles.mkdir(to.deletingLastPathComponent())
        let sink = try FileSink(creating: to)
        do {
            _ = try BackupFiles.copy(source, CountingSink.wrap(sink, progress), limit: limit)
            try sink.close()
        } catch {
            try? sink.close(sync: false)
            try? FileManager.default.removeItem(at: to)
            throw error
        }
    }
    /// Renames without replacing an existing name (Java's Files.move without REPLACE_EXISTING). On a file system that
    /// ignores case, a name differing only in case counts as existing.
    static func moveNew(_ from: URL, _ to: URL) throws {
        guard !FileManager.default.fileExists(atPath: to.path), !BackupFiles.isLink(to) else { throw BackupError("backup_engine_recording_storage_changed_during") }
        do { try FileManager.default.moveItem(at: from, to: to) } catch { throw BackupError("backup_engine_recording_storage_changed_during") }
    }
    /// rename(2): atomic, replacing the target (Java's ATOMIC_MOVE with REPLACE_EXISTING).
    static func replace(_ from: URL, _ to: URL) throws {
        guard rename(from.path, to.path) == 0 else { throw BackupError("backup_engine_could_not_prepare_restore") }
    }
    /// RideArchive.identity: the file's device and inode, in Java's UnixFileKey spelling, never following a link.
    static func identity(_ url: URL) throws -> String {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw BackupError("backup_engine_recording_storage_does_not_support") }
        let device = UInt64(truncatingIfNeeded: Int64(info.st_dev))
        let inode = UInt64(info.st_ino)
        return "(dev=" + String(device, radix: 16) + ",ino=" + String(inode) + ")"
    }
    /// The bytes of a folder's direct files (BackupTransaction.size).
    static func size(_ folder: URL) -> Int64 {
        var total: Int64 = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            total += max(0, BackupArchive.size(folder.appendingPathComponent(name)))
        }
        return total
    }
}
