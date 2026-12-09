// Faster live readings (Lab; on unless switched off, 2.0.8): Android's FastSpeedReads.java (#996 r5, #1008), the same rules on one
// clock (ms). The scooter pushes its ride report (0x92) about once a second; with the switch on, Session also asks for
// the ride read (0x71) between pushes while riding mode is on screen, and riding mode shows that speed when it is newer
// than the push. It only ever reads, and only feeds what is shown: recordings, the range estimate and every other reading
// still take the pushed speed alone.
//
// Measured on a UT5 Ultra X (25852), Dec 8 2026: pushes every 1065 ms (median); 0x71 answered in 150 ms (median, max
// 454 ms), 14 bytes, byte 0 the speed x10 km/h mod 256 (one byte that wraps every 25.6 km/h; byte 1 is not a high byte).
// Other families: ModelRegistry.rideReadSpeed (none known yet).
//
// The rules (the Java's comment has the reviews behind each):
// - Wanted only with the switch on, a known layout, the link ready, Volt in front and a screen that shows the live speed
//   saying so within SHOWN_HOLD_MS (shown()). Never while a write is in flight (due()'s writeBusy).
// - One read at a time: the next is asked when the previous answer lands, no sooner than PERIOD_MS after the previous ask,
//   or once it has gone ANSWER_TIMEOUT_MS unanswered (a miss) and its late window has closed (below).
// - The scooter's answers carry no sequence number, so a reply is used only when its owner is certain (Android #1032,
//   rule 2; one read in flight, and no new read while an older one's late window is open). At most one 0x71 read can own
//   a reply at any time: ours out; ours timed out and waiting Late.LATE_MS for its late answer; or another sender's (a
//   diagnostics refresh's, the connection's probe) out or within ANSWER_TIMEOUT_MS + LATE_MS of going (Others). Ours waits
//   until that read's reply lands or its window closes (free()); another sender's that meets ours out joins it and one that
//   meets our late window doesn't go (other(); Session.pump), so replies never cross.
//   - The read out's answer is shown under the rules below. A late answer is never shown, never a reference, never Max's
//     and never the check's judged answer; its stops (an error status, a wrong length) count, and its byte goes to the
//     check's speedRead with its own read's ask time. A reply when nothing of ours is out or waiting (another sender's, or
//     beyond every window) is nobody's here: never shown, never a stop, nothing for the check.
// - Rule 1: every reply whose byte isn't 0 is the stillness gates' moving evidence whenever it lands: the read out's, a
//   late one, another sender's or nobody's, and after any stop or with the reads no longer wanted (answered() records it
//   before anything else; Session hands every 0x71 reply to answered() and looks at a held change after each one).
// - Rule 4: any reply resets the misses in a row (the scooter is answering), late or not ours too.
// - Each answer is unwrapped by WINDOWS around the latest push (PUSH_FRESH_MS) and the chain's last SURE answer
//   (CONTINUITY_MS), intersected: sure only when exactly one candidate (wire + 25.6 x k) fits; two or more: unsure, never
//   shown, never a reference; none: the answers disagree with the push or the chain, which is dropped.
// - Each push checks the chain at once; an answer asked before the latest push landed is never shown over it.
// - Max takes a shown speed only once the next push agrees with it (pushed(), top()), never one from before the riding
//   session opened.
// - The stillness gates take moving evidence from every reply whose wire byte isn't 0 (moving()), kept through a
//   refused, dropped or disagreeing read and a stop until it ages out (rule 1 above).
// - It stops for the rest of the link after MISSES_TO_STOP misses in a row (no reply at all between them), an error
//   status, an answer whose length doesn't match the layout, or DISAGREES_TO_STOP pushes in a row that disagree (each
//   push counts once).
// - Verifying (FastVerify; a family not verified by hand, while this scooter's check runs): the same reads and stops, at
//   FastVerify.VERIFY_PERIOD_MS, and no fast evidence at all: nothing shown, no Max, no moving evidence for the stillness
//   gates (showing(false): the byte isn't known to be the speed yet, so no reply is evidence of anything). The check takes every answer exactly one band fits (checkKmh(), shown or not) and each push
//   the answers disagreed with (disagreements()) as one that didn't agree; its verdict rests on those statistics.

