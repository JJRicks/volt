// volt-probe's logic, kept out of the executable so it can be tested without a radio: the read-only allow-list,
// the key input, the options, the scooter pick and the readings report. See ios/README.md, "volt-probe".
import Foundation
import VoltKit

/// The only frames volt-probe may write to the scooter's command characteristic: the owner check (0x30), its
/// challenge reply (0x31) and the read requests Volt sends while it is only reading. Nothing else: no lock or unlock,
/// no setting, speed or riding-mode command, no PIN read, no release. Every write passes this check at the radio
/// boundary (AllowListedLink and BluetoothScooterLink.writeFilter), whatever built the frame.
public enum ReadOnlyAllowList {
    /// The reads Volt sends while reading (ReadPolicy, ScooterCommands.diagnosticReads): never 0x7A, the PIN.
    /// Written out here rather than taken from VoltKit, so a change there can't widen this list.
    public static let reads: Set<UInt8> = [0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7b]

    public static func permits(_ bytes: [UInt8]) -> Bool { verdict(bytes) == nil }

    /// nil when the frame is allowed; otherwise why not (never the frame's bytes).
    public static func verdict(_ b: [UInt8]) -> String? {
        guard b.count >= 7, b[0] == 0x55, b[1] == 0xaa else { return "not a scooter frame" }
        guard b[2] == 0 else { return "encrypted flag set" }
        guard b[b.count - 2] == 0xfe, b[b.count - 1] == 0xfd else { return "bad footer" }
        guard Int(b[b.count - 3]) == Wire.sum(b, b.count - 3) else { return "bad checksum" }
        let cmd = b[3]
        if b.count == 7 {
            return reads.contains(cmd) ? nil : String(format: "opcode 0x%02X is not an allowed read", Int(cmd))
        }
        let length = Int(b[4])
        guard b.count == length + 8 else { return "length mismatch" }
        switch Int(cmd) {
        case Opcode.auth:
            // [key index 0-4, role 0/1, six identity bytes, 0]
            guard length == 9, b[5] < UInt8(Opcode.keyCount), b[6] <= 1, b[13] == 0 else { return "malformed owner check" }
            return nil
        case Opcode.challengeReply:
            guard length >= 16, length <= 240, length % 16 == 0 else { return "malformed challenge reply" }
            return nil
        default:
            return String(format: "opcode 0x%02X is not allowed in a read-only session", Int(cmd))
        }
    }
}

/// Wraps any ScooterLink so a frame the allow-list refuses never reaches it; the session sees a failed write.
public final class AllowListedLink: ScooterLink {
    private let inner: ScooterLink
    public weak var session: Session?
    public private(set) var refused = 0
    public var onRefused: ((String) -> Void)?

    public init(_ inner: ScooterLink) { self.inner = inner }

    public func write(_ frame: OutboundFrame) {
        if let reason = ReadOnlyAllowList.verdict(frame.bytes) {
            refused += 1
            onRefused?(reason)
            session?.linkWriteFinished(success: false)
            return
        }
        inner.write(frame)
    }

    public func close() { inner.close() }
}

/// The owner key: one line, exactly as Volt stores a profile's identity (12 hex characters).
public enum KeyInput {
    public static let refusal = "That isn't an owner key: expected exactly 12 hex characters (6 bytes) on one line."

    public static func parse(_ line: String) -> OwnerIdentity? { OwnerIdentity(hex: line) }

    /// True for text that could be an owner key (exactly 12 hex digits, optionally separated), so an option holding one
    /// is refused without being echoed.
    public static func looksLikeKey(_ text: String) -> Bool {
        let hex = text.unicodeScalars.filter { $0.properties.isASCIIHexDigit }
        return hex.count == 12 && text.unicodeScalars.allSatisfy { $0.properties.isASCIIHexDigit || ":- ".unicodeScalars.contains($0) }
    }
}

/// A hardware address typed as AA:BB:CC:DD:EE:FF (colons only, any case).
public enum MacAddress {
    public static func parse(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.unicodeScalars.allSatisfy { $0.properties.isASCIIHexDigit } })
        else { return nil }
        return parts.map { UInt8($0, radix: 16)! }
    }

    /// Whether an advertised address is this one, in either byte order (the order on air isn't confirmed yet).
    public static func matches(_ advertised: [UInt8]?, _ wanted: [UInt8]) -> Bool {
        guard let advertised, advertised.count == 6, wanted.count == 6 else { return false }
        return advertised == wanted || advertised == Array(wanted.reversed())
    }
}

