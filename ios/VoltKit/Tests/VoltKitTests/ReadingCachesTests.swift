// The answers kept between readings (Dec 3 2026) are the answers made afresh: Session.descriptor, ModelRegistry.resolve,
// PrefsRegistry.index, ChargeProgressTracker's inferred start age, and the decisions ControlPanel reads once per
// snapshot. Each is checked against a fresh computation on the same input stream, at every step.
import XCTest
@testable import VoltKit

final class ReadingCachesTests: XCTestCase {
    private struct Rig {
        let clock: ManualScheduler
        let scene: SimulationScene
        let session: Session
        let panel: ControlPanel
    }

    private func open() -> Rig {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        let panel = ControlPanel()
        panel.attach(session)
        scene.scooter.session = session
        session.linkReady()
        return Rig(clock: clock, scene: scene, session: session, panel: panel)
    }

    /// Session.descriptor as it was made before it was kept: from the serial, the advertisement and this session's
    /// firmware readings, every time.
    private func freshDescriptor(_ s: Session) -> DeviceDescriptor {
        let t = s.telemetry
        let fw = DeviceDescriptor.Firmware(meter: t.metric("meter_version")?.value, controller: t.metric("controller_version")?.value,
                                           bms: t.metric("battery_version")?.value, screen: t.metric("screen_version")?.value,
                                           uwb: t.metric("uwb_version")?.value, observedMs: t.metric("meter_version")?.updatedMs ?? -1)
        return DeviceDescriptor.of(serial: s.serial, advertisedPid: s.identity.advertisedPid,
                                   advertisedWallMs: s.identity.advertisedPid.isEmpty ? 0 : 1, firmware: fw, firmwareThisSession: fw.any,
                                   transport: s.identity.transport, role: 0)
    }

    func testTheDescriptorIsAlwaysTheOneItsInputsMake() {
        let rig = open()
        var firmwareSeen = false
        for second in 0..<90 {
            XCTAssertEqual(rig.session.descriptor, freshDescriptor(rig.session), "second \(second)")
            firmwareSeen = firmwareSeen || rig.session.descriptor.firmware.any
            rig.scene.step(); rig.clock.advance(1_000)
        }
        XCTAssertTrue(firmwareSeen, "the stream reached the firmware read, so the kept descriptor was replaced at least once")
        // The link drops and comes back: a new state, the same inputs.
        rig.session.linkLost()
        XCTAssertEqual(rig.session.descriptor, freshDescriptor(rig.session))
    }

    func testEveryRowIsMadeFromTheSessionsOwnDecision() {
        let rig = open()
        for second in 0..<60 {
            rig.scene.step(); rig.clock.advance(1_000)
            let snapshot = rig.panel.snapshot()
            XCTAssertFalse(snapshot.sections.isEmpty)
            for row in snapshot.sections.flatMap(\.rows) where row.kind != .experimental {
                let decision = rig.session.decision(row.key)
                XCTAssertEqual(row.options.map(\.value), ControlPanel.offered(decision), "\(row.key) at second \(second)")
                XCTAssertEqual(row.options.map(\.label), ControlPanel.offered(decision).map { decision.label($0) }, row.key)
                if let reported = decision.current { XCTAssertEqual(row.current, reported, "\(row.key) at second \(second)") }
            }
            XCTAssertEqual(snapshot, rig.panel.snapshot(), "a second look at the same moment is the same snapshot")
        }
    }

    func testResolveAnswersAsAfreshWhicheverIdentityCameBefore() {
        let identities = [
            DeviceIdentity(serial: "N25380000000US001", advertisedPid: "25382"),
            DeviceIdentity(serial: nil, advertisedPid: "2213"),
            DeviceIdentity(serial: nil, advertisedPid: "27361"),
            DeviceIdentity(serial: nil, advertisedPid: "27681"),
            DeviceIdentity(serial: nil, advertisedPid: "2435"),
            DeviceIdentity(serial: "N24170000000EU001", advertisedPid: "25382"),
            DeviceIdentity(serial: nil, advertisedPid: nil),
            DeviceIdentity(serial: nil, advertisedPid: "99999"),
            DeviceIdentity(serial: nil, advertisedPid: "25382", transport: .exo),
            DeviceIdentity(serial: nil, advertisedPid: "25382", transport: .unverified),
        ]
        for round in 0..<3 {
            for (i, d) in identities.enumerated() {
                XCTAssertEqual(ModelRegistry.resolve(d), ModelRegistry.resolveAfresh(d), "identity \(i), round \(round)")
                XCTAssertEqual(ModelRegistry.resolve(d), ModelRegistry.resolveAfresh(d), "identity \(i) asked twice")
            }
        }
    }

