// The ZIP layer inside a backup, as java.util.zip reads and writes it. ZipReader follows ZipInputStream: local headers
// one after another (the central directory is never read: the first non-entry signature, or the end, ends the list),
// STORED entries checked by size and CRC, DEFLATED entries inflated through zlib and checked against their data
// descriptor, every refusal with Java's ZipException or EOFException text. ZipWriter follows ZipOutputStream: DEFLATED
// entries (zlib level 6, raw), the UTF-8 flag, a data descriptor after each entry, then the central directory.
// Both stream in blocks: nothing holds a whole entry.
import Foundation
import zlib

final class ZipReader {
    struct Entry {
        let name: String
        let flag: Int, method: Int
        var crc: UInt32, csize: Int64, size: Int64
        var isDirectory: Bool { name.hasSuffix("/") }
    }
    private let source: ByteSource
    private var entry: Entry?
    private var remaining: Int64 = 0
    private var crc: uLong = 0
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private var inflating = false
    private let input = UnsafeMutableRawBufferPointer.allocate(byteCount: 8192, alignment: 1)
    private var inputCount = 0

    init(_ source: ByteSource) { self.source = source }
    deinit {
        if inflating { inflateEnd(stream) }
        stream.deallocate(); input.deallocate()
    }

    /// ZipInputStream.getNextEntry: closes the open entry (checking it), then reads the next local header, or nil.
    func nextEntry() throws -> Entry? {
        if entry != nil { try closeEntry() }
        crc = crc32(0, nil, 0)
        // Java returns no entry at the end of the input (EOFException); any other read failure is reported.
        let header: [UInt8]
        do { header = try source.readFully(30) } catch let failure as BackupError where failure == .eof { return nil }
        guard le32(header, 0) == 0x0403_4b50 else { return nil }
        let flag = Int(le16(header, 6))
        let nameBytes = try source.readFully(Int(le16(header, 26)))
        // Java decodes the name as UTF-8 (with or without the flag) and stops on a malformed one.
        guard let name = JavaText.strictUTF8(nameBytes) else { throw BackupError("backup_engine_backup_could_not_opened") }
        if flag & 1 == 1 { throw BackupError.zip("encrypted ZIP entry not supported") }
        let method = Int(le16(header, 8))
        var e = Entry(name: name, flag: flag, method: method, crc: 0, csize: -1, size: -1)
        if flag & 8 == 8 {
            if method != 8 { throw BackupError.zip("only DEFLATED entries can have EXT descriptor") }
        } else {
            e.crc = le32(header, 14); e.csize = Int64(le32(header, 18)); e.size = Int64(le32(header, 22))
        }
        let extra = Int(le16(header, 28))
        if extra > 0 { _ = try source.readFully(extra) }
        if method == 0 { remaining = e.size }
        entry = e
        if inflating { inflateEnd(stream); inflating = false }
        finished = false
        return e
    }

    /// The entry's next bytes; 0 at its end, after its size and CRC have been checked.
    func read(_ buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        guard let e = entry, buffer.count > 0 else { return 0 }
        switch e.method {
        case 8:
            let n = try inflate(buffer)
            if n == 0 { try readEnd(); entry = nil; return 0 }
            crc = crc32(crc, buffer.baseAddress!.assumingMemoryBound(to: Bytef.self), uInt(n))
            return n
        case 0:
            if remaining <= 0 { entry = nil; return 0 }
            let want = Int(min(Int64(buffer.count), remaining))
            let n = try source.read(UnsafeMutableRawBufferPointer(rebasing: buffer[0..<want]))
            if n == 0 { throw BackupError.zip("unexpected EOF") }
            crc = crc32(crc, buffer.baseAddress!.assumingMemoryBound(to: Bytef.self), uInt(n))
            remaining -= Int64(n)
            if remaining == 0 && UInt32(crc) != e.crc { throw BackupError.zip(crcMessage(e.crc)) }
            return n
        default:
            throw BackupError.zip("invalid compression method")
        }
    }

