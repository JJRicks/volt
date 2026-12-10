// A transport-free scooter session: the owner check, the read bundle and the status poll, as Volt's
// BleController runs them (authenticate(), incoming(), refresh(), pollTick()), with no Bluetooth in it. The real
// CoreBluetooth transport (VoltBLE) and the simulated scooter (SimulatedScooter) both sit behind ScooterLink.
//
// The only frames a session can send are OutboundFrame's: the owner check, its challenge reply, read requests, and
// one admitted change at a time (change(_:to:), built by ControlWriter after MutationGate admits the model, control and
// value). Every frame passes MutationGate.mayTransmit just before it reaches the link, and a change is confirmed by
// reading the setting back, as BleController does. The poll is driven by the scooter's replies as well as by the scheduler, because iOS
// suspends timers in the background and wakes the app only when the scooter sends something.

import Foundation

/// The scooter's command and status characteristics, as a transport presents them to a session.
public protocol ScooterLink: AnyObject {
    /// Writes one frame to the command characteristic. The transport answers with Session.linkWriteFinished.
    func write(_ frame: OutboundFrame)
    /// Ends the link. The session sends nothing after this.
    func close()
    /// The rules a simulated scooter with a chosen model answers by (Developer options › Simulated model: Android's
    /// BleController.descriptor while simulating, DeviceDescriptor.simulated), or nil: a real scooter, or the UT5 MAX
    /// simulator as it always was, is judged by what it reports.
    var simulatedRules: DeviceDescriptor? { get }
}

extension ScooterLink {
    public var simulatedRules: DeviceDescriptor? { nil }
}

/// Time and deferred work for a session, and work to run on the session's queue.
///
/// Two clocks, as Android's BleController has: `nowMs` must count the time the device sleeps (Android's
/// elapsedRealtime; on Apple platforms mach_continuous_time, SessionClock.continuousMs), because it ages the evidence
/// that admits a change (the status read, a parked motion report, a warning, readings): after a sleep they must read as
/// old. `awakeMs` may stop while the device sleeps (Android's uptimeMillis): it times the scooter's own silence (the
/// watchdog, the read policy's timeouts, the switched-off verdict), so a sleeping phone never counts its sleep as the
/// scooter going quiet.
public protocol SessionScheduler: AnyObject {
    var nowMs: Int64 { get }
    var awakeMs: Int64 { get }
    func after(_ delayMs: Int64, _ work: @escaping () -> Void)
}

public extension SessionScheduler {
    /// A scheduler with one clock uses it for both.
    var awakeMs: Int64 { nowMs }
}

/// The platform clocks for a real session.
public enum SessionClock {
    #if canImport(Darwin)
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(info.denom))
    }()
    /// Milliseconds that keep counting while the device sleeps (mach_continuous_time).
    public static func continuousMs() -> Int64 { ticksToMs(mach_continuous_time()) }
    /// Milliseconds that stop while the device sleeps (mach_absolute_time). Same timebase, so never ahead of continuousMs.
    public static func awakeMs() -> Int64 { ticksToMs(mach_absolute_time()) }
    static func ticksToMs(_ ticks: UInt64) -> Int64 {
        let (high, low) = ticks.multipliedFullWidth(by: timebase.numer)
        let nanos = timebase.denom.dividingFullWidth((high: high, low: low)).quotient
        return Int64(nanos / 1_000_000)
    }
    #else
    // Linux CI only (the iPhone and Mac use the Mach clocks above): CLOCK_BOOTTIME counts suspend as
    // mach_continuous_time does, CLOCK_MONOTONIC stops as mach_absolute_time does.
    public static func continuousMs() -> Int64 { linuxMs(CLOCK_BOOTTIME) }
    public static func awakeMs() -> Int64 { linuxMs(CLOCK_MONOTONIC) }
    private static func linuxMs(_ clock: clockid_t) -> Int64 {
        var now = timespec()
        clock_gettime(clock, &now)
        return Int64(now.tv_sec) * 1_000 + Int64(now.tv_nsec) / 1_000_000
    }
    #endif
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
    /// A change was sent but not confirmed in time (BleController's COMMAND_CONFIRMATION_TIMEOUT also ends the link).
    case changeNotConfirmed
}

/// How one change ended (BleController's result tokens).
public enum ChangeOutcome: Equatable, Sendable {
    /// The scooter acknowledged it and a fresh readback shows the value.
    case confirmed(feature: String, value: Int)
    /// The clock has no readback: the acknowledgement ends it.
    case clockAccepted
    /// The scooter answered the write with an error status.
    case rejected(feature: String, status: Int)
    /// Acknowledged, but the firmware doesn't report the field, so it can't be read back.
    case acceptedUnreadable(feature: String)
    /// Not confirmed in time (the readback showed another value, or nothing came), or the session ended after it was
    /// sent. `logged` is how the command log records it (CommandLog.expired or closed: no acknowledgement is a timeout or
    /// an interruption; an acknowledged one is unconfirmed unless its readback showed another value).
    case notConfirmed(feature: String, lastRead: Int?, logged: CommandLog.Outcome = .TIMEOUT)
    /// Dropped before it was sent: the gate refused it on a re-check, or the session ended.
    case cancelled(feature: String, reason: CapabilityResolver.Reason?)
    /// Release this scooter ended: the scooter's reply (RELEASED, REJECTED), or no reply (NOT_CONFIRMED when it went out,
    /// with when; NOT_SENT when it never did). A link the scooter ended quickly after the send is the connection's to
    /// judge (OwnerRelease.afterDrop), from sentMs.
    case release(OwnerRelease.Outcome, sentMs: Int64?)
}

/// What a Security page request did (BleController's notice, or the frame it queued).
public enum SecurityRequest: Equatable, Sendable {
    /// Admitted and queued; the delegate hears how it ends.
    case sent(MutationFrame)
    /// A PIN read went out.
    case reading
    /// A PIN read went out first instead, with these words (read first, then try again). Pairing only, since 2.0.8.
    case readingFirst(String)
    /// The PIN or proximity switch's change waits for Volt's own PIN read (PinReadHold, one tap): a fresh read sends it
    /// after every check again; meanwhile it shows as pending (Session.heldChange). Nothing was sent yet.
    case held(String)
    /// Nothing was sent: Android's words for why.
    case notice(String)
    /// Nothing was sent, and Android says nothing (a read or change already out).
    case nothing
}

/// What change(_:to:) did with a request.
public enum ChangeRequest: Equatable, Sendable {
    /// Admitted and queued; the delegate hears how it ends.
    case sent(MutationFrame)
    /// The scooter already reads this value: nothing was sent.
    case alreadySet
    /// The gate refused it: the reason, and the words a row shows.
    case refused(CapabilityResolver.Reason, String)
    /// The builder refused the value.
    case invalid(String)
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
    /// A frame went out or came in (BleController's "Send 0x.. (n bytes)" and "Receive 0x.. · status s · n bytes"
    /// lines), never for the owner check's or the PIN's commands (ScooterCommands.sensitiveCommand); never its bytes.
    func sessionActivity(_ session: Session, _ text: String)
    /// A change ended (confirmed, rejected, not confirmed or cancelled).
    func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome)
    /// A change's frame is going out now (after the gate's last look): Android's `sent` hook for the charge start.
    func sessionChangeSent(_ session: Session, _ frame: MutationFrame)
    /// Words for the owner from the session (BleController.notice): a PIN read that didn't arrive, a PIN confirmed.
    func sessionNotice(_ session: Session, _ text: String)
    /// The compatibility check started, sent a read, heard a reply or ended.
    func sessionDiscoveryChanged(_ session: Session)
    /// An Experimental controls try (the guided test) moved on: prepared, approved, written, read back, answered, ended.
    func sessionTestChanged(_ session: Session)
    /// The PIN or proximity switch change that waited for its PIN read ended with nothing sent (heldChange is nil now):
    /// its read timed out or failed, its backstop ran out, a second tap cancelled it, or the Security page was left. Told
    /// after any words for it (sessionNotice), so the page drops its pending switch in the same turn and no tap lands on
    /// a held change that is gone (Android: endHeld's completion refreshes MoreScreen; #1013 F01). A closed or lost link
    /// ends it quietly: the delegate hears the session's terminal state instead.
    func sessionHeldChangeEnded(_ session: Session)
}