    func testPrefsIndexAnswersAsAfresh() {
        var names: [(String, String)] = []
        for rule in PrefsRegistry.rules {
            names.append((rule.namespace, rule.key))
            names.append((rule.namespace, rule.key + "12345678-1234-1234-1234-123456789abc"))
            names.append((rule.namespace, rule.key + "12345678-1234-1234-1234-123456789abc_2"))
        }
        names.append(("app", "no_such_setting"))
        names.append(("no_such_namespace", "theme"))
        for round in 0..<2 {
            for (namespace, key) in names {
                XCTAssertEqual(PrefsRegistry.index(namespace, key), PrefsRegistry.indexAfresh(namespace, key), "\(namespace)/\(key), round \(round)")
            }
        }
    }

    /// Every field of a Progress, NaN equal to NaN.
    private func same(_ a: ChargeProgressTracker.Progress?, _ b: ChargeProgressTracker.Progress?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        let pairs = [(a.ageMinutes, b.ageMinutes), (a.startSoc, b.startSoc), (a.levelMinutes, b.levelMinutes),
                     (a.peakAmps, b.peakAmps), (a.lowMinutes, b.lowMinutes)]
        return a.startObserved == b.startObserved && a.ageInferred == b.ageInferred
            && pairs.allSatisfy { $0.0.bitPattern == $0.1.bitPattern || ($0.0.isNaN && $0.1.isNaN) }
    }

    func testTheInferredStartAgeIsTheOneAFreshTrackerInfers() {
        // A charge Volt didn't see begin (so its age is inferred), long enough to thin its samples (120 kept), with a
        // pause in the readings, then an unplug and, past the start grace, a second charge it didn't see begin either.
        // The first charge's current first runs flat like an old charge's, then decays like a young one's, so the
        // inferred start age changes as samples come in: a kept answer that outlived its samples would show.
        struct Step { let charging: Bool; let soc: Double; let amps: Double; let ms: Int64 }
        let decay = Ut5MaxStockPackModel.DECAY_DISPLAY, tau = Ut5MaxStockPackModel.TAU_MINUTES
        var steps: [Step] = []
        var ms: Int64 = 1_000
        let firstStart = ms
        for i in 0..<400 {
            let minutes = Double(ms - firstStart) / 60_000
            let amps = i < 40 ? 2.0 : 2 * (1 + decay * exp(-(minutes - 20) / tau))
            steps.append(Step(charging: true, soc: min(100, 40 + Double(i) / 8), amps: amps, ms: ms))
            ms += i == 200 ? 600_000 : 30_000
        }
        steps.append(Step(charging: false, soc: 90, amps: 0, ms: ms)); ms += ChargeProgressTracker.START_GRACE_MS + 60_000
        let secondStart = ms
        for i in 0..<60 { steps.append(Step(charging: true, soc: 90 + Double(i) / 10, amps: 2.0 - Double(i) / 100, ms: ms)); ms += 30_000 }

        let kept = ChargeProgressTracker()
        var firstAges = Set<Int>()
        for (n, step) in steps.enumerated() {
            kept.observe("p", step.charging, step.soc, step.amps, step.ms, step.ms)
            let asked = kept.progress("p", step.ms)
            let fresh = ChargeProgressTracker()
            for earlier in steps[...n] { fresh.observe("p", earlier.charging, earlier.soc, earlier.amps, earlier.ms, earlier.ms) }
            XCTAssertTrue(same(asked, fresh.progress("p", step.ms)), "step \(n)")
            if n < 400, let asked, asked.ageInferred {
                firstAges.insert(Int(((asked.ageMinutes - Double(step.ms - firstStart) / 60_000) * 1000).rounded()))
            }
            // Asked again later with no new frame: the same as a fresh tracker asked then.
            XCTAssertTrue(same(kept.progress("p", step.ms + 10_000), fresh.progress("p", step.ms + 10_000)), "step \(n), later")
        }
        XCTAssertGreaterThanOrEqual(firstAges.count, 2, "the first charge's inferred start age changed as samples came in: \(firstAges.sorted())")
        let last = kept.progress("p", ms)
        XCTAssertTrue(last?.ageInferred ?? false, "the second charge's age is inferred too")
        XCTAssertGreaterThan(last?.ageMinutes ?? 0, Double(ms - secondStart) / 60_000 - 1e-9)
    }
}