    /// ZipInputStream.closeEntry: reads the rest of the entry, so its checks still run.
    func closeEntry() throws {
        let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 65536, alignment: 1)
        defer { scratch.deallocate() }
        while entry != nil { if try read(scratch) == 0 { break } }
        entry = nil
    }

    private func inflate(_ buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        if !inflating {
            stream.initialize(to: z_stream())
            guard inflateInit2_(stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw BackupError.zip("Invalid ZLIB data format") }
            inflating = true
            stream.pointee.avail_in = 0
        }
        if finished { return 0 }
        while true {
            if stream.pointee.avail_in == 0 {
                inputCount = try source.read(input)
                if inputCount == 0 { throw BackupError(java: "EOFException", "Unexpected end of ZLIB input stream") }
                stream.pointee.next_in = input.baseAddress!.assumingMemoryBound(to: Bytef.self)
                stream.pointee.avail_in = uInt(inputCount)
            }
            stream.pointee.next_out = buffer.baseAddress!.assumingMemoryBound(to: Bytef.self)
            stream.pointee.avail_out = uInt(buffer.count)
            let status = zlib.inflate(stream, Z_NO_FLUSH)
            let produced = buffer.count - Int(stream.pointee.avail_out)
            if status == Z_STREAM_END {
                finished = true
                // Unused input after the deflate stream belongs to what follows (the data descriptor, the next header).
                let left = Int(stream.pointee.avail_in)
                if left > 0 { source.unread(UnsafeRawBufferPointer(start: stream.pointee.next_in, count: left)); stream.pointee.avail_in = 0 }
                return produced
            }
            if status == Z_NEED_DICT { finished = true; return produced }
            if status != Z_OK && status != Z_BUF_ERROR {
                let message = stream.pointee.msg.map { String(cString: $0) } ?? "Invalid ZLIB data format"
                throw BackupError.zip(message)
            }
            if produced > 0 { return produced }
        }
    }
    private var finished = false

    /// ZipInputStream.readEnd: the data descriptor (its signature optional), then size, compressed size and CRC.
    private func readEnd() throws {
        guard var e = entry else { return }
        let written = Int64(stream.pointee.total_out), read = Int64(stream.pointee.total_in)
        if e.flag & 8 == 8 {
            let ext = try source.readFully(16)
            if le32(ext, 0) != 0x0807_4b50 {
                e.crc = le32(ext, 0); e.csize = Int64(le32(ext, 4)); e.size = Int64(le32(ext, 8))
                source.unread(ext[12..<16])
            } else {
                e.crc = le32(ext, 4); e.csize = Int64(le32(ext, 8)); e.size = Int64(le32(ext, 12))
            }
        }
        inflateEnd(stream); inflating = false; finished = false
        if e.size != written { throw BackupError.zip("invalid entry size (expected \(e.size) but got \(written) bytes)") }
        if e.csize != read { throw BackupError.zip("invalid entry compressed size (expected \(e.csize) but got \(read) bytes)") }
        if e.crc != UInt32(crc) { throw BackupError.zip(crcMessage(e.crc)) }
    }
    private func crcMessage(_ expected: UInt32) -> String {
        "invalid entry CRC (expected 0x" + String(expected, radix: 16) + " but got 0x" + String(UInt32(crc), radix: 16) + ")"
    }
}

private func le16(_ b: [UInt8], _ at: Int) -> UInt16 {
    let low: UInt16 = UInt16(b[at])
    let high: UInt16 = UInt16(b[at + 1]) << 8
    return low | high
}
private func le32<C: RandomAccessCollection>(_ b: C, _ at: Int) -> UInt32 where C.Element == UInt8, C.Index == Int {
    let s = b.startIndex + at
    let b0: UInt32 = UInt32(b[s])
    let b1: UInt32 = UInt32(b[s + 1]) << 8
    let b2: UInt32 = UInt32(b[s + 2]) << 16
    let b3: UInt32 = UInt32(b[s + 3]) << 24
    return b0 | b1 | b2 | b3
}

