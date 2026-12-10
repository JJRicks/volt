// The encrypted `.voltbackup` container, both ways (AppDataArchive.header, key, decrypt and RecordOutput):
//
//   header  = "VOLTBKP" 0x01, a 16-byte salt, an 8-byte nonce prefix (32 bytes)
//   key     = PBKDF2-HMAC-SHA256(the password's UTF-8 bytes, salt, 210,000 rounds, 256 bits)
//   records = repeated { length: Int32 (0...65,536), AES-256-GCM(plain) with its 16-byte tag }, ending with one empty record
//   nonce   = the nonce prefix, then the record's index as Int32; additional data = header, index, length
//
// The plain stream is cut into 64 KiB records exactly as Java cuts it, so the same header, password and plain bytes
// give the same file, byte for byte. Records are read and written one at a time: memory stays at one record.
import Foundation

/// A byte stream read in blocks, with room to push bytes back (the sniffed head, a ZIP reader's unused input).
final class ByteSource {
    private let next: (UnsafeMutableRawBufferPointer) throws -> Int
    private var pushed: [UInt8] = []

    init(_ next: @escaping (UnsafeMutableRawBufferPointer) throws -> Int) { self.next = next }
    convenience init(bytes: [UInt8]) {
        var at = 0
        self.init { buffer in
            let n = min(buffer.count, bytes.count - at)
            if n > 0 { bytes.withUnsafeBytes { buffer.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[at..<(at + n)])) } }
            at += n
            return n
        }
    }
    convenience init(stream: InputStream) {
        if stream.streamStatus == .notOpen { stream.open() }
        self.init { buffer in
            guard buffer.count > 0 else { return 0 }
            let n = stream.read(buffer.baseAddress!.assumingMemoryBound(to: UInt8.self), maxLength: buffer.count)
            if n < 0 { throw BackupError("backup_engine_backup_could_not_opened") }
            return n
        }
    }
    convenience init(file: URL) throws {
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: file) } catch { throw BackupError("backup_engine_backup_could_not_opened") }
        var ended = false
        self.init { buffer in
            if ended { return 0 }
            // Each block in its own autorelease pool: FileHandle's reads are autoreleased, and a whole file's blocks
            // would otherwise stay alive until the caller's pool drains.
            let count: Int = try autoreleasepool {
                let data: Data
                do { data = try handle.read(upToCount: buffer.count) ?? Data() } catch { throw BackupError("backup_engine_backup_could_not_opened") }
                data.copyBytes(to: buffer.bindMemory(to: UInt8.self), count: data.count)
                return data.count
            }
            if count == 0 { ended = true; try? handle.close() }
            return count
        }
    }

    /// Up to buffer.count bytes; 0 only at the end.
    func read(_ buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        if !pushed.isEmpty {
            let n = min(buffer.count, pushed.count)
            pushed.withUnsafeBytes { buffer.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
            pushed.removeFirst(n)
            return n
        }
        while true {
            let n = try next(buffer)
            if n != 0 || buffer.count == 0 { return n }
            return 0
        }
    }
    /// DataInputStream.readFully: exactly `count` bytes, else EOFException.
    func readFully(_ count: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count)
        var have = 0
        while have < count {
            let n = try out.withUnsafeMutableBytes { try read(UnsafeMutableRawBufferPointer(rebasing: $0[have...])) }
            if n == 0 { throw BackupError.eof }
            have += n
        }
        return out
    }
    /// Up to `count` bytes, fewer only at the end.
    func readUpTo(_ count: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count)
        var have = 0
        while have < count {
            let n = try out.withUnsafeMutableBytes { try read(UnsafeMutableRawBufferPointer(rebasing: $0[have...])) }
            if n == 0 { break }
            have += n
        }
        return Array(out[0..<have])
    }
    func readInt() throws -> Int32 { Int32(bitPattern: try readFully(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }
    /// InputStream.read(): the next byte, or -1.
    func readByte() throws -> Int { let b = try readUpTo(1); return b.isEmpty ? -1 : Int(b[0]) }
    func unread<C: Collection>(_ bytes: C) where C.Element == UInt8 { pushed.insert(contentsOf: bytes, at: 0) }
}

/// Where written bytes go.
protocol ByteSink: AnyObject {
    func write(_ bytes: UnsafeRawBufferPointer) throws
}
extension ByteSink {
    func write(_ bytes: [UInt8]) throws { try bytes.withUnsafeBytes { try write($0) } }
}
/// Bytes kept in memory (tests and small files).
final class MemorySink: ByteSink {
    private(set) var bytes: [UInt8] = []
    func write(_ data: UnsafeRawBufferPointer) throws { bytes.append(contentsOf: data) }
}
/// Bytes gathered into blocks before they reach `inner`: one write a block, not one a record.
final class BufferedSink: ByteSink {
    private let inner: ByteSink
    private let capacity: Int
    private var buffer: [UInt8] = []
    init(_ inner: ByteSink, capacity: Int = 1 << 20) { self.inner = inner; self.capacity = capacity; buffer.reserveCapacity(capacity) }
    func write(_ bytes: UnsafeRawBufferPointer) throws {
        buffer.append(contentsOf: bytes)
        if buffer.count >= capacity { try flush() }
    }
    func append(_ text: String) throws {
        buffer.append(contentsOf: text.utf8)
        if buffer.count >= capacity { try flush() }
    }
    /// Everything gathered so far, written.
    func flush() throws {
        guard !buffer.isEmpty else { return }
        try buffer.withUnsafeBytes { try inner.write($0) }
        buffer.removeAll(keepingCapacity: true)
    }
}
/// Bytes written to a file, flushed on close with the full flush (Durable.sync: F_FULLFSYNC on Apple platforms).
final class FileSink: ByteSink {
    private let handle: FileHandle
    private let url: URL
    private(set) var written: Int64 = 0
    init(creating url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let handle = FileHandle(forWritingAtPath: url.path) else {
            throw BackupError("backup_engine_there_not_enough_available")
        }
        self.handle = handle
        self.url = url
    }
    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard bytes.count > 0 else { return }
        do { try autoreleasepool { try handle.write(contentsOf: Data(bytes)) } } catch { throw BackupError("backup_engine_there_not_enough_available") }
        written += Int64(bytes.count)
    }
    func close(sync: Bool = true) throws {
        if sync {
            guard Durable.sync(handle.fileDescriptor) else { try? handle.close(); throw BackupError("backup_engine_there_not_enough_available") }
            Durable.notify(.flushed(url.path))
        }
        do { try handle.close() } catch { throw BackupError("backup_engine_there_not_enough_available") }
    }
}

