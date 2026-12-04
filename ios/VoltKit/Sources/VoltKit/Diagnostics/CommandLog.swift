// CommandLog.java: the on-phone history of control changes and their outcomes, for report emails. Like
// ConnectionEventLog it cannot accept identities, PIN digits or packet bytes: every field is an enum, a bounded number,
// a catalogue control key or a pattern-checked version, so a serial, address, owner key, PIN, name or route has nowhere
// to go. Android's file layout (version 3; versions 1 and 2 still read). Never in a backup.
import Foundation

public final class CommandLog: @unchecked Sendable {
    public static let MAX_RECORDS = 1000
    public static let MAX_FILE_BYTES = 256 * 1024
    static let MAGIC: Int32 = 0x56434d44, VERSION: Int32 = 3, HEADER_BYTES = 12, CRC_BYTES = 8
    static let VERSION_1: Int32 = 1, VERSION_2: Int32 = 2
    public static let FILE_NAME = "command-events.bin"
    /// Volt's version name: numbers and dots with up to three short suffix parts, each too short for a key or serial; or "unknown".
    public static let APP_VERSION = "unknown|[0-9]{1,4}(\\.[0-9]{1,4}){1,3}([-+][0-9A-Za-z.]{1,12}){0,3}"
    /// The pattern Volt 1.11.1 and earlier check when they read this journal.
    static let LEGACY_APP_VERSION = "unknown|[0-9]{1,4}(\\.[0-9]{1,4}){1,3}([-+][0-9A-Za-z.]{1,10})?"

    /// The version a session record stores: a dev build as "1.11.1-dev", anything a legacy reader rejects as "unknown".
    public static func journalVersion(_ version: String?) -> String {
        guard let version else { return "unknown" }
        if JavaRegex.matches(version, LEGACY_APP_VERSION) { return version }
        if JavaRegex.matches(version, APP_VERSION) && dev(version), let r = version.range(of: "-dev") {
            let devName = String(version[..<r.lowerBound]) + "-dev"
            if JavaRegex.matches(devName, LEGACY_APP_VERSION) { return devName }
        }
        return "unknown"
    }

    /// VersionName.dev: digits and dots, then "-dev", "-dev+…" or "-dev-…".
    static func dev(_ text: String) -> Bool {
        let s = text.trimmingCharacters(in: .whitespaces)
        let head = s.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard !head.isEmpty else { return false }
        let rest = s.dropFirst(head.count)
        return rest == "-dev" || rest.hasPrefix("-dev+") || rest.hasPrefix("-dev-")
    }

    /// set: an owner, automatic or simulator change; try/restore: a guided write and its set-back; read: a PIN status read or a flagged status value.
    public enum Kind: String, CaseIterable, Sendable { case SET, TRY, RESTORE, READ }
    public enum Outcome: String, CaseIterable, Sendable {
        /// The scooter answered status 0.
        case ACK
        /// The scooter answered with this status code.
        case REJECTED
        /// No answer within the confirmation window.
        case TIMEOUT
        /// Volt refused before sending, for this Reason.
        case REFUSED
        /// Queued, then not sent: the connection closed or the setting changed while it waited.
        case CANCELLED
        /// A fresh readback showed the value sent.
        case READBACK_SAME
        /// A fresh readback showed another value (read).
        case READBACK_OTHER
        /// Acknowledged, but no conclusive readback arrived (or the firmware exposes none).
        case UNCONFIRMED
        /// A guided write ended by a disconnect or without any answer.
        case INTERRUPTED
        /// A status value outside the model's domain for this control (read).
        case UNEXPECTED_VALUE
    }

    /// Once per connection: what this session's commands ran against.
    public struct Session: Equatable, Sendable {
        public let wallMs: Int64
        public let appVersion: String, modelId: String, meter: String, controller: String
        public let layer: ModelLayer
        public let simulated: Bool
        /// nil where Java throws ("Invalid command session").
        public init?(wallMs: Int64, appVersion: String, modelId: String, layer: ModelLayer, meter: String, controller: String, simulated: Bool) {
            guard wallMs >= 0, JavaRegex.matches(appVersion, CommandLog.APP_VERSION), JavaRegex.matches(modelId, "|[0-9]{1,5}"),
                  Session.firmware(meter), Session.firmware(controller) else { return nil }
            self.wallMs = wallMs; self.appVersion = appVersion; self.modelId = modelId; self.layer = layer
            self.meter = meter; self.controller = controller; self.simulated = simulated
        }
        /// The pattern CompatibilityReport keeps for firmware; "" when not read this session.
        static func firmware(_ v: String) -> Bool { JavaRegex.matches(v, "|[0-9A-Za-z.]{1,16}") }
        var bytes: Int { 8 + 1 + utf(appVersion) + utf(modelId) + utf(layer.rawValue) + utf(meter) + utf(controller) + 1 }
    }

