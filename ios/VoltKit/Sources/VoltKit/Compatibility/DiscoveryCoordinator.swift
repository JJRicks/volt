// One bounded, read-only compatibility check, ported from Volt's src/com/jjricks/volt/DiscoveryCoordinator.java. It asks
// for a fixed list of known read opcodes, one at a time, and records how each was answered; it also notes which
// unsolicited reports (0x90/0x91/0x92) arrived. It can never produce a write, a PIN read (0x7A) or an owner-check frame:
// the only opcodes it returns come from ORDER. Pure; times are awake-clock milliseconds supplied by the caller.

public final class DiscoveryCoordinator {
    /// EMPTY_REPLY: status 0 with no data, an acknowledgement that is not proof the read is supported.
    public enum Outcome: String, Sendable { case PENDING, READ_SUPPORTED, REJECTED, NO_RESPONSE, MALFORMED, EMPTY_REPLY, INTERRUPTED }
    /// Every opcode a check may send, in order. Nothing else is reachable.
    public static let ORDER = [0x74, 0x70, 0x73, 0x72, 0x76, 0x7b, 0x71, 0x75, 0x79]
    public static let PASSIVE = [0x90, 0x91, 0x92]
    public static let SPACING_MS: Int64 = 300, ATTEMPT_TIMEOUT_MS: Int64 = 2500, PASSIVE_WINDOW_MS: Int64 = 10_000, HARD_CAP_MS: Int64 = 30_000

    public final class Read: CustomStringConvertible {
        public let cmd: Int
        let cls: ReadPolicy.Cls
        public internal(set) var attempts = 0, status = -1, length = -1
        public internal(set) var firstMs: Int64 = -1
        public internal(set) var late = false
        public internal(set) var outcome = Outcome.PENDING
        fileprivate var requestedMs: Int64 = -1
        init(_ cmd: Int, _ cls: ReadPolicy.Cls) { self.cmd = cmd; self.cls = cls }
        public var resolved: Bool { outcome != .PENDING }
        public var description: String { "0x" + String(cmd, radix: 16, uppercase: true) + " \(cls) \(outcome.rawValue)" }
    }

    public let startMs: Int64
    /// The UT5 MAX's settings read carries its full layout; other models may stop after the lock byte.
    private let fullStatus: Bool
    public let reads: [Read]
    /// 0x90/0x91/0x92 seen + length; absence is not evidence of no support (they may only arrive while riding).
    public let passive: [Read]
    private var outstanding: Read?
    private var lastRequestMs = Int64.min / 2
    private var queued = false, stopped = false, ended = false

    public init(startMs: Int64, fullStatus: Bool = true) {
        self.startMs = startMs
        self.fullStatus = fullStatus
        reads = DiscoveryCoordinator.ORDER.map { Read($0, ReadPolicy.cls($0)!) }
        passive = DiscoveryCoordinator.PASSIVE.map { Read($0, .passive) }
    }

    static func maxAttempts(_ cls: ReadPolicy.Cls) -> Int { cls == .core ? 3 : cls == .optional ? 2 : 1 }
    /// Shortest OEM data length (after the status byte) Volt can use; a shorter success is MALFORMED. The N65i's settings
    /// read is ten bytes.
    func minimumLength(_ cmd: Int) -> Int { cmd == 0x70 ? (fullStatus ? 13 : 3) : cmd == 0x74 ? 17 : 0 }

    /// Reserves the next read for the transport queue, or nil. Queue time is not an attempt: the caller must call
    /// transmitted() when the request actually leaves the queue. At most one read is reserved; attempts are at least
    /// SPACING_MS apart and time out after transmission.
    public func nextRead(_ nowMs: Int64) -> Int? {
        if finished(nowMs) { return nil }
        if let o = outstanding {
            if queued { return nil }
            if nowMs - o.requestedMs < DiscoveryCoordinator.ATTEMPT_TIMEOUT_MS { return nil }
            if o.attempts >= DiscoveryCoordinator.maxAttempts(o.cls) { o.outcome = .NO_RESPONSE }
            outstanding = nil
        }
        if nowMs - lastRequestMs < DiscoveryCoordinator.SPACING_MS { return nil }
        for r in reads where !r.resolved && r.attempts < DiscoveryCoordinator.maxAttempts(r.cls) {
            outstanding = r
            queued = true
            return r.cmd
        }
        return nil
    }

