// The DEBUG hardware sweep against the simulated scooter: a full run restores everything, only listed controls are
// written (asserted on the outbound frames), a change with no readback is restored and reported, a failed restore
// stops the sweep and is reported first, a link drop stops it, list mode writes nothing, and lock runs only when asked
// for while parked and not charging. No radio.
#if DEBUG
import XCTest
@testable import VoltKit

final class HardwareSweepTests: XCTestCase {
    /// A connection stand-in: one session at a time to a simulated US UT5 MAX, reconnecting (a new session to the same
    /// scooter state) after a session ends, as ScooterConnection does, and pushing a motion report every second.
    final class Rig: HardwareSweepHost {
        let clock = ManualScheduler()
        private(set) var scooter: SimulatedScooter!
        private(set) var session: Session?
        /// Every frame written to any of this rig's scooters, in order.
        var written: [OutboundFrame] { retired + (scooter?.written ?? []) }
        private var retired: [OutboundFrame] = []
        var moving = false
        var reconnect = true
        var configure: (SimulatedScooter) -> Void = { _ in }
        /// Runs every 10 ms with the current scooter (to change its behaviour at a moment in the run).
        var watch: ((Rig) -> Void)?
        private(set) var sessions = 0

        init(notCharging: Bool = true, configure: @escaping (SimulatedScooter) -> Void = { _ in }) {
            self.configure = configure
            open(replies: nil, notCharging: notCharging)
            clock.advance(3_000)
            tick()
            pushes()
            clock.advance(1_100)
        }

        private func open(replies: [ReadCommand: [UInt8]]?, notCharging: Bool) {
            if let old = scooter { retired += old.written }
            let s = SimulatedScooter(owner: testOwner, style: .aes, serial: "N2538000US1234567", scheduler: clock)
            if let replies { s.replies = replies } else if notCharging { s.replies[.battery] = nil; s.replies[.batteryExtra] = nil }
            configure(s)
            let session = Session(owner: OwnerIdentity(hex: testOwner)!, expectedSerial: "N2538000US1234567", advertisedPid: "2538",
                                  link: s, scheduler: clock)
            s.session = session
            scooter = s
            self.session = session
            sessions += 1
            session.linkReady()
        }

        private func tick() {
            watch?(self)
            if let s = session, s.state.isTerminal, reconnect {
                let replies = scooter.replies
                session = nil
                clock.after(500) { [weak self] in self?.open(replies: replies, notCharging: false) }
            }
            clock.after(10) { [weak self] in self?.tick() }
        }

        private func pushes() {
            if let s = session, s.state == .ready { scooter.push(0x92, moving ? [0, 0, 1, 12, 0] : [0, 0, 0, 0, 0]) }
            clock.after(1_000) { [weak self] in self?.pushes() }
        }

        func dropLink() { session?.linkLost() }

        var sweepSession: Session? { session }
        var sweepNowMs: Int64 { clock.nowMs }
        func sweepAfter(_ delayMs: Int64, _ work: @escaping () -> Void) { clock.after(delayMs, work) }

        /// The changes that reached the scooters, in order.
        var changes: [MutationFrame] {
            written.compactMap { if case .change(let c) = $0.kind { return c } else { return nil } }
        }

        func run(_ options: HardwareSweep.Options, limitMs: Int64 = 600_000) -> HardwareSweepRunner {
            let runner = HardwareSweepRunner(host: self, options: options, appBuild: "test", utc: { "2026-12-02T17:00:00Z" })
            runner.start()
            var spent: Int64 = 0
            while !runner.finished && spent < limitMs { clock.advance(100); spent += 100 }
            XCTAssertTrue(runner.finished, "the sweep didn't finish")
            return runner
        }
    }

    // MARK: the include list

    func testTheIncludeListHoldsOnlyOrdinarySafeControls() {
        let forbidden: Set<String> = ["maximum_speed", "speed_limit", "drive_speed_limit", "start_speed", "dual_drive", "acceleration",
                                      "lock_expiry", "timed_charging", "charge_start", "clock_sync", "charge_limit", "low_power",
                                      "long_range_mode", "overspeed_control", "display_units", "pin", "proximity_key", "lock"]
        XCTAssertEqual(Set(HardwareSweep.includeKeys).count, HardwareSweep.include.count)
        for (key, why) in HardwareSweep.include {
            XCTAssertFalse(forbidden.contains(key), key)
            XCTAssertNil(HardwareSweep.neverWritten[key], key)
            XCTAssertFalse(why.isEmpty, key)
            let f = try! XCTUnwrap(ScooterCommands.feature(key), key)
            XCTAssertFalse(f.experimental, key)
            XCTAssertFalse(f.sensitive, key)
            XCTAssertTrue(f.type == .toggle || f.type == .choice, key)
            XCTAssertTrue(f.unit.isEmpty, "\(key) has a unit (\(f.unit)): a speed or a limit")
        }
    }

