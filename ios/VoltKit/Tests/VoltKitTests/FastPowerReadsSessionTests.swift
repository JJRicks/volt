import XCTest
@testable import VoltKit

/// Faster live power and the automatic check in a real Session against the simulated scooter (BleController's fastPower*
/// and fastCheck* wiring, #1006 and #1008): the only new frames are the 0x71 and 0x72 reads, gated as Android gates them;
/// 0x71 and 0x72 take turns, never two 0x72 replies in flight (the battery poll's own joins the faster one), the faster
/// read's own 0x72 answer never reaches telemetry; on a family not verified by hand the reads run but show nothing until
/// this scooter's check VERIFIES, the verdict is kept per scooter through the closures, and a FAILED reading isn't read.
final class FastPowerReadsSessionTests: XCTestCase {
    static let ultraXSerial = FastSpeedReadsSessionTests.ultraXSerial

    final class Events: SessionDelegate {
        var events: [String] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionEvent(_ session: Session, _ text: String) { events.append(text) }
    }

    struct Rig {
        let session: Session, scooter: SimulatedScooter, clock: ManualScheduler, events: Events
        var driveReads: Int { scooter.written.filter { $0.kind == .read(.drive) }.count }
        var batteryReads: Int { scooter.written.filter { $0.kind == .read(.battery) }.count }
        /// Riding mode's refresh (once a second) with a push of both reports, for `ms`; the scooter's 0x71 answer follows
        /// `kmh`, its 0x72 answer says `volts`/`amps`. Returns the clock times each 0x72 was written at.
        @discardableResult
        func ride(_ ms: Int64, kmh: Double = 20.0, volts: Double = 62.0, amps: Double = 10.0, readAmps: Double? = nil,
                  readKmh: Double? = nil, health: UInt8 = 97, shown: Bool = true) -> [Int64] {
            var t: Int64 = 0
            var writes: [Int64] = []
            var seen = batteryReads
            let tenths = Int(RidingValues.round(kmh * 10))
            var reply = FastPowerReadsTests.answer(volts, readAmps ?? amps)
            reply[10] = health
            let readTenths = readKmh.map { Int(RidingValues.round($0 * 10)) } ?? tenths
            scooter.replies[.drive] = [0] + FastSpeedReadsTests.answer(readTenths & 255, false)
            scooter.replies[.battery] = [0] + reply
            while t < ms {
                if t % 1000 == 0 {
                    scooter.push(0x92, [0, 0, 0, UInt8(tenths & 255), UInt8((tenths >> 8) & 255)])
                    scooter.push(0x90, [0] + FastPowerReadsTests.push(volts, amps))
                    if shown { session.liveSpeedShown() }
                }
                clock.advance(10)
                t += 10
                if batteryReads != seen { seen = batteryReads; writes.append(clock.nowMs) }
            }
            return writes
        }
    }

