// ConnectionEventLog.java: the always-on connection journal, device-local, deliberately unable to accept identities or
// protocol payloads (enums and numbers only). The last 200 records, in Android's file layout (DataOutputStream, CRC32),
// written off the caller's thread.
import Foundation

public final class ConnectionEventLog: @unchecked Sendable {
    public static let MAX_RECORDS = 200
    public static let MAX_FILE_BYTES = 128 * 1024
    static let MAGIC: Int32 = 0x56434c47, VERSION: Int32 = 1
    /// The iPhone's file (Android: files/connection-events.bin): Application Support/diagnostics/.
    public static let FILE_NAME = "connection-events.bin"

    public enum Phase: String, CaseIterable, Sendable { case DISCONNECTED, SCANNING, CONNECTING, AUTHENTICATING, READY, WAITING }
    public enum Reason: String, CaseIterable, Sendable {
        case CONNECT_ATTEMPT, AUTHENTICATED_READY, NATIVE_DISCONNECT, ADAPTER_OFF,
             EXPLICIT_DISCONNECT, BACKGROUND_PAUSE, WRITE_FAILED, WRITE_TIMEOUT,
             READ_TIMEOUT, CONNECT_TIMEOUT, CONNECT_FAILED, NOTIFICATION_FAILED,
             SERVICE_DISCOVERY_FAILED, AUTHENTICATION_FAILED, IDENTITY_REJECTED,
             UNSUPPORTED_RESPONSE, COMMAND_CONFIRMATION_TIMEOUT, SERVICE_CLOSED,
             CHARGE_STARTED, CHARGE_RECOVERY_STARTED, CHARGE_RECOVERY_RESUMED,
             CHARGE_RECOVERY_TIMEOUT, CHARGE_STOPPED, CHARGE_WRONG_SCOOTER,
             CHARGE_RECOVERY_CANCELLED,
             /// Keep the scooter on while charging: raised to 24 h, put back, left to the rider, a failed put-back, given up.
             KEEP_ON_RAISED, KEEP_ON_RESTORED, KEEP_ON_KEPT_RIDER, KEEP_ON_RESTORE_FAILED, KEEP_ON_GAVE_UP
    }

    public struct Record: Equatable, Sendable {
        public let wallMs: Int64, elapsedMs: Int64, statusAgeMs: Int64, frameAgeMs: Int64
        public let reason: Reason
        public let phase: Phase
        /// A native status/reason number, or -1 when unavailable.
        public let statusCode: Int
        public let visible: Bool, recording: Bool

        /// nil where Java throws IllegalArgumentException ("Invalid connection event").
        public init?(wallMs: Int64, elapsedMs: Int64, reason: Reason, statusCode: Int, visible: Bool, recording: Bool,
                     phase: Phase, statusAgeMs: Int64, frameAgeMs: Int64) {
            guard wallMs >= 0, elapsedMs >= 0, statusAgeMs >= -1, frameAgeMs >= -1 else { return nil }
            self.wallMs = wallMs; self.elapsedMs = elapsedMs; self.reason = reason; self.statusCode = statusCode
            self.visible = visible; self.recording = recording; self.phase = phase
            self.statusAgeMs = statusAgeMs; self.frameAgeMs = frameAgeMs
        }
    }

    /// Charge bookkeeping, not connection changes.
    static let CHARGE_EVENTS: Set<Reason> = [.CHARGE_STARTED, .CHARGE_RECOVERY_STARTED, .CHARGE_RECOVERY_RESUMED, .CHARGE_RECOVERY_TIMEOUT,
                                             .CHARGE_STOPPED, .CHARGE_WRONG_SCOOTER, .CHARGE_RECOVERY_CANCELLED, .KEEP_ON_RAISED,
                                             .KEEP_ON_RESTORED, .KEEP_ON_KEPT_RIDER, .KEEP_ON_RESTORE_FAILED, .KEEP_ON_GAVE_UP]

    /// True when the latest transport event is the phone's Bluetooth switching off, apart from charge events and the
    /// reconnect attempts after it.
    public static func adapterOffLast(_ records: [Record]?) -> Bool {
        guard let records else { return false }
        for r in records.reversed() {
            if CHARGE_EVENTS.contains(r.reason) || r.reason == .CONNECT_ATTEMPT { continue }
            return r.reason == .ADAPTER_OFF
        }
        return false
    }

    /// The native disconnect code of the first loss at or after `sinceElapsedMs` (the last frame heard), or -1 when that
    /// loss was something else or a reconnect attempt came first. Records are in the order they happened.
    public static func firstLossCode(_ records: [Record]?, _ sinceElapsedMs: Int64) -> Int {
        guard let records, sinceElapsedMs > 0 else { return -1 }
        for r in records {
            if r.elapsedMs < sinceElapsedMs || CHARGE_EVENTS.contains(r.reason) { continue }
            if r.reason == .CONNECT_ATTEMPT || r.reason == .AUTHENTICATED_READY { return -1 }
            return r.reason == .NATIVE_DISCONNECT ? r.statusCode : -1
        }
        return -1
    }

