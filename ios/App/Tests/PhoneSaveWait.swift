// Tests that start a ride right after a stop wait for that stop's phone save first. RideController.start refuses with
// .finishing while PhoneSensors.isSaving (#866's gate: ScooterService.startRide's "Finishing the previous ride"), and a
// settle() with no condition only drains the rides' queue and hops the main thread once: it never waits for the phone
// queue, so under load the save outlasted it and the next start said .finishing (the merge train, Dec 4 2026: #865's Mac
// check, JustBackTests). Automatic starts and the out-of-sight pause wait for the save too.

import XCTest
@testable import Volt

extension AppModel {
    /// Runs the phone queue and the main thread until no stop's phone save is still writing (the count comes down on the
    /// main thread once the phone queue's work is over). The deadline is only a ceiling against a hang.
    func awaitPhoneSaved(timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        while phone.isSaving && Date() < end {
            // The phone queue's work so far, waited for no longer than the deadline (a stalled write never hangs the
            // test past it: #890 r1 F01).
            let drained = DispatchSemaphore(value: 0)
            phone.queue.async { drained.signal() }
            _ = drained.wait(timeout: .now() + max(0, min(1, end.timeIntervalSinceNow)))
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(phone.isSaving, "the last stop's phone save never ended", file: file, line: line)
    }
}