/// ZipOutputStream with its defaults, writing into a sink (a RecordWriter for a backup).
final class ZipWriter {
    private struct Written { let name: [UInt8]; let time: UInt32; let crc: UInt32; let csize: UInt32; let size: UInt32; let offset: UInt32 }
    private let out: ByteSink
    private let dosTime: UInt32
    private var offset: Int64 = 0
    private var written: [Written] = []
    private var open: (name: [UInt8], start: Int64)?
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private let chunk = UnsafeMutableRawBufferPointer.allocate(byteCount: 65536, alignment: 1)
    private var crc: uLong = 0
    private var names = Set<String>()

    init(_ out: ByteSink, time: Date = Date()) {
        self.out = out
        dosTime = ZipWriter.dosTime(time)
    }
    private var deflating = false
    deinit {
        if deflating { deflateEnd(stream) }
        stream.deallocate(); chunk.deallocate()
    }

    func putNextEntry(_ name: String) throws {
        if open != nil { try closeEntry() }
        guard names.insert(name).inserted else { throw BackupError.zip("duplicate entry: " + name) }
        let bytes = Array(name.utf8)
        var h: [UInt8] = []
        h += le(0x0403_4b50, 4) + le(20, 2) + le(0x0808, 2) + le(8, 2) + le(dosTime, 4) + le(0, 4) + le(0, 4) + le(0, 4)
        h += le(UInt32(bytes.count), 2) + le(0, 2) + bytes
        // The deflater is set up first and tracked, so a header that fails to write never leaves deinit an uninitialised
        // stream to end.
        stream.initialize(to: z_stream())
        guard deflateInit2_(stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                            Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw BackupError.zip("deflate unavailable") }
        deflating = true
        do { try emit(h) } catch { deflateEnd(stream); deflating = false; throw error }
        open = (bytes, offset - Int64(h.count))
        crc = crc32(0, nil, 0)
    }
    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard open != nil, bytes.count > 0 else { return }
        crc = crc32(crc, bytes.baseAddress!.assumingMemoryBound(to: Bytef.self), uInt(bytes.count))
        stream.pointee.next_in = UnsafeMutablePointer(mutating: bytes.baseAddress!.assumingMemoryBound(to: Bytef.self))
        stream.pointee.avail_in = uInt(bytes.count)
        try pump(Z_NO_FLUSH)
    }
    func write(_ bytes: [UInt8]) throws { try bytes.withUnsafeBytes { try write($0) } }
    func closeEntry() throws {
        guard let entry = open else { return }
        stream.pointee.avail_in = 0
        try pump(Z_FINISH)
        let size = UInt32(truncatingIfNeeded: stream.pointee.total_in), csize = UInt32(truncatingIfNeeded: stream.pointee.total_out)
        deflateEnd(stream); deflating = false
        open = nil
        try emit(le(0x0807_4b50, 4) + le(UInt32(crc), 4) + le(csize, 4) + le(size, 4))
        written.append(Written(name: entry.name, time: dosTime, crc: UInt32(crc), csize: csize, size: size, offset: UInt32(entry.start)))
    }
    /// ZipOutputStream.finish: the central directory and its end record.
    func finish() throws {
        if open != nil { try closeEntry() }
        let start = offset
        for e in written {
            var c: [UInt8] = le(0x0201_4b50, 4) + le(20, 2) + le(20, 2) + le(0x0808, 2) + le(8, 2) + le(e.time, 4)
            c += le(e.crc, 4) + le(e.csize, 4) + le(e.size, 4) + le(UInt32(e.name.count), 2) + le(0, 2) + le(0, 2)
            c += le(0, 2) + le(0, 2) + le(0, 4) + le(e.offset, 4) + e.name
            try emit(c)
        }
        let count = UInt32(written.count)
        try emit(le(0x0605_4b50, 4) + le(0, 2) + le(0, 2) + le(count, 2) + le(count, 2) + le(UInt32(offset - start), 4) + le(UInt32(start), 4) + le(0, 2))
    }

    private func pump(_ flush: Int32) throws {
        while true {
            stream.pointee.next_out = chunk.baseAddress!.assumingMemoryBound(to: Bytef.self)
            stream.pointee.avail_out = uInt(chunk.count)
            let status = deflate(stream, flush)
            let produced = chunk.count - Int(stream.pointee.avail_out)
            if produced > 0 { try emit(UnsafeRawBufferPointer(rebasing: chunk[0..<produced])) }
            if status == Z_STREAM_END { return }
            if status != Z_OK && status != Z_BUF_ERROR { throw BackupError.zip("deflate failed") }
            if flush == Z_NO_FLUSH && stream.pointee.avail_in == 0 && stream.pointee.avail_out > 0 { return }
        }
    }
    private func emit(_ bytes: [UInt8]) throws { try out.write(bytes); offset += Int64(bytes.count) }
    private func emit(_ bytes: UnsafeRawBufferPointer) throws { try out.write(bytes); offset += Int64(bytes.count) }
    private func le(_ value: UInt32, _ size: Int) -> [UInt8] { (0..<size).map { UInt8((value >> (8 * UInt32($0))) & 0xff) } }

    /// java.util.zip's DOS date and time, in the phone's time zone (1980 at the earliest).
    static func dosTime(_ date: Date) -> UInt32 {
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone.current, from: date)
        let year = c.year ?? 1980
        if year < 1980 { return (1 << 21) | (1 << 16) }
        let years: UInt32 = UInt32(year - 1980) << 25
        let month: UInt32 = UInt32(c.month ?? 1) << 21
        let day: UInt32 = UInt32(c.day ?? 1) << 16
        let hour: UInt32 = UInt32(c.hour ?? 0) << 11
        let minute: UInt32 = UInt32(c.minute ?? 0) << 5
        let second: UInt32 = UInt32((c.second ?? 0) >> 1)
        return years | month | day | hour | minute | second
    }
}