public final class FastSpeedReads {
    /// The Lab switch (app_settings; travels in a backup: PrefsRegistry.App.fasterLiveReadings). On when absent (the owner,
    /// Dec 8 2026); an explicit off stays off.
    public static let KEY = "faster_live_readings"
    /// KEY's value when absent: every reader of KEY (Session's switch, the Lab's row, PrefsRegistry's fallback) uses it.
    public static let DEFAULT_ON = true
    public static let CMD = 0x71
    public static let PERIOD_MS: Int64 = 300
    public static let ANSWER_TIMEOUT_MS: Int64 = 1000
    public static let MISSES_TO_STOP = 3
    /// A screen's "the live speed is showing" (shown()) counts this long.
    public static let SHOWN_HOLD_MS: Int64 = 1500
    /// One byte of speed x 10 wraps every 256 tenths.
    public static let WRAP_KMH = 25.6
    /// The chain's last sure answer is a reference this long (answers land about 300 ms apart).
    public static let CONTINUITY_MS: Int64 = 1500
    /// A push is a reference this long (pushes come about once a second).
    public static let PUSH_FRESH_MS: Int64 = 1500
    /// How far the speed can move between two readings (window(), reachKmh()): REACH_KMH for the byte's steps and the
    /// scooter's own measurement, plus a strong launch or hard braking per second.
    public static let REACH_KMH = 4.0, RISE_KMH_PER_S = 25.0, FALL_KMH_PER_S = 35.0
    /// A push's speed may be up to this old when it lands.
    public static let PUSH_LAG_MS: Int64 = 200
    /// Pushes in a row that disagree with the answers before the faster readings stop for the link (a wrong layout).
    public static let DISAGREES_TO_STOP = 3

    public enum Stop: String, Sendable { case NONE, MISSES, REFUSED, LAYOUT, DISAGREES }

    private var speedLayout: [Int]?
    private var isOutstanding = false
    private let late = Late()
    private let others = Others(FastSpeedReads.ANSWER_TIMEOUT_MS)
    private var askedMs: Int64 = -1, shownMs: Int64 = -1
    private var missesInRow = 0
    private var readCount: Int64 = 0, answerCount: Int64 = 0, missCount: Int64 = 0
    private var stopped: Stop = .NONE
    private var sample = Double.nan
    private var sampleAtMs: Int64 = -1
    /// The latest push's speed and time, or -1.
    private var pushKmh = Double.nan
    private var pushMs: Int64 = -1
    /// The chain's last sure answer, unwrapped (the next one's reference), when it was asked and when it landed, or -1.
    private var readKmh = Double.nan
    private var readMs: Int64 = -1, readAskMs: Int64 = -1
    /// Disagreeing pushes in a row, the latest push counted in it (-1: none), and whether an answer agreed with the latest push.
    private var disagreeRun = 0
    private var disagreePushMs: Int64 = -1
    private var pushAgreed = false
    /// The highest speed shown since the latest push (Max takes it once the next push agrees), when it was asked and landed.
    private var peakKmh = Double.nan
    private var peakAskMs: Int64 = -1, peakMs: Int64 = -1
    /// Max's share (top()): the highest agreed peak that landed at or after topSinceMs (-1: nobody asked yet).
    private var topKmh = Double.nan
    /// The tune menu's share (takePeak()): the highest speed shown since its last look, and when it landed; NaN and -1 for
    /// none (Android #1027).
    private var lookKmh = Double.nan
    private var lookMs: Int64 = -1
    private var topSinceMs: Int64 = -1
    /// The stillness gates' moving evidence (moving()): the latest answer whose wire byte wasn't 0, at least this fast.
    private var movingAt = Double.nan
    private var movingAtMs: Int64 = -1
    /// Showing (the Ultra X family, or a scooter FastVerify VERIFIED) at PERIOD_MS, or verifying: at the check's pace, and
    /// no fast evidence at all leaves (sampleKmh(), movingKmh(), top() are nil; nothing is recorded for them).
    private var show = true
    private var period: Int64 = FastSpeedReads.PERIOD_MS
    /// For FastVerify: the latest answer's speed when exactly one band fits (NaN otherwise), and the pushes that disagreed.
    private var checkAt = Double.nan, wireAt = Double.nan
    private var disagreementCount: Int64 = 0, answerAskedAt: Int64 = -1

    public init() {}

