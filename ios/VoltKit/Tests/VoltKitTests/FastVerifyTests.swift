import XCTest
@testable import VoltKit

/// Android's tests/FastVerifyTest.java (#1008, its round-1 fixes), case for case: Faster live readings' automatic check on
/// synthesized rides only (reports about once a second, the ride read's byte wrapping every 25.6 km/h, the battery read's
/// current fresher than the reports): a well-behaved model passes for speed and for power; a wrong length, a byte 0 that
/// isn't the speed, a speed in whole km/h, a 0x72 with its voltage elsewhere, a refusal and a scooter that never leaves
/// walking pace don't; nothing faster shows before VERIFIED; misses, the write pause and a reconnect mid-check; the stored
/// verdict across restarts and app updates; a later disagreement and its demotion; hard stops, a constant byte, a strike
/// keeping moving evidence, the DISAGREES stop as evidence, power loaded-only, an answer asked before a push; #1017's slow
/// way (a 20 km/h-limited model, an Eco cap, stop-and-go, each constant byte, the fine levels' edges) and the descent on both
/// ways (a trip-maximum byte, a wrap, an alias past a wrap); the switch's
/// default, the backup's exclusion and the diagnostics row. Not ported: the BleController source checks (the Session wiring
/// is tested in FastPowerReadsSessionTests instead).
final class FastVerifyTests: XCTestCase {
    static let LAYOUT = [14, 0]
    static var checks = 0
    private func check(_ ok: Bool, _ message: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        FastVerifyTests.checks += 1
        XCTAssertTrue(ok, message(), file: file, line: line)
    }
    override class func tearDown() {
        print("FastVerifyTests: \(checks) checks passed")
        super.tearDown()
    }
    typealias Link = FastVerify.Link
    typealias Record = FastVerify.Record

    private func model(_ serial: String, _ pid: String) -> DeviceDescriptor {
        DeviceDescriptor.of(serial: serial, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1000)
    }

    /// Which scooters are checked: every identified family not verified by hand; never the simulator or an unknown one.
    func testModels() {
        let L = FastVerifyTests.LAYOUT
        check(ModelRegistry.rideReadSpeedToVerify(model("Q2585ZZ9US7777777", "25852")) == nil, "UT5 Ultra X: verified by hand, no check")
        check(ModelRegistry.rideReadSpeedToVerify(model("Q2538ZZ9US7777777", "")) == L, "UT5 MAX: checked against the Ultra X's layout")
        check(ModelRegistry.rideReadSpeedToVerify(model("Q2529ZZ9US7777777", "25292")) == L, "XT5 Max: checked")
        check(ModelRegistry.rideReadSpeedToVerify(model("", "")) == nil, "an unidentified scooter: no check")
        check(ModelRegistry.rideReadSpeedToVerify(DeviceDescriptor.simulated("24431")) == nil, "the simulator: never reads")
        check(ModelRegistry.rideReadSpeedToVerify(nil) == nil, "no scooter: none")
        // iPhone: an identity conflict is never checked either (as rideReadSpeed).
        check(ModelRegistry.rideReadSpeedToVerify(model("Q2538ZZ9US7777777", "25852")) == nil, "an identity conflict: no check")
        check(Session.fasterReadingsOffered(model("Q2538ZZ9US7777777", "")) && Session.fasterReadingsOffered(model("Q2585ZZ9US7777777", "25852"))
              && !Session.fasterReadingsOffered(model("", "")), "the Lab offers the switch where the layout is known or can be checked")
    }

    /// The stored record: numbers only, round trip, unreadable is fresh.
    func testRecords() {
        let r = Record.fresh(68)
        check(r.encode() == "v=68;s=0;sn=0;sh=0;sw=0;sk=0;sl=0;p=0;pn=0;ph=0;pw=0;pk=0", "a fresh record: \(r.encode())")
        r.speed.state = .VERIFYING; r.speed.samples = 23; r.speed.high = 7; r.speed.close = 22; r.speed.levels = 0b1011 << 2
        r.power.fail(.NO_REPORT)
        let back = Record.decode(r.encode(), 68)
        check(back.encode() == r.encode(), "round trip: \(back.encode())")
        check(back.speed.state == .VERIFYING && back.speed.samples == 23 && back.speed.levels == 0b1011 << 2 && back.speed.levelCount() == 3
              && back.power.why == .NO_REPORT, "the counts and the reason survive")
        for why in FastVerify.Why.allCases where why != .NONE {
            let f = Record.fresh(68); f.speed.fail(why)
            check(Record.decode(f.encode(), 68).speed.why == why, "every reason survives: \(why)")
        }
        for bad in ["", "x", "v=68", "v=68;s=a;p=0", "v=68;s=2;;p=0", "s=2;p=2", "v=68;s=99;p=-4"] {
            let f = Record.decode(bad, 68)
            check(!f.speed.verified() && !f.power.verified(), "unreadable or unknown codes never read as VERIFIED: \(bad)")
        }
        let forged = Record.decode("v=68;s=1;sn=5;sh=900;sw=900;sk=0;p=0;pn=0;ph=0;pw=0;pk=0", 68)
        check(forged.speed.high == 5 && forged.speed.close == 5, "counts can't exceed the samples")
        check(r.summary() == "Faster readings check: speed verifying 23/60 (7 high, 3 levels), power failed no_report", "the activity line: \(r.summary())")
        check(Record.decode("v=68;s=1;sn=5;sh=5;sw=5;sk=0;p=0;pn=0;ph=0;pw=0;pk=0", 68).speed.levels == 0, "a record from before levels: none yet")
    }

    /// One answer against the reports either side of it (and the one before those).
    func testVerdicts() {
        let v = FastVerify.speed(21.0, 19.0, 20.0, 22.0)
        check(v.counted && v.high && v.close, "between steady reports, inside their band: agrees")
        check(!FastVerify.speed(0.0, 0.0, 0.0, 0.0).counted, "standing still: not judged")
        check(!FastVerify.speed(21.0, .nan, 20.0, 22.0).counted, "no report before the pair: not judged")
        check(!FastVerify.speed(9.0, 9.0, 9.0, 9.0).counted, "under 10 km/h: not judged")
        check(!FastVerify.speed(20.0, 10.0, 20.0, 30.0).counted && !FastVerify.speed(20.0, 30.0, 30.0, 21.0).counted,
              "a report 9+ km/h from the last (a launch, a hard stop): not judged")
        check(FastVerify.speed(20.0, 22.0, 28.0, 21.0).counted, "a turn the third report shows: judged, steady")
        check(FastVerify.speed(23.9, 22.0, 20.0, 21.0).close, "2.9 km/h above the band: close")
        check(!FastVerify.speed(24.5, 22.0, 20.0, 21.0).close && FastVerify.speed(24.5, 22.0, 20.0, 21.0).counted, "3.5 km/h above: counted, not close")
        check(FastVerify.speed(.nan, 30.0, 30.0, 30.0).counted && !FastVerify.speed(.nan, 30.0, 30.0, 30.0).close, "no band fitted (a disagreement): counted, not close")
        let p = FastVerify.power(60.1, 30.0, 60.4, 10.0, 59.9, 40.0)
        check(p.close && p.high && p.counted, "inside the band (fresher current between the reports): agrees")
        check(FastVerify.power(60.1, 42.9, 60.4, 10.0, 59.9, 40.0).close, "2.9 A beyond the band's top: still agrees")
        check(!FastVerify.power(60.1, 44.5, 60.4, 10.0, 59.9, 40.0).close, "4.5 A beyond: not")
        check(!FastVerify.power(61.0, 20.0, 60.4, 10.0, 59.9, 40.0).close && !FastVerify.power(64.0, 20.0, 60.4, 10.0, 59.9, 40.0).close, "0.6 V or 3.6 V over: not close")
        check(!FastVerify.power(65.0, 0.0, 65.0, 0.0, 65.0, 0.0).counted, "at rest: not counted at all")
        check(FastVerify.outside(5, 3, 7) == 0 && FastVerify.outside(2, 3, 7) == 1 && FastVerify.outside(9, 7, 3) == 2, "outside the band")
    }

    // ---- A synthesized ride: truth(t) km/h, reports every ~1 s, the read loop in check mode ----

    /// Speed (km/h) at t ms on a 90 s loop, continuous: a launch to 40 km/h (past the wrap at 25.6), cruising, braking, stops.
    static func truth(_ t: Int64) -> Double {
        let s = Double(t % 90_000) / 1000.0
        if s < 8 { return s * 5 }
        if s < 30 { return 40 - (s - 8) * 0.3 + 2 * sin(s - 8) }
        if s < 36 { return 33.4 - (s - 30) * 4.5 }
        if s < 50 { return 6.4 + (s - 36) * 1.2 }
        if s < 60 { return 23.2 - (s - 50) * 2.32 }
        return s < 64 ? 0 : s < 77 ? (s - 64) * 0.9 : (90 - s) * 0.9
    }
    /// Java's Math.round (half up) and (int) Math.round(kmh * 10).
    static func jround(_ x: Double) -> Int64 { Int64((x + 0.5).rounded(.down)) }
    static func tenths(_ kmh: Double) -> Int { Int(jround(kmh * 10)) }
    static func r1(_ kmh: Double) -> Double { Double(jround(kmh * 10)) / 10.0 }