public struct ProbeOptions: Equatable {
    public var mac: [UInt8]?
    public var name: String?
    public var peripheral: UUID?
    public var serial: String?
    public var seconds = 30
    public var scanSeconds = 8
    public var role: OwnerRole = .owner
    public var help = false

    public static let usage = """
    Usage: volt-probe [--mac AA:BB:CC:DD:EE:FF | --peripheral UUID | --name NAME] [--serial SERIAL] [--seconds N]
                      [--scan-seconds N] [--role owner|shared]

    Opens a read-only session with a scooter and prints its readings. The owner key is read from standard input
    (one line, 12 hex characters, as Volt stores it) or from a hidden prompt; it is never an argument, and it is
    never printed, logged or written to disk. The only frames sent are the owner check and read requests.

      --mac ADDRESS        recommended: connect only to the scooter whose advertisement carries this Bluetooth
                           address (as Volt on Android shows it; either byte order). Never printed.
      --peripheral UUID    connect to a scooter this Mac has seen before (printed at the end of a run)
      --name NAME          connect to the scooter advertising exactly this name (any case). Names change: a scooter
                           may advertise its custom name, then plain "NAVEE". Refused when several share it
      --serial SERIAL      stop unless the scooter's serial is this one
      --seconds N          read for N seconds once the session is open (1-600, default 30)
      --scan-seconds N     scan for N seconds (1-60, default 8)
      --role owner|shared  the key's role (default owner)

    Without --mac, --peripheral or --name, the strongest scooter found is offered only after you confirm it on the
    terminal.
    """

    public init() {}

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case unknown(String), missingValue(String), badValue(String), keyAsArgument, conflicting
        public var description: String {
            switch self {
            case .unknown(let o): return "Unknown option \(o)."
            case .missingValue(let o): return "\(o) needs a value."
            case .badValue(let o): return "Bad value for \(o)."
            case .keyAsArgument: return "The owner key is never an argument: pipe it on standard input or type it at the prompt."
            case .conflicting: return "Use one of --mac, --peripheral and --name."
            }
        }
    }

    public static func parse(_ args: [String]) throws -> ProbeOptions {
        var options = ProbeOptions()
        var i = 0
        func value(_ option: String) throws -> String {
            i += 1
            guard i < args.count else { throw ParseError.missingValue(option) }
            if KeyInput.looksLikeKey(args[i]) { throw ParseError.keyAsArgument }
            return args[i]
        }
        while i < args.count {
            let arg = args[i]
            if KeyInput.looksLikeKey(arg) { throw ParseError.keyAsArgument }
            switch arg {
            case "--mac":
                // Its own strict form (six colon-separated pairs), so it skips the key-shape refusal; never echoed.
                i += 1
                guard i < args.count else { throw ParseError.missingValue(arg) }
                guard let mac = MacAddress.parse(args[i]) else { throw ParseError.badValue(arg) }
                options.mac = mac
            case "--name": options.name = try value(arg)
            case "--peripheral":
                guard let id = UUID(uuidString: try value(arg)) else { throw ParseError.badValue(arg) }
                options.peripheral = id
            case "--serial":
                let serial = try value(arg)
                guard DeviceIdentity.validSerial(serial) else { throw ParseError.badValue(arg) }
                options.serial = serial
            case "--seconds":
                guard let n = Int(try value(arg)), (1...600).contains(n) else { throw ParseError.badValue(arg) }
                options.seconds = n
            case "--scan-seconds":
                guard let n = Int(try value(arg)), (1...60).contains(n) else { throw ParseError.badValue(arg) }
                options.scanSeconds = n
            case "--role":
                switch try value(arg) {
                case "owner": options.role = .owner
                case "shared": options.role = .sharedUser
                default: throw ParseError.badValue(arg)
                }
            case "-h", "--help": options.help = true
            default:
                // Never echo an argument that might hold key material.
                throw ParseError.unknown(arg.hasPrefix("--") && arg.count < 40 && !arg.contains("=") ? arg : "(not shown)")
            }
            i += 1
        }
        if [options.mac != nil, options.peripheral != nil, options.name != nil].filter({ $0 }).count > 1 {
            throw ParseError.conflicting
        }
        return options
    }
}