    /// A new link (or none): everything starts again with this model's layout (ModelRegistry.rideReadSpeed; nil: none).
    public func reset(_ layout: [Int]?) {
        speedLayout = layout
        isOutstanding = false; late.clear(); others.clear(); askedMs = -1; missesInRow = 0; readCount = 0; answerCount = 0
        missCount = 0; stopped = .NONE
        sample = .nan; sampleAtMs = -1; pushKmh = .nan; pushMs = -1; drop(); unlook()
        disagreeRun = 0; disagreePushMs = -1; pushAgreed = false; peakKmh = .nan; movingAt = .nan; movingAtMs = -1
        checkAt = .nan; wireAt = .nan; disagreementCount = 0
    }
    /// The model became known (or changed) on this link: its layout, keeping the counts.
    public func layout(_ layout: [Int]?) {
        if speedLayout == layout { return }
        speedLayout = layout
        sample = .nan; sampleAtMs = -1; peakKmh = .nan; drop(); unlook()
    }
    public func supported() -> Bool { speedLayout != nil }
    /// Showing (PERIOD_MS; the fast evidence offered) or verifying (FastVerify.VERIFY_PERIOD_MS; none offered or kept). A
    /// change either way starts the shown evidence again, so nothing read while verifying is ever shown or held as Max. The
    /// stillness gates' moving evidence is only ever taken while showing, and a change to verifying (a strike) keeps it until
    /// it ages out, as a stop does.
    public func showing(_ show: Bool) {
        if show != self.show { sample = .nan; sampleAtMs = -1; peakKmh = .nan; topKmh = .nan; unlook() }
        self.show = show
        period = show ? FastSpeedReads.PERIOD_MS : FastVerify.VERIFY_PERIOD_MS
    }
    public func showing() -> Bool { show }
    public func periodMs() -> Int64 { period }

    /// A screen showing the live speed says so (riding mode's refresh).
    public func shown(_ nowMs: Int64) { shownMs = nowMs }
    /// The scooter pushed its ride report: speed in km/h.
    public func pushed(_ kmh: Double, _ nowMs: Int64) {
        if !kmh.isFinite || kmh < 0 { return }
        // The previous push ends: one an answer agreed with, and none disagreed with, ends a run of disagreeing pushes.
        if pushMs >= 0 && pushAgreed && disagreePushMs != pushMs { disagreeRun = 0 }
        pushAgreed = false
        pushKmh = kmh; pushMs = nowMs
        // The chain's last sure answer must be in this push's window: else it is dropped and its sample no longer shown.
        if chain(nowMs) && !FastSpeedReads.inside(kmh, FastSpeedReads.window(readKmh, readAskMs, readMs, nowMs - FastSpeedReads.PUSH_LAG_MS, nowMs)) {
            _ = disagrees()
        }
        // Max takes the highest shown speed since the previous push once this push agrees with it (top()).
        if peakKmh.isFinite && FastSpeedReads.inside(kmh, FastSpeedReads.window(peakKmh, peakAskMs, peakMs, nowMs - FastSpeedReads.PUSH_LAG_MS, nowMs))
            && topSinceMs >= 0 && peakMs >= topSinceMs {
            topKmh = topKmh.isFinite ? Swift.max(topKmh, peakKmh) : peakKmh
        }
        peakKmh = .nan
    }

    /// Whether reads should run now (before the write and cadence checks of due()).
    public func wanted(_ enabled: Bool, _ ready: Bool, _ foreground: Bool, _ nowMs: Int64) -> Bool {
        enabled && speedLayout != nil && stopped == .NONE && ready && foreground
            && shownMs >= 0 && nowMs >= shownMs && nowMs - shownMs <= FastSpeedReads.SHOWN_HOLD_MS
    }

