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
        XCTAssertEqual(cruise.confirmations, 0)
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        XCTAssertEqual(rig.row("cruise_control")?.pendingValue, 1)
        XCTAssertEqual(rig.row("cruise_control")?.note, ControlsText.confirming)
        XCTAssertEqual(rig.row("energy_recovery")?.enabled, false, "one change at a time")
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
        XCTAssertTrue(cruise.enabled, "tappable: the tap explains (Android's parked-only rows)")
        XCTAssertEqual(rig.panel.change("cruise_control", to: 1), .refused(.moving, ControlsText.reasonMoving))
        XCTAssertEqual(rig.row("cruise_control")?.note, ControlsText.reasonMoving)
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
        // The refusal drops once a status arrives more than RESULT_CHIP_MS after it (Android's resultChip).
        rig.run(2)
        XCTAssertEqual(rig.row("cruise_control")?.note, ControlsText.reasonMoving, "still within 4 s")
        rig.run(4)
        XCTAssertNil(rig.row("cruise_control")?.note)
    }

    func testResultNotesFollowAndroidsChipRule() {
        let rig = open()
        // A failure: Not confirmed, kept while the session is down, cleared by the reconnect's new session.
        rig.scene.scooter.appliesChanges = false
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        rig.run(8)
        XCTAssertEqual(rig.forward.outcomes.last, .notConfirmed(feature: "cruise_control", lastRead: 0))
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

    func testARowKeepsItsDescriptionBesideItsNote() {
        let rig = open()
        let expiry = rig.row("lock_expiry")!
        XCTAssertEqual(expiry.about, "Stays locked when off; know PIN.")
        rig.scene.speedRaw = 150
        rig.run(1)
        _ = rig.panel.change("lock_expiry", to: expiry.options.first { $0.value != expiry.current }!.value)
        let refused = rig.row("lock_expiry")!
        XCTAssertNotNil(refused.note)
        XCTAssertEqual(refused.about, "Stays locked when off; know PIN.", "the PIN warning stays")
    }

    func testScheduledChargingIsNeverOffered() throws {
        let rig = open()
        XCTAssertNil(rig.row("timed_charging"), "not on the iPhone page until ChargeScheduleController is ported")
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

    /// #693 r3: a slide that curves up or down before the finger lifts still asks for the side it ends on (Android's
    /// ACTION_UP applies any gesture whose dragging flag was set); one that never became a slide still asks nothing.
    func testACurvedSlideKeepsItsDecisionFromTheStart() {
        let rig = open()
        let width: Float = 361
        let bar = rig.lock
        XCTAssertEqual(bar.target, false, "locked: a slide unlocks")
        // It went sideways first (a slide), then curved: more vertical than sideways by release.
        XCTAssertTrue(LockBarGesture.becomesSlide(bar, dx: -40, dy: 5))
        XCTAssertNil(LockBarGesture.dragEnd(bar, dx: -60, dy: 90, x: 20, width: width), "judged at release alone, it snaps back")
        XCTAssertEqual(LockBarGesture.dragEnd(bar, slid: true, dx: -60, dy: 90, x: 20, width: width), false,
                       "a slide from its start: released on the unlocked side, it unlocks")
        XCTAssertNil(LockBarGesture.dragEnd(bar, slid: true, dx: -10, dy: 90, x: 300, width: width),
                     "released back on the locked side: nothing to ask")
        // A gesture that was vertical from the start never became a slide.
        XCTAssertFalse(LockBarGesture.becomesSlide(bar, dx: -6, dy: 40))
        XCTAssertNil(LockBarGesture.dragEnd(bar, slid: false, dx: -60, dy: 90, x: 20, width: width))
        // Nothing while a tap can ask nothing (offline), slid or not.
        let offline = ControlPanel.Snapshot.empty.lock
        XCTAssertFalse(LockBarGesture.becomesSlide(offline, dx: -60, dy: 0))
        XCTAssertNil(LockBarGesture.dragEnd(offline, slid: true, dx: -60, dy: 0, x: 20, width: width))
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
    }

    /// #695 r1: the slide flag lives only as long as its gesture's own state. A slide, then a cancel (the GestureState
    /// resets, without an end), then a vertical drag from the same start point: no request. A slide that curves at the
    /// end still asks, whether SwiftUI resets the state before or after the end.
    func testACancelledSlideNeverCarriesIntoTheNextGesture() {
        let rig = open()
        let width: Float = 361
        let geometry = LockSliderGeometry(width: width, height: 64)
        let bar = rig.lock
        var memory = LockSlideMemory()
        // A slide from x 330 toward the unlocked side...
        var first = LockDrag()
        first.move(dx: -40, dy: 4, x: 290, geometry: geometry, bar: bar)
        XCTAssertTrue(first.dragging)
        memory.follow(first)
        XCTAssertTrue(memory.slid)
        // ...cancelled: the gesture's state resets, and no end comes.
        memory.follow(LockDrag())
        XCTAssertFalse(memory.slid)
        // A vertical drag from the same start point (x 330), released on the unlocked side: nothing.
        var second = LockDrag()
        second.move(dx: -3, dy: 60, x: 327, geometry: geometry, bar: bar)
        second.move(dx: -310, dy: 400, x: 20, geometry: geometry, bar: bar)
        XCTAssertFalse(second.dragging, "vertical from the start: never a slide")
        memory.follow(second)
        XCTAssertNil(memory.release(bar, live: second, dx: -310, dy: 400, x: 20, width: width))
        XCTAssertNil(memory.release(bar, live: LockDrag(), dx: -310, dy: 400, x: 20, width: width))
        // A slide that curves at the end asks for the side it ends on: state read live, or mirrored before a reset.
        var curved = LockDrag()
        curved.move(dx: -40, dy: 4, x: 290, geometry: geometry, bar: bar)
        curved.move(dx: -300, dy: 380, x: 30, geometry: geometry, bar: bar)
        var mirrored = LockSlideMemory()
        mirrored.follow(curved)
        XCTAssertEqual(LockSlideMemory().release(bar, live: curved, dx: -300, dy: 380, x: 30, width: width), false)
        XCTAssertEqual(mirrored.release(bar, live: LockDrag(), dx: -300, dy: 380, x: 30, width: width), false)
        XCTAssertTrue(rig.scene.scooter.changes.isEmpty)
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
}
