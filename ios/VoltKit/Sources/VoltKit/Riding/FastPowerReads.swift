// Faster live power (the Lab's Faster live readings switch, with FastSpeedReads): Android's FastPowerReads.java (2.0.8,
// #1006 and #1008), the same rules on one clock (ms). The scooter pushes its home report (0x90, with the battery's voltage
// and current) about once a second; with the switch on, Session also asks for the battery read (0x72) between the ride
// reads (0x71) while riding mode is on screen, and riding mode's power reading shows that power when it is newer than the
// push. It only ever reads, and only feeds what is shown: recordings, charge estimates, the peaks, the power scale and
// every other reading still take the push (and the battery poll) alone.
//
// Measured on a UT5 Ultra X (25852), Dec 8 2026: 0x72's payload is 36 bytes after the status byte, voltage at payload
// bytes 2-5 (mV) and current at 6-9 (mA), both little-endian, the current sign-magnitude (bit 31 set: negative, regen),
// exactly as 0x90 carries them. Other families: the same model gate as the faster speed (ModelRegistry.rideReadSpeed), or
// this scooter's own check (FastVerify).
//
// The rules (the Java's comment has the measurements and the reviews behind each):
// - Wanted only with the switch on, the model gate passed, the link ready, Volt in front and riding mode saying it shows
//   the live readings within SHOWN_HOLD_MS (shown()). Never while a write is in flight, nor while the 0x71 read is queued
//   or out (due()'s writeBusy and speedBusy): the two alternate.
// - One read at a time, no sooner than PERIOD_MS after the previous ask; unanswered ANSWER_TIMEOUT_MS: a miss. A reply's
//   owner is certain as FastSpeedReads' is (Android #1032, rule 2): at most one 0x72 read can own a reply at any time, ours
//   out, ours timed out and waiting FastSpeedReads.Late.LATE_MS for its late answer, or the battery poll's own out or
//   within ANSWER_TIMEOUT_MS + LATE_MS of going (FastSpeedReads.Others). A late answer is never shown; its error status or
//   wrong length still stops these reads, and Session hands it to telemetry as the poll's answer would be (a real battery
//   reading about as fresh as the poll's).
// - Rule 3: the battery poll's own 0x72 (ReadPolicy, which stops asking for a refused optional read, or one silent twice,
//   for the rest of the link) and a faster 0x72 never cross. A faster read never goes while the poll's is out or in its
//   window (due()); the poll's that meets a faster read out joins it (other(): JOIN; its request is registered with the
//   policy then, and the reply is the poll's too: SHARED, LATE_SHARED), and one that meets a faster read waiting for its
//   late answer doesn't go and isn't asked of the policy at all (SKIP). So ReadPolicy hears a 0x72 reply only when the
//   poll's request is its only possible owner (the poll's own read, or a faster read it joined), and a faster-only read's
//   request, refusal, silence or late reply never reaches it (reply(): OWN, LATE_OWN). Failure modes (Android's reviews):
//   a slow poll reply taken as a faster read's and the faster read's refusal as the poll's; the poll's own answer in a
//   faster late window hidden from the policy, which counted it as a silence; a newer faster refusal taken for a lost
//   shared read's late reply; first of all, every 0x72 reply going to the policy (review of #1019, round 2, F13).
// - Rule 4: any 0x72 reply resets the misses in a row (answered() takes every one, the poll's included).
// - An answer is used only with a push at most PUSH_FRESH_MS old to anchor it, and only when it agrees with that push
//   (agrees()). One that doesn't is held back, not shown: if the next push lands near it, it was early news; if not, the
//   decoding can't be trusted and the use stops (DISAGREES). An answer asked before the latest push never shows over it.
// - It stops for the rest of the link after MISSES_TO_STOP misses in a row, an error status, an answer whose length isn't
//   LENGTH, or a disagreement. Each stop ends the power reads only; the speed reads go on, and the other way round.
// - Checking (FastVerify): the same reads and stops, at FastVerify.VERIFY_PERIOD_MS, and nothing is shown (sampleW() is
//   nil); Session hands each answer to the check.