    /// One step of one control change. Sensitive controls (PIN) never carry values. charge_start and clock_sync may carry
    /// the time exactly as it went on the wire (local seconds: UTC seconds plus the offset) with the UTC offset sent.
    public struct Command: Equatable, Sendable {
        public let wallMs: Int64
        public let kind: Kind
        /// Who asked (nil for a read).
        public let origin: MutationGate.Origin?
        /// A ScooterCommands catalogue key, clock_sync or owner_release.
        public let key: String
        public let value: Int?
        public let outcome: Outcome
        /// The rejection code (0...255), else -1.
        public let code: Int
        /// Why Volt refused (REFUSED only), else nil.
        public let reason: CapabilityResolver.Reason?
        public let read: Int?
        /// Milliseconds since the write was sent, or -1.
        public let elapsedMs: Int64
        public let time: Int64?
        public let offset: Int?

        /// nil where Java throws IllegalArgumentException.
        public init?(wallMs: Int64, kind: Kind, origin: MutationGate.Origin?, key: String, value: Int?, outcome: Outcome, code: Int,
                     reason: CapabilityResolver.Reason?, read: Int?, elapsedMs: Int64, time: Int64? = nil, offset: Int? = nil) {
            guard wallMs >= 0 else { return nil }
            if (time != nil || offset != nil) && !CommandLog.timed(key) { return nil }
            if let time, time < 0 || time > 0xffff_ffff { return nil }
            if let offset, offset < -18 * 3600 || offset > 18 * 3600 { return nil }
            guard CommandLog.control(key) else { return nil }
            let valued = CommandLog.valued(key)
            if let value, !valued || value < 0 || value > 65535 { return nil }
            if let read, !valued || read < 0 || read > 65535 { return nil }
            if outcome == .REJECTED ? code < 0 || code > 255 : code != -1 { return nil }
            if (outcome == .REFUSED) != (reason != nil) { return nil }
            if read != nil && outcome != .READBACK_SAME && outcome != .READBACK_OTHER && outcome != .UNEXPECTED_VALUE { return nil }
            if elapsedMs < -1 || elapsedMs > 24 * 3600 * 1000 { return nil }
            self.wallMs = wallMs; self.kind = kind; self.origin = origin; self.key = key; self.value = value; self.outcome = outcome
            self.code = code; self.reason = reason; self.read = read; self.elapsedMs = elapsedMs; self.time = time; self.offset = offset
        }
        var bytes: Int {
            8 + 1 + utf(kind.rawValue) + utf(origin?.rawValue ?? "") + utf(key) + 4 + utf(outcome.rawValue) + 4
                + utf(reason?.rawValue ?? "") + 4 + 8 + 8 + 4
        }
    }

    /// One line of the log: a session header or a command event.
    public enum Record: Equatable, Sendable {
        case session(Session), command(Command)
        public var wallMs: Int64 { switch self { case .session(let s): return s.wallMs; case .command(let c): return c.wallMs } }
        var bytes: Int { switch self { case .session(let s): return s.bytes; case .command(let c): return c.bytes } }
    }

    static func utf(_ s: String) -> Int { 2 + s.utf16.count }

    /// The two writes that may carry a time and an offset.
    public static func timed(_ key: String?) -> Bool { key == "charge_start" || key == "clock_sync" }
    /// A control key Volt knows (never free text).
    public static func control(_ key: String?) -> Bool {
        guard let key else { return false }
        if key == "clock_sync" || key == OwnerRelease.KEY { return true }
        guard JavaRegex.matches(key, "[a-z][a-z0-9_]{0,39}") else { return false }
        return ScooterCommands.known(key)
    }
    /// Whether a value may be logged for this control: never the PIN, a time or the clock.
    public static func valued(_ key: String?) -> Bool {
        guard let key, control(key), key != "clock_sync", key != OwnerRelease.KEY, let f = ScooterCommands.feature(key) else { return false }
        return !f.sensitive && f.type != .time && f.type != .pin
    }

    // ---- The outcome rules the connection applies

