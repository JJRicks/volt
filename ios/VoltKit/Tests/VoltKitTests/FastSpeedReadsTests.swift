import XCTest
@testable import VoltKit

/// Android's tests/FastSpeedReadsTest.java (#996 r5), case for case: the 0x71 speed layout for 2585 on synthesized answers
/// shaped like the UT5 Ultra X's (14 bytes, byte 0 speed x10, byte 1 0x2A/0x2B, byte 9 0x3F), which models get it, the
/// read scheduler (cadence, the write-in-flight pause, the background pause, the miss, error, layout and disagreement
/// stops), unwrapping the byte that wraps every 25.6 km/h on the same seeded rides (java.util.Random, so the rides are
/// Android's own), the review of b7251ffe's probes, Max taking only faster speeds a later push agreed with, the stillness
/// gates' moving evidence, riding mode showing the faster speed without recording it, its gates and watcher, and the
/// switch's backup row. Not ported: Android's gauge glide (shownSpeedReading; the iPhone's riding mode doesn't glide) and
/// the BleController source checks (the iPhone's Session wiring is tested in FastSpeedReadsSessionTests).
extension JavaRandom {
    /// java.util.Random.nextBoolean.
    mutating func nextBoolean() -> Bool { next(1) != 0 }
}

final class FastSpeedReadsTests: XCTestCase {
    static let LAYOUT = [14, 0]
    /// The checks run, as the Java counts them.
    static var checks = 0

    private func check(_ ok: Bool, _ message: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        FastSpeedReadsTests.checks += 1
        XCTAssertTrue(ok, message(), file: file, line: line)
    }