    /// Whether to ask for a 0x71 now.
    public func due(_ wanted: Bool, _ writeBusy: Bool, _ nowMs: Int64) -> Bool {
        if !wanted || writeBusy || !free(nowMs) { return false }
        return askedMs < 0 || nowMs - askedMs >= period
    }
    /// Whether no 0x71 read is out or waiting for its late answer, ours or another sender's: a read asked now is then the only
    /// one that can own the next reply (Android #1032, rule 2).
    private func free(_ nowMs: Int64) -> Bool { !isOutstanding && late.waiting(nowMs) == nil && !others.busy(nowMs) }
    /// A read went to the radio (Session.pump, through send()): its answer is due within ANSWER_TIMEOUT_MS.
    public func asked(_ nowMs: Int64) { isOutstanding = true; askedMs = nowMs; readCount += 1 }
    /// A queued read reaches the radio (Session.pump): it goes, and counts as asked, only while reads are still wanted
    /// (wanted(): riding mode on screen, Volt in front, the switch on, the link ready), no write started since it was queued
    /// and no other 0x71 read is out or waiting (free()). True when it goes; a dropped one leaves nothing outstanding and no
    /// read counted (review of #1019, F06; Android #1027, #1032).
    public func send(_ wanted: Bool, _ writeBusy: Bool, _ nowMs: Int64) -> Bool {
        if !wanted || writeBusy || !free(nowMs) { return false }
        asked(nowMs)
        return true
    }
    public func outstanding() -> Bool { isOutstanding }
    /// What another sender's read does at the radio (other()).
    public enum Other: Sendable {
        /// Ours is out: it doesn't go, and our reply answers both (Session hands every reply to every reader).
        case JOIN
        /// Ours waits for its late answer: it doesn't go (a reply could then be either's).
        case SKIP
        /// Nothing of ours out or waiting: it goes, and ours waits for its reply or its window (free()).
        case SEND
    }
    /// Another sender's 0x71 (a diagnostics refresh's, the connection's probe) reaches the radio (Session.pump).
    public func other(_ nowMs: Int64) -> Other {
        if isOutstanding { return .JOIN }
        if skips(nowMs) { return .SKIP }
        others.sent(nowMs)
        return .SEND
    }
    /// Whether another sender's 0x71 reaching the radio now would be skipped (other(): ours waits for its late answer).
    /// Android's compatibility check asks first, so a read that doesn't go is never its attempt (review of 692bf814, F03;
    /// on the iPhone the check's reads never meet other(), see Session.pump).
    public func skips(_ nowMs: Int64) -> Bool { !isOutstanding && late.waiting(nowMs) != nil }

    /// An unanswered read past ANSWER_TIMEOUT_MS is a miss; true when this call counted one. It waits Late.LATE_MS for its
    /// late answer, and no read goes meanwhile (free()).
    @discardableResult
    public func expire(_ nowMs: Int64) -> Bool {
        if !isOutstanding || nowMs - askedMs < FastSpeedReads.ANSWER_TIMEOUT_MS { return false }
        isOutstanding = false; missCount += 1
        late.timedOut(nowMs, false, askedMs)
        missesInRow += 1
        if missesInRow >= FastSpeedReads.MISSES_TO_STOP && stopped == .NONE { stopped = .MISSES }
        return true
    }