    /// The scooter's reply to the write: status 0 is an ACK, anything else a rejection with that code.
    public static func reply(_ status: Int) -> Outcome { status == 0 ? .ACK : .REJECTED }
    /// The confirmation window closed: no ACK is a timeout; an ACK whose readable field last showed another value is that
    /// value; an ACK with no conclusive readback is unconfirmed.
    public static func expired(ack: Bool, readable: Bool, lastRead: Int?, target: Int) -> Outcome {
        !ack ? .TIMEOUT : readable && lastRead != nil && lastRead != target ? .READBACK_OTHER : .UNCONFIRMED
    }
    /// The connection closed with the change still pending.
    public static func closed(sent: Bool, ack: Bool) -> Outcome { !sent ? .CANCELLED : ack ? .UNCONFIRMED : .INTERRUPTED }
    public static func sentTime(_ sent: Bool, _ time: Int64?) -> Int64? { sent ? time : nil }
    public static func sentOffset(_ sent: Bool, _ offset: Int?) -> Int? { sent ? offset : nil }
    /// The loggable form of a value: nil for controls that never carry one.
    public static func loggable(_ key: String, _ value: Int) -> Int? { valued(key) && value >= 0 && value <= 65535 ? value : nil }

    // One writer per path, as ConnectionEventLog.
    private static let openLock = NSLock()
    private static var opened: [String: CommandLog] = [:]
    public static func open(_ file: URL) -> CommandLog {
        let path = file.standardizedFileURL.resolvingSymlinksInPath().path
        openLock.lock(); defer { openLock.unlock() }
        if let existing = opened[path] { return existing }
        let created = CommandLog(URL(fileURLWithPath: path), MAX_RECORDS, MAX_FILE_BYTES)
        opened[path] = created
        return created
    }
    /// Tests only: smaller caps, outside the shared writers.
    static func openForTest(_ file: URL, maxRecords: Int, maxBytes: Int) -> CommandLog { CommandLog(file, maxRecords, maxBytes) }

    private let file: URL
    private let maxRecords: Int, maxBytes: Int
    private let lock = NSLock()
    private var records: [Record] = []
    private var bytes = HEADER_BYTES + CRC_BYTES
    private let worker = DispatchQueue(label: "command-diagnostics", qos: .utility)
    private var isLoaded = false, scheduled = true, healthy = true
    private var revision: Int64 = 0

    private init(_ file: URL, _ maxRecords: Int, _ maxBytes: Int) {
        self.file = file; self.maxRecords = maxRecords; self.maxBytes = maxBytes
        worker.async { [self] in
            var saved: [Record] = []
            do { saved = try Self.read(file, maxRecords, maxBytes) } catch { lock.lock(); healthy = false; lock.unlock() }
            lock.lock()
            let pending = records
            records.removeAll(); bytes = Self.HEADER_BYTES + Self.CRC_BYTES
            for r in saved { append(r) }
            for r in pending { append(r) }
            isLoaded = true
            lock.unlock()
            drain()
        }
    }

    /// Cheap on the caller's thread: an in-memory append; the file is written on the worker.
    public func record(_ record: Record) {
        lock.lock()
        append(record); revision += 1
        let start = !scheduled
        if start { scheduled = true }
        lock.unlock()
        if start { worker.async { [self] in drain() } }
    }
    public func record(_ session: Session) { record(.session(session)) }
    public func record(_ command: Command) { record(.command(command)) }

    /// Oldest first out, by count and by encoded size.
    private func append(_ record: Record) {
        records.append(record); bytes += record.bytes
        while records.count > maxRecords || bytes > maxBytes && records.count > 1 { bytes -= records.removeFirst().bytes }
    }

    public func snapshot() -> [Record] { lock.lock(); defer { lock.unlock() }; return records }
    public var loaded: Bool { lock.lock(); defer { lock.unlock() }; return isLoaded }
    public var storageHealthy: Bool { lock.lock(); defer { lock.unlock() }; return healthy }
    /// Waits for every write accepted so far. Never on the main thread in the app.
    public func flush() { worker.sync {} }

    private func drain() {
        while true {
            lock.lock(); let copy = records, captured = revision; lock.unlock()
            var written = true
            do { try Self.write(file, copy, maxBytes) } catch { written = false }
            lock.lock()
            healthy = written
            if revision == captured { scheduled = false; lock.unlock(); return }
            lock.unlock()
        }
    }

