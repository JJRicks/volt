// AppDataArchive's file helpers: the entry-name rules, bounded copies, the private folders and their removal.
import Foundation

/// Something read in blocks: a ZIP entry or a raw byte stream. Returns 0 only at the end.
protocol ByteReading: AnyObject {
    func read(_ buffer: UnsafeMutableRawBufferPointer) throws -> Int
}
extension ZipReader: ByteReading {}
extension ByteSource: ByteReading {}

enum BackupFiles {
    static let UUID_PATTERN = "[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}"
    private static let allowed = [
        "files/rides/" + UUID_PATTERN + "\\.csv",
        "files/charge-recordings/" + UUID_PATTERN + "\\.(csv|active)",
        "files/phone-rides/[a-zA-Z0-9-]{1,80}-(phone|motion)\\.csv",
    ].map(whole)
    private static let uuid = whole(UUID_PATTERN)
    private static let phone = whole(UUID_PATTERN + "-(phone|motion)\\.csv")
    private static let stage = whole("stage-[a-f0-9-]{36}")

    /// A Java `String.matches` pattern: the whole text, nothing before or after (not even a final line feed).
    static func whole(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: "\\A(?:" + pattern + ")\\z") }
    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// AppDataArchive.allowedFile: the only names a backup's files may have (180 UTF-16 units at most).
    static func allowedFile(_ name: String) -> Bool {
        guard name.utf16.count <= 180 else { return false }
        return name == "database/telemetry-history.db" || allowed.contains { matches($0, name) }
    }
    static func isUUID(_ text: String) -> Bool { matches(uuid, text) }
    static func isPhoneName(_ text: String) -> Bool { matches(phone, text) }
    static func fileLimit(_ name: String) -> Int64 { name.hasPrefix("database/") ? 64 * 1024 * 1024 : BackupContainer.MAX_FILE_BYTES }

    /// AppDataArchive.contained: the target inside `base`, refusing any name that would leave it.
    static func contained(_ base: URL, _ relative: String) throws -> URL {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.hasPrefix("/"), !relative.contains("\\"), !relative.contains("\0"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw BackupError("backup_engine_invalid_archive_path") }
        // With every part a plain name (no "..", ".", empty part, absolute start or backslash), the target is inside
        // `base`; mkdir refuses a link on the way.
        let file = base.appendingPathComponent(relative)
        return file
    }

    /// AppDataArchive.readBounded: everything left, refused past `maximum` bytes (a manifest or a preference file).
    static func readBounded(_ input: ByteReading, _ maximum: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 8192, alignment: 1)
        defer { buffer.deallocate() }
        var total: Int64 = 0
        while true {
            let n = try input.read(buffer)
            if n == 0 { return out }
            total = try BackupContainer.addBounded(total, Int64(n), Int64(maximum))
            out.append(contentsOf: UnsafeRawBufferPointer(rebasing: buffer[0..<n]))
        }
    }

    /// Streams one entry into a new file in 64 KiB blocks (AppDataArchive.copy with its limit), synced; the byte count.
    /// With `syncs`, the file is flushed on one of those threads while the caller goes on (their `await` waits for it);
    /// `progress` counts the bytes written into its current step.
    static func extract(_ input: ByteReading, to target: URL, limit: Int64, hash: BackupHasher? = nil, refuse: String = "backup_engine_backup_exceeds_supported_storage",
                        progress: RestoreProgress = .none, syncs: RestoreWorkers? = nil) throws -> Int64 {
        try mkdir(target.deletingLastPathComponent())
        let sink = try FileSink(creating: target)
        do {
            let total = try copy(input, CountingSink.wrap(sink, progress), limit: limit, hash: hash, refuse: refuse)
            if let syncs { try sink.close(sync: false); syncs.sync(target) } else { try sink.close() }
            return total
        } catch { try? sink.close(sync: false); throw error }
    }
    static func copy(_ input: ByteReading, _ out: ByteSink, limit: Int64, hash: BackupHasher? = nil, refuse: String = "backup_engine_backup_exceeds_supported_storage") throws -> Int64 {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: BackupContainer.BLOCK, alignment: 1)
        defer { buffer.deallocate() }
        var total: Int64 = 0
        while true {
            let n = try input.read(buffer)
            if n == 0 { return total }
            guard total <= limit - Int64(n) else { throw BackupError(refuse) }
            total += Int64(n)
            let block = UnsafeRawBufferPointer(rebasing: buffer[0..<n])
            hash?.update(block)
            try out.write(block)
        }
    }

    static func isFile(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue && !isLink(url)
    }
    static func isLink(_ url: URL) -> Bool { (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil }
    /// A folder's names in Java's String order (empty when it does not exist).
    static func sortedNames(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted(by: JavaText.javaLess)
    }

    /// AppDataArchive.mkdir: the folder (and its parents), refusing a link in its place.
    static func mkdir(_ directory: URL) throws {
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) || !isDirectory.boolValue {
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) } catch { throw BackupError("backup_engine_there_not_enough_available") }
        }
        if isLink(directory) { throw BackupError("backup_engine_unexpected_storage_link") }
    }
    /// AppDataArchive.deleteTree: removes a file or folder; a link is removed, never followed.
    static func deleteTree(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) || isLink(url) else { return }
        do { try FileManager.default.removeItem(at: url) } catch { throw BackupError("backup_engine_could_not_remove_temporary_data") }
    }
    /// AppDataArchive.isStage: a staging folder directly inside the work folder.
    static func isStage(_ storage: BackupStorage, _ directory: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue,
              matches(stage, directory.lastPathComponent) else { return false }
        return directory.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
            == storage.work.resolvingSymlinksInPath().standardizedFileURL.path
    }
}