    /// The Ultra X's 0x71 answer: byte 0 = (speed x10) mod 256.
    static func answer(_ byte0: Int) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 14); p[0] = UInt8(truncatingIfNeeded: byte0); p[1] = 0x2a; p[9] = 0x3f; return p
    }
    typealias Wire = (Int64) -> [UInt8]
    static let GOOD: Wire = { t in answer(tenths(truth(t)) & 255) }
    static func reads() -> FastSpeedReads { let r = FastSpeedReads(); r.reset(LAYOUT); return r }

    /// Runs the check-mode read loop for this long (FastVerifyTest.rideSpeed); returns the link.
    @discardableResult
    static func rideSpeed(_ link: Link, _ r: FastSpeedReads, _ wire: Wire, _ fromMs: Int64, _ toMs: Int64, _ shownEarly: inout Bool,
                          forwardStops: Bool = true) -> Link {
        var nextReport = fromMs + 400, answerAt: Int64 = -1
        var t = fromMs
        while t < toMs {
            defer { t += 50 }
            r.showing(link.speedShown())
            if !link.record.speed.open() && !link.speedShown() { break }
            r.shown(t)
            if t >= nextReport {
                let kmh = r1(truth(t))
                let drops = r.disagreements(), before = r.stop()
                r.pushed(kmh, t); link.speedReport(kmh, t)
                if r.disagreements() != drops { link.speedDisagreed(t, t) }
                if r.stop() != before && forwardStops { link.speedStop(r.stop()) }
                nextReport = t + 1050
            }
            r.expire(t)
            if answerAt >= 0 && t >= answerAt {
                let before = r.stop(), drops = r.disagreements()
                r.answered(0, wire(answerAt - 100), t)
                if let w = r.wireKmh() { link.speedRead(w, r.answerAskedMs()) }
                if let kmh = r.checkKmh() { link.speedAnswer(kmh, r.answerAskedMs(), t) }
                if r.disagreements() != drops { link.speedDisagreed(r.answerAskedMs(), t) }
                if r.stop() != before && forwardStops { link.speedStop(r.stop()) }
                answerAt = -1
            }
            if !link.speedShown() && r.sampleKmh() != nil { shownEarly = true }
            if r.due(r.wanted(true, true, true, t), false, t) { r.asked(t); answerAt = t + 150 }
        }
        return link
    }
    @discardableResult
    static func rideSpeed(_ link: Link, _ r: FastSpeedReads, _ wire: Wire, _ fromMs: Int64, _ toMs: Int64) -> Link {
        var ignored = false
        return rideSpeed(link, r, wire, fromMs, toMs, &ignored)
    }

    func testSpeedPasses() {
        let link = Link(Record.fresh(68))
        let r = FastVerifyTests.reads()
        var early = false
        r.showing(false)
        check(r.due(true, false, 0) && !r.showing(), "checking: reads go, at the check's pace")
        FastVerifyTests.rideSpeed(link, r, FastVerifyTests.GOOD, 0, 10_000, &early)
        check(link.record.speed.state == .VERIFYING, "10 s in: still checking: \(link.record.speed.text())")
        check(link.takeChanged(), "the counts changed: saved")
        FastVerifyTests.rideSpeed(link, r, FastVerifyTests.GOOD, 10_000, 200_000, &early)
        check(link.record.speed.verified(), "a well-behaved model passes: \(link.record.speed.text())")
        check(!early, "nothing faster shows before VERIFIED")
        check(link.speedShown(), "VERIFIED: shown on this link")
        r.showing(link.speedShown())
        check(r.showing(), "and the reads show again at the faster pace")
        check(Double(link.record.speed.close) >= FastVerify.SPEED_SHARE * Double(link.record.speed.samples), "the share agreeing")
    }

    static func runSpeed(_ wire: @escaping Wire, _ ms: Int64, forwardStops: Bool = true) -> (Record, Bool) {
        let link = Link(Record.fresh(68))
        var early = false
        rideSpeed(link, reads(), wire, 0, ms, &early, forwardStops: forwardStops)
        return (link.record, early)
    }
    private func runSpeed(_ wire: @escaping Wire, _ ms: Int64, forwardStops: Bool = true) -> Record {
        let (r, early) = FastVerifyTests.runSpeed(wire, ms, forwardStops: forwardStops)
        check(!early, "nothing shown while checking")
        return r
    }
    static let BATTERY87: Wire = { _ in answer(87) }
    static let WHOLE: Wire = { t in answer(Int(jround(truth(t))) & 255) }
    static let COUNTER: Wire = { t in answer(Int((t / 300) * 37 & 255)) }
    static let LATE: Wire = { t in answer(tenths(truth(Swift.max(0, t - 2500))) & 255) }

    func testSpeedFails() {
        let wrongLength = runSpeed({ t in Array(FastVerifyTests.answer(FastVerifyTests.tenths(FastVerifyTests.truth(t)) & 255).prefix(12)) }, 20_000)
        check(wrongLength.speed.failed() && wrongLength.speed.why == .LAYOUT, "a 12-byte answer: FAILED (layout): \(wrongLength.speed.text())")
        let battery = runSpeed(FastVerifyTests.BATTERY87, 200_000)
        check(battery.speed.failed(), "byte 0 is the battery's 87%: FAILED: \(battery.speed.text())")
        let whole = runSpeed(FastVerifyTests.WHOLE, 200_000)
        check(!whole.speed.verified(), "byte 0 in whole km/h, not tenths: never VERIFIED: \(whole.speed.text())")
        let counter = runSpeed(FastVerifyTests.COUNTER, 200_000)
        check(counter.speed.failed(), "byte 0 a counter: FAILED: \(counter.speed.text())")
        let late = runSpeed(FastVerifyTests.LATE, 200_000)
        check(!late.speed.verified(), "a speed 2.5 s behind the reports: never VERIFIED: \(late.speed.text())")
    }

    /// A rider who never passes 10 km/h: still checking (never VERIFIED on walking pace alone), and never FAILED for it.
    func testSlowRider() {
        let link = Link(Record.fresh(68))
        var report: Int64 = 0
        var t: Int64 = 0
        while t < 400_000 {
            let kmh = 6 + 2 * sin(Double(t) / 7000.0)
            if t >= report { link.speedReport(FastVerifyTests.r1(kmh), t); report = t + 1000 }
            else { link.speedAnswer(FastVerifyTests.r1(kmh), t - 100, t) }
            t += 500
        }
        check(link.record.speed.open() && link.record.speed.samples == 0 && !link.takeChanged(),
              "walking pace only: nothing judged, nothing stored: \(link.record.speed.text())")
    }

    // ---- Power: reports of {volts, amps} about once a second; 0x72 answers fresher between them ----

    static func amps(_ t: Int64) -> Double {
        let s = Double(t % 60_000) / 1000.0
        return s < 5 ? 0 : s < 20 ? 45 * Swift.abs(sin(s / 2)) : s < 25 ? -6 : s < 50 ? 15 + 10 * sin(s) : 0
    }
    static func volts(_ t: Int64) -> Double { 65.0 - amps(t) * 0.05 }
    static func put(_ p: inout [UInt8], _ at: Int, _ v: Int64) { for i in 0..<4 { p[at + i] = UInt8(truncatingIfNeeded: v >> (8 * Int64(i))) } }
    static func battery(_ v: Double, _ a: Double) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 36)
        p[1] = 87; put(&p, 2, jround(v * 1000)); put(&p, 6, a < 0 ? 0x8000_0000 | jround(-a * 1000) : jround(a * 1000))
        return p
    }
    static func status(_ v: Double, _ a: Double) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 17)
        put(&p, 8, jround(v * 1000)); put(&p, 12, a < 0 ? 0x8000_0000 | jround(-a * 1000) : jround(a * 1000))
        return p
    }
    static func decode(_ p: [UInt8]) -> [Double]? {
        FastPowerReads.decode(p, FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, nil).map { [$0.volts, $0.amps] }
    }
    static func report(_ p: [UInt8]) -> [Double]? { FastPowerReads.push(p, nil).map { [$0.volts, $0.amps] } }

    @discardableResult
    static func ridePower(_ link: Link, _ wire: Wire, _ fromMs: Int64, _ toMs: Int64) -> Record {
        var report = fromMs + 300
        var t = fromMs
        while t < toMs {
            defer { t += 500 }
            if t >= report {
                let s = FastVerifyTests.report(status(volts(t), amps(t)))!
                link.powerReport(s[0], s[1], t); report = t + 1000
            } else {
                let p = wire(t)
                // FastPowerReads.answered stops on a length other than LENGTH (LAYOUT); Session hands the stop over.
                if p.count != FastPowerReads.LENGTH { link.powerStop(Link.why(.LAYOUT)); continue }
                guard let b = decode(p) else { continue }
                link.powerAnswer(b[0], b[1], t - 100, t)
            }
        }
        return link.record
    }
    static let GOOD_POWER: Wire = { t in battery(volts(t), amps(t)) }
    static let SWAPPED: Wire = { t in
        let p = battery(volts(t), amps(t)); var q = p
        for i in 0..<4 { q[6 + i] = p[2 + i]; q[2 + i] = p[6 + i] }
        return q
    }
    static let ZERO_AMPS: Wire = { t in battery(volts(t), 0) }
    static let TENTH_AMPS: Wire = { t in battery(volts(t), amps(t) / 10) }

    func testPowerPasses() {
        check(FastVerifyTests.decode(FastVerifyTests.battery(60.123, -9.69))! == [60.123, -9.69], "fixture: 0x72 volts at 2-5, amps at 6-9 with bit 31 the sign")
        check(FastVerifyTests.report(FastVerifyTests.status(59.66, 58.34))! == [59.66, 58.34], "fixture: 0x90 volts at 8-11, amps at 12-15")
        check(FastVerifyTests.report([UInt8](repeating: 0, count: 15)) == nil, "a 0x90 too short to carry them: none")
        let link = Link(Record.fresh(68))
        FastVerifyTests.ridePower(link, FastVerifyTests.GOOD_POWER, 0, 120_000)
        check(link.record.power.verified(), "a well-behaved 0x72 passes: \(link.record.power.text())")
        check(link.powerShown() && link.record.speed.state == .UNKNOWN, "power on its own: speed untouched")
    }

    func testPowerFails() {
        let swapped = FastVerifyTests.ridePower(Link(Record.fresh(68)), FastVerifyTests.SWAPPED, 0, 120_000)
        check(swapped.power.failed() && swapped.power.why == .SPREAD, "voltage and current elsewhere: FAILED: \(swapped.power.text())")
        let zero = FastVerifyTests.ridePower(Link(Record.fresh(68)), FastVerifyTests.ZERO_AMPS, 0, 120_000)
        check(zero.power.failed() && zero.power.why == .SPREAD, "a current that never moves: FAILED (spread): \(zero.power.text())")
        let tenth = FastVerifyTests.ridePower(Link(Record.fresh(68)), FastVerifyTests.TENTH_AMPS, 0, 120_000)
        check(tenth.power.failed(), "current in another unit: FAILED: \(tenth.power.text())")
        let shortAnswer = FastVerifyTests.ridePower(Link(Record.fresh(68)), { _ in [UInt8](repeating: 0, count: 8) }, 0, 10_000)
        check(shortAnswer.power.failed() && shortAnswer.power.why == .LAYOUT, "a 0x72 too short: FAILED (layout)")
        let unreported = Link(Record.fresh(68))
        for i in 0..<200 { unreported.powerAnswer(60, 10, Int64(i) * 300, Int64(i) * 300 + 100) }
        check(unreported.record.power.state == .UNKNOWN && !unreported.takeChanged(),
              "200 power answers and no report: nothing judged, nothing stored: \(unreported.record.power.text())")
    }

    func testRefusalsAndMisses() {
        let link = Link(Record.fresh(68))
        let r = FastVerifyTests.reads(); r.showing(false); r.shown(0)
        r.asked(0)
        r.answered(1, [], 100)
        link.speedStop(r.stop())
        check(link.record.speed.failed() && link.record.speed.why == .REFUSED, "an error status: FAILED (refused)")
        let missed = Link(Record.fresh(68))
        let m = FastVerifyTests.reads(); m.showing(false); m.shown(0)
        var t: Int64 = 0
        while t < 3000 { m.asked(t); m.expire(t + 1000); t += 1000 }
        check(m.stop() == .MISSES && !m.wanted(true, true, true, 3000), "three misses: the reads stop for the link")
        missed.speedStop(m.stop())
        check(missed.record.speed.open() && !missed.takeChanged(), "misses are the link's, not the model's: nothing stored")
        check(Link.why(.NONE) == .NONE && Link.why(nil) == .NONE, "no stop: no reason")
    }

    /// The reads' push check in check mode: the check gets every answer exactly one band fits, shown or not; a push the
    /// answers disagree with is one answer that didn't agree, counted once, never a failure by itself; and nothing fast
    /// (display, Max, moving evidence) leaves the reads while verifying.
    func testChainDrops() {
        let a = FastVerifyTests.answer
        let r = FastVerifyTests.reads(); r.showing(false); r.shown(0)
        r.pushed(30.0, 0); r.asked(100)
        check(r.answered(0, a(300 & 255), 250) == nil && r.checkKmh() == 30.0, "verifying: one band fits (30.0), the check gets it, nothing is returned for showing")
        r.shown(1100); r.asked(1100); r.pushed(30.5, 1150)
        r.answered(0, a(305 & 255), 1250)
        check(r.checkKmh() == 30.5, "asked before the push landed: never shown, but the check still gets 30.5")
        r.shown(1400); r.pushed(31.0, 1400)
        check(r.sampleKmh() == nil && r.movingKmh() == nil && r.top(0) == nil,
              "verifying: no shown speed, no moving evidence for the stillness gates, no Max, even after a push agreed")
        let d = r.disagreements()
        r.shown(1500); r.asked(1500); r.answered(0, a(320 & 255), 1650)
        r.shown(1800); r.pushed(50.0, 1800)
        check(r.disagreements() == d + 1 && r.stop() == .NONE, "a push the chain can't reach: one disagreement, no stop")
        r.shown(1900); r.pushed(50.0, 1900)
        check(r.disagreements() == d + 1, "the chain already dropped: a second push has nothing to disagree with")

        let v = FastVerifyTests.reads(); v.showing(false); v.shown(0)
        v.pushed(30.0, 0); v.asked(100); v.answered(0, a(300 & 255), 250)
        v.showing(true)
        check(v.sampleKmh() == nil && v.movingKmh() == nil, "nothing read while verifying is shown after the switch to showing")
        v.shown(400); v.asked(400); v.answered(0, a(302 & 255), 550)
        check(v.sampleKmh() == 30.2 && v.movingKmh() != nil && v.periodMs() == FastSpeedReads.PERIOD_MS,
              "showing: the next answer is shown and is moving evidence, at the faster pace")
        v.showing(false)
        check(v.sampleKmh() == nil && v.top(0) == nil && v.periodMs() == FastVerify.VERIFY_PERIOD_MS, "back to verifying: the shown speed and Max gone, the check's pace")
        check((v.movingKmh() ?? 0) >= 30.2 && v.movingMs() == 550, "but the moving evidence stays until it ages out")
        v.asked(700); v.answered(0, a(310 & 255), 850)
        check(v.movingMs() == 550, "and nothing read while verifying adds to it")

        let link = Link(Record.fresh(68))
        link.speedReport(30.0, 0); link.speedReport(30.0, 1000)
        link.speedDisagreed(1100, 1250); link.speedDisagreed(1400, 1550)
        link.speedReport(30.0, 2000)
        check(link.record.speed.open() && link.record.speed.samples == 2 && link.record.speed.close == 0 && link.record.speed.high == 2,
              "two disagreements between steady reports at 30 km/h: two answers that didn't agree, still checking: \(link.record.speed.text())")
        link.speedAnswer(30.0 + FastSpeedReads.WRAP_KMH, 2100, 2250); link.speedReport(30.0, 3000)
        check(link.record.speed.open() && link.record.speed.samples == 3 && link.record.speed.close == 0, "an answer a wrap away: not close, never a verdict by itself")
        link.speedDisagreed(2900, 3100); link.speedAnswer(30.0, 2900, 3100); link.speedReport(30.0, 4000)
        check(link.record.speed.samples == 3, "asked before a report landed and answered after it: never judged")
        link.speedDisagreed(4000, 4000); link.speedReport(31.0, 5000)
        check(link.record.speed.samples == 4, "a report the chain disagreed with: judged like an answer at that report")

        let ok = Record.fresh(68)
        ok.speed.state = .VERIFIED; ok.speed.samples = 60; ok.speed.high = 20; ok.speed.close = 60
        let watch = Link(ok)
        watch.speedReport(30.0, 0); watch.speedReport(30.0, 1000); watch.speedDisagreed(1000, 1000); watch.speedReport(30.0, 2000)
        check(watch.speedShown() && ok.speed.strikes == 0, "VERIFIED: one disagreeing push is no strike")
    }

    /// A wrong layout never VERIFIES on the check's own statistics, never needing the reads' DISAGREES stop.
    func testFailsWithoutDisagrees() {
        let battery = runSpeed(FastVerifyTests.BATTERY87, 200_000, forwardStops: false)
        check(!battery.speed.verified(), "byte 0 the battery's 87%, no stop forwarded: never VERIFIED: \(battery.speed.text())")
        let whole = runSpeed(FastVerifyTests.WHOLE, 200_000, forwardStops: false)
        check(!whole.speed.verified(), "whole km/h, no stop forwarded: never VERIFIED: \(whole.speed.text())")
        let counter = runSpeed(FastVerifyTests.COUNTER, 200_000, forwardStops: false)
        check(counter.speed.failed(), "a counter, no stop forwarded: FAILED: \(counter.speed.text())")
        let late = runSpeed(FastVerifyTests.LATE, 200_000, forwardStops: false)
        check(!late.speed.verified(), "2.5 s late, no stop forwarded: never VERIFIED: \(late.speed.text())")
        let good = runSpeed(FastVerifyTests.GOOD, 200_000, forwardStops: false)
        check(good.speed.verified(), "and a good model still VERIFIES: \(good.speed.text())")
    }

    /// The power reads in check mode: the check's pace, nothing shown, the write pause.
    func testPowerCheckMode() {
        let p = FastPowerReads()
        p.reset(true); p.showing(false); p.shown(0)
        p.pushed(60, 10, 0)
        check(!p.due(true, true, true, false, 0), "checking power, a write in flight: no read")
        check(p.due(true, true, false, false, 0), "the write done: the read goes")
        p.asked(0, false)
        check(p.answered(0, FastVerifyTests.battery(60, 10), nil, 150) != nil && p.sampleW() == nil && p.sampleMs() < 0, "checking: an agreeing answer is not shown")
        check(!p.due(true, true, false, false, FastPowerReads.PERIOD_MS - 1) && p.due(true, true, false, false, FastPowerReads.PERIOD_MS),
              "0x72 at its own pace while checking (never faster than showing)")
        p.showing(true)
        check(p.due(true, true, false, false, FastPowerReads.PERIOD_MS) && p.sampleW() != nil, "VERIFIED: shown, at the faster pace")
    }

    func testWritePause() {
        let r = FastVerifyTests.reads(); r.showing(false); r.shown(0)
        check(!r.due(true, true, 0), "checking, a write in flight: no read")
        check(r.due(true, false, 0), "the write done: the read goes")
        r.asked(0); r.answered(0, FastVerifyTests.answer(0), 150)
        check(!r.due(true, false, 299) && r.due(true, false, 300), "checking: the showing pace (FastVerify.VERIFY_PERIOD_MS)")
        check(!r.due(true, true, 300), "and a write still pauses it")
        r.showing(true)
        check(r.due(true, false, 300), "showing: the same pace")
        check(FastVerify.VERIFY_PERIOD_MS == FastSpeedReads.PERIOD_MS && FastSpeedReads.PERIOD_MS == 300, "the paces")
    }

    /// A reconnect mid-check: the counts carry over (stored), an answer from the old link is never judged on the new one.
    func testReconnect() {
        let first = Link(Record.fresh(68))
        FastVerifyTests.rideSpeed(first, FastVerifyTests.reads(), FastVerifyTests.GOOD, 0, 12_000)
        let samples = first.record.speed.samples
        check(samples > 5 && first.record.speed.open(), "mid-check at the drop: \(first.record.speed.text())")
        first.speedAnswer(55.0, 40_000, 40_100)
        first.end()
        let stored = first.record.encode()
        let second = Link(Record.decode(stored, 68))
        check(second.record.speed.samples == samples, "the new link starts from the stored counts")
        second.speedReport(0.0, 41_000)
        second.speedReport(0.0, 42_000)
        check(second.record.speed.samples == samples && !second.record.speed.failed(), "the old link's answer is never judged against the new link's reports")
        FastVerifyTests.rideSpeed(second, FastVerifyTests.reads(), FastVerifyTests.GOOD, 42_000, 250_000)
        check(second.record.speed.verified(), "and the check finishes on the new link: \(second.record.speed.text())")
    }

    /// FAILED is kept across restarts of the same version and starts again after an app update; VERIFIED carries over.
    func testRestartsAndUpdates() {
        let r = Record.fresh(68)
        r.speed.fail(.DISAGREES)
        r.power.state = .VERIFIED; r.power.samples = 60; r.power.high = 20; r.power.close = 60
        let restarted = Record.decode(r.encode(), 68)
        check(restarted.speed.failed() && restarted.speed.why == .DISAGREES, "a restart: still FAILED, no retry")
        check(restarted.power.verified(), "and power still VERIFIED")
        let updated = Record.decode(r.encode(), 69)
        check(updated.speed.state == .UNKNOWN && updated.speed.samples == 0, "an app update: FAILED checks again from the start")
        check(updated.power.verified() && updated.version == 69, "VERIFIED carries over; the record is the new version's")
        check(updated.encode().hasPrefix("v=69;s=0;"), "stored as the new version: \(updated.encode())")
        check(Record.decode(r.encode(), 67).speed.open(), "another version either way: checks again")
    }

    /// The iPhone's version is its build number, versionCode x 100000 + commits (#1023), well past Android's 999_999 cap:
    /// round 3 F03. encode() then decode() by the same build keeps FAILED; the next build checks again.
    func testRealBuildNumbersRoundTrip() {
        for build: Int64 in [6_700_123, 6_700_124, 6_800_000, 999_999, 1_000_000, Int64(Int32.max) - 1] {
            let r = Record.fresh(build)
            r.speed.fail(.SPREAD); r.power.fail(.LAYOUT)
            let stored = r.encode()
            check(stored.hasPrefix("v=\(build);"), "the whole build number is stored: \(stored)")
            let same = Record.decode(stored, build)
            check(same.speed.failed() && same.speed.why == .SPREAD && same.power.failed() && same.encode() == stored,
                  "the same build \(build), any link: still FAILED: \(same.encode())")
            let next = Record.decode(stored, build + 1)
            check(next.speed.open() && next.power.open(), "build \(build + 1): checks again: \(next.encode())")
        }
        // Past an int (never a real build number): stored at the int's top and compared there, so it never resets per link.
        let huge = Record.fresh(Int64(Int32.max) + 5)
        huge.speed.fail(.SPREAD)
        check(huge.encode().hasPrefix("v=2147483647;") && Record.decode(huge.encode(), Int64(Int32.max) + 5).speed.failed(),
              "a version past an int: clamped on both sides: \(huge.encode())")
    }

    /// A VERIFIED scooter that later disagrees: that link stops showing; a repeat on the next link demotes it.
    func testLaterDisagreement() {
        let r = Record.fresh(68)
        r.speed.state = .VERIFIED; r.speed.samples = 60; r.speed.high = 20; r.speed.close = 60
        let a = Link(r)
        a.speedReport(30.0, 0); a.speedReport(30.0, 1000); a.speedAnswer(39.0, 1100, 1500); a.speedReport(30.0, 2000)
        check(a.speedShown() && r.speed.strikes == 0, "one answer far off: never a strike by itself")
        a.speedStop(.DISAGREES)
        check(!a.speedShown() && r.speed.verified() && r.speed.strikes == 1 && a.takeChanged(), "the reads' disagreement stop: this link stops showing, one strike")
        a.speedStop(.DISAGREES)
        check(r.speed.strikes == 1, "one strike per link")
        a.end()
        let clean = Link(Record.decode(r.encode(), 68))
        FastVerifyTests.rideSpeed(clean, FastVerifyTests.reads(), FastVerifyTests.GOOD, 0, 200_000)
        check(clean.speedShown(), "a clean link shows")
        clean.end()
        check(clean.record.speed.strikes == 0, "and a clean link clears the strike: \(clean.record.encode())")
        let s = clean.record
        let b = Link(s)
        b.speedStop(.DISAGREES)
        check(!b.speedShown() && s.speed.strikes == 1 && s.speed.verified(), "the reads' own disagreement stop: a strike")
        b.end()
        let c = Link(Record.decode(s.encode(), 68))
        var t: Int64 = 1000
        c.speedReport(30.0, 0); c.speedReport(30.0, t)
        for _ in 0..<(FastVerify.WATCH_WINDOW - 1) { c.speedAnswer(25.5, t + 100, t + 500); t += 1000; c.speedReport(30.0, t) }
        check(c.speedShown(), "19 off by 4.5 km/h: not yet a full window")
        c.speedAnswer(25.5, t + 100, t + 500); t += 1000; c.speedReport(30.0, t)
        check(!c.speedShown() && c.record.speed.failed() && c.record.speed.why == .DEMOTED, "a second link in a row: demoted, FAILED: \(c.record.speed.text())")
        let registry = Link(Record.fresh(68))
        registry.speedStop(.LAYOUT)
        check(registry.record.speed.why == .LAYOUT, "fixture")
    }

    // ---- Review of 90cc5cc (round 1) ----

    /// OneBrake: launch to 30 km/h, cruise, one stop at rate km/h/s starting phase ms after a push; the byte IS the speed.
    static func oneBrake(_ record: Record, _ rate: Double, _ phase: Int64) -> Link {
        let r = reads(), l = Link(record)
        r.showing(l.speedShown())
        let brakeAt: Int64 = 10 * 1065 + phase
        var nextPush: Int64 = 0, nextAsk: Int64 = 50
        func v(_ t: Int64) -> Double {
            t < brakeAt ? Swift.min(30, Swift.max(0, Double(t - 1000) / 1000.0 * 8)) : Swift.max(0, 30 - rate * Double(t - brakeAt) / 1000.0)
        }
        var t: Int64 = 0
        while t <= 14_000 {
            defer { t += 5 }
            r.showing(l.speedShown())
            if t >= nextPush {
                let kmh = r1(v(t)); let d = r.disagreements(), before = r.stop()
                r.pushed(kmh, t); l.speedReport(kmh, t)
                if r.disagreements() != d { l.speedDisagreed(t, t) }
                if r.stop() != before { l.speedStop(r.stop()) }
                nextPush += 1065
            }
            if t >= nextAsk {
                r.asked(t); let land = t + 150; let read = v(t + 110)
                let d = r.disagreements(), before = r.stop()
                r.answered(0, answer(tenths(read) & 255), land)
                if let k = r.checkKmh() { l.speedAnswer(k, r.answerAskedMs(), land) }
                if r.disagreements() != d { l.speedDisagreed(r.answerAskedMs(), land) }
                if r.stop() != before { l.speedStop(r.stop()) }
                nextAsk = t + 300
            }
        }
        return l
    }

    /// Hard braking and launches never FAIL a good byte, and never strike a VERIFIED one.
    func testHardStops() {
        for rate in [20.0, 25, 30, 40] {
            var phase: Int64 = 0
            while phase < 1065 {
                let l = FastVerifyTests.oneBrake(Record.fresh(68), rate, phase)
                check(!l.record.speed.failed(), "a stop at \(rate) km/h/s, \(phase) ms after a push: never FAILED: \(l.record.speed.text())")
                let ok = Record.fresh(68)
                ok.speed.state = .VERIFIED; ok.speed.samples = 60; ok.speed.high = 60; ok.speed.close = 60
                let w = FastVerifyTests.oneBrake(ok, rate, phase)
                check(w.speedShown() && ok.speed.strikes == 0, "VERIFIED, the same stop: no strike: \(ok.encode())")
                phase += 50
            }
        }
        let l = Link(Record.fresh(68))
        l.speedReport(30.0, 0); l.speedReport(30.0, 1065); l.speedAnswer(25.2, 1500, 1715); l.speedReport(11.6, 2130)
        check(l.record.speed.state == .UNKNOWN, "braking between two reports: not judged: \(l.record.speed.text())")
    }

    /// A constant byte (87: 8.7 / 34.3 / 59.9 km/h) never VERIFIES, even cruising at exactly 34.3 km/h for ever.
    func testConstantByte() {
        let l = Link(Record.fresh(68))
        let r = FastVerifyTests.reads(); r.showing(false)
        var t: Int64 = 0
        for _ in 0..<2000 {
            let d = r.disagreements()
            r.pushed(34.3, t); l.speedReport(34.3, t)
            if r.disagreements() != d { l.speedDisagreed(t, t) }
            var ask = t + 50
            while ask < t + 1000 {
                r.asked(ask); r.answered(0, FastVerifyTests.answer(87), ask + 150)
                if let k = r.checkKmh() { l.speedAnswer(k, r.answerAskedMs(), ask + 150) }
                ask += 300
            }
            t += 1065
        }
        check(l.record.speed.samples > 1000 && l.record.speed.close == l.record.speed.samples && !l.record.speed.verified() && l.record.speed.levelCount() == 1,
              "87 while cruising at 34.3 for 35 minutes: every answer agrees, one level, never VERIFIED: \(l.record.speed.text())")
        let m = Link(Record.fresh(68))
        t = 0
        for kmh in [34.3, 59.9, 11.0, 34.3, 59.9] {
            for _ in 0..<100 { m.speedReport(kmh, t); m.speedAnswer(FastSpeedReads.nearest(8.7, kmh), t + 100, t + 300); t += 1000 }
        }
        check(!m.record.speed.verified() && m.record.speed.levelCount() <= 3, "cruises at each speed 87 matches: never 4 levels: \(m.record.speed.text())")
        // A good byte over the same kind of cruises at 4 speeds VERIFIES (38 then 30: it follows the speed down too).
        let g = Link(Record.fresh(68))
        t = 0
        for kmh in [38.0, 30, 22, 15] {
            for _ in 0..<20 { g.speedReport(kmh, t); g.speedAnswer(kmh + 0.4, t + 100, t + 300); t += 1000 }
        }
        check(g.record.speed.verified(), "a byte that follows 4 cruises: VERIFIED: \(g.record.speed.text())")
    }

    // ---- Slow scooters (Android #1017: one that never reads 20 km/h could never verify faster speed) ----

    typealias Road = (Int64) -> Double
    /// A 20 km/h-limited model's loop (60 s): launch to 19.6, cruise just under it, ease to 12, cruise, up to 15, stop. Never 20.
    static func limited(_ t: Int64) -> Double {
        let s = Double(t % 60_000) / 1000.0
        if s < 5 { return s * 3.92 }
        if s < 20 { return 19.6 - 0.3 * Swift.abs(sin(s)) }
        if s < 27.6 { return 19.6 - (s - 20) }
        if s < 38 { return 12 + 0.5 * sin(s) }
        if s < 41 { return 12 + (s - 38) }
        if s < 50 { return 15 }
        return s < 53 ? 15 - (s - 50) * 5 : 0
    }
    /// A rider who never passes 15 km/h (an Eco cap): launch to 15, cruise, ease to 10, cruise, back to 15, stop.
    static func eco(_ t: Int64) -> Double {
        let s = Double(t % 50_000) / 1000.0
        if s < 5 { return s * 3 }
        if s < 18 { return 15 }
        if s < 23 { return 15 - (s - 18) }
        if s < 33 { return 10.5 + 0.4 * sin(s) }
        if s < 38 { return 10.5 + (s - 33) * 0.9 }
        if s < 44 { return 15 }
        return s < 47 ? 15 - (s - 44) * 5 : 0
    }
    /// Stop-and-go under 20 km/h (25 s): launch to 19.5 at 4 km/h/s, cruise, brake to 11, cruise, launch again, stop.
    static func stopGo(_ t: Int64) -> Double {
        let s = Double(t % 25_000) / 1000.0
        if s < 4.875 { return s * 4 }
        if s < 9 { return 19.5 }
        if s < 11.125 { return 19.5 - (s - 9) * 4 }
        if s < 14 { return 11 }
        if s < 16.125 { return 11 + (s - 14) * 4 }
        if s < 19 { return 19.5 }
        return s < 22.9 ? 19.5 - (s - 19) * 5 : 0
    }
    /// rideSpeed's loop on another road (km/h at t ms); top gets the highest report.
    @discardableResult
    static func rideRoad(_ link: Link, _ road: Road, _ wire: Wire, _ toMs: Int64, _ top: inout Double) -> Link {
        let r = reads()
        var nextReport: Int64 = 400, answerAt: Int64 = -1
        var t: Int64 = 0
        while t < toMs {
            defer { t += 50 }
            r.showing(link.speedShown())
            if !link.record.speed.open() && !link.speedShown() { break }
            r.shown(t)
            if t >= nextReport {
                let kmh = r1(road(t))
                top = Swift.max(top, kmh)
                let drops = r.disagreements(), before = r.stop()
                r.pushed(kmh, t); link.speedReport(kmh, t)
                if r.disagreements() != drops { link.speedDisagreed(t, t) }
                if r.stop() != before { link.speedStop(r.stop()) }
                nextReport = t + 1050
            }
            r.expire(t)
            if answerAt >= 0 && t >= answerAt {
                let before = r.stop(), drops = r.disagreements()
                r.answered(0, wire(answerAt - 100), t)
                if let w = r.wireKmh() { link.speedRead(w, r.answerAskedMs()) }
                if let kmh = r.checkKmh() { link.speedAnswer(kmh, r.answerAskedMs(), t) }
                if r.disagreements() != drops { link.speedDisagreed(r.answerAskedMs(), t) }
                if r.stop() != before { link.speedStop(r.stop()) }
                answerAt = -1
            }
            if r.due(r.wanted(true, true, true, t), false, t) { r.asked(t); answerAt = t + 150 }
        }
        return link
    }
    @discardableResult
    static func rideRoad(_ link: Link, _ road: @escaping Road, _ wire: Wire, _ toMs: Int64) -> Link {
        var top = 0.0
        return rideRoad(link, road, wire, toMs, &top)
    }
    /// A good byte on a road: (speed x10) mod 256.
    static func good(_ road: @escaping Road) -> Wire { { t in answer(tenths(road(t)) & 255) } }

    /// A scooter that never reads 20 km/h, or never 15: VERIFIED by the slow way (fewer than LEVELS 5 km/h levels).
    func testSlowScooter() {
        typealias T = FastVerifyTests
        var top = 0.0
        let limited = T.rideRoad(Link(Record.fresh(68)), T.limited, T.good(T.limited), 600_000, &top)
        check(top < 20, "fixture: never a report at 20 km/h: \(top)")
        check(limited.record.speed.verified() && limited.record.speed.levelCount() < FastVerify.LEVELS,
              "a 20 km/h-limited model with a good byte: VERIFIED (slow way): \(limited.record.speed.text()) \(limited.record.encode())")
        check(limited.speedShown(), "and it shows on this link")
        top = 0
        let eco = T.rideRoad(Link(Record.fresh(68)), T.eco, T.good(T.eco), 600_000, &top)
        check(top <= 15, "fixture: never over 15 km/h: \(top)")
        check(eco.record.speed.verified() && eco.record.speed.levelCount() < FastVerify.LEVELS,
              "an Eco cap at 15 km/h with a good byte: VERIFIED (slow way): \(eco.record.speed.text()) \(eco.record.encode())")
        top = 0
        let stopGo = T.rideRoad(Link(Record.fresh(68)), T.stopGo, T.good(T.stopGo), 600_000, &top)
        check(top < 20 && stopGo.record.speed.verified() && stopGo.record.speed.levelCount() < FastVerify.LEVELS,
              "stop-and-go under 20 km/h with a good byte: VERIFIED (slow way): \(stopGo.record.encode())")
        // The slow way keeps every other rule: whole km/h or a counter never VERIFY on the 20 km/h roads, nor a byte 2.5 s
        // late in stop-and-go.
        let names = ["in whole km/h", "a counter", "2.5 s late"]
        let bad: [Wire] = [{ t in T.answer(Int(T.jround(T.limited(t))) & 255) }, { t in T.answer(Int((t / 300) * 37 & 255)) },
                           { t in T.answer(T.tenths(T.stopGo(Swift.max(0, t - 2500))) & 255) }]
        for i in 0..<bad.count {
            let l = T.rideRoad(Link(Record.fresh(68)), i < 2 ? T.limited : T.stopGo, bad[i], 600_000)
            check(!l.record.speed.verified(), "a byte \(names[i]) under 20 km/h: never VERIFIED: \(l.record.speed.text()) \(l.record.encode())")
        }
    }

    /// slowConstantBytes' cruises for one byte: each speed in its window (wire + 25.6 k within 3 km/h), 10 to 25 km/h,
    /// 0.5 km/h apart, back and forth.
    static func constantByteCruises(_ b: Int) -> Link {
        let wire = Double(b) / 10.0
        let l = Link(Record.fresh(68))
        var t: Int64 = 0
        for _ in 0..<4 {
            var kmh = 10.0
            while kmh <= 25 {
                defer { kmh += 0.5 }
                let v = FastSpeedReads.nearest(wire, kmh)
                if Swift.abs(v - kmh) > 2.9 { continue }
                for _ in 0..<6 { l.speedReport(kmh, t); l.speedAnswer(v, t + 100, t + 300); l.speedAnswer(v, t + 400, t + 600); t += 1000 }
            }
        }
        return l
    }
    /// 87 held through cruises at every speed it matches in two bands (8.7 + 25.6 = 34.3).
    static func twoBands() -> Link {
        let two = Link(Record.fresh(68))
        var t: Int64 = 0
        for kmh in [11.0, 34.3, 11.5, 33.0, 10.5, 36.0] {
            for _ in 0..<30 { two.speedReport(kmh, t); two.speedAnswer(FastSpeedReads.nearest(8.7, kmh), t + 100, t + 300); t += 1000 }
        }
        return two
    }

    /// A constant byte never VERIFIES the slow way: decoded, it is one value per 25.6 km/h band, so one value under 25 km/h
    /// (one fine level). Each of the 256 bytes, ridden where it agrees most, and the review's examples.
    func testSlowConstantBytes() {
        for b in 0..<256 {
            let l = FastVerifyTests.constantByteCruises(b)
            let c = l.record.speed
            check(!c.verified() && l.fineLevels().nonzeroBitCount <= 1, "byte \(b): never VERIFIED, one fine level at most: \(c.text()) \(l.fineLevels())")
            if b == 87 || b == 110 || b == 140 || b == 170 {
                check(c.samples >= FastVerify.SAMPLES && c.close == c.samples && c.high >= FastVerify.HIGH_SAMPLES,
                      "byte \(b): every judged answer agrees, so only the levels keep it out: \(c.text())")
            }
        }
        let two = FastVerifyTests.twoBands()
        check(!two.record.speed.verified() && two.fineLevels().nonzeroBitCount <= 1, "87 in two bands: never VERIFIED: \(two.record.encode())")
    }

    /// The jittery byte at one steady speed (java.util.Random(7)): any byte inside +-3 km/h of it.
    static func jitter() -> Link {
        let jitter = Link(Record.fresh(68))
        var rnd = JavaRandom(7)
        var t: Int64 = 0
        for _ in 0..<400 {
            let kmh = 15 + (rnd.nextDouble() - 0.5)
            jitter.speedReport(r1(kmh), t)
            jitter.speedAnswer(r1(kmh + (rnd.nextDouble() - 0.5) * 5.4), t + 100, t + 300)
            t += 1000
        }
        return jitter
    }

    /// The slow way's edges: fine levels counted only from tight answers, the span by level, the record, across links.
    func testSlowLevelEdges() {
        typealias T = FastVerifyTests
        let loose = T.cruises(Link(Record.fresh(68)), [12, 13, 14, 15, 16], 1.5, 20)
        check(loose.fineLevels() == 0 && !loose.record.speed.verified() && loose.record.speed.close == loose.record.speed.samples,
              "answers 1.5 km/h off: agree, no fine levels, not VERIFIED: \(loose.record.encode())")
        let jitter = T.jitter()
        check(!jitter.record.speed.verified() && jitter.record.speed.samples >= FastVerify.SAMPLES, "a jittery byte at one steady speed: not VERIFIED: \(jitter.record.encode())")
        let edge = T.cruises(Link(Record.fresh(68)), [13.9, 12.0, 11.0, 10.0], 0, 20)
        check(edge.fineLevels() == 0b1111 << 10 && edge.record.speed.state == .VERIFYING && edge.record.speed.samples >= FastVerify.SAMPLES,
              "fine levels 10-13 (13.9 is level 13): a span of 3, not VERIFIED: \(edge.record.encode()) \(edge.fineLevels())")
        T.cruises(edge, [14.0], 0, 20)
        check(edge.record.speed.verified() && edge.record.speed.levelCount() == 1, "and 14.0 (level 14): VERIFIED by the slow way: \(edge.record.encode())")
        let three = T.cruises(Link(Record.fresh(68)), [10, 13, 16, 10, 13, 16], 0, 20)
        check(three.fineLevels().nonzeroBitCount == 3 && !three.record.speed.verified(), "three fine levels: not VERIFIED: \(three.record.encode())")
        let a = T.cruises(Link(Record.fresh(68)), [10, 11], 0, 40)
        check(a.fineLevels() == 0b11 << 10 && a.record.speed.state == .VERIFYING && a.record.speed.samples >= FastVerify.SAMPLES,
              "first link: fine levels 10 and 11: \(a.record.encode())")
        let stored = Record.decode(a.record.encode(), 68)
        check(a.record.encode().components(separatedBy: ";").count == 12 && stored.encode() == a.record.encode(), "the record as before: \(stored.encode())")
        let b = Link(stored)
        check(b.fineLevels() == 0, "a new link starts with no fine levels")
        var u: Int64 = 0
        for kmh in [13.0, 14] { for _ in 0..<2 { b.speedReport(kmh, u); b.speedAnswer(kmh, u + 100, u + 300); u += 1000 } }
        b.speedReport(14, u)
        check(b.fineLevels() == 0, "under LEVEL_SAMPLES tight answers per level: none yet: \(b.fineLevels())")
        T.cruises(b, [13, 14], 0, 20)
        check(b.fineLevels() == 0b11 << 13 && !b.record.speed.verified(), "levels 13 and 14 on this link, 10 and 11 on the last: not VERIFIED: \(b.record.encode())")
        T.cruises(b, [10, 11], 0, 20)
        check(b.record.speed.verified(), "and all four on this link: VERIFIED: \(b.record.encode())")
        check(FastVerify.Channel.slowLevels(0b1001011 << 9) && !FastVerify.Channel.slowLevels(0b111 << 10 | 1 << 30)
              && !FastVerify.Channel.slowLevels(0b111 << 22 | 1 << 26), "4 levels spanning 4 km/h or more pass; bits past 25 km/h never count")
        check(Double(FastVerify.FINE_BINS) * FastVerify.FINE_KMH < FastSpeedReads.WRAP_KMH && FastVerify.SLOW_SPAN_KMH > 2 * FastVerify.FINE_CLOSE_KMH + 1,
              "the fine range is under one wrap; one steady speed can't span SLOW_SPAN_KMH")
    }

    /// The review's ride (r1 of #1017): a new trip, cruise 10, then steady at 11, 12, 13 and 14, then on at 11.5-14 km/h.
    static func stepsUp(_ t: Int64) -> Double {
        let s = Double(t) / 1000.0
        if s < 5 { return s * 2 }
        if s < 25 { return 10 }
        if s < 85 { return 11 + ((s - 25) / 15).rounded(.down) }
        return 12.75 + 1.25 * sin((s - 85) / 4)
    }
    /// Steps up 10 to 24 km/h (2 km/h, 10 s each), 2 s at 36, then 10.4 km/h: (36 x 10) mod 256 reads 10.4.
    static func wrapRide(_ t: Int64) -> Double {
        let s = Double(t) / 1000.0
        if s < 5 { return s * 2 }
        if s < 85 { return 10 + 2 * ((s - 5) / 10).rounded(.down) }
        if s < 87 { return 36 }
        return 10.4
    }
    /// A byte that holds the trip's highest speed so far (sampled every 50 ms up to t), x10 mod 256.
    static func tripMax(_ road: @escaping Road) -> Wire {
        var max = 0.0
        var upTo: Int64 = -50
        return { t in
            var u = upTo + 50
            while u <= t { max = Swift.max(max, road(u)); u += 50 }
            upTo = Swift.max(upTo, t)
            return answer(tenths(max) & 255)
        }
    }

    /// A trip-maximum byte (review of 20304192, P2) never VERIFIES the slow way: it also needs the byte to follow the speed
    /// down. A good byte on the same roads does.
    func testSlowTripMax() {
        typealias T = FastVerifyTests
        var top = 0.0
        let max = T.rideRoad(Link(Record.fresh(68)), T.stepsUp, T.tripMax(T.stepsUp), 600_000, &top)
        check(top < 15, "fixture: never a report at 15 km/h: \(top)")
        check(!max.record.speed.verified() && !max.speedShown(),
              "a trip-max byte up 10-14 km/h, then riding under it: never VERIFIED: \(max.record.speed.text()) \(max.record.encode())")
        check(max.fineLevels().nonzeroBitCount >= FastVerify.SLOW_LEVELS && Double(max.record.speed.close) >= FastVerify.SPEED_SHARE * Double(max.record.speed.samples)
              && max.record.speed.samples >= FastVerify.SAMPLES, "only the descent keeps it out (levels and share pass): \(max.record.encode()) \(max.fineLevels())")
        let good = T.rideRoad(Link(Record.fresh(68)), T.stepsUp, T.good(T.stepsUp), 600_000)
        check(good.record.speed.verified() && good.record.speed.levelCount() < FastVerify.LEVELS,
              "a good byte on the same road (it follows the speed down): VERIFIED (slow way): \(good.record.encode())")
        for l in [T.rideRoad(Link(Record.fresh(68)), T.limited, T.tripMax(T.limited), 600_000),
                  T.rideRoad(Link(Record.fresh(68)), T.eco, T.tripMax(T.eco), 600_000),
                  T.rideRoad(Link(Record.fresh(68)), T.stopGo, T.tripMax(T.stopGo), 600_000)] {
            check(!l.record.speed.verified(), "a trip-max byte on the slow roads: never VERIFIED: \(l.record.encode())")
        }
        // Past 25.6 km/h a trip max wraps: 36 reads 10.4; the reports at 36 start the descent's peak over.
        top = 0
        let wrap = T.rideRoad(Link(Record.fresh(68)), T.wrapRide, T.tripMax(T.wrapRide), 400_000, &top)
        check(top == 36 && !wrap.record.speed.verified() && wrap.record.speed.levelCount() < FastVerify.LEVELS
              && Double(wrap.record.speed.close) >= FastVerify.SPEED_SHARE * Double(wrap.record.speed.samples),
              "a trip max wrapped past 25.6, held at 10.4 while riding 10.4: never VERIFIED: \(wrap.record.encode()) \(wrap.fineLevels())")
        let wrapGood = T.rideRoad(Link(Record.fresh(68)), T.wrapRide, T.good(T.wrapRide), 400_000)
        check(wrapGood.record.speed.state != .FAILED, "a good byte on the wrap ride: never FAILED: \(wrapGood.record.encode())")
        // The descent edge: levels 10-14 reached; answers at 13 (1 km/h under) aren't one; at 12 (2 under) are.
        let edge = T.cruises(Link(Record.fresh(68)), [10, 11, 12, 13, 14, 13.9, 13.0], 0, 20)
        check(edge.record.speed.state == .VERIFYING && edge.fineLevels().nonzeroBitCount == 5,
              "levels 10-14, then 13: 1 km/h under the top, no descent yet: \(edge.record.encode())")
        let judged = edge.record.speed.samples
        T.cruises(edge, [12.9], 0, 2)   // the first answer has no steady report before it: one is judged
        check(edge.record.speed.verified() && edge.record.speed.samples == judged + 1,
              "one tight agreeing answer at 12.9 (level 12, 2 under 14): VERIFIED: \(edge.record.encode())")
        // A descent before the levels are there counts once they are; a descent on the last link doesn't.
        let early = T.cruises(Link(Record.fresh(68)), [12, 10, 11, 13, 14], 0, 20)
        check(early.record.speed.verified(), "12 then 10 (a descent), then 11, 13, 14: VERIFIED: \(early.record.encode())")
        let first = T.cruises(Link(Record.fresh(68)), [14, 12], 0, 20)
        check(!first.record.speed.verified(), "first link: 14 then 12, two levels: \(first.record.encode())")
        let second = T.cruises(Link(first.record), [10, 11, 12, 13, 14], 0, 20)
        check(!second.record.speed.verified(), "a new link only climbing 10-14: not VERIFIED (its descent was on the last link): \(second.record.encode())")
    }

    /// Up through 5 km/h levels (12, 17, 22, 27, 32 km/h, 15 s each), then on at 29.5-32 km/h, under the top.
    static func fastSteps(_ t: Int64) -> Double {
        let s = Double(t) / 1000.0
        if s < 6 { return s * 2 }
        if s < 81 { return 12 + 5 * ((s - 6) / 15).rounded(.down) }
        return 30.75 + 1.25 * sin((s - 81) / 4)
    }
    /// Up through 12, 17, 22, 30, 38, 45 and 50 km/h (10 s each), then 24.4: (50 x 10) mod 256 reads 24.4.
    static func aliasRide(_ t: Int64) -> Double {
        let s = Double(t) / 1000.0
        let steps: [Double] = [12, 17, 22, 30, 38, 45, 50]
        if s < 6 { return s * 2 }
        if s < 76 { return steps[Int((s - 6) / 10)] }
        return 24.4
    }

    /// Main's 4-level path needs the descent too: a trip-maximum byte climbing through 4 levels, then riding under it; and
    /// past a wrap its value aliases into the band below (50 reads 24.4).
    func testMainTripMax() {
        typealias T = FastVerifyTests
        let max = T.rideRoad(Link(Record.fresh(68)), T.fastSteps, T.tripMax(T.fastSteps), 600_000)
        check(!max.record.speed.verified() && max.record.speed.levelCount() >= FastVerify.LEVELS
              && Double(max.record.speed.close) >= FastVerify.SPEED_SHARE * Double(max.record.speed.samples) && !max.descended(),
              "a trip-max byte up 12-32 km/h, then riding under it: 5 levels, every answer agreeing, never VERIFIED: \(max.record.encode())")
        let good = T.rideRoad(Link(Record.fresh(68)), T.fastSteps, T.good(T.fastSteps), 600_000)
        check(good.record.speed.verified() && good.descended(), "a good byte on the same road: VERIFIED: \(good.record.encode())")
        let alias = T.rideRoad(Link(Record.fresh(68)), T.aliasRide, T.tripMax(T.aliasRide), 400_000)
        check(!alias.record.speed.verified() && alias.record.speed.levelCount() >= FastVerify.LEVELS && !alias.descended()
              && Double(alias.record.speed.close) >= FastVerify.SPEED_SHARE * Double(alias.record.speed.samples),
              "a trip max of 50 read as 24.4 while riding 24.4: not a descent from 50 (another band) nor from 22 (25.6 passed since): \(alias.record.encode())")
        let band = T.cruises(Link(Record.fresh(68)), [22, 30, 19], 0, 20)
        check(!band.descended(), "22, then 30 (band 0's top passed), then 19: no descent yet: \(band.record.encode())")
        T.cruises(band, [16.5], 0, 20)
        check(band.descended(), "and 16.5 (2 km/h under 19, same band): a descent: \(band.record.encode())")
        let high = T.cruises(Link(Record.fresh(68)), [45, 42.9], 0, 20)
        check(high.descended(), "45 then 42.9 (band 1): a descent above 25.6 km/h: \(high.record.encode())")
        let across = T.cruises(Link(Record.fresh(68)), [27, 24], 0, 20)
        check(!across.descended(), "27 then 24 (a band apart): no descent: \(across.record.encode())")
    }
    /// Review of #1017 at fa0bcddb, P3 1 (Android #1031, the seat's trace): a trip max at 24.9 is pending when the next
    /// answer, 28.9, passes band 0's top and starts its peak over; the report then judges the older 24.9, which must not set
    /// band 0's peak again. Otherwise the max's later wrapped value (36 reads 10.4) against 11 km/h reports is a "descent"
    /// from 24.9 and, with the levels already there, VERIFIES a byte that never falls.
    func testPendingBeforeWrap() {
        typealias T = FastVerifyTests
        let max = T.cruises(Link(Record.fresh(68)), [12, 17, 22, 27], 0, 20)
        check(max.record.speed.levelCount() >= FastVerify.LEVELS && max.record.speed.samples >= FastVerify.SAMPLES && !max.descended(),
              "fixture: rising 12-27 km/h, 4 levels, no descent: \(max.record.encode())")
        T.wrapTrace(max, 24.9, 28.9)
        check(!max.descended() && !max.record.speed.verified(),
              "24.9 asked before 28.9 passed 25.6, judged after it: no peak, so 10.4 at 11 km/h is no descent: \(max.record.encode())")
        // The other order (28.9 first, then a fresh 24.9 asked after it): a real fall in band 0, so the descent counts.
        let fell = T.cruises(Link(Record.fresh(68)), [12, 17, 22, 27], 0, 20)
        T.wrapTrace(fell, 28.9, 24.9)
        check(fell.descended() && fell.record.speed.verified(), "28.9, then 24.9 asked after it, then 10.4: a descent: \(fell.record.encode())")
    }
    /// Steady at 25-25.4 km/h, answers first then second inside one report gap, down to 11 km/h in steps, then 10.4 x5.
    static func wrapTrace(_ l: Link, _ first: Double, _ second: Double) {
        var t = cruiseMs
        for _ in 0..<3 { l.speedReport(25.0, t); t += 1000 }
        l.speedReport(25.0, t)
        l.speedAnswer(first, t + 100, t + 300)
        l.speedAnswer(second, t + 400, t + 600)
        t += 1000
        for kmh in [25.4, 20, 15, 12, 11] { l.speedReport(kmh, t); t += 1000 }
        for _ in 0..<5 { l.speedReport(11, t); l.speedAnswer(10.4, t + 100, t + 300); t += 1000 }
        l.speedReport(11, t)
        cruiseMs = t + 5000
    }

    /// Stop-and-go under 20 km/h (30 s laps), a different top each lap: launch at 4 km/h/s, cruise to 14 s, brake at 5, stand.
    static func stopTops(_ t: Int64) -> Double {
        let tops: [Double] = [19, 15.5, 12.5, 17, 14, 18]
        let top = tops[Int(t / 30_000) % tops.count], s = Double(t % 30_000) / 1000.0
        if s < top / 4 { return s * 4 }
        if s < 14 { return top }
        return Swift.max(0, top - (s - 14) * 5)
    }
    /// The same at 31-55 km/h (40 s laps): launch at 6 km/h/s, ease off 2.5 km/h by 25 s, brake at 10 (too hard to judge: a
    /// max held through it is never caught out), stand.
    static func fastStopTops(_ t: Int64) -> Double {
        let tops: [Double] = [48, 36, 55, 31, 42, 52]
        let top = tops[Int(t / 40_000) % tops.count], s = Double(t % 40_000) / 1000.0, up = top / 6
        if s < up { return s * 6 }
        if s < 25 { return top - 2.5 * (s - up) / (25 - up) }
        return Swift.max(0, top - 2.5 - (s - 25) * 10)
    }
    /// A byte holding the highest speed since the rider last stood (under 1 km/h), sampled every 50 ms up to t, x10 mod 256.
    static func segmentMax(_ road: @escaping Road) -> Wire {
        var max = 0.0
        var upTo: Int64 = -50
        return { t in
            var u = upTo + 50
            while u <= t { let v = road(u); max = v < 1 ? 0 : Swift.max(max, v); u += 50 }
            upTo = Swift.max(upTo, t)
            return answer(tenths(max) & 255)
        }
    }

    /// Review of #1017 at fa0bcddb, P3 2 (Android #1031): a byte holding the maximum since the last stop falls at every
    /// stop, so a later lap's lower top was a descent across the stop. The descent must come inside one moving segment (no
    /// report under MOVING_KMH between the peak and the lower answer), on both ways to the levels. A good byte on the same
    /// roads still descends while braking inside a lap.
    func testSegmentMaxRides() {
        typealias T = FastVerifyTests
        var top = 0.0
        let slow = T.rideRoad(Link(Record.fresh(68)), T.stopTops, T.segmentMax(T.stopTops), 900_000, &top)
        check(top < 20, "fixture: never a report at 20 km/h: \(top)")
        check(!slow.record.speed.verified() && !slow.descended(),
              "a stop-and-go max under 20 km/h (laps topping 12.5-19): never VERIFIED: \(slow.record.encode()) \(slow.fineLevels())")
        check(slow.fineLevels().nonzeroBitCount >= FastVerify.SLOW_LEVELS && slow.record.speed.samples >= FastVerify.SAMPLES
              && Double(slow.record.speed.close) >= FastVerify.SPEED_SHARE * Double(slow.record.speed.samples),
              "only the descent keeps it out (fine levels and share pass): \(slow.record.encode()) \(slow.fineLevels())")
        let fast = T.rideRoad(Link(Record.fresh(68)), T.fastStopTops, T.segmentMax(T.fastStopTops), 900_000)
        check(!fast.record.speed.verified() && !fast.descended(),
              "a stop-and-go max at 31-55 km/h: never VERIFIED (main's way): \(fast.record.encode())")
        check(fast.record.speed.levelCount() >= FastVerify.LEVELS && fast.record.speed.samples >= FastVerify.SAMPLES,
              "only the descent keeps it out (levels pass): \(fast.record.encode())")
        let goodSlow = T.rideRoad(Link(Record.fresh(68)), T.stopTops, T.good(T.stopTops), 900_000)
        check(goodSlow.record.speed.verified() && goodSlow.record.speed.levelCount() < FastVerify.LEVELS,
              "a good byte on the slow stop-and-go: VERIFIED (slow way): \(goodSlow.record.encode())")
        let goodFast = T.rideRoad(Link(Record.fresh(68)), T.fastStopTops, T.good(T.fastStopTops), 900_000)
        check(goodFast.record.speed.verified(), "a good byte on the fast stop-and-go: VERIFIED: \(goodFast.record.encode())")
        // The segment edge, by hand: 19 then 16.5 with a report at MOVING_KMH between them (no stop): a descent; with one
        // just under it: none, until a lower answer in the new segment.
        let edge = T.cruises(Link(Record.fresh(68)), [19], 0, 20)
        T.dip(edge, FastVerify.MOVING_KMH)
        T.cruises(edge, [16.5], 0, 20)
        check(edge.descended(), "19, a report at \(FastVerify.MOVING_KMH) km/h, then 16.5: a descent: \(edge.record.encode())")
        let stop = T.cruises(Link(Record.fresh(68)), [19], 0, 20)
        T.dip(stop, FastVerify.MOVING_KMH - 0.1)
        T.cruises(stop, [16.5], 0, 20)
        check(!stop.descended(), "19, a report under \(FastVerify.MOVING_KMH) km/h (a stop), then 16.5: no descent: \(stop.record.encode())")
        T.cruises(stop, [14], 0, 20)
        check(stop.descended(), "then 14 (2.5 under 16.5, the same segment): a descent: \(stop.record.encode())")
        // A stop can hide between reports a second apart, not from the answers (3 a second): an answer under MOVING_KMH ends
        // the segment too, and so does any answer's byte reading under it at the band nearest the latest report, sure of
        // its band or not (speedRead). At MOVING_KMH, or nearest the report a band up (2.0 beside 16: 27.6), it doesn't.
        let how = ["an answer at \(FastVerify.MOVING_KMH)", "an answer under \(FastVerify.MOVING_KMH)", "a byte reading 2.0 beside 12",
                   "a byte reading 10.0 beside 12", "a byte reading 2.0 beside 16 (27.6)"]
        let descends = [true, false, false, true, true]
        for i in 0..<how.count {
            let l = T.cruises(Link(Record.fresh(68)), [19], 0, 20)
            let t = T.cruiseMs
            l.speedReport(i == 4 ? 16 : 12, t)
            if i < 2 { l.speedAnswer(FastVerify.MOVING_KMH - (i == 0 ? 0 : 0.1), t + 100, t + 300) }
            else { l.speedRead(i == 3 ? 10.0 : 2.0, t + 100) }
            T.cruiseMs = t + 5000
            T.cruises(l, [16.5], 0, 20)
            check(l.descended() == descends[i], "19, \(how[i]), then 16.5: \(descends[i] ? "a descent" : "no descent"): \(l.record.encode())")
        }
        // FastSpeedReads hands every answer's byte over, whether a band fitted or not; none for a refusal or a wrong length.
        let r = T.reads()
        r.pushed(12, 0)
        r.asked(100)
        r.answered(0, T.answer(20), 300)
        check(r.wireKmh() == 2.0, "the byte read: 2.0: \(String(describing: r.wireKmh()))")
        r.asked(400)
        r.answered(0, Array(T.answer(20).prefix(12)), 600)
        check(r.wireKmh() == nil, "a wrong length: none")
    }
    /// One report at kmh inside cruises()' clock (no answers).
    static func dip(_ l: Link, _ kmh: Double) { l.speedReport(kmh, cruiseMs); cruiseMs += 5000 }
    /// cruises()' clock: only ever forward, past any link's own times.
    static var cruiseMs: Int64 = 1_000_000
    /// Cruises at each speed (reports steady at it), n answers each, off km/h above it.
    @discardableResult
    static func cruises(_ l: Link, _ speeds: [Double], _ off: Double, _ n: Int) -> Link {
        var t = cruiseMs
        for kmh in speeds {
            for _ in 0..<n { l.speedReport(kmh, t); l.speedAnswer(kmh + off, t + 100, t + 300); t += 1000 }
            l.speedReport(kmh, t); t += 5000
        }
        cruiseMs = t
        return l
    }

    /// A strike (showing to verifying) keeps fresh moving evidence for the stillness gates until it ages out.
    func testStrikeKeepsMoving() {
        let ok = Record.fresh(68)
        ok.speed.state = .VERIFIED; ok.speed.samples = 60; ok.speed.high = 60; ok.speed.close = 60
        let l = Link(ok)
        let r = FastVerifyTests.reads(); r.showing(l.speedShown()); r.shown(0)
        r.pushed(12.0, 0); r.asked(100); r.answered(0, FastVerifyTests.answer(120), 250)
        check((r.movingKmh() ?? 0) >= 12.0 && r.movingMs() == 250, "fixture: moving evidence at 12 km/h")
        l.speedStop(.DISAGREES)
        r.showing(l.speedShown())
        check(!l.speedShown() && !r.showing(), "a strike: the link stops showing")
        check((r.movingKmh() ?? 0) >= 12.0 && r.movingMs() == 250, "the moving evidence is kept")
        check((RidingValues.gateKmh(0.0, r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), 400) ?? 0) >= 12.0, "a zero push right after: the gate still says moving")
        check(RidingValues.gateKmh(0.0, r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), 250 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 0.0, "until it ages out")
    }

    /// A DISAGREES stop ends the reading on the link and is evidence, never a verdict on its own; pushes' stops count.
    func testDisagreesStop() {
        let l = Link(Record.fresh(68))
        l.speedStop(.DISAGREES); l.powerStop(.DISAGREES)
        check(l.record.speed.open() && l.record.power.open() && !l.speedShown() && !l.powerShown(), "still checking: no verdict from the stop")
        let p = FastPowerReads(); p.reset(true); p.showing(false); p.shown(0)
        p.pushed(60, 5, 0); p.asked(100, false); p.answered(0, FastVerifyTests.battery(60, 300), nil, 250)
        let before = p.stop(); p.pushed(60, 5, 1000)
        check(before == .NONE && p.stop() == .DISAGREES, "fixture: a push raises the stop")
        let ok = Record.fresh(68)
        ok.power.state = .VERIFIED; ok.power.samples = 60; ok.power.high = 60; ok.power.close = 60
        let w = Link(ok)
        w.powerStop(.DISAGREES)
        check(!w.powerShown() && ok.power.verified() && ok.power.strikes == 1, "VERIFIED: a strike (two links in a row demote)")
    }

    /// Power's share is taken over loaded answers only, so parked time can't dilute a wrong current under load.
    func testPowerLoaded() {
        let l = Link(Record.fresh(68))
        var t: Int64 = 0; l.powerReport(60.0, 0.3, t)
        for i in 0..<400 {
            if i % 2 == 0 { t += 1000; l.powerReport(60.0, 0.3, t) }
            let k = Int64(i % 2)
            l.powerAnswer(60.0, 0.0, t + 250 + k * 300, t + 300 + k * 300)
        }
        t += 1000; l.powerReport(60.0, 0.3, t)
        check(l.record.power.samples == 0 && l.record.power.state == .UNKNOWN, "400 parked answers: none counted: \(l.record.power.text())")
        var loaded = 0
        while l.record.power.open() && loaded < 400 { l.powerAnswer(57.2, 0.0, t + 350, t + 400); loaded += 1; t += 1000; l.powerReport(57.0, 20.0, t) }
        check(l.record.power.failed() && l.record.power.why == .SPREAD, "then a current wrong under every load: FAILED, never VERIFIED: \(l.record.power.text())")
    }

    /// An answer asked before the latest push never shows over it; the battery poll joining the read out.
    func testPowerAskedBeforePush() {
        let p = FastPowerReads(); p.reset(true); p.shown(0)
        p.pushed(60, 10, 0); p.asked(400, false); p.pushed(60, 0, 500)
        check(p.answered(0, FastVerifyTests.battery(60, 10), nil, 600) == nil && p.sampleW() == nil, "asked at 400, a 0 W push at 500: never shown over the push")
        p.asked(700, false)
        check(p.answered(0, FastVerifyTests.battery(60, 1), nil, 850) != nil && p.sampleW() == 60.0, "asked after the push: shown")
        p.asked(1000, false); p.share()
        check(p.shared(), "the battery poll's 0x72 joining the read out: its answer feeds the readings")
        // The poll's own 0x72 joins a faster read out, doesn't go while one waits for its late answer, and else holds the
        // faster reads until its reply or window (FastPowerReads.other, free; Android #1032 rule 3).
        let q = FastPowerReads(); q.reset(true); q.shown(0)
        q.asked(0, false)
        check(q.other(100) == .JOIN && q.shared(), "the poll's 0x72 while a faster one is out: joins it")
        q.expire(1000)
        check(q.other(1100) == .SKIP, "while it waits for its late answer: doesn't go")
        check(q.other(1000 + FastSpeedReads.Late.LATE_MS + 1) == .SEND && !q.due(true, true, false, false, 7100), "else goes, and the faster read waits for it")
    }

    /// The switch: on for a fresh install, an explicit off respected; and in a backup it travels while the verdicts don't.
    func testDefaults() {
        check(FastSpeedReads.DEFAULT_ON, "a missing switch reads as on")
        check(PrefsRegistry.App.fasterLiveReadings.defaultValue == FastSpeedReads.DEFAULT_ON, "the registry's fallback is the shared default")
        let r = FastVerifyTests.reads(); r.shown(0)
        check(!r.wanted(false, true, true, 0), "an explicit off: no reads, checking included")
        check(r.wanted(true, true, true, 0), "on: reads")
        let rule = PrefsRegistry.rule("app_settings", FastVerify.PREFIX + "p1")
        check(rule != nil && rule!.category == nil && rule!.perProfile && rule!.prefix, "the verdict: registered per scooter, device-only (never in a backup)")
        let travels = PrefsRegistry.rule("app_settings", FastSpeedReads.KEY)
        check(travels != nil && travels!.category == .preferences, "the switch, an explicit off included: travels with the App preferences")
        let family = PrefsRegistry.App.fasterVerify("p1")
        check(family?.name == "faster_verify_p1" && PrefsRegistry.App.fasterVerify("") == nil, "one key per scooter")
    }

    /// The report's diagnostics name the selected scooter's verdict, numbers only.
    func testDiagnostics() {
        check(DiagnosticsSettings.SCOOTER_PREFIXES.contains(FastVerify.PREFIX), "listed")
        let r = Record.fresh(68); r.speed.fail(.SPREAD)
        let section = DiagnosticsSettings.section([FastVerify.PREFIX + "p1": r.encode()], profileId: "p1")
        guard case let .map(scooter)? = section["selected_scooter"] else { return XCTFail("no scooter section") }
        check(scooter["faster_verify"] == .string(r.encode()), "shows as stored: \(String(describing: scooter["faster_verify"]))")
    }
}

