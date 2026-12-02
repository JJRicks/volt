// Port of tests/ChargeRecoveryPolicyTest.java (the policy's own cases; ChargeRecoveryPolicy itself came with the charge
// recorder, #706): a Bluetooth loss during a charge recording, case for case. The second half of the Java file (the
// charger pause across a loss, with the real store) runs against ChargeRecorder.
import XCTest
@testable import VoltKit

final class ChargeRecoveryPolicyTests: XCTestCase {
    typealias Store = ChargeSessionStore
    let START: Int64 = 100_000
    var LOST: Int64 { START + 60_000 }
    let PROFILE = "one", SERIAL = "X2538SYNTHETIC0001"
    func policy() -> ChargeRecoveryPolicy { ChargeRecoveryPolicy(profile: PROFILE, serial: SERIAL, startedMono: START, disconnectSequence: 7)! }
    func v(_ value: Double, _ now: Int64) -> Store.Value { Store.Value(value, mono: now, source: 0x72) }
    func frame(_ now: Int64, _ state: Double, _ soc: Double) -> Store.Frame {
        Store.Frame(wall: 1_800_000_000_000 + now, mono: now, state: v(state, now), soc: v(soc, now), voltage: v(52, now), current: v(-2, now), temperature: nil)
    }
    func evaluate(_ p: ChargeRecoveryPolicy, _ now: Int64, _ connected: Bool, _ ready: Bool, _ retry: Bool, _ frame: Store.Frame?) -> ChargeRecoveryPolicy.Result {
        p.evaluate(now: now, selectedProfile: PROFILE, savedSerial: SERIAL, intentionalDisconnects: 7, permissions: true, bluetoothOn: true,
                   connected: connected, ready: ready, recoverable: retry, transportSerial: connected ? SERIAL : "", frame: frame)
    }
    func evaluate(_ p: ChargeRecoveryPolicy, _ now: Int64, profile: String? = nil, serial: String? = nil, disconnects: Int64 = 7, permissions: Bool = true,
                  bluetooth: Bool = true, connected: Bool = false, ready: Bool = false, transport: String = "", frame: Store.Frame? = nil) -> ChargeRecoveryPolicy.Result {
        p.evaluate(now: now, selectedProfile: profile ?? PROFILE, savedSerial: serial ?? SERIAL, intentionalDisconnects: disconnects, permissions: permissions,
                   bluetoothOn: bluetooth, connected: connected, ready: ready, recoverable: true, transportSerial: transport, frame: frame)
    }
    func lose(_ p: ChargeRecoveryPolicy) {
        let r = evaluate(p, LOST, false, false, true, frame(LOST - 1000, 1, 50))
        XCTAssertTrue(r.beganRecovery && p.recovering && !r.record && r.stop == nil, "Transient loss enters a bounded wait")
    }

