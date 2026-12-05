// Port of RideSummaryStore.java: finished rides' summaries and chart previews saved beside RideLibrary's memory cache, so
// the first Rides open in a new process reads a few hundred bytes per ride instead of replaying every journal.
//
// It is a cache, never a record: everything here is rebuilt from the journals. The folder is the caller's (Android keeps
// it in no_backup/rides-index, outside every backup and never purged; the iPhone app passes Library/Application
// Support/rides-index with isExcludedFromBackup set, so no iCloud or computer backup collects it). An entry is trusted only when its ride id, journal length, journal modified time
// (milliseconds, as java.io.File.lastModified: RideFileTime), FORMAT, ANALYSIS_VERSION and preview size all match and
// both checksums pass; anything else is a miss, and the caller replays the journal and writes the entry again.
//
// Bump ANALYSIS_VERSION with Android's whenever summary, gap, energy or preview maths changes. The parity file
// rides-summary-v1.json carries Android's numbers, and RideSummaryStoreTests fails when they differ from these.
//
// One file per ride, <uuid>.sum, in Java's DataOutputStream layout (big-endian): magic "VRS1", format, analysis version,
// preview size, the ride id (writeUTF), the journal's length and modified time; then the summary state (encodeState) with
// its CRC32, then the zlib-deflated preview (encodePoints) with its own CRC32. readState reads only the header and the
// state; the preview is read when a chart needs it. Writes run on one low-priority serial queue, through a temporary file
// and a rename, so a reader sees a whole entry or none. Thread-safe.
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public final class RideSummaryStore: @unchecked Sendable {
    /// Android's RideSummaryStore.ANALYSIS_VERSION: bump with it, on any change to summary or preview maths.
    public static let ANALYSIS_VERSION: Int32 = 3
    /// The iPhone's own summary maths on top of Android's (#867 / #895: an impossible START replays as unset, and the
    /// previous wall time comes from the first row that has one). Bump this, never ANALYSIS_VERSION, for maths only the
    /// iPhone has: the cache is this phone's own (no-backup, never read by Android), and ANALYSIS_VERSION stays Android's
    /// for the parity check. Back to 0 when Android's version moves past these changes.
    public static let IPHONE_ANALYSIS_REVISION: Int32 = 1
    /// The analysis version the iPhone writes and accepts in an entry's header: Android's, with the iPhone's revision
    /// folded in (ANALYSIS_VERSION × 100 + IPHONE_ANALYSIS_REVISION), so an entry made with older iPhone maths misses and is
    /// rebuilt from its journal.
    public static var writtenVersion: Int32 { ANALYSIS_VERSION &* 100 &+ IPHONE_ANALYSIS_REVISION }
    /// The file layout; bump with Android's when it changes.
    public static let FORMAT: Int32 = 1
    static let MAGIC: Int32 = 0x5652_5331 // "VRS1"
    static let MAX_STATE_BYTES = 64 * 1024, MAX_PREVIEW_BYTES = 1024 * 1024
    static let SUFFIX = ".sum", TEMPORARY = ".sum.tmp"

    public let directory: URL
    let previewPoints: Int32, analysisVersion: Int32
    private let lock = NSLock()
    /// Entries this process read or wrote, by id, as (length, modified); saves rewriting an unchanged entry.
    private var saved: [String: (Int64, Int64)] = [:]
    private let queue = DispatchQueue(label: "ride-summary-store", qos: .utility)
    private var written = 0
    /// How many entries this store has written (the replay kit's counts).
    var entriesWritten: Int { lock.lock(); defer { lock.unlock() }; return written }

    public init(directory: URL, previewPoints: Int = RideStore.maxTrendPoints) {
        self.directory = directory; self.previewPoints = Int32(truncatingIfNeeded: previewPoints); self.analysisVersion = Self.writtenVersion
    }
    /// Tests pass another analysis version to show that a bump misses every older entry.
    init(directory: URL, previewPoints: Int, analysisVersion: Int32) {
        self.directory = directory; self.previewPoints = Int32(truncatingIfNeeded: previewPoints); self.analysisVersion = analysisVersion
    }

    func file(_ id: String) -> URL { directory.appendingPathComponent(id + Self.SUFFIX) }

    // ---------------------------------------------------------------- what this process saved

    /// Records that the entry on disk is good for this journal state, so it is not rewritten.
    func markSaved(_ id: String, _ length: Int64, _ modified: Int64) { lock.lock(); saved[id] = (length, modified); lock.unlock() }
    /// Forgets that mark after a part of the entry turned out unusable, so the next replay saves it again.
    func forgetSaved(_ id: String, _ length: Int64, _ modified: Int64) {
        lock.lock(); defer { lock.unlock() }
        if let key = saved[id], key == (length, modified) { saved[id] = nil }
    }
    /// True when this process already read or wrote the entry for exactly this journal state.
    func saved(_ id: String, _ length: Int64, _ modified: Int64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let key = saved[id] else { return false }
        return key == (length, modified)
    }
    /// Marks the entry as saved and returns true, unless it already was (then false): one writer per journal state.
    private func claim(_ id: String, _ length: Int64, _ modified: Int64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let key = saved[id], key == (length, modified) { return false }
        saved[id] = (length, modified)
        return true
    }

    // ---------------------------------------------------------------- reading

    /// The saved summary state for this journal state, or nil on any mismatch, damage or read error. Never throws.
    func readState(_ id: String, _ length: Int64, _ modified: Int64) -> [UInt8]? {
        guard let reader = FileReader(file(id), chunk: 2048) else { return nil }
        defer { reader.close() }
        guard header(reader, id, length, modified) else { return nil }
        return Self.section(reader, Self.MAX_STATE_BYTES)
    }
    /// The saved, still deflated preview for this journal state, or nil on any mismatch, damage or read error.
    func readPreview(_ id: String, _ length: Int64, _ modified: Int64) -> [UInt8]? {
        guard let reader = FileReader(file(id), chunk: 16384) else { return nil }
        defer { reader.close() }
        guard header(reader, id, length, modified), Self.section(reader, Self.MAX_STATE_BYTES) != nil else { return nil }
        return Self.section(reader, Self.MAX_PREVIEW_BYTES)
    }
    private func header(_ r: FileReader, _ id: String, _ length: Int64, _ modified: Int64) -> Bool {
        // In Java's order, stopping at the first mismatch (a short file is a miss wherever it ends).
        guard r.int() == Self.MAGIC, r.int() == Self.FORMAT, r.int() == analysisVersion, r.int() == previewPoints,
              let saved = r.utf(), saved == Array(id.utf16) else { return false }
        return r.long() == length && r.long() == modified
    }
    /// One section: its size (refused before anything is set aside when negative or over `max`), bytes and CRC32.
    private static func section(_ r: FileReader, _ max: Int) -> [UInt8]? {
        guard let size = r.int(), size >= 0, Int(size) <= max, let data = r.bytes(Int(size)), let sum = r.long() else { return nil }
        return sum == Int64(ChargeGzip.crc32(data)) ? data : nil
    }

    // ---------------------------------------------------------------- writing

    /// Saves an entry off the caller's thread; a failed write leaves no entry (the next replay tries again). `encode` runs
    /// on the caller's thread (a few microseconds: the state and the preview's columns); the deflate and the file work
    /// run on the store's queue. A second write for the same journal state is skipped, so two callers asking for the
    /// same ride at once write one entry.
    func write(_ id: String, _ length: Int64, _ modified: Int64, _ encode: () throws -> (state: [UInt8], preview: [UInt8])) {
        guard claim(id, length, modified) else { return }
        let parts: (state: [UInt8], preview: [UInt8])
        do { parts = try encode() } catch { forgetSaved(id, length, modified); return }
        queue.async { self.store(id, length, modified, parts.state, parts.preview) }
    }
    /// write() from the store's own queue (a stop's save): everything runs here, now.
    func writeHere(_ id: String, _ length: Int64, _ modified: Int64, _ encode: () throws -> (state: [UInt8], preview: [UInt8])) {
        guard claim(id, length, modified) else { return }
        guard let parts = try? encode() else { forgetSaved(id, length, modified); return }
        store(id, length, modified, parts.state, parts.preview)
    }
    private func store(_ id: String, _ length: Int64, _ modified: Int64, _ state: [UInt8], _ plainPreview: [UInt8]) {
        let temporary = directory.appendingPathComponent(id + "." + String(DispatchTime.now().uptimeNanoseconds, radix: 16) + Self.TEMPORARY)
        do {
            guard let preview = Self.deflate(plainPreview), let name = Self.utf(id) else { throw RideSummaryFailure.encode }
            var out = JavaDataOutput()
            out.int(Self.MAGIC); out.int(Self.FORMAT); out.int(analysisVersion); out.int(previewPoints)
            out.raw(name); out.long(length); out.long(modified)
            out.section(state); out.section(preview)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(out.bytes).write(to: temporary)
            // rename(2) replaces an existing entry atomically, as Java's renameTo does on Unix.
            guard rename(temporary.path, file(id).path) == 0 else { throw RideSummaryFailure.rename }
            lock.lock(); written += 1; lock.unlock()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            forgetSaved(id, length, modified)
        }
    }

    /// Removes one ride's entry, after any write already queued for it.
    func remove(_ id: String) {
        lock.lock(); saved[id] = nil; lock.unlock()
        queue.async { try? FileManager.default.removeItem(at: self.file(id)) }
    }

    /// Removes entries (and leftover temporary files, or anything else) for rides that are not in `journals`.
    ///
    /// Deliberately narrower than Java (which deletes any file in the folder): only the store's own files go, regular
    /// files named `*.sum` or `*.sum.tmp`, removed with unlink(2). A folder, a link or any other name is never touched,
    /// so a wrong folder (one holding recordings) loses nothing.
    /// Removes entries without a journal, as of `journals` (the ids found at open). `journalDirectory`: an entry whose
    /// journal is there when the removal runs stays (iPhone-only): another store over the same folder may have saved it
    /// for a ride restored or finished after this list was taken, and the prune can run later than that save.
    func prune(_ journals: Set<String>, journalDirectory: URL? = nil) {
        queue.async {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: self.directory.path) else { return }
            for name in names {
                let own = name.hasSuffix(Self.SUFFIX) || name.hasSuffix(Self.TEMPORARY)
                if !own { continue }
                let id: String? = name.hasSuffix(Self.SUFFIX) ? String(name.dropLast(Self.SUFFIX.count)) : nil
                if let id, journals.contains(id) { continue }
                if let id, let journalDirectory,
                   FileManager.default.fileExists(atPath: journalDirectory.appendingPathComponent(id + ".csv").path) { continue }
                let path = self.directory.appendingPathComponent(name).path
                var info = stat()
                guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { continue }
                if let id { self.lock.lock(); self.saved[id] = nil; self.lock.unlock() }
                unlink(path)
            }
        }
    }

    /// Runs on the store's queue, in order.
    func submit(_ task: @escaping () -> Void) { queue.async(execute: task) }
    /// Tests: waits until every queued task has run.
    func flush() { queue.sync {} }

    // ---------------------------------------------------------------- compression (java.util.zip, zlib-wrapped)

    /// Deflater(DEFAULT_COMPRESSION): a zlib stream (RFC 1950), level 6.
    static func deflate(_ data: [UInt8]) -> [UInt8]? { ChargeGzip.deflate(data, windowBits: 15) }
    /// Inflater(): nil when damaged, cut short, or over eight times the preview cap.
    static func inflate(_ data: [UInt8]) -> [UInt8]? { ChargeGzip.inflate(data, limit: 8 * MAX_PREVIEW_BYTES, windowBits: 15)?.output }

    /// DataOutputStream.writeUTF's bytes (the length, then modified UTF-8), or nil over 65,535 bytes (Java throws).
    static func utf(_ text: String) -> [UInt8]? {
        var body: [UInt8] = []
        for c in text.utf16 {
            if c >= 0x01 && c <= 0x7f { body.append(UInt8(c)) }
            else if c <= 0x7ff { body.append(UInt8(0xc0 | (c >> 6) & 0x1f)); body.append(UInt8(0x80 | c & 0x3f)) }
            else { body.append(UInt8(0xe0 | (c >> 12) & 0x0f)); body.append(UInt8(0x80 | (c >> 6) & 0x3f)); body.append(UInt8(0x80 | c & 0x3f)) }
        }
        guard body.count <= 65535 else { return nil }
        return [UInt8(body.count >> 8), UInt8(body.count & 0xff)] + body
    }
}

