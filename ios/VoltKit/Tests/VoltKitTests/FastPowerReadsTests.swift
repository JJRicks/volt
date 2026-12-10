import XCTest
@testable import VoltKit

/// Android's tests/FastPowerReadsTest.java (#1006, #1008), case for case: the 0x72 battery read's voltage and current on
/// synthesized answers shaped like the UT5 Ultra X's (36 bytes after the status byte, mV at 2-5, mA at 6-9, little-endian,
/// sign-magnitude), the read scheduler alternating with the 0x71 read (cadence, the write-in-flight pause, the miss, error
/// and layout stops, each stopping the power reads only), the agreement with the push (a throttle cut from 58 A, regen
/// starting before the push, a held reading the next push confirms or contradicts), a reconnect, the seeded rides
/// (java.util.Random, the same seeds), and riding mode showing the faster power under the existing sign rules without
/// recording it. Not ported: the power bar's glide (shownPowerReading; the iPhone's riding mode doesn't glide) and the
/// BleController source checks (the Session wiring is tested in FastPowerReadsSessionTests).
final class FastPowerReadsTests: XCTestCase {
    static var checks = 0
    private func check(_ ok: Bool, _ message: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        FastPowerReadsTests.checks += 1
        XCTAssertTrue(ok, message(), file: file, line: line)
    }
    override class func tearDown() {
        print("FastPowerReadsTests: \(checks) checks passed")
        super.tearDown()
    }

