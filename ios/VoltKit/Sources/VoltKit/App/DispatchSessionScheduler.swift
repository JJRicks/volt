// The app's SessionScheduler: real time on one dispatch queue, with a catch-up the connection calls on every
// Bluetooth event. iOS suspends an app in the background and wakes it only when the scooter sends something, so
// timers can't be trusted there: each wake runs whatever came due meanwhile (the next poll first of all), which makes
// every reply able to trigger the next request. In the foreground the timers run it as usual.

import Foundation

public protocol CatchUpScheduler: SessionScheduler {
    /// Runs every task that is due now, in time order.
    func runDue()
}

public final class DispatchSessionScheduler: CatchUpScheduler {
    private var tasks: [(at: Int64, order: Int, work: () -> Void)] = []
    private var counter = 0
    private let queue: DispatchQueue
    private let clock: () -> Int64

    /// - Parameter clock: monotonic milliseconds; defaults to awake time (as Android's SystemClock.uptimeMillis).
    public init(queue: DispatchQueue = .main, clock: (() -> Int64)? = nil) {
        self.queue = queue
        self.clock = clock ?? { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000) }
    }

    public var nowMs: Int64 { clock() }

    public var pendingCount: Int { tasks.count }

    public func after(_ delayMs: Int64, _ work: @escaping () -> Void) {
        counter += 1
        tasks.append((nowMs + max(0, delayMs), counter, work))
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(max(0, delayMs)))) { [weak self] in self?.runDue() }
    }

    public func runDue() {
        while true {
            let now = nowMs
            guard let next = tasks.filter({ $0.at <= now }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) else { return }
            tasks.removeAll { $0.order == next.order }
            next.work()
        }
    }

    /// Drops every task (a connection that ended).
    public func cancelAll() { tasks.removeAll() }
}