/// Replays ios/Parity/fast-verify-v1.json (tests/ParityExportFastVerify.java), bit for bit with Android's FastVerify and
/// FastPowerReads: the stored record's decode over good, forged and unreadable strings at three app versions; the speed
/// and power verdicts over grids; FastVerifyTest's check-mode rides (five 0x71 bytes, with and without the reads' stops
/// forwarded, three lengths), its power rides and its hard stops, record for record; FastPowerReadsTest's seeded rides
/// (used, asked, early, the stop and the accepted watts' sum, exact); FastPowerReads.agrees and decode over grids; #1017's
/// slow roads with four bytes each, the cruise sequences step for step (the tests' own and a seeded grid), every constant
/// byte, slowLevels over a grid and the jittery byte: record, fine levels, descent and shown, exact. #1031: its stop-and-go
/// roads and the segment-max byte in the slow rides, and event sequences (reports, answers in and out of order, raw bytes,
/// dropped chains) replayed call for call: the descent after every event, the record and fine levels at the end.
final class FastVerifyParityTests: XCTestCase {
    private func d(_ v: Any?) -> Double? { Parity.double(v) }
    private func file() throws -> [String: Any] { try Parity.load("fast-verify-v1.json") }

    func testRecords() throws {
        let rows = try XCTUnwrap(try file()["records"] as? [[Any]])
        XCTAssertEqual(rows.count, 57)
        for row in rows {
            let stored = row[0] as? String, version = Int64(row[1] as! Int)
            let r = FastVerify.Record.decode(stored, version)
            XCTAssertEqual(r.encode(), row[2] as? String, "\(String(describing: stored)) at \(version)")
            XCTAssertEqual(r.summary(), row[3] as? String, "\(String(describing: stored)) at \(version)")
        }
    }