    static func encode(_ records: [Record], _ maxBytes: Int) throws -> [UInt8] {
        var out = JavaDataOutput()
        out.int(MAGIC); out.int(VERSION); out.int(Int32(records.count))
        for record in records {
            out.long(record.wallMs)
            switch record {
            case .session(let s):
                out.byte(Int(UInt8(ascii: "S"))); try out.utf(s.appVersion); try out.utf(s.modelId); try out.utf(s.layer.rawValue)
                try out.utf(s.meter); try out.utf(s.controller); out.bool(s.simulated)
            case .command(let c):
                out.byte(Int(UInt8(ascii: "C"))); try out.utf(c.kind.rawValue); try out.utf(c.origin?.rawValue ?? ""); try out.utf(c.key)
                out.int(Int32(c.value ?? -1)); try out.utf(c.outcome.rawValue); out.int(Int32(c.code))
                try out.utf(c.reason?.rawValue ?? ""); out.int(Int32(c.read ?? -1)); out.long(c.elapsedMs)
                out.long(c.time ?? -1); out.int(c.offset.map { Int32($0) } ?? Int32.min)
            }
        }
        guard out.bytes.count + CRC_BYTES <= maxBytes else { throw DiagnosticsFileError.tooLarge }
        out.long(Int64(ChargeGzip.crc32(out.bytes)))
        return out.bytes
    }

    static func write(_ file: URL, _ records: [Record], _ maxBytes: Int) throws {
        let bytes = try encode(records, maxBytes)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: file, options: .atomic)
    }

    static func decode(_ bytes: [UInt8], _ maxRecords: Int, _ maxBytes: Int) throws -> [Record] {
        guard bytes.count <= maxBytes, bytes.count >= HEADER_BYTES + CRC_BYTES else { throw DiagnosticsFileError.damaged }
        let body = Array(bytes[0..<bytes.count - CRC_BYTES])
        var check = JavaDataInput(Array(bytes[(bytes.count - CRC_BYTES)...]))
        guard try check.long() == Int64(ChargeGzip.crc32(body)) else { throw DiagnosticsFileError.damaged }
        var input = JavaDataInput(body)
        guard try input.int() == MAGIC else { throw DiagnosticsFileError.damaged }
        let version = try input.int()
        guard version == VERSION || version == VERSION_2 || version == VERSION_1 else { throw DiagnosticsFileError.damaged }
        let count = Int(try input.int())
        guard count >= 0, count <= maxRecords else { throw DiagnosticsFileError.damaged }
        var records: [Record] = []
        for _ in 0..<count {
            let wall = try input.long()
            let type = UInt8(bitPattern: try input.byte())
            if type == UInt8(ascii: "S") {
                let app = try input.utf(), model = try input.utf()
                guard let layer = ModelLayer(rawValue: try input.utf()) else { throw DiagnosticsFileError.damaged }
                guard let s = Session(wallMs: wall, appVersion: app, modelId: model, layer: layer, meter: try input.utf(),
                                      controller: try input.utf(), simulated: try input.bool()) else { throw DiagnosticsFileError.damaged }
                records.append(.session(s))
            } else if type == UInt8(ascii: "C") {
                guard let kind = Kind(rawValue: try input.utf()) else { throw DiagnosticsFileError.damaged }
                let origin = try input.utf(), key = try input.utf()
                let value = Int(try input.int())
                guard let outcome = Outcome(rawValue: try input.utf()) else { throw DiagnosticsFileError.damaged }
                let code = Int(try input.int())
                let reason = try input.utf()
                let read = Int(try input.int())
                let elapsed = try input.long()
                var time: Int64 = version == VERSION_1 ? -1 : try input.long()
                var offset: Int32 = version == VERSION_1 ? Int32.min : try input.int()
                // Version 2 logged a clock sync's UTC seconds, not the wire value: unknown rather than a second meaning.
                if version == VERSION_2 && key == "clock_sync" { time = -1; offset = Int32.min }
                let o: MutationGate.Origin? = origin.isEmpty ? nil : MutationGate.Origin(rawValue: origin)
                let r: CapabilityResolver.Reason? = reason.isEmpty ? nil : CapabilityResolver.Reason(rawValue: reason)
                guard origin.isEmpty || o != nil, reason.isEmpty || r != nil,
                      let c = Command(wallMs: wall, kind: kind, origin: o, key: key, value: value < 0 ? nil : value, outcome: outcome, code: code,
                                      reason: r, read: read < 0 ? nil : read, elapsedMs: elapsed, time: time < 0 ? nil : time,
                                      offset: offset == Int32.min ? nil : Int(offset))
                else { throw DiagnosticsFileError.damaged }
                records.append(.command(c))
            } else { throw DiagnosticsFileError.damaged }
        }
        guard input.atEnd else { throw DiagnosticsFileError.damaged }
        return records
    }

    static func read(_ file: URL, _ maxRecords: Int, _ maxBytes: Int) throws -> [Record] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size <= maxBytes else { throw DiagnosticsFileError.damaged }
        return try decode(Array(try Data(contentsOf: file)), maxRecords, maxBytes)
    }
}
