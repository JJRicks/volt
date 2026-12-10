import XCTest
@testable import VoltKit

/// Faster readings in ride recordings in a real Session against the simulated scooter (BleController's fastRecording*
/// wiring, Android #1057; spec cases 2, 3, 15, 16, 17): the app's ride tick (fastRecordingTick) keeps the showing reads
/// going with riding mode closed, drains only push-confirmed samples (fastRecordingDrain), and every way out closes the
/// kind for the link. Nothing is sent but the 0x71/0x72 reads the faster readings already send.
final class FastRecordingSessionTests: XCTestCase {
    static let ultraXSerial = "N2585000US0000001"

    final class Box { var inFront = true, enabled = true }

    struct Rig {
        let session: Session, scooter: SimulatedScooter, clock: ManualScheduler, box: Box
        var driveReads: Int { scooter.written.filter { $0.kind == .read(.drive) }.count }
        var batteryReads: Int { scooter.written.filter { $0.kind == .read(.battery) }.count }
        /// `ms` of riding: both pushes and (with `shown`) riding mode's refresh each second; with `recording`, the app's ride
        /// tick each second drains (into the result, with the frame's mono) and then marks the showing reads wanted.
        @discardableResult
        func ride(_ ms: Int64, kmh: Double = 20.0, volts: Double = 62.0, amps: Double = 10.0, readKmh: Double? = nil, shown: Bool = true,
                  recording: Bool = true) -> [(mono: Int64, fast: [RideStore.Fast])] {
            var t: Int64 = 0
            var drained: [(mono: Int64, fast: [RideStore.Fast])] = []
            let tenths = Int(RidingValues.round(kmh * 10))
            let readTenths = readKmh.map { Int(RidingValues.round($0 * 10)) } ?? tenths
            scooter.replies[.drive] = [0] + FastSpeedReadsTests.answer(readTenths & 255, false)
            scooter.replies[.battery] = [0] + FastPowerReadsTests.answer(volts, amps)
            while t < ms {
                if t % 1000 == 0 {
                    scooter.push(0x92, [0, 0, 0, UInt8(tenths & 255), UInt8((tenths >> 8) & 255)])
                    scooter.push(0x90, [0] + FastPowerReadsTests.push(volts, amps))
                    if shown { session.liveSpeedShown() }
                }
                if t % 1000 == 500 && recording {
                    let mono = clock.nowMs
                    drained.append((mono, session.fastRecordingDrain(mono)))
                    session.fastRecordingTick()
                }
                clock.advance(10)
                t += 10
            }
            return drained
        }
    }