    /// Every 0x71 reply: status and the payload after it. First, whoever it is from: a byte that isn't 0 is moving evidence
    /// (rule 1) and the misses in a row start again (rule 4). Then its one possible owner (rule 2): a timed-out read's late
    /// answer (its stops count, its byte goes to the check, nothing is shown), else the read out's answer (shown or counted as
    /// below), else nobody's here (another sender's read, which it answers, or none). Returns the speed it accepted for
    /// showing (unwrapped), or nil.
    @discardableResult
    public func answered(_ status: Int, _ payload: [UInt8], _ nowMs: Int64) -> Double? {
        // Cleared for every reply: one nobody here asked for hands FastVerify nothing, never the previous answer's.
        checkAt = .nan; wireAt = .nan
        missesInRow = 0
        let wireByte = status == 0 ? FastSpeedReads.speed(speedLayout, payload) : nil
        // A byte that isn't 0 means the wheel turns, whatever the band, sure or not, whoever's and whenever (the stillness
        // gates' evidence), while the byte is known to be the speed (showing; verifying offers no evidence at all).
        if let w = wireByte, w > 0 && show { movingAt = w; movingAtMs = nowMs }
        if let timedOut = late.take(nowMs) {
            guard stopped == .NONE, speedLayout != nil else { return nil }
            if status != 0 { stopped = .REFUSED; return nil }
            guard let wire = wireByte else { stopped = .LAYOUT; return nil }
            // FastVerify's raw-byte look (speedRead) takes it, with its own read's ask time; it is judged no further.
            wireAt = wire; answerAskedAt = Swift.min(timedOut.askedMs, nowMs)
            return nil
        }
        if !isOutstanding { others.answered(nowMs); return nil }
        isOutstanding = false; answerCount += 1; answerAskedAt = Swift.min(askedMs, nowMs)
        guard stopped == .NONE, speedLayout != nil else { return nil }
        if status != 0 { stopped = .REFUSED; return nil }
        guard let wire = wireByte else { stopped = .LAYOUT; return nil }
        wireAt = wire
        let askMs = Swift.min(askedMs, nowMs)
        let chained = chain(nowMs) && nowMs > readMs
        let push = pushMs >= 0 && pushMs <= nowMs && nowMs - pushMs <= FastSpeedReads.PUSH_FRESH_MS
        if !chained && !push { drop(); return nil }
        // Where the speed can be when this answer was read: the push's window and the last sure answer's, intersected.
        var low = 0.0, high = Double.infinity
        if chained {
            let w = FastSpeedReads.window(readKmh, readAskMs, readMs, askMs, nowMs)
            low = Swift.max(low, w[0]); high = Swift.min(high, w[1])
        }
        if push {
            let w = FastSpeedReads.window(pushKmh, pushMs - FastSpeedReads.PUSH_LAG_MS, pushMs, askMs, nowMs)
            low = Swift.max(low, w[0]); high = Swift.min(high, w[1])
        }
        var found = 0
        var kmh = Double.nan
        var k = 0
        while wire + FastSpeedReads.WRAP_KMH * Double(k) <= high {
            let c = FastSpeedReads.tenths(wire + FastSpeedReads.WRAP_KMH * Double(k))
            k += 1
            if c < low { continue }
            found += 1; kmh = c
        }
        if found == 0 { return push ? disagrees() : dropped() }
        if push { pushAgreed = true }
        // Two bands or more fit: unsure, not shown, and not a reference (the last sure answer stays the chain's).
        if found > 1 { return nil }
        if kmh > 0 && show { movingAt = Swift.max(wire, kmh); movingAtMs = nowMs }
        readKmh = kmh; readMs = nowMs; readAskMs = askMs
        // The check judges every answer exactly one band fits, shown or not (verifying, or asked before the latest push).
        checkAt = kmh
        // Not shown when it was asked before the latest push landed (no newer than it), nor while verifying.
        if (pushMs >= 0 && pushMs > askMs) || !show { return nil }
        sample = kmh; sampleAtMs = nowMs
        if !(kmh <= peakKmh) { peakKmh = kmh; peakAskMs = askMs; peakMs = nowMs }
        // An aged peak gives way to any newer answer, so a later crossing still counts at the next look.
        if !(kmh <= lookKmh) || lookMs < 0 || !FastSpeedReads.fresh(lookMs, nowMs) { lookKmh = kmh; lookMs = nowMs }
        return kmh
    }

    /// Whether the chain's last sure answer is still a reference.
    private func chain(_ nowMs: Int64) -> Bool { readMs >= 0 && nowMs >= readMs && nowMs - readMs <= FastSpeedReads.CONTINUITY_MS }
    /// Where the speed can be at a reading taken between fromMs and toMs, given kmh read between refFromMs and refToMs:
    /// [low, high]. REACH_KMH plus the most RISE_KMH_PER_S or FALL_KMH_PER_S can move it over the longest time between the
    /// two, either way round. No slope: the rate may turn from a full launch to full braking at any moment.
    public static func window(_ kmh: Double, _ refFromMs: Int64, _ refToMs: Int64, _ fromMs: Int64, _ toMs: Int64) -> [Double] {
        let after = Double(Swift.max(0, toMs - refFromMs)) / 1000.0, before = Double(Swift.max(0, refToMs - fromMs)) / 1000.0
        let down: Double = Swift.max(FALL_KMH_PER_S * after, RISE_KMH_PER_S * before)
        let up: Double = Swift.max(RISE_KMH_PER_S * after, FALL_KMH_PER_S * before)
        let low: Double = kmh - REACH_KMH - down
        let high: Double = kmh + REACH_KMH + up
        return [low, high]
    }
    private static func inside(_ kmh: Double, _ window: [Double]) -> Bool { kmh >= window[0] && kmh <= window[1] }
    /// Java's Math.round(x * 10) / 10.0.
    static func tenths(_ x: Double) -> Double { Double(RidingValues.round(x * 10)) / 10.0 }
    /// The answers disagree with the latest push: the chain is dropped and the sample cleared. DISAGREES_TO_STOP pushes in a
    /// row that disagree stop the reads; each push counts once, however many answers meet it.
    private func disagrees() -> Double? {
        _ = dropped()
        if pushMs >= 0 && disagreePushMs != pushMs {
            disagreePushMs = pushMs
            disagreementCount += 1
            disagreeRun += 1
            if disagreeRun >= FastSpeedReads.DISAGREES_TO_STOP { stopped = .DISAGREES }
        }
        return nil
    }
    /// The chain disagrees with this answer and no push says which: dropped, its sample no longer shown.
    private func dropped() -> Double? { drop(); sample = .nan; sampleAtMs = -1; peakKmh = .nan; unlook(); return nil }
    private func unlook() { lookKmh = .nan; lookMs = -1 }
    /// The chain ends: the next answer needs a push to start one.
    private func drop() { readKmh = .nan; readMs = -1; readAskMs = -1 }
    /// The candidate (wire + WRAP_KMH x k, k >= 0) nearest a speed, to 0.1 km/h.
    public static func nearest(_ wireKmh: Double, _ nearKmh: Double) -> Double {
        let k = Swift.max(0, RidingValues.round((nearKmh - wireKmh) / WRAP_KMH))
        return tenths(wireKmh + WRAP_KMH * Double(k))
    }