    func testOptionsParse() {
        XCTAssertNil(HardwareSweep.Options.parse(["Volt"]))
        XCTAssertNil(HardwareSweep.Options.parse(["Volt", "-VoltHardwareSweep"]))
        XCTAssertNil(HardwareSweep.Options.parse(["Volt", "-VoltHardwareSweep", "go"]))
        XCTAssertEqual(HardwareSweep.Options.parse(["Volt", "-VoltHardwareSweep", "list"]), .init(mode: .list))
        XCTAssertEqual(HardwareSweep.Options.parse(["Volt", "-VoltHardwareSweep", "run", "-VoltSweepLock"]), .init(mode: .run, lock: true))
    }

    // MARK: a full run

    func testAFullRunChangesAndRestoresEveryListedControl() {
        let rig = Rig()
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), report.verdict + "\n" + HardwareSweep.text(report))
        XCTAssertEqual(report.trouble, "")
        XCTAssertFalse(report.stopped)
        let planned = report.plan.steps.map(\.control)
        // Every listed control the simulated UT5 MAX offers is swept; lock isn't asked for.
        XCTAssertEqual(Set(planned), Set(HardwareSweep.includeKeys).subtracting(report.plan.skipped.map(\.control)))
        XCTAssertGreaterThanOrEqual(planned.count, 10, HardwareSweep.text(report))
        XCTAssertFalse(planned.contains("lock"))
        XCTAssertEqual(report.steps.map(\.control), planned)
        for step in report.steps {
            XCTAssertTrue(step.changeConfirmed, step.control)
            XCTAssertTrue(step.restored, step.control)
            XCTAssertEqual(step.restoreAttempts, 1, step.control)
            XCTAssertNotEqual(step.from, step.to, step.control)
        }
        XCTAssertFalse(report.settingsBefore.isEmpty)
        XCTAssertEqual(report.settingsAfter, report.settingsBefore)
        XCTAssertEqual(report.differences, [])
        // Two changes per step: there and back, nothing else.
        XCTAssertEqual(rig.changes.map(\.request.feature), report.steps.flatMap { [$0.control, $0.control] })
        XCTAssertEqual(rig.changes.map(\.request.value), report.steps.flatMap { [$0.to, $0.from] })
        XCTAssertEqual(rig.sessions, 1)
        // The report: no serial beyond its last 4, no owner key.
        XCTAssertEqual(report.serialLast4, "4567")
        let json = String(decoding: try! JSONEncoder().encode(report), as: UTF8.self)
        XCTAssertFalse(json.contains("N2538000US1234567"))
        XCTAssertFalse(json.contains(testOwner))
        XCTAssertFalse(HardwareSweep.text(report).contains("N2538000US"))
    }

    func testOnlyListedControlsAreWrittenAndNeverASpeedOrLimit() {
        let rig = Rig()
        let report = rig.run(.init(mode: .run, lock: false)).report
        XCTAssertFalse(rig.changes.isEmpty)
        let speedOrLimit: Set<Int> = [0x6a, 0x6b, 0x6e, 0x6f, 0x58, 0x55, 0x51, 0x61, 0x63, 0x50]
        for frame in rig.written {
            switch frame.kind {
            case .read, .ownerCheck, .challengeReply: continue
            case .change(let change):
                XCTAssertTrue(HardwareSweep.includeKeys.contains(change.request.feature), change.request.feature)
                XCTAssertFalse(speedOrLimit.contains(change.cmd), "opcode \(change.cmd) written")
                XCTAssertEqual(frame.bytes, change.bytes)
                XCTAssertTrue(MutationGate.mayTransmit(frame.bytes, change.bytes))
            }
        }
        // Everything else the model has is read and reported as skipped, with a reason.
        for key in ["maximum_speed", "speed_limit", "start_speed", "lock_expiry", "charge_limit", "timed_charging"] {
            if report.settingsBefore[key] != nil {
                XCTAssertTrue(report.plan.skipped.contains { $0.control == key && !$0.reason.isEmpty }, key)
            }
        }
    }

    // MARK: trouble

    func testAChangeWithNoReadbackIsRestoredAndReportedNotConfirmed() {
        // The scooter applies the first change but stops answering status reads, so it is never read back.
        var hushed = false
        let rig = Rig()
        rig.watch = { r in
            if !hushed && !r.changes.isEmpty { hushed = true; r.scooter.readDelayMs[.vehicle] = 60_000 }
        }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertEqual(report.steps.count, 1, HardwareSweep.text(report))
        let step = report.steps[0]
        XCTAssertFalse(step.changeConfirmed)
        XCTAssertTrue(step.changeNote.contains("Not confirmed"), step.changeNote)
        XCTAssertTrue(step.restored, HardwareSweep.text(report))
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(report.trouble.contains("wasn't confirmed"), report.trouble)
        XCTAssertEqual(report.settingsAfter, report.settingsBefore)
        XCTAssertGreaterThan(rig.sessions, 1, "the restore came after a reconnect")
        // It was applied, so the restore was written: there and back.
        XCTAssertEqual(rig.changes.map(\.request.value), [step.to, step.from])
        XCTAssertTrue(report.verdict.hasPrefix("STOPPED"), report.verdict)
    }

    func testAFailedRestoreStopsTheSweepAndIsReportedFirst() {
        // The first change applies; after that the scooter acknowledges writes but keeps its value.
        let rig = Rig()
        rig.watch = { r in if !r.changes.isEmpty { r.scooter.appliesChanges = false } }
        let runner = rig.run(.init(mode: .run))
        let report = runner.report
        XCTAssertEqual(report.steps.count, 1)
        let step = report.steps[0]
        XCTAssertTrue(step.changeConfirmed)
        XCTAssertFalse(step.restored)
        XCTAssertEqual(step.restoreAttempts, HardwareSweep.restoreAttempts)
        XCTAssertEqual(step.lastReported, step.to)
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(report.trouble.contains(step.control) && report.trouble.contains(step.fromLabel) && report.trouble.contains(step.toLabel),
                      report.trouble)
        XCTAssertTrue(report.verdict.hasPrefix("FAIL"), report.verdict)
        XCTAssertTrue(HardwareSweep.text(report).hasPrefix("!! " + report.trouble))
        XCTAssertTrue(report.differences.contains { $0.control == step.control && $0.swept })
        // One change and three restore attempts; no later step ran.
        XCTAssertEqual(rig.changes.map(\.request.feature), Array(repeating: step.control, count: 1 + HardwareSweep.restoreAttempts))
        XCTAssertEqual(rig.changes.dropFirst().map(\.request.value), Array(repeating: step.from, count: HardwareSweep.restoreAttempts))
    }

    func testALinkDropMidStepStopsTheSweep() {
        var dropped = false
        let rig = Rig()
        rig.watch = { r in if !dropped && !r.changes.isEmpty { dropped = true; r.dropLink() } }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertEqual(report.steps.count, 1, HardwareSweep.text(report))
        XCTAssertTrue(report.steps[0].changeNote.contains("link dropped"), report.steps[0].changeNote)
        XCTAssertTrue(report.steps[0].restored)
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(report.trouble.contains("link dropped"), report.trouble)
        XCTAssertEqual(report.settingsAfter, report.settingsBefore)
        XCTAssertLessThanOrEqual(Set(rig.changes.map(\.request.feature)).count, 1)
    }

    func testMotionMidStepStopsTheSweepAfterRestoring() {
        var started = false
        let rig = Rig()
        rig.watch = { r in if !started && !r.changes.isEmpty { started = true; r.moving = true } }
        // The scooter stops again a little later, so the restore can go through the gate.
        rig.clock.after(30_000) { rig.moving = false }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.stopped, HardwareSweep.text(report))
        XCTAssertLessThanOrEqual(report.steps.count, 1)
        XCTAssertTrue(report.trouble.lowercased().contains("moving"), report.trouble)
        XCTAssertEqual(Set(rig.changes.map(\.request.feature)).count, 1)
    }

    func testAMovingScooterIsNeverSwept() {
        let rig = Rig()
        rig.moving = true
        rig.clock.advance(1_000)
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "lock" && $0.reason.contains("moving") }, HardwareSweep.text(report))
    }

    // MARK: list mode

    func testListModeSendsNoWrite() {
        let rig = Rig()
        let report = rig.run(.init(mode: .list, lock: true)).report
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertTrue(rig.written.allSatisfy { if case .change = $0.kind { return false } else { return true } })
        XCTAssertFalse(report.plan.steps.isEmpty)
        XCTAssertTrue(report.steps.isEmpty)
        XCTAssertTrue(report.verdict.hasPrefix("LIST"), report.verdict)
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "maximum_speed" })
        let text = HardwareSweep.text(report)
        XCTAssertTrue(text.contains("nothing was changed"), text)
    }

    // MARK: lock

    func testLockIsSkippedWithoutItsArgument() {
        let rig = Rig()
        let report = rig.run(.init(mode: .run, lock: false)).report
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "lock" && $0.reason.contains("-VoltSweepLock") })
        XCTAssertFalse(rig.changes.contains { $0.request.feature == "lock" })
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), report.verdict)
    }

    func testLockIsSkippedWhileCharging() {
        let rig = Rig(notCharging: false) // the simulator's battery reply shows a charging current
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "lock" && $0.reason.contains("charging") }, HardwareSweep.text(report))
        XCTAssertFalse(rig.changes.contains { $0.request.feature == "lock" })
    }

    func testLockRunsWhenAskedForParkedAndNotCharging() {
        let rig = Rig()
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), HardwareSweep.text(report))
        let lock = try! XCTUnwrap(report.steps.first { $0.control == "lock" })
        XCTAssertEqual(lock.from, 1) // the simulator starts locked
        XCTAssertTrue(lock.changeConfirmed)
        XCTAssertTrue(lock.restored)
        XCTAssertEqual(report.settingsAfter["lock"], 1)
        XCTAssertEqual(rig.changes.filter { $0.request.feature == "lock" }.map(\.request.value), [0, 1])
    }
}
#endif