    func testPolicy() {
        var p = policy()
        XCTAssertTrue(evaluate(p, START, true, true, false, frame(START, 1, 50)).record, "Verified initial connection records normally")
        lose(p)
        XCTAssertFalse(evaluate(p, LOST + 1000, false, false, true, nil).beganRecovery, "Repeated callbacks do not restart recovery")
        XCTAssertFalse(evaluate(p, LOST + 2000, true, false, true, frame(LOST + 2000, 1, 50)).record, "Authentication without ready status cannot resume")
        let cached = frame(LOST, 1, 50)
        XCTAssertTrue(!evaluate(p, LOST + 3000, true, true, true, cached).record && p.recovering, "Cached pre-loss readings cannot resume")
        let mixed = Store.Frame(wall: cached.wall, mono: LOST + 3000, state: v(1, LOST + 3000), soc: v(50, LOST), voltage: v(52, LOST + 3000),
                                current: v(-2, LOST + 3000), temperature: nil)
        XCTAssertFalse(evaluate(p, LOST + 3000, true, true, true, mixed).record, "Every required field must be observed after loss")
        let resumed = evaluate(p, LOST + 4000, true, true, true, frame(LOST + 4000, 1, 51))
        XCTAssertTrue(resumed.record && resumed.resumed && !p.recovering, "Same authenticated scooter with new paired charging data resumes")
        XCTAssertFalse(evaluate(p, LOST + 5000, true, true, false, frame(LOST + 5000, 1, 51)).resumed, "Resume emitted once")
        let again = LOST + 6000
        XCTAssertTrue(evaluate(p, again, false, false, true, nil).beganRecovery, "A later interruption gets a new recovery window")
        XCTAssertEqual(p.remainingMs(again + 1), ChargeRecoveryPolicy.RECOVERY_TIMEOUT_MS - 1, "Window starts at the new interruption")

        p = policy(); lose(p)
        XCTAssertNil(evaluate(p, LOST + 299_999, true, false, true, nil).stop, "Partial authentication can wait just under five minutes")
        XCTAssertEqual(evaluate(p, LOST + 300_000, true, true, true, frame(LOST + 300_000, 1, 55)).stop, .recoveryTimeout, "Fresh readings at the deadline cannot extend recovery")
        p = policy(); lose(p)
        XCTAssertEqual(evaluate(p, LOST + 1000, false, false, false, nil).stop, .connectionFailed, "Fatal rejection stops rather than retries")
        p = policy(); lose(p)
        XCTAssertEqual(evaluate(p, LOST + 1000, disconnects: 8).stop, .stopped, "Explicit disconnect wins over retry")
        XCTAssertEqual(evaluate(p, LOST + 1000, profile: "other").stop, .profileChanged, "Changing profile ends capture")
        XCTAssertEqual(evaluate(p, LOST + 1000, serial: "OTHER").stop, .identityChanged, "Editing saved serial ends capture")
        XCTAssertEqual(evaluate(p, LOST + 1000, permissions: false).stop, .permissionLost, "Permission loss ends capture")
        XCTAssertEqual(evaluate(p, LOST + 1000, bluetooth: false).stop, .bluetoothOff, "Bluetooth off ends capture")
        XCTAssertEqual(evaluate(p, LOST + 1000, connected: true, ready: true, transport: "OTHER", frame: frame(LOST + 1000, 1, 50)).stop, .identityChanged,
                       "Wrong authenticated scooter never contributes data")
        for (soc, what) in [(75.0, "below 99% resumes into a pause"), (100, "observed 100 percent endpoint is retained"), (99, "fresh 99 percent cutoff")] {
            p = policy(); lose(p)
            let r = evaluate(p, LOST + 1000, true, true, true, frame(LOST + 1000, 0, soc))
            XCTAssertTrue(r.resumed && r.record && r.stop == nil, what)
            if soc == 75 { XCTAssertFalse(p.recovering) }
        }
        p = policy(); lose(p)
        XCTAssertEqual(evaluate(p, LOST + 1000, true, true, true, frame(LOST + 1000, 2, 75)).stop, .chargingEnded, "Only charging=off resumes into a pause")
        p = policy()
        XCTAssertTrue(evaluate(p, START + Store.MAX_SESSION_MS - 1, false, false, true, nil).beganRecovery, "Loss near session limit starts recovery")
        XCTAssertEqual(evaluate(p, START + Store.MAX_SESSION_MS, false, false, true, nil).stop, .limit, "Eighteen-hour limit applies while disconnected")
        p = policy()
        XCTAssertEqual(evaluate(p, START - 1, true, true, false, frame(START - 1, 1, 50)).stop, .limit, "Monotonic clock reversal fails closed")
        XCTAssertNil(ChargeRecoveryPolicy(profile: "", serial: SERIAL, startedMono: START, disconnectSequence: 0), "A verified scooter is required")
        XCTAssertNil(ChargeRecoveryPolicy(profile: PROFILE, serial: nil, startedMono: START, disconnectSequence: 0))
        XCTAssertNil(ChargeRecoveryPolicy(profile: PROFILE, serial: SERIAL, startedMono: 0, disconnectSequence: 0))
    }

