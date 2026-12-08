// Waits on the hand-off itself, never on a fixed slice of time (the slow suite on Ollie's Mac, Dec 5 2026: on a loaded,
// throttled runner a fixed 0.2 s, three turns of the run loop or a 3 s bound ran out before work already queued had
// run; idle, every one of those tests passed). Work that reaches the app through DispatchQueue.main.async lands in the
// main queue's order, so a marker queued after it runs after it: once the marker has run, that work has too. Real time
// only bounds a hang; nothing here is timed.

import Foundation
import XCTest

enum MainQueueWait {
    /// Runs the main run loop until everything queued on the main queue before this call has run. 30 s at most (a
    /// ceiling against a hang, never a budget). True when the marker ran.
    @discardableResult
    static func drain(timeout: TimeInterval = 30) -> Bool {
        var drained = false
        DispatchQueue.main.async { drained = true }
        let end = Date().addingTimeInterval(timeout)
        while !drained && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        return drained
    }

    /// Runs `step` and the main queue until `done` holds, 30 s at most; returns early. True when it held.
    @discardableResult
    static func until(timeout: TimeInterval = 30, step: () -> Void = {}, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end {
            step()
            drain(timeout: max(0, end.timeIntervalSinceNow))
        }
        return done()
    }
}

final class MainQueueWaitTests: XCTestCase {
    /// The order the waits rely on, forced: a worker's hand-off is queued on the main queue and not yet run (the main
    /// thread is here), and drain() returns only once it has run, however late the main queue gets to it.
    func testDrainRunsWhatWasQueuedBeforeIt() {
        let worker = DispatchQueue(label: "volt-tests-main-queue-wait")
        var ran = false
        worker.async { DispatchQueue.main.async { ran = true } }
        worker.sync {}
        XCTAssertFalse(ran, "queued, not run yet")
        XCTAssertTrue(MainQueueWait.drain())
        XCTAssertTrue(ran, "run before drain() returned")
    }

    /// until() returns as soon as its condition holds, running the step and the main queue meanwhile.
    func testUntilReturnsOnceItHolds() {
        var steps = 0
        XCTAssertTrue(MainQueueWait.until(step: { steps += 1 }) { steps >= 3 })
        XCTAssertEqual(steps, 3)
        XCTAssertFalse(MainQueueWait.until(timeout: 0.05) { false }, "a condition that never holds ends at the bound")
    }
}