    /// False means this queued work expired, was answered late, or was cancelled: do not send it.
    public func transmitted(_ cmd: Int, _ nowMs: Int64) -> Bool {
        guard !finished(nowMs), queued, let o = outstanding, o.cmd == cmd else { return false }
        queued = false
        o.attempts += 1
        o.requestedMs = nowMs
        lastRequestMs = nowMs
        return true
    }

    /// A notification. dataLength is the OEM length after the status byte. Matched by opcode; a reply to a read that was
    /// never requested is ignored, a duplicate is counted once, and a reply after the current attempt timed out still
    /// proves the read (late = true). A reply within a retry's own timeout is not late. A status-0 reply with no data is
    /// EMPTY_REPLY, never READ_SUPPORTED.
    public func onFrame(_ cmd: Int, _ status: Int, _ dataLength: Int, _ nowMs: Int64) {
        if let p = passive.first(where: { $0.cmd == cmd }) {
            if !p.resolved && !ended {
                p.outcome = .READ_SUPPORTED; p.status = status & 255; p.length = max(0, min(255, dataLength)); p.firstMs = nowMs
            }
            return
        }
        guard let r = reads.first(where: { $0.cmd == cmd }), r.attempts > 0, !ended else { return }
        if r.resolved && r.outcome != .NO_RESPONSE { return }
        let late = outstanding !== r || nowMs - r.requestedMs >= DiscoveryCoordinator.ATTEMPT_TIMEOUT_MS
        r.status = status & 255
        r.length = max(0, min(255, dataLength))
        r.firstMs = nowMs
        r.late = late
        r.outcome = status != 0 ? .REJECTED : dataLength <= 0 ? .EMPTY_REPLY : dataLength < minimumLength(cmd) ? .MALFORMED : .READ_SUPPORTED
        if outstanding === r { outstanding = nil; queued = false }
    }

    /// The link dropped: every unresolved read becomes INTERRUPTED and the check ends.
    public func onDisconnect(_ nowMs: Int64) { interrupt(nowMs) }
    /// Stopped by the owner (Stop, or a lock change): the same as a disconnect.
    public func interrupt(_ nowMs: Int64) {
        if ended { return }
        for r in reads where !r.resolved { r.outcome = .INTERRUPTED }
        outstanding = nil
        queued = false
        stopped = true
        ended = true
    }
    /// Ended by interrupt() or onDisconnect(), not by finishing.
    public var interrupted: Bool { stopped }

    /// All reads resolved and the passive window (10 s) elapsed, or 30 s passed, or stopped.
    public func finished(_ nowMs: Int64) -> Bool {
        if ended { return true }
        let elapsed = nowMs - startMs
        if elapsed >= DiscoveryCoordinator.HARD_CAP_MS {
            // A queued read, or an in-flight attempt whose full response window did not fit, was cut short. Neither is
            // evidence that the scooter ignored a complete attempt.
            for r in reads where !r.resolved {
                r.outcome = r.attempts > 0 && nowMs - r.requestedMs >= DiscoveryCoordinator.ATTEMPT_TIMEOUT_MS ? .NO_RESPONSE : .INTERRUPTED
            }
            outstanding = nil
            queued = false
            ended = true
            return true
        }
        if let o = outstanding, !queued, nowMs - o.requestedMs >= DiscoveryCoordinator.ATTEMPT_TIMEOUT_MS,
           o.attempts >= DiscoveryCoordinator.maxAttempts(o.cls) {
            o.outcome = .NO_RESPONSE
            outstanding = nil
        }
        if reads.contains(where: { !$0.resolved }) { return false }
        if elapsed < DiscoveryCoordinator.PASSIVE_WINDOW_MS { return false }
        ended = true
        return true
    }
    /// Reads resolved so far, for progress.
    public var resolved: Int { reads.filter(\.resolved).count }
    /// The read being waited on, or nil.
    public var current: Int? { outstanding?.cmd }
}