public extension SessionDelegate {
    func sessionReadingsChanged(_ session: Session) {}
    func sessionEvent(_ session: Session, _ text: String) {}
    func sessionActivity(_ session: Session, _ text: String) {}
    func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) {}
    func sessionChangeSent(_ session: Session, _ frame: MutationFrame) {}
    func sessionNotice(_ session: Session, _ text: String) {}
    func sessionDiscoveryChanged(_ session: Session) {}
    func sessionTestChanged(_ session: Session) {}
    func sessionHeldChangeEnded(_ session: Session) {}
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
    /// How long the battery reads wait after the last ones (ConnectionSettings.batteryReadIntervalMs: Telemetry refresh,
    /// 2 s while recording), read at every poll tick as BleController.pollTick reads poll_interval_ms. Nil: every tick.
    public var batteryReadIntervalMs: (() -> Int64)?
    /// Each status read accepted while the session still verifies (the owner and serial checks), at once, before any
    /// later status can replace it: ControlPanel keeps what each one read apart (#941 F05). Read-only: it sends nothing.
    public var statusAcceptedWhileVerifying: ((Session) -> Void)?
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
    /// What waits to go out. A compatibility check's own reads are marked: they go out only while that check still
    /// wants them (BleController's discoveryQueue), and an ordinary read never merges into one.
    private struct Queued: Equatable {
        let frame: OutboundFrame; let discovery: Bool
        /// Faster live readings' own 0x71 read (BleController's fastQueued): counted as asked only when pump() sends it.
        var fast = false
        /// Faster live power's own 0x72 read (BleController's fastPowerQueued), likewise.
        var fastPower = false
    }
    private var queue: [Queued] = []
    private var writing = false
    private var writeOperation = 0
    private var statusSeen = false
    private var pendingSerial: Frame?, pendingStatus: Frame?
    private var lastFrameMs: Int64 = 0, lastPollMs: Int64 = 0, lastBatteryMs: Int64 = -1
    /// The last frame and the last push on the clock that counts sleep (BleController's lastFrameMs and pushMs, now()):
    /// what a ride's automatic end judges them on (rideLink).
    private var lastFrameNowMs: Int64 = 0, lastPushNowMs: Int64 = 0
    /// When the last status read (BleController.statusRead) arrived, on the awake clock (the silence watchdog); 0 before the first.
    private var lastStatusMs: Int64 = 0
    /// When the latest status read arrived, on the clock that counts sleep (what its freshness is judged on).
    private var statusMs: Int64 = 0
    /// Whether this scooter has pushed (0x90/0x91/0x92) on an earlier connection (the saved profile's flag) or this one.
    /// Android's Profile.pushesSeen: once true, the scooter is judged for being switched off whatever its model.
    public private(set) var pushesSeen: Bool
    private var pollToken = 0
    /// The latest status read (0x70) and when it came: what every change is decided on.
    private var statusFrame: Frame?
    /// Motion and warning from the scooter's pushes (BleController's driving, speedRaw, motionMs, warning, warningMs).
    private var driving = 0, speedRaw = 0, motionMs: Int64 = 0, warning = 0, warningMs: Int64 = 0
    /// Whether the scooter is switched off but answering.
    public let power = ScooterPowerState()
    /// The one admitted change: queued, sent, acknowledged, then confirmed by readback or timed out.
    private struct Pending {
        let frame: MutationFrame; var sent = false, ack = false; var lastRead: Int?; let token: Int
        /// A PIN set's four digits for its readback (BleController's desiredPin), never logged; wiped when it ends.
        var desiredPin: [Character]? = nil
        /// When the frame went out (nowMs): a release's drop is judged against it (OwnerRelease.afterDrop).
        var sentMs: Int64 = 0
        /// Until the frame goes out, the condition the caller accepted it under (holdUnsent); nil for every other change.
        var sendCondition: LatchedCondition?
        var conditionClosed: (() -> Void)?
        /// What a closed hold's cancel reports (holdUnsent's reason); nil: moving.
        var closedReason: (() -> CapabilityResolver.Reason?)?
    }
    private var mutation: Pending?
    private var mutationSequence = 0
    /// The change in flight when the session failed (BleController.failed's `mutation`), set just before `.failed` is
    /// reported, so the connection can word the drop as Android's dropNotice does ("· change cancelled"); nil when none.
    public private(set) var failedChange: FailedChange?
    public struct FailedChange: Equatable, Sendable {
        public let feature: String
        public let kind: MutationGate.Kind
        public let origin: MutationGate.Origin
        public let sent: Bool
        /// BleController.guided: a guided test's or restore's write.
        public var guided: Bool { origin == .guidedTest || origin == .guidedRestore }
    }
    /// How the last release ended, for its command event (ChangeOutcome.release carries only OwnerRelease's outcome):
    /// set just before the delegate hears that outcome.
    public private(set) var releaseEnd: CommandLog.ReleaseEnd?
    /// How long a sent change has to be acknowledged and read back (BleController: 6.5 s).
    public static let changeTimeoutMs: Int64 = 6500
    /// The follow-up reads go out this long after the acknowledgement.
    public static let followUpDelayMs: Int64 = 250
    /// A motion report or warning is current for this long.
    public static let motionFreshMs: Int64 = 6000

    /// - Parameters:
    ///   - expectedSerial: the saved scooter's serial; a different scooter fails the session after the owner check.
    ///   - advertisedPid: the Model ID from this scooter's advertisement, if one was seen (AdvertisedIdentity).
    ///   - pushesSeenBefore: the saved scooter has pushed on an earlier connection (keep `pushesSeen` with the profile).
    public init(owner: OwnerIdentity, role: OwnerRole = .owner, expectedSerial: String? = nil, advertisedPid: String? = nil,
                pushesSeenBefore: Bool = false, link: ScooterLink, scheduler: SessionScheduler) {
        self.pushesSeen = pushesSeenBefore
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
        lastFrameMs = scheduler.awakeMs
        lastFrameNowMs = scheduler.nowMs
        authenticate()
    }

    #if DEBUG
    /// DEBUG only (WakeLog): frames in and out by command and kind, the poll timer, the end; never a payload byte.
    public var wakeTap: WakeTap? {
        // The window's end moves the watchdog's start to that moment (Volt back in front ends it between ticks).
        didSet { wakeTap?.onQuietEnd = { [weak self] in guard let self else { return }; self.wakeQuietEndMs = self.scheduler.awakeMs } }
    }
    private var wakePollFrames: [OutboundFrame] = [], wakeInPoll = false, wakeQuietEndMs: Int64 = -1
    #endif

    /// This session talks to Volt's simulated scooter (BleController.simulating): its power is never judged in the event
    /// log, and its changes leave no result but a never-confirmed one (CommandEvidence).
    public var simulated = false
    private var invalidFrameNoted = false, checksumNoted = false
    /// BleController.offLogged: the switched-off verdict is in the event log (observePower).
    private var offLogged = false

    public func linkReceived(_ bytes: [UInt8]) {
        guard !state.isTerminal else { return }
        let invalid = decoder.invalidFrames
        let frames = decoder.feed(bytes)
        // BleController.handleBytes: each note once per link (invalidFrameNoted, checksumNoted).
        if decoder.invalidFrames > invalid && !invalidFrameNoted { invalidFrameNoted = true; event("Ignored a scooter reply that failed its checks") }
        if !checksumNoted && decoder.checksum == .afterHeader { checksumNoted = true; event("Scooter replies use the header-free checksum") }
        for frame in frames {
            guard !state.isTerminal else { return }
            #if DEBUG
            wakeTap?.received(cmd: frame.cmd, count: frame.data.count)
            #endif
            if !frame.data.isEmpty, !ScooterCommands.sensitiveCommand(frame.cmd), !(frame.cmd == FastSpeedReads.CMD && fastLoop.running()),
               !(frame.cmd == FastPowerReads.CMD && fastPower.reply(scheduler.nowMs).own) {
                delegate?.sessionActivity(self, String(format: "Receive 0x%02lX · status %ld · %ld bytes", frame.cmd, frame.error, frame.data.count - 1))
            }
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
        endDiscoveryWithLink()
        let pending = mutation
        mutation = nil
        failedChange = Session.inFlight(pending)
        power.reset()
        endHeld(.disconnected)
        clearPin()
        interruptTest()
        setState(.closed)
        link.close()
        // Only now, with the session terminal, does the delegate hear: a change started from its callback is refused.
        if let pending { finishEnded(pending) }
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
        lastFrameMs = scheduler.awakeMs
        lastFrameNowMs = scheduler.nowMs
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
                lastPollMs = scheduler.awakeMs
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
        if f.cmd == 0x70 && outstandingStatusReads > 0 { outstandingStatusReads -= 1 }
        // A faster 0x72 read's own reply (late or not) stops the faster power only (FastPowerReads), never the battery poll:
        // the read policy hears a 0x72 reply only when the poll's request is its only possible owner (Android #1032, rule 3).
        if !(f.cmd == FastPowerReads.CMD && fastPower.reply(scheduler.nowMs).own) {
            policy?.responded(cmd: f.cmd, status: f.error, dataLength: f.data.count - 1, nowMs: scheduler.awakeMs)
        }
        if discovering, let check = discovery {
            check.onFrame(f.cmd, f.error, f.data.count - 1, scheduler.awakeMs)
            delegate?.sessionDiscoveryChanged(self)
        }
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
                // The model is known now: the speed layout again (Android #1032 r2, F01).
                fastSpeedModel()
                // As BleController.remember(): a settings read that arrived before the serial is judged again now the
                // model is known (a UT5 MAX needs the full 14 bytes).
                if let early = statusFrame, !statusRead(early) {
                    statusFrame = nil; pendingStatus = nil; statusSeen = false; statusMs = 0
                    event("An early status read is too short for this model: waiting for a full one")
                }
            }
            if state != .ready { pendingSerial = f }
        }
        if statusRead(f) {
            statusSeen = true
            lastStatusMs = scheduler.awakeMs
            statusMs = scheduler.nowMs
            statusFrame = f
            if state != .ready {
                pendingStatus = f
                statusAcceptedWhileVerifying?(self)
            }
        }
        if state != .ready {
            // A 0x71 or 0x72 reply before ready answers its read in the trackers (Android #1032 r2, F02).
            fastEarly(f)
            if serial != nil && statusSeen {
                setState(.ready)
                // As BleController.remember(): the speed layout from the model known now (Android #1032 r2, F01).
                fastSpeedModel()
                power.start(scheduler.awakeMs)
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
        // BleController.remember() runs on every serial and status read, and sets the speed layout again each time.
        if (f.cmd == 0x74 && f.error == 0 && f.data.count >= 2) || statusRead(f) { fastSpeedModel() }
        // A held change looks before the new report reaches the readings: a sample that went stale since the last
        // report closed its gate too, and this report would refresh it (the send-time look follows as before).
        if f.cmd == 0x91 || f.cmd == 0x92 { lookAtHeldChange() }
        // Faster live power's own 0x72 answer stays out of telemetry (every reading but riding mode's shown power stays on
        // the push and the battery poll); one shared with the poll's own 0x72 goes on to it (BleController's fed).
        let fed = f.cmd == 0x7a || f.cmd == 0x63 || fastFrame(f)
        if fed { feed(f) }
        // The answer to a read that already timed out comes late: it is that read's, never a newer read's, so it is ignored
        // (#964 review), unless it is the PIN write's own readback showing the scooter as asked (#991 review).
        if f.cmd == 0x7a && role == .owner && !pinReply(f) { return }
        // The try sees every status reply (an unaccepted one is still an answer) and its own write's reply.
        if f.cmd == 0x70, let test, !test.terminal {
            test.onStatus(statusRead(f) ? StatusFields.of(f, observedMs: scheduler.nowMs) : nil, scheduler.nowMs)
            stepTest()
        }
        let guidedReply = mutation.map { Session.guided($0) && $0.sent && f.cmd == $0.frame.cmd } == true && test != nil
        if guidedReply { test?.onAck(f.cmd, f.error, scheduler.nowMs) }
        observe(f)
        if guidedReply { stepTest() }
        delegate?.sessionReadingsChanged(self)
        // Driven by replies too: a status reply that arrives after the interval brings the next poll forward.
        if f.cmd == 0x70 && scheduler.awakeMs - lastPollMs >= Session.pollIntervalMs { pollTick(byReply: true) }
    }

    private func feed(_ f: Frame) {
        // Never the PIN (0x7A) or PIN setting (0x63) replies; Telemetry keeps only reading opcodes anyway.
        if f.cmd == 0x7a || f.cmd == 0x63 { return }
        // As BleController.feed: before every 0x70, whether this model's settings byte 1 is its acceleration setting
        // rather than the drive mode (ModelRegistry.settingsByteIsAcceleration).
        if f.cmd == 0x70 {
            telemetry.setSettingsByteIsAcceleration(ModelRegistry.settingsByteIsAcceleration(descriptor))
            telemetry.setNoChargeLimitReading(link.simulatedRules.map { !SimulatorModels.facts($0)[0] } ?? false)
        }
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

    // MARK: changes (lock, unlock and settings), gated

    /// What Volt knows about this scooter's identity now: the serial, the advertised model ID, this session's firmware.
    /// Judged by ScooterPowerState (Android's BleController.powerJudged): the UT5 MAX layer, or this scooter pushed.
    public var powerJudged: Bool { ScooterPowerState.armed(ModelRegistry.ut5Max(descriptor), pushesSeen) }

    /// The saved scooter's answer to "Which model is it?" (Profile.descriptor's withOwnerModel): name and photo only, never
    /// evidence for a rule. The app sets it when the session starts and whenever the answer changes.
    public var ownerModel = ""

    public var descriptor: DeviceDescriptor {
        if let rules = link.simulatedRules { return rules }
        let meter = telemetry.metric("meter_version")
        let inputs = DescriptorInputs(serial: serial, advertisedPid: identity.advertisedPid, transport: identity.transport, role: role.rawValue,
                                      ownerModel: ownerModel,
                                      meter: meter?.value, controller: telemetry.metric("controller_version")?.value,
                                      bms: telemetry.metric("battery_version")?.value, screen: telemetry.metric("screen_version")?.value,
                                      uwb: telemetry.metric("uwb_version")?.value, observedMs: meter?.updatedMs ?? -1)
        if let cached = descriptorCache, cached.inputs == inputs { return cached.descriptor }
        let fw = DeviceDescriptor.Firmware(meter: inputs.meter, controller: inputs.controller, bms: inputs.bms, screen: inputs.screen,
                                           uwb: inputs.uwb, observedMs: inputs.observedMs)
        let made = DeviceDescriptor.of(serial: serial, advertisedPid: identity.advertisedPid, advertisedWallMs: identity.advertisedPid.isEmpty ? 0 : 1,
                                       firmware: fw, firmwareThisSession: fw.any, transport: identity.transport, role: role.rawValue)
            .withOwnerModel(inputs.ownerModel)
        descriptorCache = (inputs, made)
        return made
    }

    /// Everything `descriptor` is made from. It is asked for many times per reading (every control row, every decision),
    /// and DeviceDescriptor.of checks the serial each time, so the last one is kept and made again only when one of
    /// these differs (Dec 3 2026: 13% of the app tests' main thread).
    private struct DescriptorInputs: Equatable {
        let serial: String?, advertisedPid: String, transport: TransportKind, role: Int, ownerModel: String
        let meter, controller, bms, screen, uwb: String?
        let observedMs: Int64
    }
    private var descriptorCache: (inputs: DescriptorInputs, descriptor: DeviceDescriptor)?

    /// The latest status read as fields; empty before the first.
    public var status: StatusFields { StatusFields.of(statusFrame, observedMs: statusFrame == nil ? -1 : statusMs) }

    /// BleController.stationary: a current motion report showing no speed and no driving state.
    public var stationary: Bool {
        let now = scheduler.nowMs
        return motionMs > 0 && now >= motionMs && now - motionMs < Session.motionFreshMs && speedRaw == 0 && driving == 0
    }

    /// What a ride's automatic end sees of this link (ScooterService.autoStopLink's up side, from BleController's facts):
    /// `profile` is the saved scooter it is bound to, `transport` a number that changes with each new link. The serial
    /// only once the owner check passed (currentTransportSerial). Times on the clock that counts sleep (nowMs).
    public func rideLink(profile: String?, transport: Int) -> RideAutoStopPolicy.Link {
        let verdict = powerVerdict()
        let armed = ScooterPowerState.armed(ModelRegistry.ut5Max(descriptor), pushesSeen)
        return .up(profile: profile, serial: state == .ready ? (serial ?? "") : "", transport: transport, frameMono: lastFrameNowMs,
                   motionMono: motionMs, speedRaw: motionMs > 0 ? speedRaw : -1, driving: motionMs > 0 ? driving : -1, switchedOff: verdict.off,
                   awaitingPush: state == .ready && power.awaitingPush(verdict, armed: armed), pushMono: lastPushNowMs)
    }
    /// The speed push (0.1 km/h, -1 before one) and its time on nowMs (BleController.speedRaw, motionSampleMs).
    public var speedSample: (raw: Int, ms: Int64) { (motionMs > 0 ? speedRaw : -1, motionMs) }

    /// A current motion report showing speed or a driving state (the DEBUG hardware sweep stops on it).
    public var moving: Bool {
        let now = scheduler.nowMs
        return motionMs > 0 && now >= motionMs && now - motionMs < Session.motionFreshMs && (speedRaw != 0 || driving != 0)
    }

    /// The runtime the gate decides on (BleController.runtime). No discovery, guided test or recording runs here yet.
    public var runtime: CapabilityResolver.Runtime {
        var rt = CapabilityResolver.Runtime()
        let now = scheduler.nowMs
        rt.ready = state == .ready
        rt.busy = mutation != nil
        let verdict = powerVerdict()
        rt.scooterOff = verdict.off
        rt.offWordsSuspended = rt.scooterOff && !power.shownOff(verdict)
        rt.stationary = stationary
        rt.motionSeen = motionMs > 0
        rt.warningActive = warning != 0 && now - warningMs < Session.motionFreshMs
        rt.owner = role == .owner
        rt.bonded = bonded
        rt.pinEnabledFresh = pinFresh && pinState?.status == 0 && pinState?.configured == true && pinState?.enabled == true
        rt.recording = recording
        rt.nowMs = now
        rt.discovery = discovering
        // A try holds every other change (BleController.runtime); the lock stays a normal decision (runtime(for:)).
        rt.test = testing
        rt.testFeature = test?.feature ?? ""
        rt.parkedConfirmed = testParked
        rt.testTry = test?.keeps == true
        return rt
    }
    /// The runtime one control is decided on (BleController.runtime(feature)): a running compatibility check refuses
    /// every change but the lock, which stops the check instead.
    public func runtime(for feature: String) -> CapabilityResolver.Runtime {
        var rt = runtime
        if feature == "lock" { rt.discovery = false; rt.test = false }
        return rt
    }

    /// This control's decision now (a row's state).
    public func decision(_ feature: String) -> CapabilityResolver.Decision { CapabilityResolver.decide(feature, descriptor, status, runtime(for: feature)) }
    /// Every control this model has, in the catalogue's order.
    public func decisions() -> [CapabilityResolver.Decision] {
        let all = CapabilityResolver.all(descriptor, status, runtime)
        return discovering ? all.map { $0.feature == "lock" ? decision("lock") : $0 } : all
    }
    /// The change in flight, if any.
    public var pendingChange: MutationFrame? { mutation?.frame }
    /// iPhone only (#878 r1): when range following's write, already sent, ends at the latest: its change timeout
    /// (changeTimeoutMs, 6.5 s, longer than a lock tap's 5 s hold). Nil with no such write out. A lock tap waiting behind
    /// it waits for that end (LockTapQueue.step's holdUntil), so a write the rider never asked for doesn't use up the
    /// rider's tap.
    public var automaticWriteEndsMs: Int64? {
        guard let pending = mutation, pending.sent, pending.frame.request.origin == .automaticRangeFollow else { return nil }
        return pending.sentMs + Session.changeTimeoutMs
    }

    /// Lock (true) or unlock (false). Unlocking follows the recovery rule: no motion or warning check.
    @discardableResult
    public func lock(_ locked: Bool) -> ChangeRequest { change("lock", to: locked ? 1 : 0) }

    /// Changes one control to one value, if this model's rules admit it now. `origin`: the owner's tap (USER), or Keep
    /// the scooter on while charging (AUTOMATIC_KEEP_ON: MutationGate admits only the lock duration for it).
    @discardableResult
    public func change(_ feature: String, to value: Int, origin: MutationGate.Origin = .user) -> ChangeRequest {
        let d = descriptor, s = status
        var rt = runtime(for: feature)
        // An Experimental controls try on the simulator is a plain change (BleController.setExperimental while
        // simulating): the gate admits it through the experimental rule only there.
        if origin == .experimental { rt.simulation = simulated }
        let current = ScooterCommands.known(feature) ? CapabilityResolver.decide(feature, d, s, rt) : nil
        switch ControlWriter.admit(feature, value, origin: origin, descriptor: d, status: s, runtime: rt) {
        case .refused(let reason, let words): return .refused(reason, words)
        case .invalid(let words): return .invalid(words)
        case .admitted(let frame):
            if let current, lastReported(feature, current) == value { return .alreadySet }
            // The owner's lock change stops a running compatibility check first (BleController.change).
            if feature == "lock" && discovering { stopDiscovery() }
            return begin(frame)
        }
    }

    /// The control's value by its newest report: for the lock, the newer of the status read (0x70) and the scooter's
    /// push (0x90), as Telemetry and the lock bar keep it, so a change is never called already set from an older one.
    public func lastReported(_ feature: String, _ decision: CapabilityResolver.Decision) -> Int? {
        if feature == "lock", let metric = telemetry.metric("lock_status"), metric.updatedMs >= 0,
           statusFrame == nil || metric.updatedMs >= statusMs, let value = metric.numericValue, value == 0 || value == 1 {
            return Int(value)
        }
        return decision.current
    }

    /// Sets the charging start time (local seconds from the time zone offset).
    @discardableResult
    public func setChargeStart(unixSeconds: Int64, tzOffsetSeconds: Int, nowUnixSeconds: Int64) -> ChangeRequest {
        switch ControlWriter.admitChargeStart(unixSeconds, tzOffsetSeconds: tzOffsetSeconds, nowUnixSeconds: nowUnixSeconds,
                                              descriptor: descriptor, status: status, runtime: runtime) {
        case .refused(let reason, let words): return .refused(reason, words)
        case .invalid(let words): return .invalid(words)
        case .admitted(let frame): return begin(frame)
        }
    }

    /// Sets the scooter's clock (the manual button; Volt never does it by itself).
    @discardableResult
    public func syncClock(unixSeconds: Int64, tzOffsetSeconds: Int) -> ChangeRequest {
        switch ControlWriter.admitClock(unixSeconds, tzOffsetSeconds: tzOffsetSeconds, descriptor: descriptor, status: status, runtime: runtime) {
        case .refused(let reason, let words): return .refused(reason, words)
        case .invalid(let words): return .invalid(words)
        case .admitted(let frame): return begin(frame)
        }
    }

    private func begin(_ frame: MutationFrame) -> ChangeRequest {
        guard state == .ready, mutation == nil else { return .refused(.notConnected, ControlsText.reasonNotConnected) }
        // No recorded faster reading comes from a read that crossed this write (FastRecording.write).
        fastRecording.write(scheduler.nowMs)
        mutationSequence += 1
        mutation = Pending(frame: frame, token: mutationSequence)
        queued(frame)
        // Writes go ahead of queued reads, as BleController's addFirst.
        queue.insert(Queued(frame: .change(frame), discovery: false), at: 0)
        pump()
        return .sent(frame)
    }

    /// A change not yet handed to the link (a read still in flight ahead of it) goes out only while `condition` holds;
    /// from the first look that finds it closed it is cancelled and `closed` runs (BleController.holdUnsent: riding
    /// mode's stopped-only lock tap stays held to the complete stop until its frame leaves the phone). `reason`, asked
    /// once it is cancelled: what its end reports (moving by default; nil: cancelled, no refusal; iPhone only, #914 r1).
    public func holdUnsent(_ feature: String, condition: @escaping () -> Bool, closed: @escaping () -> Void,
                           reason: (() -> CapabilityResolver.Reason?)? = nil) {
        guard var pending = mutation, !pending.sent, pending.frame.request.feature == feature else { return }
        pending.sendCondition = LatchedCondition(condition)
        pending.conditionClosed = closed
        pending.closedReason = reason
        mutation = pending
    }

    /// Whether a held change's condition has closed (each motion report looks, so a brief roll is never missed).
    private func lookAtHeldChange() {
        if let pending = mutation, !pending.sent, let condition = pending.sendCondition { _ = condition.holds() }
    }

    /// Just before the change's frame goes out: the gate again (with this change not counted as busy) and the same bytes.
    private func readmit(_ pending: Pending) -> CapabilityResolver.Reason? {
        let r = pending.frame.request, d = descriptor, s = status
        var rt = runtime(for: r.feature)
        rt.busy = false
        if r.origin == .experimental { rt.simulation = simulated }
        let outcome: ControlWriter.Outcome
        switch r.kind {
        case .set:
            // A try's own write goes out only while its test still waits for exactly this write, and the scooter still
            // shows the value the test started from (BleController.admitQueuedMutation, GuidedTest.admitsQueuedWrite).
            if Session.guided(pending) {
                guard let test, !test.terminal, test.awaitingWrite, test.feature == r.feature, test.profileId == (profileId ?? ""),
                      test.restoring == (r.origin == .guidedRestore) else { return .busy }
            }
            outcome = ControlWriter.admit(r.feature, r.value, origin: r.origin, descriptor: d, status: s, runtime: rt)
        case .chargeStart, .clock:
            let decision = MutationGate.check(r, d, s, rt)
            return decision.available ? nil : decision.reason
        case .pinSet, .pinEnable, .pinRead, .bond, .proximity, .release:
            // BleController.admitQueuedMutation: the gate again; a PIN switch also needs a fresh PIN read, and turning it
            // off needs proximity unlock off.
            let decision = MutationGate.check(r, d, s, rt)
            if !decision.available { return decision.reason }
            if r.kind == .pinEnable && (!pinFresh || (pending.frame.target == 0 && proximityValue == 1)) { return .busy }
            return nil
        }
        switch outcome {
        case .admitted(let again):
            guard again.bytes == pending.frame.bytes else { return .busy }
            if Session.guided(pending), test?.admitsQueuedWrite(s, scheduler.nowMs) != true { return .busy }
            return nil
        case .refused(let reason, _): return reason
        case .invalid: return .modelExcluded
        }
    }

    /// Motion, warnings and pushes, as BleController.incoming reads them.
    private func observe(_ f: Frame) {
        let now = scheduler.nowMs
        if f.cmd == 0x90 && f.error == 0 && f.data.count >= 9 { warning = Int(f.data[1]); warningMs = now }
        if (f.cmd == 0x91 || f.cmd == 0x92) && f.error == 0 && f.data.count >= (f.cmd == 0x91 ? 4 : 5) {
            driving = Int(f.data[2])
            speedRaw = Int(f.data[3]) * (f.cmd == 0x91 ? 10 : 1) + (f.cmd == 0x92 ? Int(f.data[4]) << 8 : 0)
            motionMs = now
        }
        // Motion while a held change is still unsent closes it for good: stopping again before it goes out never reopens it.
        if f.cmd == 0x91 || f.cmd == 0x92 { lookAtHeldChange() }
        let pushed = f.error == 0 && power.frame(f.cmd, scheduler.awakeMs)
        if pushed && !pushesSeen {
            pushesSeen = true
            event("Scooter pushes its own reports: judged for being switched off from now on")
        }
        // BleController.pushed() (only for a push power.frame took): the verdict is looked at once power.frame has the
        // push, so a switch-on is logged by this push, not the next.
        if pushed { lastPushNowMs = now; observePower(pushedNow: true) }
        guard var pending = mutation else { return }
        // Release this scooter's reply ends it here (BleController.releaseReply).
        if pending.frame.request.kind == .release && pending.sent && f.cmd == pending.frame.cmd { releaseReply(f.error); return }
        if pending.sent && f.cmd == pending.frame.cmd {
            if f.error != 0 {
                // A refused PIN write may have left the PIN as it was or not: its state is unknown until read again.
                if pending.frame.request.feature == "pin" { clearPin() }
                finishChange(.rejected(feature: pending.frame.request.feature, status: f.error))
                return
            }
            if pending.frame.request.kind == .clock { finishChange(.clockAccepted); return }
            if !pending.ack {
                pending.ack = true
                mutation = pending
                let session = generation, token = pending.token, feature = pending.frame.request.feature
                scheduler.after(Session.followUpDelayMs) { [weak self] in
                    guard let self, self.generation == session, self.mutation?.token == token else { return }
                    for cmd in ScooterCommands.followUpReads(feature) {
                        // The PIN's follow-up is its own read (0x7A), then the status.
                        if cmd == 0x7a { self.send(.pinRead()) }
                        else if let read = ReadCommand(rawValue: UInt8(cmd)) { self.send(.read(read)) }
                    }
                }
            }
            return
        }
        if statusRead(f) && pending.ack { confirm(f, &pending) }
    }

    /// BleController.confirmMutation: the readback must show the target.
    private func confirm(_ f: Frame, _ pending: inout Pending) {
        let request = pending.frame.request
        // The PIN is confirmed by its own read (pinReply), the release by its reply, a try by its test (stepTest).
        if request.feature == "pin" || request.kind == .release || Session.guided(pending) { return }
        if let time = pending.frame.time {
            if ScooterCommands.timeReadback(f) == time { finishChange(.confirmed(feature: request.feature, value: request.value)) }
            return
        }
        let value: Int?
        if let v = pending.frame.variant, v.decode != .ut5Feature { value = v.read(StatusFields.of(f, observedMs: scheduler.nowMs)) }
        else { value = ScooterCommands.find(request.feature).readback(f) }
        if let value { pending.lastRead = value; mutation = pending }
        if value == pending.frame.target { finishChange(.confirmed(feature: request.feature, value: pending.frame.target)) }
    }

    /// `origin`: the finished request's (nil: the pending mutation's), told to the delegate as finishingOrigin.
    private func finishChange(_ outcome: ChangeOutcome, origin: MutationGate.Origin? = nil) {
        if var pin = mutation?.desiredPin { for i in pin.indices { pin[i] = "0" } }
        let asked = origin ?? mutation?.frame.request.origin ?? .user
        mutation = nil
        event("Change finished: \(outcome)")
        finishingOrigin = asked
        delegate?.sessionChangeFinished(self, outcome)
        finishingOrigin = nil
    }

    private func changeTimedOut(_ token: Int) {
        guard let pending = mutation, pending.token == token, !state.isTerminal else { return }
        let feature = pending.frame.request.feature
        if pending.frame.request.kind == .release {
            // BleController.releaseTimeout: no reply in the window; the link drops as for any unconfirmed change, and the
            // connection holds its reconnects (ReleaseHolds).
            mutation = nil
            fail(.changeNotConfirmed)
            releaseEnd = .timedOut(elapsedMs: sinceSent(pending))
            finishChange(.release(.NOT_CONFIRMED, sentMs: pending.sentMs))
            return
        }
        // A try's write: the timeout is its test's journalled outcome first.
        if Session.guided(pending), let test { test.onMutationTimeout(ackSeen: pending.ack, scheduler.nowMs) }
        let missing = feature == "clock_sync" || statusFrame == nil || ScooterCommands.find(feature).payloadOffset >= statusFrame!.data.count - 1
        let outcome: ChangeOutcome = pending.ack && missing ? .acceptedUnreadable(feature: feature)
            : .notConfirmed(feature: feature, lastRead: pending.lastRead,
                            logged: CommandLog.expired(ack: pending.ack, readable: !missing, lastRead: pending.lastRead, target: pending.frame.target))
        // Terminal first, then the outcome, so nothing started from the callback reaches the scooter. The request's own
        // origin goes with it (the pending mutation is gone by then): a timed-out try stays a TRY, a Set back a RESTORE.
        mutation = nil
        fail(.changeNotConfirmed)
        finishChange(outcome, origin: pending.frame.request.origin)
    }

    /// BleController.observePower: the switched-off verdict logged once, and a switch-on only when it ends that (a push
    /// ends it whatever the verdict). The simulator is never judged (pollTick returns while simulating).
    private func observePower(pushedNow: Bool = false) {
        guard !simulated else { return }
        let logged = ScooterPowerState.logged(offLogged, powerVerdict(), pushedNow: pushedNow)
        if logged == .none { return }
        offLogged = logged == .switchedOff
        if logged == .switchedOff { event("Scooter seems switched off: it answers, but no live data for 10 s") }
        else if logged == .switchedOn { event("Scooter switched on: live data again") }
    }

    private func powerVerdict() -> ScooterPowerState.Result {
        let now = scheduler.nowMs, awake = scheduler.awakeMs
        func age(_ key: String) -> Int64 { telemetry.metric(key).map { $0.updatedMs < 0 ? -1 : now - $0.updatedMs } ?? -1 }
        let charging = ScooterPowerState.charging(telemetry.number("charging_state"), age("charging_state"), telemetry.number("current_a"), age("current_a"))
        let fresh = status.fresh(now, CapabilityResolver.statusMaxAgeMs)
        return power.verdict(awake, simulation: false, ready: state == .ready && statusFrame != nil,
                             armed: ScooterPowerState.armed(ModelRegistry.ut5Max(descriptor), pushesSeen),
                             statusFresh: fresh, charging: charging)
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

    /// A status read now, outside the poll's rhythm (the app woke with readings that went stale while it slept). Reads
    /// only; the poll carries on as before.
    public func readStatusNow() {
        guard authenticated, !state.isTerminal else { return }
        send(.read(.vehicle))
    }

    /// Data's Diagnostics Refresh (BleController.refresh(true)): this session's whole read bundle again (ReadPolicy's
    /// afterAuth). Reads only.
    public func readBundleNow() {
        guard authenticated, !state.isTerminal else { return }
        for cmd in currentPolicy().afterAuth() { send(.read(cmd)) }
    }

    private func pollTick(byReply: Bool = false) {
        guard authenticated, !state.isTerminal else { return }
        let now = scheduler.awakeMs
        var frameFrom: Int64 = lastFrameMs, statusFrom: Int64 = lastStatusMs
        #if DEBUG
        // WakeLog's quiet window: nothing is polled (queued poll reads are dropped too), and the silence watchdog counts
        // from the window's last tick, so the window itself never ends the link.
        wakeTap?.pollStarted(byReply: byReply)
        if wakeTap?.withholdPoll() == true {
            wakeQuietEndMs = now
            queue.removeAll { !$0.discovery && wakePollFrames.contains($0.frame) }
            wakePollFrames.removeAll()
            schedulePoll(); return
        }
        frameFrom = max(frameFrom, wakeQuietEndMs)
        if statusFrom > 0 { statusFrom = max(statusFrom, wakeQuietEndMs) }
        wakeInPoll = true
        defer { wakeInPoll = false }
        #endif
        // As BleController.silentLink: no frame at all, or no status read, for the limit. Pushes alone don't keep a
        // stale status looking live.
        if now - frameFrom > Session.silenceLimitMs || (statusFrom > 0 && now - statusFrom > Session.silenceLimitMs) {
            fail(.signalLost); return
        }
        observePower()
        let policy = currentPolicy()
        policy.tick(nowMs: now)
        send(.read(.vehicle))
        // BleController.pollTick judges the battery reads on now() (elapsedRealtime): time asleep counts, so after a
        // sleep they go out at the first tick rather than an interval of awake time later.
        let wallNow = scheduler.nowMs
        // A running check sends its own reads, so only the core status read joins it (BleController.refresh).
        if !discovering, lastBatteryMs < 0 || wallNow - lastBatteryMs >= (batteryReadIntervalMs?() ?? Session.pollIntervalMs) {
            for command in policy.periodicBattery() { send(.read(command)) }
            lastBatteryMs = wallNow
        }
        lastPollMs = now
        schedulePoll()
    }

    // MARK: writes, one at a time

    private func send(_ frame: OutboundFrame, discovery: Bool = false, fast: Bool = false, fastPower: Bool = false) {
        guard !state.isTerminal else { return }
        let entry = Queued(frame: frame, discovery: discovery, fast: fast, fastPower: fastPower)
        // A read already waiting for the same owner serves both (BleController.send): a faster read the queue already
        // holds is no read of ours, and an ordinary one behind a faster read rides on it (the battery poll's 0x72 behind
        // faster power's: its answer then feeds the readings as the poll's would).
        if case .read = frame.kind, let existing = queue.first(where: { $0.frame == frame && $0.discovery == discovery }) {
            if existing.fastPower && !fastPower { fastPowerShared = true }
            if existing.fast && !fast { fastShared = true }
            return
        }
        #if DEBUG
        if wakeInPoll && !discovery { wakePollFrames.append(frame) }
        #endif
        queue.append(entry)
        pump()
    }

    private func pump() {
        guard !state.isTerminal, !writing, !queue.isEmpty else { return }
        let entry = queue.removeFirst(), frame = entry.frame
        // A check's read goes out only while that check still wants it: expired, answered late or stopped, it's dropped.
        if entry.discovery, case .read(let command) = frame.kind {
            guard discovering, let check = discovery, check.transmitted(Int(command.rawValue), scheduler.awakeMs) else { pump(); return }
        }
        if case .change(let change) = frame.kind {
            // A change that became unsafe while queued is cancelled, never sent.
            guard let pending = mutation, pending.frame == change, !pending.sent else { event("Unadmitted queued write dropped"); pump(); return }
            let stillHeld = pending.sendCondition?.holds() ?? true
            let refusal = readmit(pending)
            if refusal != nil || !stillHeld {
                // A closed hold's reason is its caller's: moving, unless the caller says otherwise (holdUnsent's reason;
                // nil: cancelled with no refusal, #914 r1).
                let reason = refusal ?? (pending.closedReason.map { $0() } ?? .moving)
                // A release that never went out: NOT_SENT (BleController's completion with sent false), logged as
                // refused by the re-check, else cancelled.
                if change.request.kind == .release { releaseEnd = .notSent(reason: reason ?? .moving) }
                if Session.guided(pending), let test, !test.terminal { test.onWriteRefused(scheduler.nowMs) }
                finishChange(change.request.kind == .release ? .release(.NOT_SENT, sentMs: nil)
                             : .cancelled(feature: change.request.feature, reason: reason))
                if !stillHeld { pending.conditionClosed?() }
                if Session.guided(pending) { stepTest() }
                pump(); return
            }
        }
        // Last line of defence: only reads, the owner check, its reply and the one admitted change reach the link.
        guard MutationGate.mayTransmit(frame.bytes, mutation?.frame.bytes) else { event("Unadmitted write dropped"); pump(); return }
        // Faster live readings' read waits for no write: one started since it was queued drops it here (never the write),
        // as does riding mode closing or Volt leaving the screen since then (FastSpeedReads.send; review of #1019, F06).
        // One another read joined still goes, as that one would, just not as ours (Android #1027, F02). Another sender's 0x71
        // (a diagnostics refresh's, the connection's probe; or our queued one it joined that no longer goes as ours) joins
        // our read out or waits out our late window, so no two 0x71 reads cross (FastSpeedReads.other; Android #1032, rule 2).
        // A compatibility check's own reads never take part: they go once the check counts them (transmitted(), above), so
        // none is ever skipped and Android's skipped-attempt case (#1032 r2, F03) can't arise here. No faster read starts
        // during a check; one still out or in its late window when the check starts may take the check's reply as its own
        // (the check still hears every reply itself).
        if entry.fast {
            fastQueued = false
            let shared = fastShared
            fastShared = false
            let now = scheduler.nowMs
            let wanted = fastReads.wanted(fasterReadingsEnabled(), fastReady, fastSpeedForeground, now)
            if !fastReads.send(wanted, fastWriteBusy, now) && (!shared || fastReads.other(now) != .SEND) { pump(); return }
        } else if case .read(.drive) = frame.kind, !entry.discovery {
            fastLink()
            if fastReads.other(scheduler.nowMs) != .SEND { pump(); return }
        }
        // The same for the extra 0x72 read, a write, no longer wanted or another 0x72 out or waiting, unless the battery
        // poll's own joined it (then it goes as the poll's would).
        var fastPowerOwn = false
        if entry.fastPower {
            fastPowerQueued = false
            fastPowerOwn = !fastPowerShared
            let powerWanted = fastPower.wanted(fasterReadingsEnabled(), fastReady, fastPowerForeground, scheduler.nowMs)
            if (fastWriteBusy || !powerWanted || !fastPower.free(scheduler.nowMs)) && fastPowerOwn { pump(); return }
            let asked = scheduler.nowMs
            fastRecording.asked(fastWriteBusy, asked)
            fastPower.asked(asked, fastPowerShared)
            fastPowerShared = false
        } else if case .read(.battery) = frame.kind, !entry.discovery {
            // The battery poll's own 0x72 never crosses a faster one (FastPowerReads.other; Android #1032, rule 3). While the
            // extra one is out it joins that one (its reply goes on to the readings as the poll's would), and the joined
            // poll's read counts for the read policy from here. While a faster one waits for its late answer it doesn't go,
            // and nothing is asked of the policy. Else it goes, and the faster reads wait for its reply or its window.
            fastLink()
            let other = fastPower.other(scheduler.nowMs)
            if other == .JOIN { policy?.requested(.battery, nowMs: scheduler.awakeMs) }
            if other != .SEND { pump(); return }
        }
        if case .read(let command) = frame.kind {
            // The faster 0x72 read alone is not the battery poll's: its request and reply never decide the poll's
            // suppression (FastPowerReads.Reply; review of #1019, round 2, F13).
            if !fastPowerOwn { policy?.requested(command, nowMs: scheduler.awakeMs) }
            // Every status read out is counted, so a try never takes an older poll's reply for its own (GuidedTest).
            if command == .vehicle {
                outstandingStatusReads += 1
                if let test, !test.terminal { test.onReadRequested(0x70, scheduler.nowMs) }
            }
        }
        var sentChange: MutationFrame?
        if case .pinRead = frame.kind { pinReadSent() }
        if case .change(let change) = frame.kind, var pending = mutation {
            pending.sent = true
            pending.sentMs = scheduler.nowMs
            mutation = pending
            sentChange = change
            let token = pending.token, session = generation
            scheduler.after(Session.changeTimeoutMs) { [weak self] in
                guard let self, self.generation == session else { return }
                self.changeTimedOut(token)
            }
        }
        if let sentChange { delegate?.sessionChangeSent(self, sentChange) }
        writing = true
        writeOperation += 1
        let operation = writeOperation, session = generation
        scheduler.after(Session.writeTimeoutMs) { [weak self] in
            guard let self, self.generation == session, self.writing, self.writeOperation == operation else { return }
            self.fail(.writeTimedOut)
        }
        #if DEBUG
        if let i = wakePollFrames.firstIndex(of: frame) { wakePollFrames.remove(at: i); wakeTap?.sent("poll") }
        else { wakeTap?.sent(WakeTapKind.of(frame)) }
        #endif
        // The extra reads' frames (several a second) are counted in one line instead (fastSummary), so the activity keeps
        // its history.
        if frame.bytes.count > 3, !ScooterCommands.sensitiveCommand(Int(frame.bytes[3])),
           !(Int(frame.bytes[3]) == FastSpeedReads.CMD && fastLoop.running()), !fastPowerOwn {
            delegate?.sessionActivity(self, String(format: "Send 0x%02lX (%ld bytes)", Int(frame.bytes[3]), frame.bytes.count))
        }
        link.write(frame)
    }

    // MARK: the Security page's writes (BleController.readPin, setPin, enablePin, set("proximity_key"), releaseOwner)

    /// This phone's bond with the scooter, as the connection last read it (Android's bonded()): the gate's BONDED.
    public var bonded = false
    /// A ride is recording (the gate's RECORDING refuses Release).
    public var recording = false
    /// The latest PIN read's state (never its digits), and when it came (nowMs). Cleared when the link ends.
    public private(set) var pinState: PinRules.PinState?
    private var pinStateMs: Int64 = 0
    /// A PIN read is out and unanswered.
    public private(set) var pinReadPending = false
    private var pinReadToken = 0, pinReadSequence = 0
    /// Which of Volt's PIN reads each 0x7A answer belongs to: an answer to a read that already timed out is ignored
    /// (PinReadHold.Reads, #964 review).
    private var pinReads = PinReadHold.Reads()
    /// How long a PIN read waits for its answer (BleController: 4.5 s).
    public static let pinReadTimeoutMs: Int64 = 4500
    /// A PIN read is fresh for this long (BleController.pinFresh: 10 s).
    public static let pinFreshMs: Int64 = 10_000
    /// A PIN or proximity switch change waiting for Volt's own PIN read (one tap, PinReadHold). Never sent from here.
    private var pinHold = PinReadHold()
    /// The PIN or proximity switch change waiting for its PIN read: "pin", "proximity_key" or nil. The Security page
    /// shows it as pending (BleController.heldChange).
    public var heldChange: String? { pinHold.key }
    /// The Security page closed, or Volt left the screen: a change waiting for its PIN read is dropped, never sent
    /// (BleController.securityLeft).
    public func securityLeft() { endHeld(.pageLeft); openReadLink = -1 }

    /// The link Security's own PIN read went out on during this visit, or -1 (PinReadHold.readOnOpen).
    private var openReadLink = -1
    /// Security is on screen (BleController.securityShown): Volt's own PIN read, once per visit and link, so the
    /// switches are usable at once (PinReadHold.readOnOpen). Read-only (0x7A) and quiet: no notice when it doesn't apply.
    /// True when a read was asked. `simulating`: the app's simulated scooter, which never reads here.
    @discardableResult
    public func securityShown(simulating: Bool) -> Bool {
        let owner = !simulating && role == .owner
        let read = owner ? MutationGate.check(MutationGate.Request(.pinRead, "pin", 0, .user), descriptor, status, runtime) : nil
        let change = owner ? MutationGate.check(MutationGate.Request(.pinEnable, "pin", 1, .user), descriptor, status, runtime) : nil
        guard PinReadHold.readOnOpen(simulating: simulating, ready: state == .ready, owner: owner, offered: read?.available == true,
                                     riding: change?.blockedByRide == true, fresh: pinFresh, reading: pinReadPending,
                                     busy: mutation != nil || pinHold.key != nil, readThisVisit: openReadLink == generation) else { return false }
        openReadLink = generation
        send(.pinRead())
        return true
    }
    /// Security left the screen: its next visit reads again (BleController.securityHidden).
    public func securityHidden() { openReadLink = -1 }

    /// BleController.pinFresh: a PIN read in the last ten seconds.
    public var pinFresh: Bool { pinStateMs != 0 && scheduler.nowMs - pinStateMs <= Session.pinFreshMs }
    /// The status read's proximity unlock bit (BleController.featureValue("proximity_key")), nil when not reported.
    public var proximityValue: Int? {
        let d = decision("proximity_key")
        if let v = d.variant, v.decode != .ut5Feature, v.readable { return v.read(status) }
        return ScooterCommands.find("proximity_key").readback(statusFrame)
    }
    /// What Release this scooter would be decided on now (BleController.releaseDecision). Read-only.
    public var releaseDecision: CapabilityResolver.Decision {
        MutationGate.check(MutationGate.Request(.release, OwnerRelease.KEY, 1, .user), descriptor, status, runtime)
    }

    /// Reads the handlebar PIN's state (0x7A). Owner only; riding doesn't block it. Nothing while a read or a change is out.
    @discardableResult
    public func readPin() -> SecurityRequest {
        requestPinRead()
    }

    /// BleController.requestPinRead: asks the scooter for its PIN state; anything but `.reading` asked for none (refused,
    /// one already on its way, a change in flight).
    private func requestPinRead() -> SecurityRequest {
        let d = MutationGate.check(MutationGate.Request(.pinRead, "pin", 0, .user), descriptor, status, runtime)
        if !d.available {
            if d.reason == .notConnected || d.reason == .ownerOnly { return .notice(TextCatalog.string("ble_pin_connect_owner")) }
            return d.reason == .busy ? .nothing : .notice(d.reasonText)
        }
        if pinReadPending || mutation != nil { return .nothing }
        send(.pinRead())
        return .reading
    }

    /// Sets a new four-digit PIN (0x63 [1, 1, d…]), confirmed by the next PIN read showing it on with these digits.
    @discardableResult
    public func setPin(_ digits: String) -> SecurityRequest {
        let request = MutationGate.Request(.pinSet, "pin", 1, .user)
        let d = MutationGate.check(request, descriptor, status, runtime)
        if !d.available { return refusedSecurity(request, d) }
        if pinReadPending { return .nothing }
        switch ControlWriter.admitPinSet(digits, descriptor: descriptor, status: status, runtime: runtime) {
        case .refused(let reason, _): return refusedSecurity(request, CapabilityResolver.withReason(d, reason))
        case .invalid(let words): return .notice(words)
        case .admitted(let frame): return beginSecurity(frame, desiredPin: Array(digits))
        }
    }

    /// Turns the PIN on or off (0x63 [e, 0, …]). Off waits for proximity unlock to be off; either needs a PIN read from
    /// the last 10 s. With an older one (or a read on its way) the change waits for Volt's own read (PinReadHold, #964)
    /// and, once that read is back fresh, comes here again with `resumed` and runs every check below on the fresh state.
    /// A stale read is never trusted and never sent on.
    @discardableResult
    public func enablePin(_ enabled: Bool) -> SecurityRequest { enablePin(enabled, resumed: false) }

    private func enablePin(_ enabled: Bool, resumed: Bool) -> SecurityRequest {
        let value = enabled ? 1 : 0
        let request = MutationGate.Request(.pinEnable, "pin", value, .user)
        if !resumed, let ended = whileHeld(request) { return ended }
        let d = MutationGate.check(request, descriptor, status, runtime)
        if !d.available { return refusedSecurity(request, d) }
        if !enabled && proximityValue == 1 { return .notice(TextCatalog.string("ble_pin_proximity_first")) }
        switch pinHold.tap(request.feature, needsRead: !pinFresh || pinReadPending, resumed: resumed) {
        case .hold: return holdForRead(request)
        case .now: break
        case .stale, .cancel, .wait: return .notice(TextCatalog.string("ble_pin_status_missing"))
        }
        // The fresh read already shows it as asked: nothing to send.
        if PinReadHold.pinAlreadyInPlace(pinState, value: value) {
            // Already off says off (Android #991): "already set" reads as the PIN being on.
            if !enabled { return .notice(TextCatalog.string("ble_pin_already_off")) }
            return .notice(TextCatalog.string("ble_already_set", ScooterCommands.find("pin").label))
        }
        let known = pinState?.status == 0 && pinState?.configured == true
        switch ControlWriter.admitPinEnable(enabled, existingPinKnown: known, descriptor: descriptor, status: status, runtime: runtime) {
        case .refused(let reason, _): return refusedSecurity(request, CapabilityResolver.withReason(d, reason))
        case .invalid(let words): return .notice(words)
        case .admitted(let frame): return beginSecurity(frame, desiredPin: nil)
        }
    }

    /// Proximity unlock on or off (0x61 [v]): BleController.set for "proximity_key". Turning it on needs this phone paired
    /// and a fresh PIN read saying set and on; a stale read is refreshed first.
    @discardableResult
    public func setProximity(_ value: Int) -> SecurityRequest { setProximity(value, resumed: false) }

    /// `resumed`: the change a fresh PIN read released (PinReadHold), run through every check again.
    private func setProximity(_ value: Int, resumed: Bool) -> SecurityRequest {
        let request = MutationGate.Request(.proximity, "proximity_key", value, .user)
        if !resumed, let ended = whileHeld(request) { return ended }
        let d = MutationGate.check(request, descriptor, status, runtime)
        // A stale PIN state is refreshed first (below); every other refusal stops here.
        let pinWait = value == 1 && (d.reason == .needsPin || d.reason == .needsBond)
        if !d.available && !pinWait { return refusedSecurity(request, d) }
        if let current = proximityValue, current == value {
            return .notice(TextCatalog.string("ble_already_set", ScooterCommands.find("proximity_key").label))
        }
        switch pinHold.tap(request.feature, needsRead: ProximityFollowUp.pinReadFirst(value: value, pinFresh: pinFresh && !pinReadPending),
                           resumed: resumed) {
        case .hold: return holdForRead(request)
        case .now: break
        case .stale, .cancel, .wait: return .notice(TextCatalog.string("ble_pin_status_missing"))
        }
        if !d.available { return refusedSecurity(request, d) }
        switch ControlWriter.admitProximity(value, bonded: bonded, pin: pinState, descriptor: descriptor, status: status, runtime: runtime) {
        case .refused(let reason, _): return refusedSecurity(request, CapabilityResolver.withReason(d, reason))
        case .invalid(let words): return .notice(words)
        case .admitted(let frame): return beginSecurity(frame, desiredPin: nil)
        }
    }

    /// BleController.whileHeld: a tap on the PIN or proximity switch while a change waits for its PIN read. The same
    /// switch again drops it (nothing is sent; it says so); the other switch waits as for any change in flight. Nil when
    /// nothing waits.
    private func whileHeld(_ request: MutationGate.Request) -> SecurityRequest? {
        guard pinHold.key != nil else { return nil }
        switch pinHold.tap(request.feature, needsRead: true, resumed: false) {
        case .cancel:
            endHeld(.secondTap)
            return .notice(TextCatalog.string("ble_result_cancelled"))
        case .wait:
            let d = MutationGate.check(request, descriptor, status, runtime)
            return refusedSecurity(request, CapabilityResolver.withReason(d, .busy))
        case .now, .hold, .stale:
            return nil
        }
    }

    /// BleController.holdForRead: remembers the change and reads the PIN state (a read on its way counts); it shows as
    /// pending meanwhile, with "Applying …". A read that can't be asked for drops it at once, with the read's words.
    private func holdForRead(_ request: MutationGate.Request) -> SecurityRequest {
        let reading = pinReadPending
        // The read it waits for: the one on its way, else the next one sent (a late answer to an earlier read never
        // releases it).
        let readSeq = Int64(reading ? pinReadSequence : pinReadSequence + 1)
        let held = pinHold.hold(request.feature, value: request.value, generation: generation, nowMs: scheduler.nowMs, readSeq: readSeq)
        if !reading {
            let asked = requestPinRead()
            if asked != .reading {
                _ = pinHold.drop()
                return asked
            }
        }
        // A send that failed on the spot closed the link, and the close dropped the change.
        guard pinHold.waiting(held.token) else { return .nothing }
        event("Reading the PIN state before the change")
        heldBackstop(held.token)
        return .held(request.feature)
    }

    /// Ends a wait whose read never went out or never ended; a read on its way has its own 4.5 s answer window first.
    private func heldBackstop(_ token: Int64) {
        scheduler.after(PinReadHold.expiryMs) { [weak self] in
            guard let self, self.pinHold.waiting(token) else { return }
            if self.pinReadPending { self.heldBackstop(token); return }
            if self.pinHold.expire(token) != nil {
                self.event("PIN-read wait ended, nothing sent: " + PinReadHold.End.expired.rawValue)
                self.notice(TextCatalog.string("ble_pin_status_missing"))
                self.delegate?.sessionHeldChangeEnded(self)
            }
        }
    }

    /// The change a fresh read released: the same entry point as the tap, with every check run again. Its words, if
    /// any, reach the Security page as a notice; a change sent is followed as any other.
    private func resumeHeld(_ held: PinReadHold.Change) {
        let result = held.key == PinReadHold.pin ? enablePin(held.value == 1, resumed: true) : setProximity(held.value, resumed: true)
        switch result {
        case .notice(let words), .readingFirst(let words): notice(words)
        case .sent, .reading, .held, .nothing: break
        }
    }

    /// A wait ends with nothing sent. A second tap says so (its caller); a failed or missing read has already said so; a
    /// closed link or page is quiet. The delegate hears it ended (sessionHeldChangeEnded), after those words, so the
    /// Security page never keeps a pending switch whose change is gone (#1013 F01); a closed or lost link is told by the
    /// session's terminal state instead, so nothing runs on a session still on its way to closed.
    private func endHeld(_ why: PinReadHold.End) {
        guard pinHold.drop() != nil else { return }
        event("PIN-read wait ended, nothing sent: " + why.rawValue)
        if why != .disconnected { delegate?.sessionHeldChangeEnded(self) }
    }

    /// Pair this phone (BleController.bond) up to the pairing itself, which is the phone's: BOND through the gate, then a
    /// fresh PIN read (sent first when there isn't one), the PIN set and on, and not paired already. `.nothing` means the
    /// pairing may start now; nothing is ever written to the scooter here.
    @discardableResult
    public func bond() -> SecurityRequest {
        let request = MutationGate.Request(.bond, "proximity_key", 1, .user)
        let d = MutationGate.check(request, descriptor, status, runtime)
        if !d.available { return refusedSecurity(request, d) }
        if !pinFresh { readPin(); return .readingFirst(TextCatalog.string("ble_pair_read_pin")) }
        guard let pin = pinState, pin.status == 0, pin.configured, pin.enabled == true else { return .notice(TextCatalog.string("ble_pair_needs_pin")) }
        if bonded { return .notice(TextCatalog.string("ble_pair_already")) }
        return .nothing
    }

    /// Release this scooter (0x50 1) as the one admitted change. Its end comes as ChangeOutcome.release: RELEASED (the
    /// scooter's status 0; the session has already closed itself and the link), REJECTED, NOT_CONFIRMED or NOT_SENT.
    @discardableResult
    public func releaseOwner() -> SecurityRequest {
        let request = MutationGate.Request(.release, OwnerRelease.KEY, 1, .user)
        switch ControlWriter.admitRelease(descriptor: descriptor, status: status, runtime: runtime) {
        case .refused(let reason, _):
            return refusedSecurity(request, CapabilityResolver.withReason(releaseDecision, reason))
        case .invalid(let words): return .notice(words)
        case .admitted(let frame): return beginSecurity(frame, desiredPin: nil)
        }
    }

    private func beginSecurity(_ frame: MutationFrame, desiredPin: [Character]?) -> SecurityRequest {
        guard state == .ready, mutation == nil else { return .notice(TextCatalog.string("ble_status_not_connected")) }
        fastRecording.write(scheduler.nowMs)
        mutationSequence += 1
        mutation = Pending(frame: frame, token: mutationSequence, desiredPin: desiredPin)
        queued(frame)
        queue.insert(Queued(frame: .change(frame), discovery: false), at: 0)
        pump()
        return .sent(frame)
    }

    /// BleController.refused's words for a security write: the UT5 MAX keeps its own wording.
    func refusedSecurity(_ request: MutationGate.Request, _ d: CapabilityResolver.Decision) -> SecurityRequest {
        .notice(Session.refusalNotice(request, d, warning: warning))
    }

    /// BleController.refused(request, decision)'s notice text.
    public static func refusalNotice(_ request: MutationGate.Request, _ d: CapabilityResolver.Decision, warning: Int) -> String {
        let ut5 = d.layer == .ut5Max
        switch d.reason {
        case .notConnected: return TextCatalog.string("ble_status_not_connected")
        case .busy: return TextCatalog.string("ble_wait_current_change")
        case .warningActive: return TextCatalog.string("ble_resolve_warning", warning)
        case .moving: return TextCatalog.string("ble_stop_scooter_first")
        case .noMotionReport:
            // CapabilityResolver.noMotionNotice: the UT5 MAX waits for its speed report; switched off says so.
            return !d.switchedOff && ut5 ? TextCatalog.string("ble_waiting_speed_report") : d.reasonText
        case .ownerOnly where ut5 && d.feature == "pin": return TextCatalog.string("ble_pin_owner_only")
        case .needsBond where ut5: return TextCatalog.string("ble_needs_bond")
        case .needsPin where ut5: return TextCatalog.string("ble_needs_pin")
        case .fieldAbsent where ut5: return TextCatalog.string("ble_not_available_now")
        case .modelExcluded where ut5: return TextCatalog.string("ble_outside_domain")
        default: return d.reasonText
        }
    }

    private func pinReadSent() {
        pinReadPending = true
        fastRecording.write(scheduler.nowMs)
        pinReadToken = mutation.map { $0.ack ? $0.token : 0 } ?? 0
        pinReadSequence += 1
        let request = pinReadSequence, session = generation
        // Every PIN read is counted on its link and its timeout noted, so a late answer to it is known (#964 review).
        pinReads.sent(Int64(request), link: session)
        scheduler.after(Session.pinReadTimeoutMs) { [weak self] in
            guard let self, self.generation == session else { return }
            self.pinReads.timedOut(Int64(request), nowMs: self.scheduler.nowMs)
            guard self.pinReadSequence == request, self.pinReadPending else { return }
            self.pinReadPending = false
            self.notice(TextCatalog.string("ble_pin_status_missing"))
            self.endHeld(.readTimedOut)
        }
    }

    /// A 0x7A answer that shows the scooter as the acknowledged PIN write asked, while that write waits for its readback
    /// (BleController.ownPinReadback).
    private func ownPinReadback(_ f: Frame) -> Bool {
        guard f.cmd == 0x7a, role == .owner, let pending = mutation, pending.frame.request.feature == "pin", pending.sent, pending.ack,
              pinReadToken == pending.token else { return false }
        return (try? PinRules.readbackMatches(f, expectedEnabled: pending.frame.target == 1, expectedPin: pending.desiredPin,
                                              ownerAuthenticated: true)) == true
    }

    /// A 0x7A reply on the owner's link: its state (never its digits), and the PIN change it confirms. False when the
    /// answer belongs to a read that already timed out (PinReadHold.Reads): ignored, as if it never came.
    private func pinReply(_ f: Frame) -> Bool {
        let answered = pinReads.reply(nowMs: scheduler.nowMs, link: generation)
        // Except the PIN write's own readback (#991 review): after a read that timed out, the write's readback can be taken
        // for that read's late answer, so a change the scooter applied would end not confirmed. One showing the scooter
        // as asked confirms it.
        if PinReadHold.Reads.ignored(answered, ownReadback: ownPinReadback(f)) { return false }
        pinReadPending = false
        do {
            pinState = try PinRules.parsePin(f, ownerAuthenticated: true)
            pinStateMs = scheduler.nowMs
        } catch {
            pinState = nil
            pinStateMs = 0
            notice(TextCatalog.string("ble_pin_state_unavailable"))
            endHeld(.readFailed)
        }
        if ownPinReadback(f), let pending = mutation {
            finishChange(.confirmed(feature: "pin", value: pending.frame.target))
            notice(TextCatalog.string("ble_pin_confirmed"))
        }
        // One tap: the change that waited for this read runs every usual check again, now on the fresh state, but only on
        // an answer to its own read or a later one. A read the scooter refused (an error status) is a failed read: the
        // change ends there, unsent.
        if pinStateMs != 0, pinState?.status == 0 {
            if let held = pinHold.release(generation: generation, answered: answered) { resumeHeld(held) }
        } else if pinHold.answeredBy(generation: generation, answered: answered) {
            if pinStateMs != 0 { notice(TextCatalog.string("ble_pin_state_unavailable")) }
            endHeld(.readFailed)
        }
        return true
    }

    /// The scooter's 0x50 reply (BleController.releaseReply). Released: the session ends itself and the link first, so
    /// nothing reconnects with a key the scooter no longer knows, then the delegate hears RELEASED.
    private func releaseReply(_ status: Int) {
        let outcome = OwnerRelease.reply(status: status)
        let sentMs = mutation?.sentMs
        releaseEnd = .reply(status: status, elapsedMs: mutation.map(sinceSent) ?? -1)
        mutation = nil
        if !OwnerRelease.forgetsProfile(outcome) {
            notice(TextCatalog.string("ble_change_rejected"))
            finishChange(.release(outcome, sentMs: sentMs))
            return
        }
        close()
        finishChange(.release(outcome, sentMs: sentMs))
    }

    private func clearPin() {
        pinState = nil
        pinStateMs = 0
        pinReadPending = false
        pinReadToken = 0
    }

    private func notice(_ text: String) { delegate?.sessionNotice(self, text) }

    // MARK: the compatibility check (read-only)

    /// The running or last check this session, or nil.
    public private(set) var discovery: DiscoveryCoordinator?
    public private(set) var discovering = false
    /// The finished check's snapshot, taken while this session's evidence is still intact.
    public private(set) var discoveryDescriptor: DeviceDescriptor?
    public private(set) var discoveryStatus: StatusFields?
    public private(set) var discoveryDecisions: [CapabilityResolver.Decision]?
    private var discoveryAuth: String?
    /// The saved scooter the check ran on (BleController.discoveryProfileId): its journal entries go in the report.
    public private(set) var discoveryProfileId: String?
    private var discoveryToken = 0

    public enum DiscoveryStart: Equatable, Sendable { case started, notReady, changePending, alreadyRunning, testing }

    /// Starts the read-only compatibility check from the owner's explicit tap (BleController.startDiscovery). It sends
    /// only the known reads in DiscoveryCoordinator.ORDER; while it runs every change except the owner's lock change is
    /// refused and the battery reads pause. The owner check is unchanged. (A ride or charge recording refuses it in the
    /// app, which knows about recordings.)
    @discardableResult
    public func startDiscovery() -> DiscoveryStart {
        if discovering { return .alreadyRunning }
        // A try (or guided test) runs first: the check waits for it (BleController: bleFinishGuidedTest).
        if testing { return .testing }
        guard state == .ready else { return .notReady }
        guard mutation == nil else { return .changePending }
        discoveryDescriptor = nil; discoveryStatus = nil; discoveryDecisions = nil; discoveryAuth = nil
        // The simulator journals nothing and is no saved scooter: its report carries no tries.
        discoveryProfileId = simulated ? nil : profileId
        discovery = DiscoveryCoordinator(startMs: scheduler.awakeMs, fullStatus: ModelRegistry.ut5Max(descriptor))
        discovering = true
        discoveryToken += 1
        event("Compatibility check started")
        delegate?.sessionDiscoveryChanged(self)
        let session = generation, token = discoveryToken
        scheduler.after(0) { [weak self] in self?.discoveryTick(session, token) }
        return .started
    }
    /// The owner's Stop (or a lock change): pending reads become "Interrupted".
    public func stopDiscovery() {
        guard discovering, let check = discovery else { return }
        check.interrupt(scheduler.awakeMs)
        finishDiscovery()
    }
    private func discoveryTick(_ session: Int, _ token: Int) {
        guard discovering, generation == session, discoveryToken == token, let check = discovery else { return }
        let t = scheduler.awakeMs
        if let cmd = check.nextRead(t), let command = ReadCommand(rawValue: UInt8(cmd)) {
            send(.read(command), discovery: true)
            delegate?.sessionDiscoveryChanged(self)
        }
        if check.finished(t) { finishDiscovery(); return }
        scheduler.after(100) { [weak self] in self?.discoveryTick(session, token) }
    }
    /// The link ended (closed or failed) during a check: every unresolved read is interrupted.
    private func endDiscoveryWithLink() {
        guard discovering, let check = discovery else { return }
        check.onDisconnect(scheduler.awakeMs)
        finishDiscovery()
        event("Compatibility check interrupted")
    }
    private func finishDiscovery() {
        guard let check = discovery else { return }
        discovering = false
        queue.removeAll { $0.discovery }
        discoveryDescriptor = descriptor
        discoveryStatus = status
        discoveryAuth = ownerCheckVariant.isEmpty ? nil : ownerCheckVariant
        discoveryDecisions = CapabilityResolver.all(discoveryDescriptor, discoveryStatus, runtime)
        // Normal polling stops asking for what the check found silent on every attempt.
        for r in check.reads where r.outcome == .NO_RESPONSE && r.attempts >= DiscoveryCoordinator.maxAttempts(r.cls) {
            if let command = ReadCommand(rawValue: UInt8(r.cmd)) { policy?.unanswered(command) }
        }
        event("Compatibility check ended")
        delegate?.sessionDiscoveryChanged(self)
    }
    /// The finished check's sanitized report (a fresh report ID each call), or nil while running or when there is none.
    /// simulated: this session talks to Volt's simulated scooter (the report says so, and is never real evidence).
    public func compatibilityReport(appVersion: String, simulated: Bool, random: (Int) -> Int) -> CompatibilityReport? {
        guard !discovering, let check = discovery, let d = discoveryDescriptor else { return nil }
        let builder = CompatibilityReport.Builder(appVersion: appVersion, random: random)
            .device(d, ModelRegistry.resolve(d), auth: simulated ? nil : discoveryAuth, simulated: simulated)
            .reads(check.reads, passive: check.passive, startMs: check.startMs)
            .fields(discoveryStatus)
            .decisions(discoveryDecisions ?? [])
            .tests(discoveryProfileId.flatMap { id in testJournal?.all(id) })
        return builder.build()
    }

    // MARK: state

    private func fail(_ failure: SessionFailure, closeLink: Bool = true) {
        guard !state.isTerminal else { return }
        #if DEBUG
        wakeTap?.ended(failure)
        #endif
        generation += 1
        queue.removeAll()
        writing = false
        endDiscoveryWithLink()
        let pending = mutation
        mutation = nil
        // Before `.failed` is reported (#975 F09): link lost, signal lost, a write failed or timed out, any failure with
        // a change in flight words its line in Android's drop form. A change with no readback in time was cleared
        // before this (changeTimedOut), as BleController.mutationTimeout clears it before failed: no drop form.
        failedChange = Session.inFlight(pending)
        power.reset()
        endHeld(.disconnected)
        clearPin()
        interruptTest()
        setState(.failed(failure))
        if closeLink { link.close() }
        // Terminal first (as above).
        if let pending { finishEnded(pending) }
    }

    /// The change in flight as the session ends (BleController.failed's `mutation`), nil for none.
    private static func inFlight(_ pending: Pending?) -> FailedChange? {
        pending.map { FailedChange(feature: $0.frame.request.feature, kind: $0.frame.request.kind, origin: $0.frame.request.origin, sent: $0.sent) }
    }

    /// A change ending with its session; a release's end is logged as BleController's close logs it (CommandLog.closed).
    private func finishEnded(_ pending: Pending) {
        if pending.frame.request.kind == .release {
            releaseEnd = .closed(sent: pending.sent, ack: pending.ack, elapsedMs: sinceSent(pending))
        }
        finishChange(Session.ended(pending), origin: pending.frame.request.origin)
    }

    /// A sent change's milliseconds since it went out (BleController.logMutation's elapsed), or -1 when it never did.
    private func sinceSent(_ pending: Pending) -> Int64 {
        CommandLog.ReleaseEnd.elapsed(sentMs: pending.sent ? pending.sentMs : nil, nowMs: scheduler.nowMs)
    }

    /// How a change ends with its session: one already written may have been applied, so it is not confirmed (as
    /// BleController's RESULT_NOT_CONFIRMED); only one that never went out is cancelled.
    private static func ended(_ pending: Pending) -> ChangeOutcome {
        let feature = pending.frame.request.feature
        if pending.frame.request.kind == .release { return .release(OwnerRelease.unanswered(sent: pending.sent), sentMs: pending.sent ? pending.sentMs : nil) }
        return pending.sent ? .notConfirmed(feature: feature, lastRead: pending.lastRead, logged: CommandLog.closed(sent: true, ack: pending.ack))
            : .cancelled(feature: feature, reason: nil)
    }

    // MARK: Experimental controls tries (BleController's guided test: startTry, setBack, stepTest, guidedWrite)

    /// The device-local record of tries (TestJournal, AppModel's): every try's write is journalled here before it goes
    /// out. Without it no try starts.
    public var testJournal: TestJournal?
    /// The saved scooter this session is for (its profile id): a try and its journal entry belong to it.
    public var profileId: String?
    /// The running or last try, while its card shows (BleController.test).
    public private(set) var test: GuidedTest?
    /// The origin of the change whose end is being reported (during sessionChangeFinished only, else nil), so the
    /// command log records a try as TRY / GUIDED_TEST and a Set back as RESTORE / GUIDED_RESTORE, as Android's
    /// BleController.commandKind does, on every way it ends (readback, rejection, timeout, re-check, session end).
    public private(set) var finishingOrigin: MutationGate.Origin?
    /// The owner ticked "Scooter is parked" in the try sheet (no motion report this session): the gate's parkedConfirmed.
    public var testParked = false
    /// Status reads sent and not yet answered (BleController.outstandingStatusReads): a new try waits for them to drain.
    private var outstandingStatusReads = 0

    /// A try is running (BleController.testing).
    public var testing: Bool { test.map { !$0.terminal } ?? false }

    /// This control's Experimental controls decision now (BleController.tryDecision): the try rule, never the row's.
    public func tryDecision(_ feature: String) -> CapabilityResolver.Decision {
        // BleController.runtime: the simulator's decisions skip the runtime checks (rt.simulation), as Session.change
        // judges a simulated try; duringDiscovery: a running check still holds the simulator's tries.
        var rt = runtime(for: feature)
        rt.simulation = simulated
        let d = CapabilityResolver.decidePhoneTry(feature, descriptor, status, rt)
        if discovering && simulated && d.available && feature != "lock" { return CapabilityResolver.withReason(d, .discoveryActive) }
        return d
    }

    /// Help verify's decision now (BleController.verifyDecision): the guided-test table's rule for a control the official
    /// app offers on this model and Volt hasn't verified here, judged as tryDecision judges a try (the simulator skips
    /// the runtime checks; a running check holds the simulator's). Never-tried controls are refused as tries are.
    public func verifyDecision(_ feature: String) -> CapabilityResolver.Decision {
        var rt = runtime(for: feature)
        rt.simulation = simulated
        if CapabilityResolver.neverTriedOnPhone.contains(feature) { return CapabilityResolver.decidePhoneTry(feature, descriptor, status, rt) }
        let d = CapabilityResolver.decideVerify(feature, descriptor, status, rt)
        if discovering && simulated && d.available { return CapabilityResolver.withReason(d, .discoveryActive) }
        return d
    }

    /// The latest try of this control on this scooter (journalled, so it survives restarts), or nil.
    public func latestTry(_ feature: String) -> TestJournal.Entry? {
        guard let profileId, let testJournal else { return nil }
        return testJournal.latestTry(profileId, feature)
    }

    /// Whether this control was tried on this scooter before its last try was pruned (TestJournal.triedBefore).
    public func triedBefore(_ feature: String) -> Bool {
        guard let profileId, let testJournal else { return false }
        return testJournal.triedBefore(profileId, feature)
    }

    /// The value Set back returns to, or nil: a kept try's value before it, while today's try rule still offers it under
    /// the same variant (BleController.experimentBaseline, GuidedTest.setBackValue).
    public func setBackValue(_ feature: String) -> Int? { GuidedTest.setBackValue(latestTry(feature), tryDecision(feature).variant) }

    /// An Experimental controls try of one value, from the value the owner saw (BleController.startTry): a journalled
    /// guided write. It reads a fresh baseline, journals, writes once through the try rule (the gate's GUIDED_TEST),
    /// reads it back and asks the owner; any interruption leaves it unfinished for review, and nothing is ever written
    /// again by itself. False, with a notice, when it can't start.
    @discardableResult
    public func startTry(_ feature: String, to target: Int, wallMs: Int64) -> Bool {
        if testing { notice(TextCatalog.string("ble_finish_try")); return false }
        guard let profileId, !profileId.isEmpty, state == .ready else { notice(TextCatalog.string("ble_connect_first")); return false }
        guard let journal = testJournal, journal.healthy else { notice(TextCatalog.string("ble_test_records_unavailable")); return false }
        if !journal.unresolved(profileId).isEmpty || !journal.canStart { notice(TextCatalog.string("ble_review_try")); return false }
        let d = CapabilityResolver.admitPhoneTry(feature, target, descriptor, status, runtime(for: feature))
        guard d.available, let variant = d.variant else { notice(d.reasonText); return false }
        guard let current = d.current else { notice(TextCatalog.string("ble_not_available_now")); return false }
        if current == target { notice(TextCatalog.string("ble_already_set", ScooterCommands.find(feature).label)); return false }
        let kind = d.experimental ? TestJournal.experimental : TestJournal.verify
        guard let t = GuidedTest.trial(journal, profileId: profileId, descriptor: descriptor, variant: variant, kind: kind, target: target,
                                       expectedBaseline: current, nowMs: scheduler.nowMs, wallMs: wallMs) else {
            notice(TextCatalog.string("ble_not_available_now")); return false
        }
        t.inheritOutstandingReads(outstandingStatusReads)
        test = t
        event("Try prepared")
        stepTest()
        return true
    }

    /// Set back a kept try in one tap (BleController.setBack): reopened in the journal, then the earlier value is written
    /// through the gate's GUIDED_RESTORE and read back. Only a kept try's journalled value is ever written: with none, or
    /// one today's rules no longer offer, it refuses with a notice and writes nothing.
    @discardableResult
    public func setBack(_ feature: String, wallMs: Int64) -> Bool {
        if testing { notice(TextCatalog.string("ble_finish_try")); return false }
        guard let profileId, !profileId.isEmpty, state == .ready, let journal = testJournal else {
            notice(TextCatalog.string("ble_connect_first")); return false
        }
        guard let e = journal.latestTry(profileId, feature), e.resolved, e.resolution == "kept" else {
            notice(TextCatalog.string("ble_nothing_to_set_back")); return false
        }
        let d = CapabilityResolver.admitPhoneTry(feature, Int(e.baseline), descriptor, status, runtime(for: feature))
        guard d.available else { notice(d.reasonText); return false }
        guard let t = try? GuidedTest.restoreFrom(journal, e, variant: d.variant, descriptor: descriptor, status: status,
                                                  nowMs: scheduler.nowMs, wallMs: wallMs) else {
            notice(TextCatalog.string("ble_set_back_failed")); return false
        }
        t.inheritOutstandingReads(outstandingStatusReads)
        test = t
        event("Set back approved")
        stepTest()
        return true
    }

    /// Before approval only: the try ends with nothing written.
    public func cancelTest() {
        if test?.cancel() == true { event("Guided test cancelled"); delegate?.sessionTestChanged(self) }
    }

    /// The owner's answer to "Did you see it change?" (true, false, or nil for Skip); a try then keeps its value.
    public func testEffect(_ observed: Bool?) {
        guard let test, test.phase == .observe else { return }
        test.ownerEffect(observed, scheduler.nowMs)
        stepTest()
    }

    /// Hides a finished try's card; an unfinished one stays in the journal for review.
    public func closeTest() {
        if let test, test.terminal { self.test = nil; delegate?.sessionTestChanged(self) }
    }

    // MARK: review of an unfinished try (BleController.java:1355-1473: unresolvedTests, reviewTest, restoreTest,
    // markTestRestored, keepTest, dismissTest, confirmTestFirmware, restoreOutstanding)

    /// Tests whose meter-firmware change the owner accepted this session (BleController.testFirmwareConfirmed).
    private var testFirmwareConfirmed: Set<String> = []

    /// Whether this test id is the running try's own (BleController.liveTest).
    private func liveTest(_ testId: String) -> Bool { test.map { !$0.terminal && $0.testId == testId } ?? false }

    /// Unresolved tries of this scooter (they stay until resolved, across launches); the running try's own entry is
    /// left out until it ends: it isn't unfinished yet.
    public func unresolvedTests() -> [TestJournal.Entry] {
        guard let profileId, let testJournal else { return [] }
        return testJournal.unresolved(profileId).filter { !liveTest($0.testId) }
    }

    /// Whether this feature can be tested now under the older guided-test table (BleController.testDecision): how an
    /// entry that isn't a try is reviewed and restored. The iPhone starts none; a journal it reads could hold one.
    public func testDecision(_ feature: String) -> CapabilityResolver.Decision {
        CapabilityResolver.decideTest(feature, descriptor, status, runtime(for: feature))
    }

    /// A try is reviewed and restored under the try rule; an older guided test under the guided-test table
    /// (CompatibilityPanel.decision).
    public func reviewDecision(_ e: TestJournal.Entry) -> CapabilityResolver.Decision {
        e.isTry ? tryDecision(e.feature) : testDecision(e.feature)
    }

    /// What an unfinished test needs now, or nil when it no longer exists (BleController.reviewTest). Never writes. On
    /// the simulator nothing is reviewed against the scooter (Android's ready() && !simulating()).
    public func reviewTest(_ testId: String) -> GuidedTest.Review? {
        guard let e = testJournal?.find(testId) else { return nil }
        if liveTest(testId) { return GuidedTest.Review(state: .waiting, message: GuidedTest.Note("compat_review_test_running"), current: nil, restorable: false) }
        let v = reviewDecision(e).variant
        return GuidedTest.review(e, profileId: profileId ?? "", ready: state == .ready && !simulated, descriptor: descriptor, status: status,
                                 nowMs: scheduler.nowMs, variant: v, firmwareConfirmed: testFirmwareConfirmed.contains(testId))
    }

    /// The owner accepts that the meter firmware changed since the test.
    public func confirmTestFirmware(_ testId: String) {
        testFirmwareConfirmed.insert(testId)
        delegate?.sessionTestChanged(self)
    }

    /// One explicit tap (BleController.restoreTest): only the entry's journalled baseline is written, through the try
    /// rule (admitPhoneTry; admitTest for an older guided test) and the gate's GUIDED_RESTORE, then read back. Refused
    /// with a notice while a try runs, when the review doesn't offer it (RESTORE_NEEDED or CHANGED_OUTSIDE, restorable),
    /// or when the rule refuses it now (recording, a hold, moving, locked…). Returns whether the restore started.
    @discardableResult
    public func restoreTest(_ testId: String, wallMs: Int64) -> Bool {
        if testing { notice(TextCatalog.string("ble_finish_test")); return false }
        guard let journal = testJournal, let e = journal.find(testId), let r = reviewTest(testId) else {
            notice(TextCatalog.string("ble_test_not_found")); return false
        }
        guard r.state == .restoreNeeded || r.state == .changedOutside, r.restorable else { notice(r.message.text); return false }
        let baseline = Int(e.baseline)
        let d = e.isTry ? CapabilityResolver.admitPhoneTry(e.feature, baseline, descriptor, status, runtime(for: e.feature))
            : CapabilityResolver.admitTest(e.feature, baseline, descriptor, status, runtime(for: e.feature))
        guard d.available else { notice(d.reasonText); return false }
        guard let t = try? GuidedTest.restoreFrom(journal, e, variant: d.variant, descriptor: descriptor, status: status,
                                                  nowMs: scheduler.nowMs, wallMs: wallMs) else {
            notice(TextCatalog.string("ble_restore_failed")); return false
        }
        t.inheritOutstandingReads(outstandingStatusReads)
        test = t
        event("Guided restore approved")
        stepTest()
        return true
    }

    /// Already back to the baseline by a fresh readback: restoration confirmed with no write (BleController.markTestRestored).
    @discardableResult
    public func markTestRestored(_ testId: String, wallMs: Int64) -> Bool {
        if liveTest(testId) { notice(TextCatalog.string("ble_finish_test")); return false }
        guard let journal = testJournal, let e = journal.find(testId), let r = reviewTest(testId) else {
            notice(TextCatalog.string("ble_test_not_found")); return false
        }
        guard r.state == .alreadyRestored else { notice(r.message.text); return false }
        do { try GuidedTest.confirmAlreadyRestored(journal, e, wallMs: wallMs) } catch {
            notice(TextCatalog.string("ble_test_records_unavailable")); return false
        }
        forgetTest(testId)
        return true
    }

    /// Keep the value it has now (or the value tried): recorded as declined, never as restored. Writes nothing.
    @discardableResult
    public func keepTest(_ testId: String, wallMs: Int64) -> Bool { resolveDeclined(testId, "kept", wallMs) }
    /// Dismiss and leave it as it is: recorded as declined. Writes nothing.
    @discardableResult
    public func dismissTest(_ testId: String, wallMs: Int64) -> Bool { resolveDeclined(testId, "dismissed", wallMs) }

    private func resolveDeclined(_ testId: String, _ note: String, _ wallMs: Int64) -> Bool {
        if liveTest(testId) { notice(TextCatalog.string("ble_finish_test")); return false }
        guard let journal = testJournal else { notice(TextCatalog.string("ble_test_records_unavailable")); return false }
        do { try journal.resolve(testId, how: TestJournal.declined, note: note, wallMs: wallMs) } catch {
            notice(TextCatalog.string("ble_test_records_unavailable")); return false
        }
        forgetTest(testId)
        return true
    }

    private func forgetTest(_ testId: String) {
        testFirmwareConfirmed.remove(testId)
        if let test, test.terminal, test.testId == testId { self.test = nil }
        delegate?.sessionTestChanged(self)
    }

    /// An unfinished try of this scooter still has its original value to write back, or may have (every review but
    /// ALREADY_RESTORED, ChargeAutoRecordPolicy.testHolds): Record charges automatically waits for it. Never writes.
    public var restoreOutstanding: Bool {
        unresolvedTests().contains { e in reviewTest(e.testId).map { ChargeAutoRecordPolicy.testHolds($0.state) } ?? false }
    }

    private static func guided(_ pending: Pending) -> Bool {
        pending.frame.request.origin == .guidedTest || pending.frame.request.origin == .guidedRestore
    }

    /// The session ended under a running try: it is interrupted, its restoration outstanding (BleController.close).
    private func interruptTest() {
        guard let test, !test.terminal else { return }
        test.onDisconnect(scheduler.nowMs)
        event("Guided test interrupted")
        delegate?.sessionTestChanged(self)
    }

    /// Feeds the try's outputs back (BleController.stepTest): its finished write releases the change, a read it wants
    /// goes out, and a value from writeNow() (journalled already) goes through the gate.
    private func stepTest() {
        guard let test else { return }
        let now = scheduler.nowMs
        test.tick(now)
        // The Try tap was the owner's consent: once the fresh baseline matches what the sheet showed, approve it under the
        // try rule, as it stands now.
        if test.keeps && test.phase == .baseline {
            let d = CapabilityResolver.admitPhoneTry(test.feature, test.target, descriptor, status, runtime(for: test.feature))
            if !d.available { test.cancel(); notice(d.reasonText) }
            else if !test.approve(now) { notice(test.note.text) }
            else { event("Try approved") }
        }
        if let pending = mutation, Session.guided(pending), !test.awaitingWrite {
            finishChange(Session.guidedOutcome(test, pending))
        }
        if test.wantsRead && authenticated && !state.isTerminal { send(.read(.vehicle)) }
        if let value = test.writeNow() { guidedWrite(value) }
        delegate?.sessionTestChanged(self)
    }

    /// A guided write's end as a change outcome, from that write's own wire outcome: the target write's first one (an
    /// unchanged or other readback is not confirmed, never "confirmed" because the restore check after it confirmed the
    /// old value), Set back's last one.
    private static func guidedOutcome(_ test: GuidedTest, _ pending: Pending) -> ChangeOutcome {
        let feature = pending.frame.request.feature
        let restore = pending.frame.request.origin == .guidedRestore
        let tokens = (test.journalEntry?.outcomes ?? []).filter { GuidedTest.Outcome.parse($0) != .effectObserved }
        guard let token = restore ? tokens.last : tokens.first, let outcome = GuidedTest.Outcome.parse(token) else {
            return .notConfirmed(feature: feature, lastRead: nil)
        }
        let code = GuidedTest.Outcome.code(token)
        switch outcome {
        case .settingConfirmed where !restore, .restorationConfirmed where restore:
            return .confirmed(feature: feature, value: pending.frame.target)
        case .rejected: return .rejected(feature: feature, status: Swift.max(0, code))
        case .readbackUnchanged, .readbackDifferent:
            return .notConfirmed(feature: feature, lastRead: code >= 0 ? code : nil, logged: .READBACK_OTHER)
        default: return .notConfirmed(feature: feature, lastRead: code >= 0 ? code : nil)
        }
    }

    /// The try's one write (BleController.guidedWrite): the ordinary change path and its gate, origin GUIDED_TEST (the
    /// target) or GUIDED_RESTORE (Set back). Refused or not sent, the try hears it and verifies nothing changed.
    private func guidedWrite(_ value: Int) {
        guard let test else { return }
        let origin: MutationGate.Origin = test.restoring ? .guidedRestore : .guidedTest
        let d = descriptor, s = status, rt = runtime(for: test.feature)
        switch ControlWriter.admit(test.feature, value, origin: origin, descriptor: d, status: s, runtime: rt) {
        case .admitted(let frame):
            if case .sent = begin(frame) { return }
            test.onWriteRefused(scheduler.nowMs)
        case .refused(_, let words), .invalid(let words):
            test.onWriteRefused(scheduler.nowMs)
            notice(words)
        }
        stepTest()
    }

    private func setState(_ next: SessionState) {
        guard next != state else { return }
        state = next
        // Every end of the link ends the faster reads' loop with it, and says their counts once.
        if next.isTerminal && fastLinked {
            fastLoop.stop(); fastQueued = false; fastPowerQueued = false
            fastSummary(ending: true)
            fastCheckEnd()
        }
        delegate?.sessionStateChanged(self)
    }

    private func event(_ text: String) { delegate?.sessionEvent(self, text) }
    private func queued(_ frame: MutationFrame) { event("Change \(frame.request.feature) queued") }

    // MARK: Faster live readings (Lab; BleController's fast* methods: FastSpeedReads, FastPowerReads, FastVerify)

    /// The Lab switch (app settings' faster_live_readings), read at each tick; on when never set (FastSpeedReads.DEFAULT_ON).
    public var fasterReadingsEnabled: () -> Bool = { FastSpeedReads.DEFAULT_ON }
    /// Volt is in front (BleController.visible).
    public var fasterReadingsInFront: () -> Bool = { true }
    /// The automatic check's stored record for a scooter (app settings' FastVerify.PREFIX + profile id; this phone's only),
    /// and where a changed one is saved. Unset (tests, a scooter not saved): nothing is kept between links.
    public var fasterVerifyLoad: (String) -> String? = { _ in nil }
    public var fasterVerifySave: (String, String) -> Void = { _, _ in }
    /// This app's build (CFBundleVersion; Android's versionCode): a FAILED verdict written by another build checks again.
    public var fasterVerifyVersion: Int64 = 0
    /// This link's extra 0x71 reads (a Session is one link: a reconnect is a new Session, so they start again with it).
    private let fastReads = FastSpeedReads()
    private let fastLoop = FastSpeedReads.Loop()
    private var fastLinked = false, fastQueued = false
    /// Another read of the same 0x71 joined the queued one (send()): it then goes at the radio even if ours is no longer
    /// wanted, as that one would, just not as ours (Android #1027, F02).
    private var fastShared = false
    private var fastLoggedReads: Int64 = 0, fastLoggedMisses: Int64 = 0, fastSummaryMs: Int64 = 0
    /// Faster live power: this link's extra 0x72 reads between the 0x71 ones, whether one is queued and not yet sent
    /// (pump() sends or drops it), and whether the battery poll's own 0x72 joined it in the queue (send()).
    private let fastPower = FastPowerReads()
    private var fastPowerQueued = false, fastPowerShared = false
    /// Whether 0x71 went last (they alternate). The battery poll's own 0x72 out or waiting is FastPowerReads' (other()).
    private var fastSpeedLast = false
    /// This link's check (FastVerify), or nil (a family verified by hand, no profile, the simulator, or not yet needed);
    /// its profile, and when its counts were last saved.
    private var fastCheckLink: FastVerify.Link?
    private var fastCheckProfile: String?
    private var fastCheckSavedMs: Int64 = -1
    static let fastTickMs: Int64 = 50, fastSummaryEveryMs: Int64 = 60_000
    /// The check's counts are saved at most this often while they climb; a changed verdict and the end of a link save at once.
    static let fastCheckSaveMs: Int64 = 10_000

    /// A screen showing the live readings says so on each refresh (riding mode); the extra reads run while one has within
    /// FastSpeedReads.SHOWN_HOLD_MS, and stop on their own once none has. Never on the simulator.
    public func liveSpeedShown() {
        if simulated || state.isTerminal { return }
        fastReads.shown(scheduler.nowMs)
        fastPower.shown(scheduler.nowMs)
        if fastLoop.start(fasterReadingsEnabled()) { postFastTick(0) }
    }
    /// Faster readings in ride recordings (2.0.9; FastRecording, RideStore+Fast.swift): the shown samples a recording keeps
    /// once the next push confirms them. Offered only while a ride records on a link whose reads are showing; the app's
    /// ride tick drains them (fastRecordingDrain). The reads also run with riding mode closed while a ride records, only
    /// for readings already showing (owner, Dec 9 2026, Q1): the automatic check stays riding-mode-only.
    private let fastRecording = FastRecording()
    /// When the app's ride tick last called fastRecordingTick (-1 none): a ride recording, not a charge recording.
    private var fastRideTickMs: Int64 = -1
    private var fastRideRecording: Bool { FastRecording.rideRecording(fastRideTickMs, scheduler.nowMs) }
    /// The reads' foreground (FastRecording.foreground): Volt in front, or a ride recording with the reading showing.
    private var fastSpeedForeground: Bool { FastRecording.foreground(fasterReadingsInFront(), fastRideRecording, fastReads.showing()) }
    private var fastPowerForeground: Bool { FastRecording.foreground(fasterReadingsInFront(), fastRideRecording, fastPower.showing()) }
    /// For tests: the recording's samples on this link.
    var fastRecordingForTests: FastRecording { fastRecording }

    /// The app's recording tick (each second while a ride records): the reads that are showing on this link (never a
    /// scooter being checked: its showing() is false) count as shown, so they keep running with riding mode closed or
    /// the screen off, and stop within SHOWN_HOLD_MS once the recording ends. Never on the simulator.
    public func fastRecordingTick() {
        if simulated || state.isTerminal { return }
        let t = scheduler.nowMs
        fastRideTickMs = t
        if !fasterReadingsEnabled() || state != .ready { return }
        fastLink()
        fastReads.layout(fastSpeedLayout())
        fastPower.supported(fastPowerSupported())
        var any = false
        if fastReads.supported() && fastReads.showing() && fastReads.stop() == .NONE { fastReads.shown(t); any = true }
        if fastPower.supported() && fastPower.showing() && fastPower.stop() == .NONE { fastPower.shown(t); any = true }
        if any && fastLoop.start(true) { postFastTick(0) }
    }
    /// The confirmed fast samples for the frame at mono (RideLibrary.sample). A reading whose use stopped on this link,
    /// that the check struck, or the switch off, drops what it held and records nothing more on this link; one not showing
    /// yet (being checked) holds nothing and starts once its verdict shows it (FastRecording.keep). Empty on the simulator
    /// (which never runs the fast loop).
    public func fastRecordingDrain(_ mono: Int64) -> [RideStore.Fast] {
        if simulated { return [] }
        let on = fasterReadingsEnabled()
        // The check's strike is read here, not from showing() (refreshed only on the next fast tick), so the samples the
        // striking push confirmed never leave; a reading not showing yet stays open for a verdict mid-ride (#1057 r1).
        let c = fastCheckLink
        fastRecording.keep(true, on, fastReads.stop(), c?.stopped(true) ?? false, fastReads.showing())
        fastRecording.keep(false, on, fastPower.stop(), c?.stopped(false) ?? false, fastPower.showing())
        fastRecording.expire(scheduler.nowMs)
        return fastRecording.drain(mono)
    }
    /// Drops every fast sample held for the recording (ride start, a gap or heartbeat tick).
    public func fastRecordingClear() { fastRecording.clear() }
    /// The ride ended: no more offers, and the reads riding mode doesn't hold stop within SHOWN_HOLD_MS.
    public func fastRecordingEnded() { fastRideTickMs = -1; fastRecording.clear() }

    /// The newest 0x71 speed accepted for showing (km/h) and when (nowMs), or nil / -1. Never a recording's input.
    public func fastSpeedKmh() -> Double? { state == .ready ? fastReads.sampleKmh() : nil }
    public func fastSpeedMs() -> Int64 { state == .ready ? fastReads.sampleMs() : -1 }
    /// The newest 0x72 power accepted for showing (W, regen negative) and when (nowMs), or nil / -1. Never a recording's input.
    public func fastPowerW() -> Double? { state == .ready ? fastPower.sampleW() : nil }
    public func fastPowerMs() -> Int64 { state == .ready ? fastPower.sampleMs() : -1 }
    /// The stillness gates' moving evidence from the 0x71 answers (FastSpeedReads.movingKmh), or nil / -1.
    public func fastMovingKmh() -> Double? { state == .ready ? fastReads.movingKmh() : nil }
    public func fastMovingMs() -> Int64 { state == .ready ? fastReads.movingMs() : -1 }
    /// Riding mode's Max share from the 0x71 answers: shown speeds a later push agreed with, since the session opened.
    public func fastSpeedTop(_ sinceMs: Int64) -> Double? { state == .ready ? fastReads.top(sinceMs) : nil }
    /// The tune menu's look at the 0x71 speeds (FastSpeedReads.takePeak): the newest while fresh, or the peak since its last
    /// look when higher; or nil.
    public func takeFastSpeedPeak(_ nowMs: Int64) -> Double? { state == .ready ? fastReads.takePeak(nowMs) : nil }
    /// The link the extra reads run on: ready and signed in (never the simulator).
    private var fastReady: Bool { !simulated && state == .ready && authenticated }
    /// Whether the Lab offers Faster live readings for this scooter: its family is verified by hand
    /// (ModelRegistry.rideReadSpeedKnown; a simulated model too, which never reads) or can be checked (rideReadSpeedToVerify).
    /// `simulated`: the connection is the simulator, whose default UT5 MAX descriptor isn't marked simulated on the
    /// iPhone (only a chosen model's is): it is never checked, so only a family verified by hand offers it there.
    public static func fasterReadingsOffered(_ d: DeviceDescriptor?, simulated: Bool = false) -> Bool {
        ModelRegistry.rideReadSpeedKnown(d) != nil || (!simulated && ModelRegistry.rideReadSpeedToVerify(d) != nil)
    }
    /// This link's check record, for tests and diagnostics (nil where none runs).
    public var fasterVerifyRecord: FastVerify.Record? { fastCheckLink?.record }
    /// This link's check itself, for tests (its descent and fine levels are never stored).
    var fasterVerifyLink: FastVerify.Link? { fastCheckLink }
    /// For tests: whether a faster 0x71 / 0x72 read waits in the queue, and the reads each counted as asked.
    var fastReadQueued: Bool { fastQueued }
    var fastPowerReadQueued: Bool { fastPowerQueued }
    var fastReadsAsked: (speed: Int64, power: Int64) { (fastReads.reads(), fastPower.reads()) }

    /// A write in flight or waiting (every write is the admitted change), a PIN read, a try or a model check.
    private var fastWriteBusy: Bool { mutation != nil || pinReadPending || (test.map { !$0.terminal } ?? false) || discovering }
    /// The one model gate for the faster reads verified by hand, speed and power alike: the 0x71 layout, or nil.
    private func fastLayout() -> [Int]? { ModelRegistry.rideReadSpeed(descriptor) }

    /// The active scooter's check on this link, loaded from this phone's record (FastVerify.PREFIX), or nil where none runs.
    private func fastCheck() -> FastVerify.Link? {
        if let fastCheckLink { return fastCheckLink }
        guard !simulated, let profileId, !profileId.isEmpty, ModelRegistry.rideReadSpeedToVerify(descriptor) != nil else { return nil }
        let link = FastVerify.Link(FastVerify.Record.decode(fasterVerifyLoad(profileId), fasterVerifyVersion))
        fastCheckLink = link
        fastCheckProfile = profileId
        return link
    }
    private static func verdicts(_ r: FastVerify.Record) -> String {
        "\(r.speed.state)/\(r.speed.why)/\(r.power.state)/\(r.power.why)"
    }
    /// Saves the record when it changed: at once for a changed verdict (noted in the connection activity) or when forced
    /// (the end of a link), else at most every fastCheckSaveMs.
    private func fastCheckSave(_ before: String?, force: Bool) {
        guard let c = fastCheckLink, let profile = fastCheckProfile else { return }
        let verdict = before != nil && before != Session.verdicts(c.record)
        let now = scheduler.nowMs
        if !verdict && !force && fastCheckSavedMs >= 0 && now - fastCheckSavedMs < Session.fastCheckSaveMs { return }
        if !c.takeChanged() { return }
        fastCheckSavedMs = now
        fasterVerifySave(profile, c.record.encode())
        if verdict { event(c.record.summary()) }
    }
    /// The link ended: the check keeps what it learned and lets go of this link.
    private func fastCheckEnd() {
        guard let c = fastCheckLink else { return }
        let before = Session.verdicts(c.record)
        c.end()
        fastCheckSave(before, force: true)
        fastCheckLink = nil
        fastCheckProfile = nil
    }
    /// The speed reads' layout and mode for this link: a family verified by hand reads and shows; a scooter being checked
    /// reads at the check's pace and shows nothing; a scooter the check VERIFIED reads and shows (until a disagreement on
    /// this link); a FAILED one, or one with no check, doesn't read.
    private func fastSpeedLayout() -> [Int]? {
        if let verified = fastLayout() { fastReads.showing(true); return verified }
        let toVerify = ModelRegistry.rideReadSpeedToVerify(descriptor)
        guard let toVerify, let c = fastCheck() else { fastReads.showing(true); return nil }
        let shown = c.speedShown()
        fastReads.showing(shown)
        return shown || c.record.speed.open() ? toVerify : nil
    }
    /// Whether the 0x72 reads run on this link, and in which mode: a family verified by hand reads and shows; a scooter
    /// whose power is being checked reads at the check's pace and shows nothing; VERIFIED power reads and shows (until a
    /// disagreement on this link); FAILED power, or no check, doesn't read.
    private func fastPowerSupported() -> Bool {
        if fastLayout() != nil { fastPower.showing(true); return true }
        guard ModelRegistry.rideReadSpeedToVerify(descriptor) != nil, let c = fastCheck() else { fastPower.showing(true); return false }
        let shown = c.powerShown()
        fastPower.showing(shown)
        return shown || c.record.power.open()
    }
    private func fastLink() {
        if fastLinked { return }
        fastLinked = true
        fastRecording.open()
        fastReads.reset(fastSpeedLayout())
        fastPower.reset(fastPowerSupported())
    }
    /// The speed layout again, from the model known now, on this link's reads: when the model becomes known (the serial,
    /// ready) and at a 0x71 reply that finds none. fastLink() can run at the radio before the scooter is identified, and
    /// with faster readings off fastTick() never sets it again, so a moving reply would be no evidence (Android #1032 r2,
    /// F01; rule 1).
    private func fastSpeedModel() { if fastLinked { fastReads.layout(fastSpeedLayout()) } }
    /// A 0x71 or 0x72 reply before the link is ready (the connection's own reads, tracked at the radio): it answers its read
    /// in the trackers as one after ready would, so an answered read never stays counted (Android #1032 r2, F02). Nothing
    /// else here takes it before ready.
    private func fastEarly(_ f: Frame) {
        if f.cmd != FastSpeedReads.CMD && f.cmd != FastPowerReads.CMD { return }
        fastLink()
        let now = scheduler.nowMs, payload = Array(f.data.dropFirst())
        if f.cmd == FastSpeedReads.CMD {
            if !fastReads.supported() { fastSpeedModel() }
            fastReads.answered(f.error, payload, now)
        } else {
            fastPower.answered(f.error, payload, telemetry.currentSignState, now)
        }
    }
    private func postFastTick(_ delayMs: Int64) {
        let session = generation
        scheduler.after(delayMs) { [weak self] in
            guard let self else { return }
            guard self.generation == session, !self.state.isTerminal else { self.fastLoop.stop(); return }
            self.fastTick()
        }
    }
    private func fastTick() {
        let t = scheduler.nowMs
        fastLink()
        fastReads.layout(fastSpeedLayout())
        fastReads.expire(t)
        fastPower.supported(fastPowerSupported())
        fastPower.expire(t)
        if fastQueued && !queue.contains(where: { $0.fast }) { fastQueued = false }
        if fastPowerQueued && !queue.contains(where: { $0.fastPower }) { fastPowerQueued = false }
        let ready = fastReady
        let enabled = fasterReadingsEnabled()
        let wanted = fastReads.wanted(enabled, ready, fastSpeedForeground, t), powerWanted = fastPower.wanted(enabled, ready, fastPowerForeground, t)
        let out = fastReads.outstanding() || fastPower.outstanding(), queued = fastQueued || fastPowerQueued
        if !fastLoop.keep(wanted || powerWanted, out, queued) { fastSummary(ending: true); return }
        // Queued, a read counts as asked only when pump() sends it (its answer is due from then); a read the queue already
        // held (send()'s duplicate check) or refused is no read of ours.
        // The 0x71 read waits while the 0x72 read is queued or out, and the 0x72 read while the 0x71 one is, so they
        // alternate with one extra read on the link at a time; when both are due they take turns (fastSpeedLast). A model
        // being checked (not verified by hand) asks 0x71 only while the read policy still sends it. Neither read goes while
        // another of its opcode is out or waiting for its late answer, ours or another sender's (the battery poll's 0x72, a
        // refresh's 0x71): their replies can't cross (FastSpeedReads.free, FastPowerReads.free; Android #1032).
        let speedAllowed = fastLayout() != nil || (policy?.allowed(.drive) ?? false)
        let speedDue = speedAllowed && !fastQueued && !fastPowerQueued && !fastPower.outstanding() && fastReads.due(wanted, fastWriteBusy, t)
        let powerAllowed = policy?.allowed(.battery) ?? false
        let speedBusy = fastQueued || fastReads.outstanding()
        let powerDue = !fastPowerQueued && fastPower.due(powerWanted, powerAllowed, fastWriteBusy, speedBusy, t)
        if speedDue && (!powerDue || !fastSpeedLast) {
            fastSpeedLast = true
            fastQueued = true
            fastShared = false
            send(.read(.drive), fast: true)
            if fastQueued && !queue.contains(where: { $0.fast }) { fastQueued = false }
        } else if powerDue {
            fastSpeedLast = false
            fastPowerQueued = true
            fastPowerShared = false
            send(.read(.battery), fastPower: true)
            if fastPowerQueued && !queue.contains(where: { $0.fastPower }) { fastPowerQueued = false }
        }
        if t - fastSummaryMs >= Session.fastSummaryEveryMs { fastSummary(ending: false) }
        postFastTick(Session.fastTickMs)
    }
    /// The connection activity's counts (numbers only): once a minute while reading, and when the reads end; with the
    /// check's line while one runs.
    private func fastSummary(ending: Bool) {
        let reads = fastReads.reads() + fastPower.reads(), misses = fastReads.misses() + fastPower.misses()
        fastSummaryMs = scheduler.nowMs
        if reads == fastLoggedReads && misses == fastLoggedMisses { return }
        fastLoggedReads = reads; fastLoggedMisses = misses
        event(fastReads.summary(fastPower))
        if let c = fastCheckLink { event(c.record.summary()) }
    }
    /// A received frame, before telemetry: the pushes' speed and power for the cross-checks, and a 0x71 or 0x72 answer.
    /// False: telemetry doesn't take it (the extra 0x72 read's own answer); an answer shared with the poll's own 0x72, or a
    /// timed-out read's late answer, goes on to telemetry.
    private func fastFrame(_ f: Frame) -> Bool {
        fastLink()
        let now = scheduler.nowMs
        let check = fastCheck()
        let verdicts = check.map { Session.verdicts($0.record) }
        if (f.cmd == 0x91 || f.cmd == 0x92) && f.error == 0 && f.data.count >= (f.cmd == 0x91 ? 4 : 5) {
            let kmh: Double = f.cmd == 0x91 ? Double(f.data[3]) : Double(Int(f.data[3]) | Int(f.data[4]) << 8) / 10.0
            let drops = fastReads.disagreements(), before = fastReads.stop()
            fastReads.pushed(kmh, now)
            fastRecording.speedPush(kmh, now)
            check?.speedReport(kmh, now)
            // A push that drops the chain (it disagreed with the answers) is one answer that didn't agree (judged like
            // one, between two steady reports); a stop it raises reaches the check as one raised by an answer does.
            if let check, fastReads.disagreements() != drops { check.speedDisagreed(now, now) }
            if before != fastReads.stop() { check?.speedStop(fastReads.stop()); fastSummary(ending: true) }
        }
        // Every 0x71 reply: answered() gives it its one possible owner (a timed-out read's late answer never takes the newer
        // read's place; Android #1032), and one nobody here asked for still gives moving evidence (review of #1019, r2 F14).
        if f.cmd == FastSpeedReads.CMD {
            // A reply that finds no layout sets it again from the model known now, so its moving evidence counts with faster
            // readings off too (Android #1032 r2, F01; rule 1).
            if !fastReads.supported() { fastSpeedModel() }
            let before = fastReads.stop(), drops = fastReads.disagreements(), shownBefore = fastReads.sampleMs()
            fastReads.answered(f.error, Array(f.data.dropFirst()), now)
            // A new shown speed waits for the next push in the recording (FastRecording).
            if fastRideRecording && !fastWriteBusy, let shown = fastReads.sampleKmh(), fastReads.sampleMs() != shownBefore {
                fastRecording.offerSpeed(shown, fastReads.answerAskedMs(), fastReads.sampleMs())
            }
            // The check judges each unwrapped answer (shown or not) against the reports either side of it when it was
            // asked after the first and landed before the second; a dropped chain is one that didn't agree, and a stop is
            // evidence. Every answer's byte, sure of its band or not: one under walking pace ends the descent's moving
            // segment (Android #1031).
            if let check, let wire = fastReads.wireKmh() { check.speedRead(wire, fastReads.answerAskedMs()) }
            if let check, let kmh = fastReads.checkKmh() { check.speedAnswer(kmh, fastReads.answerAskedMs(), now) }
            if let check, fastReads.disagreements() != drops { check.speedDisagreed(fastReads.answerAskedMs(), now) }
            if before != fastReads.stop() { check?.speedStop(fastReads.stop()); fastSummary(ending: true) }
            // Its moving evidence reaches a held change at once, as a motion report does (lookAtHeldChange), so a queued
            // Lock is latched closed before that evidence ages out (review of 3fda8f06, F07). After every 0x71 reply, late or
            // not ours too.
            lookAtHeldChange()
        }
        if f.cmd == 0x90 && f.error == 0 && f.data.count > 1,
           let p = FastPowerReads.push(Array(f.data.dropFirst()), telemetry.currentSignState) {
            let before = fastPower.stop()
            fastPower.pushed(p.volts, p.amps, now)
            check?.powerReport(p.volts, p.amps, now)
            // A push can stop the reads (a held answer it disagrees with): the check hears it as from an answer.
            if before != fastPower.stop() { check?.powerStop(FastVerify.Link.why(fastPower.stop())); fastSummary(ending: true) }
            // The push judges the power samples a recording holds (FastRecording).
            fastRecording.powerPush(p.volts, p.amps, now)
        }
        // Every 0x72 reply, its one possible owner (FastPowerReads.reply): the poll's own read's answer (NONE) only resets the
        // faster reads' misses in a row and lets them go again; a faster read's is matched as below. Telemetry takes a shared
        // or a late answer as the poll's would; the faster read's own answer only riding mode.
        if f.cmd == FastPowerReads.CMD {
            let power = fastPower.reply(now)
            let feed = power != .OWN, before = fastPower.stop()
            let payload = Array(f.data.dropFirst())
            let powerShownBefore = fastPower.sampleMs()
            fastPower.answered(f.error, payload, telemetry.currentSignState, now)
            if fastRideRecording && !fastWriteBusy && fastPower.sampleMs() >= 0 && fastPower.sampleMs() != powerShownBefore {
                fastRecording.offerPower(fastPower.sampleVolts(), fastPower.sampleAmps(), fastPower.sampleAskedMs(), fastPower.sampleMs())
            }
            // The check judges every answer of the layout's length to the read out (FastPowerReads shows only those near the
            // push); a stop is its evidence too.
            if let check, power == .OWN || power == .SHARED, before == .NONE, f.error == 0, payload.count == FastPowerReads.LENGTH,
               let s = FastPowerReads.decode(payload, FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, telemetry.currentSignState) {
                check.powerAnswer(s.volts, s.amps, fastPower.askedMs(), now)
            }
            if before != fastPower.stop() { check?.powerStop(FastVerify.Link.why(fastPower.stop())); fastSummary(ending: true) }
            if check != nil { fastCheckSave(verdicts, force: false) }
            return feed
        }
        if check != nil { fastCheckSave(verdicts, force: false) }
        return true
    }
}

/// A scheduler driven by hand, for tests and the simulated scooter.
public final class ManualScheduler: SessionScheduler {
    private var tasks: [(at: Int64, order: Int, work: () -> Void)] = []
    private var counter = 0
    public private(set) var nowMs: Int64
    /// Time slept (sleep(_:)): the awake clock leaves it out.
    private var slept: Int64 = 0
    public var awakeMs: Int64 { nowMs - slept }

    public init(startMs: Int64 = 1_000) { nowMs = startMs }

    /// The device sleeps: the continuous clock jumps, the awake clock doesn't, and nothing runs. Timers due in between
    /// run at the next advance, late, as a woken device runs them.
    public func sleep(_ ms: Int64) { nowMs += ms; slept += ms }

    /// The app is suspended (the device stays awake): both clocks move and nothing runs. Timers due in between run at
    /// the next advance, late, as a resumed app runs them.
    public func suspend(_ ms: Int64) { nowMs += ms }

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
