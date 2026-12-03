// The DEBUG hardware sweep against the simulated scooter. Covered:
// - a full run restores everything;
// - only listed controls are written (asserted on the outbound frames);
// - a change with no readback is restored and reported;
// - a failed restore stops the sweep and is reported first;
// - a link drop stops it, and the lock is never re-sent after one;
// - a parked report is needed before every step;
// - a restore waits for the gate (an unlock goes through while moving);
// - the trail on disk, and refusing after an unfinished step;
// - a missing after-snapshot is a failure;
// - list mode writes nothing;
// - lock runs only when asked for, with fresh parked, not-charging and lock reports;
// - #698 follow-ups: a trail survives forget and re-add; one charging window; an unrestored lock stays first after two
//   drops; a hand-changed lock is labelled from the first snapshot; a full first status, and settings with no original
//   listed; readingsAfter holds only re-read values.
// No radio.
#if DEBUG
import XCTest
@testable import VoltKit

final class HardwareSweepTests: XCTestCase {
    enum Battery { case absent, charging, idle }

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
        /// Motion reports on (the scooter pushes 0x92 every second).
        var pushing = true
        var reconnect = true
        var configure: (SimulatedScooter) -> Void
        /// Runs every 10 ms with the rig (to change the scooter's behaviour at a moment in the run).
        var watch: ((Rig) -> Void)?
        private(set) var sessions = 0
        let trail = MemoryHardwareSweepTrail()
        static let me = HardwareSweep.ScooterRef(id: "scooter-A", name: "Commuter")
        /// This rig's scooter's trail entry, if any.
        var entry: HardwareSweep.TrailEntry? { trail.entries.first { $0.scooterID == Rig.me.id } }
        private(set) var runner: HardwareSweepRunner?
        /// The scooter the sweep is told it runs on (Rig.me unless a test changes it).
        var ref = Rig.me

        init(battery: Battery = .absent, configure: @escaping (SimulatedScooter) -> Void = { _ in }) {
            self.configure = configure
            open(replies: nil, battery: battery)
            clock.advance(3_000)
            tick()
            pushes()
            clock.advance(1_100)
        }

