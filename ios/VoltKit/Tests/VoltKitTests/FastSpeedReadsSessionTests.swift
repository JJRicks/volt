import XCTest
@testable import VoltKit

/// Faster live readings in a real Session against the simulated scooter (BleController's fast* wiring, #996 r5): the only
/// new frame is the 0x71 read, exactly as Android sends it (one at a time, on the answer, no sooner than 300 ms apart),
/// only with the Lab switch on, a known layout (the UT5 Ultra X family), the link ready, Volt in front and riding mode
/// saying so; never while a write is in flight; never on the simulator or another model. Nothing is written but reads.
final class FastSpeedReadsSessionTests: XCTestCase {
    static let ultraXSerial = "N2585000US0000001"

    final class Events: SessionDelegate {
        var events: [String] = [], activity: [String] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionEvent(_ session: Session, _ text: String) { events.append(text) }
        func sessionActivity(_ session: Session, _ text: String) { activity.append(text) }
        var onChangeFinished: (() -> Void)?
        var onOutcome: ((ChangeOutcome) -> Void)?
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { onChangeFinished?(); onOutcome?(outcome) }
    }

    struct Rig {
        let session: Session, scooter: SimulatedScooter, clock: ManualScheduler, events: Events
        /// Riding mode's refresh (once a second) with a push, for `ms`; the scooter's 0x71 answer follows `speed`.
        func ride(_ ms: Int64, from: Double = 3.0, perSecond: Double = 0, shown: Bool = true, push: Bool = true) {
            var t: Int64 = 0
            while t < ms {
                let kmh = from + perSecond * Double(t) / 1000.0
                let tenths = Int(RidingValues.round(kmh * 10))
                scooter.replies[.drive] = [0] + FastSpeedReadsTests.answer(tenths & 255, false)
                if t % 1000 == 0 {
                    if push { scooter.push(0x92, [0, 0, 0, UInt8(tenths & 255), UInt8((tenths >> 8) & 255)]) }
                    if shown { session.liveSpeedShown() }
                }
                clock.advance(50)
                t += 50
            }
        }
        /// The 0x71 reads written so far.
        var driveReads: Int { scooter.written.filter { $0.kind == .read(.drive) }.count }
    }

