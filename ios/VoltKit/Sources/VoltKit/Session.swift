// A transport-free scooter session: the owner check, the read bundle and the status poll, as Volt's
// BleController runs them (authenticate(), incoming(), refresh(), pollTick()), with no Bluetooth in it. The real
// CoreBluetooth transport (VoltBLE) and the simulated scooter (SimulatedScooter) both sit behind ScooterLink.
//
// Phase 0 sessions only read: the only frames they can send are OutboundFrame's (the owner check, its challenge
// reply and read requests). The poll is driven by the scooter's replies as well as by the scheduler, because iOS
// suspends timers in the background and wakes the app only when the scooter sends something.

import Foundation

/// The scooter's command and status characteristics, as a transport presents them to a session.
public protocol ScooterLink: AnyObject {
    /// Writes one frame to the command characteristic. The transport answers with Session.linkWriteFinished.
    func write(_ frame: OutboundFrame)
    /// Ends the link. The session sends nothing after this.
    func close()
}

/// Time and deferred work for a session: a monotonic clock in milliseconds, and work to run on the session's queue.
public protocol SessionScheduler: AnyObject {
    var nowMs: Int64 { get }
    func after(_ delayMs: Int64, _ work: @escaping () -> Void)
}

public enum SessionFailure: Equatable, Sendable {
    /// The scooter refused this owner key (its status code).
    case ownerRejected(Int)
    /// The owner check didn't complete (the challenge reply was refused, or too many rounds).
    case ownerCheckFailed(Int?)
    /// The scooter's serial isn't one Volt recognises.
    case unrecognisedScooter
    /// The scooter's serial isn't the one this session expected.
    case notExpectedScooter
    /// The scooter answered with an encrypted frame, which Volt doesn't support.
    case unsupportedFirmware
    case writeFailed
    case writeTimedOut
    /// Nothing heard from the scooter, or no status read answered, for Session.silenceLimitMs.
    case signalLost
    case linkLost
}

public enum SessionState: Equatable, Sendable {
    case idle
    /// Notifications are on; the owner check is under way.
    case checkingOwner
    /// The owner check passed; waiting for the scooter's serial and first status read.
    case opening
    /// Serial and status read: readings are flowing.
    case ready
    case failed(SessionFailure)
    case closed

    public var isTerminal: Bool {
        if case .failed = self { return true }
        return self == .closed
    }
}

public protocol SessionDelegate: AnyObject {
    func sessionStateChanged(_ session: Session)
    func sessionReadingsChanged(_ session: Session)
    /// One line for a log. Never carries the owner key or a frame's bytes.
    func sessionEvent(_ session: Session, _ text: String)
}

public extension SessionDelegate {
    func sessionReadingsChanged(_ session: Session) {}
    func sessionEvent(_ session: Session, _ text: String) {}
}

public final class Session {
    /// Volt always offers its key at index 1 (BleController.authenticate).
    public static let keyIndex = 1
    public static let maxOwnerCheckRounds = 3
    public static let pollIntervalMs: Int64 = 2000
    public static let reauthDelayMs: Int64 = 150
    public static let writeGapMs: Int64 = 80
    public static let writeTimeoutMs: Int64 = 3500
    /// StatusCadence.SILENCE_FAST_MS: the in-sight limit for the last frame and for the last status read.
    public static let silenceLimitMs: Int64 = 12_000

    public weak var delegate: SessionDelegate?
    public let telemetry = Telemetry()
    public private(set) var state: SessionState = .idle
    /// The scooter's serial, once read after the owner check.
    public private(set) var serial: String?
    public private(set) var identity: DeviceIdentity
    /// How the owner check went: "aes", "aes_extended", "xor", "challenge_free" (CompatibilityReport.authVariant's
    /// words), "" before.
    public private(set) var ownerCheckVariant = ""

    private let owner: OwnerIdentity
    private let role: OwnerRole
    private let expectedSerial: String?
    private let link: ScooterLink
    private let scheduler: SessionScheduler
    private var decoder = FrameDecoder()
    private var policy: ReadPolicy?
    private var generation = 0
    private var authenticated = false, challengePending = false
    private var ownerCheckRounds = 0
    private var queue: [OutboundFrame] = []
    private var writing = false
    private var writeOperation = 0
    private var statusSeen = false
    private var pendingSerial: Frame?, pendingStatus: Frame?
    private var lastFrameMs: Int64 = 0, lastPollMs: Int64 = 0, lastBatteryMs: Int64 = -1
    /// When the last status read (BleController.statusRead) arrived; 0 before the first.
    private var lastStatusMs: Int64 = 0
    private var pollToken = 0

    /// - Parameters:
    ///   - expectedSerial: the saved scooter's serial; a different scooter fails the session after the owner check.
    ///   - advertisedPid: the Model ID from this scooter's advertisement, if one was seen (AdvertisedIdentity).
    public init(owner: OwnerIdentity, role: OwnerRole = .owner, expectedSerial: String? = nil, advertisedPid: String? = nil,
                link: ScooterLink, scheduler: SessionScheduler) {
        self.owner = owner
        self.role = role
        self.expectedSerial = expectedSerial
        self.identity = DeviceIdentity(serial: nil, advertisedPid: advertisedPid)
        self.link = link
        self.scheduler = scheduler
    }

