// Ported from Volt's src/com/jjricks/volt/Protocol.java (frames, parsing, the stream decoder).
// Parity: ios/Parity/frames-v1.json, written by tests/ParityExport.java.

public struct ProtocolError: Error, Equatable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

@inline(__always) func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw ProtocolError(message) }
}

/// How a scooter sums its notifications. The UT5 MAX includes every byte before the checksum; the N65i leaves out
/// the leading 0x55. Both accept the standard sum on writes.
public enum ChecksumStyle: String, Equatable, Sendable {
    case standard = "STANDARD"
    case afterHeader = "AFTER_HEADER"
}

/// The read requests Volt sends. The PIN read (0x7A) is deliberately absent: it is sensitive and belongs to an
/// explicit owner workflow that phase 0 doesn't have.
public enum ReadCommand: UInt8, CaseIterable, Sendable {
    case vehicle = 0x70, drive = 0x71, battery = 0x72, firmware = 0x73, serial = 0x74
    case batterySerial = 0x75, history = 0x76, batteryExtra = 0x79, faults = 0x7b
}

public enum Opcode {
    public static let auth = 0x30
    public static let challengeReply = 0x31
    public static let lock = 0x51
    public static let keyCount = 5
}

/// One inbound notification. `data` is the complete notification data, with the error/status byte at offset 0.
public struct Frame: Equatable, Sendable {
    public let cmd: Int
    public let flag: Int
    public let data: [UInt8]
    public let checksum: ChecksumStyle

    public var error: Int { Int(data[0]) }
    public var payload: [UInt8] { Array(data.dropFirst()) }
}

public enum Wire {
    /// Reads have no length byte. Writes contain a length byte before their payload.
    static func encode(cmd: Int, data: [UInt8], lengthPresent: Bool, flag: Int) -> [UInt8] {
        var packet: [UInt8] = [0x55, 0xaa, UInt8(flag & 255), UInt8(cmd & 255)]
        if lengthPresent { packet.append(UInt8(data.count & 255)) }
        packet += data
        packet.append(UInt8(sum(packet, packet.count)))
        packet += [0xfe, 0xfd]
        return packet
    }

    public static func read(_ command: ReadCommand) -> [UInt8] {
        encode(cmd: Int(command.rawValue), data: [], lengthPresent: false, flag: 0)
    }

    /// Lock (true) or unlock (false). Built here for parity with Volt's frames only: no phase 0 sender can send it
    /// (OutboundFrame has no lock kind, and volt-probe's allow-list refuses 0x51).
    public static func lock(_ locked: Bool) -> [UInt8] {
        encode(cmd: Opcode.lock, data: [locked ? 1 : 0], lengthPresent: true, flag: 0)
    }

    /// The owner check: the six-byte owner identity (the owner key), key index and role (0 owner, 1 shared user).
    public static func auth(identity: [UInt8], keyIndex: Int, role: Int, encrypted: Bool = false) throws -> [UInt8] {
        try require(identity.count == 6, "Owner identity must contain six bytes")
        try checkKey(keyIndex)
        try require(role == 0 || role == 1, "Role must be owner (0) or shared user (1)")
        return encode(cmd: Opcode.auth, data: [UInt8(keyIndex), UInt8(role)] + identity + [0], lengthPresent: true,
                      flag: encrypted ? 1 : 0)
    }

    /// The reply to the scooter's owner-check challenge. Only successful challenge frames are accepted.
    public static func challengeResponse(_ notification: Frame, keyIndex: Int) throws -> [UInt8] {
        try require(notification.cmd == Opcode.auth, "Expected an authentication notification")
        try require(notification.error == 0, "Scooter rejected authentication")
        try checkKey(keyIndex)
        let data = notification.data
        try require(data.count > 1, "Authentication completed without a challenge")
        var offset = 1
        var xor = false
        // OEM legacy response: error + 16-byte challenge. Extended: error + method + challenge.
        if data.count > 17 {
            xor = data[1] == 0
            offset = 2
        }
        let challenge = Array(data[offset...])
        let response: [UInt8]
        if xor {
            try require(challenge.count == 16, "XOR challenge must contain sixteen bytes")
            let key = OwnerCheckKeys.key(keyIndex)
            response = (0..<16).map { challenge[$0] ^ key[$0] }
        } else {
            try require(challenge.count >= 16 && challenge.count % 16 == 0, "AES challenge must contain whole blocks")
            response = try AES128.encryptECB(key: OwnerCheckKeys.key(keyIndex), blocks: challenge)
        }
        try require(response.count >= 16 && response.count <= 240 && response.count % 16 == 0,
                    "Challenge response must contain whole AES blocks")
        return encode(cmd: Opcode.challengeReply, data: response, lengthPresent: true, flag: 0)
    }