/// A gzip file inflated as it is read (ChargeSessionStore.open's GZIPInputStream): zlib checks the header, the CRC and the
/// length; a corrupt or cut-short file throws Java's ZipException or EOFException text. Bounded as Java's open bounds it
/// (ChargeSessionStore.MAX_FILE_BYTES + 1024 plain bytes, "Charge journal too large"), so plainLength gives up past that
/// size and the file travels as it is.
final class GzipSource: ByteReading {
    private let source: ByteSource
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private let input = UnsafeMutableRawBufferPointer.allocate(byteCount: 65536, alignment: 1)
    private var initialised = false, finished = false
    private var left: Int64 = ChargeSessionStore.MAX_FILE_BYTES + 1024

    init(file: URL) throws {
        source = try ByteSource(file: file)
        stream.initialize(to: z_stream())
        guard inflateInit2_(stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            stream.deallocate(); input.deallocate()
            throw BackupError.zip("Invalid ZLIB data format")
        }
        initialised = true
    }
    deinit {
        if initialised { inflateEnd(stream) }
        stream.deallocate(); input.deallocate()
    }
    func read(_ buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        if finished || buffer.count == 0 { return 0 }
        while true {
            if stream.pointee.avail_in == 0 {
                let n = try source.read(input)
                if n == 0 { throw BackupError(java: "EOFException", "Unexpected end of ZLIB input stream") }
                stream.pointee.next_in = input.baseAddress!.assumingMemoryBound(to: Bytef.self)
                stream.pointee.avail_in = uInt(n)
            }
            stream.pointee.next_out = buffer.baseAddress!.assumingMemoryBound(to: Bytef.self)
            stream.pointee.avail_out = uInt(buffer.count)
            let status = inflate(stream, Z_NO_FLUSH)
            let produced = buffer.count - Int(stream.pointee.avail_out)
            left -= Int64(produced)
            if left < 0 { throw BackupError.zip("Charge journal too large") }
            if status == Z_STREAM_END { finished = true; return produced }
            if status != Z_OK && status != Z_BUF_ERROR {
                throw BackupError.zip(stream.pointee.msg.map { String(cString: $0) } ?? "Invalid ZLIB data format")
            }
            if produced > 0 { return produced }
        }
    }
}