    // MARK: transport events

    /// The link is up and status notifications are on: start the owner check.
    public func linkReady() {
        guard state == .idle else { return }
        lastFrameMs = scheduler.nowMs
        authenticate()
    }

    public func linkReceived(_ bytes: [UInt8]) {
        guard !state.isTerminal else { return }
        let invalid = decoder.invalidFrames
        let frames = decoder.feed(bytes)
        if decoder.invalidFrames > invalid { event("Ignored a scooter reply that failed its checks") }
        for frame in frames {
            guard !state.isTerminal else { return }
            handle(frame)
        }
    }

    public func linkWriteFinished(success: Bool) {
        guard !state.isTerminal, writing else { return }
        writing = false
        writeOperation += 1
        if !success { fail(.writeFailed); return }
        let session = generation
        scheduler.after(Session.writeGapMs) { [weak self] in
            guard let self, self.generation == session else { return }
            self.pump()
        }
    }

    public func linkLost() {
        guard !state.isTerminal else { return }
        fail(.linkLost, closeLink: false)
    }

    /// Ends the session and the link.
    public func close() {
        guard !state.isTerminal else { return }
        generation += 1
        queue.removeAll()
        setState(.closed)
        link.close()
    }

    // MARK: the owner check

    private func authenticate() {
        ownerCheckRounds += 1
        guard ownerCheckRounds <= Session.maxOwnerCheckRounds else { fail(.ownerCheckFailed(nil)); return }
        authenticated = false
        challengePending = false
        setState(.checkingOwner)
        send(.ownerCheck(owner, role: role))
    }

    private func handle(_ f: Frame) {
        lastFrameMs = scheduler.nowMs
        if f.flag != 0 { fail(.unsupportedFirmware); return }
        if f.cmd == Opcode.auth {
            if f.error != 0 { fail(.ownerRejected(f.error)); return }
            if f.data.count > 1 {
                ownerCheckVariant = Session.ownerCheckVariant(dataLength: f.data.count, methodByte: Int(f.data[1]))
                do {
                    let reply = try OutboundFrame.challengeReply(to: f)
                    challengePending = true
                    send(reply)
                } catch {
                    fail(.ownerCheckFailed(nil))
                }
            } else if !authenticated {
                authenticated = true
                challengePending = false
                if ownerCheckVariant.isEmpty { ownerCheckVariant = "challenge_free" }
                event("Owner check passed")
                setState(.opening)
                _ = currentPolicy()
                send(.read(.serial))
                send(.read(.vehicle))
                for command in currentPolicy().afterAuth() { send(.read(command)) }
                lastPollMs = scheduler.nowMs
                schedulePoll()
            }
            return
        }
        if f.cmd == Opcode.challengeReply && challengePending {
            if f.error != 0 { fail(.ownerCheckFailed(f.error)); return }
            let session = generation
            scheduler.after(Session.reauthDelayMs) { [weak self] in
                guard let self, self.generation == session, !self.state.isTerminal else { return }
                self.authenticate()
            }
            return
        }
        guard authenticated else { return }
        policy?.responded(cmd: f.cmd, status: f.error, dataLength: f.data.count - 1, nowMs: scheduler.nowMs)
        if f.cmd == 0x74 && f.error == 0 && f.data.count >= 2 {
            // As Java: US-ASCII, NULs removed, then String.trim() (every character up to U+0020 off both ends).
            var bytes = Array(f.data[1..<min(18, f.data.count)].filter { $0 != 0 })
            while let first = bytes.first, first <= 0x20 { bytes.removeFirst() }
            while let last = bytes.last, last <= 0x20 { bytes.removeLast() }
            let received = String(decoding: bytes, as: UTF8.self)
            guard bytes.allSatisfy({ $0 < 0x80 }), DeviceIdentity.validSerial(received) else { fail(.unrecognisedScooter); return }
            if let expectedSerial, !expectedSerial.isEmpty, expectedSerial != received { fail(.notExpectedScooter); return }
            if serial != received {
                serial = received
                identity = DeviceIdentity(serial: received, advertisedPid: identity.advertisedPid, transport: identity.transport)
                _ = currentPolicy()
            }
            if state != .ready { pendingSerial = f }
        }
        if statusRead(f) {
            statusSeen = true
            lastStatusMs = scheduler.nowMs
            if state != .ready { pendingStatus = f }
        }
        if state != .ready {
            if serial != nil && statusSeen {
                setState(.ready)
                for pending in [pendingSerial, pendingStatus].compactMap({ $0 }) { feed(pending) }
                pendingSerial = nil
                pendingStatus = nil
                delegate?.sessionReadingsChanged(self)
                // As BleController.remember() → refresh(true): other early replies were discarded, so ask again for
                // the model-appropriate bundle now that this scooter is accepted.
                for command in currentPolicy().afterAuth() { send(.read(command)) }
            }
            return
        }
        feed(f)
        delegate?.sessionReadingsChanged(self)
        // Driven by replies too: a status reply that arrives after the interval brings the next poll forward.
        if f.cmd == 0x70 && scheduler.nowMs - lastPollMs >= Session.pollIntervalMs { pollTick() }
    }