    /// A 0x71 answer's payload (after the status byte) as the Ultra X sends it: speed x10 in byte 0.
    static func answer(_ tenths: Int, _ odd: Bool) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 14)
        p[0] = UInt8(truncatingIfNeeded: tenths); p[1] = odd ? 0x2b : 0x2a; p[9] = 0x3f
        return p
    }
    private func answer(_ tenths: Int, _ odd: Bool = false) -> [UInt8] { FastSpeedReadsTests.answer(tenths, odd) }

    func testParse() {
        let L = FastSpeedReadsTests.LAYOUT
        check(FastSpeedReads.speed(L, answer(0, false)) == 0.0, "at rest: 0 km/h (byte 1 0x2A is not speed)")
        check(FastSpeedReads.speed(L, answer(0, true)) == 0.0, "byte 1 0x2B is not speed either")
        check(FastSpeedReads.speed(L, answer(0x0b, false)) == 1.1, "0x0B: 1.1 km/h")
        check(FastSpeedReads.speed(L, answer(0x2c, true)) == 4.4, "0x2C: 4.4 km/h, the walking-pace top")
        check(FastSpeedReads.speed(L, answer(0xff, false)) == 25.5, "one unsigned byte: 25.5 on the wire at most")
        check(FastSpeedReads.speed(L, Array(answer(0x10).prefix(13))) == nil, "13 bytes: not the layout")
        check(FastSpeedReads.speed(L, answer(0x10) + [0]) == nil, "15 bytes: not the layout")
        check(FastSpeedReads.speed(L, []) == nil, "an empty answer (an ack) is not the layout")
        check(FastSpeedReads.speed(nil, answer(0x10)) == nil, "no layout: no speed")
    }

    func testModels() {
        let L = FastSpeedReadsTests.LAYOUT
        let ultraX = DeviceDescriptor.of(serial: "Q2585ZZ9US7777777", advertisedPid: "25852", advertisedWallMs: 1000)
        check(ModelRegistry.rideReadSpeed(ultraX) == L, "UT5 Ultra X (2585): 14 bytes, speed at byte 0")
        let ut5 = DeviceDescriptor.of(serial: "Q2538ZZ9US7777777", advertisedPid: "")
        check(ModelRegistry.rideReadSpeed(ut5) == nil, "UT5 MAX: 0x71 layout unknown, so hidden")
        let xt5 = DeviceDescriptor.of(serial: "Q2529ZZ9US7777777", advertisedPid: "25292", advertisedWallMs: 1000)
        check(ModelRegistry.rideReadSpeed(xt5) == nil, "XT5 Max: unknown, hidden")
        let none = DeviceDescriptor.of(serial: "", advertisedPid: "")
        check(ModelRegistry.rideReadSpeed(none) == nil, "an unidentified scooter: hidden")
        check(ModelRegistry.rideReadSpeed(DeviceDescriptor.simulated("25852")) == nil, "the simulator: never reads")
        check(ModelRegistry.rideReadSpeedKnown(DeviceDescriptor.simulated("25852")) == L, "but the Lab shows the switch for a simulated Ultra X")
        check(ModelRegistry.rideReadSpeedKnown(DeviceDescriptor.simulated("24431")) == nil, "and not for another simulated model")
        check(ModelRegistry.rideReadSpeed(nil) == nil, "no scooter: never")
        // iPhone: an identity conflict (advertised 2585, serial of another family) never reads either.
        let conflict = DeviceDescriptor.of(serial: "Q2538ZZ9US7777777", advertisedPid: "25852", advertisedWallMs: 1000)
        check(ModelRegistry.rideReadSpeed(conflict) == nil && ModelRegistry.rideReadSpeedKnown(conflict) == nil, "an identity conflict: hidden")
    }

    static func running(_ now: Int64) -> FastSpeedReads {
        let r = FastSpeedReads()
        r.reset(LAYOUT)
        r.shown(now)
        r.pushed(3.0, now)
        return r
    }
    private func running(_ now: Int64) -> FastSpeedReads { FastSpeedReadsTests.running(now) }
    private func wanted(_ r: FastSpeedReads, _ now: Int64) -> Bool { r.wanted(true, true, true, now) }

    /// The next read goes when the previous answer lands, never sooner than PERIOD_MS after the previous ask.
    func testCadence() {
        let r = running(0)
        check(!r.wanted(false, true, true, 0), "switch off: no reads")
        check(wanted(r, 0) && r.due(true, false, 0), "on, ready, in front, riding mode showing: a read is due")
        r.asked(0)
        check(!r.due(true, false, 100) && !r.due(true, false, 900), "one at a time: nothing while the answer is out")
        check(r.answered(0, answer(0x20), 150) != nil, "the answer at 150 ms is shown")
        check(!r.due(true, false, 200) && r.due(true, false, 300), "a quick answer: the next read 300 ms after the last ask")
        r.asked(300)
        r.answered(0, answer(0x21), 754)
        check(r.due(true, false, 754), "a slow answer (454 ms): the next read as it lands")
        check(r.reads() == 2 && r.answers() == 2 && r.misses() == 0, "counts: 2 reads, 2 answers")
        check(r.summary() == "Faster readings: 2 reads, 2 answers, 0 misses", "the activity line is numbers only: " + r.summary())
    }

    func testWriteInFlight() {
        let r = running(0)
        check(!r.due(true, true, 0), "a write in flight: no read")
        check(r.due(true, false, 50), "the write done: reads resume")
    }

    func testBackground() {
        let r = running(0)
        check(!r.wanted(true, true, false, 100), "Volt in the background: paused")
        check(!r.wanted(true, false, true, 100), "the link not ready: paused")
        check(wanted(r, FastSpeedReads.SHOWN_HOLD_MS), "riding mode said so within the hold: still wanted")
        check(!wanted(r, FastSpeedReads.SHOWN_HOLD_MS + 1), "riding mode closed (no refresh for the hold): paused")
        r.shown(5000)
        check(wanted(r, 5000), "riding mode open again: wanted again")
        let never = FastSpeedReads()
        never.reset(nil)
        never.shown(0)
        check(!never.wanted(true, true, true, 0), "a model with no known layout: never")
    }

    func testMisses() {
        let r = running(0)
        r.asked(0)
        check(!r.expire(999) && r.outstanding(), "not a miss before the timeout")
        check(r.expire(1000) && !r.outstanding(), "unanswered for 1 s: a miss")
        let open: Int64 = 1000 + FastSpeedReads.Late.LATE_MS
        check(!r.due(true, false, 1000) && !r.due(true, false, open), "no read while it waits for its late answer (rule 2)")
        check(r.due(true, false, open + 1), "its window closed: the next read is due")
        let t = open + 1
        r.asked(t); r.expire(t + 1000)
        r.answered(0, answer(0x10), t + 1100)
        check(r.answers() == 0 && r.due(true, false, t + 1100), "its late answer is its own (not counted as an answer), and the next read goes")
        r.asked(t + 1100); r.answered(0, answer(0x10), t + 1250)
        check(r.answers() == 1 && !r.outstanding(), "the read out's own answer")
        check(r.stop() == .NONE, "an answer resets the misses in a row")
        var s = t + 1550
        for _ in 0..<FastSpeedReads.MISSES_TO_STOP {
            check(r.due(true, false, s), "the read at \(s)")
            r.asked(s); r.expire(s + 1000); s += 1001 + FastSpeedReads.Late.LATE_MS
        }
        check(r.stop() == .MISSES, "three misses in a row: stopped")
        r.shown(s)
        check(!r.wanted(true, true, true, s), "stopped for misses: no reads")
        check(r.sampleKmh() == nil && r.sampleMs() < 0, "and nothing shown from it: the pushes alone")
        check(r.misses() == 5, "misses counted: \(r.misses())")
        r.reset(FastSpeedReadsTests.LAYOUT)
        check(r.stop() == .NONE && r.reads() == 0, "a new link starts again")
    }

    // Android #1032 (late replies; review of #1019 round 2, F14, and of 079416b1): the four rules for replies with no
    // sequence number. Android's source checks on BleController are Session tests here (FastPowerReadsSessionTests).

    /// A still-gate on a zero push that stays fresh (pushes every second), as Android's tests read telemetry's live speed.
    private func stillGate(_ r: FastSpeedReads, _ now: @escaping () -> Int64) -> () -> Bool {
        { RidingFrames.still(stationary: true, liveKmh: RidingValues.gateKmh(0.0, r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), now())) }
    }

    /// Review of #1019 round 2, F14: the scooter's 0x71 answers carry no sequence number. A read while stopped times out,
    /// the next is sent as the scooter moves off, the old read's late zero lands, then the moving answer. The late zero must
    /// not take the newer read's place: else the moving answer finds no read out, is dropped, and a Lock queued on a slow
    /// write goes out on the stale stopped push. Session hands every 0x71 reply to answered() and looks at the held change
    /// after each one.
    func testLateReply() {
        let r = running(0)
        r.pushed(0.0, 1_000)
        var now: Int64 = 1_000
        let still = stillGate(r) { now }
        let lock = LatchedCondition(still)
        check(lock.holds(), "the Lock tapped while stopped: held")
        r.asked(1_050)
        check(r.expire(2_050) && !r.outstanding(), "the read while stopped goes unanswered for 1 s: a miss")
        check(!r.due(true, false, 2_100) && !r.send(true, false, 2_100), "no newer read while it waits for its late answer (rule 2)")
        now = 2_150
        check(r.answered(0, answer(0), now) == nil, "its late zero lands: not shown")
        check(lock.holds(), "fixture: a zero says nothing new; the Lock still waits")
        check(r.send(true, false, 2_150) && r.outstanding(), "the late zero closes its window: the newer read goes and waits for its own answer")
        now = 2_250
        r.answered(0, answer(60), now)
        check((r.movingKmh() ?? 0) >= 6.0 && r.movingMs() == 2_250, "the moving answer is the newer read's and taken: moving evidence (\(String(describing: r.movingKmh())))")
        check(!lock.holds(), "the look after it closes the held Lock")
        now = 2_250 + RidingValues.FAST_SPEED_FRESH_MS + 1
        check(still(), "fixture: at the send the moving evidence aged out and the zero push is still fresh")
        check(!lock.holds(), "so the Lock never goes out on the stale stopped push")

        let s = running(0)
        _ = s.top(0)
        s.pushed(3.0, 2_000)
        s.asked(900); s.expire(1_900)
        check(s.answered(0, answer(30), 2_150) == nil && s.sampleKmh() == nil && s.checkKmh() == nil, "a late 3.0 (one band fits): not shown, not judged")
        check(s.movingKmh() == 3.0 && s.movingMs() == 2_150, "but its nonzero byte is moving evidence")
        check(s.send(true, false, 2_150), "fixture: the newer read goes")
        let own = s.answered(0, answer(32), 2_250)
        check(own == 3.2 && s.sampleKmh() == 3.2, "the newer read's own 3.2 is shown")
        s.pushed(3.3, 2_900)
        check(s.top(0) == 3.2, "Max takes the shown 3.2 the push agreed with, never the late one: \(String(describing: s.top(0)))")
    }

    /// The order rules around a late answer (FastSpeedReads.Late), at their edges.
    func testLateOrder() {
        let r = running(0)
        r.asked(0); r.expire(1_000)
        let open: Int64 = 1_000 + FastSpeedReads.Late.LATE_MS
        check(!r.due(true, false, open) && !r.send(true, false, open), "no read while its window is open")
        r.pushed(3.0, open)
        check(r.send(true, false, open + 1), "the window closed: the next read goes")
        let next = r.answered(0, answer(32), open + 150)
        check(next == 3.2, "its answer is its own and shown: \(String(describing: next))")
        check(r.reads() == 2 && r.answers() == 1 && r.misses() == 1, "counted: \(r.summary())")
        let silent = running(0)
        var t: Int64 = 0
        while t < 21_000 { check(silent.send(true, false, t), "the read at \(t)"); silent.expire(t + 1_000); t += 7_001 }
        check(silent.stop() == .MISSES, "three misses in a row: stopped")
        let n = running(0)
        n.asked(0); n.expire(1_000); n.reset(FastSpeedReadsTests.LAYOUT); n.shown(1_000); n.pushed(3.0, 1_000)
        check(n.send(true, false, 1_050), "a new link waits for no late answer")
        check(n.answered(0, answer(30), 1_150) != nil, "and the answer is the read out's")
        let x = running(0)
        x.asked(0); x.expire(1_000)
        x.answered(2, [], 1_100)
        check(x.stop() == .REFUSED, "a late refusal: stopped")
        let y = running(0)
        y.asked(0); y.expire(1_000)
        y.answered(0, Array(answer(30).prefix(12)), 1_100)
        check(y.stop() == .LAYOUT, "a late answer of 12 bytes: stopped")
        let u = running(0)
        check(u.answered(0, answer(50), 200) == nil && u.answers() == 0 && u.movingKmh() == 5.0 && u.movingMs() == 200, "an answer nobody here asked for: moving evidence only")
        u.answered(1, [], 300)
        check(u.stop() == .NONE, "and its refusal isn't ours")
        let f = running(0)
        f.asked(100); f.expire(1_100)
        f.answered(0, answer(5), 1_200)
        check(f.wireKmh() == 0.5 && f.answerAskedMs() == 100, "the late byte, with the timed-out read's ask time: \(String(describing: f.wireKmh())) @\(f.answerAskedMs())")
        check(f.send(true, false, 1_200), "fixture: the next read goes")
        f.answered(0, answer(6), 1_300)
        check(f.wireKmh() == 0.6 && f.answerAskedMs() == 1_200, "then the newer read's own byte and ask time")
        f.answered(0, answer(7), 1_400)
        check(f.wireKmh() == nil, "a reply nobody here asked for: nothing for the check")
        let fv = running(0)
        fv.showing(false); fv.asked(0); fv.expire(1_000)
        fv.answered(0, answer(5), 1_100)
        check(fv.wireKmh() == 0.5, "verifying: the late byte still reaches the check")
        let v = running(0)
        v.showing(false); v.asked(0); v.expire(1_000)
        v.answered(0, answer(50), 1_100)
        check(v.movingKmh() == nil, "verifying: a late answer gives no moving evidence")
    }

    /// Session's 0x71 loop on a scripted scooter, for the order rules (review of 079416b1): every 10 ms the replies due land
    /// in time order and the pushes due land; every 50 ms riding mode says it shows, then expire(), due() and send()
    /// (fastTick, pump). Each read's reply lands after its own delay; plan(n, askMs) gives read n's [delay ms (a multiple of
    /// 10; -1: lost), tenths on the wire, status]. Every reply answered() shows must be the newest read's own (the scooter's
    /// truth): else wrong names the first one that wasn't.
    final class Line71 {
        let r: FastSpeedReads
        let plan: (Int, Int64) -> [Int64]
        /// Each read sent: [asked, lands (-1: lost), tenths, status].
        var reads: [[Int64]] = []
        var landing: [Int64: [Int]] = [:]
        var pushes: [Int64: Double] = [:]
        /// Each shown answer: landed, km/h, read n.
        var shown: [(ms: Int64, kmh: Double, n: Int)] = []
        var wrong: String?
        var each: (Int64) -> Void = { _ in }
        init(_ r: FastSpeedReads, _ plan: @escaping (Int, Int64) -> [Int64]) { self.r = r; self.plan = plan }
        @discardableResult
        func push(_ ms: Int64, _ kmh: Double) -> Line71 { pushes[ms] = kmh; return self }
        @discardableResult
        func run(_ from: Int64, _ to: Int64) -> Line71 {
            var t = from
            while t <= to {
                for n in landing.removeValue(forKey: t) ?? [] {
                    let read = reads[n]
                    let payload = read[3] == 0 ? FastSpeedReadsTests.answer(Int(read[2]) & 255, false) : []
                    guard let kmh = r.answered(Int(read[3]), payload, t) else { continue }
                    shown.append((t, kmh, n))
                    if n != reads.count - 1 && wrong == nil {
                        wrong = "read \(n)'s reply (asked at \(read[0])) shown at \(t) as \(kmh) while read \(reads.count - 1) was out"
                    }
                }
                if let push = pushes[t] { r.pushed(push, t) }
                if t % 50 == 0 {
                    r.shown(t)
                    r.expire(t)
                    if r.due(r.wanted(true, true, true, t), false, t) && r.send(true, false, t) {
                        let p = plan(reads.count, t)
                        let lands = p[0] < 0 ? -1 : t + p[0]
                        reads.append([t, lands, p[1], p.count > 2 ? p[2] : 0])
                        if lands >= 0 { landing[lands, default: []].append(reads.count - 1) }
                    }
                }
                each(t)
                t += 10
            }
            return self
        }
    }

    /// Review of 079416b1, F07 (P1; rule 1): every 0x71 reply whose byte isn't 0 is moving evidence whenever it lands, after
    /// any stop too. Reads go unanswered until they stop (MISSES) while a Lock waits behind a slow write; a moving reply then
    /// lands late: it must close the held Lock, or the Lock goes out on the stale stopped push.
    func testLateMovingAfterStop() {
        let r = running(0)
        r.pushed(0.0, 1_000)
        var now: Int64 = 1_000
        let still = stillGate(r) { now }
        let lock = LatchedCondition(still)
        check(lock.holds(), "the Lock tapped while stopped: held")
        r.asked(0); r.expire(1_000)
        r.asked(7_100); r.expire(8_100)
        r.asked(14_200); r.expire(15_200)
        check(r.stop() == .MISSES, "fixture: three misses in a row stop the reads")
        r.pushed(0.0, 15_000)
        now = 15_300
        r.answered(0, answer(60), now)
        check((r.movingKmh() ?? 0) >= 6.0 && r.movingMs() == 15_300, "the third read's late moving reply, after the stop: moving evidence (\(String(describing: r.movingKmh())))")
        check(!lock.holds(), "the look after it closes the held Lock")
        now = 15_300 + RidingValues.FAST_SPEED_FRESH_MS + 1
        check(still() && !lock.holds(), "so the Lock never goes out on the stale stopped push")
        r.answered(0, answer(70), 30_000)
        check(r.movingKmh() == 7.0 && r.movingMs() == 30_000, "stopped, a reply nobody here asked for: moving evidence")
        let x = running(0)
        x.asked(0); x.answered(1, [], 100)
        check(x.stop() == .REFUSED, "fixture: refused")
        x.answered(0, answer(50), 400)
        check(x.movingKmh() == 5.0 && x.movingMs() == 400, "refused, then a moving reply: evidence (\(String(describing: x.movingKmh())))")
        let y = running(0)
        y.asked(0); y.answered(0, Array(answer(30).prefix(12)), 100)
        check(y.stop() == .LAYOUT, "fixture: a wrong length")
        y.answered(0, answer(40), 400)
        check(y.movingKmh() == 4.0, "a wrong length, then a moving reply of the layout's length: evidence (\(String(describing: y.movingKmh())))")
        y.answered(0, Array(answer(90).prefix(12)), 500)
        check(y.movingKmh() == 4.0 && y.movingMs() == 400, "one of another length reads no byte: nothing")
        let z = running(0)
        check(!z.wanted(false, true, true, 100), "fixture: the switch off")
        z.answered(0, answer(30), 100)
        check(z.movingKmh() == 3.0, "the switch off: a moving reply is still evidence")
        let v = running(0)
        v.showing(false); v.asked(0); v.answered(1, [], 100)
        v.answered(0, answer(50), 200)
        check(v.movingKmh() == nil, "verifying: no evidence, stopped or not")
        let c = FastSpeedReads()
        c.reset(FastSpeedReadsTests.LAYOUT)
        var at: Int64 = 0
        let held = LatchedCondition(stillGate(c) { at })
        let line = Line71(c) { n, _ in n == 0 || n == 2 ? [-1, 0] : n == 4 ? [1_500, 80] : n < 4 ? [150, 0] : [150, 80] }
        var p: Int64 = 0
        while p <= 60_000 { line.push(p, 0.0); p += 1_000 }
        var closed = false
        line.each = { t in
            at = t
            if line.reads.count >= 4 && !closed { closed = !held.holds() }
        }
        check(held.holds(), "the Lock tapped while stopped: held")
        line.run(0, 60_000)
        check(line.reads.count >= 5, "fixture: five reads went: \(line.reads.count)")
        check(closed, "the late moving reply closed the held Lock: \(c.summary())")
    }

    /// Review of 079416b1, F06 (rule 2): a read while stopped times out and a newer one would go as the scooter moves off; if
    /// the newer read's 10 km/h landed first and the old zero second, the zero was shown as the newer read's: 0 km/h while
    /// moving. No read goes while an older read's late window is open, so the order is never in doubt.
    func testOutOfOrderZero() {
        let r = FastSpeedReads()
        r.reset(FastSpeedReadsTests.LAYOUT)
        let line = Line71(r) { n, _ in n == 0 ? [1_300, 0] : [100, 100] }.push(0, 0.0).push(1_000, 0.0).run(0, 2_500)
        for s in line.shown { check(!(s.ms >= 1_100 && s.kmh == 0.0), "the old zero is never shown once the scooter moved: \(s.kmh) at \(s.ms)") }
        check(line.wrong == nil, "only the read out's own reply is shown: \(line.wrong ?? "")")
        check(r.sampleKmh() == 10.0, "the moving speed is shown: \(String(describing: r.sampleKmh()))")
        check(line.reads.count > 1 && line.reads[1][0] >= 1_300, "the newer read went only once the old zero had landed: \(line.reads)")
    }

    /// Review of 079416b1, F04 (rule 2): A times out and B goes; A's late reply lands while B is out, so B's owner is in
    /// doubt; B times out too and C goes; B's 6 km/h then landed as C's and was shown over a newer stopped push.
    func testAmbiguousTimeout() {
        let r = FastSpeedReads()
        r.reset(FastSpeedReadsTests.LAYOUT)
        let line = Line71(r) { n, _ in n <= 1 ? [1_400, 60] : n == 2 ? [600, 0] : [150, 0] }
            .push(0, 6.0).push(1_000, 6.0).push(1_950, 0.0).push(2_950, 0.0).push(3_950, 0.0).run(0, 6_000)
        check(line.wrong == nil, "a late reply is never shown as a newer read's: \(line.wrong ?? "")")
        for s in line.shown { check(s.kmh == 0.0 || s.ms < 1_950, "nothing moving shown over the newer stopped push: \(s.kmh) at \(s.ms)") }
    }

    /// Rule 2 on seeded rides, pushes every second: under stress (replies 1-4 s late 10%, 4-6.5 s late 5%, lost 5%) every
    /// reply shown is the read out's own; on a clean link (the Ultra X on Dec 8: every 0x71 answered, the longest in 454 ms)
    /// the rate is as before; with 1% late and 1% lost it stays near it (a lost reply holds the reads for its window).
    func testOwnersCertain() {
        let stress = rides(200, 0.05, 0.10, 0.05)
        let clean = rides(50, 0, 0, 0)
        let mild = rides(100, 0.01, 0.01, 0)
        check(clean.reads >= 2.8, "a clean link: \(clean.reads) reads/s")
        check(mild.reads >= 0.75 * clean.reads, "1% late, 1% lost: \(mild.reads) reads/s (clean \(clean.reads))")
        check(stress.reads >= 0.75, "under stress the reads go on: \(stress.reads) reads/s, \(stress.shown) shown/s")
    }
    /// Seeded rides as testOwnersCertain() says: reads/s, shown/s; checks every shown reply is the read out's own.
    private func rides(_ seeds: Int, _ lost: Double, _ late: Double, _ veryLate: Double) -> (reads: Double, shown: Double) {
        var reads = 0, shown = 0, ms: Int64 = 0
        for seed in 1...seeds {
            var rnd = JavaRandom(Int64(seed))
            let r = FastSpeedReads()
            r.reset(FastSpeedReadsTests.LAYOUT)
            let truth: (Int64) -> Double = { t in
                let c = t % 40_000
                return c < 5_000 ? 0 : c < 15_000 ? Double(c - 5_000) * 0.0025 : c < 25_000 ? 25 : c < 30_000 ? 25 - Double(c - 25_000) * 0.005 : 0
            }
            let line = Line71(r) { _, ask in
                let u = rnd.nextDouble()
                let d: Int64 = u < lost ? -1 : u < lost + late ? 1_000 + Int64(rnd.nextInt(300)) * 10
                    : u < lost + late + veryLate ? 4_000 + Int64(rnd.nextInt(250)) * 10 : 100 + Int64(rnd.nextInt(36)) * 10
                return [d, Int64((truth(ask + 60) * 10).rounded())]
            }
            var p: Int64 = 0
            while p <= 60_000 { line.push(p, (truth(p - 100) * 10).rounded() / 10.0); p += 1_000 }
            line.run(0, 60_000)
            check(line.wrong == nil, "seed \(seed): \(line.wrong ?? "")")
            check(r.stop() == .NONE || r.stop() == .MISSES, "seed \(seed): no other stop: \(r.summary())")
            reads += line.reads.count; shown += line.shown.count; ms += 60_000
        }
        return (Double(reads) * 1000.0 / Double(ms), Double(shown) * 1000.0 / Double(ms))
    }

    /// Review of 079416b1, F05 (rule 4): any reply received resets the misses in a row (the scooter is answering). Lost,
    /// answered, lost, answered, lost (and lost, lost, answered, answered, lost) never stop the reads; a reply nobody here
    /// asked for resets them too.
    func testAnyReplyResets() {
        let lost: [Int64] = [-1, 0], ok: [Int64] = [150, 30]
        for pattern in [[lost, ok, lost, ok, lost], [lost, lost, ok, ok, lost]] {
            let r = running(0)
            let line = Line71(r) { n, _ in n < pattern.count ? pattern[n] : ok }
            line.run(0, 60_000)
            check(line.reads.count > pattern.count && r.stop() == .NONE, "scattered losses never stop the reads: \(r.summary())")
        }
        let u = running(0)
        u.asked(0); u.expire(1_000)
        u.asked(7_100); u.expire(8_100)
        u.answered(0, answer(30), 16_000)
        u.asked(16_100); u.expire(17_100)
        check(u.stop() == .NONE, "two misses, a reply nobody here asked for, a miss: still reading")
        let s = running(0)
        s.asked(0); s.expire(1_000)
        s.answered(0, answer(30), 2_000)
        s.asked(2_050); s.expire(3_050)
        s.asked(9_100); s.expire(10_100)
        check(s.stop() == .NONE, "a miss, its late answer, two misses: still reading")
        s.asked(16_200); s.expire(17_200)
        check(s.stop() == .MISSES, "three misses with no reply between them still stop the reads")
    }

    /// Rule 2 with another sender's 0x71 (a diagnostics refresh, the connection's own probe): no two 0x71 reads cross. One
    /// that meets ours out joins it (it doesn't go; our reply serves both), one that meets ours waiting for its late answer
    /// doesn't go either, and one that goes makes ours wait for its reply or its window (ANSWER_TIMEOUT_MS + LATE_MS). Its
    /// reply is nobody's here: moving evidence only.
    func testOtherReads() {
        let r = running(0)
        r.asked(0)
        check(r.other(50) == .JOIN, "ours out: it joins ours")
        check(r.answered(0, answer(30), 150) != nil && r.answers() == 1, "and our reply is ours")
        r.asked(300); r.expire(1_300)
        check(r.other(1_400) == .SKIP, "ours waiting for its late answer: it doesn't go")
        check(!r.due(true, false, 1_400), "and ours waits too")
        r.answered(0, answer(30), 1_500)
        check(r.due(true, false, 1_500), "the late answer closes the window")
        check(r.other(1_550) == .SEND, "nothing of ours out or waiting: it goes")
        check(!r.due(true, false, 1_600) && !r.send(true, false, 1_600) && !r.outstanding(), "ours waits for its reply")
        let answers = r.answers()
        r.pushed(4.0, 1_600)
        check(r.answered(0, answer(40), 1_700) == nil && r.answers() == answers && r.sampleKmh() == 3.0, "its reply is nobody's here: not shown")
        check(r.movingKmh() == 4.0 && r.movingMs() == 1_700, "but its nonzero byte is moving evidence")
        check(r.due(true, false, 1_700), "then ours goes")
        check(r.other(2_000) == .SEND && r.other(2_100) == .SEND, "two go")
        r.answered(0, answer(40), 2_200)
        check(!r.due(true, false, 2_250), "one reply: ours still waits for the other")
        r.answered(0, answer(40), 2_300)
        check(r.due(true, false, 2_300), "both replies: ours goes")
        check(r.other(3_000) == .SEND, "one goes and is never answered")
        let until: Int64 = 3_000 + FastSpeedReads.ANSWER_TIMEOUT_MS + FastSpeedReads.Late.LATE_MS
        check(!r.due(true, false, until) && r.due(true, false, until + 1), "ours waits out its timeout and window: \(until)")
        _ = r.other(until + 100); r.reset(FastSpeedReadsTests.LAYOUT); r.shown(until + 100)
        check(r.due(true, false, until + 100), "a new link waits for nothing")
    }

    /// Review of 692bf814, F01 (rule 1): fastLink() runs at the radio too (Session.pump), so with no advertised model the
    /// speed layout can be set before the scooter is identified; with faster readings off nothing set it again, and a moving
    /// 0x71 reply (a compatibility check's, in riding mode while a Lock waits) was no evidence. The layout is set again when
    /// the model becomes known (the serial, ready) and whenever a 0x71 reply finds none (Session.fastSpeedModel; the wiring:
    /// FastSpeedReadsSessionTests).
    func testModelLater() {
        let unknown = DeviceDescriptor.of(serial: "", advertisedPid: "")
        let ultraX = DeviceDescriptor.of(serial: "Q2585ZZ9US7777777", advertisedPid: "25852", advertisedWallMs: 1000)
        let r = FastSpeedReads()
        r.reset(ModelRegistry.rideReadSpeed(unknown))
        check(!r.supported(), "fixture: the connection's first 0x71 went before the scooter was identified: no layout")
        r.answered(0, answer(60), 1_000)
        check(r.movingKmh() == nil, "fixture: no layout, no moving evidence")
        r.layout(ModelRegistry.rideReadSpeed(ultraX))
        r.answered(0, answer(60), 5_000)
        check(r.movingKmh() == 6.0 && r.movingMs() == 5_000, "the model known: a moving 0x71 reply is moving evidence")
    }

    func testRefusedAndLayout() {
        let r = running(0)
        r.asked(0)
        check(r.answered(1, [], 100) == nil && r.stop() == .REFUSED, "an error status: stopped")
        check(!r.wanted(true, true, true, 200), "refused: no reads")
        let l = running(0)
        l.asked(0)
        check(l.answered(0, Array(answer(0x10).prefix(12)), 100) == nil && l.stop() == .LAYOUT, "a different length: stopped")
        check(!l.wanted(true, true, true, 200), "a layout stop ends the reads")
        check(l.sampleKmh() == nil, "and nothing is shown from them")
    }

    /// The wire's byte is (speed x 10) mod 256; unwrap() picks the one speed the scooter can have reached.
    func testUnwrapping() {
        check(FastSpeedReads.unwrap(0.1, 24.5, 450) == 25.7, "0.1 just after 24.5: 25.7 (one wrap)")
        check(FastSpeedReads.unwrap(2.8, 52.0, 300) == 54.0, "0x1C (2.8) just after 52.0: 54.0 (two wraps)")
        check(FastSpeedReads.unwrap(4.3, 28.5, 300) == 29.9, "0x2B (4.3) just after 28.5: 29.9")
        check(FastSpeedReads.unwrap(25.5, 26.0, 300) == 25.5, "25.5 just after 26.0: back down through the wrap, 25.5")
        check(FastSpeedReads.unwrap(20.0, 59.0, 300) == 45.6, "20.0 300 ms after 59.0 under hard braking: 45.6")
        check(FastSpeedReads.unwrap(3.0, 3.2, 300) == 3.0, "walking pace: the byte as it is")
        check(FastSpeedReads.unwrap(0.1, 14.0, 1700) == nil, "0.1 against 14.0 1.7 s earlier: both reachable, so neither")
        check(FastSpeedReads.unwrap(12.8, 0.0, 100) == nil, "12.8 within 100 ms of standing still: nothing reachable")
        check(FastSpeedReads.reachKmh(300, false) == 11.5 && FastSpeedReads.reachKmh(300, true) == 14.5, "in 300 ms: up 4 + 25 km/h/s, down 4 + 35 km/h/s")
        check(FastSpeedReads.nearest(0.1, 24.0) == 25.7 && FastSpeedReads.nearest(2.8, 50.0) == 54.0 && FastSpeedReads.nearest(5.0, 0.0) == 5.0,
              "nearest(): the candidate closest to a speed")
        let w = FastSpeedReads.window(10.0, 0, 100, 400, 500)
        check(w[0] == 10.0 - 4 - 35 * 0.5 && w[1] == 10.0 + 4 + 25 * 0.5, "window(): from the reference's ask to this landing: \(w)")
        let back = FastSpeedReads.window(10.0, 400, 500, 0, 100)
        check(back[0] == 10.0 - 4 - 25 * 0.5 && back[1] == 10.0 + 4 + 35 * 0.5, "a reading taken before the reference: the other way round: \(back)")
    }

    /// Faster readings apply at every speed (no cut-over): reads keep coming at 50 km/h.
    func testEverySpeed() {
        let r = running(0)
        r.pushed(50.0, 0)
        check(r.due(true, false, 0), "push 50 km/h: a read is due")
        r.asked(0)
        let got = r.answered(0, answer(502 & 255), 150)
        check(got == 50.2, "the wire's 24.6 at 50 km/h shows as 50.2: \(String(describing: got))")
        check(r.due(true, false, 300), "and the next read follows")
        let stale = running(0)
        stale.asked(3000)
        check(stale.answered(0, answer(30), 3100) == nil && stale.stop() == .NONE, "no recent answer and no fresh push: not used yet, no fault")
        stale.pushed(3.0, 3200); stale.asked(3250)
        check(stale.answered(0, answer(31), 3330) == 3.1, "an answer just after a push starts again")
        let late = running(0)
        late.pushed(3.0, 0); late.asked(200)
        check(late.answered(0, answer(31), 300) == 3.1, "with no chain, an answer 300 ms after the push and right where it says: shown")
        let far = running(0)
        far.pushed(3.0, 0); far.asked(200)
        check(far.answered(0, answer(80), 300) == 8.0 && far.stop() == .NONE, "5 km/h from it, 300 ms on: the one band, shown")
        let two = running(0)
        two.pushed(12.0, 0); two.asked(500)
        check(two.answered(0, answer(10), 900) == nil && two.stop() == .NONE, "1.0 against a 12.0 push 0.9 s old: neither is shown")
        two.pushed(2.0, 1000); two.asked(1010)
        check(two.answered(0, answer(15), 1100) == 1.5, "until the next push leaves one band")
        let none = FastSpeedReads()
        none.reset(FastSpeedReadsTests.LAYOUT); none.shown(0); none.asked(0)
        check(none.answered(0, answer(30), 100) == nil, "no push at all yet: not used")
    }

    /// A byte that isn't the speed: pushes in a row that disagree stop the faster readings (DISAGREES). Each push counts
    /// once, however many answers meet it.
    func testDisagreement() {
        let r = running(0)
        var t: Int64 = 0
        for i in 0..<3 {
            t += 1000
            r.pushed(0.0, t)
            for k in 0..<3 {
                let k64 = Int64(k)
                r.asked(t + 10 + 100 * k64)
                check(r.answered(0, answer(200), t + 100 + 100 * k64) == nil, "a byte stuck at 20.0 while the scooter stands: not used (\(i).\(k))")
                if i < 2 { check(r.stop() == .NONE, "three answers against one push are one disagreeing push, not a stop (\(i).\(k))") }
            }
        }
        check(r.stop() == .DISAGREES && !r.wanted(true, true, true, t + 1000), "three pushes in a row disagree: stopped, no more reads")
        let once = running(0)
        once.pushed(0.0, 1000); once.asked(1010)
        once.answered(0, answer(200), 1100)
        once.pushed(20.0, 2000); once.asked(2010)
        check(once.answered(0, answer(200), 2100) == 20.0 && once.stop() == .NONE, "one disagreement then agreement: shown, no stop")
        let run = running(0)
        var at: Int64 = 0
        for push in [0.0, 0, 20, 0, 0] {
            at += 1000
            run.pushed(push, at); run.asked(at + 10)
            run.answered(0, answer(200), at + 100)
        }
        check(run.stop() == .NONE, "two disagreeing pushes, an agreeing one, two more: no stop")
        let junk = running(0)
        var rnd = JavaRandom(7)
        var time: Int64 = 0
        var i = 0
        while i < 60 && junk.stop() == .NONE {
            time += 1000
            junk.pushed(i % 20 < 8 ? 0.0 : 20.0, time)
            for k in 0..<3 {
                let k64 = Int64(k)
                junk.asked(time + 10 + 300 * k64)
                junk.answered(0, answer(rnd.nextInt(256)), time + 150 + 300 * k64)
            }
            i += 1
        }
        check(junk.stop() == .DISAGREES, "random bytes on a stop-and-go ride: stopped (\(junk.stop()), \(time) ms)")
    }

    /// Review of 77667bf6 (F03, F04): the push sets the band; an answer older than the push never overrides it.
    func testPushAnchors() {
        let r = running(0)
        r.pushed(18.0, 0)
        r.asked(10); check(r.answered(0, answer(185), 100) == 18.5, "fixture: 18.5 just after an 18.0 push")
        r.asked(300); check(r.answered(0, answer(189), 400) == 18.9, "fixture: the chain follows to 18.9")
        r.pushed(45.0, 600)
        check(r.sampleKmh() == nil, "a push 26 km/h away from the chain: the chain's sample is cleared at once")
        r.asked(610)
        let got = r.answered(0, answer(452 & 255), 700)
        check(got == 45.2, "the next answer takes the push's band: 45.2 (\(String(describing: got)))")
        let b = running(0)
        b.pushed(20.0, 0)
        b.asked(10); check(b.answered(0, answer(200), 100) == 20.0, "fixture: 20.0")
        b.asked(300)
        b.pushed(14.6, 350)
        check(b.answered(0, answer(146), 400) == nil && b.sampleMs() == 100, "an answer asked before the push landed: not shown over it")
        b.asked(600)
        check(b.answered(0, answer(110), 700) == 11.0, "the next answer follows on: 11.0")
    }

    /// RidingSpeed.top(): a faster speed a later push agreed with raises Max, never lowers it.
    func testMax() {
        let s = RidingSpeed(openedMs: 0)
        s.accept(30.0, 1000)
        s.top(31.4)
        check(s.maxKmh() == 31.4, "a faster speed above the pushes raises Max: \(String(describing: s.maxKmh()))")
        s.top(20.0)
        check(s.maxKmh() == 31.4, "and a lower one doesn't")
        let none = RidingSpeed(openedMs: 0)
        none.top(12.0)
        check(none.maxKmh() == nil, "before any push, Max stays empty")
    }

    enum Event { case ask(Int64), push(Int64, Double), ans(Int64, Double, Double) }

    /// Feeds a probe's events; returns the most any shown answer was off.
    @discardableResult
    private func probe(_ r: FastSpeedReads, _ events: [Event], _ name: String) -> Double {
        var worst = 0.0
        for e in events {
            switch e {
            case .ask(let t): r.asked(t)
            case .push(let t, let kmh): r.pushed(kmh, t)
            case .ans(let t, let wire, let real):
                let got = r.answered(0, answer(Int(RidingValues.round(wire * 10))), t)
                if let got { worst = Swift.max(worst, Swift.abs(got - real)) }
                check(got == nil || Swift.abs(got! - real) <= 0.15, "\(name): at \(t) wire \(wire) (real \(real)) shown as \(String(describing: got))")
            }
        }
        check(r.stop() == .NONE, "\(name): no stop (\(r.stop()))")
        return worst
    }

    /// The review of b7251ffe's probes, event for event, and the other seat's: a wrong band is never shown, and Max never takes one.
    func testProbes() {
        let launch = running(0)
        _ = launch.top(0)
        probe(launch, [.ask(7710), .push(7890, 8.0), .ans(7940, 8.0, 8.0), .ask(8010), .ans(8190, 8.0, 8.0), .ask(8310), .ans(8470, 10.1, 10.1),
                       .ask(8610), .push(8810, 14.9), .ans(8970, 20.4, 20.4), .ask(8970), .ans(9400, 4.5, 30.1), .ask(9400), .ans(9690, 8.6, 34.2),
                       .ask(9700), .push(9780, 31.7), .ans(10090, 19.1, 19.1), .ask(10090), .ans(10480, 6.2, 6.2), .ask(10480), .ans(10660, 0.0, 0.0),
                       .push(10880, 0.0)], "launch then braking (Probe)")
        let top = launch.top(0)
        check(top == nil || top! <= 34.2, "and Max's share stays at most the real top, 34.2: \(String(describing: top))")
        probe(running(0), [.push(1000, 30.0), .ask(1700), .ans(1900, 10.7, 10.7), .ask(1900), .push(2120, 16.3), .ans(2200, 17.4, 17.4),
                           .ask(2200), .ans(2620, 1.3, 26.9)], "a re-picked band (Probe2)")
        probe(running(0), [.push(7650, 34.9), .ask(7900), .ans(8250, 19.5, 19.5), .ask(8250), .push(8620, 16.3), .ans(8700, 17.4, 17.4),
                           .ask(8700), .ans(9120, 1.3, 26.9), .ask(9120), .ans(9450, 9.2, 34.8), .push(9670, 38.5)], "seed 877")
        probe(running(0), [.push(47230, 57.0), .ask(47300), .ans(47600, 57.0 - 51.2, 57.0), .ask(47930), .ans(48220, 3.0, 28.6), .push(48230, 29.1),
                           .ask(48230), .ans(48560, 18.2, 18.2), .ask(48560), .ans(48890, 14.1, 14.1), .ask(48890), .ans(49090, 14.1, 14.1),
                           .push(49150, 14.1)], "seed 221")
        probe(running(0), [.push(0, 0.0), .ask(400), .ans(550, 11.0, 11.0), .ask(550), .ans(850, 17.0, 17.0), .ask(850), .ans(1150, 23.0, 23.0),
                           .push(1200, 22.0)], "a launch against one zero push")
        probe(running(0), [.push(300, 15.0), .ask(310), .ans(400, 15.0, 15.0), .ask(400), .ans(700, 21.0, 21.0), .ask(700), .ans(1000, 27.0, 27.0),
                           .ask(1000), .ans(1450, 11.2, 11.2), .push(1600, 6.0)], "a reversal between pushes")
    }

    /// Review of b7251ffe, F14 and F13: Max takes a shown faster speed only once the next push agrees with it, never one a
    /// push drops, and never one from before the riding session opened; the Max shown is never below the speed on screen.
    func testMaxAgreed() {
        let r = running(0)
        check(r.top(0) == nil, "nothing agreed yet")
        r.pushed(30.0, 0)
        r.asked(10); check(r.answered(0, answer(314 & 255), 100) == 31.4, "fixture: 31.4 shown")
        check(r.top(0) == nil, "shown, but no push has agreed yet: not Max's")
        r.pushed(31.0, 1000)
        check(r.top(0) == 31.4, "the next push agrees: Max's share is 31.4")
        check(r.top(500) == nil, "a riding session opened later starts again")
        r.asked(1010); r.answered(0, answer(320 & 255), 1100)
        r.pushed(31.5, 2000)
        check(r.top(500) == 32.0, "and takes what lands after it: 32.0")
        let d = running(0)
        _ = d.top(0)
        d.pushed(20.0, 0)
        d.asked(10); check(d.answered(0, answer(200), 100) == 20.0, "fixture: 20.0 shown")
        d.pushed(60.0, 1000)
        check(d.top(0) == nil && d.sampleKmh() == nil, "a push no ride can reach from it: dropped, its sample cleared, not Max's")
        let u = running(0)
        _ = u.top(0)
        u.pushed(12.0, 0); u.asked(500)
        check(u.answered(0, answer(10), 900) == nil, "fixture: 1.0 or 26.6, unsure")
        u.pushed(14.0, 1000)
        check(u.top(0) == nil, "an unsure answer never reaches Max")
        let v = RidingValues()
        v.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        v.fastSpeed(33.0, 1300)
        check(v.shownMaxKmh(30.0, 1350) == 33.0, "a faster 33.0 on screen over a Max of 30.0: 33.0")
        check(v.shownMaxKmh(35.0, 1350) == 35.0, "a higher Max stays")
        v.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 2000)
        check(v.shownMaxKmh(30.0, 2050) == 30.0, "a newer push on screen: back to the session's Max (never kept)")
        v.fastSpeed(33.0, 2300)
        check(v.shownMaxKmh(30.0, 2300 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 30.0, "an expired faster speed: not counted")
        check(v.shownMaxKmh(nil, 2400) == nil, "no Max before the first push stays none")
    }

    /// Review of b7251ffe, F06 and F11: every answer whose byte isn't 0 is moving evidence for the stillness gates, sure or
    /// not, kept through a refused, dropped or disagreeing read until it ages out. It only ever adds moving.
    func testMovingEvidence() {
        let r = running(0)
        r.pushed(0.0, 0)
        r.asked(10); check(r.answered(0, answer(0), 100) == 0.0, "fixture: a faster 0")
        r.asked(300); r.answered(0, answer(110), 650)
        check((r.movingKmh() ?? -1) >= 11.0 && r.movingMs() == 650, "11.0 on the wire: moving at 11.0 or more")
        let gate = RidingValues.gateKmh(0.0, r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), 700)
        check(gate != nil && gate! >= 11.0 && !RidingFrames.still(stationary: true, liveKmh: gate), "the gate counts it: not still")
        let u = running(0)
        u.pushed(12.0, 0); u.asked(500)
        check(u.answered(0, answer(10), 900) == nil && u.movingKmh() == 1.0 && u.movingMs() == 900, "an unsure 1.0 (or 26.6): moving at 1.0 at least")
        let x = running(0)
        x.pushed(0.0, 0)
        x.asked(10); x.answered(0, answer(32), 300)
        check(x.movingKmh() == 3.2, "fixture: 3.2 moving")
        x.asked(300); x.answered(1, [], 400)
        check(x.stop() == .REFUSED && x.sampleKmh() == nil && x.movingKmh() == 3.2 && x.movingMs() == 300, "a refused read: stopped, the evidence kept")
        check(RidingValues.gateKmh(0.0, x.sampleKmh(), x.sampleMs(), x.movingKmh(), x.movingMs(), 1000) == 3.2, "the gate still says moving")
        check(RidingValues.gateKmh(0.0, x.sampleKmh(), x.sampleMs(), x.movingKmh(), x.movingMs(), 300 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 0.0,
              "until it ages out")
        let d = running(0)
        d.pushed(0.0, 0)
        d.asked(10); d.answered(0, answer(200), 100)
        check(d.sampleKmh() == nil && d.movingKmh() == 20.0, "20.0 against a stand: disagrees, but the wheel turns")
        d.asked(100); d.answered(0, answer(0), 1600)
        check(d.movingKmh() == 20.0 && d.movingMs() == 100, "a 0 byte later keeps the last moving evidence")
        var rnd = JavaRandom(11)
        for _ in 0..<2000 {
            let push: Double? = rnd.nextInt(4) == 0 ? nil : Double(rnd.nextInt(3))
            let fast: Double? = rnd.nextInt(3) == 0 ? nil : Double(rnd.nextInt(30)) / 10.0
            let moving: Double? = rnd.nextInt(3) == 0 ? nil : Double(rnd.nextInt(30)) / 10.0
            let fastMs = Int64(rnd.nextInt(3000)), movingMs = Int64(rnd.nextInt(3000)), now = 1500 + Int64(rnd.nextInt(1500))
            let before = RidingValues.gateKmh(push, fast, fastMs, nil, -1, now), after = RidingValues.gateKmh(push, fast, fastMs, moving, movingMs, now)
            check(before == nil ? after == nil : after != nil && after! >= before!, "the gate only adds moving: \(String(describing: before)) -> \(String(describing: after))")
        }
        check(RidingValues.gateKmh(nil, nil, -1, 3.0, 1000, 1200) == nil, "no push and no faster speed: still unknown")
    }

    /// The probes that broke rounds 1 and 2: inside a ride the answers follow on from each other, and the wrapped wire value
    /// decodes to the real speed.
    func testWrapped() {
        let cases: [(Double, Int64, Double)] = [(14.0, 1500, 25.7), (12.0, 1200, 26.1), (15.0, 1400, 28.0)]
        for (push, age, real) in cases {
            let rate = (real - push) * 1000 / Double(age)
            let r = running(0)
            r.pushed(push, 0)
            var got: Double?
            var at: Int64 = 150
            while true {
                r.asked(at - 150)
                let tenths: Double = (push + rate * Double(at) / 1000.0) * 10
                got = r.answered(0, answer(Int(RidingValues.round(tenths)) & 255), at)
                if at == age { break }
                at = Swift.min(at + 300, age)
            }
            check(got != nil && Swift.abs(got! - real) < 0.15, "push \(push) at \(age) ms, a real \(real): decoded \(String(describing: got))")
            check(r.stop() == .NONE, "and no fault")
        }
        let bare = running(0)
        bare.pushed(14.0, 0)
        bare.asked(1400)
        check(bare.answered(0, answer(1), 1500) == nil && bare.stop() == .NONE, "a bare 0.1 against a 1.5 s old push: not used, no fault")
        bare.pushed(26.0, 1550)
        bare.asked(1560)
        check(bare.answered(0, answer(264 & 255), 1650) == 26.4, "the answer just after the next push starts again: 26.4")
    }

    // MARK: seeded rides (Android's own: java.util.Random with the same seeds)

    /// The ride's shape: [until ms, km/h per second], from a standstill; 0 km/h at the least.
    static func truth(_ segments: [[Double]], _ t: Int64) -> Double {
        var kmh = 0.0, from = 0.0
        let time = Double(t)
        for s in segments {
            let until = Swift.min(time, s[0])
            if until > from { kmh = Swift.max(0, kmh + s[1] * (until - from) / 1000.0) }
            from = s[0]
            if time <= s[0] { break }
        }
        return kmh
    }

    /// A seeded ride: launches at 10-25 km/h/s to 30-60 km/h, cruises, braking at 20-35 km/h/s, twice, then to a stop.
    static func segments(_ rnd: inout JavaRandom) -> [[Double]] {
        var out: [[Double]] = []
        var kmh = 0.0
        var t: Int64 = 1000
        out.append([Double(t), 0])
        for i in 0..<2 {
            let rise = Double(10 + rnd.nextInt(16)), top = Double(30 + rnd.nextInt(31))
            t += Int64((top - kmh) / rise * 1000); out.append([Double(t), rise]); kmh = top
            t += Int64(1000 + rnd.nextInt(1500)); out.append([Double(t), 0])
            let fall = Double(20 + rnd.nextInt(16)), low = i == 0 ? Double(5 + rnd.nextInt(11)) : 0
            t += Int64((kmh - low) / fall * 1000); out.append([Double(t), -fall]); kmh = low
            t += Int64(500 + rnd.nextInt(1000)); out.append([Double(t), 0])
        }
        return out
    }

    /// One seeded ride (FastSpeedReadsTest.ride): returns [answers shown, answers, the longest run of shown speeds more than
    /// 6 km/h off, shown speeds a wrap (12.8 km/h) or more off, the top speed shown, wraps crossed while shown, Max's share
    /// above the real top] and the final stop, plus the sum of every shown speed in tenths (the parity fixture's digest).
    static func ride(_ segments: [[Double]], _ seed: Int64, _ gapFrom: Int64, _ gapTo: Int64, _ reconnectAt: Int64,
                     _ model: Character) -> (summary: [Double], stop: FastSpeedReads.Stop, shownTenths: Int64, agreedTenths: Int64) {
        var rnd = JavaRandom(seed &* 7919)
        let endMs = Int64(segments[segments.count - 1][0])
        let r = FastSpeedReads()
        r.reset(LAYOUT)
        _ = r.top(0)
        var realTop = 0.0
        var nextPush: Int64 = 200 + Int64(rnd.nextInt(800)), nextAsk: Int64 = 0, land: Int64 = -1, readAt: Int64 = -1, askAt: Int64 = -1, linkFrom: Int64 = 0
        var used = 0, answers = 0, run = 0, longest = 0, wraps = 0
        var top = 0.0
        var shownTenths: Int64 = 0
        var bands = Set<Int>()
        var t: Int64 = 0
        while t <= endMs {
            realTop = Swift.max(realTop, truth(segments, t))
            if reconnectAt >= 0 && t == reconnectAt {
                r.reset(LAYOUT); _ = r.top(0); land = -1; linkFrom = t + 2000; nextAsk = linkFrom; nextPush = linkFrom + Int64(rnd.nextInt(1000))
            }
            r.shown(t)
            if t >= linkFrom && t >= nextPush {
                let pushed = truth(segments, t - Int64(rnd.nextInt(201)))
                r.pushed(Double(RidingValues.round(pushed * 10)) / 10.0, t)
                nextPush = t + 900 + Int64(rnd.nextInt(401))
            }
            if land >= 0 && t >= land {
                let real = truth(segments, readAt)
                let got = r.answered(0, answer(Int(RidingValues.round(real * 10)) & 255, false), t)
                answers += 1
                if let got {
                    used += 1
                    shownTenths += RidingValues.round(got * 10)
                    let off = Swift.abs(got - real)
                    run = off > 6 ? run + 1 : 0
                    longest = Swift.max(longest, run)
                    if off >= FastSpeedReads.WRAP_KMH / 2 { wraps += 1 }
                    top = Swift.max(top, got)
                    bands.insert(Int(real / FastSpeedReads.WRAP_KMH))
                }
                land = -1
                nextAsk = Swift.max(t, askAt + FastSpeedReads.PERIOD_MS)
            }
            let paused = t >= gapFrom && t < gapTo
            if t >= linkFrom && land < 0 && t >= nextAsk && !paused && r.due(r.wanted(true, true, true, t), false, t) {
                r.asked(t)
                askAt = t; land = t + 100 + Int64(rnd.nextInt(351))
                switch model {
                case "A": readAt = land - 10 - Int64(rnd.nextInt(51))
                case "B": readAt = t + 20 + Int64(rnd.nextInt(Int(land - t - 29)))
                default: readAt = t + 20 + Int64(rnd.nextInt(61))
                }
            }
            t += 10
        }
        let agreed = r.top(0)
        let summary: [Double] = [Double(used), Double(answers), Double(longest), Double(wraps), top, Double(bands.count - 1),
                                 agreed.map { $0 - realTop } ?? 0]
        return (summary, r.stop(), shownTenths, agreed.map { RidingValues.round($0 * 10) } ?? -1)
    }

    /// Seeded rides, in each of the three read-time models: no shown speed more than 6 km/h off, never a wrap off, Max's
    /// share never above the real top speed, never a stop; most rides cross a wrap while shown, and a fair share of the
    /// answers is shown.
    func testRides() {
        for model: Character in ["A", "B", "C"] {
            var shown = 0.0, all = 0.0
            var crossed = 0
            for seed: Int64 in 1...60 {
                var seeded = JavaRandom(seed)
                let segments = FastSpeedReadsTests.segments(&seeded)
                let ride = FastSpeedReadsTests.ride(segments, seed, -1, -1, -1, model)
                check(ride.stop == .NONE, "seed \(seed): the ride ends with the faster readings still running (\(ride.stop))")
                check(ride.summary[2] == 0 && ride.summary[3] == 0, "\(model) seed \(seed): no shown speed more than 6 km/h off")
                check(ride.summary[6] <= 0.2, "\(model) seed \(seed): Max's share at most the real top speed (\(ride.summary[6]) above)")
                if ride.summary[5] >= 1 { crossed += 1 }
                shown += ride.summary[0]; all += ride.summary[1]
                let gap = FastSpeedReadsTests.ride(segments, seed, 2500, 4500, -1, model)
                check(gap.stop == .NONE, "seed \(seed): gap ride still running")
                check(gap.summary[2] == 0 && gap.summary[3] == 0 && gap.summary[6] <= 0.2, "\(model) seed \(seed): a 2 s gap in the reads")
                let again = FastSpeedReadsTests.ride(segments, seed, -1, -1, 4000, model)
                check(again.stop == .NONE, "seed \(seed): reconnect ride still running")
                check(again.summary[2] == 0 && again.summary[3] == 0 && again.summary[6] <= 0.2, "\(model) seed \(seed): a reconnect mid-ride")
            }
            check(crossed >= 45, "\(model): rides that crossed a wrap while shown: \(crossed) of 60")
            check(shown >= 0.3 * all, "\(model): answers shown \(Int(shown)) of \(Int(all))")
        }
    }

    /// Hard braking (25-30 km/h per second) from 55 km/h: never a wrong speed shown, never a stop.
    func testBraking() {
        for rate in [25.0, 28, 30] {
            for step: Int64 in [300, 450] {
                let r = running(0)
                r.pushed(55.0, 1000)
                var t0: Int64 = 1100
                while t0 <= 2000 { r.asked(t0 - 100); r.answered(0, answer(550 & 255), t0); t0 += 300 }
                check(r.sampleKmh() == 55.0, "fixture: steady at 55.0")
                var kmh = 55.0
                var shown = 0, asked = 0
                var t: Int64 = 2000 + step
                while kmh > 0 {
                    kmh = Swift.max(0, 55.0 - rate * Double(t - 2000) / 1000.0)
                    if (t - 2000) % 1000 < step {
                        let pushed: Double = Swift.max(0, 55.0 - rate * Double(t - 2150) / 1000.0)
                        r.pushed(Double(RidingValues.round(pushed * 10)) / 10.0, t - 150)
                    }
                    r.asked(t - 100)
                    let got = r.answered(0, answer(Int(RidingValues.round(kmh * 10)) & 255), t)
                    asked += 1
                    if let got { shown += 1; check(Swift.abs(got - kmh) <= 0.051, "braking at \(rate) km/h/s, reads \(step) ms apart: \(kmh) shown as \(got)") }
                    t += step
                }
                check(r.stop() == .NONE, "hard braking is no fault")
                check(step == 300 ? shown * 2 >= asked : shown >= 1, "braking at \(rate), \(step) ms: \(shown) of \(asked) shown")
            }
        }
    }

    /// The loop as Session runs it: riding mode refreshes every second and stays open across a disconnect and a
    /// reconnect. With stopOnClose the next link's refresh starts the loop again and reads flow. (On the iPhone each link is
    /// its own Session with its own loop, so the stop is built in; this keeps Android's loop rule itself honest.)
    private func loopRide(_ stopOnClose: Bool) -> Int64 {
        let r = FastSpeedReads()
        let loop = FastSpeedReads.Loop()
        var tickPosted = false, ready = true
        var generation = 1, linked = -1
        var tickAt: Int64 = 0, secondLinkReads: Int64 = 0, answerAt: Int64 = -1
        var t: Int64 = 0
        while t <= 16_000 {
            defer { t += 10 }
            if t == 5000 { tickPosted = false; ready = false; generation += 1; if stopOnClose { loop.stop() } }
            if t == 8000 { ready = true; generation += 1 }
            if t % 1000 == 0 {
                if ready { r.pushed(5.0, t) }
                r.shown(t)
                if loop.start(true) { tickPosted = true; tickAt = t }
            }
            if answerAt >= 0 && t >= answerAt && linked == generation { r.answered(0, answer(52), t); answerAt = -1 }
            if tickPosted && t >= tickAt {
                if linked != generation { r.reset(FastSpeedReadsTests.LAYOUT); linked = generation; answerAt = -1 }
                r.expire(t)
                let wanted = r.wanted(true, ready, true, t)
                if !loop.keep(wanted, r.outstanding(), false) { tickPosted = false; continue }
                if r.due(wanted, false, t) { r.asked(t); answerAt = t + 150; if t >= 8000 { secondLinkReads += 1 } }
                tickAt = t + 50
            }
        }
        return secondLinkReads
    }

    /// F01: riding mode open across a disconnect and a reconnect; the loop starts again on the new link.
    func testReconnect() {
        let reads = loopRide(true)
        check(reads >= 15, "reads flow again after the reconnect: \(reads)")
        check(loopRide(false) == 0, "fixture: without the stop the loop stays marked running and never restarts")
        let loop = FastSpeedReads.Loop()
        check(!loop.start(false) && !loop.running(), "switch off: never starts")
        check(loop.start(true) && !loop.start(true), "started once: a second refresh doesn't start a second loop")
        check(loop.keep(false, true, false) && loop.keep(false, false, true) && loop.running(), "an answer out or a read queued keeps it")
        check(!loop.keep(false, false, false) && !loop.running() && loop.start(true), "nothing left: it ends, and the next refresh starts it")
    }

    func testUnasked() {
        let r = running(0)
        check(r.answered(0, answer(0x10), 50) == nil && r.answers() == 0, "an answer nobody here asked for (the connection's probe) is not ours")
    }

    /// Riding mode shows the newer of the push and the faster speed; nothing else takes the faster one.
    func testShown() {
        let v = RidingValues()
        v.sample(RidingValues.SPEED_KEY, 3.0, 0x92, 1000)
        v.fastSpeed(3.4, 1300)
        check(v.shownSpeed(1350).kmh == 3.4 && v.shownSpeed(1350).tenths && !v.shownSpeed(1350).stale, "a newer faster speed is shown, in tenths")
        check(v.speed(1350).kmh == 3.0, "speed() (the range estimate's input) stays on the push")
        check(v.speedTrace(1350, RidingValues.TRACE_KEEP_MS).count == 1, "the trace keeps only the push")
        let r = v.shownSpeedReading(1350)
        check(r?.value == 3.4 && r?.updatedMs == 1300 && r?.intervalMs == RidingValues.FAST_NOMINAL_MS, "the gauge glides to it at the faster pace")
        v.fastSpeed(3.6, 1600)
        v.fastSpeed(3.5, 1600)
        check(v.shownSpeed(1650).kmh == 3.6, "a repeat of the same time changes nothing")
        v.sample(RidingValues.SPEED_KEY, 3.7, 0x92, 2000)
        check(v.shownSpeed(2050).kmh == 3.7, "a newer push is shown")
        check((v.shownSpeedReading(2050)?.intervalMs ?? .max) <= RidingValues.FAST_NOMINAL_MS + 100, "and glides at the faster pace while it runs")
        v.fastSpeed(3.9, 2300)
        check(v.shownSpeed(2300 + RidingValues.FAST_SPEED_FRESH_MS + 1).kmh == 3.7, "a faster speed gone stale: the push again")
        v.fastSpeed(nil, -1)
        check(v.shownSpeed(2400).kmh == 3.7, "the reads stopped: the push")
        let none = RidingValues()
        none.fastSpeed(5.0, 1000)
        check(none.shownSpeed(1100).kmh == 5.0 && none.speed(1100).kmh == nil, "even before any push the faster speed is only shown")
    }

    /// Riding mode's stillness gates: moving when either the push or a fresh faster speed says so.
    func testGates() {
        check(RidingValues.gateKmh(0.0, 3.2, 1000, nil, -1, 1200) == 3.2, "push 0, a fresh faster 3.2: moving")
        check(RidingValues.gateKmh(4.0, 3.2, 1000, nil, -1, 1200) == 4.0, "push 4.0, faster 3.2: the higher")
        check(RidingValues.gateKmh(0.0, 0.0, 1000, nil, -1, 1200) == 0.0, "both 0: still")
        check(RidingValues.gateKmh(0.0, 3.2, 1000, nil, -1, 1000 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 0.0, "a faster speed gone stale: the push alone")
        check(RidingValues.gateKmh(0.0, nil, -1, nil, -1, 1200) == 0.0, "no faster speed: the push alone")
        check(RidingValues.gateKmh(nil, 0.0, 1000, nil, -1, 1200) == nil, "no push and a faster 0: still unknown")
        check(RidingValues.gateKmh(nil, 2.0, 1000, nil, -1, 1200) == 2.0, "no push and a faster 2.0: moving")
    }

    /// Riding mode's watcher: only with Volt in front, and not forever on a sample that no longer changes.
    /// Review of 3fda8f06, F01: the tune menu's close rule and change gate take the faster speed on screen while fresh.
    func testMenuSpeedTakesAFreshFasterSpeed() {
        let F = RidingValues.FAST_SPEED_FRESH_MS
        check(RidingFrames.menuKmh(connected: true, peakKmh: 0.0, fastKmh: 7.0, fastMs: 1000, nowMs: 1100) == 7.0, "pushes 0, faster 7: 7")
        check(RidingFrames.menuKmh(connected: true, peakKmh: nil, fastKmh: 7.0, fastMs: 1000, nowMs: 1100) == 7.0, "no push since the last look: 7")
        check(RidingFrames.menuKmh(connected: true, peakKmh: 9.0, fastKmh: 7.0, fastMs: 1000, nowMs: 1100) == 9.0, "the higher of the two")
        check(RidingFrames.menuKmh(connected: true, peakKmh: 0.0, fastKmh: 7.0, fastMs: 1000, nowMs: 1001 + F) == 0.0, "an old faster speed: the pushes")
        check(RidingFrames.menuKmh(connected: true, peakKmh: 0.0, fastKmh: nil, fastMs: -1, nowMs: 1100) == 0.0, "none: the pushes")
        check(RidingFrames.menuKmh(connected: false, peakKmh: 0.0, fastKmh: 7.0, fastMs: 1000, nowMs: 1100) == nil, "not connected: none")
        check(RidingFrames.menuKmh(connected: true, peakKmh: 3.0, fastKmh: 7.0, fastMs: 1_000, nowMs: 1_200) == 7.0, "Android #1022's case: 7")
        check(RidingFrames.menuKmh(connected: true, peakKmh: nil, fastKmh: 0.0, fastMs: 1000, nowMs: 1100) == nil, "a faster 0 never makes a missing peak a stop")
    }

    func testWatcher() {
        check(RidingValues.watchFastSpeed(true, 1000, 1100), "in front, a fresh sample: keep looking")
        check(!RidingValues.watchFastSpeed(false, 1000, 1100), "paused (Home, screen off): stop")
        check(!RidingValues.watchFastSpeed(true, 1000, 1000 + RidingValues.FAST_SPEED_FRESH_MS + 1), "the same sample for 1.5 s: stop")
        check(!RidingValues.watchFastSpeed(true, -1, 1100), "no sample: never starts")
    }

    /// The switch is an app preference: it travels in a backup (App preferences), absent is off.
    override class func tearDown() {
        print("FastSpeedReadsTests: \(checks) checks passed")
        super.tearDown()
    }

    func testBackupRow() {
        let p = PrefsRegistry.App.fasterLiveReadings
        check(p.rule.namespace == "app_settings" && p.rule.key == FastSpeedReads.KEY && p.rule.category == .preferences, "registered with App preferences")
        check(p.defaultValue == FastSpeedReads.DEFAULT_ON && FastSpeedReads.DEFAULT_ON, "absent is on (#1008): the shared default")
    }

    /// Android's maxNeverDips (#1015; review of 90f90eb0, F10): the Max riding mode shows never goes down between pushes. It
    /// keeps the highest faster speed shown since the latest push; only a push that disagrees takes it back to the session's.
    func testMaxNeverDips() {
        let v = RidingValues()
        v.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        v.fastSpeed(33.0, 1300)
        check(v.shownMaxKmh(30.0, 1350) == 33.0, "a new top of 33.0 on screen: Max 33.0")
        v.fastSpeed(31.5, 1600)
        check(v.shownMaxKmh(30.0, 1650) == 33.0, "a lower 31.5 next: Max stays 33.0 (\(String(describing: v.shownMaxKmh(30.0, 1650))))")
        v.fastSpeed(32.2, 1900)
        check(v.shownMaxKmh(30.0, 1950) == 33.0, "and 32.2: still 33.0")
        v.sample(RidingValues.SPEED_KEY, 32.0, 0x92, 2000)
        check(v.shownMaxKmh(33.0, 2050) == 33.0, "an agreeing push: 33.0, now the session's")
        v.fastSpeed(32.5, 2300)
        check(v.shownMaxKmh(33.0, 2350) == 33.0, "a lower faster speed after it: 33.0")

        let d = RidingValues()
        d.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        d.fastSpeed(33.0, 1300); _ = d.shownMaxKmh(30.0, 1350)
        d.fastSpeed(31.5, 1600)
        check(d.shownMaxKmh(30.0, 1650) == 33.0, "fixture: 33.0 held")
        d.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 2000)
        check(d.shownMaxKmh(30.0, 2050) == 30.0, "a disagreeing push: back to the session's 30.0, never kept")
        d.fastSpeed(31.0, 2300)
        check(d.shownMaxKmh(30.0, 2350) == 31.0, "a new faster top over it: 31.0")
        d.fastSpeed(30.4, 2600)
        check(d.shownMaxKmh(30.0, 2650) == 31.0, "a lower one after it: 31.0 held")
        d.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 3000)
        check(d.shownMaxKmh(31.0, 3050) == 31.0, "the next push agrees: 31.0, the session's")
        d.fastSpeed(40.0, 2900)
        check(d.shownMaxKmh(31.0, 3100) == 31.0, "an answer older than the push: not shown, not Max")

        let z = RidingValues()
        z.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        z.fastSpeed(33.0, 1300)
        check(z.shownMaxKmh(30.0, 1350) == 33.0, "fixture: 33.0 shown")
        z.fastSpeed(0.0, 1600)
        check(z.shownMaxKmh(30.0, 1650) == 33.0, "a faster 0: Max stays 33.0")
        z.fastSpeed(nil, 1900)
        check(z.shownMaxKmh(30.0, 1950) == 33.0, "an unsure answer (dropped): Max stays 33.0")
        check(z.shownMaxKmh(30.0, 1300 + RidingValues.FAST_SPEED_FRESH_MS + 500) == 33.0, "the faster speed aged out, no push yet: still 33.0")
        check(z.shownMaxKmh(35.0, 3000) == 35.0, "a higher session Max always shows")
        z.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 3100)
        check(z.shownMaxKmh(30.0, 3150) == 30.0, "the next push (disagreeing): the session's 30.0")
        z.fastSpeed(30.5, 3400)
        check(z.shownMaxKmh(30.0, 3450) == 30.5, "a new faster top: 30.5")
        z.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 4100)
        check(z.shownMaxKmh(30.0, 4150) == 30.0, "another disagreeing push: 30.0, the old 33.0 not back")

        let n = RidingValues()
        n.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000)
        check(n.shownMaxKmh(20.0, 1050) == 20.0, "a new session: its own Max, nothing of the last one's 33.0")
        check(n.shownMaxKmh(nil, 1100) == nil, "no Max yet stays none")

        // With FastSpeedReads deciding what shows and what Max agrees to, as riding mode wires them (refresh).
        let r = FastSpeedReads(); r.reset(FastSpeedReadsTests.LAYOUT); r.shown(0); r.pushed(3.0, 0)
        _ = r.top(0)
        let w = RidingValues()
        var pushMax = 0.0
        let ride: [[Double]] = [[0, 1, 30.0], [300, 0, 33.0], [600, 0, 31.5], [900, 0, 32.2], [1000, 1, 32.5], [1300, 0, 34.0],
                                [1600, 0, 33.6], [1900, 0, 33.0], [2000, 1, 33.5], [2300, 0, 30.0], [2600, 0, 29.0], [3000, 1, 29.0]]
        var last: Double?
        for e in ride {
            let t = Int64(e[0])
            if e[1] == 1 {
                r.pushed(e[2], t); w.sample(RidingValues.SPEED_KEY, e[2], 0x92, t); pushMax = Swift.max(pushMax, e[2])
                last = nil
            } else {
                r.asked(t - 200)
                check(r.answered(0, answer(Int(RidingValues.round(e[2] * 10)) & 255, false), t) != nil, "fixture: \(e[2]) shown at \(t)")
            }
            w.fastSpeed(r.sampleKmh(), r.sampleMs())
            let top = r.top(0)
            let shown = w.shownMaxKmh(top == nil ? pushMax : Swift.max(pushMax, top!), t + 10)
            check(shown != nil && (last == nil || shown! >= last!), "t=\(t): Max \(String(describing: shown)) never below the \(String(describing: last)) shown since the push")
            last = shown
        }
        check(last == 34.0, "the ride's Max: 34.0, agreed by the push at 2000 (\(String(describing: last)))")
    }

    // MARK: Android #1027 (riding polish around faster live readings), its rules as merged (main 4999080d)

    private func str(_ v: Double?) -> String { v.map { "\($0)" } ?? "nil" }

    /// Review of #1015, F01: the held faster peak survives a rebuilt riding mode inside a push gap (RidingHost.sceneTornDown
    /// → RidingSession.resume → a new RidingSession, Android's saved state), until a push other than the one it was shown
    /// over; only the same riding session takes it, and a held push time after now or another shape is ignored.
    func testHeldMaxRecreated() {
        let s = RidingSession(profileId: "p", scale: nil, nowMs: 500)
        s.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        s.values.fastSpeed(33.0, 1300)
        check(s.values.shownMaxKmh(30.0, 1350) == 33.0, "fixture: 33.0 shown over a Max of 30.0")
        s.values.fastSpeed(31.5, 1600)
        check(s.values.shownMaxKmh(30.0, 1650) == 33.0, "fixture: 33.0 held under a faster 31.5")
        // Through Resume's own parts, as Android's MainActivity saves and restores them.
        let r = s.resume()
        let saved = RidingSession.Resume.of(r.profileId, r.openedMs, r.distance(), speed: r.speed, autoEnds: r.autoEnds, linkSeen: r.linkSeen,
                                            leave: r.leaveState(), heldMax: r.heldMax)
        let again = RidingSession(profileId: "p", scale: nil, nowMs: 1700, resume: saved)
        check(again.values.shownMaxKmh(30.0, 1700) == 33.0, "recreated, before its first feed: Max 33.0 (\(str(again.values.shownMaxKmh(30.0, 1700))))")
        again.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        again.values.fastSpeed(31.5, 1600)
        check(again.values.shownMaxKmh(30.0, 1750) == 33.0, "recreated, the same push fed again: Max still 33.0 (\(str(again.values.shownMaxKmh(30.0, 1750))))")
        again.values.fastSpeed(32.0, 1900)
        check(again.values.shownMaxKmh(30.0, 1950) == 33.0, "a lower faster speed after it: 33.0")
        again.values.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 2000)
        check(again.values.shownMaxKmh(30.0, 2050) == 30.0, "the next push (disagreeing): back to the session's 30.0, never kept")
        // Only the same riding session takes it: a fresh open, another scooter, or a peak from a later time doesn't.
        let fresh = RidingSession(profileId: "p", scale: nil, nowMs: 1700)
        fresh.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        check(fresh.values.shownMaxKmh(30.0, 1750) == 30.0, "a new riding mode: its own Max")
        let other = RidingSession(profileId: "q", scale: nil, nowMs: 1700, resume: saved)
        other.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        check(other.values.shownMaxKmh(30.0, 1750) == 30.0, "another scooter's saved state: not taken")
        let later = RidingSession.Resume.of("p", 500, r.distance(), speed: r.speed, autoEnds: 0, linkSeen: true, leave: nil, heldMax: [33.0, 9_000, .nan])
        let future = RidingSession(profileId: "p", scale: nil, nowMs: 1700, resume: later)
        future.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        check(future.values.shownMaxKmh(30.0, 1750) == 30.0, "a held push time after now (another boot): ignored")
        let bad = RidingSession.Resume.of("p", 500, r.distance(), speed: r.speed, autoEnds: 0, linkSeen: true, leave: nil, heldMax: [33.0])
        check(RidingSession(profileId: "p", scale: nil, nowMs: 1700, resume: bad).values.shownMaxKmh(30.0, 1700) == 30.0, "another shape: ignored")
        check(RidingSession.Resume.of("p", 500, r.distance(), speed: r.speed, autoEnds: 0, linkSeen: true, leave: nil)?.heldMax == nil,
              "an older save without it: none")
        let none = RidingValues()
        none.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        check(none.shownMaxKmh(30.0, 1050) == 30.0 && none.heldMax() == nil, "nothing held: nothing to save")
    }

    /// Review of #1015, F02: a faster speed from the riding session just closed (landed before this one opened) is never
    /// held as the new session's Max, but shows while fresh, as a push from then would (review of #1027, F06).
    func testHeldMaxThisSession() {
        let s = RidingSession(profileId: "p", scale: nil, nowMs: 2000)
        s.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        s.values.fastSpeed(33.0, 1900)
        check(s.values.shownMaxKmh(30.0, 2050) == 30.0, "a faster 33.0 that landed before opening: not Max (\(str(s.values.shownMaxKmh(30.0, 2050))))")
        check(s.values.shownSpeed(2050).kmh == 33.0, "but shown while fresh, as a push from then would be (review of #1027, F06)")
        s.values.fastSpeed(31.5, 2200)
        check(s.values.shownMaxKmh(30.0, 2250) == 31.5 && s.values.shownSpeed(2250).kmh == 31.5, "the first one after opening: shown, and Max 31.5")
        let at = RidingSession(profileId: "p", scale: nil, nowMs: 2000)
        at.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000)
        at.values.fastSpeed(33.0, 2000)
        check(at.values.shownMaxKmh(30.0, 2050) == 33.0, "one landing as it opens counts (FastSpeedReads.top's line)")
    }

    /// Review of #1015, F03: a faster speed under Max's moving line (1 km/h) is shown, but never held as Max.
    func testHeldMaxMoving() {
        let v = RidingValues()
        v.sample(RidingValues.SPEED_KEY, 0.0, 0x92, 1000)
        v.fastSpeed(0.8, 1300)
        check(v.shownSpeed(1350).kmh == 0.8, "fixture: 0.8 shown")
        check(v.shownMaxKmh(0.0, 1350) == 0.0, "a crawl of 0.8: Max stays 0 (\(str(v.shownMaxKmh(0.0, 1350))))")
        v.sample(RidingValues.SPEED_KEY, 0.0, 0x92, 2000)
        check(v.shownMaxKmh(0.0, 2050) == 0.0, "and no drop at the next push")
        v.fastSpeed(RidingSpeed.MOVING_KMH, 2300)
        check(v.shownMaxKmh(0.0, 2350) == RidingSpeed.MOVING_KMH, "at the line: held, as the session's Max would take it")
        let speed = RidingSpeed(openedMs: 0)
        speed.accept(0.0, 1000)
        speed.top(0.8)
        check(speed.maxKmh() == 0.0, "the session's own rule: no Max under the line")
    }

    /// Review of #1022, F01, as #1027 F01 settled it: opening the menu looks once (openPicker), so a push from before it
    /// opened never counts against it; a faster answer still fresh (1.5 s) always does, so the change gate is never
    /// looser. Once that answer ages out, nothing from before the opening counts.
    func testMenuSinceOpen() {
        let r = running(0)
        r.asked(10)
        check(r.answered(0, answer(70, false), 100) == 7.0, "fixture: a faster 7.0 shown")
        r.pushed(0.0, 400)
        _ = r.takePeak(500)   // the menu opens at 500: its look takes everything so far
        let sheet = RidingFrames.PickerSheet()
        check(sheet.open(allowed: true), "fixture: open")
        var kmh = RidingFrames.menuKmh(connected: true, peakKmh: 0.0, fastKmh: r.takePeak(1000), fastMs: 1000, nowMs: 1000)
        check(kmh == 7.0 && !sheet.accept(speedKmh: kmh), "the 7.0 from before it opened, still fresh: a change is refused (\(str(kmh)))")
        let later = RidingFrames.PickerSheet()
        check(later.open(allowed: true), "fixture: open")
        kmh = RidingFrames.menuKmh(connected: true, peakKmh: 0.0, fastKmh: r.takePeak(100 + RidingValues.FAST_SPEED_FRESH_MS + 1), fastMs: 1700, nowMs: 1700)
        check(!later.update(speedKmh: kmh) && later.accept(speedKmh: kmh) && later.isOpen, "aged out: it stays open and takes changes (\(str(kmh)))")
        r.pushed(0.0, 1705)
        r.asked(1710)
        check(r.answered(0, answer(70, false), 1800) == 7.0, "fixture: a faster 7.0 after opening")
        kmh = RidingFrames.menuKmh(connected: true, peakKmh: nil, fastKmh: r.takePeak(1900), fastMs: 1900, nowMs: 1900)
        check(later.update(speedKmh: kmh) && !later.isOpen, "a faster 7.0 after it opened closes it (\(str(kmh)))")
    }

    /// Review of #1027, F01: a fresh faster 7 km/h over an older zero push; the menu opens (its opening look) and an option
    /// changes before the next answer lands: the change gate refuses it and the menu closes, as main's rule did.
    func testMenuGateFresh() {
        let r = running(0)
        r.pushed(0.0, 50)
        r.asked(60)
        check(r.answered(0, answer(70, false), 100) == 7.0, "fixture: a faster 7.0 over the zero push")
        let sheet = RidingFrames.PickerSheet()
        check(sheet.open(allowed: true), "fixture: the menu opens in the controls' hold")
        _ = r.takePeak(300)   // openPicker's opening look
        let kmh = RidingFrames.menuKmh(connected: true, peakKmh: nil, fastKmh: r.takePeak(500), fastMs: 500, nowMs: 500)
        let closes = sheet.update(speedKmh: kmh)
        let accepted = sheet.accept(speedKmh: kmh)
        check(!accepted, "a change with a fresh faster 7.0 on screen is refused (look \(str(kmh)))")
        check(closes && !sheet.isOpen, "and the menu closes, as on main")
        check(r.takePeak(600) == 7.0 && r.takePeak(700) == 7.0, "every look sees the fresh 7.0")
    }

    /// Review of #1027, F01: on seeded random rides (Android's own, java.util.Random(1027)), every look of the close rule and
    /// change gate is at least main's rule at that moment, and a change it accepts main's would too.
    func testMenuNeverLooser() {
        var rnd = JavaRandom(1027)
        var looks = 0, refusedByFast = 0
        for _ in 0..<400 {
            let f = running(0)
            var t: Int64 = 0
            for _ in 0..<80 {
                let wide = rnd.nextInt(8) == 0
                t += Int64(20 + rnd.nextInt(wide ? 2500 : 400))
                let pick = rnd.nextInt(12)
                if pick < 2 { f.pushed(Double(rnd.nextInt(120)) / 10.0, t) }
                else if pick < 5 {
                    let connected = rnd.nextInt(8) != 0
                    let pushPeak: Double? = rnd.nextInt(3) == 0 ? nil : Double(rnd.nextInt(80)) / 10.0
                    let main = RidingFrames.menuKmh(connected: connected, peakKmh: pushPeak, fastKmh: f.sampleKmh(), fastMs: f.sampleMs(), nowMs: t)
                    let now = RidingFrames.menuKmh(connected: connected, peakKmh: pushPeak, fastKmh: f.takePeak(t), fastMs: t, nowMs: t)
                    check(main == nil || now != nil && now! >= main!, "never below main's rule: \(str(main)) -> \(str(now))")
                    let a = RidingFrames.PickerSheet(), b = RidingFrames.PickerSheet()
                    _ = a.open(allowed: true); _ = b.open(allowed: true)
                    check(a.accept(speedKmh: main) || !b.accept(speedKmh: now), "never accepted where main's refused: \(str(main)) -> \(str(now))")
                    check(!a.update(speedKmh: main) || b.update(speedKmh: now), "closes wherever main's closes: \(str(main)) -> \(str(now))")
                    looks += 1
                    if let m = main, m >= RidingFrames.MENU_CLOSE_KMH, pushPeak == nil || pushPeak! < RidingFrames.MENU_CLOSE_KMH { refusedByFast += 1 }
                } else if pick == 5 { f.showing(rnd.nextBoolean()) }
                else if pick == 6 {
                    f.asked(t)
                    let status = rnd.nextInt(10) == 0 ? 1 : 0
                    let byte = rnd.nextInt(120)
                    f.answered(status, answer(byte, rnd.nextBoolean()), t + 10)
                    t += 10
                } else {
                    f.asked(t)
                    let byte = rnd.nextInt(120)
                    let at = t + 20 + Int64(rnd.nextInt(200))
                    f.answered(0, answer(byte, false), at)
                    t += 220
                }
                f.expire(t)
            }
        }
        check(looks > 5000 && refusedByFast > 200, "the rides exercise the fast-only refusals: \(looks) looks, \(refusedByFast)")
    }

    /// Review of #1022, F02: the faster speeds' peak since the last look, so a brief crossing of 4 mph between refreshes
    /// closes the menu; and never looser than the newest sample alone (java.util.Random(1022)).
    func testMenuPeak() {
        let r = running(0)
        _ = r.takePeak(0)
        r.asked(200); check(r.answered(0, answer(70, false), 300) == 7.0, "fixture: 7.0")
        r.asked(300); check(r.answered(0, answer(60, false), 600) == 6.0, "fixture: then 6.0")
        let kmh = RidingFrames.menuKmh(connected: true, peakKmh: nil, fastKmh: r.takePeak(1000), fastMs: 1000, nowMs: 1000)
        check(kmh != nil && kmh! >= RidingFrames.MENU_CLOSE_KMH, "7.0 then 6.0 between refreshes: the 7.0 closes the menu (\(str(kmh)))")
        check(r.takePeak(1100) == 6.0, "a look starts the peak over; the newest 6.0, still fresh, stays")
        r.asked(1100); check(r.answered(0, answer(80, false), 1150) == 8.0, "fixture: 8.0")
        r.asked(1150); check(r.answered(0, answer(60, false), 1500) == 6.0, "fixture: 8.0 then 6.0")
        let aged = r.takePeak(2700)
        check(aged == 6.0, "the 8.0 aged out (1.55 s): the fresh 6.0 (\(str(aged)))")
        check(r.takePeak(2800) == 6.0 && r.takePeak(1500 + RidingValues.FAST_SPEED_FRESH_MS + 1) == nil, "and over again, until the 6.0 ages out")
        let v = running(0)
        v.asked(10); v.answered(0, answer(70, false), 100)
        v.showing(false)
        check(v.takePeak(200) == nil, "verifying: none")
        var rnd = JavaRandom(1022)
        for _ in 0..<300 {
            let f = running(0)
            var t: Int64 = 0, lastLook: Int64 = 0
            _ = f.takePeak(0)
            for _ in 0..<60 {
                t += Int64(50 + rnd.nextInt(400))
                if rnd.nextInt(6) == 0 { f.pushed(Double(rnd.nextInt(90)) / 10.0, t) }
                else if rnd.nextInt(3) == 0 {
                    let sample = f.sampleKmh(), at = f.sampleMs()
                    let before: Double? = sample != nil && at > lastLook && t - at <= RidingValues.FAST_SPEED_FRESH_MS ? sample : nil
                    let after = f.takePeak(t)
                    check(before == nil || after != nil && after! >= before!, "never below the newest fresh sample: \(str(before)) -> \(str(after))")
                    lastLook = t
                } else {
                    f.asked(t)
                    let byte = rnd.nextInt(90)
                    f.answered(0, answer(byte, false), t + 20 + Int64(rnd.nextInt(200)))
                    t += 220
                }
            }
        }
    }

    /// Review of #1022, F03: a tap on the still-learning cue opens the sheet on the close rule's own speed and the live
    /// fast-aware one (RidingFrames.tapKmh), so a tap while pulling away is refused.
    func testLearningTap() {
        let why = RangeLearning.Why.LEARNING
        let look = RidingFrames.menuKmh(connected: true, peakKmh: 5.0, fastKmh: 7.0, fastMs: 1000, nowMs: 1000)
        let live = RidingValues.gateKmh(5.0, 7.0, 1000, nil, -1, 1000)
        check(!RangeLearning.opens(why, stopped: true, kmh: RidingFrames.tapKmh(look, live)), "a faster 7.0 while the push reads 5.0: refused")
        check(!RangeLearning.opens(why, stopped: true, kmh: RidingFrames.tapKmh(7.0, 6.0)), "a 7.0 since the last look, 6.0 now: refused")
        check(!RangeLearning.opens(why, stopped: true, kmh: RidingFrames.tapKmh(nil, 7.0)), "nothing since the last look, 7.0 live: refused")
        check(RangeLearning.opens(why, stopped: true, kmh: RidingFrames.tapKmh(2.0, 3.0)), "slow: opens")
        check(RangeLearning.opens(why, stopped: true, kmh: RidingFrames.tapKmh(nil, nil)), "no speed at all: opens, as before")
        check(RidingFrames.tapKmh(3.0, nil) == 3.0 && RidingFrames.tapKmh(nil, 4.0) == 4.0, "either alone")
    }

    /// Review of #1019 F02 and #1027 F03: Halo's ring top covers the faster speed shown and the Max shown (the held peak
    /// included, after a rebuild too), not only pushes and the trip max.
    func testRingTop() {
        let trace = RidingValues().speedTrace(0, 1000)
        let seen = RidingFrames.fastest(trace, 28.0, 30.6)
        check(seen == 30.6 && RidingFrames.ringTop(seen, "km") == 35, "pushes and trip max 28, faster 30.6 shown: top 35 (\(str(seen)))")
        check(RidingFrames.fastest(trace, 28.0, 20.0) == 28.0, "a slower faster speed leaves the trip max")
        check(RidingFrames.fastest(trace, nil, nil) == nil && RidingFrames.fastest(trace, 28.0, nil) == 28.0, "none shown: as before")
        let v = RidingValues()
        v.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 1000)
        v.fastSpeed(30.6, 1300)
        let withShown = RidingFrames.fastest(v.speedTrace(1350, RidingValues.TRACE_KEEP_MS), 28.0, v.shownSpeed(1350).kmh)
        check(withShown == 30.6, "through RidingValues: 30.6 (\(str(withShown)))")
        let s = RidingSession(profileId: "p", scale: nil, nowMs: 500)
        s.speedCollector().accept(28.0, 1000)
        s.values.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 1000)
        s.values.fastSpeed(30.6, 1300)
        check(s.values.shownMaxKmh(s.maxKmh(), 1350) == 30.6, "fixture: Max 30.6 over pushes of 28")
        let r = s.resume()
        let again = RidingSession(profileId: "p", scale: nil, nowMs: 1700, resume: RidingSession.Resume.of(r.profileId, r.openedMs, r.distance(), speed: r.speed,
                                  autoEnds: r.autoEnds, linkSeen: r.linkSeen, leave: r.leaveState(), heldMax: r.heldMax))
        again.values.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 1000)
        again.values.fastSpeed(25.0, 1650)
        let rebuilt = RidingFrames.fastest(again.values.speedTrace(1700, RidingValues.TRACE_KEEP_MS), 28.0, again.values.shownSpeed(1700).kmh)
        check(rebuilt == 28.0, "fixture: trace, trip max and speed shown alone say 28 (\(str(rebuilt)))")
        let top = RidingFrames.higher(rebuilt, again.values.shownMaxKmh(again.maxKmh(), 1700))
        check(top == 30.6 && RidingFrames.ringTop(top, "km") == 35, "with the session's held Max: 30.6, top 35 (\(str(top)))")
        check(RidingFrames.higher(nil, nil) == nil && RidingFrames.higher(2.0, nil) == 2.0 && RidingFrames.higher(.nan, 3.0) == 3.0, "higher: either alone")
    }

    /// Review of #1019, F03: a tiny faster peak a push agreed with raises Max, but leaves Avg at 0 while no push has moved;
    /// the pushes' own top is an eighth saved number when a faster peak made the two differ (review of #1027, F05).
    func testAverageAgreedPeak() {
        let s = RidingSpeed(openedMs: 0)
        s.accept(0.0, 1000)
        s.accept(0.0, 2000)
        s.top(1.2)
        s.accept(0.0, 3000)
        check(s.maxKmh() == 1.2, "fixture: Max 1.2")
        check(s.averageKmh() == 0, "Avg stays 0, not a dash (\(str(s.averageKmh())))")
        s.accept(10.0, 4000)
        check(s.averageKmh() != nil && s.averageKmh()! > 0, "pushes that move: an average")
        let moving = RidingSpeed(openedMs: 0)
        moving.accept(20.0, 1000)
        check(moving.averageKmh() == nil, "a moving push with no measurable time: the dash, as before")
        let restored = RidingSpeed(openedMs: 0, saved: s.state(), nowMs: 5000)
        check(restored.averageKmh() != nil && restored.averageKmh()! > 0, "restored: its average")
        let agreed = RidingSpeed(openedMs: 0)
        agreed.accept(0.0, 1000)
        agreed.top(1.2)
        let back = RidingSpeed(openedMs: 0, saved: agreed.state(), nowMs: 2000)
        check(back.maxKmh() == 1.2 && back.averageKmh() == 0, "restored from saved state: Avg still 0, Max kept (\(str(back.averageKmh())))")
        check(agreed.state().count == 8 && back.state().count == 8, "the pushes' own top saved when a faster peak made it differ")
        let older = RidingSpeed(openedMs: 0, saved: Array(agreed.state().prefix(7)), nowMs: 2000)
        check(older.maxKmh() == 1.2 && older.averageKmh() == nil, "a save without it: the rule before (a dash)")
        let odd = RidingSpeed(openedMs: 0, saved: [1, 1.2, 0, 0, 1000, 0, 1000, 5.0], nowMs: 2000)
        check(odd.averageKmh() == nil && odd.maxKmh() == 1.2, "a saved pushes' top above the top is capped at it")
        check(RidingSpeed(openedMs: 0, saved: [1, 1.2, 0, 0, 1000, 0, 1000, .nan], nowMs: 2000).averageKmh() == nil, "not a number: as a save without it")
        check(RidingSpeed(openedMs: 0, saved: [Double](repeating: 0, count: 9), nowMs: 2000).maxKmh() == nil, "another shape: ignored")
        check(moving.state().count == 7 && s.state().count == 7, "no faster peak over the pushes: saved as before (7)")
    }

    /// Review of #1019, F04: once the speed is gone, "last" names the last speed riding mode showed: the faster one when it
    /// was still on screen, the push when that showed after it; kept across a rebuild (review of #1027, F04).
    func testLastShown() {
        let v = RidingValues()
        v.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000)
        v.fastSpeed(28.0, 6000)
        check(v.shownSpeed(6100).kmh == 28.0, "fixture: 28.0 shown")
        check(v.shownSpeed(7100).kmh == 28.0, "fixture: the push is gone, the faster 28.0 still shows")
        v.fastSpeed(nil, 7200)
        let gone = v.shownSpeed(7300)
        check(gone.kmh == nil && gone.lastKmh == 28.0, "last 28.0, the speed shown, not the push's 20.0 (\(str(gone.lastKmh)))")
        let w = RidingValues()
        w.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000)
        w.fastSpeed(28.0, 1300)
        check(w.shownSpeed(1350).kmh == 28.0, "fixture: 28.0 shown")
        w.fastSpeed(nil, 1500)
        check(w.shownSpeed(1600).kmh == 20.0, "fixture: the link lost, the push's 20.0 shows (dim once stale)")
        check(w.shownSpeed(1000 + RidingValues.SPEED_GONE_MS + 100).lastKmh == 20.0, "then last 20.0, the last on screen")
        let p = RidingValues()
        p.sample(RidingValues.SPEED_KEY, 18.4, 0x92, 1000)
        check(p.shownSpeed(1000 + RidingValues.SPEED_GONE_MS + 100).lastKmh == 18.4, "pushes only: last 18.4")
        check(RidingValues().shownSpeed(0).lastKmh == nil, "nothing yet: no last")
        let s = RidingSession(profileId: "p", scale: nil, nowMs: 500)
        s.values.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000)
        s.values.fastSpeed(28.0, 6000)
        check(s.values.shownSpeed(6100).kmh == 28.0, "fixture: 28.0 shown, pushes stalled at 20.0")
        let r = s.resume()
        check(r.heldMax?.count == 3 && r.heldMax?[2] == 28.0, "saved: the last speed shown")
        let again = RidingSession(profileId: "p", scale: nil, nowMs: 6200, resume: RidingSession.Resume.of(r.profileId, r.openedMs, r.distance(), speed: r.speed,
                                  autoEnds: r.autoEnds, linkSeen: r.linkSeen, leave: r.leaveState(), heldMax: r.heldMax))
        again.values.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000)
        let after = again.values.shownSpeed(7300)
        check(after.kmh == nil && after.lastKmh == 28.0, "recreated, then the speed goes: last 28.0, not 20.0 (\(str(after.lastKmh)))")
        let bad = RidingValues()
        bad.heldMax([.nan, -1, -3.0], 100)
        check(bad.heldMax() == nil, "a negative last speed: ignored")
        bad.heldMax([.nan, -1, 12.5], 100)
        check(bad.heldMax()?[2] == 12.5 && bad.heldMax()![0].isNaN, "a last speed alone, no held peak: kept")
    }

    /// Review of #1019, F06: a 0x71 read queued while it was wanted isn't sent if, by the time it reaches the radio, riding
    /// mode closed or Volt left the screen; it leaves nothing outstanding, and the next read is asked as usual.
    func testRadioBoundary() {
        let r = running(0)
        check(r.due(wanted(r, 100), false, 100), "fixture: due at 100, queued behind a long read")
        let at = FastSpeedReads.SHOWN_HOLD_MS + 1
        check(!r.send(r.wanted(true, true, true, at), false, at), "riding mode closed since: not sent")
        check(!r.outstanding() && r.reads() == 0 && !r.expire(at + FastSpeedReads.ANSWER_TIMEOUT_MS), "nothing outstanding, no read, no miss")
        let b = running(0)
        check(!b.send(b.wanted(true, true, false, 200), false, 200) && !b.outstanding() && b.reads() == 0, "Volt left the screen: not sent")
        check(!b.send(b.wanted(false, true, true, 200), false, 200), "the switch turned off: not sent")
        check(!b.send(b.wanted(true, false, true, 200), false, 200), "the link no longer ready: not sent")
        check(!b.send(b.wanted(true, true, true, 200), true, 200) && !b.outstanding(), "a write started since: dropped, as before")
        check(b.due(wanted(b, 300), false, 300), "after a dropped read the next is due as usual")
        check(b.send(b.wanted(true, true, true, 300), false, 300) && b.outstanding() && b.reads() == 1, "still wanted: sent and asked")
    }
}

