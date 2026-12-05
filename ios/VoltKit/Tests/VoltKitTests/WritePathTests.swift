// The gated write path end to end, on the simulated scooter: lock and unlock, settings by model, refusals, the
// transport-boundary check, confirmation by readback, and the timeout. No radio.
import XCTest
@testable import VoltKit

final class WritePathTests: XCTestCase {
    final class Recorder: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { outcomes.append(outcome) }
    }

    private func open(serial: String = "N2538000US1234567", advertisedPid: String? = "2538",
                      configure: (SimulatedScooter) -> Void = { _ in }) -> (Session, SimulatedScooter, Recorder, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: serial, scheduler: clock)
        configure(scooter)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: advertisedPid, link: scooter, scheduler: clock)
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        return (session, scooter, recorder, clock)
    }

    /// A parked report: 0x92 with no speed and no driving state.
    private func parked(_ scooter: SimulatedScooter, _ clock: ManualScheduler) {
        scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
    }

    /// Every frame that reached the link is a read, the owner check, its reply, or an admitted change.
    private func assertOnlyAdmittedWrites(_ scooter: SimulatedScooter) {
        for frame in scooter.written {
            switch frame.kind {
            case .read, .ownerCheck, .challengeReply: continue
            case .pinRead: XCTFail("no PIN read in these flows")
            case .change(let change):
                XCTAssertEqual(frame.bytes, change.bytes)
                XCTAssertNotNil(WriteOpcode(rawValue: change.cmd))
                XCTAssertFalse([0x50, 0x61, 0x63, 0x7a].contains(change.cmd))
            }
        }
    }

    func testUnlockNeedsNoMotionReportAndIsConfirmedByReadback() {
        let (session, scooter, recorder, clock) = open()
        XCTAssertEqual(session.status.u8(2), 1) // the simulator starts locked
        guard case .sent(let frame) = session.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertEqual(frame.bytes, Wire.lock(false))
        XCTAssertEqual(session.pendingChange, frame)
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "lock", value: 0)])
        XCTAssertNil(session.pendingChange)
        XCTAssertEqual(session.status.u8(2), 0)
        XCTAssertEqual(scooter.changes.map(\.bytes), [Wire.lock(false)])
        assertOnlyAdmittedWrites(scooter)
    }

    func testLockWaitsForAParkedMotionReport() {
        let (session, scooter, recorder, clock) = open()
        _ = session.lock(false); clock.advance(1_000)
        XCTAssertEqual(session.lock(true), .refused(.noMotionReport, ControlsText.reasonNoMotionReport))
        scooter.push(0x92, [0, 0, 1, 12, 0]) // riding at 12
        clock.advance(100)
        XCTAssertEqual(session.lock(true), .refused(.moving, ControlsText.reasonMoving))
        parked(scooter, clock)
        guard case .sent = session.lock(true) else { return XCTFail("lock refused while parked") }
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes.last, .confirmed(feature: "lock", value: 1))
        XCTAssertEqual(session.status.u8(2), 1)
    }

    func testUt5MaxSettingIsGatedThenConfirmed() {
        let (session, scooter, recorder, clock) = open()
        // Cruise control needs the scooter parked (on the UT5 MAX layer, locked or not, as in Java).
        XCTAssertEqual(session.change("cruise_control", to: 1), .refused(.noMotionReport, ControlsText.reasonNoMotionReport))
        parked(scooter, clock)
        guard case .sent(let frame) = session.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        XCTAssertEqual(Hex.string(frame.bytes), Hex.string(Wire.encode(cmd: 0x52, data: [1], lengthPresent: true, flag: 0)))
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes.last, .confirmed(feature: "cruise_control", value: 1))
        parked(scooter, clock)
        XCTAssertEqual(session.change("cruise_control", to: 1), .alreadySet)
        // Outside the domain, and a value the official app doesn't offer: refused before anything is built.
        XCTAssertEqual(session.change("energy_recovery", to: 45), .refused(.modelExcluded, ControlsText.reasonModelExcluded))
        XCTAssertEqual(session.change("maximum_speed", to: 70), .refused(.modelExcluded, ControlsText.reasonModelExcluded))
        // A UT5 MAX whose serial names a region outside the official app's USA bucket has no Top speed (registry 17).
        XCTAssertEqual(session.descriptor.sku, "USA")
        // Never the PIN or proximity unlock from here.
        XCTAssertEqual(session.change("pin", to: 0), .refused(.modelExcluded, ControlsText.reasonModelExcluded))
        if case .sent = session.change("proximity_key", to: 0) { XCTFail("proximity unlock must never be sent") }
        XCTAssertEqual(session.change("not_a_control", to: 1), .refused(.modelExcluded, ControlsText.reasonModelExcluded))
        assertOnlyAdmittedWrites(scooter)
    }

    func testAnUnknownModelGetsLockOnlyNeverAnotherModelsControls() {
        let (session, scooter, recorder, clock) = open(serial: "N3999000US1234567", advertisedPid: "39991")
        XCTAssertEqual(ModelRegistry.resolve(session.descriptor).layer, .shared)
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "lock", value: 0)])
        parked(scooter, clock)
        for feature in (ScooterCommands.catalog() + ScooterCommands.oemOnly()).map(\.key) where feature != "lock" {
            let decision = session.decision(feature)
            XCTAssertNotEqual(decision.support, .knownEncoding, feature)
            for value in [0, 1, 3, 25, 80] {
                guard case .refused(let reason, _) = session.change(feature, to: value) else { return XCTFail("\(feature) admitted") }
                XCTAssertTrue([.modelNotMapped, .modelExcluded].contains(reason), "\(feature): \(reason)")
            }
        }
        XCTAssertEqual(session.decisions().filter { $0.support == .knownEncoding }.map(\.feature), ["lock"])
        XCTAssertEqual(scooter.changes.count, 1)
    }

    /// Phase 0's "readings and lock only" for an unknown model, extended to every control and every value: no
    /// identity, an unlisted ID, a serial-only model, a mismatched identity and the simulator's unknown model get lock
    /// alone, and an unsupported product or transport gets nothing.
    func testUnknownModelsGetLockOnlyForEveryControlAndValue() {
        var rt = CapabilityResolver.Runtime()
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.nowMs = 12_000
        var data = [UInt8](repeating: 0, count: 46)
        data[2] = 3; data[6] = 30; data[17] = 1; data[20] = 3; data[26] = 25; data[32] = 80
        let status = StatusFields.of(try! Wire.parse(Wire.encode(cmd: 0x70, data: data, lengthPresent: true, flag: 0)), observedMs: 10_000)
        let unknown: [DeviceDescriptor?] = [nil, .of(serial: nil, advertisedPid: nil), .of(serial: nil, advertisedPid: "9999", advertisedWallMs: 1),
            .of(serial: "N2547000US1234567", advertisedPid: nil), .of(serial: "N2585000US1234567", advertisedPid: "2547", advertisedWallMs: 1),
            .of(serial: "N3999000US1234567", advertisedPid: "39991", advertisedWallMs: 1), .simulated("39991")]
        let unsupported: [DeviceDescriptor] = [.of(serial: nil, advertisedPid: "2700", advertisedWallMs: 1),
            .of(serial: nil, advertisedPid: "27361", advertisedWallMs: 1), .of(serial: nil, advertisedPid: "2538", advertisedWallMs: 1, transport: .exo)]
        let keys = (ScooterCommands.catalog() + ScooterCommands.oemOnly()).map(\.key)
        for d in unknown + unsupported.map(Optional.some) {
            for key in keys {
                for value in [-1, 0, 1, 2, 3, 5, 25, 30, 32, 80, 90, 100] {
                    let outcome = ControlWriter.admit(key, value, descriptor: d, status: status, runtime: rt)
                    if case .admitted = outcome {
                        XCTAssertEqual(key, "lock", "\(String(describing: d)) \(key)=\(value)")
                        XCTAssertTrue(unknown.contains { $0 == d }, "an unsupported model admitted lock")
                    }
                }
            }
            XCTAssertEqual(CapabilityResolver.all(d, status, rt).filter { $0.support == .knownEncoding }.map(\.feature),
                           unknown.contains { $0 == d } ? ["lock"] : [])
        }
    }

    /// Range following's origin (AUTOMATIC_RANGE_FOLLOW, BleController.set) reaches MutationGate through the same writer:
    /// the UT5 MAX's range estimate only, never another control or another model, and never during a compatibility check.
    func testRangeFollowsOriginIsTheUt5MaxRangeEstimateOnly() {
        var rt = CapabilityResolver.Runtime()
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.nowMs = 12_000
        var data = [UInt8](repeating: 0, count: 46)
        data[2] = 3; data[16] = 2; data[32] = 80
        let status = StatusFields.of(try! Wire.parse(Wire.encode(cmd: 0x70, data: data, lengthPresent: true, flag: 0)), observedMs: 10_000)
        let ut5 = DeviceDescriptor.of(serial: "N2538000US1234567", advertisedPid: "2538", advertisedWallMs: 1)
        guard case .admitted(let frame) = ControlWriter.admit("range_algorithm", 3, origin: .automaticRangeFollow, descriptor: ut5,
                                                             status: status, runtime: rt) else { return XCTFail("the UT5 MAX's range estimate") }
        XCTAssertEqual(frame.request.origin, .automaticRangeFollow)
        XCTAssertEqual(frame.request.feature, "range_algorithm")
        for key in ["headlight", "maximum_speed", "lock", "lock_expiry", "charge_limit"] {
            if case .admitted = ControlWriter.admit(key, 1, origin: .automaticRangeFollow, descriptor: ut5, status: status, runtime: rt) {
                XCTFail("\(key) admitted for range following")
            }
        }
        let other = DeviceDescriptor.of(serial: "N2345000US1234567", advertisedPid: "23452", advertisedWallMs: 1)
        if case .admitted = ControlWriter.admit("range_algorithm", 3, origin: .automaticRangeFollow, descriptor: other, status: status, runtime: rt) {
            XCTFail("another model's range estimate admitted for range following")
        }
        var checking = rt; checking.discovery = true
        if case .admitted = ControlWriter.admit("range_algorithm", 3, origin: .automaticRangeFollow, descriptor: ut5, status: status, runtime: checking) {
            XCTFail("admitted during a compatibility check")
        }
        XCTAssertTrue(ControlWriter.plainOrigins.contains(.automaticRangeFollow))
        XCTAssertFalse(ControlWriter.tryOrigins.contains(.automaticRangeFollow), "never a try")
        var testing = rt; testing.test = true
        if case .admitted = ControlWriter.admit("range_algorithm", 3, origin: .automaticRangeFollow, descriptor: ut5, status: status, runtime: testing) {
            XCTFail("admitted during a guided test")
        }
    }

    func testAnOfficialGroupModelUsesItsOwnVariant() {
        // A group D model (2545): Eco/Turbo on 0x58, and its settings byte 1 is that setting, not the drive mode.
        let (session, scooter, recorder, clock) = open(serial: "N2545000US1234567", advertisedPid: "25451")
        XCTAssertNil(session.telemetry.metric("driving_mode")?.value)
        XCTAssertNotNil(session.telemetry.metric("settings_mode_raw")?.value)
        _ = session.lock(false); clock.advance(1_000)
        parked(scooter, clock)
        guard case .sent(let frame) = session.change("acceleration", to: 5) else { return XCTFail("acceleration refused") }
        XCTAssertEqual(frame.variant?.id, "acceleration.oem")
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes.last, .confirmed(feature: "acceleration", value: 5))
        // Locked, an official-group control that needs the scooter unlocked is refused.
        _ = session.lock(true); clock.advance(1_000)
        parked(scooter, clock)
        XCTAssertEqual(session.status.u8(2), 1)
        XCTAssertEqual(session.change("cruise_control", to: 1), .refused(.locked, ControlsText.reasonLocked))
        // The same model has no dual motor drive: refused, never sent.
        parked(scooter, clock)
        XCTAssertEqual(session.change("dual_drive", to: 1), .refused(.modelExcluded, ControlsText.reasonModelExcluded))
    }

    func testAUt5MaxOutsideTheUsaBucketHasNoTopSpeed() {
        let (session, scooter, _, clock) = open(serial: "N2538000DE1234567")
        parked(scooter, clock)
        XCTAssertEqual(session.change("maximum_speed", to: 25), .refused(.regionRule, ControlsText.reasonRegionRule))
    }

    func testTheUt5MaxKeepsItsDriveModeFromTheSettingsByte() {
        let (session, _, _, _) = open()
        XCTAssertNotNil(session.telemetry.metric("driving_mode")?.value)
    }

    func testAChangeTheScooterKeepsUnchangedIsNotConfirmed() {
        let (session, scooter, recorder, clock) = open(configure: { $0.appliesChanges = false })
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(Session.changeTimeoutMs + 100)
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "lock", lastRead: 1, logged: .READBACK_OTHER)])
        XCTAssertEqual(session.state, .failed(.changeNotConfirmed))
        XCTAssertEqual(scooter.changes.count, 1)
    }

    func testOneChangeAtATime() {
        let (session, scooter, _, clock) = open(configure: { $0.acknowledgesChanges = false })
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertEqual(session.lock(false), .refused(.busy, ControlsText.reasonBusy))
        clock.advance(500)
        XCTAssertEqual(scooter.changes.count, 1)
    }

    func testTheTransportBoundaryAdmitsOnlyTheAdmittedChange() {
        let lock = Wire.lock(true), unlock = Wire.lock(false)
        XCTAssertTrue(MutationGate.mayTransmit(Wire.read(.vehicle), nil))
        XCTAssertFalse(MutationGate.mayTransmit(lock, nil))
        XCTAssertFalse(MutationGate.mayTransmit(lock, unlock))
        XCTAssertTrue(MutationGate.mayTransmit(unlock, unlock))
        XCTAssertFalse(MutationGate.mayTransmit(Wire.encode(cmd: 0x50, data: [1], lengthPresent: true, flag: 0), unlock))
    }

    /// No write opcode outside WriteOpcode can be built, whatever the payload: never 0x50, 0x61, 0x63 or 0x7A.
    func testForbiddenOpcodesCantBeBuilt() {
        XCTAssertNil(WriteOpcode(rawValue: 0x50)); XCTAssertNil(WriteOpcode(rawValue: 0x61))
        XCTAssertNil(WriteOpcode(rawValue: 0x63)); XCTAssertNil(WriteOpcode(rawValue: 0x7a))
        for cmd in 0..<256 where WriteOpcode(rawValue: cmd) == nil {
            for payload: [[UInt8]] in [[[0]], [[1]], [[1, 1]], [[1, 1, 1, 2, 3, 4]], [[0, 0, 0, 0, 0, 0]]] {
                for p in payload { XCTAssertThrowsError(try WireCommands.write(cmd, p), String(format: "0x%02X", cmd)) }
            }
        }
        XCTAssertEqual(Set(WriteOpcode.allCases.map(\.rawValue)),
                       [0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x5f, 0x60, 0x6a, 0x6b, 0x6c, 0x6d, 0x6e, 0x6f, 0x81, 0x82])
    }

    func testChargeStartAndClockGoThroughTheGateToo() {
        let (session, scooter, recorder, clock) = open()
        let now: Int64 = 1_700_000_000
        // Charging settings need the scooter parked on the UT5 MAX.
        guard case .refused(.noMotionReport, _) = session.setChargeStart(unixSeconds: now + 3600, tzOffsetSeconds: 0, nowUnixSeconds: now) else {
            return XCTFail("charge start admitted without a motion report")
        }
        parked(scooter, clock)
        guard case .sent(let clockFrame) = session.syncClock(unixSeconds: now, tzOffsetSeconds: -25200) else { return XCTFail("clock refused") }
        XCTAssertEqual(clockFrame.cmd, 0x6f)
        clock.advance(500)
        XCTAssertEqual(recorder.outcomes, [.clockAccepted])
        // The UT5 MAX keeps any minute; the readback (status offset 27, BE32 local seconds) confirms it.
        parked(scooter, clock)
        guard case .sent(let start) = session.setChargeStart(unixSeconds: now + 5400 + 60, tzOffsetSeconds: -25200, nowUnixSeconds: now) else {
            return XCTFail("charge start refused")
        }
        XCTAssertEqual(start.time, now + 5460 - 25200)
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes.last, .confirmed(feature: "charge_start", value: 0))
        XCTAssertEqual(session.status.be32(27), now + 5460 - 25200)
    }

    func testAChargeStartOffTheUt5MaxMustBeAWholeHour() {
        let (session, scooter, _, clock) = open(serial: "N2543000US1234567", advertisedPid: "25431")
        _ = session.lock(false); clock.advance(1_000)
        parked(scooter, clock)
        let now: Int64 = 1_700_000_000 - 1_700_000_000 % 3600
        XCTAssertEqual(session.setChargeStart(unixSeconds: now + 1800, tzOffsetSeconds: 0, nowUnixSeconds: now), .invalid(ControlsText.refusalWholeHour))
        guard case .sent = session.setChargeStart(unixSeconds: now + 7200, tzOffsetSeconds: 0, nowUnixSeconds: now) else { return XCTFail("refused") }
    }
}
