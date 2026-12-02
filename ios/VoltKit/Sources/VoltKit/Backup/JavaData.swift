// Java's DataInputStream and DataOutputStream as the backup files use them: big-endian signed whole numbers, IEEE floats
// (writeFloat writes floatToIntBits, so every NaN is written as 0x7fc00000), and writeUTF's "modified UTF-8" (a two-byte
// length, U+0000 as C0 80, a character outside the BMP as two three-byte surrogates). Java's text lengths count UTF-16
// units, so every length rule here uses `utf16.count`. Java's String.compareTo orders by UTF-16 units: `javaLess`.
import Foundation

/// A bounded in-memory reader (a manifest or a preference file, both capped before they are read).
struct JavaDataReader {
    let bytes: [UInt8]
    private(set) var at = 0
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var available: Int { bytes.count - at }
    /// DataInputStream.read(): the next byte, or -1 at the end.
    mutating func read() -> Int { guard at < bytes.count else { return -1 }; defer { at += 1 }; return Int(bytes[at]) }
    mutating func readFully(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= available else { at = bytes.count; throw BackupError.eof }
        defer { at += count }
        return bytes[at..<(at + count)]
    }
    mutating func readUnsignedByte() throws -> Int { Int(try readFully(1).first!) }
    mutating func readBoolean() throws -> Bool { try readUnsignedByte() != 0 }
    mutating func readInt() throws -> Int32 {
        let b = try readFully(4)
        return Int32(bitPattern: b.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }
    mutating func readLong() throws -> Int64 {
        let b = try readFully(8)
        return Int64(bitPattern: b.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }
    mutating func readFloat() throws -> Float { Float(bitPattern: UInt32(bitPattern: try readInt())) }
    /// DataInputStream.readUTF.
    mutating func readUTF() throws -> String {
        let length = Int(try readFully(2).reduce(0) { $0 << 8 | Int($1) })
        let data = Array(try readFully(length))
        return try JavaText.decodeModifiedUTF8(data)
    }
}

/// A growing in-memory writer (manifests and preference files; both are bounded by their writers).
struct JavaDataWriter {
    private(set) var bytes: [UInt8] = []
    mutating func write<S: Sequence>(_ data: S) where S.Element == UInt8 { bytes.append(contentsOf: data) }
    mutating func writeByte(_ value: Int) { bytes.append(UInt8(truncatingIfNeeded: value)) }
    mutating func writeBoolean(_ value: Bool) { bytes.append(value ? 1 : 0) }
    mutating func writeInt(_ value: Int32) { let v = UInt32(bitPattern: value); for s in stride(from: 24, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: v >> UInt32(s))) } }
    mutating func writeLong(_ value: Int64) { let v = UInt64(bitPattern: value); for s in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: v >> UInt64(s))) } }
    mutating func writeFloat(_ value: Float) { writeInt(Int32(bitPattern: value.isNaN ? 0x7fc0_0000 : value.bitPattern)) }
    /// DataOutputStream.writeUTF: refuses text over 65,535 encoded bytes as Java does.
    mutating func writeUTF(_ value: String) throws {
        let encoded = JavaText.encodeModifiedUTF8(value)
        guard encoded.count <= 65535 else { throw BackupError.utf("encoded string too long: \(encoded.count) bytes") }
        bytes.append(UInt8(encoded.count >> 8)); bytes.append(UInt8(encoded.count & 0xff)); bytes.append(contentsOf: encoded)
    }
}