/// Replays ios/Parity/fast-speed-reads-v1.json (tests/ParityExportFastSpeedReads.java): unwrap(), reachKmh(), window()
/// and nearest() over a grid, bit for bit; every seeded ride's answers shown, the sum of the shown speeds, Max's share and
/// the stop, answer for answer with Android's FastSpeedReads; the random bytes on a stop-and-go ride, answer by answer; and
/// #1027's seeded rides of pushes, answers, showing changes, sends at the radio and the tune menu's looks, event for event.
final class FastSpeedReadsParityTests: XCTestCase {
    private func d(_ v: Any?) -> Double? { Parity.double(v) }

    func testUnwrapGrid() throws {
        let rows = try XCTUnwrap(try Parity.load("fast-speed-reads-v1.json")["unwrap"] as? [[Any]])
        XCTAssertGreaterThan(rows.count, 500)
        for row in rows {
            let wire = Double(row[0] as! Int) / 10.0, ref = Double(row[1] as! Int) / 10.0, since = Int64(row[2] as! Int)
            let tag = "wire \(wire) ref \(ref) since \(since)"
            XCTAssertEqual(FastSpeedReads.unwrap(wire, ref, since), row[3] is NSNull ? nil : d(row[3]), tag)
            XCTAssertEqual(FastSpeedReads.reachKmh(since, true), d(row[4]), tag)
            let w = FastSpeedReads.window(ref, 0, since / 3, since / 2, since)
            XCTAssertEqual(w[0], d(row[5]), tag)
            XCTAssertEqual(w[1], d(row[6]), tag)
            XCTAssertEqual(FastSpeedReads.nearest(wire, ref), d(row[7]), tag)
        }
    }

