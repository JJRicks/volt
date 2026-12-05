// Developer options › Simulated model on the protocol-level simulator: the scene answers as the chosen model (its
// advertised ID and serial region), every setting where that model's variant reads it (ScooterSimulation.conform), a
// change kept the same way, its drive modes named as Volt names them, and its current-sign fact. Over a real Session
// (no radio), as the app connects to it.
import XCTest
@testable import VoltKit

final class SimulatedModelTests: XCTestCase {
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
        func run(_ seconds: Int) { for _ in 0..<seconds { scene.step(); clock.advance(1_000) } }
        func row(_ key: String) -> ControlPanel.Row? { panel.snapshot().sections.flatMap(\.rows).first { $0.key == key } }
    }

    private func open(_ entry: SimulatorModels.Entry?) -> Rig {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock, charge: .start, model: entry)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: scene.advertisedPid,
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

    private func entry(_ label: String) throws -> SimulatorModels.Entry {
        try XCTUnwrap(SimulatorModels.entries.first { $0.label == label }, label)
    }

    /// The GT3 Max (US) end to end: the session takes the model's rules, every control it has reads a value it offers
    /// from that model's own offsets, a change to one is confirmed by that readback, its four drive modes are Volt's
    /// names, and its current reads unsigned (0x79 answers 254, as its owner's capture).
    func testAGt3MaxAnswersAsAGt3MaxEndToEnd() throws {
        let gt3 = try entry("GT3 Max (US)")
        let rig = open(gt3)
        XCTAssertEqual(rig.scene.advertisedPid, "24182")
        XCTAssertEqual(SimulatorModels.signature(rig.session.descriptor), SimulatorModels.signature(gt3.descriptor),
                       "the session resolves the model's own rules")
        let d = gt3.descriptor
        var ownOffsets: [String] = []
        for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
            guard let v = SimulatedModel.ordinaryVariant(f.key, d) ?? SimulatedModel.tryVariant(f.key, d), v.readable else { continue }
            let read = v.read(rig.session.status)
            XCTAssertNotNil(read, f.key + " reads back")
            if let read { XCTAssertTrue(v.allows(read), "\(f.key) reads \(read), which the GT3 Max offers") }
            if v.decode != .ut5Feature { ownOffsets.append(f.key) }
        }
        XCTAssertFalse(ownOffsets.isEmpty, "the GT3 Max reads some control at its own offset")
        // A change to one of them, then its readback.
        let key = try XCTUnwrap(ownOffsets.first { k in
            guard let row = rig.row(k), row.enabled, let current = row.current else { return false }
            return row.options.contains { $0.value != current }
        }, "a writable control at the model's own offset")
        let row = try XCTUnwrap(rig.row(key))
        let target = try XCTUnwrap(row.options.first { $0.value != row.current }).value
        guard case .sent = rig.panel.change(key, to: target) else { return XCTFail("\(key) refused") }
        rig.run(2)
        XCTAssertEqual(rig.forward.outcomes.last, .confirmed(feature: key, value: target))
        XCTAssertEqual(rig.row(key)?.current, target, "kept where the model reads it")
        // Drive modes: Walk, the low mode, Sport and 5, named as Volt names the GT3 Max's codes; it starts in Sport.
        XCTAssertEqual(rig.scene.driveModes, [11, 2, 3, 5])
        XCTAssertEqual(rig.scene.driveMode, 3)
        rig.scene.driveMode = 5
        rig.run(2)
        let product = ModelRegistry.driveModeLabelProduct(rig.session.descriptor)
        XCTAssertEqual(rig.session.telemetry.number("driving_mode"), 5)
        XCTAssertTrue(SimulatedModel.driveModeName(d, 5).hasPrefix(Telemetry.drivingModeLabel(productId: product, code: 5)),
                      "the reading's own name for code 5 (with its code where another shares it)")
        for code in rig.scene.driveModes {
            let name = SimulatedModel.driveModeName(d, code)
            XCTAssertFalse(name.isEmpty)
            XCTAssertFalse(name.contains("raw"), "\(code) is named: \(name)")
        }
        rig.scene.driveMode = 7
        XCTAssertEqual(rig.scene.driveMode, 5, "a code the model doesn't offer is refused")
        // Unsigned current.
        XCTAssertFalse(rig.scene.signedCurrent)
        XCTAssertEqual(rig.scene.scooter.replies[.batteryExtra]?.last, 254)
        XCTAssertEqual(rig.scene.currentField & 0x8000_0000, 0, "a magnitude only")
    }

    /// Two codes one name get the code too (MoreScreen.driveModeName), so the choices differ.
    func testDriveModeNamesAreDistinct() throws {
        for e in SimulatorModels.entries {
            let names = SimulatorModels.driveModes(e.descriptor).map { SimulatedModel.driveModeName(e.descriptor, $0) }
            XCTAssertEqual(Set(names).count, names.count, e.label + ": " + names.joined(separator: ", "))
        }
    }

    /// The UT5 MAX simulator as it always was: no model chosen changes nothing (the plain scene never conforms), and
    /// conforming its status to the UT5 MAX's own rules would move only the lock duration, which it holds at 0 where the
    /// row offers 1-3 (Android's simulation starts at 3).
    func testTheUt5MaxSimulatorIsUnchanged() {
        let plain = SimulationScene(scheduler: ManualScheduler(), charge: .start)
        XCTAssertEqual(plain.advertisedPid, SimulationScene.advertisedPid)
        XCTAssertNil(plain.model)
        XCTAssertTrue(plain.signedCurrent)
        var status = plain.scooter.replies[.vehicle]!
        let before = status
        SimulatedModel.conform(&status, DeviceDescriptor.of(serial: SimulationScene.serial, advertisedPid: SimulationScene.advertisedPid,
                                                             advertisedWallMs: 1))
        let moved = (0..<status.count).filter { status[$0] != before[$0] }
        XCTAssertEqual(moved, [ScooterCommands.feature("lock_expiry")!.payloadOffset + 1])
        XCTAssertEqual(plain.scooter.replies[.vehicle], before, "the plain scene's own status is untouched")
        XCTAssertNotNil(plain.scooter.replies[.firmware], "the UT5 MAX simulator still reports its firmware")
        XCTAssertEqual(String(SimulatedModel.serial(SimulatorModels.find(nil, nil)).prefix(8)), "N2538000")
    }

    /// Every entry opens a ready session whose rules are that entry's, with every control it has reading a value it offers.
    func testEveryEntryOpensWithItsOwnRules() {
        for e in SimulatorModels.entries {
            let rig = open(e)
            XCTAssertEqual(SimulatorModels.signature(rig.session.descriptor), SimulatorModels.signature(e.descriptor), e.label)
            XCTAssertEqual(rig.session.descriptor.region, e.descriptor.region, e.label)
            XCTAssertNil(rig.session.descriptor.firmware.meter, e.label + " reports no firmware (DeviceDescriptor.simulated's none)")
            for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
                guard let v = SimulatedModel.ordinaryVariant(f.key, e.descriptor) ?? SimulatedModel.tryVariant(f.key, e.descriptor),
                      v.readable, let read = v.read(rig.session.status) else { continue }
                XCTAssertTrue(v.allows(read), "\(e.label) \(f.key) reads \(read)")
            }
        }
    }

    /// #861 round 1: a model with no charge limit reports none (no UT5 MAX 80% left in its status) and charges to 100.
    func testANoLimitModelReportsNoChargeLimit() throws {
        let gt3 = try entry("GT3 Max (US)")
        let rig = open(gt3)
        XCTAssertFalse(rig.scene.chargeLimitModel)
        XCTAssertEqual(rig.scene.scooter.replies[.vehicle]?[32], 0)
        XCTAssertEqual(rig.scene.limit, 100)
        // #865 round 1: no reading at all, never a supplied 0% (ScooterSimulation puts no charge_limit_percent sample).
        XCTAssertNil(rig.session.telemetry.metric("charge_limit_percent")?.numericValue)
        XCTAssertEqual(open(nil).session.telemetry.number("charge_limit_percent"), 80, "the UT5 MAX simulator still reads its limit")
        for e in SimulatorModels.entries {
            let scene = SimulationScene(scheduler: ManualScheduler(), charge: .start, model: e)
            if !scene.chargeLimitModel { XCTAssertEqual(scene.scooter.replies[.vehicle]?[32], 0, e.label) }
        }
        XCTAssertEqual(SimulationScene(scheduler: ManualScheduler(), charge: .start).scooter.replies[.vehicle]?[32], 80,
                       "the UT5 MAX simulator keeps its limit")
    }

    /// #861 round 1: the drive mode is the scene's own (ScooterSimulation.driveMode), sent in the home report; on a model
    /// other than the UT5 MAX it never moves a settings byte (status byte 1 is Acceleration on the UT3 and K group).
    func testDriveModeNeverMovesAnotherModelsSettings() throws {
        for e in SimulatorModels.entries where !e.pid.isEmpty {
            let scene = SimulationScene(scheduler: ManualScheduler(), charge: .start, model: e)
            let before = scene.scooter.replies[.vehicle]
            for code in scene.driveModes {
                scene.driveMode = code
                XCTAssertEqual(scene.driveMode, code, e.label)
                XCTAssertEqual(scene.homeReport()[2], UInt8(code), e.label)
                XCTAssertEqual(scene.scooter.replies[.vehicle], before, e.label + ": the settings stay")
            }
        }
        // The UT5 MAX simulator's settings byte 1 is its drive mode, as before.
        let ut5 = SimulationScene(scheduler: ManualScheduler(), charge: .start)
        ut5.driveMode = SimulationScene.walk
        XCTAssertEqual(ut5.scooter.replies[.vehicle]?[2], UInt8(SimulationScene.walk))
        XCTAssertEqual(ut5.homeReport()[2], UInt8(SimulationScene.walk))
    }

    /// #861 round 1: an unsigned model's generated ride history reads magnitudes, as its live readings do.
    func testAnUnsignedModelsHistoryHasNoNegativePower() throws {
        let rig = open(try entry("GT3 Max (US)"))
        rig.scene.locked = false
        rig.scene.scene = .riding
        rig.run(60)
        let values = stride(from: 0.0, through: 600, by: 1).flatMap { at in
            ["power_w", "current_a"].map { rig.scene.historyValue($0, base: 0, fraction: 0, secondsBefore: at) }
        }
        XCTAssertFalse(values.isEmpty)
        XCTAssertTrue(values.allSatisfy { $0 >= 0 }, "\(values.filter { $0 < 0 }.prefix(3))")
        // A signed model's regen still reads negative.
        let ut5 = open(nil)
        ut5.scene.locked = false
        ut5.scene.scene = .riding
        ut5.run(60)
        XCTAssertTrue(stride(from: 0.0, through: 600, by: 1).contains { ut5.scene.historyValue("power_w", base: 0, fraction: 0, secondsBefore: $0) < 0 })
    }

    /// #861 round 1: the simulation's dashboard gets the chosen model's Setting tiles (its rules), not the release pair a
    /// simulated (never "identified") descriptor would get.
    func testTheSimulationsSettingTilesAreTheModelsOwn() throws {
        let gt3 = try entry("GT3 Max (US)").descriptor
        XCTAssertEqual(ModelTiles.settingTiles(gt3), ModelTiles.defaultTiles, "Android's rule: simulated is unidentified")
        let tiles = ModelTiles.simulationSettingTiles(gt3)
        XCTAssertEqual(tiles, ModelTiles.pick(gt3, false))
        for id in tiles { XCTAssertTrue(ModelTiles.offered(String(id.dropFirst("feature:".count)), gt3), id) }
        XCTAssertEqual(ModelTiles.simulationSettingTiles(nil), ModelTiles.defaultTiles)
        let ut5 = DeviceDescriptor.of(serial: SimulationScene.serial, advertisedPid: SimulationScene.advertisedPid, advertisedWallMs: 1)
        XCTAssertEqual(ModelTiles.simulationSettingTiles(ut5), ModelTiles.settingTiles(ut5), "the UT5 MAX simulator as before")
    }

    /// #865 round 1: a simulated model switch moves tiles still on the last model's pick (or the release pair) to the new
    /// model's, the release pair included; tiles the owner changed stay.
    func testTheSimulationsTilesFollowAModelSwitch() {
        let config = DashboardConfig(store: MemoryDashboardStore(), profileId: "simulation", expanded: false, modelTiles: ModelTiles.defaultTiles)
        let shortcuts = config.widgets.filter { $0.type == "shortcuts" }
        XCTAssertFalse(shortcuts.isEmpty)
        let first = ["feature:cruise_control", "feature:headlight"], second = ["feature:energy_recovery", "feature:turn_sound"]
        XCTAssertTrue(config.followModelTiles(first, from: ModelTiles.defaultTiles))
        XCTAssertTrue(shortcuts.allSatisfy { $0.quickActions == first })
        XCTAssertTrue(config.followModelTiles(second, from: first), "the last model's pick follows")
        XCTAssertTrue(shortcuts.allSatisfy { $0.quickActions == second })
        XCTAssertTrue(config.followModelTiles(ModelTiles.defaultTiles, from: second), "back to the release pair too")
        XCTAssertTrue(shortcuts.allSatisfy { $0.quickActions == ModelTiles.defaultTiles })
        shortcuts[0].quickActions = ["feature:display_units"]
        XCTAssertFalse(config.followModelTiles(ModelTiles.defaultTiles, from: first), "no change of model, nothing moves")
        _ = config.followModelTiles(first, from: ModelTiles.defaultTiles)
        XCTAssertEqual(shortcuts[0].quickActions, ["feature:display_units"], "the owner's own tiles stay")
    }
}
