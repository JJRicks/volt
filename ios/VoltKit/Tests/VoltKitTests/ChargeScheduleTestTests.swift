// Port of tests/ChargeScheduleTestTest.java: the Scheduled charging test's own verdicts, case for case.
import XCTest
@testable import VoltKit

final class ChargeScheduleTestTests: XCTestCase {
    typealias T = ChargeScheduleTest
    let NOW: Int64 = 1_792_472_400_000 // 2026-10-20T05:00:00Z
    var START: Int64 { NOW + 120_000 }
    let ON: Int? = 1, OFF: Int? = 0
    /// Armed five seconds after the button, charging until the pause.
    func armed() -> T { let t = T(NOW); t.armed(NOW + 5000); return t }
    func paused() -> T {
        let t = armed()
        XCTAssertEqual(t.observe(NOW + 10_000, ON, 50, 100), .none, "still charging just after ON")
        XCTAssertTrue(t.observe(NOW + 20_000, OFF, 50, 100) == .none && t.paused() && t.phase() == .waiting, "a 0 after ON is the pause")
        return t
    }

    func testVerdicts() {
        XCTAssertEqual(T.start(NOW), START, "a whole minute two minutes ahead stays")
        XCTAssertEqual(T.start(NOW + 1), START + 60_000, "a second past rounds up to the next whole minute")
        XCTAssertEqual(T.start(NOW + 59_999), START + 60_000, "never less than two minutes of lead")
        let arming = T(NOW)
        XCTAssertTrue(arming.phase() == .arming && arming.observe(NOW + 300_000, ON, 50, 100) == .none, "nothing is judged before ON is confirmed")
        XCTAssertEqual(armed().phase(), .pausing, "armed, waiting for the pause")

        let pass = paused(); XCTAssertEqual(pass.observe(START - 1000, OFF, 50, 100), .none, "paused before the start")
        XCTAssertTrue(pass.observe(START + 7_400, ON, 50, 100) == .passed && pass.offsetSeconds() == 7, "resume 7 s after the start passes, offset rounded")
        XCTAssertEqual(pass.observe(START + 600_000, OFF, 50, 100), .passed, "a verdict is final")
        XCTAssertEqual(paused().observe(START - 30_000, ON, 50, 100), .passed, "30 s early is inside the pass window")
        let late = paused(); XCTAssertEqual(late.observe(START + 90_000, ON, 50, 100), .passed, "90 s late is inside the pass window")
        let behind = paused(); XCTAssertTrue(behind.observe(START + 180_000, ON, 50, 100) == .resumedLate && behind.offsetSeconds() == 180, "a resume after 90 s is late")
        let early = paused(); XCTAssertTrue(early.observe(START - 31_000, ON, 50, 100) == .resumedEarly && early.offsetSeconds() == -31, "early, negative offset")

        let noPause = armed(); XCTAssertEqual(noPause.observe(NOW + 64_999, ON, 50, 100), .none, "charging inside the 60 s window is not yet a verdict")
        XCTAssertTrue(noPause.observe(NOW + 65_000, ON, 50, 100) == .noPause && !noPause.paused() && noPause.offsetSeconds() == nil, "never paused")
        let latePause = armed(); latePause.observe(NOW + 30_000, nil, 50, 100)
        XCTAssertTrue(latePause.observe(NOW + 70_000, OFF, 50, 100) == .none && latePause.paused(), "a late first 0 still shows the pause")

        let stuck = paused()
        var t = NOW + 30_000
        while t < START + 300_000 { XCTAssertEqual(stuck.observe(t, OFF, 50, 100), .none, "still paused, still waiting"); t += 20_000 }
        XCTAssertTrue(stuck.observe(START + 300_000, OFF, 50, 100) == .noResume && stuck.paused() && stuck.offsetSeconds() == nil, "no resume")

        let stale = paused(); XCTAssertEqual(stale.observe(NOW + 50_000, nil, 50, 100), .none, "a short gap in readings is tolerated")
        XCTAssertEqual(stale.observe(NOW + 50_001, nil, nil, nil), .interrupted, "no fresh charging reading for 30 s ends without a verdict")
        XCTAssertEqual(stale.interruption, .readingsStale)
        XCTAssertEqual(paused().observe(START, OFF, 100, 100), .limitReached, "at the charge limit: no verdict on the clock")
        let backwards = paused(); XCTAssertEqual(backwards.observe(NOW - 1, OFF, 50, 100), .interrupted, "a phone clock set backwards")
        XCTAssertEqual(backwards.interruption, .phoneClockChanged)
        let back = armed()
        XCTAssertTrue(back.observe(NOW + 20_000, OFF, 50, 100) == .none && back.observe(NOW + 90_000, OFF, 50, 100) == .none, "paused")
        XCTAssertTrue(back.observe(NOW + 30_000, OFF, 50, 100) == .interrupted && back.offsetSeconds() == nil, "a backward step mid-test")
        let jump = armed()
        XCTAssertTrue(jump.observe(NOW + 20_000, 5_000_000, OFF, 50, 100) == .none && jump.observe(NOW + 40_000, 5_020_000, OFF, 50, 100) == .none, "clocks agree")
        XCTAssertTrue(jump.observe(NOW + 160_000, 5_030_000, ON, 50, 100) == .interrupted && jump.offsetSeconds() == nil, "a forward jump is not a late resume")
        let steady = armed(); steady.observe(NOW + 20_000, 7_000_000, OFF, 50, 100)
        XCTAssertEqual(steady.observe(START + 3_000, 7_000_000 + START + 3_000 - (NOW + 20_000), ON, 50, 100), .passed, "steady clocks still pass")
        let cancel = paused()
        XCTAssertTrue(cancel.stop(.cancelled) == .cancelled && cancel.observe(START, ON, 50, 100) == .cancelled, "cancel is final")
        let done = paused(); done.observe(START, ON, 50, 100); XCTAssertEqual(done.stop(.interrupted), .passed, "a verdict already in survives a later stop")
        let ending = paused(); ending.observe(START, ON, 50, 100); ending.ending(); XCTAssertEqual(ending.phase(), .ending, "cleanup phase")
        // The readings stop arriving before the start and never come back.
        let silent = armed(); XCTAssertEqual(silent.observe(START + 300_000, nil, nil, nil), .interrupted)
    }
}