enum RideSummaryFailure: Error { case encode, rename, damaged }

// ---------------------------------------------------------------- Java's DataOutputStream and DataInputStream

/// DataOutputStream's big-endian layout.
struct JavaDataOutput {
    var bytes: [UInt8] = []
    mutating func int(_ v: Int32) { let u = UInt32(bitPattern: v); for s in stride(from: 24, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: u >> UInt32(s))) } }
    mutating func long(_ v: Int64) { let u = UInt64(bitPattern: v); for s in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: u >> UInt64(s))) } }
    mutating func bool(_ v: Bool) { bytes.append(v ? 1 : 0) }
    mutating func byte(_ v: Int) { bytes.append(UInt8(truncatingIfNeeded: v)) }
    /// writeDouble: doubleToLongBits, so every NaN is written as the canonical one.
    mutating func double(_ v: Double) { long(Int64(bitPattern: v.isNaN ? 0x7ff8_0000_0000_0000 : v.bitPattern)) }
    /// doubleToRawLongBits.
    mutating func rawDouble(_ v: Double) { long(Int64(bitPattern: v.bitPattern)) }
    mutating func raw(_ data: [UInt8]) { bytes.append(contentsOf: data) }
    mutating func utf(_ text: String) throws { guard let data = RideSummaryStore.utf(text) else { throw RideSummaryFailure.encode }; raw(data) }
    /// RideSummaryStore.writeSection: size, bytes, CRC32 as a long.
    mutating func section(_ data: [UInt8]) { int(Int32(data.count)); raw(data); long(Int64(ChargeGzip.crc32(data))) }
}

