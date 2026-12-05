// Release this scooter in the command log, through the app's wiring (AppModel+Diagnostics' onCommand): each way a release
// ends is written as BleController logs it (OwnerRelease.KEY, SET by the user, the outcome, a rejection's status, the
// time since the send; never a value or a frame), and a release the connection's gate refuses is logged REFUSED with
// its reason. Against the connection double (a simulated scooter behind a stand-in transport, ManualScheduler). No
// radio, synthetic keys only.

import XCTest
import VoltBLE
import VoltKit
@testable import Volt

private let testKey = "860012345678"

private final class ReleaseLogTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler; self.candidate = candidate
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
    }
    var link: ScooterLink { scooter }
    var isSimulated: Bool { false }
    var lastDrop: LinkDrop? { nil }
    func open() {
        if scooter.closed { scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler) }
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter.session = session }
    func shutdown() {}
}

final class ReleaseCommandLogTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: ReleaseLogTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    /// This test's own rides, history and diagnostics folders (the command log among them), removed afterwards.
    private var root: URL!
    /// Only this test's release events count.
    private var startWallMs: Int64 = 0

    override func setUp() {
        suite = "volt-release-log-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.makeTransport = { [unowned self] _, _ in
            if let t = self.transport { return t }
            let t = ReleaseLogTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
        startWallMs = Int64(Date().timeIntervalSince1970 * 1000) - 1
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func connect() throws -> ScooterConnection {
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let c = try XCTUnwrap(model.connect(scooter.id))
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        transport.scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        return c
    }

    /// Runs the main queue until everything posted before now has run, 30 s at most.
    private func flushMain() {
        var drained = false
        DispatchQueue.main.async { drained = true }
        let end = Date().addingTimeInterval(30)
        while !drained && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// This test's release events in the app's command log.
    private func releaseEvents() -> [CommandLog.Command] {
        model.commandLog.snapshot().compactMap { record -> CommandLog.Command? in
            guard case .command(let c) = record, c.key == OwnerRelease.KEY, c.wallMs >= startWallMs else { return nil }
            return c
        }
    }

    func testAConfirmedReleaseIsLoggedAsAnAck() throws {
        _ = try connect()
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        clock.advance(500); flushMain()
        XCTAssertEqual(outcome, .RELEASED)
        let events = releaseEvents()
        XCTAssertEqual(events.count, 1)
        let c = try XCTUnwrap(events.first)
        XCTAssertEqual(c.kind, .SET)
        XCTAssertEqual(c.origin, .user)
        XCTAssertEqual(c.outcome, .ACK)
        XCTAssertEqual(c.code, -1)
        XCTAssertNil(c.value)
        XCTAssertNil(c.read)
        XCTAssertTrue((0...500).contains(c.elapsedMs), "\(c.elapsedMs)")
        // Its session header went first, as for every logged change (BleController.commandSession).
        let records = model.commandLog.snapshot()
        let at = try XCTUnwrap(records.lastIndex { if case .command(let e) = $0 { return e == c } else { return false } })
        XCTAssertTrue(records[..<at].contains { if case .session = $0 { return true } else { return false } })
    }

    func testARejectedAndAnUnansweredReleaseAreLoggedWithTheirOutcomes() throws {
        _ = try connect()
        transport.scooter.releaseStatus = 3
        var outcome: OwnerRelease.Outcome?
        model.release(scooter.id) { outcome = $0 }
        clock.advance(500); flushMain()
        XCTAssertEqual(outcome, .REJECTED)
        XCTAssertEqual(releaseEvents().map(\.outcome), [.REJECTED])
        XCTAssertEqual(releaseEvents().last?.code, 3)
        transport.scooter.releaseStatus = nil
        model.release(scooter.id) { outcome = $0 }
        clock.advance(Session.changeTimeoutMs + 200); flushMain()
        XCTAssertEqual(outcome, .NOT_CONFIRMED)
        XCTAssertEqual(releaseEvents().map(\.outcome), [.REJECTED, .TIMEOUT])
        XCTAssertNil(releaseEvents().last?.value)
    }

    func testAReleaseTheConnectionRefusesIsLoggedWithItsReason() throws {
        let c = try connect()
        var first: OwnerRelease.Outcome?, second: OwnerRelease.Outcome?
        // The scooter moving: the gate's reason (MOVING), as BleController.refused logs it.
        transport.scooter.push(0x92, [0, 0, 1, 40, 0]); clock.advance(100)
        c.releaseOwner { first = $0 }
        flushMain()
        XCTAssertEqual(first, .NOT_SENT)
        var refused = try XCTUnwrap(releaseEvents().last)
        XCTAssertEqual(refused.outcome, .REFUSED)
        XCTAssertEqual(refused.reason, .moving)
        XCTAssertEqual(refused.elapsedMs, -1)
        XCTAssertNil(refused.value)
        // A second release while the first is still out: refused (BUSY) and logged, the first goes on.
        transport.scooter.push(0x92, [0, 0, 0, 0, 0]); clock.advance(100)
        transport.scooter.releaseStatus = nil
        first = nil
        c.releaseOwner { first = $0 }
        c.releaseOwner { second = $0 }
        flushMain()
        XCTAssertEqual(second, .NOT_SENT)
        XCTAssertNil(first)
        refused = try XCTUnwrap(releaseEvents().last)
        XCTAssertEqual(refused.outcome, .REFUSED)
        XCTAssertEqual(refused.reason, .busy)
        XCTAssertEqual(releaseEvents().count, 2, "the first release's own end isn't in yet")
    }
}