    func testVerdicts() throws {
        let speed = try XCTUnwrap(try file()["speedVerdicts"] as? [[Any]])
        XCTAssertEqual(speed.count, 7 * 7 * 7 * 7)
        for row in speed {
            let v = FastVerify.speed(d(row[0])!, d(row[1])!, d(row[2])!, d(row[3])!)
            XCTAssertEqual([v.counted, v.high, v.close], [row[4] as! Bool, row[5] as! Bool, row[6] as! Bool], "\(row)")
        }
        let power = try XCTUnwrap(try file()["powerVerdicts"] as? [[Any]])
        XCTAssertEqual(power.count, 5 * 7 * 4 * 3)
        for row in power {
            let v = FastVerify.power(d(row[0])!, d(row[1])!, 60.4, d(row[2])!, 59.9, d(row[3])!)
            XCTAssertEqual([v.counted, v.high, v.close], [row[4] as! Bool, row[5] as! Bool, row[6] as! Bool], "\(row)")
        }
    }

    func testSpeedRidesRecordForRecord() throws {
        let rows = try XCTUnwrap(try file()["speedRides"] as? [[Any]])
        XCTAssertEqual(rows.count, 30)
        let wires: [String: FastVerifyTests.Wire] = ["good": FastVerifyTests.GOOD, "battery87": FastVerifyTests.BATTERY87,
                                                     "whole": FastVerifyTests.WHOLE, "counter": FastVerifyTests.COUNTER, "late": FastVerifyTests.LATE]
        for row in rows {
            let name = row[0] as! String, forward = row[1] as! Bool, ms = Int64(row[2] as! Int)
            let link = FastVerify.Link(FastVerify.Record.fresh(68))
            var early = false
            FastVerifyTests.rideSpeed(link, FastVerifyTests.reads(), wires[name]!, 0, ms, &early, forwardStops: forward)
            let tag = "\(name) forward \(forward) \(ms) ms"
            XCTAssertEqual(link.record.encode(), row[3] as? String, tag)
            XCTAssertEqual(early, row[4] as? Bool, tag)
            XCTAssertEqual(link.speedShown(), row[5] as? Bool, tag)
        }
    }

