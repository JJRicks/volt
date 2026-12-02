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
        XCTAssertEqual(rig.forward.outcomes.last, .notConfirmed(feature: "lock", lastRead: nil))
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
        XCTAssertEqual(rig.forward.outcomes.last, .notConfirmed(feature: "lock", lastRead: 1))
        XCTAssertEqual(rig.lock.note, ControlsText.lockNotConfirmed)
    }

    func testASettingChangeIsConfirmedAndShown() {
        let rig = open()
        guard let cruise = rig.row("cruise_control") else { return XCTFail("no cruise control row") }
        XCTAssertEqual(cruise.kind, .toggle)
        XCTAssertEqual(cruise.options.map(\.value), [0, 1])
        XCTAssertEqual(cruise.current, 0)
        XCTAssertTrue(cruise.enabled)
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        XCTAssertEqual(rig.row("cruise_control")?.pendingValue, 1)
        XCTAssertEqual(rig.row("cruise_control")?.note, ControlsText.confirming)
        XCTAssertEqual(rig.row("energy_recovery")?.enabled, false, "one change at a time")
        rig.run(1)
        let done = rig.row("cruise_control")!
        XCTAssertEqual(done.current, 1)
        XCTAssertFalse(done.pending)
        XCTAssertEqual(done.note, ControlsText.resultConfirmed)
        // A choice: energy recovery's levels, with Android's labels.
        let ers = rig.row("energy_recovery")!
        XCTAssertEqual(ers.options.map(\.label), ["Off", "Low", "Medium", "High"])
        guard case .sent = rig.panel.change("energy_recovery", to: 60) else { return XCTFail("energy recovery refused") }
        rig.run(1)
        XCTAssertEqual(rig.row("energy_recovery")?.currentText, "Medium")
    }

    func testASettingIsRefusedWhileMoving() {
        let rig = open()
        rig.scene.speedRaw = 150
        rig.run(1)
        let cruise = rig.row("cruise_control")!
        XCTAssertTrue(cruise.enabled, "tappable: the tap explains (Android's parked-only rows)")
        XCTAssertEqual(rig.panel.change("cruise_control", to: 1), .refused(.moving, ControlsText.reasonMoving))
        XCTAssertEqual(rig.row("cruise_control")?.note, ControlsText.reasonMoving)
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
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
}