public final class FastPowerReads {
    public static let CMD = 0x72
    /// The Ultra X's 0x72 payload after the status byte, and where its voltage (mV) and current (mA) sit in it.
    public static let LENGTH = 36, VOLTAGE_AT = 2, CURRENT_AT = 6
    /// The same places in the home report's payload (0x90; Telemetry's home report).
    public static let PUSH_VOLTAGE_AT = 8, PUSH_CURRENT_AT = 12
    public static let PERIOD_MS: Int64 = 350
    public static let ANSWER_TIMEOUT_MS: Int64 = 1000
    public static let MISSES_TO_STOP = 3
    /// Riding mode's "the live readings are showing" (shown()) counts this long, as FastSpeedReads.SHOWN_HOLD_MS.
    public static let SHOWN_HOLD_MS: Int64 = FastSpeedReads.SHOWN_HOLD_MS
    /// An answer needs a push at most this old to anchor it (pushes come about once a second; one may be missed).
    public static let PUSH_FRESH_MS: Int64 = 2500
    /// A push's reading may be this much older than its landing.
    public static let PUSH_LAG_MS: Int64 = 200
    /// How far an answer may sit from a push (agrees()): AGREE_A amps plus AGREE_A_PER_S per second between them, and
    /// AGREE_V volts plus AGREE_V_PER_S.
    public static let AGREE_A = 15.0, AGREE_A_PER_S = 80.0, AGREE_V = 5.0, AGREE_V_PER_S = 5.0

    /// One decoded battery reading: volts, signed amps (regen negative) and their product.
    public struct Sample: Equatable, Sendable {
        public let volts: Double, amps: Double, watts: Double
        public init(_ volts: Double, _ amps: Double) { self.volts = volts; self.amps = amps; watts = volts * amps }
    }

    private var isSupported = false, isOutstanding = false, isShared = false
    private let late = FastSpeedReads.Late()
    /// The battery poll's own 0x72 reads that went with nothing of ours out or waiting (other()).
    private let polls = FastSpeedReads.Others(FastPowerReads.ANSWER_TIMEOUT_MS)
    private var askedAt: Int64 = -1, shownMs: Int64 = -1
    private var missesInRow = 0
    private var readCount: Int64 = 0, answerCount: Int64 = 0, missCount: Int64 = 0
    private var stopped: FastSpeedReads.Stop = .NONE
    /// Showing (a verified family or scooter) at PERIOD_MS, or checking: nothing shown, at the check's pace (showing()).
    private var show = true
    private var period: Int64 = FastPowerReads.PERIOD_MS
    private var sampleWatts = Double.nan
    private var sampleAt: Int64 = -1
    /// The shown sample's volts, signed amps and ask time (FastRecording records the pair, never the power).
    private var sampleV = Double.nan, sampleA = Double.nan
    private var sampleAskAt: Int64 = -1
    /// The latest push (volts, signed amps) and when it landed, or -1.
    private var pushV = Double.nan, pushA = Double.nan
    private var pushMs: Int64 = -1
    /// An answer that disagreed with its push, held until the next push judges it: when it was asked, or -1 for none.
    private var heldV = Double.nan, heldA = Double.nan
    private var heldAskMs: Int64 = -1, heldMs: Int64 = -1

    public init() {}