    // The service's order with the real recorder: recovery first, then chargerStopped for a fresh charging=off below 99%.
    func recorder() throws -> ChargeRecorder {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("charge-recovery-pause-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let r = ChargeRecorder(library: try ChargeLibrary(directory: folder))
        try r.start(profile: PROFILE, charger: .stock, wall: 1_800_000_000_000 + START, mono: START)
        XCTAssertTrue(try r.sample(frame(START, 1, 80)), "Charging before the cutout samples")
        return r
    }
    func step(_ p: ChargeRecoveryPolicy, _ r: ChargeRecorder, _ now: Int64, _ connected: Bool, _ frame: Store.Frame?) throws -> Store.ChargerOff? {
        let result = evaluate(p, now, connected, connected, true, frame)
        if let stop = result.stop { _ = try r.stop(stop); return nil }
        if result.beganRecovery { r.markGap() }
        guard result.record, let frame else { return nil }
        return frame.state!.value! == 0 && frame.soc!.value! < 99 ? try r.chargerStopped(wall: frame.wall, mono: now) : nil
    }
    func testChargerPauseAcrossLoss() throws {
        let off = START + 10_000, lost = START + 20_000, back = START + 30_000
        var p = policy(); var r = try recorder()
        XCTAssertEqual(try step(p, r, off, true, frame(off, 0, 85)), .paused, "The cutout opens a charger pause")
        XCTAssertTrue(try step(p, r, lost, false, nil) == nil && p.recovering && r.chargerPaused, "A loss keeps the charger pause open")
        XCTAssertTrue(try step(p, r, back, true, frame(back, 0, 85)) == .waiting && r.isActive && r.chargerPaused, "Back and still off: the same pause waits")
        let deadline = off + Store.CHARGER_PAUSE_MAX_MS
        XCTAssertEqual(try step(p, r, deadline - 1000, true, frame(deadline - 1000, 0, 85)), .waiting, "The pause's original deadline still applies")
        XCTAssertEqual(try step(p, r, deadline, true, frame(deadline, 0, 85)), .ended, "…and ends it 30 minutes after the cutout")

        p = policy(); r = try recorder()
        XCTAssertTrue(try step(p, r, lost, false, nil) == nil && p.recovering, "A loss while charging starts recovery")
        XCTAssertTrue(try step(p, r, back, true, frame(back, 0, 85)) == .paused && !p.recovering && r.chargerPaused, "An off reading after the loss opens a pause")
        let resume = back + 5 * 60_000
        try r.resume(wall: 1_800_000_000_000 + resume, mono: resume)
        XCTAssertTrue(evaluate(p, resume, true, true, false, frame(resume, 1, 85)).record)
        XCTAssertTrue(try r.sample(frame(resume, 1, 85)) && !r.paused && r.isActive, "Charging again resumes the same recording")

        p = policy(); r = try recorder(); _ = try step(p, r, off, true, frame(off, 0, 85)); _ = try step(p, r, lost, false, nil)
        XCTAssertTrue(try step(p, r, lost + ChargeRecoveryPolicy.RECOVERY_TIMEOUT_MS, false, nil) == nil && !r.isActive, "Recovery timeout ends a charger-paused recording")
        p = policy(); r = try recorder(); _ = try step(p, r, off, true, frame(off, 0, 85)); _ = try step(p, r, lost, false, nil)
        XCTAssertEqual(evaluate(p, back, connected: true, ready: true, transport: "OTHER", frame: frame(back, 0, 85)).stop, .identityChanged, "Another scooter never continues")
        XCTAssertEqual(evaluate(p, back, disconnects: 8, connected: true, ready: true, transport: SERIAL, frame: frame(back, 0, 85)).stop, .stopped, "An explicit disconnect ends it")
        p = policy(); r = try recorder(); _ = try step(p, r, off, true, frame(off, 0, 85)); _ = try step(p, r, lost, false, nil)
        XCTAssertTrue(try step(p, r, back, true, frame(lost - 500, 0, 85)) == nil && p.recovering, "A stale pre-loss frame cannot continue the pause")
    }
}