    func testSeededRidesAnswerForAnswer() throws {
        let rows = try XCTUnwrap(try Parity.load("fast-speed-reads-v1.json")["rides"] as? [[Any]])
        XCTAssertEqual(rows.count, 540)
        let variants: [(Int64, Int64, Int64)] = [(-1, -1, -1), (2500, 4500, -1), (-1, -1, 4000)]
        for row in rows {
            let model = Character(row[0] as! String), seed = Int64(row[1] as! Int), v = variants[row[2] as! Int]
            var seeded = JavaRandom(seed)
            let segments = FastSpeedReadsTests.segments(&seeded)
            let ride = FastSpeedReadsTests.ride(segments, seed, v.0, v.1, v.2, model)
            let tag = "\(model) seed \(seed) variant \(row[2])"
            XCTAssertEqual(Int(ride.summary[0]), row[3] as? Int, "answers shown, " + tag)
            XCTAssertEqual(Int(ride.summary[1]), row[4] as? Int, "answers, " + tag)
            XCTAssertEqual(Int(ride.shownTenths), row[5] as? Int, "shown speeds' sum, " + tag)
            XCTAssertEqual(Int(ride.agreedTenths), row[6] as? Int, "Max's share, " + tag)
            XCTAssertEqual(ride.stop.rawValue, row[7] as? String, "stop, " + tag)
        }
    }