    func testPowerRidesAndBrakes() throws {
        let rows = try XCTUnwrap(try file()["powerRides"] as? [[Any]])
        XCTAssertEqual(rows.count, 8)
        let wires: [String: FastVerifyTests.Wire] = ["good": FastVerifyTests.GOOD_POWER, "swapped": FastVerifyTests.SWAPPED,
                                                     "zero": FastVerifyTests.ZERO_AMPS, "tenth": FastVerifyTests.TENTH_AMPS]
        for row in rows {
            let r = FastVerifyTests.ridePower(FastVerify.Link(FastVerify.Record.fresh(68)), wires[row[0] as! String]!, 0, Int64(row[1] as! Int))
            XCTAssertEqual(r.encode(), row[2] as? String, "\(row[0]) \(row[1])")
        }
        let brakes = try XCTUnwrap(try file()["brakes"] as? [[Any]])
        XCTAssertEqual(brakes.count, 12)
        for row in brakes {
            let rate = d(row[0])!, phase = Int64(row[1] as! Int)
            let fresh = FastVerifyTests.oneBrake(FastVerify.Record.fresh(68), rate, phase)
            let ok = FastVerify.Record.fresh(68)
            ok.speed.state = .VERIFIED; ok.speed.samples = 60; ok.speed.high = 60; ok.speed.close = 60
            let watched = FastVerifyTests.oneBrake(ok, rate, phase)
            XCTAssertEqual(fresh.record.encode(), row[2] as? String, "\(rate) \(phase)")
            XCTAssertEqual(watched.record.encode(), row[3] as? String, "\(rate) \(phase)")
            XCTAssertEqual(watched.speedShown(), row[4] as? Bool, "\(rate) \(phase)")
        }
    }