enum JavaText {
    static func encodeModifiedUTF8(_ value: String) -> [UInt8] {
        var out: [UInt8] = []
        for c in value.utf16 {
            let low: UInt16 = c & 0x3f
            let middle: UInt16 = (c >> 6) & 0x3f
            if c >= 0x01 && c <= 0x7f { out.append(UInt8(c)) }
            else if c <= 0x7ff {
                let lead: UInt16 = 0xc0 | (c >> 6)
                out.append(UInt8(lead)); out.append(UInt8(0x80 | low))
            } else {
                let lead: UInt16 = 0xe0 | (c >> 12)
                out.append(UInt8(lead)); out.append(UInt8(0x80 | middle)); out.append(UInt8(0x80 | low))
            }
        }
        return out
    }
    /// DataInputStream.readUTF's decoding, with its refusals. Unpaired surrogates (which Swift text cannot hold) read
    /// as U+FFFD; Volt never writes them.
    static func decodeModifiedUTF8(_ data: [UInt8]) throws -> String {
        var units: [UInt16] = []; units.reserveCapacity(data.count)
        var i = 0
        while i < data.count {
            let c = Int(data[i])
            switch c >> 4 {
            case 0...7: units.append(UInt16(c)); i += 1
            case 12, 13:
                i += 2
                guard i <= data.count else { throw BackupError.utf("malformed input: partial character at end") }
                let c2 = Int(data[i - 1])
                guard c2 & 0xc0 == 0x80 else { throw BackupError.utf("malformed input around byte \(i - 1)") }
                let high: Int = (c & 0x1f) << 6
                units.append(UInt16(high | (c2 & 0x3f)))
            case 14:
                i += 3
                guard i <= data.count else { throw BackupError.utf("malformed input: partial character at end") }
                let c2 = Int(data[i - 2]), c3 = Int(data[i - 1])
                guard c2 & 0xc0 == 0x80, c3 & 0xc0 == 0x80 else { throw BackupError.utf("malformed input around byte \(i - 2)") }
                let high: Int = (c & 0x0f) << 12
                let middle: Int = (c2 & 0x3f) << 6
                let low: Int = c3 & 0x3f
                units.append(UInt16(high | middle | low))
            default: throw BackupError.utf("malformed input around byte \(i)")
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
    /// UTF-8 as Java's decoder with CodingErrorAction.REPORT reads it: nil for any malformed or unmappable sequence
    /// (overlong forms, surrogates, past U+10FFFF, cut short).
    static func strictUTF8<C: Collection>(_ bytes: C) -> String? where C.Element == UInt8 {
        var decoder = StrictUTF8()
        var scalars = String.UnicodeScalarView()
        for b in bytes { guard decoder.feed(b, { scalars.append($0) }) else { return nil } }
        guard decoder.idle else { return nil }
        return String(scalars)
    }
    /// String.compareTo: UTF-16 code unit order.
    static func javaLess(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }
    /// String.trim(): drops leading and trailing UTF-16 units at or below U+0020.
    static func trim(_ s: String) -> String {
        let u = Array(s.utf16)
        var start = 0, end = u.count
        while start < end && u[start] <= 0x20 { start += 1 }
        while end > start && u[end - 1] <= 0x20 { end -= 1 }
        return String(decoding: u[start..<end], as: UTF16.self)
    }
}

/// A streaming strict UTF-8 decoder (RFC 3629 well-formed sequences only), one byte at a time.
struct StrictUTF8 {
    private var need = 0, value: UInt32 = 0, lower: UInt8 = 0x80, upper: UInt8 = 0xbf
    var idle: Bool { need == 0 }
    /// False when the byte makes the input malformed.
    mutating func feed(_ b: UInt8, _ emit: (Unicode.Scalar) -> Void) -> Bool {
        if need == 0 {
            switch b {
            case 0x00...0x7f: emit(Unicode.Scalar(b)); return true
            case 0xc2...0xdf: need = 1; value = UInt32(b & 0x1f)
            case 0xe0...0xef:
                need = 2; value = UInt32(b & 0x0f)
                lower = b == 0xe0 ? 0xa0 : 0x80; upper = b == 0xed ? 0x9f : 0xbf
                return true
            case 0xf0...0xf4:
                need = 3; value = UInt32(b & 0x07)
                lower = b == 0xf0 ? 0x90 : 0x80; upper = b == 0xf4 ? 0x8f : 0xbf
                return true
            default: return false
            }
            lower = 0x80; upper = 0xbf
            return true
        }
        guard b >= lower && b <= upper else { return false }
        lower = 0x80; upper = 0xbf
        value = value << 6 | UInt32(b & 0x3f); need -= 1
        if need == 0 { emit(Unicode.Scalar(value)!) }
        return true
    }
}

extension Array where Element == UInt8 {
    /// Overwrites the bytes with zeros (decrypted data and keys are wiped once used).
    mutating func wipe() { withUnsafeMutableBytes { _ = $0.initializeMemory(as: UInt8.self, repeating: 0) } }
}