    func testRandomBytesAnswerByAnswer() throws {
        let rows = try XCTUnwrap(try Parity.load("fast-speed-reads-v1.json")["junk"] as? [[Any]])
        let junk = FastSpeedReadsTests.running(0)
        var rnd = JavaRandom(7)
        var time: Int64 = 0, n = 0, i = 0
        while i < 60 && junk.stop() == .NONE {
            time += 1000
            junk.pushed(i % 20 < 8 ? 0.0 : 20.0, time)
            for k in 0..<3 {
                let b = rnd.nextInt(256), k64 = Int64(k)
                junk.asked(time + 10 + 300 * k64)
                let got = junk.answered(0, FastSpeedReadsTests.answer(b, false), time + 150 + 300 * k64)
                let row = rows[n]; n += 1
                XCTAssertEqual(b, row[0] as? Int)
                XCTAssertEqual(got, row[1] is NSNull ? nil : d(row[1]), "answer \(n)")
                XCTAssertEqual(junk.stop().rawValue, row[2] as? String, "answer \(n)")
                XCTAssertEqual(junk.movingKmh(), row[3] is NSNull ? nil : d(row[3]), "answer \(n)")
            }
            i += 1
        }
        XCTAssertEqual(n, rows.count)
        XCTAssertEqual(junk.stop(), .DISAGREES)
    }

