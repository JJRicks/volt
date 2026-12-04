// PendingControl.java: when a control waiting on the scooter shows its pending spinner (owner, Nov 23). Nothing new for
// the first second, so a fast scooter never flickers; then a spinner over the control until the wait ends. The wait is
// the caller's own state (the session's pending change): the readback, the command timeout, a refusal or a dropped link
// end it, and the next look stops the spinner. Nothing here ends a wait, retries or decides a value. Pure, clock passed
// in; checked against the Java in ios/Parity/controls-ui-v1.json ("pendingControl").

public struct PendingControl: Equatable, Sendable {
    /// How long a wait goes unmarked: a confirmation inside it shows nothing new.
    public static let delayMs: Int64 = 1000
    /// Never spin longer than this: past every existing timeout (the lock's hold, the 3.5 s write and 6.5 s confirmation
    /// windows), so a wait something forgot to end can't spin for ever.
    public static let limitMs: Int64 = 20_000

    /// The start of the wait this control is in, or 0 when it isn't waiting.
    private var since: Int64 = 0
    /// The latest write of that wait seen so far, or 0: the backstop counts from it.
    private var latest: Int64 = 0

    public init() {}

    /// One look at the control: whether it waits now, when that wait began (0: from the first look), the clock.
    public mutating func look(_ waiting: Bool, startedMs: Int64, nowMs now: Int64) { look(waiting, startedMs: startedMs, latestMs: 0, nowMs: now) }

    /// One look at a wait of several writes: `latestMs` is when its current write began (0 between writes).
    public mutating func look(_ waiting: Bool, startedMs: Int64, latestMs: Int64, nowMs now: Int64) {
        if !waiting { since = 0; latest = 0; return }
        let start: Int64 = startedMs > 0 ? Swift.min(startedMs, now) : since > 0 ? since : now
        if start != since { latest = 0 }
        since = start
        if latestMs > 0 { latest = Swift.max(latest, Swift.min(latestMs, now)) }
    }

    /// Whether the spinner shows now.
    public func showing(_ now: Int64) -> Bool {
        if since <= 0 { return false }
        return now - since >= PendingControl.delayMs && now - backstopFrom < PendingControl.limitMs
    }

    /// How long until the spinner should start (or the backstop stop it), for a redraw then; -1 when nothing is due.
    public func nextLookIn(_ now: Int64) -> Int64 {
        if since <= 0 { return -1 }
        let age = now - since, last = now - backstopFrom
        return age < PendingControl.delayMs ? PendingControl.delayMs - age : last < PendingControl.limitMs ? PendingControl.limitMs - last : -1
    }

    private var backstopFrom: Int64 { Swift.max(since, latest) }
}