    /// The one speed the wire byte's value can stand for (wire + WRAP_KMH x k) that the scooter can have reached from refKmh
    /// sinceMs earlier (reachKmh()), or nil when none or more than one can.
    public static func unwrap(_ wireKmh: Double, _ refKmh: Double, _ sinceMs: Int64) -> Double? {
        if !wireKmh.isFinite || !refKmh.isFinite { return nil }
        let low = refKmh - reachKmh(sinceMs, true), high = refKmh + reachKmh(sinceMs, false)
        var found: Double?
        var k = 0
        while wireKmh + WRAP_KMH * Double(k) <= high {
            let kmh = tenths(wireKmh + WRAP_KMH * Double(k))
            k += 1
            if kmh < low { continue }
            if found != nil { return nil }
            found = kmh
        }
        return found
    }
    /// How far the speed can have moved, down (falling) or up, in this many ms: REACH_KMH plus the rate's share.
    public static func reachKmh(_ sinceMs: Int64, _ falling: Bool) -> Double {
        let rate = falling ? FALL_KMH_PER_S : RISE_KMH_PER_S
        return REACH_KMH + rate * Double(Swift.max(0, sinceMs)) / 1000.0
    }
    /// The wire's speed (km/h, before unwrapping: 0-25.5) at the layout's byte, or nil when the payload isn't the layout's length.
    public static func speed(_ layout: [Int]?, _ payload: [UInt8]?) -> Double? {
        guard let layout, let payload, layout.count >= 2, payload.count == layout[0], layout[1] < payload.count, layout[1] >= 0 else { return nil }
        return Double(payload[layout[1]]) / 10.0
    }

    /// The latest speed accepted for showing, or nil: none, stopped, or nothing on this link.
    public func sampleKmh() -> Double? { show && stopped == .NONE && sampleAtMs >= 0 ? sample : nil }
    public func sampleMs() -> Int64 { show && stopped == .NONE ? sampleAtMs : -1 }
    /// The stillness gates' moving evidence: the latest answer whose wire byte wasn't 0, at least this fast (km/h; the byte
    /// itself when its band is unsure), or nil. Kept through a refused, dropped or disagreeing read and a stop: its age
    /// (movingMs()) decides.
    public func movingKmh() -> Double? { movingAtMs >= 0 ? movingAt : nil }
    /// The tune menu's and the still-learning sheet's look (RidingFrames.menuKmh), like Telemetry.takeSpeedPeak for the
    /// pushes: the newest speed shown while it is fresh (RidingValues.FAST_SPEED_FRESH_MS), as sampleKmh() gives it, or
    /// the highest one shown since the last look while that is fresh when it is higher, or nil; then the peak starts over.
    /// The newest fresh sample counts at every look, however many came before (review of #1027, F01): the peak only ever
    /// adds a brief crossing between looks (review of #1022, F02), so a look is never below the newest fresh sample. A
    /// dropped or cleared sample leaves it, as sampleKmh(); stopped or verifying: nil.
    public func takePeak(_ nowMs: Int64) -> Double? {
        var kmh: Double? = sampleAtMs >= 0 && sample.isFinite && FastSpeedReads.fresh(sampleAtMs, nowMs) ? sample : nil
        if lookMs >= 0 && lookKmh.isFinite && FastSpeedReads.fresh(lookMs, nowMs) && (kmh == nil || lookKmh > kmh!) { kmh = lookKmh }
        unlook()
        return show && stopped == .NONE ? kmh : nil
    }
    private static func fresh(_ ms: Int64, _ nowMs: Int64) -> Bool { nowMs >= ms && nowMs - ms <= RidingValues.FAST_SPEED_FRESH_MS }
    public func movingMs() -> Int64 { movingAtMs }
    /// Riding mode's Max share: the highest shown speed a later push agreed with, among those that landed at or after
    /// sinceMs (the riding session's opening), or nil. Asking with another sinceMs (a new session) starts it again.
    public func top(_ sinceMs: Int64) -> Double? {
        if sinceMs != topSinceMs { topSinceMs = sinceMs; topKmh = .nan }
        return show && topKmh.isFinite ? topKmh : nil
    }
    public func stop() -> Stop { stopped }
    /// For FastVerify, after answered(): this answer's unwrapped speed when exactly one band fits the push's and the
    /// chain's windows, shown or not, else nil (two bands: no single speed to judge).
    public func checkKmh() -> Double? { checkAt.isFinite ? checkAt : nil }
    /// For FastVerify, after answered(): this answer's byte as read (km/h, before any band: under WRAP_KMH), whether or
    /// not a band fitted, else nil (no answer read: a refusal, a wrong length, a stopped read).
    public func wireKmh() -> Double? { wireAt.isFinite ? wireAt : nil }
    /// When the latest answer (checkKmh()'s, or one the reads disagreed with) was asked, or -1.
    public func answerAskedMs() -> Int64 { answerAskedAt }
    /// Pushes on this link the answers disagreed with (each counted once; the same count DISAGREES_TO_STOP runs on).
    public func disagreements() -> Int64 { disagreementCount }
    public func reads() -> Int64 { readCount }
    public func answers() -> Int64 { answerCount }
    public func misses() -> Int64 { missCount }