    private func feed(_ f: Frame) {
        // Never the PIN (0x7A) or PIN setting (0x63) replies; Telemetry keeps only reading opcodes anyway.
        if f.cmd == 0x7a || f.cmd == 0x63 { return }
        telemetry.accept(cmd: f.cmd, dataWithStatus: f.data, elapsedMs: scheduler.nowMs)
    }

    /// CompatibilityReport.authVariant: the owner check's form from its reply's data length and method byte.
    public static func ownerCheckVariant(dataLength: Int, methodByte: Int) -> String {
        if dataLength <= 1 { return "challenge_free" }
        if dataLength > 17 { return methodByte == 0 ? "xor" : "aes_extended" }
        return "aes"
    }

    /// BleController.statusRead: a successful 0x70 with a lock byte of 0 or 1, at least 14 bytes on a UT5 MAX.
    private func statusRead(_ f: Frame) -> Bool {
        f.cmd == 0x70 && f.error == 0 && f.data.count >= 4 && f.data[3] <= 1
            && (f.data.count >= 14 || ModelRegistry.resolve(identity).layer != .ut5Max)
    }

    private func currentPolicy() -> ReadPolicy {
        let layer = ModelRegistry.resolve(identity).layer
        if let policy {
            policy.layer(layer, identified: identity.identified)
            return policy
        }
        let made = identity.identified ? ReadPolicy.forLayer(layer) : ReadPolicy.legacy()
        policy = made
        return made
    }

    // MARK: the poll

    private func schedulePoll() {
        pollToken += 1
        let token = pollToken, session = generation
        scheduler.after(Session.pollIntervalMs) { [weak self] in
            guard let self, self.generation == session, self.pollToken == token else { return }
            self.pollTick()
        }
    }

    private func pollTick() {
        guard authenticated, !state.isTerminal else { return }
        let now = scheduler.nowMs
        // As BleController.silentLink: no frame at all, or no status read, for the limit. Pushes alone don't keep a
        // stale status looking live.
        if now - lastFrameMs > Session.silenceLimitMs || (lastStatusMs > 0 && now - lastStatusMs > Session.silenceLimitMs) {
            fail(.signalLost); return
        }
        let policy = currentPolicy()
        policy.tick(nowMs: now)
        send(.read(.vehicle))
        if lastBatteryMs < 0 || now - lastBatteryMs >= Session.pollIntervalMs {
            for command in policy.periodicBattery() { send(.read(command)) }
            lastBatteryMs = now
        }
        lastPollMs = now
        schedulePoll()
    }

    // MARK: writes, one at a time

    private func send(_ frame: OutboundFrame) {
        guard !state.isTerminal else { return }
        if case .read = frame.kind, queue.contains(frame) { return }
        queue.append(frame)
        pump()
    }

    private func pump() {
        guard !state.isTerminal, !writing, !queue.isEmpty else { return }
        let frame = queue.removeFirst()
        if case .read(let command) = frame.kind { policy?.requested(command, nowMs: scheduler.nowMs) }
        writing = true
        writeOperation += 1
        let operation = writeOperation, session = generation
        scheduler.after(Session.writeTimeoutMs) { [weak self] in
            guard let self, self.generation == session, self.writing, self.writeOperation == operation else { return }
            self.fail(.writeTimedOut)
        }
        link.write(frame)
    }

    // MARK: state

    private func fail(_ failure: SessionFailure, closeLink: Bool = true) {
        guard !state.isTerminal else { return }
        generation += 1
        queue.removeAll()
        writing = false
        setState(.failed(failure))
        if closeLink { link.close() }
    }

    private func setState(_ next: SessionState) {
        guard next != state else { return }
        state = next
        delegate?.sessionStateChanged(self)
    }

    private func event(_ text: String) { delegate?.sessionEvent(self, text) }
}

/// A scheduler driven by hand, for tests and the simulated scooter.
public final class ManualScheduler: SessionScheduler {
    private var tasks: [(at: Int64, order: Int, work: () -> Void)] = []
    private var counter = 0
    public private(set) var nowMs: Int64

    public init(startMs: Int64 = 1_000) { nowMs = startMs }

    public func after(_ delayMs: Int64, _ work: @escaping () -> Void) {
        counter += 1
        tasks.append((nowMs + max(0, delayMs), counter, work))
    }

    /// Runs every task due up to now + ms, in time order, advancing the clock as it goes.
    public func advance(_ ms: Int64) {
        let end = nowMs + ms
        while let next = tasks.filter({ $0.at <= end }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) {
            tasks.removeAll { $0.order == next.order }
            nowMs = max(nowMs, next.at)
            next.work()
        }
        nowMs = end
    }
}
