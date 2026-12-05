// #878 r1's iPhone follow-ups to range following's write (iPhone only; Android unchanged): a lock tap waiting behind range
// following's write holds until that write's own end (its 6.5 s change timeout at the latest) instead of the 5 s hold, and
// nowhere else; a try cancelled before it left the phone doesn't count. Scripted clocks only.
import XCTest
@testable import VoltKit

final class RangeFollowWriteTests: XCTestCase {
    /// The 5 s hold runs out behind the write; the tap waits on to the write's end and goes once that write is over.
    func testALockTapWaitsOutRangeFollowingsWrite() {
        let q = LockTapQueue()
        XCTAssertTrue(q.request(confirmed: false, target: true, now: 1_000))
        let ends = 1_000 + Session.changeTimeoutMs - 500 // the write went out 500 ms before the tap
        XCTAssertEqual(q.step(now: 3_000, ready: true, confirmed: false, lockPending: false, gate: .wait, holdUntil: ends), .none)
        XCTAssertEqual(q.step(now: 6_500, ready: true, confirmed: false, lockPending: false, gate: .wait, holdUntil: ends), .none,
                       "past the 5 s hold, still behind range following's write: waits")
        // The write ended (confirmed): Session reports no end any more, the gate opens, and the tap goes.
        XCTAssertEqual(q.step(now: 6_700, ready: true, confirmed: false, lockPending: false, gate: .open), .send)
    }

    func testItIsNeverSentAfterThatWritesEnd() {
        let q = LockTapQueue()
        XCTAssertTrue(q.request(confirmed: false, target: true, now: 1_000))
        let ends: Int64 = 7_000
        XCTAssertEqual(q.step(now: 1_100, ready: true, confirmed: false, lockPending: false, gate: .wait, holdUntil: ends), .none)
        XCTAssertEqual(q.step(now: 6_900, ready: true, confirmed: false, lockPending: false, gate: .wait, holdUntil: ends), .none)
        XCTAssertEqual(q.step(now: 7_100, ready: true, confirmed: false, lockPending: false, gate: .open), .revert,
                       "past the hold and the write's end: never sent late")
        XCTAssertEqual(q.failureKind, .notReady)
    }

    /// Behind any other write (the rider's own), and once a tap is cleared, the hold is Android's 5 s.
    func testElsewhereTheHoldIsAndroids() {
        let q = LockTapQueue()
        XCTAssertTrue(q.request(confirmed: false, target: true, now: 1_000))
        XCTAssertEqual(q.step(now: 6_001, ready: true, confirmed: false, lockPending: false, gate: .wait), .revert)
        XCTAssertTrue(q.request(confirmed: false, target: true, now: 10_000))
        XCTAssertEqual(q.step(now: 10_100, ready: true, confirmed: false, lockPending: false, gate: .wait, holdUntil: 18_000), .none)
        XCTAssertTrue(q.request(confirmed: false, target: false, now: 10_200), "a tap back to the confirmed side cancels it")
        XCTAssertTrue(q.request(confirmed: false, target: true, now: 10_300))
        XCTAssertEqual(q.step(now: 15_301, ready: true, confirmed: false, lockPending: false, gate: .wait), .revert,
                       "a new tap starts with Android's hold: the earlier write's end isn't kept")
    }

    /// #914 r1 F03: riding mode's stopped-only tap, with range following's write out until 6.5 s. Each look is
    /// RidingModel.pumpLock's order: untilStill, then step with that write's end. The write only delays the send; the
    /// 5 s deadline for the stop stays Android's.
    private func ridingTap(stopAt: Int64, writeEnds: Int64 = 6_500) -> (sentAt: Int64?, failure: LockTapQueue.Failure?) {
        ridingTap(looks: Array(stride(from: Int64(0), through: 8_000, by: 100)), still: { $0 >= stopAt }, writeEnds: writeEnds)
    }

    /// The same at the given looks (riding mode's are about 1 s apart), with the scooter still or not at each.
    private func ridingTap(looks: [Int64], still: (Int64) -> Bool, writeEnds: Int64 = 6_500) -> (sentAt: Int64?, failure: LockTapQueue.Failure?) {
        let q = LockTapQueue()
        XCTAssertTrue(q.request(confirmed: false, target: true, now: 0, stoppedOnly: true))
        for now in looks {
            let writeOut = now < writeEnds
            switch q.untilStill(now: now, still: still(now), "moving") {
            case .hold: continue
            case .revert: return (nil, q.failureKind)
            default: break
            }
            switch q.step(now: now, ready: true, confirmed: false, lockPending: false, gate: writeOut ? .wait : .open,
                          holdUntil: writeOut ? writeEnds : nil) {
            case .send: return (now, nil)
            case .revert: return (nil, q.failureKind)
            default: continue
            }
        }
        return (nil, nil)
    }

    func testRidingModesStopIn49SecondsLocksOnceTheWriteEnds() {
        let tap = ridingTap(stopAt: 4_900)
        XCTAssertEqual(tap.sentAt, 6_500, "stopped inside 5 s: held for the write, sent at its end")
        XCTAssertNil(tap.failure)
    }

    func testRidingModesStopIn51SecondsExpiresWriteOrNot() {
        let late = ridingTap(stopAt: 5_100)
        XCTAssertNil(late.sentAt, "stopped after 5 s: never sent, though the write is still out")
        XCTAssertEqual(late.failure, .notReady)
        let noWrite = ridingTap(stopAt: 5_100, writeEnds: 0)
        XCTAssertNil(noWrite.sentAt, "the same without a write: Android's 5 s")
    }

    /// #914 r2: still at 0 s (the write's end taken), rolling from 1 s, first seen still at 5.05 s: no longer ready
    /// since, so the write's end holds it no more; past 5 s it expires, nothing sent.
    func testRidingModesTapThatRollsAgainLosesTheWritesEnd() {
        let looks: [Int64] = [0, 1_000, 2_000, 3_000, 4_000, 5_050, 6_000, 6_500, 7_000]
        let tap = ridingTap(looks: looks, still: { $0 == 0 || $0 >= 5_050 })
        XCTAssertNil(tap.sentAt, "stopped again only after 5 s: never sent, though the write is still out")
        XCTAssertEqual(tap.failure, .notReady)
        // Rolling, then still again inside 5 s and at every look since: takes the end again, sent once the write ends.
        let back = ridingTap(looks: looks, still: { $0 == 0 || $0 >= 4_000 })
        XCTAssertEqual(back.sentAt, 6_500)
    }

    /// A rolling tap past 5 s goes back as moving (untilStill), with or without range following's write out.
    func testRidingModesTapStillRollingAt5SecondsGoesBack() {
        let tap = ridingTap(stopAt: .max)
        XCTAssertNil(tap.sentAt)
        XCTAssertEqual(tap.failure, .refused)
    }

    /// A try cancelled unsent is forgotten, so the next parked look tries again; a try that went out stays counted.
    func testAnUnsentTryIsForgotten() {
        let policy = RangeFollowPolicy()
        func next() -> Int? {
            policy.next(profile: "p", pid: 2538, mode: 3, offered: [2, 3, 4], current: 2, connected: true, ready: true, busy: false,
                        fresh: true, enabled: true)
        }
        XCTAssertEqual(next(), 3)
        XCTAssertNil(next(), "one try per mode")
        policy.forgetUnsent(profile: "p")
        XCTAssertEqual(next(), 3, "it never left the phone: tried again")
        XCTAssertNil(next())
    }
}