    func testLooksAndSendsEventForEvent() throws {
        let rides = try XCTUnwrap(try Parity.load("fast-speed-reads-v1.json")["looks"] as? [[Any]])
        XCTAssertEqual(rides.count, 60)
        var looks = 0
        for (n, ride) in rides.enumerated() {
            let events = ride[0] as! [[Any]], end = ride[1] as! [Any]
            let f = FastSpeedReads()
            f.reset(FastSpeedReadsTests.LAYOUT); f.shown(0); f.pushed(3.0, 0)
            for (i, e) in events.enumerated() {
                func n64(_ k: Int) -> Int64 { Int64(e[k] as! Int) }
                let tag = "ride \(n) event \(i) \(e)"
                var t = n64(1)
                switch e[0] as! Int {
                case 0: f.pushed(d(e[2])!, t)
                case 1:
                    let look = f.takePeak(t)
                    XCTAssertEqual(look, e[2] is NSNull ? nil : d(e[2]), tag)
                    looks += 1
                case 2: f.showing(e[2] as! Bool)
                case 3: XCTAssertEqual(f.send(e[2] as! Bool, e[3] as! Bool, t), e[4] as? Bool, tag)
                default:
                    f.asked(t)
                    t = n64(2)
                    let got = f.answered(e[3] as! Int, FastSpeedReadsTests.answer(e[4] as! Int, e[5] as! Bool), t)
                    XCTAssertEqual(got, e[6] is NSNull ? nil : d(e[6]), tag)
                }
                f.expire(t)
            }
            XCTAssertEqual([f.reads(), f.answers(), f.misses()], [Int64(end[0] as! Int), Int64(end[1] as! Int), Int64(end[2] as! Int)], "ride \(n)")
            XCTAssertEqual(f.stop().rawValue, end[3] as? String, "ride \(n)")
        }
        XCTAssertEqual(looks, 1195)
    }
}
