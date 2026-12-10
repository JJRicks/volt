// The lock bar's and Controls page's view model over a real Session on the simulated scooter (SimulationScene: a US
// UT5 MAX), driven by a ManualScheduler: every change goes through Session.lock / Session.change, the gate and the
// readback. No radio.
import XCTest
@testable import VoltKit

final class ControlPanelTests: XCTestCase {
    final class Forward: SessionDelegate {
        let panel: ControlPanel
        var outcomes: [ChangeOutcome] = []
        init(_ panel: ControlPanel) { self.panel = panel }
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) {
            outcomes.append(outcome)
            panel.finished(outcome, session: session)
        }
    }

    struct Rig {
        let clock: ManualScheduler
        let scene: SimulationScene
        let session: Session
        let panel: ControlPanel
        let forward: Forward
        /// Seconds of simulated time: the scene pushes its reports each second, the session polls.
        func run(_ seconds: Int) { for _ in 0..<seconds { scene.step(); clock.advance(1_000) } }
        var lock: ControlPanel.LockBar { panel.snapshot().lock }
        func row(_ key: String) -> ControlPanel.Row? { panel.snapshot().sections.flatMap(\.rows).first { $0.key == key } }
    }

    private func open(scene configure: (SimulationScene) -> Void = { _ in }) -> Rig {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        configure(scene)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        let panel = ControlPanel()
        panel.attach(session)
        let forward = Forward(panel)
        session.delegate = forward
        scene.scooter.session = session
        session.linkReady()
        let rig = Rig(clock: clock, scene: scene, session: session, panel: panel, forward: forward)
        rig.run(3)
        XCTAssertEqual(session.state, .ready)
        return rig
    }

    func testLockAndUnlockAreConfirmedByReadback() {
        let rig = open()
        XCTAssertEqual(rig.lock.state, .locked)
        XCTAssertTrue(rig.lock.live)
        XCTAssertEqual(rig.lock.word, ControlsText.lockLocked)
        XCTAssertEqual(rig.lock.target, false, "a tap unlocks")
        XCTAssertEqual(rig.lock.actionWord, ControlsText.lockActionUnlock)
        guard case .sent(let frame) = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertEqual(frame.bytes, Wire.lock(false))
        XCTAssertTrue(rig.lock.pending)
        XCTAssertEqual(rig.lock.word, ControlsText.lockUpdating)
        XCTAssertNil(rig.lock.target, "no second tap while pending")
        guard case .refused(.busy, _) = rig.panel.lock(false) else { return XCTFail("a second tap went through") }
        rig.run(1)
        XCTAssertEqual(rig.forward.outcomes.last, .confirmed(feature: "lock", value: 0))
        XCTAssertEqual(rig.lock.state, .unlocked)
        XCTAssertFalse(rig.lock.pending)
        XCTAssertNil(rig.lock.note)
        XCTAssertEqual(rig.lock.confirmations, 1)
        XCTAssertFalse(rig.scene.locked, "the simulator keeps the confirmed state across its reports")
        rig.run(3)
        XCTAssertEqual(rig.lock.state, .unlocked)
        // Lock again: the scene's ride report says parked.
        guard case .sent = rig.panel.lock(true) else { return XCTFail("lock refused while parked") }
        rig.run(1)
        XCTAssertEqual(rig.lock.state, .locked)
        XCTAssertEqual(rig.lock.confirmations, 2)
        XCTAssertEqual(rig.scene.scooter.changes.map(\.bytes), [Wire.lock(false), Wire.lock(true)])
    }

    func testLockIsRefusedWhileMovingInAndroidsWords() {
        let rig = open()
        rig.panel.lock(false); rig.run(1)
        rig.scene.speedRaw = 120
        rig.run(1)
        XCTAssertEqual(rig.panel.lock(true), .refused(.moving, ControlsText.reasonMoving))
        XCTAssertEqual(rig.lock.note, "Bring the scooter to a stop first")
        XCTAssertEqual(rig.lock.state, .unlocked)
        XCTAssertEqual(rig.scene.scooter.changes.count, 1, "nothing sent")
        // Unlocking stays open while moving (the recovery rule); stopping clears the way to lock.
        rig.scene.speedRaw = 0
        rig.run(1)
        guard case .sent = rig.panel.lock(true) else { return XCTFail("lock refused once parked") }
        XCTAssertNil(rig.lock.note, "a new tap clears the old refusal")
        rig.run(1)
        XCTAssertEqual(rig.lock.state, .locked)
    }

    func testNotConfirmedWhenTheLinkDropsAfterSending() {
        let rig = open()
        rig.scene.scooter.acknowledgesChanges = false
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertEqual(rig.scene.scooter.changes.count, 1, "written")
        rig.session.linkLost()
        XCTAssertEqual(rig.forward.outcomes.last, .notConfirmed(feature: "lock", lastRead: nil, logged: .INTERRUPTED))
        // (Kept while the link is down; the reconnect's new session clears it.)
        let bar = rig.lock
        XCTAssertEqual(bar.note, ControlsText.lockNotConfirmed)
        XCTAssertFalse(bar.live)
        XCTAssertFalse(bar.pending)
        XCTAssertNil(bar.target, "no tap while the link is down")
        XCTAssertEqual(bar.word, ControlsText.lockLastKnownLocked, "the last confirmed state, as last known")
    }

    func testNotConfirmedWhenNoReadbackComesInTime() {
        let rig = open()
        rig.scene.scooter.appliesChanges = false // acknowledged, but the scooter keeps its old value
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        rig.run(8)
        XCTAssertEqual(rig.forward.outcomes.last, .notConfirmed(feature: "lock", lastRead: 1, logged: .READBACK_OTHER))
        XCTAssertEqual(rig.lock.note, ControlsText.lockNotConfirmed)
    }

    func testASettingChangeIsConfirmedAndShown() {
        let rig = open()
        guard let cruise = rig.row("cruise_control") else { return XCTFail("no cruise control row") }
        XCTAssertEqual(cruise.kind, .toggle)
        XCTAssertEqual(cruise.options.map(\.value), [0, 1])
        XCTAssertEqual(cruise.current, 0)
        XCTAssertTrue(cruise.enabled)
        XCTAssertEqual(cruise.confirmations, 0)
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        XCTAssertEqual(rig.row("cruise_control")?.pendingValue, 1)
        XCTAssertNil(rig.row("cruise_control")?.note, "rows never say Confirming… (Android: TalkBack only)")
        XCTAssertEqual(rig.row("cruise_control")?.waiting, false, "nothing new for the first second (PendingControl)")
        // Android: BleController.runtime sets busy while a change waits, so every row's decision is BUSY and no row is
        // usable (its name muted, its control disabled) until the readback; no row says why (rowRefusal skips BUSY).
        XCTAssertEqual(rig.row("energy_recovery")?.enabled, false, "one change at a time (the decision is BUSY)")
        XCTAssertNil(rig.row("energy_recovery")?.note)
        XCTAssertEqual(rig.panel.change("energy_recovery", to: 60), .refused(.busy, ControlsText.reasonBusy), "one change at a time: the gate")
        XCTAssertEqual(ControlPanel.tapWords(.refused(.busy, ControlsText.reasonBusy)), "Wait for the current change to finish.")
        rig.run(1)
        let done = rig.row("cruise_control")!
        XCTAssertEqual(done.current, 1)
        XCTAssertFalse(done.pending)
        XCTAssertNil(done.note, "success says nothing (Android's resultChip)")
        XCTAssertEqual(done.confirmations, 1, "the confirmation counter its success haptic follows")
        XCTAssertEqual(rig.row("energy_recovery")?.confirmations, 0, "each row its own")
        XCTAssertEqual(rig.lock.confirmations, 0, "the lock bar's own counter")
        // A choice: energy recovery's levels, with Android's labels.
        let ers = rig.row("energy_recovery")!
        XCTAssertEqual(ers.options.map(\.label), ["Off", "Low", "Medium", "High"])
        guard case .sent = rig.panel.change("energy_recovery", to: 60) else { return XCTFail("energy recovery refused") }
        rig.run(1)
        XCTAssertEqual(rig.row("energy_recovery")?.currentText, "Medium")
        XCTAssertEqual(rig.row("energy_recovery")?.confirmations, 1)
        XCTAssertEqual(rig.row("cruise_control")?.confirmations, 1)
    }

    func testASettingIsRefusedWhileMoving() {
        let rig = open()
        rig.scene.speedRaw = 150
        rig.run(1)
        let cruise = rig.row("cruise_control")!
        // Android's parked-only row while riding: greyed (45%), not usable, and a tap says "Stop to change" (the screen
        // sends nothing); its sub-line says nothing (controlNote leaves a parked refusal to the tap).
        XCTAssertTrue(cruise.parkedBlocked)
        XCTAssertFalse(cruise.enabled)
        XCTAssertTrue(cruise.tappable, "the tap explains")
        XCTAssertNil(cruise.note)
        XCTAssertNil(cruise.chip)
        XCTAssertEqual(ControlsText.stopToChange, "Stop to change")
        // The gate refuses it anyway if a change got that far.
        XCTAssertEqual(rig.panel.change("cruise_control", to: 1), .refused(.moving, ControlsText.reasonMoving))
        XCTAssertNil(rig.row("cruise_control")?.chip, "a refusal is said when tapped, never a failure pill")
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
        rig.scene.speedRaw = 0
        rig.run(2)
        XCTAssertFalse(rig.row("cruise_control")!.parkedBlocked)
        XCTAssertTrue(rig.row("cruise_control")!.enabled)
    }

    func testResultNotesFollowAndroidsChipRule() {
        let rig = open()
        // A failure: Not confirmed, kept while the session is down, cleared by the reconnect's new session.
        rig.scene.scooter.appliesChanges = false
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        rig.run(8)
        XCTAssertEqual(rig.forward.outcomes.last, .notConfirmed(feature: "cruise_control", lastRead: 0, logged: .READBACK_OTHER))
        XCTAssertNotEqual(rig.session.state, .ready)
        XCTAssertEqual(rig.panel.shownResult("cruise_control"), .notConfirmed)
        // A reconnect: still said while the new session opens, gone once it reports.
        let scene = SimulationScene(scheduler: rig.clock)
        let next = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                           link: scene.scooter, scheduler: rig.clock)
        scene.scooter.session = next
        rig.panel.attach(next)
        XCTAssertEqual(rig.panel.shownResult("cruise_control"), .notConfirmed, "readable while reconnecting")
        next.linkReady()
        for _ in 0..<2 { scene.step(); rig.clock.advance(1_000) }
        XCTAssertEqual(next.state, .ready)
        XCTAssertEqual(rig.panel.shownResult("cruise_control"), .notConfirmed, "a quick reconnect doesn't clear it early")
        for _ in 0..<3 { scene.step(); rig.clock.advance(1_000) }
        XCTAssertNil(rig.panel.shownResult("cruise_control"), "gone on the new session's status RESULT_CHIP_MS after it")
    }

    /// MainActivity.rowDetail and explanation: rows show their name only, except Parking assist and Low Battery Mode;
    /// Lock duration's lock-out warning is its sheet's explanation, the only one.
    func testRowsShowAndroidsSubLinesOnly() {
        let rig = open()
        let expiry = rig.row("lock_expiry")!
        XCTAssertEqual(expiry.about, "Stays locked when off; know PIN.")
        XCTAssertEqual(expiry.explanation, "Stays locked when off; know PIN.", "the PIN warning stays, in the sheet")
        XCTAssertNil(expiry.detail)
        for row in rig.panel.snapshot().sections.flatMap(\.rows) where row.key != "lock_expiry" {
            XCTAssertNil(row.explanation, row.key)
        }
        for row in rig.panel.snapshot().sections.flatMap(\.rows) {
            switch row.key {
            case "parking_assist": XCTAssertEqual(row.detail, "Boost + full throttle uphill in Sport")
            case "low_power": XCTAssertEqual(row.detail, "Limits speed below 20%")
            default: XCTAssertNil(row.detail, row.key)
            }
        }
        XCTAssertEqual(ControlsText.joinNote("Limits speed below 20%", note: nil), "Limits speed below 20%")
        XCTAssertEqual(ControlsText.joinNote(nil, note: "Unconfirmed here"), "Unconfirmed here")
    }

    func testScheduledChargingIsNeverOffered() throws {
        let rig = open()
        XCTAssertNil(rig.row("timed_charging"), "the Battery page draws it from ChargeScheduleController, never this panel")
        XCTAssertNil(rig.row("charge_start"))
        guard case .invalid = rig.panel.change("timed_charging", to: 1) else { return XCTFail("a bare On reached the session") }
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
        // No model's page places it.
        let models = try Parity.load("controls-ui-v1.json")["models"] as! [[String: Any]]
        for m in models {
            let pid = m["advertisedPid"] as! String
            let d = DeviceDescriptor.of(serial: m["serial"] as? String, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1)
            XCTAssertNil(ControlPanel.placement("timed_charging", d, topSpeed: ControlsPages.topSpeedCard(d), lab: ModelRegistry.experimental(d)), pid)
        }
    }

    /// #813 r2 F01: experimentalKeys is the page layout's own Experimental placement, model by model, so an offline
    /// picker knows what a connected panel would show as an Experimental row.
    func testExperimentalKeysMatchThePagesPlacement() throws {
        let models = try Parity.load("controls-ui-v1.json")["models"] as! [[String: Any]]
        var any = false
        for m in models {
            let pid = m["advertisedPid"] as! String
            let d = DeviceDescriptor.of(serial: m["serial"] as? String, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1)
            let keys = ControlPanel.experimentalKeys(d)
            let lab = ModelRegistry.experimental(d), topSpeed = ControlsPages.topSpeedCard(d)
            for f in ScooterCommands.catalog() {
                let placed = ControlPanel.placement(f.key, d, topSpeed: topSpeed, lab: lab)?.placement == .experimental
                XCTAssertEqual(keys.contains(f.key), placed, "\(pid) \(f.key)")
            }
            any = any || !keys.isEmpty
        }
        XCTAssertTrue(any, "some model has Experimental rows")
    }

    func testAToggleWithNoReportedValueIsUnknownAndNeverWritten() {
        // A status too short to hold Low Battery Mode's field (offset 32).
        let rig = open(scene: { scene in
            if let status = scene.scooter.replies[.vehicle] { scene.scooter.replies[.vehicle] = Array(status.prefix(33)) }
        })
        let row = rig.row("low_power")!
        XCTAssertEqual(row.kind, .toggle)
        XCTAssertNil(row.current, "unknown, never Off")
        XCTAssertNil(row.currentText)
        XCTAssertFalse(row.enabled)
        guard case .refused(.fieldAbsent, _) = rig.panel.change("low_power", to: 1) else { return XCTFail("an unknown toggle wrote") }
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
        XCTAssertEqual(rig.row("charge_limit")?.current, 80, "the fields it has still read")
    }

    /// #929 r1 F05: a status read from another scooter before its serial is checked (here a scooter whose serial isn't
    /// the one the session expects, so the session fails) never becomes this scooter's last known value: the right
    /// scooter's short status that lacks the field then shows no value at all, never the other scooter's.
    /// #933 F06: a reconnect that verifies the same serial keeps the full status it read while verifying as the last known
    /// value (newer than the last session's); a reconnect to a different serial never does, as #929 r1 F05 holds.
    func testAVerifiedReconnectKeepsWhatItReadWhileVerifyingOnlyForTheSameSerial() {
        let clock = ManualScheduler()
        let panel = ControlPanel()
        let lowPower = ScooterCommands.feature("low_power")!.payloadOffset + 1
        var delegates: [Forward] = []
        func open(_ scene: SimulationScene, _ serial: String) -> Session {
            let s = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, expectedSerial: serial,
                            advertisedPid: SimulationScene.advertisedPid, link: scene.scooter, scheduler: clock)
            let forward = Forward(panel)
            delegates.append(forward)
            s.delegate = forward
            scene.scooter.session = s
            panel.attach(s)
            s.linkReady()
            return s
        }
        func row() -> ControlPanel.Row? { panel.snapshot().sections.flatMap(\.rows).first { $0.key == "low_power" } }
        /// Reads the full status with Low Battery Mode on before the serial answers, then only statuses too short to
        /// carry it; looks at the rows every 100 ms, as each new reading publishes them.
        func reconnect(_ scene: SimulationScene, _ serial: String) -> (Session, Bool) {
            guard let full = scene.scooter.replies[.vehicle] else { return (open(scene, serial), false) }
            var on = full
            on[lowPower] = 1
            scene.scooter.replies[.vehicle] = on
            scene.scooter.readDelayMs[.serial] = 2_000
            let s = open(scene, serial)
            var early = false
            for _ in 0..<60 where s.state != .ready {
                clock.advance(100)
                _ = row()
                if s.status.accepted && s.serial == nil && s.status.u8(lowPower - 1) == 1 {
                    early = true
                    scene.scooter.replies[.vehicle] = Array(full.prefix(lowPower))
                }
            }
            for _ in 0..<3 { scene.step(); clock.advance(1_000); _ = row() }
            return (s, early)
        }

        // The last session: Low Battery Mode off.
        let last = SimulationScene(scheduler: clock)
        last.scooter.replies[.vehicle]?[lowPower] = 0
        let first = open(last, SimulationScene.serial)
        for _ in 0..<4 { last.step(); clock.advance(1_000) }
        XCTAssertEqual(first.state, .ready)
        XCTAssertEqual(row()?.current, 0)
        first.close()

        let (same, early) = reconnect(SimulationScene(scheduler: clock), SimulationScene.serial)
        XCTAssertTrue(early, "the full status came before the serial")
        XCTAssertEqual(same.state, .ready)
        XCTAssertEqual(row()?.current, 1, "the newer value read while verifying, not the last session's Off")
        XCTAssertEqual(row()?.lastKnown, true)
        same.close()

        let otherSerial = "N2538000US0000099"
        let (other, otherEarly) = reconnect(SimulationScene(scheduler: clock, serial: otherSerial), otherSerial)
        XCTAssertTrue(otherEarly)
        XCTAssertEqual(other.state, .ready)
        XCTAssertNil(row()?.current, "a different serial: nothing read while verifying becomes its last known value")
        XCTAssertEqual(row()?.lastKnown, false)
        other.close()
        XCTAssertEqual(delegates.count, 3)
    }

    /// #941 F05: what a verifying session read is kept as each status arrives, not only when a snapshot happens to run.
    /// The same serial reconnects: a full status with Low Battery Mode on, then only statuses too short to carry it, all
    /// before the serial, and nothing looks at the rows until the session is ready. The row still shows on, as last known.
    func testWhatAVerifyingSessionReadIsKeptWithoutASnapshot() {
        let clock = ManualScheduler()
        let panel = ControlPanel()
        let lowPower = ScooterCommands.feature("low_power")!.payloadOffset + 1
        var delegates: [Forward] = []
        func open(_ scene: SimulationScene) -> Session {
            let s = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, expectedSerial: SimulationScene.serial,
                            advertisedPid: SimulationScene.advertisedPid, link: scene.scooter, scheduler: clock)
            let forward = Forward(panel)
            delegates.append(forward)
            s.delegate = forward
            scene.scooter.session = s
            panel.attach(s)
            s.linkReady()
            return s
        }
        func row() -> ControlPanel.Row? { panel.snapshot().sections.flatMap(\.rows).first { $0.key == "low_power" } }

        let last = SimulationScene(scheduler: clock)
        last.scooter.replies[.vehicle]?[lowPower] = 0
        let first = open(last)
        for _ in 0..<4 { last.step(); clock.advance(1_000) }
        XCTAssertEqual(first.state, .ready)
        XCTAssertEqual(row()?.current, 0)
        first.close()

        let scene = SimulationScene(scheduler: clock)
        guard let full = scene.scooter.replies[.vehicle] else { return XCTFail("no status reply") }
        var on = full
        on[lowPower] = 1
        scene.scooter.replies[.vehicle] = on
        scene.scooter.readDelayMs[.serial] = 2_000
        let same = open(scene)
        var early = false
        for _ in 0..<60 where same.state != .ready {
            clock.advance(100)
            // Session.status is the session's own reading; no snapshot runs here.
            if !early && same.status.accepted && same.serial == nil && same.status.u8(lowPower - 1) == 1 {
                early = true
                scene.scooter.replies[.vehicle] = Array(full.prefix(lowPower))
            }
        }
        XCTAssertTrue(early, "the full status came before the serial")
        XCTAssertEqual(same.state, .ready)
        XCTAssertTrue(same.status.accepted)
        XCTAssertNil(same.status.u8(lowPower - 1), "the status the session became ready with is a short one")
        for _ in 0..<3 { scene.step(); clock.advance(1_000) }
        XCTAssertEqual(same.state, .ready)
        XCTAssertEqual(row()?.current, 1, "the full status read while verifying, though no snapshot saw it")
        XCTAssertEqual(row()?.lastKnown, true)
        same.close()
        XCTAssertEqual(delegates.count, 2)
    }

    func testAnotherScootersEarlyStatusNeverBecomesThisScootersLastKnown() {
        let clock = ManualScheduler()
        let panel = ControlPanel()
        let lowPower = ScooterCommands.feature("low_power")!.payloadOffset + 1

        let other = SimulationScene(scheduler: clock, serial: "N2538000US0000099")
        if var status = other.scooter.replies[.vehicle] { status[lowPower] = 1; other.scooter.replies[.vehicle] = status }
        // Its serial answers late: its status arrives first, while the session can't tell whose it is.
        other.scooter.readDelayMs[.serial] = 2_000
        let wrong = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, expectedSerial: SimulationScene.serial,
                            advertisedPid: SimulationScene.advertisedPid, link: other.scooter, scheduler: clock)
        let first = Forward(panel)
        wrong.delegate = first
        other.scooter.session = wrong
        panel.attach(wrong)
        wrong.linkReady()
        var seen: [Int?] = [], early = false
        for _ in 0..<40 {
            clock.advance(100)
            early = early || wrong.status.accepted && wrong.serial == nil
            seen.append(panel.snapshot().sections.flatMap(\.rows).first { $0.key == "low_power" }?.current)
        }
        XCTAssertTrue(early, "its status was read before its serial")
        XCTAssertNotEqual(wrong.state, .ready, "the other scooter never opens")

        let right = SimulationScene(scheduler: clock)
        if let status = right.scooter.replies[.vehicle] { right.scooter.replies[.vehicle] = Array(status.prefix(lowPower)) }
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, expectedSerial: SimulationScene.serial,
                              advertisedPid: SimulationScene.advertisedPid, link: right.scooter, scheduler: clock)
        let second = Forward(panel)
        session.delegate = second
        right.scooter.session = session
        panel.attach(session)
        session.linkReady()
        for _ in 0..<4 { right.step(); clock.advance(1_000) }
        XCTAssertEqual(session.state, .ready)
        let row = panel.snapshot().sections.flatMap(\.rows).first { $0.key == "low_power" }
        XCTAssertNil(row?.current, "never the other scooter's value (early reads: \(seen))")
        XCTAssertEqual(row?.lastKnown, false)
    }

    /// #693 r2: once a status lacks a field it reported before, the row shows the last known value, not a dash, and
    /// neither the row nor a tap can write it (Android: actual = live else displayFeatures(); available needs live).
    func testALaterStatusWithoutTheFieldKeepsItsLastKnownValueGreyed() {
        let rig = open()
        let before = rig.row("low_power")!
        XCTAssertNotNil(before.current)
        XCTAssertFalse(before.lastKnown)
        XCTAssertTrue(before.enabled)
        let known = before.current!
        let limit = rig.row("charge_limit")!.current
        if let status = rig.scene.scooter.replies[.vehicle] { rig.scene.scooter.replies[.vehicle] = Array(status.prefix(33)) }
        rig.run(70) // past the status poll and its freshness
        let after = rig.row("low_power")!
        XCTAssertEqual(after.current, known, "the last known value, never a dash or Off")
        XCTAssertTrue(after.lastKnown)
        XCTAssertFalse(after.enabled)
        let other = before.options.first { $0.value != known }!.value
        guard case .refused(.fieldAbsent, _) = rig.panel.change("low_power", to: other) else { return XCTFail("a last known value wrote") }
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
        let charge = rig.row("charge_limit")!
        XCTAssertEqual(charge.current, limit, "the fields it still reports stay live")
        XCTAssertFalse(charge.lastKnown)
    }

    /// #695 r3: the units labels (Row.shown, Snapshot.shown) change only the labels: a last known value and the
    /// confirmation counter (and every other field) come through for mi, km and dual.
    func testShownUnitsKeepsLastKnownAndConfirmations() {
        var row = ControlPanel.Row(key: "maximum_speed", label: "Maximum speed", about: "", kind: .topSpeed, unit: "km/h",
                                   options: [.init(value: 25, label: "25 km/h"), .init(value: 50, label: "50 km/h")],
                                   current: 50, currentText: "50 km/h", enabled: false, pendingValue: nil, note: "n")
        row.lastKnown = true
        row.confirmations = 3
        let snapshot = ControlPanel.Snapshot(lock: ControlPanel.Snapshot.empty.lock,
                                             sections: [.init(page: "controls", title: "Controls", rows: [row])], live: true)
        for units in ["mi", "km", "dual"] {
            for shown in [row.shown(units: units), snapshot.shown(units: units).sections[0].rows[0]] {
                XCTAssertTrue(shown.lastKnown, units)
                XCTAssertEqual(shown.confirmations, 3, units)
                XCTAssertEqual(shown.current, 50, units)
                XCTAssertFalse(shown.enabled, units)
                XCTAssertEqual(shown.note, "n", units)
                XCTAssertEqual(shown.kind, .topSpeed, units)
                XCTAssertEqual(shown.options.map(\.value), [25, 50], "values stay km/h (\(units))")
            }
        }
        XCTAssertNotEqual(row.shown(units: "mi").currentText, "50 km/h", "the label follows the units")
    }

    func testTheLockBarTakesTheNewestReportFromEither0x70Or0x90() {
        let rig = open()
        XCTAssertEqual(rig.lock.state, .locked)
        // A push says unlocked (0x90's lock field: 1 unlocked, 2 locked) before the next status read.
        var home = [UInt8](repeating: 0, count: 19)
        home[8] = 1
        rig.scene.scooter.push(0x90, home)
        rig.clock.advance(50)
        XCTAssertEqual(rig.lock.state, .unlocked)
    }

    func testOutOfBoundsValuesAreNeverOffered() {
        let rig = open()
        let rows = rig.panel.snapshot().sections.flatMap(\.rows)
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let decision = rig.session.decision(row.key)
            for option in row.options { XCTAssertTrue(decision.allows(option.value), "\(row.key) offers \(option.value)") }
        }
        // The official ranges, exactly: speed limit Off or 8-32 km/h, top speed the four US speeds, kick-start 0-5.
        XCTAssertEqual(rig.row("speed_limit")?.kind, .experimental, "a Lab control on the UT5 MAX: labelled, never changed here")
        XCTAssertEqual(rig.row("maximum_speed")?.kind, .topSpeed)
        XCTAssertEqual(rig.row("maximum_speed")?.options.map(\.value), [25, 32, 40, 50])
        XCTAssertEqual(rig.row("start_speed")?.options.map(\.value), [0, 1, 2, 3, 4, 5])
        // Values outside the row never reach the session.
        for (key, value) in [("maximum_speed", 51), ("maximum_speed", 60), ("maximum_speed", 33), ("start_speed", 6), ("speed_limit", 40),
                             ("speed_limit", 5), ("cruise_control", 2), ("charge_limit", 75), ("charge_limit", 101)] {
            guard case .invalid = rig.panel.change(key, to: value) else { return XCTFail("\(key)=\(value) went to the session") }
        }
        // Never a PIN, proximity, release, firmware or time row.
        let keys = Set(rows.map(\.key))
        for key in ["lock", "pin", "proximity_key", "charge_start", "clock_sync"] { XCTAssertFalse(keys.contains(key), key) }
        guard case .invalid = rig.panel.change("proximity_key", to: 1) else { return XCTFail("proximity reached the session") }
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
    }

    /// Every model the parity kit names, every row: what's offered is inside the decision's domain and the catalogue's.
    func testNoModelOffersAValueOutsideItsDomain() throws {
        let models = try Parity.load("controls-ui-v1.json")["models"] as! [[String: Any]]
        var checked = 0
        for m in models {
            let pid = m["advertisedPid"] as! String
            let d = DeviceDescriptor.of(serial: m["serial"] as? String, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1)
            for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
                let decision = CapabilityResolver.decide(f.key, d, .empty, nil)
                for v in ControlPanel.offered(decision) {
                    XCTAssertTrue(decision.allows(v), "\(pid) \(f.key)=\(v)")
                    if f.key == "speed_limit" || f.key == "drive_speed_limit" || f.key == "start_speed" {
                        XCTAssertTrue(f.allows(v) || decision.variant?.decode != .ut5Feature, "\(pid) \(f.key)=\(v)")
                    }
                    if f.key == "maximum_speed" { XCTAssertLessThanOrEqual(v, decision.variant!.max, "\(pid)") }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 1000)
    }

    func testAnUnknownModelShowsOnlyTheLock() {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, serial: "N3999000US1234567", scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: "39991", link: scooter, scheduler: clock)
        let panel = ControlPanel()
        panel.attach(session)
        let forward = Forward(panel)
        session.delegate = forward
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        let snapshot = panel.snapshot()
        XCTAssertFalse(snapshot.hasControls, "no rows: readings and lock only")
        XCTAssertEqual(snapshot.lock.state, .locked)
        XCTAssertEqual(snapshot.lock.target, false)
        guard case .sent = panel.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(1_000)
        XCTAssertEqual(panel.snapshot().lock.state, .unlocked)
        if case .sent = panel.change("cruise_control", to: 1) { XCTFail("another model's control offered") }
        XCTAssertEqual(scooter.changes.count, 1, "the unlock only")
    }

    /// Android's lock bar: a tap anywhere or a slide; both ask through the same request (the gate, then readback).
    func testATapAndASlideRequestTheSameChangeThroughTheGate() {
        let rig = open()
        let width: Float = 361
        // A tap asks for the other side: unlocked by readback.
        XCTAssertEqual(LockBarGesture.tap(rig.lock), false)
        guard let unlock = LockBarGesture.tap(rig.lock), case .sent(let frame) = rig.panel.lock(unlock) else { return XCTFail("tap refused") }
        XCTAssertEqual(frame.bytes, Wire.lock(false))
        XCTAssertNil(LockBarGesture.tap(rig.lock), "one tap at a time: nothing more while it waits")
        XCTAssertNil(LockBarGesture.release(rig.lock, x: width, width: width))
        rig.run(1)
        XCTAssertEqual(rig.lock.state, .unlocked)
        // A slide released on the same side asks for nothing (it snaps back); past the middle toward Locked asks to lock.
        XCTAssertNil(LockBarGesture.release(rig.lock, x: 100, width: width))
        XCTAssertNil(LockBarGesture.release(rig.lock, x: width / 2, width: width), "the middle itself isn't past it")
        XCTAssertEqual(LockBarGesture.release(rig.lock, x: width / 2 + 1, width: width), true)
        XCTAssertEqual(LockBarGesture.tap(rig.lock), true, "a tap asks for the same side")
        // While moving, a tap and a slide get the same refusal from the gate, and nothing is sent.
        rig.scene.speedRaw = 130
        rig.run(1)
        let viaTap = rig.panel.lock(LockBarGesture.tap(rig.lock)!)
        let viaSlide = rig.panel.lock(LockBarGesture.release(rig.lock, x: width, width: width)!)
        XCTAssertEqual(viaTap, .refused(.moving, ControlsText.reasonMoving))
        XCTAssertEqual(viaSlide, viaTap)
        XCTAssertEqual(rig.scene.scooter.changes.count, 1, "the unlock only")
        // Parked again: the tap locks, confirmed by readback.
        rig.scene.speedRaw = 0
        rig.run(1)
        guard case .sent = rig.panel.lock(LockBarGesture.tap(rig.lock)!) else { return XCTFail("tap refused once parked") }
        rig.run(1)
        XCTAssertEqual(rig.lock.state, .locked)
        XCTAssertEqual(rig.lock.confirmations, 2)
    }

    /// The bar shows the newest lock report (0x90 newer than 0x70); Session must judge the request from the same one.
    func testALockRequestAfterANewerUnlockedPushIsSent() {
        let rig = open()
        XCTAssertEqual(rig.session.status.u8(2), 1, "the status read says locked")
        var home = [UInt8](repeating: 0, count: 19)
        home[8] = 1 // 0x90: unlocked
        rig.scene.scooter.push(0x90, home)
        rig.clock.advance(50)
        XCTAssertEqual(rig.lock.state, .unlocked)
        XCTAssertEqual(rig.session.status.u8(2), 1, "no newer status read yet")
        guard case .sent(let frame) = rig.panel.lock(true) else { return XCTFail("called already set from the older report") }
        XCTAssertEqual(frame.bytes, Wire.lock(true))
    }

    /// Each gesture is judged on its own: a slide that was interrupted (the bar went offline and came back) leaves
    /// nothing behind, and a mostly vertical drag (a dashboard scroll) never locks or unlocks.
    func testAnInterruptedSlideLeavesNothingAndAScrollNeverRequests() {
        let rig = open()
        let width: Float = 361
        let geometry = LockSliderGeometry(width: width, height: 64)
        var first = LockDrag()
        first.move(dx: 40, dy: 2, x: 220, geometry: geometry, bar: rig.lock)
        XCTAssertTrue(first.dragging)
        // Offline mid-drag, then live again: the gesture was cancelled (its GestureState reset).
        rig.session.linkLost()
        XCTAssertNil(LockBarGesture.dragEnd(rig.panel.snapshot().lock, dx: 300, dy: 0, x: width, width: width), "nothing while offline")
        let rig2 = open()
        var next = LockDrag()
        next.move(dx: 6, dy: 140, x: 330, geometry: geometry, bar: rig2.lock)
        XCTAssertFalse(next.dragging, "a scroll isn't a slide")
        XCTAssertNil(LockBarGesture.dragEnd(rig2.lock, dx: 6, dy: 140, x: 20, width: width))
        XCTAssertNil(LockBarGesture.dragEnd(rig2.lock, dx: -70, dy: 90, x: 20, width: width), "more vertical than sideways")
        XCTAssertNil(LockBarGesture.dragEnd(rig2.lock, dx: -7, dy: 0, x: 20, width: width), "within the touch slop")
        XCTAssertEqual(LockBarGesture.dragEnd(rig2.lock, dx: -60, dy: 10, x: 20, width: width), false, "a slide to the unlocked side")
        XCTAssertTrue(rig2.scene.scooter.changes.isEmpty)
    }

    /// #695 r1/r2: each release is judged from its own gesture's values alone, so nothing carries over. A slide, then a
    /// cancel (no end), then a vertical drag from the same start point released on the other side: no request. (A
    /// slide that curves vertical at the end snaps back; Android's sticky flag is deferred, see followups-STATE.md.)
    func testACancelledSlideNeverCarriesIntoTheNextGesture() {
        let rig = open()
        let width: Float = 361
        let geometry = LockSliderGeometry(width: width, height: 64)
        let bar = rig.lock
        XCTAssertEqual(bar.target, false, "locked: a slide unlocks")
        var first = LockDrag()
        first.move(dx: -40, dy: 4, x: 290, geometry: geometry, bar: bar)
        XCTAssertTrue(first.dragging, "a slide")
        // Cancelled: no release. The next gesture starts from the same point, vertical from the start.
        var second = LockDrag()
        second.move(dx: -3, dy: 60, x: 327, geometry: geometry, bar: bar)
        second.move(dx: -310, dy: 400, x: 20, geometry: geometry, bar: bar)
        XCTAssertFalse(second.dragging, "vertical from the start: never a slide")
        XCTAssertNil(LockBarGesture.dragEnd(bar, dx: -310, dy: 400, x: 20, width: width), "released on the unlocked side: nothing")
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
        XCTAssertNil(rig.lock.pendingLocks)
    }


    func testVoiceOverSaysTheStateAndTheActionNeverAnInstruction() {
        let rig = open()
        XCTAssertEqual(rig.lock.accessibilityLabel, "Electronic lock, locked")
        XCTAssertEqual(rig.lock.accessibilityHint, ControlsText.lockActionUnlock)
        rig.scene.scooter.acknowledgesChanges = false
        _ = rig.panel.lock(false)
        let pending = rig.lock
        XCTAssertTrue(pending.pending)
        XCTAssertEqual(pending.accessibilityLabel, "Electronic lock, locked", "the last confirmed state while it waits")
        XCTAssertNil(pending.accessibilityHint, "no action and no instruction while pending")
        for text in [pending.accessibilityLabel, ControlsText.lockSwitchLocked, ControlsText.lockSwitchUnlocked] {
            XCTAssertFalse(text.contains("lide"), text)
            XCTAssertFalse(text.contains("ap"), text)
        }
    }

    func testDisconnectedAndUnknownStates() {
        let panel = ControlPanel()
        let empty = panel.snapshot()
        XCTAssertEqual(empty.lock.state, .unknown)
        XCTAssertEqual(empty.lock.word, ControlsText.lockStateUnknown)
        XCTAssertNil(empty.lock.target)
        XCTAssertEqual(empty.lock.accessibilityLabel, ControlsText.lockSwitchUnavailable)
        XCTAssertEqual(panel.lock(true), .refused(.notConnected, ControlsText.reasonNotConnected))
        XCTAssertEqual(panel.snapshot().lock.note, ControlsText.reasonNotConnected)
    }

    /// P54 R1a (Android's LockWaitLook.hint): what the lock switch says while a change waits. An unsent hold offers the
    /// cancel, a sent one (or a direct send in flight) the wait; a change the readback already matches, a stale state, an
    /// unknown state and a disabled switch offer neither. A sent hold, and a hold with no confirmed state, offer no tap.
    func testTheLockSwitchSaysWhatADoubleTapDoesWhileAChangeWaits() {
        func bar(_ state: ControlPanel.LockBar.State, live: Bool = true, pending: Bool = false, asks: Bool? = nil) -> ControlPanel.LockBar {
            let target: Bool? = live && !pending && state != .unknown ? state == .unlocked : nil
            return ControlPanel.LockBar(state: state, live: live, pending: pending, pendingLocks: asks, target: target, note: nil, confirmations: 0)
        }
        let locked = bar(.locked), unlocked = bar(.unlocked)
        XCTAssertEqual(locked.waitHint, .none)
        XCTAssertEqual(locked.spokenLabel(enabled: true), "Electronic lock, locked")

        let held = locked.holding(false)
        XCTAssertEqual(held.target, true, "the take-back")
        XCTAssertEqual(held.waitHint, .cancel)
        XCTAssertEqual(held.spokenLabel(enabled: true), "Electronic lock, locked. Double-tap to cancel unlocking")
        XCTAssertEqual(held.spokenLabel(enabled: false), "Electronic lock, locked", "disabled: never the cancel")
        XCTAssertNil(held.accessibilityHint)
        XCTAssertEqual(unlocked.holding(true).spokenLabel(enabled: true), "Electronic lock, unlocked. Double-tap to cancel locking")

        let out = locked.holding(false, sent: true)
        XCTAssertTrue(out.pending)
        XCTAssertNil(out.target, "gone out: no tap offered")
        XCTAssertEqual(out.waitHint, .sent)
        XCTAssertEqual(out.spokenLabel(enabled: true), "Electronic lock, locked. Waiting for the scooter to unlock")
        XCTAssertEqual(unlocked.holding(true, sent: true).spokenLabel(enabled: true), "Electronic lock, unlocked. Waiting for the scooter to lock")
        let direct = bar(.unlocked, pending: true, asks: true)
        XCTAssertEqual(direct.waitHint, .sent, "a direct send in flight (Security's bar)")
        XCTAssertEqual(direct.holding(false), direct, "a change in flight wins over a queue's")

        XCTAssertEqual(bar(.locked, pending: true, asks: true).waitHint, .none, "settling: the readback already matches")
        XCTAssertEqual(bar(.locked, pending: true, asks: true).spokenLabel(enabled: true), "Electronic lock, locked")

        let stale = bar(.locked, live: false).holding(false)
        XCTAssertEqual(stale.waitHint, .none)
        XCTAssertEqual(stale.spokenLabel(enabled: true), ControlsText.lockLastKnownFullLocked, "a stale state is the last known one")

        let unknown = bar(.unknown, live: false).holding(true)
        XCTAssertNil(unknown.target, "no confirmed state: no take-back")
        XCTAssertEqual(unknown.waitHint, .none)
        XCTAssertEqual(unknown.spokenLabel(enabled: true), ControlsText.lockSwitchUnavailable)
        XCTAssertEqual(bar(.unknown).holding(true).target, nil)
    }

    func testTheQueueSaysWhenItsTapHasGoneOut() {
        let q = LockTapQueue()
        XCTAssertFalse(q.isSent)
        XCTAssertTrue(q.request(confirmed: true, target: false, now: 0))
        XCTAssertFalse(q.isSent)
        q.sent()
        XCTAssertTrue(q.isSent)
        XCTAssertFalse(q.request(confirmed: true, target: true, now: 10), "a tap once it's out is refused")
        q.refused()
        XCTAssertFalse(q.isSent)
    }
}