    func testSeededPowerReads() throws {
        let rows = try XCTUnwrap(try file()["powerReads"] as? [[Any]])
        XCTAssertEqual(rows.count, 25)
        for row in rows {
            let seed = Int64(row[0] as! Int)
            let out = FastPowerReadsTests.ride(seed)
            XCTAssertEqual([out.used, out.asked, out.early], [row[1] as! Int, row[2] as! Int, row[3] as! Int], "seed \(seed)")
            XCTAssertEqual(out.stop.rawValue, row[4] as? String, "seed \(seed)")
            XCTAssertEqual(out.wattsSum, d(row[5]), "seed \(seed): the accepted watts, bit for bit")
        }
    }

    func testAgreesAndDecode() throws {
        let rows = try XCTUnwrap(try file()["agrees"] as? [[Any]])
        XCTAssertEqual(rows.count, 6 * 6 * 5)
        for row in rows {
            let dv = d(row[0])!, da = d(row[1])!, span = Int64(row[2] as! Int)
            XCTAssertEqual(FastPowerReads.agrees(62 + dv, 5 + da, 62, 5, span), row[3] as? Bool, "\(row)")
        }
        let decode = try XCTUnwrap(try file()["decode"] as? [[Any]])
        XCTAssertEqual(decode.count, 20)
        for row in decode {
            let v = d(row[0])!, a = d(row[1])!, sign = row[2] as? Int
            let s = FastPowerReads.decode(FastPowerReadsTests.answer(v, a), FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, sign)
            let q = FastPowerReads.push(FastPowerReadsTests.push(v, a), sign)
            XCTAssertEqual(s?.volts, row[3] is NSNull ? nil : d(row[3]), "\(row)")
            XCTAssertEqual(s?.amps, row[4] is NSNull ? nil : d(row[4]), "\(row)")
            XCTAssertEqual(s?.watts, row[5] is NSNull ? nil : d(row[5]), "\(row)")
            XCTAssertEqual(q?.volts, row[6] is NSNull ? nil : d(row[6]), "\(row)")
            XCTAssertEqual(q?.amps, row[7] is NSNull ? nil : d(row[7]), "\(row)")
        }
    }