    private func rig(serial: String = ultraXSerial, advertisedPid: String = "25852", enabled: Bool = true, profile: String? = "p1",
                     stored: [String: String] = [:], batteryEveryMs: Int64 = 600_000, saved: ((String, String) -> Void)? = nil,
                     serialDelayMs: Int64 = 0, drive: [UInt8]? = nil) -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, serial: serial, scheduler: clock)
        // A slow serial reply: the connection's own reads (its 0x71 probe and 0x72 among them) go before the link is ready.
        if serialDelayMs > 0 { scooter.readDelayMs[.serial] = serialDelayMs }
        // The scooter's 0x71 answer from the start (the standard simulator doesn't answer 0x71 until a ride sets it).
        if let drive { scooter.replies[.drive] = [0] + drive }
        scooter.chunkSize = 256
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: advertisedPid, link: scooter, scheduler: clock)
        let events = Events()
        session.delegate = events
        session.fasterReadingsEnabled = { enabled }
        session.fasterReadingsInFront = { true }
        session.profileId = profile
        session.batteryReadIntervalMs = { batteryEveryMs }
        session.fasterVerifyVersion = 68
        session.fasterVerifyLoad = { stored[$0] }
        if let saved { session.fasterVerifySave = saved }
        scooter.session = session
        session.linkReady()
        clock.advance(6_000)
        XCTAssertEqual(session.state, .ready)
        return Rig(session: session, scooter: scooter, clock: clock, events: events)
    }

    /// Every frame after the owner check is a read, and never one of the never-send opcodes.
    private func onlyReads(_ r: Rig, file: StaticString = #filePath, line: UInt = #line) {
        for frame in r.scooter.written.dropFirst(3) {
            guard case .read(let command) = frame.kind else { return XCTFail("not a read: \(frame)", file: file, line: line) }
            XCTAssertEqual(frame.bytes, Wire.read(command), file: file, line: line)
            XCTAssertFalse([0x30, 0x31, 0x50, 0x59, 0x63, 0x6e, 0x6f, 0x7a].contains(Int(frame.bytes[3])), "never-send: \(frame)", file: file, line: line)
        }
    }

    func testOnAnUltraXThePowerReadsRunAndThePowerComesThrough() {
        let r = rig()
        let speedBefore = r.driveReads, powerBefore = r.batteryReads
        r.ride(5_000, volts: 62.0, amps: 10.0, readAmps: 10.5)
        let speeds = r.driveReads - speedBefore, powers = r.batteryReads - powerBefore
        XCTAssertGreaterThanOrEqual(speeds, 6, "0x71 reads flow: \(speeds)")
        XCTAssertGreaterThanOrEqual(powers, 6, "0x72 reads flow: \(powers)")
        XCTAssertLessThanOrEqual(speeds, Int(5_000 / FastSpeedReads.PERIOD_MS) + 2, "0x71 never sooner than its period: \(speeds)")
        XCTAssertLessThanOrEqual(powers, Int(5_000 / FastPowerReads.PERIOD_MS) + 2, "0x72 never sooner than its period: \(powers)")
        // Signed as Telemetry signs the push (the simulated scooter's 0x79 sign state).
        let sign: Double = r.session.telemetry.currentSignState == 1 ? -1 : 1
        XCTAssertEqual(r.session.fastPowerW() ?? 0, sign * 62.0 * 10.5, accuracy: 1e-9)
        XCTAssertNotNil(r.session.fastSpeedKmh(), "the speed reads go on beside them")
        onlyReads(r)
        XCTAssertNil(r.session.fasterVerifyRecord, "a family verified by hand: no check")
    }

    /// Review of 692bf814, F02: with a slow serial reply the connection's own 0x71 probe and 0x72 go before the link is ready,
    /// and the trackers count them (other()), but their replies before ready never reached the trackers, so each held the
    /// faster reads for its whole window (7 s after it went). Every 0x71 and 0x72 reply reaches them, ready or not
    /// (Session.fastEarly): riding mode opened soon after the link is ready gets both reads at once.
    func testRepliesBeforeReadyReachTheReads() {
        let r = rig(serialDelayMs: 1_500, drive: FastSpeedReadsTests.answer(0, false))
        let start = r.clock.nowMs, speedBefore = r.driveReads
        let writes = r.ride(1_000)
        XCTAssertLessThanOrEqual((writes.first ?? Int64.max) - start, 500, "the first faster 0x72 goes at once: \(writes) from \(start)")
        XCTAssertGreaterThan(r.driveReads, speedBefore, "and the first faster 0x71")
    }

    /// Review of 692bf814, F01 (rule 1): with no advertised model ID and a slow serial reply, the connection's own 0x71 probe
    /// set the reads' layout (fastLink, at the radio) before the serial identified the scooter: none. With faster readings
    /// off nothing set it again, so a moving 0x71 reply (a compatibility check's, while a Lock waits) was no evidence for
    /// riding mode's stillness gates. The layout is set again when the model becomes known and whenever a 0x71 reply finds
    /// none (Session.fastSpeedModel).
    func testTheModelKnownLaterStillGivesMovingEvidence() {
        let verified = "v=68;s=2;sn=60;sh=60;sw=60;sk=0;sl=15;p=3;pn=60;ph=60;pw=1;pk=0"
        let r = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: "", enabled: false, stored: ["p1": verified],
                    serialDelayMs: 1_500, drive: FastSpeedReadsTests.answer(0, false))
        XCTAssertNotNil(ModelRegistry.rideReadSpeedToVerify(r.session.descriptor), "fixture: a checked family, known by its serial")
        XCTAssertNil(r.session.fastMovingKmh(), "fixture: no moving evidence yet")
        r.scooter.push(0x71, [0] + FastSpeedReadsTests.answer(60, false))
        r.clock.advance(50)
        XCTAssertEqual(r.session.fastMovingKmh(), 6.0, "a moving 0x71 reply is moving evidence with faster readings off")
        XCTAssertNil(r.session.fastSpeedKmh(), "and nothing is shown")
    }

    /// The faster read's own 0x72 answer feeds only what riding mode shows: telemetry keeps the poll's.
    func testTheFasterReadsOwnAnswerNeverReachesTelemetry() {
        let r = rig()
        XCTAssertEqual(r.session.telemetry.number("battery_health_percent"), 97, "fixture: the opening battery read")
        r.ride(4_000, health: 50)
        XCTAssertGreaterThan(r.batteryReads, 4, "fixture: the faster 0x72 reads ran")
        XCTAssertEqual(r.session.telemetry.number("battery_health_percent"), 97, "their answers stayed out of telemetry")
    }

    /// The battery poll's own 0x72 never crosses a faster one: it joins the read out (its answer then feeds telemetry), or
    /// the faster read waits for its reply. With replies 400 ms late, no two 0x72 writes come closer than that (less the ride's
    /// 10 ms sampling: a read that goes the moment the previous reply lands is seen up to 10 ms early).
    func testNeverTwo0x72RepliesInFlight() {
        let r = rig(batteryEveryMs: 700)
        r.scooter.readDelayMs[.battery] = 400
        let writes = r.ride(8_000, health: 50)
        XCTAssertGreaterThan(writes.count, 6, "fixture: 0x72 reads ran: \(writes)")
        for (a, b) in zip(writes, writes.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 390, "0x72 written at \(a) and \(b): never two out") }
        XCTAssertEqual(r.session.telemetry.number("battery_health_percent"), 50, "the poll's reads (joined or its own) still reach telemetry")
        onlyReads(r)
    }

    func testOffNoPowerReads() {
        let r = rig(enabled: false)
        let before = r.batteryReads
        r.ride(4_000)
        XCTAssertEqual(r.batteryReads, before, "the switch off: no 0x72 beyond the session's own")
        XCTAssertNil(r.session.fastPowerW())
    }

    /// A refused 0x72 stops the power reads for the link; the speed reads go on.
    func testARefusedPowerReadStopsOnlyPower() {
        let r = rig()
        r.ride(1_000)
        r.scooter.replies[.battery] = [1]
        var t: Int64 = 0
        while t < 1_000 { r.session.liveSpeedShown(); r.clock.advance(50); t += 50 }
        r.scooter.replies[.battery] = [0] + FastPowerReadsTests.answer(62, 10)
        let stopped = r.batteryReads, speeds = r.driveReads
        t = 0
        while t < 3_000 { r.session.liveSpeedShown(); r.clock.advance(50); t += 50 }
        XCTAssertEqual(r.batteryReads, stopped, "an error status: power reads stopped for the link")
        XCTAssertGreaterThan(r.driveReads, speeds + 5, "the speed reads go on")
        XCTAssertNil(r.session.fastPowerW())
    }

    /// Review of #1019 round 2, F13 (Android #1032, rule 3): a refused faster 0x72 stops the faster power only. The read
    /// policy never hears a faster read's own reply, so the battery poll goes on asking for 0x72 for the rest of the link.
    func testARefusedFasterReadNeverStopsTheBatteryPoll() {
        let r = rig(batteryEveryMs: 2_500)
        r.ride(1_000)
        r.scooter.replies[.battery] = [3]
        var t: Int64 = 0
        while t < 600 { r.session.liveSpeedShown(); r.clock.advance(50); t += 50 }
        XCTAssertNil(r.session.fastPowerW(), "fixture: the refused faster read stopped the faster power")
        let before = r.batteryReads
        r.ride(6_000, health: 55)
        XCTAssertGreaterThan(r.batteryReads, before, "the battery poll still asks for 0x72")
        XCTAssertEqual(r.session.telemetry.number("battery_health_percent"), 55, "and its answers reach telemetry")
    }

    // MARK: the automatic check (FastVerify) on a family not verified by hand

    static let ut5Max = ("N2538000US0000001", "2538")

    /// UT5 MAX (checked, not verified by hand): the reads run, nothing faster shows (speed, power, Max, moving evidence),
    /// and what the check learned is saved for this scooter at the end of the link.
    func testCheckingShowsNothingAndSavesTheCounts() {
        var saved: [String: String] = [:]
        let r = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: FastPowerReadsSessionTests.ut5Max.1, saved: { saved[$0] = $1 })
        let speeds = r.driveReads, powers = r.batteryReads
        r.ride(20_000, kmh: 20.0, volts: 62.0, amps: 10.0)
        XCTAssertGreaterThan(r.driveReads - speeds, 20, "0x71 reads run while checking")
        XCTAssertGreaterThan(r.batteryReads - powers, 20, "0x72 reads run while checking")
        XCTAssertNil(r.session.fastSpeedKmh(), "nothing faster shows while checking")
        XCTAssertNil(r.session.fastPowerW())
        XCTAssertNil(r.session.fastMovingKmh(), "no moving evidence for the stillness gates")
        XCTAssertNil(r.session.fastSpeedTop(0), "no Max")
        let record = try! XCTUnwrap(r.session.fasterVerifyRecord)
        XCTAssertEqual(record.speed.state, .VERIFYING, record.speed.text())
        XCTAssertEqual(record.power.state, .VERIFYING, record.power.text())
        onlyReads(r)
        r.session.close()
        let stored = try! XCTUnwrap(saved["p1"], "saved per scooter at the end of the link")
        XCTAssertTrue(stored.hasPrefix("v=68;s=1;"), stored)
        XCTAssertEqual(FastVerify.Record.decode(stored, 68).speed.samples, record.speed.samples)
    }

    /// Every 0x71 answer's byte reaches the check before the answer itself (Android #1031: BleController hands
    /// FastSpeedReads.wireKmh() to FastVerify.Link.speedRead): one reading 2.0 beside a 12 km/h push (no band fits it, so
    /// no answer is judged) ends the moving segment, so 19 then 16.5 km/h is no descent. With the same 12 km/h second
    /// read as 12.0 it is one.
    func testEveryAnswersByteEndsTheMovingSegment() {
        for low in [true, false] {
            let r = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: FastPowerReadsSessionTests.ut5Max.1)
            r.ride(30_000, kmh: 19.0)
            r.ride(1_000, kmh: 12.0, readKmh: low ? 2.0 : 12.0)
            r.ride(30_000, kmh: 16.5)
            let link = try! XCTUnwrap(r.session.fasterVerifyLink)
            XCTAssertTrue(link.record.speed.open() && link.record.speed.samples > 60, link.record.encode())
            XCTAssertEqual(link.descended(), !low, "a 2.0 byte beside 12 km/h \(low ? "ends" : "isn't") the segment: \(link.record.encode())")
        }
    }

    /// A stored VERIFIED speed shows on the next link; a stored FAILED reading isn't read at all.
    func testStoredVerdictsDecideTheReads() {
        let verified = "v=68;s=2;sn=60;sh=60;sw=60;sk=0;sl=15;p=3;pn=60;ph=60;pw=1;pk=0"
        let r = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: FastPowerReadsSessionTests.ut5Max.1, stored: ["p1": verified])
        let powers = r.batteryReads
        r.ride(4_000, kmh: 20.0)
        XCTAssertEqual(r.session.fastSpeedKmh(), 20.0, "speed VERIFIED for this scooter: shown")
        XCTAssertEqual(r.batteryReads, powers, "power FAILED (layout): no 0x72 reads")
        XCTAssertNil(r.session.fastPowerW())
        let failed = "v=68;s=6;sn=60;sh=60;sw=1;sk=0;sl=0;p=6;pn=60;ph=60;pw=1;pk=0"
        let f = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: FastPowerReadsSessionTests.ut5Max.1, stored: ["p1": failed])
        let s0 = f.driveReads, p0 = f.batteryReads
        f.ride(4_000)
        XCTAssertEqual(f.driveReads, s0, "speed FAILED: no 0x71 reads")
        XCTAssertEqual(f.batteryReads, p0, "power FAILED: no 0x72 reads")
        let updated = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: FastPowerReadsSessionTests.ut5Max.1,
                          stored: ["p1": failed.replacingOccurrences(of: "v=68", with: "v=67")])
        let s1 = updated.driveReads
        updated.ride(3_000)
        XCTAssertGreaterThan(updated.driveReads, s1, "written by another build: FAILED checks again")
        XCTAssertNil(updated.session.fastSpeedKmh(), "and shows nothing while it does")
    }

    /// No saved scooter (no profile), an unidentified scooter or the simulator: no check, no reads.
    func testNoCheckWithoutAProfileOrAnIdentity() {
        let none = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: FastPowerReadsSessionTests.ut5Max.1, profile: nil)
        let s0 = none.driveReads, p0 = none.batteryReads
        none.ride(3_000)
        XCTAssertEqual(none.driveReads, s0); XCTAssertEqual(none.batteryReads, p0)
        XCTAssertNil(none.session.fasterVerifyRecord)
    }
}