    /// A new link (or none): everything starts again; supported is the model gate.
    public func reset(_ supported: Bool) {
        isSupported = supported
        isOutstanding = false; isShared = false; late.clear(); polls.clear(); askedAt = -1; missesInRow = 0; readCount = 0; answerCount = 0; missCount = 0
        stopped = .NONE
        sampleWatts = .nan; sampleAt = -1; pushV = .nan; pushA = .nan; pushMs = -1; clearHeld()
    }
    /// The model became known (or changed) on this link, keeping the counts.
    public func supported(_ supported: Bool) {
        if isSupported == supported { return }
        isSupported = supported
        sampleWatts = .nan; sampleAt = -1; clearHeld()
    }
    public func supported() -> Bool { isSupported }
    /// Showing (sampleW() offered) rather than checking.
    public func showing() -> Bool { show }
    /// Showing (PERIOD_MS, sampleW() offered) or checking (FastVerify.VERIFY_PERIOD_MS, nothing shown).
    public func showing(_ show: Bool) {
        self.show = show
        period = show ? FastPowerReads.PERIOD_MS : Swift.max(FastPowerReads.PERIOD_MS, FastVerify.VERIFY_PERIOD_MS)
    }

    /// Riding mode shows the live readings (its refresh).
    public func shown(_ nowMs: Int64) { shownMs = nowMs }

    /// The scooter pushed its home report: volts and signed amps. A reading held back for disagreeing is judged here: near
    /// this push it was early news, else the use stops (DISAGREES).
    public func pushed(_ volts: Double, _ amps: Double, _ nowMs: Int64) {
        if !volts.isFinite || !amps.isFinite || volts <= 0 { return }
        if heldAskMs >= 0 && nowMs >= heldMs {
            let span: Int64 = Swift.max(0, nowMs - heldAskMs) + FastPowerReads.PUSH_LAG_MS
            let near = FastPowerReads.agrees(heldV, heldA, volts, amps, span)
            clearHeld()
            if !near && stopped == .NONE { stopped = .DISAGREES; sampleWatts = .nan; sampleAt = -1 }
        }
        pushV = volts; pushA = amps; pushMs = nowMs
    }

    /// Whether reads should run now (before the write, speed and cadence checks of due()).
    public func wanted(_ enabled: Bool, _ ready: Bool, _ foreground: Bool, _ nowMs: Int64) -> Bool {
        enabled && isSupported && stopped == .NONE && ready && foreground
            && shownMs >= 0 && nowMs >= shownMs && nowMs - shownMs <= FastPowerReads.SHOWN_HOLD_MS
    }

    /// Whether to ask for a 0x72 now. allowed: the read policy still sends 0x72 on this link; speedBusy: the 0x71 read is
    /// queued or out. Never while another 0x72 read is out or waiting (free()).
    public func due(_ wanted: Bool, _ allowed: Bool, _ writeBusy: Bool, _ speedBusy: Bool, _ nowMs: Int64) -> Bool {
        if !wanted || !allowed || writeBusy || speedBusy || !free(nowMs) { return false }
        return askedAt < 0 || nowMs - askedAt >= period
    }
    /// A read went to the radio (Session.pump). shared: the battery poll's own 0x72 joined it in the queue.
    public func asked(_ nowMs: Int64, _ shared: Bool) { isOutstanding = true; isShared = shared; askedAt = nowMs; readCount += 1 }
    public func outstanding() -> Bool { isOutstanding }
    /// When the latest read was asked (-1: none yet): the check judges its answer only between the reports around it.
    public func askedMs() -> Int64 { askedAt }
    /// The battery poll's own 0x72 joined the read already out (Session.pump): its answer goes to the readings too.
    public func share() { if isOutstanding { isShared = true } }
    /// True while the read out is shared with the battery poll: its answer then also goes to the readings as before.
    public func shared() -> Bool { isOutstanding && isShared }
    /// Whether no 0x72 read is out or waiting for its late answer, ours or the battery poll's (rules 2 and 3).
    public func free(_ nowMs: Int64) -> Bool { !isOutstanding && late.waiting(nowMs) == nil && !polls.busy(nowMs) }
    /// The battery poll's own 0x72 (or another sender's) reaches the radio (Session.pump): JOIN while a faster read is out
    /// (it doesn't go; the read out is shared, and the poll's request is registered with the policy), SKIP while one waits
    /// for its late answer (it doesn't go, and nothing is asked of the policy), else SEND (it goes, and the faster reads wait
    /// for its reply or its window).
    public func other(_ nowMs: Int64) -> FastSpeedReads.Other {
        if isOutstanding { share(); return .JOIN }
        if skips(nowMs) { return .SKIP }
        polls.sent(nowMs)
        return .SEND
    }
    /// Whether another sender's 0x72 reaching the radio now would be skipped (other(): a faster read waits for its late
    /// answer). Android's compatibility check asks first, so a read that doesn't go is never its attempt (review of 692bf814,
    /// F03; on the iPhone the check's reads never meet other(), see Session.pump).
    public func skips(_ nowMs: Int64) -> Bool { !isOutstanding && late.waiting(nowMs) != nil }