    // ---- #1017: the slow way and the descent ----

    func testSlowRidesRecordForRecord() throws {
        typealias T = FastVerifyTests
        let rows = try XCTUnwrap(try file()["slowRides"] as? [[Any]])
        XCTAssertEqual(rows.count, 9 * 5 * 2)
        let roads: [String: T.Road] = ["limited": T.limited, "eco": T.eco, "stopGo": T.stopGo, "stepsUp": T.stepsUp,
                                       "wrapRide": T.wrapRide, "fastSteps": T.fastSteps, "aliasRide": T.aliasRide,
                                       "stopTops": T.stopTops, "fastStopTops": T.fastStopTops]
        for row in rows {
            let roadName = row[0] as! String, wireName = row[1] as! String, ms = Int64(row[2] as! Int)
            let road = roads[roadName]!
            let wire: T.Wire
            switch wireName {
            case "good": wire = T.good(road)
            case "tripMax": wire = T.tripMax(road)
            case "whole": wire = { t in T.answer(Int(T.jround(road(t))) & 255) }
            case "segmentMax": wire = T.segmentMax(road)
            default: wire = { t in T.answer(T.tenths(road(Swift.max(0, t - 2500))) & 255) }
            }
            var top = 0.0
            let l = T.rideRoad(FastVerify.Link(FastVerify.Record.fresh(68)), road, wire, ms, &top)
            let tag = "\(roadName) \(wireName) \(ms) ms"
            XCTAssertEqual(l.record.encode(), row[3] as? String, tag)
            XCTAssertEqual(l.fineLevels(), row[4] as? Int, tag)
            XCTAssertEqual(l.descended(), row[5] as? Bool, tag)
            XCTAssertEqual(l.speedShown(), row[6] as? Bool, tag)
            XCTAssertEqual(top, d(row[7]), tag)
        }
    }