/// DataInputStream over bytes in memory: every read throws at the end (EOFException).
struct JavaDataInput {
    let data: [UInt8]
    var position = 0
    init(_ data: [UInt8]) { self.data = data }
    var atEnd: Bool { position >= data.count }
    mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
        guard n >= 0, data.count - position >= n else { throw RideSummaryFailure.damaged }
        defer { position += n }
        return data[position..<position + n]
    }
    mutating func int() throws -> Int32 { Int32(bitPattern: try take(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }
    mutating func long() throws -> Int64 { Int64(bitPattern: try take(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) }
    mutating func bool() throws -> Bool { try take(1).first! != 0 }
    mutating func byte() throws -> Int8 { Int8(bitPattern: try take(1).first!) }
    mutating func double() throws -> Double { Double(bitPattern: UInt64(bitPattern: try long())) }
    mutating func utf() throws -> String {
        let length = Int(try take(2).reduce(0) { $0 << 8 | Int($1) })
        guard let units = JavaDataInput.modifiedUtf8(Array(try take(length))) else { throw RideSummaryFailure.damaged }
        return String(decoding: units, as: UTF16.self)
    }
    /// DataInputStream.readUTF's decoding to UTF-16 units; nil where Java throws UTFDataFormatException.
    static func modifiedUtf8(_ b: [UInt8]) -> [UInt16]? {
        var units: [UInt16] = []
        var i = 0
        while i < b.count {
            let c = UInt16(b[i])
            switch c >> 4 {
            case 0...7: units.append(c); i += 1
            case 12, 13:
                guard i + 1 < b.count, b[i + 1] & 0xc0 == 0x80 else { return nil }
                units.append((c & 0x1f) << 6 | UInt16(b[i + 1] & 0x3f)); i += 2
            case 14:
                guard i + 2 < b.count, b[i + 1] & 0xc0 == 0x80, b[i + 2] & 0xc0 == 0x80 else { return nil }
                units.append((c & 0x0f) << 12 | UInt16(b[i + 1] & 0x3f) << 6 | UInt16(b[i + 2] & 0x3f)); i += 3
            default: return nil
            }
        }
        return units
    }
}

/// A file read from the start in chunks, as a BufferedInputStream: nil from every read past its end or on an error.
final class FileReader {
    private let handle: FileHandle
    private let chunk: Int
    private var buffer: [UInt8] = []
    private var position = 0
    init?(_ url: URL, chunk: Int) {
        guard RideFileTime.of(url) != nil, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        self.handle = handle; self.chunk = chunk
    }
    func close() { try? handle.close() }
    func bytes(_ n: Int) -> [UInt8]? {
        guard n >= 0 else { return nil }
        while buffer.count - position < n {
            guard let more = try? handle.read(upToCount: Swift.max(chunk, n - (buffer.count - position))), !more.isEmpty else { return nil }
            if position > 0 { buffer.removeFirst(position); position = 0 }
            buffer.append(contentsOf: more)
        }
        defer { position += n }
        return Array(buffer[position..<position + n])
    }
    func int() -> Int32? { bytes(4).map { Int32(bitPattern: $0.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) } }
    func long() -> Int64? { bytes(8).map { Int64(bitPattern: $0.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) } }
    /// readUTF's UTF-16 units, or nil.
    func utf() -> [UInt16]? {
        guard let size = bytes(2), let body = bytes(Int(size[0]) << 8 | Int(size[1])) else { return nil }
        return JavaDataInput.modifiedUtf8(body)
    }
}

/// A journal's length and modified time exactly as java.io.File reads them on Android (UnixFileSystem): bytes, and
/// st_mtim's seconds × 1000 plus its nanoseconds ÷ 1,000,000. APFS keeps nanoseconds, so the iPhone's key has the same
/// millisecond precision as Android's (ext4 and f2fs keep nanoseconds too).
enum RideFileTime {
    /// Nil when the path is not a regular file (File.isFile).
    static func of(_ url: URL) -> (length: Int64, modified: Int64)? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return nil }
        #if canImport(Darwin)
        let time = info.st_mtimespec
        #else
        let time = info.st_mtim
        #endif
        return (Int64(info.st_size), Int64(time.tv_sec) * 1000 + Int64(time.tv_nsec) / 1_000_000)
    }
    /// File.setLastModified (tests and fixtures): both times set to `millis`.
    @discardableResult
    static func setModified(_ url: URL, _ millis: Int64) -> Bool {
        let stamp = timespec(tv_sec: Int(millis / 1000), tv_nsec: Int(millis % 1000) * 1_000_000)
        var times = [stamp, stamp]
        return utimensat(AT_FDCWD, url.path, &times, 0) == 0
    }
}
