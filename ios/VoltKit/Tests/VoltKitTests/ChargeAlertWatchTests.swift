// ChargeAlertPolicy's iPhone-only additions (none are in the Java, so no golden cases): the watch's saved start
// (watchWall, restoreWatch), the charge alert still due on the saved charge (chargePending), and the reconnect window's
// end (pausedDeadline). Without restoreWatch the policy is the Java's, as charging-v1.json's alert runs prove.

import XCTest
@testable import VoltKit

final class ChargeAlertWatchTests: XCTestCase {
    private let wall: Int64 = 1_800_000_000_000
    private func saved(fired: Int = 0) -> ChargeAlertPolicy {
        ChargeAlertPolicy(.init(true, 80, false, 20, true, false),
                          ChargeAlertPolicy.State.decode("session=1;start=60;best=62;fired=\(fired);seen=\(wall);low=0"))
    }
    private func step(_ p: ChargeAlertPolicy, _ mono: Int64, _ link: ChargeAlertPolicy.Link = .connected) -> ChargeAlertPolicy.Event {
        p.step(mono, wall + mono, true, true, link, 1, mono, 62, mono)
    }

    func testAWatchKeepsItsSavedStart() {
        let fresh = saved()
        XCTAssertEqual(step(fresh, 1_000), .none)
        XCTAssertTrue(fresh.watching())
        XCTAssertEqual(fresh.watchWall, wall + 1_000, "a watch begun in this run")
        XCTAssertEqual(fresh.watchDeadline(), 1_000 + ChargeAlertPolicy.HOLD_MS)

        // Launched again with a watch begun nearly 12 hours before: it keeps that start and ends at the first one's limit.
        let relaunched = saved()
        let since = wall + 1_000 - ChargeAlertPolicy.HOLD_MS + 60_000
        relaunched.restoreWatch(sinceWall: since, sessionStart: 60)
        XCTAssertEqual(step(relaunched, 500, .lost), .none, "no link yet: nothing watched, the start kept for later")
        XCTAssertEqual(relaunched.watchWall, 0)
        XCTAssertEqual(step(relaunched, 1_000), .none)
        XCTAssertTrue(relaunched.watching())
        XCTAssertEqual(relaunched.watchWall, since)
        XCTAssertEqual(relaunched.watchDeadline(), 1_000 + 60_000)
        XCTAssertEqual(step(relaunched, 61_000), .timeLimit)
        XCTAssertFalse(relaunched.watching())
        XCTAssertEqual(relaunched.watchWall, 0)
    }

    func testANewChargeOrStopWatchingForgetsTheSavedStart() {
        let skipped = saved()
        skipped.restoreWatch(sinceWall: wall - ChargeAlertPolicy.HOLD_MS, sessionStart: 60)
        skipped.skip()
        XCTAssertFalse(skipped.chargePending())
        // A new charge (the battery well below the saved best ends that one): counted from now.
        let next = ChargeAlertPolicy(.init(true, 80, false, 20, true, false),
                                     ChargeAlertPolicy.State.decode("session=1;start=60;best=70;fired=0;seen=\(wall);low=0"))
        next.restoreWatch(sinceWall: wall - ChargeAlertPolicy.HOLD_MS, sessionStart: 60)
        XCTAssertEqual(next.step(1_000, wall + 1_000, true, true, .connected, 1, 1_000, 40, 1_000), .none)
        XCTAssertTrue(next.watching())
        XCTAssertEqual(next.watchWall, wall + 1_000)
        // A start later than now (a clock set back) is ignored.
        let ahead = saved()
        ahead.restoreWatch(sinceWall: wall + 10 * 60_000, sessionStart: 60)
        _ = step(ahead, 1_000)
        XCTAssertEqual(ahead.watchWall, wall + 1_000)
    }

    func testChargePendingAndThePausedDeadline() {
        XCTAssertTrue(saved().chargePending())
        XCTAssertFalse(saved(fired: 80).chargePending(), "already alerted")
        XCTAssertFalse(saved(fired: 100).chargePending(), "Stop watching")
        XCTAssertFalse(ChargeAlertPolicy(.init(true, 80, false, 20, true, false), nil).chargePending(), "no charge saved")
        let p = saved()
        _ = step(p, 1_000)
        XCTAssertEqual(p.pausedDeadline(), 0, "linked")
        _ = step(p, 2_000, .reconnecting)
        XCTAssertTrue(p.watching())
        XCTAssertEqual(p.pausedDeadline(), 2_000 + ChargeAlertPolicy.RECONNECT_MS)
        XCTAssertEqual(step(p, 2_000 + ChargeAlertPolicy.RECONNECT_MS + 1, .reconnecting), .paused)
        XCTAssertEqual(p.pausedDeadline(), 0)
        let back = saved()
        _ = step(back, 1_000); _ = step(back, 2_000, .reconnecting); _ = step(back, 3_000)
        XCTAssertEqual(back.pausedDeadline(), 0, "the link came back")
    }

    /// #751 F04, F10, F11: the saved start belongs to its charge; every way that charge's watch ends forgets it.
    func testTheSavedStartIsTiedToItsChargeAndForgottenWhenItsWatchEnds() {
        let other = saved()
        other.restoreWatch(sinceWall: wall - 60_000, sessionStart: 55)
        XCTAssertFalse(other.watchRestorePending, "saved with another charge (start 55): dropped")
        XCTAssertEqual(saved().sessionStart, 60)
        let off = saved()
        off.restoreWatch(sinceWall: wall - 60_000, sessionStart: 60)
        XCTAssertTrue(off.watchRestorePending)
        off.settings(.init(false, 80, false, 20, true, false))
        XCTAssertFalse(off.watchRestorePending, "the alert switched off (idle)")
        let fired = ChargeAlertPolicy(.init(true, 80, false, 20, true, false),
                                      ChargeAlertPolicy.State.decode("session=1;start=60;best=79;fired=0;seen=\(wall);low=0"))
        fired.restoreWatch(sinceWall: wall - 60_000, sessionStart: 60)
        XCTAssertEqual(fired.step(1_000, wall + 1_000, true, true, .connected, 1, 1_000, 80, 1_000), .charge)
        XCTAssertFalse(fired.watchRestorePending, "an alert ends the watch")
        // Restored past its 12 hours: capped at once, and nothing left to restore (the app then forgets the saved start).
        let capped = saved()
        capped.restoreWatch(sinceWall: wall - ChargeAlertPolicy.HOLD_MS - 60_000, sessionStart: 60)
        XCTAssertEqual(step(capped, 1_000), .timeLimit)
        XCTAssertFalse(capped.watchRestorePending)
        XCTAssertEqual(capped.watchWall, 0)
        capped.resume()
        XCTAssertEqual(step(capped, 2_000), .none)
        XCTAssertTrue(capped.watching(), "opening Volt lets the watch hold again, counted from now")
        XCTAssertEqual(capped.watchWall, wall + 2_000)
    }
}