    func testCruisesStepForStep() throws {
        typealias T = FastVerifyTests
        let cases = try XCTUnwrap(try file()["cruises"] as? [[Any]])
        XCTAssertEqual(cases.count, 12 + 60)
        let before = T.cruiseMs
        defer { T.cruiseMs = before }
        for (n, c) in cases.enumerated() {
            T.cruiseMs = 1_000_000
            var l = FastVerify.Link(FastVerify.Record.fresh(68))
            for (i, stepRow) in (c as! [[Any]]).enumerated() {
                let step = (stepRow[0] as! [Any]).map { d($0)! }
                if step.isEmpty { l = FastVerify.Link(l.record) }
                else { T.cruises(l, Array(step.dropLast(2)), step[step.count - 2], Int(step[step.count - 1])) }
                let tag = "case \(n) step \(i) \(step)"
                XCTAssertEqual(l.record.encode(), stepRow[1] as? String, tag)
                XCTAssertEqual(l.fineLevels(), stepRow[2] as? Int, tag)
                XCTAssertEqual(l.descended(), stepRow[3] as? Bool, tag)
                XCTAssertEqual(l.speedShown(), stepRow[4] as? Bool, tag)
            }
        }
    }

    func testConstantBytesAndJitter() throws {
        let rows = try XCTUnwrap(try file()["constantBytes"] as? [[Any]])
        XCTAssertEqual(rows.count, 257)
        for row in rows {
            let b = row[0] as! Int
            let l = b < 0 ? FastVerifyTests.twoBands() : FastVerifyTests.constantByteCruises(b)
            XCTAssertEqual(l.record.encode(), row[1] as? String, "byte \(b)")
            XCTAssertEqual(l.fineLevels(), row[2] as? Int, "byte \(b)")
            XCTAssertEqual(l.descended(), row[3] as? Bool, "byte \(b)")
        }
        let jitter = try XCTUnwrap(try file()["jitter"] as? [Any])
        let l = FastVerifyTests.jitter()
        XCTAssertEqual([l.record.encode()], [jitter[0] as? String])
        XCTAssertEqual(l.fineLevels(), jitter[1] as? Int)
        XCTAssertEqual(l.descended(), jitter[2] as? Bool)
    }

    // ---- #1031: time order and one moving segment ----

    func testSegmentsEventForEvent() throws {
        let cases = try XCTUnwrap(try file()["segments"] as? [[Any]])
        XCTAssertEqual(cases.count, 2 + 2 + 5 + 30)
        for c in cases {
            let name = c[0] as! String, events = c[1] as! [[Any]], descents = Array(c[2] as! String)
            XCTAssertEqual(events.count, descents.count, name)
            let l = FastVerify.Link(FastVerify.Record.fresh(68))
            for (i, e) in events.enumerated() {
                func n(_ k: Int) -> Int64 { Int64(e[k] as! Int) }
                switch e[0] as! Int {
                case 0: l.speedReport(d(e[1])!, n(2))
                case 1: l.speedAnswer(d(e[1])!, n(2), n(3))
                case 2: l.speedRead(d(e[1])!, n(2))
                default: l.speedDisagreed(n(1), n(2))
                }
                if l.descended() != (descents[i] == "1") { return XCTFail("\(name) event \(i) \(e): descent \(l.descended())") }
            }
            XCTAssertEqual(l.record.encode(), c[3] as? String, name)
            XCTAssertEqual(l.fineLevels(), c[4] as? Int, name)
        }
    }

    func testSlowLevels() throws {
        let rows = try XCTUnwrap(try file()["slowLevels"] as? [[Any]])
        XCTAssertEqual(rows.count, 15 + 400)
        for row in rows {
            let bits = row[0] as! Int
            XCTAssertEqual(FastVerify.Channel.slowLevels(bits), row[1] as? Bool, "\(bits)")
        }
    }
}