        private func open(replies: [ReadCommand: [UInt8]]?, battery: Battery) {
            if let old = scooter { retired += old.written }
            let s = SimulatedScooter(owner: testOwner, style: .aes, serial: "N2538000US1234567", scheduler: clock)
            if let replies { s.replies = replies } else {
                switch battery {
                case .absent: s.replies[.battery] = nil; s.replies[.batteryExtra] = nil
                case .charging: break // the simulator's battery reply shows a charging current
                case .idle:
                    // No current and a charging state of 0: fresh reports that it isn't charging.
                    for i in 7..<11 { s.replies[.battery]![i] = 0 }
                    s.replies[.battery]![13] = 0
                }
                configure(s)
            }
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
                clock.after(500) { [weak self] in self?.open(replies: replies, battery: .absent) }
            }
            clock.after(10) { [weak self] in self?.tick() }
        }

        private func pushes() {
            if pushing, let s = session, s.state == .ready { scooter.push(0x92, moving ? [0, 0, 1, 12, 0] : [0, 0, 0, 0, 0]) }
            clock.after(1_000) { [weak self] in self?.pushes() }
        }

        func dropLink() { session?.linkLost() }

        /// The scooter starts moving now (a riding report at once, then every second).
        func startMoving() {
            moving = true
            if let s = session, s.state == .ready { scooter.push(0x92, [0, 0, 1, 12, 0]) }
        }

        var sweepSession: Session? { session }
        var sweepNowMs: Int64 { clock.nowMs }
        func sweepAfter(_ delayMs: Int64, _ work: @escaping () -> Void) { clock.after(delayMs, work) }

        /// The changes that reached the scooters, in order.
        var changes: [MutationFrame] {
            written.compactMap { if case .change(let c) = $0.kind { return c } else { return nil } }
        }

        func run(_ options: HardwareSweep.Options, limitMs: Int64 = 900_000) -> HardwareSweepRunner {
            let runner = HardwareSweepRunner(host: self, options: options, trail: trail, scooter: ref, appBuild: "test",
                                             utc: { "2026-12-02T17:00:00Z" })
            self.runner = runner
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
            // Each reason starts with the control's name as Volt shows it.
            XCTAssertTrue(why.hasPrefix(ScooterCommands.feature(key)!.label), "\(key): \(why)")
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
        XCTAssertEqual(HardwareSweep.Options.parse(["Volt", "-VoltHardwareSweep", "run", "-VoltSweepAcknowledgeUnfinished"]),
                       .init(mode: .run, acknowledgeUnfinished: true))
    }

    // MARK: a full run

    func testAFullRunChangesAndRestoresEveryListedControl() {
        let rig = Rig()
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), report.verdict + "\n" + HardwareSweep.text(report))
        XCTAssertEqual(report.trouble, "")
        XCTAssertFalse(report.stopped)
        let planned = report.plan.steps.map(\.control)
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
        XCTAssertNotNil(report.settingsBefore[HardwareSweep.chargeStartReading], "the charging start time is compared too")
        XCTAssertEqual(report.settingsAfter, report.settingsBefore)
        XCTAssertFalse(report.afterMissing)
        XCTAssertEqual(report.differences, [])
        XCTAssertEqual(rig.changes.map(\.request.feature), report.steps.flatMap { [$0.control, $0.control] })
        XCTAssertEqual(rig.changes.map(\.request.value), report.steps.flatMap { [$0.to, $0.from] })
        XCTAssertEqual(rig.sessions, 1)
        XCTAssertNil(rig.entry)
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
            case .pinRead: XCTFail("the sweep never reads the PIN")
            case .change(let change):
                XCTAssertTrue(HardwareSweep.includeKeys.contains(change.request.feature), change.request.feature)
                XCTAssertFalse(speedOrLimit.contains(change.cmd), "opcode \(change.cmd) written")
                XCTAssertEqual(frame.bytes, change.bytes)
                XCTAssertTrue(MutationGate.mayTransmit(frame.bytes, change.bytes))
            }
        }
        for key in ["maximum_speed", "speed_limit", "start_speed", "lock_expiry", "charge_limit", "timed_charging"] {
            if report.settingsBefore[key] != nil {
                XCTAssertTrue(report.plan.skipped.contains { $0.control == key && !$0.reason.isEmpty }, key)
            }
        }
    }

    // MARK: F03, the trail on disk

    func testTheTrailIsWrittenBeforeEachChangeAndClearedAfterItsRestore() {
        let rig = Rig()
        var changesAtSave: [Int] = []
        rig.trail.onSave = { _ in changesAtSave.append(rig.changes.count) }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), report.verdict)
        XCTAssertEqual(rig.trail.events, report.steps.flatMap { ["save \($0.control)", "clear"] })
        // Each save came before its change was sent: none of that step's changes had reached the scooter.
        XCTAssertEqual(changesAtSave, report.steps.indices.map { $0 * 2 })
        XCTAssertNil(rig.entry)
    }

    func testAFailedRestoreLeavesTheTrail() {
        let rig = Rig()
        rig.watch = { r in if !r.changes.isEmpty { r.scooter.appliesChanges = false } }
        let report = rig.run(.init(mode: .run)).report
        let step = report.steps[0]
        XCTAssertFalse(step.restored)
        XCTAssertEqual(rig.entry?.control, step.control)
        XCTAssertEqual(rig.entry?.original, step.from)
    }

    func testAnUnfinishedStepIsShownFirstAndARunRefusesUntilAcknowledged() throws {
        let entry = HardwareSweep.TrailEntry(scooterID: Rig.me.id, scooterName: Rig.me.name, serialLast4: "4567", control: "cruise_control",
                                             original: 0, originalLabel: "Off", target: 1, targetLabel: "On",
                                             startedUTC: "2026-12-02T16:00:00Z")
        // Run without the argument: refused, nothing written, shown first.
        let rig = Rig()
        rig.trail.entries = [entry]
        let refused = rig.run(.init(mode: .run)).report
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertEqual(refused.unfinished, entry)
        XCTAssertEqual(refused.unfinishedNow, 0)
        XCTAssertTrue(refused.trouble.contains("cruise_control") && refused.trouble.contains(HardwareSweep.Options.acknowledgeArgument),
                      refused.trouble)
        XCTAssertTrue(refused.verdict.hasPrefix("REFUSED"), refused.verdict)
        XCTAssertTrue(HardwareSweep.text(refused).hasPrefix("!! Sweep stopped: An earlier sweep left cruise_control unfinished on Commuter (serial ending 4567)"),
                      HardwareSweep.text(refused))
        XCTAssertEqual(rig.entry, entry, "the trail stays until acknowledged")

        // List shows it first too, and still sends nothing.
        let lister = Rig()
        lister.trail.entries = [entry]
        let listed = lister.run(.init(mode: .list)).report
        XCTAssertTrue(lister.changes.isEmpty)
        XCTAssertTrue(HardwareSweep.text(listed).hasPrefix("!! An earlier sweep left cruise_control unfinished on Commuter"), HardwareSweep.text(listed))
        XCTAssertFalse(listed.plan.steps.isEmpty)
        XCTAssertEqual(lister.entry, entry)

        // Acknowledged: it runs, and the earlier entry is cleared.
        let runner = Rig()
        runner.trail.entries = [entry]
        let ran = runner.run(.init(mode: .run, acknowledgeUnfinished: true)).report
        XCTAssertTrue(ran.unfinishedAcknowledged)
        XCTAssertFalse(runner.changes.isEmpty)
        XCTAssertNil(runner.entry)
        XCTAssertEqual(ran.settingsAfter, ran.settingsBefore)
    }

    func testTheFileTrailRoundTripsPerScooter() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-trail-\(UUID().uuidString).json")
        let trail = FileHardwareSweepTrail(url: url)
        let a = HardwareSweep.ScooterRef(id: "A", name: "Commuter"), b = HardwareSweep.ScooterRef(id: "B", name: "Spare")
        XCTAssertEqual(trail.load(), [])
        let ea = HardwareSweep.TrailEntry(scooterID: "A", scooterName: "Commuter", serialLast4: "0001", control: "headlight", original: 1,
                                          originalLabel: "On", target: 0, targetLabel: "Off", startedUTC: "x")
        let eb = HardwareSweep.TrailEntry(scooterID: "B", scooterName: "Spare", control: "turn_sound", original: 0, originalLabel: "Off",
                                          target: 1, targetLabel: "On", startedUTC: "y")
        try trail.save(ea)
        try trail.save(eb)
        XCTAssertEqual(trail.load(), [ea, eb])
        try trail.clear(a)
        XCTAssertEqual(trail.load(), [eb], "clearing one scooter keeps the other's")
        try trail.clear(b)
        XCTAssertEqual(trail.load(), [])
        try Data("garbage".utf8).write(to: url)
        XCTAssertEqual(trail.load().first?.belongs(to: a), true, "an unreadable trail is an unfinished step on any scooter")
        XCTAssertEqual(trail.load().first?.belongs(to: b), true)
        try trail.clear(a)
        XCTAssertEqual(trail.load(), [])
    }

    func testAnotherScootersTrailIsShownButBlocksNothing() {
        let other = HardwareSweep.TrailEntry(scooterID: "scooter-B", scooterName: "Spare", serialLast4: "9999", control: "headlight",
                                             original: 1, originalLabel: "On", target: 0, targetLabel: "Off", startedUTC: "2026-12-02T16:00:00Z")
        let rig = Rig()
        rig.trail.entries = [other]
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), report.verdict)
        XCTAssertNil(report.unfinished)
        XCTAssertEqual(report.otherUnfinished, [other])
        XCTAssertTrue(HardwareSweep.text(report).contains("Another scooter's unfinished step on Spare (serial ending 9999)"))
        XCTAssertEqual(rig.trail.entries, [other], "only this scooter's trail is written and cleared")
        // Acknowledging on this scooter doesn't clear the other's either.
        let again = Rig()
        again.trail.entries = [other]
        _ = again.run(.init(mode: .run, acknowledgeUnfinished: true))
        XCTAssertEqual(again.trail.entries, [other])
    }

    // MARK: trouble

    func testAChangeWithNoReadbackIsRestoredAndReportedNotConfirmed() {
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
        XCTAssertEqual(rig.changes.map(\.request.value), [step.to, step.from])
        XCTAssertTrue(report.verdict.hasPrefix("STOPPED"), report.verdict)
        XCTAssertNil(rig.entry)
    }

    func testAFailedRestoreStopsTheSweepAndIsReportedFirst() {
        let rig = Rig()
        rig.watch = { r in if !r.changes.isEmpty { r.scooter.appliesChanges = false } }
        let report = rig.run(.init(mode: .run)).report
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
        XCTAssertTrue(HardwareSweep.text(report).hasPrefix("!! " + report.trouble.split(separator: "\n")[0]))
        XCTAssertTrue(report.trouble.hasPrefix("Cruise control (\(step.control)) may be left changed: it was \(step.fromLabel)"), report.trouble)
        XCTAssertTrue(report.differences.contains { $0.control == step.control && $0.swept })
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

    func testADropBetweenStepsThatReconnectsStopsTheSweep() {
        var dropped = false
        let rig = Rig()
        rig.watch = { r in
            if !dropped, let runner = r.runner, runner.report.steps.count == 1 { dropped = true; r.dropLink() }
        }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.stopped, HardwareSweep.text(report))
        XCTAssertEqual(report.steps.count, 1)
        XCTAssertTrue(report.trouble.contains("connection changed"), report.trouble)
        XCTAssertEqual(rig.changes.count, 2)
        XCTAssertEqual(report.settingsAfter, report.settingsBefore)
    }

    // MARK: F08, no claim without a check

    func testAMissingAfterSnapshotIsAFailureAndClaimsNothing() {
        var dropped = false
        let rig = Rig()
        rig.reconnect = false
        rig.watch = { r in if !dropped && !r.changes.isEmpty { dropped = true; r.dropLink() } }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.afterMissing)
        XCTAssertTrue(report.verdict.hasPrefix("FAIL"), report.verdict)
        let text = HardwareSweep.text(report)
        XCTAssertFalse(text.contains("every setting equals its original"), text)
        XCTAssertTrue(text.contains("after-snapshot is MISSING"), text)
    }

    // MARK: F09, parked before every step

    func testNoMotionReportMeansNoChange() {
        let rig = Rig()
        rig.pushing = false
        rig.clock.advance(Session.motionFreshMs + 1_000)
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(report.trouble.contains("No fresh parked motion report"), report.trouble)
    }

    func testAStaleMotionReportBeforeAStepStopsTheSweep() {
        let rig = Rig()
        rig.watch = { r in if r.changes.count >= 2 { r.pushing = false } }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.stopped, HardwareSweep.text(report))
        // The last report stays fresh for Session.motionFreshMs; after that no further step starts.
        XCTAssertLessThan(report.steps.count, report.plan.steps.count)
        XCTAssertTrue(report.steps.allSatisfy(\.restored))
        XCTAssertEqual(rig.changes.count, 2 * report.steps.count)
        XCTAssertTrue(report.trouble.contains("No fresh parked motion report before"), report.trouble)
        XCTAssertEqual(report.settingsAfter, report.settingsBefore)
    }

    // MARK: F11 and F12, a stubborn restore

    func testMotionMidStepWaitsToRestoreThenStops() {
        var started = false
        let rig = Rig()
        rig.watch = { r in if !started && !r.changes.isEmpty { started = true; r.startMoving() } }
        // The scooter is parked again 10 s later: the restore waits for the gate, then goes through.
        rig.clock.after(14_000) { rig.moving = false }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertEqual(report.steps.count, 1, HardwareSweep.text(report))
        XCTAssertTrue(report.steps[0].restored, HardwareSweep.text(report))
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(report.trouble.lowercased().contains("moved"), report.trouble)
        XCTAssertEqual(report.settingsAfter, report.settingsBefore)
        XCTAssertEqual(rig.changes.count, 2)
        XCTAssertNil(rig.entry)
    }

    func testARestoreAttemptsAreSpacedWhileStillMoving() {
        var started = false
        let rig = Rig()
        rig.watch = { r in if !started && !r.changes.isEmpty { started = true; r.startMoving() } }
        let report = rig.run(.init(mode: .run)).report
        let step = report.steps[0]
        XCTAssertFalse(step.restored)
        XCTAssertEqual(step.restoreAttempts, HardwareSweep.restoreAttempts)
        XCTAssertGreaterThanOrEqual(step.restoreMs, Int64(HardwareSweep.restoreAttempts) * HardwareSweep.restoreWaitMs,
                                    "each attempt waited for the scooter to be parked")
        XCTAssertEqual(rig.changes.count, 1, "nothing was sent while the gate refused")
        XCTAssertTrue(report.verdict.hasPrefix("FAIL"), report.verdict)
    }

    func testARestoreToUnlockedGoesThroughWhileMoving() {
        let rig = Rig(battery: .idle) { s in s.replies[.vehicle]![3] = 0 } // unlocked
        var started = false
        rig.watch = { r in if !started && r.changes.contains(where: { $0.request.feature == "lock" }) { started = true; r.startMoving() } }
        let report = rig.run(.init(mode: .run, lock: true)).report
        let lock = try! XCTUnwrap(report.steps.first { $0.control == "lock" }, HardwareSweep.text(report))
        XCTAssertEqual(lock.from, 0)
        XCTAssertTrue(lock.restored, HardwareSweep.text(report))
        XCTAssertEqual(report.settingsAfter["lock"], 0)
        XCTAssertEqual(rig.changes.filter { $0.request.feature == "lock" }.map(\.request.value), [1, 0])
    }

    func testAMovingScooterIsNeverSwept() {
        let rig = Rig()
        rig.moving = true
        rig.clock.advance(1_000)
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(rig.changes.isEmpty)
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "lock" && !$0.reason.isEmpty }, HardwareSweep.text(report))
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
        XCTAssertTrue(rig.trail.events.isEmpty)
        let text = HardwareSweep.text(report)
        XCTAssertTrue(text.contains("nothing was changed"), text)
    }

    // MARK: lock (F07, F10)

    func testLockIsSkippedWithoutItsArgument() {
        let rig = Rig(battery: .idle)
        let report = rig.run(.init(mode: .run, lock: false)).report
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "lock" && $0.reason.contains("-VoltSweepLock") })
        XCTAssertFalse(rig.changes.contains { $0.request.feature == "lock" })
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), report.verdict)
    }

    func testLockIsSkippedWhileCharging() {
        let rig = Rig(battery: .charging)
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "lock" && $0.reason.contains("charging") }, HardwareSweep.text(report))
        XCTAssertFalse(rig.changes.contains { $0.request.feature == "lock" })
    }

    func testLockFailsClosedWithoutAFreshNotChargingReport() {
        let rig = Rig(battery: .absent)
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(report.plan.skipped.contains { $0.control == "lock" && $0.reason == "No fresh report that the scooter isn't charging." },
                      HardwareSweep.text(report))
        XCTAssertFalse(rig.changes.contains { $0.request.feature == "lock" })
    }

    func testLockRunsWhenAskedForParkedAndNotCharging() {
        let rig = Rig(battery: .idle)
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), HardwareSweep.text(report))
        let lock = try! XCTUnwrap(report.steps.first { $0.control == "lock" })
        XCTAssertEqual(lock.from, 1) // the simulator starts locked
        XCTAssertTrue(lock.changeConfirmed)
        XCTAssertTrue(lock.restored)
        XCTAssertEqual(report.settingsAfter["lock"], 1)
        XCTAssertEqual(rig.changes.filter { $0.request.feature == "lock" }.map(\.request.value), [0, 1])
    }

    func testTheLockIsNeverResentAfterALinkDrop() {
        var dropped = false
        let rig = Rig(battery: .idle)
        rig.watch = { r in
            if !dropped && r.changes.contains(where: { $0.request.feature == "lock" }) { dropped = true; r.dropLink() }
        }
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertEqual(rig.changes.filter { $0.request.feature == "lock" }.count, 1, "the lock wasn't re-sent on the new connection")
        XCTAssertGreaterThan(rig.sessions, 1)
        let lock = try! XCTUnwrap(report.steps.first { $0.control == "lock" }, HardwareSweep.text(report))
        XCTAssertFalse(lock.restored)
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(report.trouble.hasPrefix("Electronic lock (lock) may be left changed: it was Locked before the sweep, and it now reads Unlocked"),
                      report.trouble)
        XCTAssertTrue(report.trouble.contains("doesn't re-send the lock"), report.trouble)
        XCTAssertTrue(HardwareSweep.text(report).hasPrefix("!! Electronic lock (lock) may be left changed"))
        XCTAssertEqual(rig.entry?.control, "lock", "the trail stays for the next run")
        XCTAssertTrue(report.verdict.hasPrefix("FAIL"), report.verdict)
    }

    // MARK: round 2: the first lines always name what's left changed

    private func firstLine(_ r: HardwareSweep.Report) -> String { String(r.trouble.split(separator: "\n").first ?? "") }

    func testAnAcknowledgedTrailThenAFailedRestoreNamesTheControlFirst() {
        let earlier = HardwareSweep.TrailEntry(scooterID: Rig.me.id, scooterName: Rig.me.name, control: "turn_sound", original: 0,
                                               originalLabel: "Off", target: 1, targetLabel: "On", startedUTC: "2026-12-02T16:00:00Z")
        let rig = Rig()
        rig.trail.entries = [earlier]
        rig.watch = { r in if !r.changes.isEmpty { r.scooter.appliesChanges = false } }
        let report = rig.run(.init(mode: .run, acknowledgeUnfinished: true)).report
        let lines = report.trouble.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "Cruise control (cruise_control) may be left changed: it was Off before the sweep, and it now reads On. "
                       + "Set it back by hand.", report.trouble)
        XCTAssertTrue(lines.last?.hasPrefix("An earlier sweep left turn_sound unfinished") == true, report.trouble)
        XCTAssertEqual(report.leftChanged.map(\.control), ["cruise_control"])
        XCTAssertEqual(report.leftChanged.first?.now, 1)
        XCTAssertTrue(report.verdict.hasPrefix("FAIL"), report.verdict)
        XCTAssertTrue(HardwareSweep.text(report).hasPrefix("!! Cruise control (cruise_control) may be left changed"))
    }

    func testMotionThenAFailedRestoreNamesTheControlFirst() {
        var started = false
        let rig = Rig()
        rig.watch = { r in
            if !r.changes.isEmpty { r.scooter.appliesChanges = false }
            if !started && !r.changes.isEmpty { started = true; r.startMoving() }
        }
        rig.clock.after(14_000) { rig.moving = false }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertFalse(report.steps[0].restored, HardwareSweep.text(report))
        XCTAssertTrue(firstLine(report).hasPrefix("Cruise control (cruise_control) may be left changed: it was Off before the sweep"),
                      report.trouble)
        XCTAssertTrue(report.trouble.contains("\nSweep stopped: "), report.trouble)
        XCTAssertTrue(report.verdict.hasPrefix("FAIL"), report.verdict)
    }

    func testAStopReasonAndACompareChangeNameTheControlFirst() {
        // Motion mid-step: restored, then the sweep stops; then the scooter's first control reads changed again.
        var started = false, tampered = false
        let rig = Rig()
        rig.watch = { r in
            if !started && !r.changes.isEmpty { started = true; r.startMoving() }
            if !tampered, let runner = r.runner, runner.report.steps.count == 1, runner.report.steps[0].restored {
                tampered = true
                r.scooter.replies[.vehicle]![4] = 1 // cruise control (payload offset 3) reads On
            }
        }
        rig.clock.after(14_000) { rig.moving = false }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.steps[0].restored)
        XCTAssertTrue(report.stopped)
        XCTAssertTrue(report.differences.contains { $0.control == "cruise_control" && $0.swept }, HardwareSweep.text(report))
        XCTAssertEqual(firstLine(report), "Cruise control (cruise_control) may be left changed: it was Off before the sweep, and it now reads On. "
                       + "Set it back by hand.")
        XCTAssertTrue(report.trouble.contains("\nSweep stopped: The scooter moved"), report.trouble)
        XCTAssertTrue(report.verdict.hasPrefix("FAIL"), report.verdict)
    }

    func testAFieldNotReReadAfterTheLastStepIsListedNotEqual() {
        var shortened = false
        let rig = Rig()
        rig.watch = { r in
            if !shortened, let runner = r.runner, !runner.report.plan.steps.isEmpty, runner.report.steps.count == runner.report.plan.steps.count {
                shortened = true
                // Later status reads stop short of the charging start and charge limit fields.
                r.scooter.replies[.vehicle] = Array(r.scooter.replies[.vehicle]![0..<26])
            }
        }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(report.notReread.contains(HardwareSweep.chargeStartReading), "\(report.notReread)")
        XCTAssertNil(report.settingsAfter[HardwareSweep.chargeStartReading])
        XCTAssertTrue(report.verdict.hasPrefix("CHECK"), report.verdict)
        XCTAssertTrue(report.verdict.contains("\(report.notReread.count) setting(s) not re-read"), report.verdict)
        let text = HardwareSweep.text(report)
        XCTAssertFalse(text.contains("every setting equals its original"), text)
        XCTAssertTrue(text.contains("Not re-read after the last step (not compared): "), text)
    }

    // MARK: #698 follow-ups

    private static let salt: [UInt8] = Array(0..<16)
    private func tag(_ text: String) throws -> String { HardwareSweep.addressTag(try XCTUnwrap(HardwareAddress(text: text)), salt: Self.salt) }

    func testAnAddressTagIsTheSameInEitherByteOrderAndHidesTheAddress() throws {
        let a = try XCTUnwrap(HardwareAddress(text: "AA:BB:CC:DD:EE:01"))
        XCTAssertEqual(try tag("AA:BB:CC:DD:EE:01"), try tag("01:EE:DD:CC:BB:AA"))
        XCTAssertNotEqual(try tag("AA:BB:CC:DD:EE:01"), try tag("AA:BB:CC:DD:EE:02"))
        XCTAssertEqual(try tag("AA:BB:CC:DD:EE:01").count, 8)
        XCTAssertFalse(try tag("AA:BB:CC:DD:EE:01").lowercased().contains("ddee"), "no run of the address in the tag")
        // #726 F04: salted per install, so a known address (or prefix) can't be searched for without this phone's salt.
        XCTAssertNotEqual(HardwareSweep.addressTag(a, salt: Self.salt), HardwareSweep.addressTag(a, salt: Array(repeating: 7, count: 16)))
        XCTAssertNotEqual(HardwareSweep.addressTag(a, salt: Self.salt), HardwareSweep.addressTag(a, salt: []))
    }

    func testTheAddressSaltIsMadeOnceAtRandomAndKept() throws {
        let suite = "sweep-salt-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = HardwareSweep.addressSalt(defaults)
        XCTAssertEqual(first.count, 16)
        XCTAssertEqual(HardwareSweep.addressSalt(defaults), first, "kept")
        let otherSuite = "sweep-salt-\(UUID().uuidString)"
        let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer { other.removePersistentDomain(forName: otherSuite) }
        XCTAssertNotEqual(HardwareSweep.addressSalt(other), first, "another install draws its own")
    }

    /// Item 1: forgotten and added again (a new saved id), the scooter's earlier trail is still its own: by the serial's
    /// last 4 the session reads, or by the address tag before connecting. A different address rules a match out.
    func testATrailSurvivesForgetAndReAdd() throws {
        let old = HardwareSweep.TrailEntry(scooterID: "scooter-OLD", scooterName: "Commuter", serialLast4: "4567", control: "cruise_control",
                                           original: 0, originalLabel: "Off", target: 1, targetLabel: "On", startedUTC: "2026-12-02T16:00:00Z")
        // By serial: the new saved scooter knows no serial yet; the session's (N2538000US1234567) matches.
        let bySerial = Rig()
        bySerial.trail.entries = [old]
        let refused = bySerial.run(.init(mode: .run)).report
        XCTAssertTrue(bySerial.changes.isEmpty, "nothing is changed while an earlier step is unacknowledged")
        XCTAssertEqual(refused.unfinished, old)
        XCTAssertEqual(refused.otherUnfinished, [])
        XCTAssertTrue(refused.verdict.hasPrefix("REFUSED"), refused.verdict)
        XCTAssertEqual(bySerial.trail.entries, [old])

        // Acknowledged: the run goes ahead and its own entries are cleared after each restore. #726 F05: a serial-only
        // match (four characters another scooter may share) is never cleared: the next run asks again.
        let acked = Rig()
        acked.trail.entries = [old]
        let ran = acked.run(.init(mode: .run, acknowledgeUnfinished: true)).report
        XCTAssertTrue(ran.verdict.hasPrefix("PASS"), HardwareSweep.text(ran))
        // #732 F08: the serial-only entry the owner was shown and acknowledged goes with the acknowledgement (before, it
        // stayed for good and every later run stopped on it).
        XCTAssertEqual(acked.trail.entries, [])
        XCTAssertNil(acked.run(.init(mode: .run)).report.unfinished, "acknowledged once, not asked again")

        // By address tag, before connecting (the entry's serial ending differs: the tag decides).
        let address = try XCTUnwrap(HardwareAddress(text: "AA:BB:CC:DD:EE:01"))
        let tag = HardwareSweep.addressTag(address, salt: Self.salt)
        var tagged = old
        tagged.serialLast4 = "0000"
        tagged.addressTag = tag
        let byTag = Rig()
        byTag.ref = HardwareSweep.ScooterRef(id: "scooter-NEW", name: "Commuter", addressTag: tag)
        byTag.trail.entries = [tagged]
        XCTAssertEqual(byTag.run(.init(mode: .run)).report.unfinished, tagged)
        XCTAssertTrue(byTag.changes.isEmpty)
        // A tag match is sure: acknowledged, it is cleared.
        let byTagAcked = Rig()
        byTagAcked.ref = byTag.ref
        byTagAcked.trail.entries = [tagged]
        _ = byTagAcked.run(.init(mode: .run, acknowledgeUnfinished: true))
        XCTAssertEqual(byTagAcked.trail.entries, [])

        // A different address rules it out, even with the same serial ending: shown, never blocking.
        var elsewhere = old
        elsewhere.addressTag = try self.tag("AA:BB:CC:DD:EE:02")
        let other = Rig()
        other.ref = HardwareSweep.ScooterRef(id: "scooter-NEW", name: "Commuter", addressTag: tag)
        other.trail.entries = [elsewhere]
        let passed = other.run(.init(mode: .run)).report
        XCTAssertNil(passed.unfinished)
        XCTAssertEqual(passed.otherUnfinished, [elsewhere])
        XCTAssertTrue(passed.verdict.hasPrefix("PASS"), passed.verdict)
        XCTAssertEqual(other.trail.entries, [elsewhere])
        // The run's own trail entries carried the tag (and nothing of the address): none left after the restores.
        XCTAssertFalse(HardwareSweep.text(passed).contains("AA:BB"))
    }

    /// Item 2: the lock step reads the charging state and the charging current within one window. A charging current
    /// older than the status window (7 s) but within the sweep's (15 s) still refuses, beside a fresh charging state of 0.
    func testTheLockStepUsesOneWindowForChargingStateAndCurrent() throws {
        let rig = Rig(battery: .charging) { s in s.replies[.battery]![13] = 0 }  // a charging current, a charging state of 0
        let session = try XCTUnwrap(rig.session)
        let options = HardwareSweep.Options(mode: .run, lock: true)
        // No more battery replies; home pushes keep a charging state of 0 fresh.
        rig.scooter.replies[.battery] = nil
        func home() {
            if session.state == .ready { rig.scooter.push(0x90, [0, 0, 1, 80, 0, 0]) }  // status byte, then the home report
            rig.clock.after(1_000) { home() }
        }
        home()
        let current = try XCTUnwrap(session.telemetry.metric("current_a"))
        XCTAssertGreaterThanOrEqual(abs(try XCTUnwrap(session.telemetry.number("current_a"))), ScooterPowerState.chargingCurrentA)
        while rig.clock.nowMs - current.updatedMs < CapabilityResolver.statusMaxAgeMs + 2_000 { rig.clock.advance(100) }
        XCTAssertEqual(session.telemetry.number("charging_state"), 0)
        XCTAssertLessThan(rig.clock.nowMs - session.telemetry.metric("charging_state")!.updatedMs, 2_000)
        XCTAssertTrue(HardwareSweep.charging(session, nowMs: rig.clock.nowMs))
        XCTAssertEqual(HardwareSweep.lockRefusal(session, options: options, nowMs: rig.clock.nowMs), "The scooter is charging.")
        XCTAssertTrue(HardwareSweep.plan(session, options: options, nowMs: rig.clock.nowMs).skipped
            .contains { $0.control == "lock" && $0.reason == "The scooter is charging." })
        // Past the sweep's window the current no longer counts either way, and the fresh charging state of 0 decides.
        while rig.clock.nowMs - current.updatedMs <= HardwareSweep.chargingFreshMs { rig.clock.advance(100) }
        XCTAssertFalse(HardwareSweep.charging(session, nowMs: rig.clock.nowMs))
    }

    /// Item 3: the link drops during the lock change, comes back reading the original, and drops again before the
    /// after-snapshot. The first lines still name the lock, with what was last seen.
    func testAnUnrestoredLockStaysFirstAfterTwoDrops() {
        var first = false, second = false
        let rig = Rig(battery: .idle)
        rig.watch = { r in
            if !first && r.changes.contains(where: { $0.request.feature == "lock" }) {
                first = true
                r.scooter.replies[.vehicle]![3] = 1 // the next connection reads Locked again
                r.dropLink()
            }
            if first && !second, r.runner?.report.stopped == true {
                second = true
                r.reconnect = false
                r.dropLink()
            }
        }
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertTrue(second, HardwareSweep.text(report))
        XCTAssertEqual(rig.changes.filter { $0.request.feature == "lock" }.count, 1)
        XCTAssertTrue(report.afterMissing)
        let lock = try! XCTUnwrap(report.steps.first { $0.control == "lock" })
        XCTAssertFalse(lock.restored)
        XCTAssertEqual(lock.lastReported, 1)
        XCTAssertEqual(report.leftChanged.map(\.control), ["lock"])
        XCTAssertEqual(report.leftChanged.first?.rereadAtEnd, false)
        XCTAssertEqual(firstLine(report), "Electronic lock (lock) may be left changed: it was Locked before the sweep, and it last read Locked "
                       + "(not re-read at the end). Set it back by hand.")
        XCTAssertTrue(report.verdict.hasPrefix("FAIL: 1 control(s) may be left changed"), report.verdict)
        XCTAssertEqual(rig.entry?.control, "lock")
    }

    /// Item 4: the lock is unlocked by hand (the handlebar PIN) after the first snapshot and before the lock step. The
    /// warning names the first snapshot's value as the original, not the step's starting value.
    func testAHandChangedLockIsLabelledFromTheFirstSnapshot() {
        var flipped = false
        let rig = Rig(battery: .idle)
        rig.watch = { r in
            if !flipped, let runner = r.runner, !runner.report.settingsBefore.isEmpty {
                flipped = true
                r.scooter.replies[.vehicle]![3] = 0 // unlocked by hand
            }
        }
        let report = rig.run(.init(mode: .run, lock: true)).report
        XCTAssertEqual(report.settingsBefore["lock"], 1)
        let lock = try! XCTUnwrap(report.steps.first { $0.control == "lock" }, HardwareSweep.text(report))
        XCTAssertEqual(lock.from, 0)
        XCTAssertTrue(lock.restored)
        XCTAssertEqual(report.settingsAfter["lock"], 0)
        XCTAssertEqual(report.leftChanged.first?.originalLabel, "Locked")
        XCTAssertEqual(firstLine(report), "Electronic lock (lock) may be left changed: it was Locked before the sweep, and it now reads Unlocked. "
                       + "Set it back by hand.")
    }

    /// Item 5: a short first status (no charge limit, no charging start). The before-snapshot waits for the next, full one.
    func testTheBeforeSnapshotWaitsForAFullStatus() {
        var full: [UInt8] = []
        let rig = Rig { s in full = s.replies[.vehicle]!; s.replies[.vehicle] = Array(full[0..<26]) }
        rig.watch = { r in if r.runner != nil, r.scooter.replies[.vehicle]!.count < full.count { r.scooter.replies[.vehicle] = full } }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertNotNil(report.settingsBefore["charge_limit"], "\(report.settingsBefore)")
        XCTAssertNotNil(report.settingsBefore[HardwareSweep.chargeStartReading])
        XCTAssertEqual(report.noOriginal, [])
        XCTAssertTrue(report.verdict.hasPrefix("PASS"), HardwareSweep.text(report))
    }

    /// Item 5: a status that stays short until the sweep has begun: the settings with no original are listed, never
    /// skipped, and the verdict doesn't claim every setting matched.
    func testASettingWithNoOriginalIsListedNotSkipped() {
        var full: [UInt8] = []
        let rig = Rig { s in full = s.replies[.vehicle]!; s.replies[.vehicle] = Array(full[0..<26]) }
        rig.watch = { r in
            if let runner = r.runner, !runner.report.settingsBefore.isEmpty, r.scooter.replies[.vehicle]!.count < full.count {
                r.scooter.replies[.vehicle] = full
            }
        }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertNil(report.settingsBefore["charge_limit"])
        XCTAssertNotNil(report.settingsAfter["charge_limit"])
        XCTAssertTrue(report.noOriginal.contains("charge_limit"), "\(report.noOriginal)")
        XCTAssertTrue(report.noOriginal.contains(HardwareSweep.chargeStartReading), "\(report.noOriginal)")
        XCTAssertTrue(report.verdict.hasPrefix("CHECK"), report.verdict)
        XCTAssertTrue(report.verdict.contains("\(report.noOriginal.count) setting(s) with no original reading."), report.verdict)
        let text = HardwareSweep.text(report)
        XCTAssertFalse(text.contains("every setting equals its original"), text)
        XCTAssertTrue(text.contains("No original recorded (not compared): ") && text.contains("charge_limit"), text)
        // List mode names them too.
        let lister = Rig { s in s.replies[.vehicle] = Array(s.replies[.vehicle]![0..<26]) }
        let listed = lister.run(.init(mode: .list)).report
        XCTAssertTrue(listed.noOriginal.contains("charge_limit"), "\(listed.noOriginal)")
        XCTAssertTrue(listed.verdict.contains("with no original reading"), listed.verdict)
    }

    /// Item 6: readingsAfter holds only readings re-read after the last step; the rest are named, not shown with old values.
    func testReadingsAfterLeaveOutValuesNotReRead() {
        var shortened = false
        let rig = Rig()
        rig.watch = { r in
            if !shortened, let runner = r.runner, !runner.report.plan.steps.isEmpty, runner.report.steps.count == runner.report.plan.steps.count {
                shortened = true
                r.scooter.replies[.vehicle] = Array(r.scooter.replies[.vehicle]![0..<26])
            }
        }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertNotNil(report.readingsBefore[HardwareSweep.chargeStartReading])
        XCTAssertNil(report.readingsAfter[HardwareSweep.chargeStartReading], "\(report.readingsAfter)")
        XCTAssertTrue(report.readingsNotReread.contains(HardwareSweep.chargeStartReading), "\(report.readingsNotReread)")
        XCTAssertFalse(report.readingsAfter.isEmpty, "the re-read status's readings are kept")
        XCTAssertTrue(Set(report.readingsAfter.keys).isDisjoint(with: report.readingsNotReread))
    }

    /// #726 F05: clearing (and saving) on a file trail removes only entries surely this scooter's (its id or tag); an
    /// entry matching by the serial's last 4 alone stays, and still asks.
    func testTheFileTrailNeverClearsASerialOnlyMatch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-trail-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let trail = FileHardwareSweepTrail(url: url)
        let me = HardwareSweep.ScooterRef(id: "NEW", name: "Commuter", serialLast4: "4567", addressTag: try tag("AA:BB:CC:DD:EE:01"))
        let serialOnly = HardwareSweep.TrailEntry(scooterID: "OTHER", scooterName: "Spare", serialLast4: "4567", control: "headlight",
                                                  original: 1, originalLabel: "On", target: 0, targetLabel: "Off", startedUTC: "x")
        var byTag = serialOnly
        byTag.scooterID = "OLD"; byTag.serialLast4 = "9999"; byTag.addressTag = me.addressTag
        try trail.save(serialOnly)
        try trail.save(byTag)
        XCTAssertEqual(trail.load(), [serialOnly, byTag])
        XCTAssertEqual(serialOnly.match(me), .serial)
        XCTAssertTrue(serialOnly.belongs(to: me))
        XCTAssertFalse(serialOnly.surelyBelongs(to: me))
        try trail.clear(me)
        XCTAssertEqual(trail.load(), [serialOnly], "the tag match is cleared; the serial-only one stays")
        let mine = HardwareSweep.TrailEntry(scooterID: "NEW", scooterName: "Commuter", serialLast4: "4567", addressTag: me.addressTag,
                                            control: "turn_sound", original: 0, originalLabel: "Off", target: 1, targetLabel: "On", startedUTC: "y")
        try trail.save(mine)
        XCTAssertEqual(trail.load(), [serialOnly, mine], "saving replaces only this scooter's sure entry")
    }

    /// #726 F06: with no full status at all, the charging start time's reading (compared, never written) is listed as
    /// having no original, not left out.
    func testTheChargingStartReadingIsListedWhenNoFullStatusArrives() {
        let rig = Rig { s in s.replies[.vehicle] = Array(s.replies[.vehicle]![0..<26]) }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertNil(report.settingsBefore[HardwareSweep.chargeStartReading])
        XCTAssertNil(report.settingsAfter[HardwareSweep.chargeStartReading])
        XCTAssertTrue(report.noOriginal.contains(HardwareSweep.chargeStartReading), "\(report.noOriginal)")
        XCTAssertTrue(report.verdict.hasPrefix("CHECK"), report.verdict)
    }

    /// #726 F08: readingsNotReread names the readings the before-snapshot had and the after-snapshot didn't re-read,
    /// not whatever the session holds at the end.
    func testReadingsNotReReadComeFromTheBeforeSnapshot() {
        var shortened = false, pushed = false
        let rig = Rig()
        rig.watch = { r in
            // Mid-sweep, one home report (new readings the before-snapshot never had, never re-read after).
            if !pushed && !r.changes.isEmpty { pushed = true; r.scooter.push(0x90, [0, 0, 1, 80, 0, 0, 30]) }
            if !shortened, let runner = r.runner, !runner.report.plan.steps.isEmpty, runner.report.steps.count == runner.report.plan.steps.count {
                shortened = true
                r.scooter.replies[.vehicle] = Array(r.scooter.replies[.vehicle]![0..<26])
            }
        }
        let report = rig.run(.init(mode: .run)).report
        XCTAssertTrue(pushed)
        XCTAssertFalse(report.readingsNotReread.contains("remaining_range_km"), "\(report.readingsNotReread)")
        XCTAssertEqual(Set(report.readingsNotReread), Set(report.readingsBefore.keys).subtracting(report.readingsAfter.keys))
        XCTAssertTrue(Set(report.readingsNotReread).isSubset(of: Set(report.readingsBefore.keys)))
    }

    // MARK: #732 follow-ups

    /// F06: a trail written before the salt (its tag unsalted) still matches the scooter re-added with the same address.
    func testATrailFromBeforeTheSaltStillMatches() throws {
        let address = try XCTUnwrap(HardwareAddress(text: "AA:BB:CC:DD:EE:01"))
        let other = try XCTUnwrap(HardwareAddress(text: "AA:BB:CC:DD:EE:02"))
        var legacy = HardwareSweep.TrailEntry(scooterID: "scooter-OLD", scooterName: "Commuter", serialLast4: "0000", control: "cruise_control",
                                              original: 0, originalLabel: "Off", target: 1, targetLabel: "On", startedUTC: "x")
        legacy.addressTag = HardwareSweep.addressTag(address, salt: [])
        let me = HardwareSweep.ScooterRef(id: "scooter-NEW", name: "Commuter", addressTag: HardwareSweep.addressTag(address, salt: Self.salt),
                                          legacyAddressTag: HardwareSweep.addressTag(address, salt: []))
        XCTAssertEqual(legacy.match(me), .tag)
        XCTAssertTrue(legacy.surelyBelongs(to: me))
        let notMe = HardwareSweep.ScooterRef(id: "scooter-NEW", name: "Commuter", addressTag: HardwareSweep.addressTag(other, salt: Self.salt),
                                             legacyAddressTag: HardwareSweep.addressTag(other, salt: []))
        XCTAssertNil(legacy.match(notMe), "another address still rules it out")
        let rig = Rig()
        rig.ref = me
        rig.trail.entries = [legacy]
        let refused = rig.run(.init(mode: .run)).report
        XCTAssertEqual(refused.unfinished, legacy)
        XCTAssertTrue(rig.changes.isEmpty)
    }

    /// F08: a run shows the entry surely its own before one matching only by the serial, so a serial-only entry never
    /// hides a newer real unfinished step.
    func testASureEntryIsShownBeforeASerialOnlyOne() {
        let serialOnly = HardwareSweep.TrailEntry(scooterID: "scooter-OLD", scooterName: "Commuter", serialLast4: "4567", control: "headlight",
                                                  original: 1, originalLabel: "On", target: 0, targetLabel: "Off", startedUTC: "x")
        let mine = HardwareSweep.TrailEntry(scooterID: Rig.me.id, scooterName: "Commuter", serialLast4: "4567", control: "cruise_control",
                                            original: 0, originalLabel: "Off", target: 1, targetLabel: "On", startedUTC: "y")
        let rig = Rig()
        rig.trail.entries = [serialOnly, mine]
        XCTAssertEqual(rig.run(.init(mode: .run)).report.unfinished, mine)
        XCTAssertEqual(HardwareSweep.firstUnfinished([serialOnly, mine], HardwareSweep.ScooterRef(id: "x", name: "", serialLast4: "4567")), serialOnly,
                       "with nothing sure, the serial match still asks")
    }
}
#endif