    /// Parses a complete inbound notification, never an outbound read request.
    public static func parse(_ packet: [UInt8]) throws -> Frame {
        try require(packet.count >= 9, "Notification is too short")
        try require(packet[0] == 0x55 && packet[1] == 0xaa, "Bad notification header")
        try require(packet[2] == 0 || packet[2] == 1, "Unknown encryption flag")
        let length = Int(packet[4])
        try require(length >= 1 && packet.count == length + 8, "Notification length mismatch")
        try require(packet[packet.count - 2] == 0xfe && packet[packet.count - 1] == 0xfd, "Bad notification footer")
        let received = Int(packet[packet.count - 3]), total = sum(packet, packet.count - 3)
        // The two styles always differ by the 0x55 header, so a frame never matches both.
        let style: ChecksumStyle? = received == total ? .standard : received == ((total - 0x55) & 255) ? .afterHeader : nil
        guard let style else { throw ProtocolError("Notification checksum mismatch") }
        return Frame(cmd: Int(packet[3]), flag: Int(packet[2]), data: Array(packet[5..<(5 + length)]), checksum: style)
    }

    /// The standard checksum: the low byte of the sum of data[0..<end].
    public static func sum(_ data: [UInt8], _ end: Int) -> Int {
        var total = 0
        for i in 0..<end { total += Int(data[i]) }
        return total & 255
    }

    static func checkKey(_ index: Int) throws {
        try require(index >= 0 && index < Opcode.keyCount, "Authentication key index must be 0 through 4")
    }
}

/// Bounded stream assembler for fragmented and coalesced Bluetooth notifications. Header and footer bytes inside
/// data are ordinary data; a candidate's declared length wins. Reset on disconnect. The first accepted frame fixes
/// the connection's checksum style; later frames must match it.
public struct FrameDecoder {
    static let maxFrame = 263
    private var buffer: [UInt8] = []
    public private(set) var rejectedBytes: Int64 = 0
    /// Candidates with a header and their full declared length that still failed (footer, checksum or a mixed style).
    public private(set) var invalidFrames: Int64 = 0
    /// This connection's checksum style, or nil before its first accepted frame.
    public private(set) var checksum: ChecksumStyle?

    public init() { buffer.reserveCapacity(FrameDecoder.maxFrame) }

    public var bufferedBytes: Int { buffer.count }

    public mutating func reset() { buffer.removeAll(keepingCapacity: true); checksum = nil }

    public mutating func feed(_ notification: [UInt8]) -> [Frame] {
        var frames: [Frame] = []
        for byte in notification {
            if buffer.count == FrameDecoder.maxFrame {
                buffer.removeFirst()
                rejectedBytes += 1
            }
            buffer.append(byte)
            drain(&frames)
        }
        return frames
    }

    private mutating func drain(_ frames: inout [Frame]) {
        while buffer.count >= 2 {
            if buffer[0] != 0x55 || buffer[1] != 0xaa {
                buffer.removeFirst(); rejectedBytes += 1; continue
            }
            if buffer.count < 5 { return }
            let length = Int(buffer[4])
            if (buffer[2] != 0 && buffer[2] != 1) || length == 0 {
                buffer.removeFirst(); rejectedBytes += 1; continue
            }
            let total = length + 8
            if buffer.count < total { return }
            if let frame = try? Wire.parse(Array(buffer[0..<total])), checksum == nil || frame.checksum == checksum {
                checksum = frame.checksum
                frames.append(frame)
                buffer.removeFirst(total)
            } else {
                buffer.removeFirst(); rejectedBytes += 1; invalidFrames += 1
            }
        }
    }
}

public enum Hex {
    public static func string(_ data: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var out = ""
        out.reserveCapacity(data.count * 2)
        for byte in data { out.append(digits[Int(byte >> 4)]); out.append(digits[Int(byte & 15)]) }
        return out
    }

    /// Hex text to bytes; spaces, colons and dashes are ignored. Nil for anything else that isn't hex.
    public static func bytes(_ text: String) -> [UInt8]? {
        var nibbles: [UInt8] = []
        for scalar in text.unicodeScalars {
            switch scalar {
            case " ", "\t", "\n", "\r", ":", "-": continue
            case "0"..."9": nibbles.append(UInt8(scalar.value - 48))
            case "a"..."f": nibbles.append(UInt8(scalar.value - 87))
            case "A"..."F": nibbles.append(UInt8(scalar.value - 55))
            default: return nil
            }
        }
        guard nibbles.count % 2 == 0 else { return nil }
        return stride(from: 0, to: nibbles.count, by: 2).map { nibbles[$0] << 4 | nibbles[$0 + 1] }
    }
}