/// Which scooter to offer the key to. The owner check binds an unowned (reset) scooter to the key it is offered,
/// so the key only goes to a scooter the owner named, or confirmed.
public enum ScooterPick: Equatable {
    case none
    /// More than one scooter carries the --name: refused (names aren't unique; plain "NAVEE" is common).
    case ambiguous(count: Int)
    /// Named by --mac or --name: no question needed.
    case named(index: Int)
    /// The strongest sighting: only after the owner confirms it.
    case confirm(index: Int)
}

public struct Sighting: Equatable {
    public let name: String
    public let rssi: Int
    public let hardwareAddress: [UInt8]?
    public init(name: String, rssi: Int, hardwareAddress: [UInt8]? = nil) {
        self.name = name; self.rssi = rssi; self.hardwareAddress = hardwareAddress
    }
}

public enum ScooterPicker {
    public static func pick(_ sightings: [Sighting], name: String?, mac: [UInt8]? = nil) -> ScooterPick {
        if let mac {
            let matches = sightings.indices.filter { MacAddress.matches(sightings[$0].hardwareAddress, mac) }
            guard let best = matches.max(by: { sightings[$0].rssi < sightings[$1].rssi }) else { return .none }
            return .named(index: best)
        }
        if let name {
            let matches = sightings.indices.filter { sightings[$0].name.caseInsensitiveCompare(name) == .orderedSame }
            if matches.count > 1 { return .ambiguous(count: matches.count) }
            guard let only = matches.first else { return .none }
            return .named(index: only)
        }
        guard let best = sightings.indices.max(by: { sightings[$0].rssi < sightings[$1].rssi }) else { return .none }
        return .confirm(index: best)
    }

    /// Only "y" or "yes" (any case) confirms.
    public static func confirmed(_ answer: String?) -> Bool {
        guard let answer = answer?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return false }
        return answer == "y" || answer == "yes"
    }
}

public enum ReadingsReport {
    /// One line per available reading, grouped, in Volt's catalogue order.
    public static func lines(_ telemetry: Telemetry) -> [String] {
        var out: [String] = []
        var group = ""
        for metric in telemetry.metrics {
            guard let value = metric.value else { continue }
            if metric.group != group {
                group = metric.group
                out.append("[\(group)]")
            }
            out.append("  \(metric.label): \(value.replacingOccurrences(of: "\n", with: " / "))")
        }
        return out
    }

    public static func describe(_ state: SessionState) -> String {
        switch state {
        case .idle: return "waiting for the link"
        case .checkingOwner: return "owner check under way"
        case .opening: return "owner check passed; reading serial and status"
        case .ready: return "session open: reading"
        case .closed: return "closed"
        case .failed(let failure):
            switch failure {
            case .ownerRejected(let code): return "FAILED: the scooter refused this owner key (status \(code))"
            case .ownerCheckFailed(let code): return "FAILED: the owner check didn't complete" + (code.map { " (status \($0))" } ?? "")
            case .unrecognisedScooter: return "FAILED: the scooter's serial isn't one Volt recognises"
            case .notExpectedScooter: return "FAILED: this isn't the scooter --serial names"
            case .unsupportedFirmware: return "FAILED: the scooter sent an encrypted frame (unsupported)"
            case .writeFailed: return "FAILED: a write failed or was refused by the read-only allow-list"
            case .writeTimedOut: return "FAILED: a write timed out"
            case .signalLost: return "FAILED: no reply, or no status reply, from the scooter for 12 s"
            case .linkLost: return "FAILED: the Bluetooth link dropped"
            case .changeNotConfirmed: return "FAILED: a change wasn't confirmed (volt-probe never sends one)"
            }
        }
    }
}

/// A SessionScheduler on a dispatch queue. nowMs keeps counting while the Mac sleeps (it ages status and motion
/// evidence); awakeMs doesn't (it times the scooter's silence). See SessionScheduler.
public final class DispatchScheduler: SessionScheduler {
    private let queue: DispatchQueue
    public init(queue: DispatchQueue = .main) { self.queue = queue }
    public var nowMs: Int64 { SessionClock.continuousMs() }
    public var awakeMs: Int64 { SessionClock.awakeMs() }
    public func after(_ delayMs: Int64, _ work: @escaping () -> Void) {
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(max(0, delayMs))), execute: work)
    }
}