    static func le32(_ b: inout [UInt8], _ at: Int, _ v: Int64) { for i in 0..<4 { b[at + i] = UInt8(truncatingIfNeeded: v >> (8 * Int64(i))) } }
    /// Java's Math.round for these (half up).
    static func jround(_ x: Double) -> Int64 { Int64((x + 0.5).rounded(.down)) }
    /// A 0x72 answer's payload (after the status byte) as the Ultra X sends it: mV at 2-5, mA at 6-9 (bit 31: regen).
    static func answer(_ volts: Double, _ amps: Double) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: FastPowerReads.LENGTH)
        p[1] = 87; p[10] = 98; p[11] = 21
        le32(&p, 2, jround(volts * 1000))
        let ma = jround(Swift.abs(amps) * 1000)
        le32(&p, 6, amps < 0 ? ma | 0x8000_0000 : ma)
        return p
    }
    /// A home report's payload (0x90, after the status byte): V at 8-11, I at 12-15, 17 bytes like the Ultra X's.
    static func push(_ volts: Double, _ amps: Double) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 17)
        p[2] = 87
        le32(&p, 8, jround(volts * 1000))
        let ma = jround(Swift.abs(amps) * 1000)
        le32(&p, 12, amps < 0 ? ma | 0x8000_0000 : ma)
        return p
    }
    private func answer(_ v: Double, _ a: Double) -> [UInt8] { FastPowerReadsTests.answer(v, a) }

    func testDecode() {
        let s = FastPowerReads.decode(answer(63.21, 12.5), FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, nil)
        check(s != nil && Swift.abs(s!.volts - 63.21) < 1e-9 && Swift.abs(s!.amps - 12.5) < 1e-9, "63.21 V, 12.5 A")
        check(Swift.abs(s!.watts - 63.21 * 12.5) < 1e-6, "watts = V x I")
        let r = FastPowerReads.decode(answer(64.8, -9.69), 2, 6, nil)!
        check(r.amps == -9.69 && r.watts < 0, "bit 31 set: regen, negative (sign-magnitude, not two's complement)")
        check(FastPowerReads.decode(answer(64.8, 3.0), 2, 6, 1)!.amps == -3.0, "a separate sign state of 1 (0x79) signs it as Telemetry does")
        check(FastPowerReads.decode(answer(64.8, 3.0), 2, 6, 0)!.amps == 3.0, "sign state 0: as the bits say")
        check(FastPowerReads.decode(answer(0, 3.0), 2, 6, nil) == nil, "0 V is absent")
        check(FastPowerReads.decode([UInt8](repeating: 0, count: 8), 2, 6, nil) == nil, "too short")
        let p = FastPowerReads.push(FastPowerReadsTests.push(59.66, -7.93), nil)
        check(p != nil && p!.volts == 59.66 && p!.amps == -7.93, "0x90's voltage and current at 8 and 12, same rule")
        // Telemetry decodes the same bytes the same way (one sign rule for both).
        let t = Telemetry()
        t.accept(cmd: 0x72, dataWithStatus: [0] + answer(61.5, -4.25), elapsedMs: 100)
        check(Swift.abs((t.number("current_a") ?? 0) - -4.25) < 1e-9 && Swift.abs((t.number("voltage_v") ?? 0) - 61.5) < 1e-9,
              "Telemetry reads this answer as 61.5 V, -4.25 A too")
    }

    /// Reads run only behind the model gate, the switch, the link, Volt in front and riding mode's heartbeat.
    func testGate() {
        let r = FastPowerReads()
        r.reset(false); r.shown(0)
        check(!r.wanted(true, true, true, 10), "no model gate: no reads")
        r.supported(true)
        check(r.wanted(true, true, true, 10), "gate, switch, link, front, shown: wanted")
        check(!r.wanted(false, true, true, 10) && !r.wanted(true, false, true, 10) && !r.wanted(true, true, false, 10), "switch off, link not ready or Volt behind: none")
        check(!r.wanted(true, true, true, 10 + FastPowerReads.SHOWN_HOLD_MS + 1), "riding mode gone quiet: they end")
    }

    /// One extra read at a time on the link: 0x71 and 0x72 alternate, each about every 300-350 ms.
    func testCadence() {
        let speed = FastSpeedReads(), power = FastPowerReads()
        speed.reset([14, 0]); power.reset(true)
        let counts = alternate(speed, power, 0, 10_000, false, -1)
        check(counts[0] >= 25 && counts[1] >= 25, "both run: \(counts[0]) x 0x71, \(counts[1]) x 0x72 in 10 s")
        check(counts[2] == 0, "never two extra reads out at once")
        check(Int64(counts[0]) <= 10_000 / FastSpeedReads.PERIOD_MS + 1 && Int64(counts[1]) <= 10_000 / FastPowerReads.PERIOD_MS + 1, "never faster than their periods")
    }

    /// BleController's tick with both readers (answers land 150 ms after the ask, pushes every 1000 ms). Returns {0x71 asked,
    /// 0x72 asked, overlaps, 0x72 asked during the write}.
    private func alternate(_ speed: FastSpeedReads, _ power: FastPowerReads, _ from: Int64, _ to: Int64, _ refuse72: Bool, _ writeFrom: Int64) -> [Int] {
        var speeds = 0, powers = 0, overlaps = 0, duringWrite = 0
        var speedAnswerAt: Int64 = -1, powerAnswerAt: Int64 = -1
        var t = from
        while t <= to {
            defer { t += 10 }
            if t % 1000 == 0 { speed.pushed(20.0, t); power.pushed(63.0, 10.0, t); speed.shown(t); power.shown(t) }
            if speedAnswerAt >= 0 && t >= speedAnswerAt { speed.answered(0, FastSpeedReadsTests.answer(200, false), t); speedAnswerAt = -1 }
            if powerAnswerAt >= 0 && t >= powerAnswerAt { power.answered(refuse72 ? 1 : 0, answer(63.0, 10.0), nil, t); powerAnswerAt = -1 }
            if t % 50 != 0 { continue }
            let writeBusy = writeFrom >= 0 && t >= writeFrom && t < writeFrom + 2000
            speed.expire(t); power.expire(t)
            let sw = speed.wanted(true, true, true, t), pw = power.wanted(true, true, true, t)
            if !power.outstanding() && speed.due(sw, writeBusy, t) { speed.asked(t); speeds += 1; speedAnswerAt = t + 150 }
            if power.due(pw, true, writeBusy, speed.outstanding(), t) {
                power.asked(t, false); powers += 1; powerAnswerAt = t + 150
                if writeBusy { duringWrite += 1 }
            }
            if speed.outstanding() && power.outstanding() { overlaps += 1 }
        }
        return [speeds, powers, overlaps, duringWrite]
    }

    private func running(_ t: Int64) -> FastPowerReads { let r = FastPowerReads(); r.reset(true); r.shown(t); return r }

    /// A write in progress pauses the 0x72 read (due() and again at the radio, Session.pump).
    func testWriteInFlight() {
        let r = running(0)
        check(!r.due(true, true, true, false, 1000), "a write in flight: no 0x72 read")
        check(r.due(true, true, false, false, 1000), "after it: reads again")
        check(!r.due(true, false, false, false, 1000), "the read policy dropped 0x72: none")
        let speed = FastSpeedReads(), power = FastPowerReads()
        speed.reset([14, 0]); power.reset(true)
        let counts = alternate(speed, power, 0, 6000, false, 2000)
        check(counts[3] == 0 && counts[1] >= 8, "none asked during a 2 s write, and they go on after it: \(counts[1])")
    }

    /// A refused 0x72 stops the power reads only; the speed reads go on. A refused 0x71 leaves the power reads running.
    func testRefusedStopsOnlyPower() {
        let speed = FastSpeedReads(), power = FastPowerReads()
        speed.reset([14, 0]); power.reset(true)
        let counts = alternate(speed, power, 0, 5000, true, -1)
        check(power.stop() == .REFUSED && counts[1] == 1, "one refusal stops the power reads: \(counts[1])")
        check(speed.stop() == .NONE && counts[0] >= 12, "speed reads go on, now unhindered: \(counts[0])")
        check(!power.wanted(true, true, true, 4000) && power.sampleW() == nil, "stopped: not wanted, nothing shown")
        let s2 = FastSpeedReads(), p2 = FastPowerReads()
        s2.reset([14, 0]); p2.reset(true)
        s2.shown(0); s2.asked(0); s2.answered(1, [], 100)
        check(s2.stop() == .REFUSED, "fixture: the 0x71 read refused")
        let c2 = alternate(s2, p2, 1000, 5000, false, -1)
        check(p2.stop() == .NONE && c2[1] >= 10, "power reads go on alone: \(c2[1])")
    }

    func testMisses() {
        let r = running(0)
        var t: Int64 = 0
        for i in 0..<FastPowerReads.MISSES_TO_STOP {
            check(r.due(true, true, false, false, t), "due \(i)")
            r.asked(t, false); t += FastPowerReads.ANSWER_TIMEOUT_MS
            check(r.expire(t), "a miss \(i)")
            check(!r.due(true, true, false, false, t + FastSpeedReads.Late.LATE_MS), "none while it waits for its late answer")
            t += FastSpeedReads.Late.LATE_MS + 1
        }
        check(r.stop() == .MISSES && r.misses() == 3, "three in a row: stopped")
        let s = running(0)
        s.pushed(63, 10, 0)
        s.asked(0, false); s.expire(1000)
        s.answered(0, answer(63, 10), nil, 1100)
        check(s.answers() == 0 && s.due(true, true, false, false, 1100), "its late answer is its own; the next read goes")
        s.asked(1100, false); s.answered(0, answer(63, 10), nil, 1250)
        check(s.answers() == 1 && !s.outstanding(), "the read out's own answer")
        s.asked(1550, false); s.expire(2550); s.asked(8600, false); s.expire(9600)
        check(s.stop() == .NONE, "an answer resets the count")
    }

    // Android #1032 (late replies; review of 079416b1): one possible owner for every 0x72 reply, and the battery poll's own
    // 0x72 never crosses a faster one.

    /// Session's routing of a 0x72 reply (handle, fastFrame): the read policy hears it unless it is a faster read's own
    /// (FastPowerReads.Reply.own); then FastPowerReads takes every 0x72 reply (one that isn't a faster read's answers the
    /// poll's own read). Returns whether telemetry takes it.
    @discardableResult
    private func route(_ policy: ReadPolicy, _ r: FastPowerReads, _ status: Int, _ payload: [UInt8], _ now: Int64) -> Bool {
        let who = r.reply(now)
        if !who.own { policy.responded(cmd: FastPowerReads.CMD, status: status, dataLength: payload.count, nowMs: now) }
        r.answered(status, payload, nil, now)
        return who != .OWN
    }
    private func policy() -> ReadPolicy { ReadPolicy.forLayer(.shared) }

    /// Review of #1019 round 2, F13: the read policy stops asking for a refused optional read (0x72) for the rest of the
    /// link. Fed the faster read's refusal, it stopped the regular battery poll for the link. A faster read's refusal (its
    /// own, late or not) stops the faster power only; a refusal of a read the poll joined is the poll's too, as before.
    func testPollKeepsGoing() {
        let policy = policy()
        check(!policy.isLegacy && policy.allowed(.battery), "fixture: an adaptive policy asks for 0x72")
        let r = running(0)
        r.pushed(63, 10, 0)
        r.asked(100, false)
        check(r.reply(250) == .OWN, "the faster read's own reply")
        check(!route(policy, r, 3, [], 250), "not telemetry's")
        check(r.stop() == .REFUSED && !r.wanted(true, true, true, 300), "a refused faster read stops the faster power")
        check(policy.allowed(.battery) && policy.periodicBattery() == [.battery], "and the battery poll still asks for 0x72")
        let late = self.policy()
        let l = running(0)
        l.asked(0, false); l.expire(1000)
        check(l.reply(1200) == .LATE_OWN, "a timed-out faster read's late reply is still the faster read's")
        route(late, l, 3, [], 1200)
        check(l.stop() == .REFUSED && late.allowed(.battery), "late and refused: the faster power stops, the poll goes on")
        let joined = self.policy()
        let j = running(0)
        j.asked(0, false); j.share()
        check(j.reply(150) == .SHARED && route(joined, j, 3, [], 150), "shared with the poll: telemetry's too")
        check(!joined.allowed(.battery) && j.stop() == .REFUSED, "a shared refusal stops the poll, as before")
        let joinedLate = self.policy()
        let jl = running(0)
        jl.asked(0, true); jl.expire(1000)
        check(jl.reply(1300) == .LATE_SHARED, "a shared read's late reply")
        route(joinedLate, jl, 3, [], 1300)
        check(!joinedLate.allowed(.battery), "is the poll's too, as before")
        let own = self.policy()
        let n = running(0)
        check(n.reply(50) == .NONE && route(own, n, 0, answer(63, 10), 50) && own.answered(.battery), "the poll's answer: telemetry's and the policy's")
        route(own, n, 3, [], 2100)
        check(!own.allowed(.battery) && n.stop() == .NONE, "the poll's own refusal stops the poll, never the faster power")
        let order = self.policy()
        let o = running(0)
        o.asked(0, false); o.expire(1000)
        route(order, o, 0, answer(63, 10), 1100)
        check(o.reply(1200) == .NONE, "the late answer taken, the next reply is the poll's")
        route(order, o, 3, [], 1200)
        check(!order.allowed(.battery) && o.stop() == .NONE, "the poll's refusal is the poll's")
        let quiet = self.policy()
        quiet.requested(.battery, nowMs: 0); quiet.tick(nowMs: ReadPolicy.silenceMs)
        check(quiet.allowed(.battery), "fixture: one silence of the poll's own leaves it asking")
    }

    /// Session's 0x72 wiring around FastPowerReads and the read policy: pump (the battery poll's own 0x72 asks other(): one
    /// that joins the faster read out is the poll's request too, one that goes is the poll's own, one skipped isn't asked at
    /// all) and handle/fastFrame (route()).
    private final class Bus {
        let policy: ReadPolicy
        let r: FastPowerReads
        let route: (Int, [UInt8], Int64) -> Bool
        init(_ policy: ReadPolicy, _ r: FastPowerReads, _ route: @escaping (ReadPolicy, FastPowerReads, Int, [UInt8], Int64) -> Bool) {
            self.policy = policy; self.r = r
            self.route = { route(policy, r, $0, $1, $2) }
        }
        /// The poll's 0x72 reaches the radio: true when it goes.
        @discardableResult
        func poll(_ now: Int64) -> Bool {
            let o = r.other(now)
            if o != .SKIP { policy.requested(.battery, nowMs: now) }
            return o == .SEND
        }
        @discardableResult
        func reply(_ status: Int, _ payload: [UInt8], _ now: Int64) -> Bool { route(status, payload, now) }
        /// fastTick from from to to (every 50 ms): the first time a faster read is due it goes; its time, or -1.
        func faster(_ from: Int64, _ to: Int64) -> Int64 {
            var t = from
            while t <= to {
                r.expire(t)
                if r.due(true, true, false, false, t) { r.asked(t, false); return t }
                t += 50
            }
            return -1
        }
    }
    private func bus(_ policy: ReadPolicy, _ r: FastPowerReads) -> Bus { Bus(policy, r) { self.route($0, $1, $2, $3, $4) } }

    /// Review of 079416b1, F01 (rule 3): the battery poll's own 0x72 is slow (over a second). A faster 0x72 that went once
    /// the poll's timed out took the poll's late reply as its own, and its refusal then reached the read policy as the
    /// poll's: 0x72 suppressed for the link. A faster 0x72 never goes while the poll's is out or in its late window.
    func testLatePollReply() {
        let policy = policy()
        let r = running(0)
        r.pushed(63, 10, 0)
        let bus = bus(policy, r)
        check(bus.poll(0), "fixture: the poll's 0x72 goes")
        var faster = bus.faster(50, 1_050)
        let fed = bus.reply(0, answer(63, 10), 1_100)
        if faster < 0 { faster = bus.faster(1_100, 9_000) }
        bus.reply(3, [], faster + 150)
        check(policy.allowed(.battery) && policy.periodicBattery() == [.battery], "the battery poll still asks for 0x72")
        check(fed && policy.answered(.battery), "the poll's answer, over a second late, is the poll's: telemetry's and the policy's")
        check(faster >= 1_100, "no faster 0x72 while the poll's is out or waiting: \(faster)")
        check(r.stop() == .REFUSED, "the refused faster read stops the faster power only")
        let q = running(0)
        let quiet = self.bus(self.policy(), q)
        quiet.poll(0)
        let after = quiet.faster(50, 20_000)
        check(after > FastPowerReads.ANSWER_TIMEOUT_MS + FastSpeedReads.Late.LATE_MS, "the poll's reply lost: the faster reads wait \(after) ms")
        let two = running(0)
        let b2 = self.bus(self.policy(), two)
        b2.poll(0); b2.poll(100)
        b2.reply(0, answer(63, 10), 300)
        check(!two.due(true, true, false, false, 350), "one reply in: the faster read still waits")
        b2.reply(0, answer(63, 10), 400)
        check(two.due(true, true, false, false, 400), "both in: it goes")
    }

    /// Review of 079416b1, F02 (rule 3): a faster 0x72 lost, the poll's own 0x72 went while its late window was open, and
    /// the poll's answer was taken as the faster read's late one: the policy never heard it and counted a silence; twice,
    /// and the battery poll stopped. The poll's 0x72 doesn't go while a faster read waits for its late answer (nothing is
    /// asked of the policy for it), so the two never cross.
    func testPollInFasterWindow() {
        let policy = policy()
        let r = running(0)
        let bus = bus(policy, r)
        var anySent = false, lateOwn = true
        var base: Int64 = 0
        while base < 24_000 {
            r.shown(base); r.asked(base, false); r.expire(base + 1_000)
            let sent = bus.poll(base + 1_500)
            anySent = anySent || sent
            lateOwn = lateOwn && r.reply(base + 1_600) == .LATE_OWN
            if sent { bus.reply(0, answer(63, 10), base + 1_700) }
            policy.tick(nowMs: base + 4_500)
            base += 8_000
        }
        check(policy.allowed(.battery), "the battery poll still asks for 0x72")
        check(!anySent, "the poll's 0x72 doesn't go while a faster read waits for its late answer")
        check(lateOwn, "a reply then can only be the faster read's late one")
    }

    /// Review of 692bf814, F04/F05: the battery poll's 0x72 every 2 s, one reply lost, the rest answered. The poll's reads
    /// were one count and one last-send time, so the lost one never let go while the polls kept coming, and the faster power
    /// never asked again on that link. Each poll's read closes on its own: an answer frees its own read, and the lost one's
    /// window closes ANSWER_TIMEOUT_MS + LATE_MS (7 s) after it went.
    func testLostPollReply() {
        let policy = policy()
        let r = running(0)
        let bus = bus(policy, r)
        var first: Int64 = -1, pollReply: Int64 = -1, fasterReply: Int64 = -1
        var faster = 0
        var t: Int64 = 0
        while t <= 30_000 {
            if t == pollReply { bus.reply(0, answer(63, 10), t); pollReply = -1 }
            if t == fasterReply { bus.reply(0, answer(63, 10), t); fasterReply = -1 }
            // The poll every 2 s; the first one's reply is lost, every later one's lands 200 ms after it went.
            if t % 2_000 == 0 && bus.poll(t) && t > 0 { pollReply = t + 200 }
            r.expire(t)
            if fasterReply < 0 && r.due(true, true, false, false, t) {
                r.asked(t, false); faster += 1; fasterReply = t + 100
                if first < 0 { first = t }
            }
            t += 50
        }
        let window = FastPowerReads.ANSWER_TIMEOUT_MS + FastSpeedReads.Late.LATE_MS
        check(first > window && first <= window + 100, "one lost poll reply holds the faster power for its own window only: the first faster read at \(first)")
        check(faster > 40, "and the faster power goes on while the polls keep coming: \(faster) reads")
        check(r.stop() == .NONE && policy.allowed(.battery), "nothing stopped")
    }

    /// Review of 692bf814, F03: a faster 0x72 lost, and the compatibility check started inside its late window. On Android
    /// the check's 0x72 was counted as an attempt (DiscoveryCoordinator.transmitted) before other() skipped it, twice: the
    /// check ended with 0x72 silent, and the read policy stopped the battery poll for the link; there a read that would be
    /// skipped is no attempt (skips(), DiscoveryCoordinator.skipped). On the iPhone a check's own reads never meet other()
    /// (Session.pump: a check's queued read goes once the check counts it), so nothing is skipped: the check's 0x72 goes at
    /// once and is answered, and the battery poll still asks for 0x72. Its reply is taken in the trackers as the faster read's
    /// late answer (never shown), so the read policy counts at most one silence for it, which the poll's next answer clears.
    func testCheckInFasterWindow() {
        let policy = policy()
        let r = running(0)
        r.asked(0, false); r.expire(1_000)
        check(r.skips(1_500), "fixture: another sender's 0x72 would be skipped now (a faster read waits for its late answer)")
        let discovery = DiscoveryCoordinator(startMs: 1_500)
        var replies: [Int: Int64] = [:]
        var sent: Int64 = -1
        var lateOwn = false
        var t: Int64 = 1_500
        while t <= 40_000 && !discovery.finished(t) {
            for (cmd, at) in replies where at <= t {
                let power = cmd == FastPowerReads.CMD
                if power { lateOwn = r.reply(t) == .LATE_OWN; route(policy, r, 0, answer(63, 10), t) }
                discovery.onFrame(cmd, 0, power ? FastPowerReads.LENGTH : 40, t)
                replies[cmd] = nil
            }
            policy.tick(nowMs: t)
            // discoveryTick, then Session.pump for the check's queued read: it goes once the check counts it, without asking
            // the trackers, and the read policy hears its request.
            if let cmd = discovery.nextRead(t), discovery.transmitted(cmd, t) {
                if cmd == FastPowerReads.CMD {
                    policy.requested(.battery, nowMs: t)
                    if sent < 0 { sent = t }
                }
                replies[cmd] = t + 100
            }
            t += 100
        }
        // finishDiscovery: normal polling stops asking for what the check found silent on every attempt.
        var power: DiscoveryCoordinator.Read?
        for read in discovery.reads {
            if read.outcome == .NO_RESPONSE && read.attempts >= DiscoveryCoordinator.maxAttempts(read.cls),
               let command = ReadCommand(rawValue: UInt8(read.cmd)) { policy.unanswered(command) }
            if read.cmd == FastPowerReads.CMD { power = read }
        }
        check(policy.allowed(.battery) && policy.periodicBattery() == [.battery], "the battery poll still asks for 0x72")
        check(power?.outcome == .READ_SUPPORTED && power?.attempts == 1, "the check's 0x72: one attempt, answered (\(String(describing: power)))")
        check(sent > 1_500 && sent <= 1_000 + FastSpeedReads.Late.LATE_MS, "it went inside the faster read's late window: \(sent)")
        check(lateOwn, "its reply was the faster read's late answer in the trackers (never shown)")
        check(r.stop() == .NONE, "nothing stopped: \(r.stop())")
    }

    /// Review of 692bf814, F02: the connection's own 0x72 and 0x71 go before the link is ready and are tracked (other()), but
    /// replies before ready never reached the trackers, so an answered read stayed counted and held the faster reads. Every
    /// 0x71 and 0x72 reply reaches them, ready or not (Session.fastEarly; the wiring: FastPowerReadsSessionTests and
    /// FastSpeedReadsSessionTests' Ultra X ride, which no longer waits out the probe's window).
    func testEarlyReplies() {
        let r = running(0)
        check(r.other(0) == .SEND, "fixture: the connection's 0x72 goes")
        r.answered(0, answer(63, 10), nil, 150)
        check(r.free(200) && r.due(true, true, false, false, 200), "answered before ready: nothing outstanding, the faster reads go")
    }

    /// Review of 079416b1, F03 (rule 3): the poll joined a faster 0x72 that was never answered; a newer faster-only 0x72
    /// went and was refused, and its refusal was taken as the lost shared read's late reply: the poll suppressed. No faster
    /// read goes while an older one waits for its late answer.
    func testSharedLostThenRefused() {
        let policy = policy()
        let r = running(0)
        let bus = bus(policy, r)
        r.asked(0, false)
        check(!bus.poll(50) && r.shared(), "fixture: the poll joins the faster read out")
        let next = bus.faster(1_000, 20_000)
        bus.reply(3, [], next + 150)
        policy.tick(nowMs: next + 150)
        check(policy.allowed(.battery), "a newer faster-only refusal never lands on the lost shared read: the battery poll goes on")
        check(next > 1_000 + FastSpeedReads.Late.LATE_MS, "no faster read while the shared read's late window is open: \(next)")
        check(r.stop() == .REFUSED, "the faster power stopped")
    }

    /// Review of 079416b1, F05 (rule 4): any 0x72 reply resets the misses in a row; scattered losses never stop the reads.
    func testAnyReplyResets() {
        let r = running(0)
        r.pushed(63, 10, 0)
        let answeredRead = [false, true, false, true, false]
        var n = 0
        var answerAt: Int64 = -1
        var t: Int64 = 0
        while t <= 60_000 && r.stop() == .NONE {
            defer { t += 10 }
            if answerAt >= 0 && t >= answerAt { r.answered(0, answer(63, 10), nil, t); answerAt = -1 }
            if t % 50 != 0 { continue }
            r.shown(t); r.expire(t)
            if r.due(true, true, false, false, t) {
                r.asked(t, false)
                if n >= answeredRead.count || answeredRead[n] { answerAt = t + 150 }
                n += 1
            }
        }
        check(r.stop() == .NONE && n > answeredRead.count, "lost, answered, lost, answered, lost: still reading (\(n) reads)")
        let u = running(0)
        u.asked(0, false); u.expire(1_000); u.asked(7_100, false); u.expire(8_100)
        u.answered(0, answer(63, 10), nil, 16_000)
        u.asked(16_100, false); u.expire(17_100)
        check(u.stop() == .NONE, "two misses, the poll's reply, a miss: still reading")
    }

    /// One possible owner at a time (FastSpeedReads.Late, Others): a late answer never takes the newer read's place.
    func testLateAnswers() {
        let r = running(0)
        r.pushed(63, 10, 900)
        r.asked(0, false); r.expire(1000)
        check(!r.due(true, true, false, false, 1000) && r.other(1050) == .SKIP, "while it waits for its late answer no 0x72 goes, ours or the poll's")
        check(r.reply(1100) == .LATE_OWN && r.answered(0, answer(63, 10), nil, 1100) == nil && r.sampleW() == nil, "the late answer: not shown")
        check(r.due(true, true, false, false, 1100), "it closes the window: the next read goes")
        r.asked(1100, false)
        check(r.reply(1200) == .OWN && r.answered(0, answer(63, 11), nil, 1200) != nil, "the newer read's own answer is shown")
        check(r.answers() == 1 && r.misses() == 1 && r.reads() == 2, "counted once each: \(r.answers())/\(r.misses())/\(r.reads())")
        let w = running(0)
        w.asked(0, false); w.expire(1000)
        let open: Int64 = 1000 + FastSpeedReads.Late.LATE_MS
        check(w.reply(open) == .LATE_OWN && w.reply(open + 1) == .NONE, "past the late window: nobody's")
        check(w.due(true, true, false, false, open + 1), "and the next read goes")
        w.asked(10_000, false); w.expire(11_000); w.reset(true); w.shown(11_000)
        check(w.reply(11_100) == .NONE && w.due(true, true, false, false, 11_100), "a new link waits for no late answer")
        let bad = running(0)
        bad.asked(0, false); bad.expire(1000)
        bad.answered(0, Array(answer(63, 10).prefix(35)), nil, 1200)
        check(bad.stop() == .LAYOUT, "a late answer of 35 bytes: stopped")
    }

    func testLayout() {
        let r = running(0)
        r.pushed(63, 10, 0)
        r.asked(100, false)
        check(r.answered(0, Array(answer(63, 10).prefix(35)), nil, 250) == nil && r.stop() == .LAYOUT, "35 bytes: not this model's layout, stopped")
        let u = running(0)
        check(u.answered(0, answer(63, 10), nil, 50) == nil && u.answers() == 0, "an answer nobody here asked for (the poll's) is not ours")
    }

    /// The ride's throttle cut: pushes 58.3 A then -0.1 A, the reads between them falling 58.3, 48.3, 32.7.
    func testThrottleOff() {
        let r = running(0)
        let v = RidingValues()
        r.pushed(62.0, 58.3, 1000); v.sample(RidingValues.POWER_KEY, 62.0 * 58.3, 0x90, 1000)
        let amps = [58.3, 48.3, 32.7], volts = [62.0, 62.9, 63.8]
        var t: Int64 = 1000
        for i in 0..<amps.count {
            r.shown(t)
            r.asked(t + 150, false)
            t += 300
            let s = r.answered(0, answer(volts[i], amps[i]), nil, t)
            check(s != nil && Swift.abs(s!.amps - amps[i]) < 1e-9, "read \(i) used: \(amps[i]) A")
            v.fastPower(r.sampleW(), r.sampleMs())
            let shown = v.shownPower(t)
            check(Swift.abs((shown.watts ?? 0) - volts[i] * amps[i]) < 1e-6 && shown.direction == .DRAW, "riding mode shows it: \(String(describing: shown.watts))")
            check(v.shownPowerReading(t)?.sourceCmd == 0x72, "the bar glides to it")
            check(Swift.abs((v.power(t).watts ?? 0) - 62.0 * 58.3) < 1e-6, "power() itself stays on the push in between")
        }
        r.pushed(64.9, -0.1, 2050); v.sample(RidingValues.POWER_KEY, 64.9 * -0.1, 0x90, 2050)
        check(r.stop() == .NONE, "no stop through the cut")
        check(v.shownPower(2060).watts == 64.9 * -0.1 && v.shownPowerReading(2060)?.sourceCmd == 0x90, "the newer push is shown again")
    }

    /// Braking: regen shows before the push says so (pushes 43.0 A then -5.9 A; reads -2.2 and -3.0 between).
    func testRegenOnset() {
        let r = running(0)
        let v = RidingValues()
        r.pushed(61.0, 43.0, 1000); v.sample(RidingValues.POWER_KEY, 61.0 * 43.0, 0x90, 1000)
        r.asked(1300, false)
        let a = r.answered(0, answer(64.5, -2.2), nil, 1450)
        check(a != nil && a!.watts < 0, "-2.2 A 450 ms after a 43 A push: within 15 A + 80 A/s, used")
        v.fastPower(r.sampleW(), r.sampleMs())
        let p = v.shownPower(1460)
        check(p.direction == .REGEN && (p.watts ?? 0) < 0, "shown as regen (negative) before the push says so")
        r.asked(1650, false); r.answered(0, answer(64.6, -3.0), nil, 1800)
        v.fastPower(r.sampleW(), r.sampleMs())
        check(Swift.abs((v.shownPower(1810).watts ?? 0) - 64.6 * -3.0) < 1e-6, "then -3.0 A")
        check(v.power(1810).peakRegenW == 0 && v.power(1810).direction == .DRAW, "peaks and the stored direction stay on the push")
    }

    /// A reading far from the push is held back; the next push confirms it (early news) or contradicts it (stop).
    func testHeld() {
        let r = running(0)
        r.pushed(62, 5, 1000)
        r.asked(1050, false)
        check(r.answered(0, answer(62, 50), nil, 1100) == nil && r.sampleW() == nil, "45 A off 100 ms after the push: held, not shown")
        r.pushed(62, 48, 2000)
        check(r.stop() == .NONE, "the next push came to it: no stop")
        r.asked(2100, false)
        check(r.answered(0, answer(62, 47), nil, 2200) != nil, "and reads are used again")
        let bad = running(0)
        bad.pushed(62, 5, 1000)
        bad.asked(1050, false); bad.answered(0, answer(62, 300), nil, 1100)
        bad.pushed(62, 5.5, 2000)
        check(bad.stop() == .DISAGREES && bad.sampleW() == nil, "300 A, and the next push says 5.5: stopped (DISAGREES)")
        let volts = running(0)
        volts.pushed(62, 5, 1000)
        volts.asked(1050, false)
        check(volts.answered(0, answer(6.2, 5), nil, 1100) == nil, "a voltage 10x off: held")
        volts.pushed(62, 5, 2000)
        check(volts.stop() == .DISAGREES, "not confirmed: stopped")
        check(FastPowerReads.agrees(62, 5 + 15 + 80, 62, 5, 1000) && !FastPowerReads.agrees(62, 5 + 15 + 80.5, 62, 5, 1000), "tolerance: 15 A + 80 A per second")
        check(FastPowerReads.agrees(62 + 10, 5, 62, 5, 1000) && !FastPowerReads.agrees(62 + 10.1, 5, 62, 5, 1000), "and 5 V + 5 V per second")
    }

    /// No push to anchor it (none yet, or older than PUSH_FRESH_MS): not used, no stop.
    func testNoAnchor() {
        let r = running(0)
        r.asked(100, false)
        check(r.answered(0, answer(62, 5), nil, 250) == nil && r.stop() == .NONE, "no push yet: not used")
        r.pushed(62, 5, 1000)
        r.asked(1000 + FastPowerReads.PUSH_FRESH_MS, false)
        check(r.answered(0, answer(62, 5), nil, 1001 + FastPowerReads.PUSH_FRESH_MS) == nil, "a push older than 2.5 s: not used")
    }

    /// A reconnect starts everything again: stops, samples, pushes and counts.
    func testReconnect() {
        let r = running(0)
        r.pushed(62, 5, 0)
        r.asked(100, false); r.answered(0, answer(62, 6), nil, 250)
        r.asked(400, false); r.answered(2, [], nil, 550)
        check(r.stop() == .REFUSED && r.sampleW() == nil, "refused on the first link")
        r.reset(true); r.shown(5000)
        check(r.stop() == .NONE && r.reads() == 0 && r.sampleW() == nil, "the new link starts clean")
        r.asked(5100, false)
        check(r.answered(0, answer(62, 6), nil, 5250) == nil, "the old link's push doesn't anchor the new one")
        r.pushed(62, 6, 6000); r.asked(6100, false)
        check(r.answered(0, answer(62, 7), nil, 6250) != nil, "the new link's push does")
        r.asked(6400, false); r.reset(true)
        check(!r.outstanding(), "a read out on the old link isn't waited for")
    }

    /// Rides shaped like the owner's (FastPowerReadsTest.rides, the same java.util.Random seeds): no stop, every read with
    /// a fresh push used, except one asked before the latest push landed (never shown over that newer push).
    func testRides() {
        for seed in 1...25 {
            let out = FastPowerReadsTests.ride(Int64(seed))
            check(out.stop == .NONE, "seed \(seed): no stop")
            check(out.used >= out.asked - out.early - 3, "seed \(seed): \(out.used) of \(out.asked) used (\(out.early) asked before a push)")
            check(out.shownEarly == 0, "seed \(seed): asked before the latest push: not shown")
        }
    }
    struct RideOut { var used = 0, asked = 0, early = 0, shownEarly = 0; var stop: FastSpeedReads.Stop = .NONE; var wattsSum = 0.0 }
    /// FastPowerReadsTest.rides, one seed: also the sum of every accepted power (for the parity file).
    static func ride(_ seed: Int64) -> RideOut {
        var rnd = JavaRandom(seed)
        let r = FastPowerReads(); r.reset(true); r.shown(0)
        var amps = 0.0, target = 0.0
        var trace = [Double](repeating: 0, count: 70_001)
        for t in 0..<trace.count {
            if t % 800 == 0 { target = rnd.nextDouble() < 0.2 ? -10 + rnd.nextDouble() * 6 : rnd.nextDouble() * 58 }
            let step = 0.06
            amps += Swift.max(-step, Swift.min(step, target - amps))
            trace[t] = amps
        }
        var nextPush: Int64 = 1000, askAt: Int64 = 300, answerAt: Int64 = -1, measured: Int64 = -1, lastPush: Int64 = -1, askedAt: Int64 = -1
        var out = RideOut()
        for t64 in 0..<Int64(trace.count) {
            let t = Int(t64)
            if t64 == nextPush {
                let at = Swift.max(0, t - rnd.nextInt(150))
                r.pushed(65 - 0.1 * trace[at], trace[at], t64); lastPush = t64; nextPush += 1040 + Int64(rnd.nextInt(60))
            }
            if t64 == answerAt {
                let before = lastPush > askedAt
                if before { out.early += 1 }
                let m = Int(measured)
                let s = r.answered(0, answer(65 - 0.1 * trace[m], trace[m]), nil, t64)
                if let s { out.used += 1; out.wattsSum += s.watts }
                if before && s != nil { out.shownEarly += 1 }
                answerAt = -1
            }
            if t64 == askAt {
                r.shown(t64); r.asked(t64, false); out.asked += 1; askedAt = t64
                answerAt = t64 + 100 + Int64(rnd.nextInt(300)); measured = t64 + Int64(rnd.nextInt(Int(answerAt - t64))); askAt = answerAt + 200
            }
        }
        out.stop = r.stop()
        return out
    }

    /// Only riding mode's shown power takes the faster one: energy, peaks and the scale stay on the push.
    func testShown() {
        let v = RidingValues()
        v.sample(RidingValues.POWER_KEY, 600, 0x90, 1000)
        let energy = v.rideEnergyWh(), drawScale = v.scale.drawW
        v.fastPower(5000.0, 1300)
        check(v.shownPower(1310).watts == 5000.0, "the newer faster power is shown")
        check(v.power(1310).watts == 600 && v.power(1310).peakDrawW == 600, "power() and its peak stay on the push")
        check(v.rideEnergyWh() == energy && v.scale.drawW == drawScale && !v.takeScaleChanged(), "no energy, no scale growth from it")
        v.fastPower(4000.0, 1200)
        check(v.shownPower(1310).watts == 5000.0, "an older faster sample is ignored")
        v.fastPower(nil, -1)
        check(v.shownPower(1310).watts == 600, "dropped (stopped or reconnected): the push")
    }

    /// The sign rule (PowerSign): a signed current shows draw / regen; an unsigned one keeps the push's reading.
    func testSignRule() {
        let signed = RidingValues()
        signed.sample(RidingValues.POWER_KEY, 300, 0x90, 1000)
        signed.fastPower(-250.0, 1300)
        check(signed.shownPower(1310).direction == .REGEN && signed.shownPower(1310).watts == -250, "signed: regen, negative")
        signed.fastPower(800.0, 1600)
        check(signed.shownPower(1610).direction == .DRAW, "signed: draw")
        let unsigned = RidingValues()
        unsigned.sample(RidingValues.SIGN_KEY, 254, 0x79, 900)
        unsigned.sample(RidingValues.POWER_KEY, 300, 0x90, 1000)
        unsigned.fastPower(-250.0, 1300)
        check(unsigned.shownPower(1310).watts == 300 && unsigned.shownPowerReading(1310)?.sourceCmd == 0x90, "a current this scooter doesn't sign: the push stays")
    }

    /// Stale or disagreeing: the push.
    func testFallback() {
        let v = RidingValues()
        v.sample(RidingValues.POWER_KEY, 300, 0x90, 1000)
        v.fastPower(700.0, 1300)
        check(v.shownPower(1300 + RidingValues.FAST_POWER_FRESH_MS).watts == 700, "fresh: the faster power")
        let later = v.shownPower(1301 + RidingValues.FAST_POWER_FRESH_MS).watts
        check(later == nil || later == 300, "older than 1.5 s: the push (or nothing once that's stale)")
        let none = RidingValues()
        none.fastPower(700.0, 1300)
        check(none.shownPower(1310).watts == nil, "no push at all: nothing")
        let r = running(0)
        r.pushed(62, 5, 1000)
        r.asked(1050, false); r.answered(0, answer(62, 300), nil, 1100)
        r.pushed(62, 5, 2000)
        v.fastPower(r.sampleW(), r.sampleMs())
        check(r.sampleW() == nil && v.shownPower(1310).watts == 300, "disagreed and stopped: the push")
    }

    func testSummary() {
        let s = FastSpeedReads()
        s.reset([14, 0]); s.shown(0); s.asked(0); s.answered(0, FastSpeedReadsTests.answer(10, false), 150)
        let p = running(0)
        p.asked(300, false); p.answered(0, answer(62, 5), nil, 450); p.asked(800, false); p.expire(1800)
        check(s.summary(p) == "Faster readings: 3 reads, 2 answers, 1 misses", "the activity line counts both, numbers only: \(s.summary(p))")
        check(s.summary() == s.summary(nil), "speed alone as before")
    }
}

extension JavaRandom {
    /// java.util.Random.nextDouble: 53 random bits.
    mutating func nextDouble() -> Double {
        let hi = Int64(next(26)), lo = Int64(next(27))
        return Double((hi << 27) + lo) * 0x1.0p-53
    }
}