public enum BackupContainer {
    public static let MAGIC: [UInt8] = Array("VOLTBKP".utf8) + [1]
    static let ITERATIONS = 210_000
    public static let BLOCK = 64 * 1024
    public static let MAX_BYTES: Int64 = 2 * 1024 * 1024 * 1024
    public static let MAX_FILE_BYTES: Int64 = 512 * 1024 * 1024
    public static let MAX_ENTRIES = 50000
    static let HEADER = 8 + 16 + 8

    /// requirePassword: 8 to 1,024 UTF-16 units, as Java counts a char[].
    public static func requirePassword(_ password: String?) throws {
        guard let password, password.utf16.count >= 8, password.utf16.count <= 1024 else {
            throw BackupError("backup_engine_use_backup_password_characters")
        }
    }
    /// A fresh header: the magic, then 24 random bytes (salt and nonce prefix).
    static func header() -> [UInt8] {
        var random = SystemRandomNumberGenerator()
        return MAGIC + (0..<24).map { _ in UInt8.random(in: 0...255, using: &random) }
    }
    /// The record key. Java hands the password's chars to PBKDF2, which encodes them as UTF-8 (SunJCE's PBKDF2KeyImpl
    /// and Android's BouncyCastle PKCS5S2 UTF-8 alike); Swift text is already Unicode scalars, so `utf8` is the same
    /// bytes. Neither side normalises: an accented letter typed as one character or as letter + mark stays as typed.
    static func key(_ password: String, _ header: [UInt8]) throws -> [UInt8] {
        try Backup.platform.pbkdf2SHA256(password: Array(password.utf8), salt: Array(header[MAGIC.count..<(MAGIC.count + 16)]),
                                         iterations: ITERATIONS, length: 32)
    }
    static func nonce(_ header: [UInt8], _ index: Int32) -> [UInt8] { Array(header[(header.count - 8)...]) + bigEndian(index) }
    static func aad(_ header: [UInt8], _ index: Int32, _ length: Int32) -> [UInt8] { header + bigEndian(index) + bigEndian(length) }
    static func bigEndian(_ v: Int32) -> [UInt8] {
        let u: UInt32 = UInt32(bitPattern: v)
        return [UInt8(truncatingIfNeeded: u >> 24), UInt8(truncatingIfNeeded: u >> 16), UInt8(truncatingIfNeeded: u >> 8), UInt8(truncatingIfNeeded: u)]
    }