    /// Reads that went unanswered past their timeout, oldest first, each waiting LATE_MS for its late answer; modeled on
    /// PinReadHold.Reads. No read goes while one waits (free()), so one waits at most, and an answer landing then is its late
    /// answer, never a newer read's. FastPowerReads uses it too (shared: the battery poll had joined that read).
    public final class Late {
        /// How long after its timeout a read's late answer is still expected.
        public static let LATE_MS: Int64 = 6_000
        /// At most this many waiting; the oldest go first (a backstop: no read goes while one waits).
        public static let MAX_OPEN = 8
        /// A read waiting: when it timed out, whether the battery poll had joined it, and when it was asked.
        public struct Entry: Equatable, Sendable { public let timedOutMs: Int64; public let shared: Bool; public let askedMs: Int64 }
        private var open: [Entry] = []

        public init() {}
        public func clear() { open.removeAll() }
        /// A read asked at askedMs timed out at nowMs.
        public func timedOut(_ nowMs: Int64, _ shared: Bool, _ askedMs: Int64) {
            while open.count >= Late.MAX_OPEN { open.removeFirst() }
            open.append(Entry(timedOutMs: nowMs, shared: shared, askedMs: askedMs))
        }
        /// Whether the oldest read still waiting at nowMs (windows past LATE_MS closed) had the poll joined; nil: none waits.
        public func waiting(_ nowMs: Int64) -> Bool? {
            while let first = open.first, nowMs < first.timedOutMs || nowMs - first.timedOutMs > Late.LATE_MS { open.removeFirst() }
            return open.first?.shared
        }
        /// An answer landed: the oldest waiting read when it is that read's late answer, else nil.
        public func take(_ nowMs: Int64) -> Entry? {
            waiting(nowMs) == nil ? nil : open.removeFirst()
        }
    }

    /// Another sender's reads of the same opcode that went with nothing of ours out or waiting (other()): ours waits until each
    /// has its reply, or until timeoutMs + Late.LATE_MS after it went (its reply lost, or later than any window). Each read
    /// closes on its own, so a lost reply holds ours for its own window only, however often the others go (review of
    /// 692bf814, F04/F05). FastPowerReads uses it for the battery poll's own 0x72.
    public final class Others {
        private let timeoutMs: Int64
        private let windowMs: Int64
        /// When each read still waiting went, oldest first.
        private var out: [Int64] = []
        public init(_ timeoutMs: Int64) { self.timeoutMs = timeoutMs; windowMs = timeoutMs + Late.LATE_MS }
        public func clear() { out.removeAll() }
        public func sent(_ nowMs: Int64) { out.append(nowMs) }
        /// A reply that wasn't ours answers one of theirs: the newest while it is within its timeout (an answer on time is its
        /// own read's), else the oldest (late answers come in order). So the read whose reply was lost is the one left waiting.
        public func answered(_ nowMs: Int64) {
            if !busy(nowMs) { return }
            if nowMs - out[out.count - 1] <= timeoutMs { out.removeLast() } else { out.removeFirst() }
        }
        /// Whether one of theirs still waits for its reply: each until windowMs after it went.
        public func busy(_ nowMs: Int64) -> Bool {
            while let first = out.first, nowMs < first || nowMs - first > windowMs { out.removeFirst() }
            return !out.isEmpty
        }
    }