    /// An unanswered read past ANSWER_TIMEOUT_MS is a miss; true when this call counted one. It waits for its late answer
    /// (FastSpeedReads.Late), and no 0x72 read goes meanwhile (free(), other()).
    @discardableResult
    public func expire(_ nowMs: Int64) -> Bool {
        if !isOutstanding || nowMs - askedAt < FastPowerReads.ANSWER_TIMEOUT_MS { return false }
        let joined = isShared
        isOutstanding = false; isShared = false; missCount += 1
        late.timedOut(nowMs, joined, askedAt)
        missesInRow += 1
        if missesInRow >= FastPowerReads.MISSES_TO_STOP && stopped == .NONE { stopped = .MISSES }
        return true
    }

    /// Whose a 0x72 reply landing now is, before answered() takes it (Session routes it by this).
    public enum Reply: Sendable {
        /// Not a faster read's: the battery poll's own (or another sender's), or nobody's.
        case NONE
        /// The faster read out, the poll not joined.
        case OWN
        /// The faster read out, the poll's own 0x72 joined to it.
        case SHARED
        /// A timed-out faster read's late answer, the poll not joined.
        case LATE_OWN
        /// A timed-out read's late answer, the poll joined to it.
        case LATE_SHARED
        /// A faster read's alone: the read policy (the battery poll's suppression) never hears it.
        public var own: Bool { self == .OWN || self == .LATE_OWN }
    }
    /// Whose the 0x72 reply landing now is, its one possible owner: a timed-out read's late answer, the read out's, or NONE.
    public func reply(_ nowMs: Int64) -> Reply {
        if let joined = late.waiting(nowMs) { return joined ? .LATE_SHARED : .LATE_OWN }
        return !isOutstanding ? .NONE : isShared ? .SHARED : .OWN
    }

    /// Every 0x72 reply: status, the payload after it and the current's separate sign state (Telemetry's, or nil). Any reply
    /// resets the misses in a row (rule 4). Matched as reply() says: a late answer is never shown, but its error status or
    /// wrong length stops these reads; one that isn't a faster read's (NONE) answers the poll's own read and is not ours
    /// otherwise. Returns the reading it accepted for showing, or nil.
    @discardableResult
    public func answered(_ status: Int, _ payload: [UInt8], _ signState: Int?, _ nowMs: Int64) -> Sample? {
        missesInRow = 0
        if late.take(nowMs) != nil {
            if stopped == .NONE && isSupported {
                if status != 0 { stopped = .REFUSED } else if payload.count != FastPowerReads.LENGTH { stopped = .LAYOUT }
            }
            return nil
        }
        if !isOutstanding { polls.answered(nowMs); return nil }
        isOutstanding = false; isShared = false; answerCount += 1
        if stopped != .NONE || !isSupported { return nil }
        if status != 0 { stopped = .REFUSED; return nil }
        if payload.count != FastPowerReads.LENGTH { stopped = .LAYOUT; return nil }
        guard let s = FastPowerReads.decode(payload, FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, signState) else { return nil }
        let askMs = Swift.min(askedAt, nowMs)
        if pushMs < 0 || nowMs < pushMs || nowMs - pushMs > FastPowerReads.PUSH_FRESH_MS { return nil }
        // On the wheel's clock the scooter read this answer between its ask and now, and the push up to PUSH_LAG_MS before
        // it landed: the most time between them.
        let span: Int64 = Swift.max(nowMs - pushMs + FastPowerReads.PUSH_LAG_MS, pushMs - askMs)
        if !FastPowerReads.agrees(s.volts, s.amps, pushV, pushA, span) {
            if heldAskMs < 0 { heldV = s.volts; heldA = s.amps; heldAskMs = askMs; heldMs = nowMs }
            return nil
        }
        // Asked before the latest push landed, it is no newer than that push: never shown over it.
        if pushMs > askMs { return nil }
        sampleWatts = s.watts; sampleAt = nowMs; sampleV = s.volts; sampleA = s.amps; sampleAskAt = askMs
        return s
    }