    private func rig(serial: String = ultraXSerial, advertisedPid: String = "25852", stored: [String: String] = [:], simulated: Bool = false) -> Rig {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, serial: serial, scheduler: clock)
        scooter.replies[.drive] = [0] + FastSpeedReadsTests.answer(200, false)
        scooter.chunkSize = 256
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: advertisedPid, link: scooter, scheduler: clock)
        let box = Box()
        session.simulated = simulated
        session.fasterReadingsEnabled = { box.enabled }
        session.fasterReadingsInFront = { box.inFront }
        session.profileId = "p1"
        session.batteryReadIntervalMs = { 600_000 }
        session.fasterVerifyVersion = 68
        session.fasterVerifyLoad = { stored[$0] }
        scooter.session = session
        session.linkReady()
        clock.advance(6_000)
        XCTAssertEqual(session.state, .ready)
        return Rig(session: session, scooter: scooter, clock: clock, box: box)
    }

    private func all(_ d: [(mono: Int64, fast: [RideStore.Fast])]) -> [RideStore.Fast] { d.flatMap(\.fast) }

    /// Riding mode open: the shown speeds and power pairs the next push confirmed are drained, each once, each landed at or
    /// before its frame and at most 5 s before it, at most 5 a second per kind.
    func testConfirmedSamplesAreDrainedOnce() {
        let r = rig()
        r.ride(2_000)
        let drained = r.ride(8_000, kmh: 20.0)
        let fast = all(drained)
        let speeds = fast.filter(\.isSpeed), powers = fast.filter { !$0.isSpeed }
        XCTAssertGreaterThanOrEqual(speeds.count, 12, "speeds recorded: \(speeds.count)")
        XCTAssertGreaterThanOrEqual(powers.count, 8, "power pairs recorded: \(powers.count)")
        XCTAssertLessThanOrEqual(speeds.count, 8 * 5 + 5, "at most 5 a second")
        XCTAssertEqual(Set(fast.map { "\($0.isSpeed)/\($0.landedMonoMs)" }).count, fast.count, "each sample once")
        for (mono, list) in drained { for f in list { XCTAssertTrue(f.landedMonoMs <= mono && mono - f.landedMonoMs <= RideStore.fastMaxAgeMs) } }
        for f in speeds { XCTAssertEqual(f.speedKmh, 20.0) }
        // current_a takes Telemetry's sign convention for the same payload and sign state (Android's
        // currentSignMatchesTelemetry): here the push's current_a, which says the same amps.
        let telemetryAmps = r.session.telemetry.metric("current_a")?.numericValue
        XCTAssertNotNil(telemetryAmps)
        for f in powers {
            XCTAssertEqual(f.voltageV, 62.0, accuracy: 0.001)
            XCTAssertEqual(f.currentA, telemetryAmps ?? .nan, accuracy: 0.001, "the recorded current's sign is Telemetry's")
            XCTAssertEqual(Swift.abs(f.currentA), 10.0, accuracy: 0.001)
            XCTAssertLessThan(f.askedMonoMs, f.landedMonoMs)
        }
    }

    /// Q1: with riding mode closed (Volt out of sight, screen off) a recording keeps the showing reads going; without a
    /// recording they don't run; once the recording ends they stop within SHOWN_HOLD_MS.
    func testReadsRunWithRidingModeClosedOnlyWhileARideRecords() {
        let idle = rig()
        idle.box.inFront = false
        let before = idle.driveReads
        idle.ride(4_000, shown: false, recording: false)
        XCTAssertEqual(idle.driveReads, before, "riding mode closed, no recording: no reads")

        let r = rig()
        r.box.inFront = false
        r.ride(1_000, shown: false)
        let start = r.driveReads, startPower = r.batteryReads
        let fast = all(r.ride(6_000, shown: false))
        XCTAssertGreaterThan(r.driveReads - start, 10, "0x71 reads with riding mode closed while recording")
        XCTAssertGreaterThan(r.batteryReads - startPower, 6, "0x72 reads with riding mode closed while recording")
        XCTAssertGreaterThan(fast.filter(\.isSpeed).count, 8, "and the confirmed samples are recorded")
        r.session.fastRecordingEnded()
        r.ride(1_600, shown: false, recording: false)
        let ended = r.driveReads
        r.ride(3_000, shown: false, recording: false)
        XCTAssertEqual(r.driveReads, ended, "the recording ended: the reads stop within SHOWN_HOLD_MS")
        XCTAssertTrue(r.session.fastRecordingDrain(r.clock.nowMs).isEmpty, "nothing held after the end")
    }

    /// A scooter still being checked shows nothing: its check stays riding-mode-only, and a recording takes none of it.
    func testAScooterBeingCheckedRecordsNothingAndReadsOnlyInRidingMode() {
        let r = rig(serial: FastPowerReadsSessionTests.ut5Max.0, advertisedPid: FastPowerReadsSessionTests.ut5Max.1)
        r.box.inFront = false
        let before = r.driveReads
        let drained = r.ride(5_000, shown: false)
        XCTAssertTrue(all(drained).isEmpty, "being checked: nothing recorded")
        XCTAssertEqual(r.driveReads, before, "being checked: no reads with riding mode closed, recording or not")
        r.box.inFront = true
        XCTAssertTrue(all(r.ride(5_000)).isEmpty, "riding mode open, still being checked: reads run for the check, nothing recorded")
        XCTAssertGreaterThan(r.driveReads, before, "fixture: the check's reads run in riding mode")
    }

    /// Spec case 2: the switch off closes both kinds for the rest of the link, even when it's switched on again.
    func testSwitchOffClosesForTheLink() {
        let r = rig()
        XCTAssertFalse(all(r.ride(4_000)).isEmpty, "fixture: recording")
        r.box.enabled = false
        XCTAssertTrue(all(r.ride(3_000)).isEmpty, "switched off: nothing")
        r.box.enabled = true
        XCTAssertTrue(all(r.ride(4_000)).isEmpty, "on again on the same link: still nothing until a new link")
        XCTAssertTrue(r.session.fastRecordingForTests.closed(true) && r.session.fastRecordingForTests.closed(false))
    }

    /// Spec case 3 (case 4's disagreeing pushes are FastRecording's own parity cases): pushes that stop coming let the
    /// waiting samples expire, and nothing is drained.
    func testMissingPushesRecordNothing() {
        let s = rig()
        s.ride(2_000)
        let recording = s.session.fastRecordingForTests
        // Shown answers, then no push at all: the waiting ones expire and nothing is drained.
        recording.clear()
        let expired = recording.expiredCount
        recording.offerSpeed(20.0, s.clock.nowMs - 100, s.clock.nowMs)
        s.clock.advance(FastRecording.speedExpireMs + 100)
        XCTAssertTrue(s.session.fastRecordingDrain(s.clock.nowMs).isEmpty, "no push came: expired")
        XCTAssertGreaterThan(recording.expiredCount, expired)
    }

    /// Spec case 16: no sample from a read asked before a write started; the reads pause while it is in flight.
    func testNoSampleCrossesAWrite() {
        let r = rig()
        r.ride(2_000)
        r.scooter.replyDelayMs = 900
        let recording = r.session.fastRecordingForTests
        let asked = r.clock.nowMs
        _ = r.session.change("lock", to: 0)
        XCTAssertNotNil(r.session.pendingChange, "fixture: a write in flight")
        XCTAssertFalse(recording.offerSpeed(20.0, asked, r.clock.nowMs + 10), "asked before the write started: refused")
        var steps = 0
        while r.session.pendingChange != nil && steps < 1_000 { r.clock.advance(10); steps += 1 }
        r.scooter.replyDelayMs = 20
        XCTAssertGreaterThan(recording.crossedCount, 0)
        XCTAssertFalse(all(r.ride(4_000)).isEmpty, "the write done: recording goes on")
    }

    /// Spec case 17: the simulator never records (it never runs the fast loop).
    func testTheSimulatorNeverRecords() {
        let r = rig(simulated: true)
        let before = r.driveReads
        XCTAssertTrue(all(r.ride(5_000)).isEmpty)
        XCTAssertEqual(r.driveReads, before)
    }

    /// Ride start and stop (and a gap or heartbeat tick) drop what is held: the confirmed tail is never written after STOP.
    func testClearDropsTheConfirmedTail() {
        let r = rig()
        r.ride(3_000)
        r.ride(400, recording: false)
        r.session.fastRecordingClear()
        XCTAssertTrue(r.session.fastRecordingDrain(r.clock.nowMs).isEmpty, "cleared: nothing drained")
        r.ride(400, recording: false)
        r.session.fastRecordingEnded()
        XCTAssertTrue(r.session.fastRecordingDrain(r.clock.nowMs).isEmpty, "ended: nothing drained")
    }
}