    /// AppDataArchive.decrypt: authenticate every record, including the terminal one, writing the plain bytes on.
    /// Returns the plain length. A wrong password and a damaged record both fail the tag, with Java's one message.
    @discardableResult
    static func decrypt(_ input: ByteSource, _ output: ByteSink, password: String) throws -> Int64 {
        let header = try input.readFully(HEADER)
        guard Array(header[0..<MAGIC.count]) == MAGIC else { throw BackupError("backup_engine_choose_volt_encrypted_app") }
        var key = try self.key(password, header)
        defer { key.wipe() }
        return try records(input, output, header: header, key: key)
    }

    /// The records after the header, under a derived key (tests reuse one key across many damaged copies).
    static func records(_ input: ByteSource, _ output: ByteSink, header: [UInt8], key: [UInt8]) throws -> Int64 {
        var total: Int64 = 0
        var index: Int32 = 0
        while true {
            let length = try input.readInt()
            guard length >= 0, length <= BLOCK else { throw BackupError("backup_engine_invalid_encrypted_backup_record") }
            let sealed = try input.readFully(Int(length) + 16)
            guard var plain = Backup.platform.openGCM(key: key, nonce: nonce(header, index), aad: aad(header, index, length), sealed: sealed) else {
                throw BackupError.wrongPasswordOrDamaged
            }
            index &+= 1
            if length == 0 {
                guard try input.readByte() == -1 else { throw BackupError("backup_engine_backup_unexpected_trailing_data") }
                return total
            }
            total = try addBounded(total, Int64(plain.count), MAX_BYTES + 32 * 1024 * 1024)
            try output.write(plain)
            plain.wipe()
        }
    }

    /// AppDataArchive.addBounded.
    static func addBounded(_ current: Int64, _ amount: Int64, _ limit: Int64) throws -> Int64 {
        guard amount >= 0, current <= limit - amount else { throw BackupError("backup_engine_backup_exceeds_supported_storage") }
        return current + amount
    }
}

/// AppDataArchive.RecordOutput: plain bytes cut into 64 KiB records, each sealed as it fills; finish() seals the rest
/// and the empty terminal record.
final class RecordWriter: ByteSink {
    private let out: ByteSink
    private let header: [UInt8]
    private var key: [UInt8]
    private var buffer: [UInt8] = []
    private var index: Int32 = 0
    private var total: Int64 = 0
    private(set) var finished = false

    /// Writes the header, then seals records under the password's key. `header` is for tests only (a fixed salt and
    /// nonce prefix make the output comparable with Java's); the app always draws a fresh one.
    init(_ out: ByteSink, password: String, header: [UInt8]? = nil) throws {
        try BackupContainer.requirePassword(password)
        self.out = out
        self.header = header ?? BackupContainer.header()
        precondition(self.header.count == BackupContainer.HEADER && Array(self.header[0..<8]) == BackupContainer.MAGIC)
        key = try BackupContainer.key(password, self.header)
        buffer.reserveCapacity(BackupContainer.BLOCK)
        try out.write(self.header)
    }
    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard !finished else { throw BackupError("backup_engine_backup_already_completed") }
        var offset = 0
        while offset < bytes.count {
            let n = min(bytes.count - offset, BackupContainer.BLOCK - buffer.count)
            buffer.append(contentsOf: UnsafeRawBufferPointer(rebasing: bytes[offset..<(offset + n)]))
            offset += n
            if buffer.count == BackupContainer.BLOCK { try record() }
        }
    }
    private func record() throws {
        let count = Int32(buffer.count)
        total = try BackupContainer.addBounded(total, Int64(count), BackupContainer.MAX_BYTES + 32 * 1024 * 1024)
        let sealed = try buffer.withUnsafeBytes {
            try Backup.platform.sealGCM(key: key, nonce: BackupContainer.nonce(header, index), aad: BackupContainer.aad(header, index, count), plain: $0)
        }
        try out.write(BackupContainer.bigEndian(count))
        try out.write(sealed)
        index &+= 1
        buffer.wipe()
        buffer.removeAll(keepingCapacity: true)
    }
    func finish() throws {
        if finished { return }
        if !buffer.isEmpty { try record() }
        try record()
        finished = true
        clear()
    }
    func clear() { key.wipe(); buffer.wipe() }
}