    // One writer per path in the process, so an old model's pending writes never replace a newer one's journal.
    private static let openLock = NSLock()
    private static var opened: [String: ConnectionEventLog] = [:]
    public static func open(_ file: URL) -> ConnectionEventLog {
        let path = file.standardizedFileURL.resolvingSymlinksInPath().path
        openLock.lock(); defer { openLock.unlock() }
        if let existing = opened[path] { return existing }
        let created = ConnectionEventLog(URL(fileURLWithPath: path))
        opened[path] = created
        return created
    }

    private let file: URL
    private let lock = NSLock()
    private var records: [Record] = []
    private let worker = DispatchQueue(label: "connection-diagnostics", qos: .utility)
    private var isLoaded = false, scheduled = true, healthy = true
    private var revision: Int64 = 0

    private init(_ file: URL) {
        self.file = file
        worker.async { [self] in
            var saved: [Record] = []
            do { saved = try Self.read(file) } catch { lock.lock(); healthy = false; lock.unlock() }
            lock.lock()
            let pending = records
            records.removeAll()
            for r in saved { append(r) }
            for r in pending { append(r) }
            isLoaded = true
            lock.unlock()
            drain()
        }
    }

    public func record(_ record: Record) {
        lock.lock()
        append(record); revision += 1
        let start = !scheduled
        if start { scheduled = true }
        lock.unlock()
        if start { worker.async { [self] in drain() } }
    }

    private func append(_ record: Record) {
        records.append(record)
        if records.count > Self.MAX_RECORDS { records.removeFirst(records.count - Self.MAX_RECORDS) }
    }

    /// A nonblocking copy; loaded tells a still-loading earlier journal apart.
    public func snapshot() -> [Record] { lock.lock(); defer { lock.unlock() }; return records }
    public var loaded: Bool { lock.lock(); defer { lock.unlock() }; return isLoaded }
    public var storageHealthy: Bool { lock.lock(); defer { lock.unlock() }; return healthy }
    /// Waits for every write accepted so far (tests, and a backup). Never on the main thread in the app.
    public func flush() { worker.sync {} }

    private func drain() {
        while true {
            lock.lock(); let copy = records, captured = revision; lock.unlock()
            var written = true
            do { try Self.write(file, copy) } catch { written = false }
            lock.lock()
            healthy = written
            if revision == captured { scheduled = false; lock.unlock(); return }
            lock.unlock()
        }
    }

    static func encode(_ records: [Record]) throws -> [UInt8] {
        var out = JavaDataOutput()
        out.int(MAGIC); out.int(VERSION); out.int(Int32(records.count))
        for r in records {
            out.long(r.wallMs); out.long(r.elapsedMs)
            try out.utf(r.reason.rawValue); out.int(Int32(truncatingIfNeeded: r.statusCode))
            out.byte((r.visible ? 1 : 0) | (r.recording ? 2 : 0))
            try out.utf(r.phase.rawValue)
            out.long(r.statusAgeMs); out.long(r.frameAgeMs)
        }
        guard out.bytes.count + 8 <= MAX_FILE_BYTES else { throw DiagnosticsFileError.tooLarge }
        out.long(Int64(ChargeGzip.crc32(out.bytes)))
        return out.bytes
    }

    static func write(_ file: URL, _ records: [Record]) throws {
        let bytes = try encode(records)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: file, options: .atomic)
    }

    static func decode(_ bytes: [UInt8]) throws -> [Record] {
        guard bytes.count <= MAX_FILE_BYTES else { throw DiagnosticsFileError.damaged }
        guard bytes.count >= 20 else { throw DiagnosticsFileError.damaged }
        let body = Array(bytes[0..<bytes.count - 8])
        var check = JavaDataInput(Array(bytes[(bytes.count - 8)...]))
        guard try check.long() == Int64(ChargeGzip.crc32(body)) else { throw DiagnosticsFileError.damaged }
        var input = JavaDataInput(body)
        guard try input.int() == MAGIC, try input.int() == VERSION else { throw DiagnosticsFileError.damaged }
        let count = Int(try input.int())
        guard count >= 0, count <= MAX_RECORDS else { throw DiagnosticsFileError.damaged }
        var records: [Record] = []
        for _ in 0..<count {
            let wall = try input.long(), elapsed = try input.long()
            guard let reason = Reason(rawValue: try input.utf()) else { throw DiagnosticsFileError.damaged }
            let status = Int(try input.int())
            let flags = Int(UInt8(bitPattern: try input.byte()))
            guard flags <= 3 else { throw DiagnosticsFileError.damaged }
            guard let phase = Phase(rawValue: try input.utf()) else { throw DiagnosticsFileError.damaged }
            guard let r = Record(wallMs: wall, elapsedMs: elapsed, reason: reason, statusCode: status, visible: flags & 1 != 0,
                                 recording: flags & 2 != 0, phase: phase, statusAgeMs: try input.long(), frameAgeMs: try input.long())
            else { throw DiagnosticsFileError.damaged }
            records.append(r)
        }
        guard input.atEnd else { throw DiagnosticsFileError.damaged }
        return records
    }

    static func read(_ file: URL) throws -> [Record] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size <= MAX_FILE_BYTES else { throw DiagnosticsFileError.damaged }
        return try decode(Array(try Data(contentsOf: file)))
    }
}

/// A diagnostics journal that can't be written or read back as it was written.
enum DiagnosticsFileError: Error { case tooLarge, damaged }