    private func rig(serial: String = ultraXSerial, advertisedPid: String? = "25852", enabled: Bool = true, inFront: Bool = true,
                     simulated: Bool = false) -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, serial: serial, scheduler: clock)
        // One notification per frame: the simulator's chunks of two replies due in the same millisecond would interleave
        // (a real scooter sends one frame's notifications in order), which a push landing with every answer here would do.
        scooter.chunkSize = 256
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: advertisedPid, link: scooter, scheduler: clock)
        let events = Events()
        session.delegate = events
        session.simulated = simulated
        session.fasterReadingsEnabled = { enabled }
        session.fasterReadingsInFront = { inFront }
        scooter.session = session
        session.linkReady()
        clock.advance(6_000)
        XCTAssertEqual(session.state, .ready)
        return Rig(session: session, scooter: scooter, clock: clock, events: events)
    }

    /// Every frame after the owner check is a read, and the reads are the ones the session sends anyway plus 0x71.
    private func onlyReads(_ r: Rig, file: StaticString = #filePath, line: UInt = #line) {
        for frame in r.scooter.written.dropFirst(3) {
            guard case .read(let command) = frame.kind else { return XCTFail("not a read: \(frame)", file: file, line: line) }
            XCTAssertEqual(frame.bytes, Wire.read(command), file: file, line: line)
        }
    }

    func testOnAnUltraXTheReadsRunBetweenPushesAndTheSpeedComesThrough() {
        let r = rig()
        // The connection's own 0x71 probe went before the link was ready, so its reply never reaches the reads: they wait out
        // its window first (Android #1032, rule 2: another sender's read out or within ANSWER_TIMEOUT_MS + LATE_MS of going).
        r.clock.advance(FastSpeedReads.ANSWER_TIMEOUT_MS + FastSpeedReads.Late.LATE_MS)
        let before = r.driveReads
        r.ride(5_000, from: 12.0)
        let reads = r.driveReads - before
        // Asked as each answer lands (about 30 ms here), never sooner than 300 ms apart: 3 to 4 a second.
        XCTAssertGreaterThanOrEqual(reads, 13, "reads flow: \(reads)")
        XCTAssertLessThanOrEqual(reads, 17, "never sooner than 300 ms apart: \(reads)")
        XCTAssertEqual(r.session.fastSpeedKmh(), 12.0)
        XCTAssertGreaterThan(r.session.fastSpeedMs(), 0)
        onlyReads(r)
        XCTAssertEqual(Set(r.scooter.written.dropFirst(3).map { $0.bytes[3] }).subtracting(Set(ReadCommand.allCases.map(\.rawValue))), [],
                       "no opcode outside the reads")
    }

    func testTheWrappedByteIsUnwrappedAtSpeed() {
        let r = rig()
        r.ride(3_000, from: 40.0)
        XCTAssertEqual(r.session.fastSpeedKmh(), 40.0, "the wire's 14.4 at 40 km/h shows as 40.0")
    }

    func testSwitchedOffNothingMoreIsAsked() {
        let r = rig(enabled: false)
        let before = r.driveReads
        r.ride(5_000)
        XCTAssertEqual(r.driveReads, before, "the switch off: no 0x71 beyond the session's own")
        XCTAssertNil(r.session.fastSpeedKmh())
    }

    func testOtherModelsTheSimulatorAndAnUnidentifiedScooterNeverRead() {
        for (serial, pid, simulated) in [("N2538000US0000001", "2538", false), (FastSpeedReadsSessionTests.ultraXSerial, "25852", true),
                                         ("N2585000US0000001", "25382", false)] {
            let r = rig(serial: serial, advertisedPid: pid, simulated: simulated)
            let before = r.driveReads
            r.ride(4_000)
            // (A UT5 MAX of a saved scooter is checked instead: FastPowerReadsSessionTests; this rig has no profile.)
            XCTAssertEqual(r.driveReads, before, "\(serial) \(pid) simulated \(simulated): never")
            XCTAssertNil(r.session.fastSpeedKmh())
        }
    }

    func testVoltInTheBackgroundOrRiddingModeClosedPauses() {
        let away = rig(inFront: false)
        let before = away.driveReads
        away.ride(4_000)
        XCTAssertEqual(away.driveReads, before, "Volt in the background: no reads")
        let closed = rig()
        closed.ride(2_000)
        let open = closed.driveReads
        closed.ride(4_000, shown: false)
        XCTAssertLessThanOrEqual(closed.driveReads - open, 6, "riding mode closed: the reads stop within 1.5 s")
        let stopped = closed.driveReads
        closed.ride(3_000, shown: false)
        XCTAssertEqual(closed.driveReads, stopped, "and stay stopped")
        closed.ride(2_000)
        XCTAssertGreaterThan(closed.driveReads, stopped, "riding mode open again: they start again")
    }

    func testNeverWhileAWriteIsInFlight() {
        let r = rig()
        r.ride(1_000, from: 0)
        // A held acknowledgement keeps the write in flight long enough to watch (an unanswered one would end the link).
        r.scooter.replyDelayMs = 900
        var end = -1
        r.events.onChangeFinished = { end = r.scooter.written.count }
        _ = r.session.change("lock", to: 0)
        XCTAssertNotNil(r.session.pendingChange, "fixture: a write in flight")
        let start = r.scooter.written.count
        var steps = 0
        while r.session.pendingChange != nil && steps < 1_000 {
            if steps % 100 == 0 { r.session.liveSpeedShown() }
            r.clock.advance(10)
            steps += 1
        }
        XCTAssertNil(r.session.pendingChange, "fixture: the write confirmed")
        XCTAssertEqual(r.session.state, .ready)
        XCTAssertGreaterThan(steps, 50, "fixture: a write in flight for \(steps * 10) ms")
        XCTAssertGreaterThan(end, start, "fixture: the change ended")
        XCTAssertFalse(r.scooter.written[start..<end].contains { $0.kind == .read(.drive) }, "no read asked or sent while the write is in flight")
        r.scooter.replyDelayMs = 20
        let after = r.driveReads
        r.ride(2_000, from: 0)
        XCTAssertGreaterThan(r.driveReads, after, "the write done: reads resume")
    }

    /// Android #1027 rules 8 and 9 (review of #1019, F06): a faster 0x71 or 0x72 read queued behind a slow write isn't sent
    /// if, by the time it reaches the radio, Volt left the screen or riding mode closed: nothing written, nothing counted
    /// as asked, and the reads go on as usual once wanted again.
    func testAQueuedReadIsDroppedAtTheRadioOnceNoLongerWanted() {
        for power in [false, true] {
            for away in [true, false] {
                var front = true
                let r = rig()
                r.session.fasterReadingsInFront = { front }
                r.session.batteryReadIntervalMs = { 600_000 }   // the battery poll's own 0x72 never joins ours here
                r.ride(2_000)
                r.scooter.readWriteDelayMs[.vehicle] = 3_000
                func queued() -> Bool { power ? r.session.fastPowerReadQueued : r.session.fastReadQueued }
                var steps = 0
                while !queued() && steps < 10_000 {
                    if steps % 100 == 0 { r.session.liveSpeedShown() }
                    r.clock.advance(10)
                    steps += 1
                }
                let tag = "\(power ? "0x72" : "0x71"), \(away ? "Volt left the screen" : "riding mode closed")"
                XCTAssertTrue(queued(), "fixture: a read waits behind the slow write: \(tag)")
                let kind: OutboundFrame.Kind = power ? .read(.battery) : .read(.drive)
                let written = r.scooter.written.filter { $0.kind == kind }.count
                let asked = r.session.fastReadsAsked
                if away { front = false }
                r.scooter.readWriteDelayMs[.vehicle] = nil
                r.clock.advance(3_400)   // the slow write ends; riding mode not refreshed since
                XCTAssertFalse(queued(), tag)
                XCTAssertEqual(r.scooter.written.filter { $0.kind == kind }.count, written, "not sent: \(tag)")
                XCTAssertTrue(r.session.fastReadsAsked == asked, "nothing counted as asked: \(tag)")
                XCTAssertEqual(r.session.state, .ready, tag)
                front = true
                r.ride(3_000)
                XCTAssertGreaterThan(r.scooter.written.filter { $0.kind == kind }.count, written, "wanted again: the reads go on: \(tag)")
            }
        }
    }

    func testARefusedReadStopsForTheLinkAndTheActivityKeepsOneLine() {
        let r = rig()
        r.ride(2_000)
        XCTAssertTrue(r.events.activity.filter { $0.hasPrefix("Send 0x71") }.count <= 1,
                      "the extra reads' per-frame lines stay out of the activity: \(r.events.activity.filter { $0.hasPrefix("Send 0x71") })")
        r.scooter.replies[.drive] = [1]
        r.clock.advance(400)
        r.session.liveSpeedShown()
        r.clock.advance(400)
        let stopped = r.driveReads
        var t = 0
        while t < 3_000 { r.session.liveSpeedShown(); r.clock.advance(100); t += 100 }
        XCTAssertEqual(r.driveReads, stopped, "an error status: stopped for the link")
        XCTAssertNil(r.session.fastSpeedKmh())
        XCTAssertTrue(r.events.events.contains { $0.hasPrefix("Faster readings: ") && $0.hasSuffix("; stopped (refused)") }, "\(r.events.events)")
    }

    func testTheGatesMovingEvidenceAndMaxShare() {
        let r = rig()
        r.ride(2_000, from: 8.0)
        XCTAssertEqual(r.session.fastMovingKmh(), 8.0)
        XCTAssertGreaterThan(r.session.fastMovingMs(), 0)
        XCTAssertEqual(r.session.fastSpeedTop(0), nil, "asked first: a session's share starts from its opening")
        r.ride(2_000, from: 8.0)
        XCTAssertEqual(r.session.fastSpeedTop(0), 8.0, "agreed by the next push")
    }

    /// Review of 3fda8f06, F07: a 0x71 answer that shows movement looks at a held Lock at once (as a motion report does), so
    /// its moving evidence latches the Lock closed even when it ages out before the Lock's frame could go out.
    func testAMovingAnswerLatchesAHeldLock() {
        let r = rig()
        r.scooter.replies[.vehicle]![3] = 0   // unlocked, so riding mode's Lock is a change
        r.ride(2_000, from: 0)
        // A zero push, then the next 0x71 read: its write waits 1.8 s for its callback (the push still fresh when it ends),
        // and its answer (moving, 5.0 km/h) lands at once; no push follows.
        r.scooter.replies[.drive] = [0] + FastSpeedReadsTests.answer(50, false)
        r.scooter.readWriteDelayMs[.drive] = 1_800
        r.scooter.push(0x92, [0, 0, 0, 0, 0])
        r.session.liveSpeedShown()
        let before = r.driveReads
        var steps = 0
        while r.driveReads == before && steps < 1_000 { r.clock.advance(1); steps += 1 }
        XCTAssertGreaterThan(r.driveReads, before, "fixture: a 0x71 read is out")
        var outcomes: [ChangeOutcome] = []
        r.events.onOutcome = { outcomes.append($0) }
        let sent = r.session.lock(true)
        guard case .sent = sent else { return XCTFail("lock refused: \(sent)") }
        let s = r.session, clock = r.clock
        var closed = 0
        // Riding mode's still gate (RidingModel.lockStill): the zero push, raised by the 0x71 answers' moving evidence.
        s.holdUnsent("lock", condition: {
            (RidingValues.gateKmh(0.0, s.fastSpeedKmh(), s.fastSpeedMs(), s.fastMovingKmh(), s.fastMovingMs(), clock.nowMs) ?? 0) < 1
        }, closed: { closed += 1 })
        r.clock.advance(100)
        XCTAssertEqual(r.session.fastMovingKmh(), 5.0, "fixture: the answer says moving")
        r.clock.advance(2_000)
        XCTAssertFalse(r.scooter.changes.contains { $0.request.feature == "lock" }, "the Lock never went out on the old zero push")
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(outcomes, [.cancelled(feature: "lock", reason: .moving)])
    }

    func testClosedTheSessionSendsNothing() {
        let r = rig()
        r.ride(1_000)
        r.session.close()
        let written = r.scooter.written.count
        r.session.liveSpeedShown()
        r.clock.advance(3_000)
        XCTAssertEqual(r.scooter.written.count, written)
        XCTAssertNil(r.session.fastSpeedKmh())
    }
}
