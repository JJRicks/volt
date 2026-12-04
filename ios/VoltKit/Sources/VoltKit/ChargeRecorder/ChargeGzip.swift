// Port of ChargeSessionStore's compressed journals: a gzip file (RFC 1952) whose header comment holds the recording's
// Facts, read and written as Android does (compressed, gzipComment, open, writeCompressed).
//
// Byte parity: the body is zlib's raw deflate with Java's Deflater settings (DEFAULT_COMPRESSION, level 6; nowrap,
// window bits -15; memory level 8; the default strategy), so the whole file matches Java's byte for byte when the zlib
// versions produce the same stream (the parity cases compare SHA-256 of each compressed file). Readers never depend on
// it: every reader, backup and export uses the plain journal inside.
import Foundation
import zlib

enum ChargeGzip {
    static let COMMENT_FLAG: UInt8 = 0x10
    static let MAX_COMMENT = 1024

    /// Whether the bytes start as gzip does. A plain journal starts with its "charge-v" header.
    static func compressed(_ data: Data) -> Bool { data.count >= 2 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b }

    /// The gzip header's comment (where Volt keeps a journal's facts), or nil: plain, another header layout, or none.
    static func comment(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(10 + MAX_COMMENT + 1))
        guard bytes.count >= 10, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8, bytes[3] == COMMENT_FLAG else { return nil }
        var text = String.UnicodeScalarView()
        var index = 10
        while true {
            guard index < bytes.count else { return nil }
            let b = bytes[index]
            if b == 0 { break }
            if text.count >= MAX_COMMENT { return nil }
            text.append(Unicode.Scalar(b)); index += 1
        }
        return String(text)
    }

    /// A saved journal's plain text: itself when plain, else decompressed and checked (CRC-32 and length), never more
    /// than a journal can hold. Nil for a corrupt, cut-short or oversized compressed file (Java's ZipException/EOF).
    static func open(_ data: Data) -> Data? {
        if !compressed(data) { return data }
        let bytes = [UInt8](data)
        guard bytes.count >= 18, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        if flags & 0xe0 != 0 { return nil }
        var index = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard index + 2 <= bytes.count else { return nil }
            index += 2 + Int(bytes[index]) | Int(bytes[index + 1]) << 8
        }
        for flag in [UInt8(0x08), 0x10] where flags & flag != 0 { // FNAME, FCOMMENT
            while index < bytes.count && bytes[index] != 0 { index += 1 }
            index += 1
        }
        if flags & 0x02 != 0 { index += 2 } // FHCRC
        guard index < bytes.count else { return nil }
        let limit = Int(ChargeSessionStore.MAX_FILE_BYTES) + 1024
        guard let (plain, used) = inflate(Array(bytes[index...]), limit: limit) else { return nil }
        let trailer = index + used
        guard trailer + 8 <= bytes.count else { return nil }
        let crc = UInt32(bytes[trailer]) | UInt32(bytes[trailer + 1]) << 8 | UInt32(bytes[trailer + 2]) << 16 | UInt32(bytes[trailer + 3]) << 24
        let size = UInt32(bytes[trailer + 4]) | UInt32(bytes[trailer + 5]) << 8 | UInt32(bytes[trailer + 6]) << 16 | UInt32(bytes[trailer + 7]) << 24
        guard crc == crc32(plain), size == UInt32(truncatingIfNeeded: plain.count) else { return nil }
        return Data(plain)
    }

    /// The first `count` bytes of a saved journal's plain text, read and inflated only as far as they need (Java's
    /// ChargeSessionStore.open read into a short buffer): a few kilobytes of the file, whatever its length. Nil when the
    /// file can't be read, its gzip header or deflate stream is bad, or it ends before `count` bytes of a compressed text
    /// (Java's EOFException); a plain file shorter than `count` is all of it.
    static func head(_ url: URL, count: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let first = try? handle.read(upToCount: 10 + MAX_COMMENT + 1 + 4096) ?? Data() else { return nil }
        if !compressed(first) { return Array(first.prefix(count)) }
        let bytes = [UInt8](first)
        guard bytes.count >= 10, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        if flags & 0xe0 != 0 { return nil }
        var index = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard index + 2 <= bytes.count else { return nil }
            index += 2 + Int(bytes[index]) | Int(bytes[index + 1]) << 8
        }
        for flag in [UInt8(0x08), 0x10] where flags & flag != 0 { // FNAME, FCOMMENT
            while index < bytes.count && bytes[index] != 0 { index += 1 }
            index += 1
        }
        if flags & 0x02 != 0 { index += 2 } // FHCRC
        guard index <= bytes.count else { return nil }
        var stream = z_stream()
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var pending = Array(bytes[index...])
        var output: [UInt8] = []
        while output.count < count {
            if pending.isEmpty {
                guard let more = try? handle.read(upToCount: 4096), !more.isEmpty else { return nil }
                pending = [UInt8](more)
            }
            var out = [UInt8](repeating: 0, count: count - output.count)
            var consumed = 0, produced = 0
            let status = pending.withUnsafeMutableBufferPointer { input in
                out.withUnsafeMutableBufferPointer { o -> Int32 in
                    stream.next_in = input.baseAddress
                    stream.avail_in = uInt(input.count)
                    stream.next_out = o.baseAddress
                    stream.avail_out = uInt(o.count)
                    let status = zlib.inflate(&stream, Z_NO_FLUSH)
                    consumed = input.count - Int(stream.avail_in)
                    produced = o.count - Int(stream.avail_out)
                    return status
                }
            }
            output.append(contentsOf: out[0..<produced])
            pending.removeFirst(consumed)
            if status == Z_STREAM_END { break }
            if status != Z_OK && status != Z_BUF_ERROR { return nil }
            if consumed == 0 && produced == 0 && !pending.isEmpty { return nil }
        }
        return output
    }

    /// A gzip file whose header holds the comment; any gzip reader reads it.
    static func write(_ plain: Data, comment: String) -> Data? {
        guard let text = comment.data(using: .isoLatin1), text.count < MAX_COMMENT else { return nil }
        var out = Data([0x1f, 0x8b, 8, COMMENT_FLAG, 0, 0, 0, 0, 0, 255])
        out.append(text); out.append(0)
        guard let body = deflate([UInt8](plain)) else { return nil }
        out.append(contentsOf: body)
        let sum = crc32([UInt8](plain)), size = UInt32(truncatingIfNeeded: plain.count)
        for shift in stride(from: 0, to: 32, by: 8) { out.append(UInt8(truncatingIfNeeded: sum >> UInt32(shift))) }
        for shift in stride(from: 0, to: 32, by: 8) { out.append(UInt8(truncatingIfNeeded: size >> UInt32(shift))) }
        return out
    }

    // MARK: - Raw deflate (zlib, as java.util.zip.Deflater(DEFAULT_COMPRESSION, true) and Inflater(true))

    /// Inflates one raw deflate stream: its bytes and how many input bytes it used; nil when corrupt, cut short or over limit.
    /// `windowBits` 15 reads a zlib-wrapped stream instead (java.util.zip.Inflater(), as RideSummaryStore uses).
    static func inflate(_ input: [UInt8], limit: Int, windowBits: Int32 = -15) -> (output: [UInt8], used: Int)? {
        var stream = z_stream()
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var output: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 65536)
        var input = input
        let count = input.count
        return input.withUnsafeMutableBufferPointer { source -> (output: [UInt8], used: Int)? in
            stream.next_in = source.baseAddress
            stream.avail_in = uInt(count)
            while true {
                let (status, produced) = chunk.withUnsafeMutableBufferPointer { out -> (Int32, Int) in
                    stream.next_out = out.baseAddress
                    stream.avail_out = uInt(out.count)
                    let status = zlib.inflate(&stream, Z_NO_FLUSH)
                    return (status, out.count - Int(stream.avail_out))
                }
                output.append(contentsOf: chunk[0..<produced])
                if output.count > limit { return nil }
                if status == Z_STREAM_END { return (output, count - Int(stream.avail_in)) }
                if status != Z_OK || (produced == 0 && stream.avail_in == 0) { return nil }
            }
        }
    }

    /// Deflates the whole input in one raw stream. `windowBits` 15 writes a zlib-wrapped stream instead
    /// (java.util.zip.Deflater(DEFAULT_COMPRESSION), as RideSummaryStore uses).
    static func deflate(_ input: [UInt8], windowBits: Int32 = -15) -> [UInt8]? {
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, windowBits, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                            Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        var output: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 65536)
        var input = input
        let count = input.count
        return input.withUnsafeMutableBufferPointer { source -> [UInt8]? in
            stream.next_in = source.baseAddress
            stream.avail_in = uInt(count)
            while true {
                let (status, produced) = chunk.withUnsafeMutableBufferPointer { out -> (Int32, Int) in
                    stream.next_out = out.baseAddress
                    stream.avail_out = uInt(out.count)
                    let status = zlib.deflate(&stream, Z_FINISH)
                    return (status, out.count - Int(stream.avail_out))
                }
                output.append(contentsOf: chunk[0..<produced])
                if status == Z_STREAM_END { return output }
                if status != Z_OK && status != Z_BUF_ERROR { return nil }
            }
        }
    }

    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xffffffff
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xffffffff
    }
}