    /// Session's read loop (one tick every TICK_MS while it runs). Riding mode's refresh starts it; a tick that finds
    /// nothing wanted, outstanding or queued ends it; and every end of a link must stop() it, or the loop stays marked
    /// running with no tick left and the next link's refreshes never start it again (review of cfdd7953, F01). On the
    /// iPhone each link is its own Session, so a new link always starts with a new loop.
    public final class Loop {
        private var isRunning = false
        public init() {}
        public func running() -> Bool { isRunning }
        /// A refresh of a screen showing the live speed: true when the loop must start (post its first tick).
        public func start(_ enabled: Bool) -> Bool {
            if isRunning || !enabled { return false }
            isRunning = true
            return true
        }
        /// A tick: true to go on (post the next one); false ends the loop.
        public func keep(_ wanted: Bool, _ outstanding: Bool, _ queued: Bool) -> Bool {
            if wanted || outstanding || queued { return true }
            isRunning = false
            return false
        }
        /// The link ended, or the pending tick was cancelled with it.
        public func stop() { isRunning = false }
    }

    /// The connection activity's line: numbers only. With the power reads (FastPowerReads; nil: none) counted in; the stop
    /// named is the speed reads'.
    public func summary(_ power: FastPowerReads? = nil) -> String {
        let reads: Int64 = readCount + (power?.reads() ?? 0)
        let answers: Int64 = answerCount + (power?.answers() ?? 0)
        let misses: Int64 = missCount + (power?.misses() ?? 0)
        return "Faster readings: \(reads) reads, \(answers) answers, \(misses) misses"
            + (stopped == .NONE ? "" : "; stopped (" + stopped.rawValue.lowercased() + ")")
    }
}

extension ModelRegistry {
    /// Faster live readings (FastSpeedReads; Lab, on unless switched off): the families verified by hand, where the ride
    /// read's (0x71) answer carries the live speed, as [payload length after the status byte, speed byte offset]; the byte
    /// is (speed x10 km/h) mod 256, one unsigned byte that wraps every 25.6 km/h (FastSpeedReads unwraps it). 2585 (UT5
    /// Ultra X 25852): measured Dec 8 2026, 14 bytes, byte 0 the speed and byte 1 something else (not a high byte);
    /// verified to 59.6 km/h. Any other identified family is checked per scooter (FastVerify) against this same layout
    /// (rideReadSpeedToVerify) before anything faster shows.
    static let RIDE_READ_SPEED = ["2585"]
    static let RIDE_READ_SPEED_2585 = [14, 0]
    /// The 0x71 speed layout for this scooter ([length, offset]), or nil: the simulator, unidentified, an identity
    /// conflict, or not known.
    public static func rideReadSpeed(_ d: DeviceDescriptor?) -> [Int]? {
        guard let d, !d.simulated else { return nil }
        return rideReadSpeedKnown(d)
    }
    /// The layout a family not verified by hand is checked against (FastVerify), or nil: the simulator, unidentified, an
    /// identity conflict, or a family verified by hand (rideReadSpeed; no check there).
    public static func rideReadSpeedToVerify(_ d: DeviceDescriptor?) -> [Int]? {
        guard let d, !d.simulated, d.pidSource != .none, !resolve(d).conflict, !any(d, RIDE_READ_SPEED) else { return nil }
        return RIDE_READ_SPEED_2585
    }
    /// As rideReadSpeed, the simulator included: the Lab shows the switch for a simulated model too (it never reads there).
    public static func rideReadSpeedKnown(_ d: DeviceDescriptor?) -> [Int]? {
        guard let d, d.pidSource != .none, !resolve(d).conflict, any(d, RIDE_READ_SPEED) else { return nil }
        return RIDE_READ_SPEED_2585
    }
}
