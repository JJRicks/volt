// What a session may write to the scooter's command characteristic (B002), as a type: the owner check, its challenge
// reply, read requests, and one kind that changes the scooter, `change`, which carries a MutationFrame. There is no
// initializer from raw bytes. A MutationFrame comes only from ControlWriter, after MutationGate admitted that model,
// control and value; the session sends it only as its one admitted mutation (MutationGate.mayTransmit at the link).
// The PIN read (0x7A) has its own kind, sent only by Session.readPin after MutationGate's PIN_READ rule. There is no
// kind, and no builder, for firmware, unbind or reset.

import Foundation

public struct OutboundFrame: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public enum Kind: Equatable, Sendable {
        case ownerCheck
        case challengeReply
        case read(ReadCommand)
        /// The one admitted lock, setting, time or security change (ControlWriter).
        case change(MutationFrame)
        /// The handlebar PIN's state (0x7A, no payload): Session.readPin only, never in a poll or diagnostics.
        case pinRead
    }

    public let kind: Kind
    public let bytes: [UInt8]

    private init(kind: Kind, bytes: [UInt8]) { self.kind = kind; self.bytes = bytes }

    public static func read(_ command: ReadCommand) -> OutboundFrame {
        OutboundFrame(kind: .read(command), bytes: Wire.read(command))
    }

    /// The owner check with this identity. Volt always uses key index 1 (BleController.authenticate).
    public static func ownerCheck(_ identity: OwnerIdentity, role: OwnerRole) -> OutboundFrame {
        // Valid by construction: six bytes, key 1, role 0 or 1.
        let bytes = try! identity.withBytes { try Wire.auth(identity: $0, keyIndex: Session.keyIndex, role: role.rawValue) }
        return OutboundFrame(kind: .ownerCheck, bytes: bytes)
    }

    /// The PIN read. Internal: only Session.readPin and a PIN change's follow-up read send one.
    static func pinRead() -> OutboundFrame { OutboundFrame(kind: .pinRead, bytes: WireCommands.pinRead()) }

    /// The admitted change's frame. Internal: only the session sends one, for its admitted mutation.
    static func change(_ frame: MutationFrame) -> OutboundFrame { OutboundFrame(kind: .change(frame), bytes: frame.bytes) }

    public static func challengeReply(to notification: Frame) throws -> OutboundFrame {
        OutboundFrame(kind: .challengeReply, bytes: try Wire.challengeResponse(notification, keyIndex: Session.keyIndex))
    }

    /// A read's log words: its opcode only.
    private static func readText(_ cmd: Int) -> String { String(format: "read 0x%02X", cmd) }

    public var description: String { logDescription }
    public var debugDescription: String { logDescription }

    /// Wire bytes with the identity hidden, for logs: an owner check never prints its key.
    public var logDescription: String {
        switch kind {
        case .ownerCheck: return "owner check (0x30, key hidden)"
        case .challengeReply: return "challenge reply (0x31)"
        case .read(let command): return OutboundFrame.readText(Int(command.rawValue))
        case .change(let frame): return frame.description
        case .pinRead: return OutboundFrame.readText(0x7a)
        }
    }
}

public enum OwnerRole: Int, Sendable {
    case owner = 0
    case sharedUser = 1
}

/// The six-byte owner key (the official app's account identity). Its bytes never appear in a description, log or
/// error; `wipe()` overwrites them once the session no longer needs them.
public final class OwnerIdentity: CustomStringConvertible, CustomDebugStringConvertible {
    private var storage: [UInt8]

    /// Exactly as Volt stores it in a profile's identity field: 12 hex characters (6 bytes). Surrounding whitespace
    /// (a line's end) is ignored; anything else, separators included, is refused.
    public init?(hex text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count == 12, trimmed.unicodeScalars.allSatisfy({ $0.properties.isASCIIHexDigit }),
              let bytes = Hex.bytes(trimmed), bytes.count == 6 else { return nil }
        storage = bytes
    }

    public init?(bytes: [UInt8]) {
        guard bytes.count == 6 else { return nil }
        storage = bytes
    }

    func withBytes<T>(_ body: ([UInt8]) throws -> T) rethrows -> T { try body(storage) }

    public func wipe() { for i in storage.indices { storage[i] = 0 } }

    public var description: String { "OwnerIdentity(hidden)" }
    public var debugDescription: String { description }

    deinit { wipe() }
}