    /// Volts and signed amps at these payload offsets (4 bytes each, little-endian; mV and mA, the current sign-magnitude
    /// with Telemetry's rule), or nil when the payload is too short or the voltage is 0 (absent).
    public static func decode(_ payload: [UInt8]?, _ voltageAt: Int, _ currentAt: Int, _ signState: Int?) -> Sample? {
        guard let payload, voltageAt >= 0, currentAt >= 0, payload.count >= voltageAt + 4, payload.count >= currentAt + 4 else { return nil }
        let mv = le32(payload, voltageAt)
        if mv == 0 { return nil }
        let ma = Telemetry.signedMagnitude(le32(payload, currentAt), 0x8000_0000, signState)
        return Sample(Double(mv) / 1000.0, Double(ma) / 1000.0)
    }
    /// A home report's (0x90) voltage and current, payload after the status byte, or nil (absent or too short).
    public static func push(_ payload: [UInt8]?, _ signState: Int?) -> Sample? {
        decode(payload, PUSH_VOLTAGE_AT, PUSH_CURRENT_AT, signState)
    }
    private static func le32(_ b: [UInt8], _ at: Int) -> Int64 {
        let b0 = Int64(b[at]), b1 = Int64(b[at + 1]) << 8
        let b2 = Int64(b[at + 2]) << 16, b3 = Int64(b[at + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    /// Whether a reading (volts, amps) sits where a push spanMs apart allows: AGREE_A/AGREE_V plus their rates.
    public static func agrees(_ volts: Double, _ amps: Double, _ pushVolts: Double, _ pushAmps: Double, _ spanMs: Int64) -> Bool {
        let s = Double(Swift.max(0, spanMs)) / 1000.0
        let ampsOk: Bool = Swift.abs(amps - pushAmps) <= AGREE_A + AGREE_A_PER_S * s
        let voltsOk: Bool = Swift.abs(volts - pushVolts) <= AGREE_V + AGREE_V_PER_S * s
        return ampsOk && voltsOk
    }

    private func clearHeld() { heldV = .nan; heldA = .nan; heldAskMs = -1; heldMs = -1 }

    /// The latest power accepted for showing (W; regen negative), or nil: none, stopped, checking, or nothing on this link.
    public func sampleW() -> Double? { show && stopped == .NONE && sampleAt >= 0 ? sampleWatts : nil }
    public func sampleMs() -> Int64 { show && stopped == .NONE ? sampleAt : -1 }
    /// The shown sample's volts and signed amps (Telemetry's current_a convention for this payload and sign state) and when
    /// it was asked; meaningful only while sampleMs() is not -1.
    public func sampleVolts() -> Double { sampleV }
    public func sampleAmps() -> Double { sampleA }
    public func sampleAskedMs() -> Int64 { sampleAskAt }
    public func stop() -> FastSpeedReads.Stop { stopped }
    public func reads() -> Int64 { readCount }
    public func answers() -> Int64 { answerCount }
    public func misses() -> Int64 { missCount }
}
