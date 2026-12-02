// The DEBUG hardware sweep's launch: it connects to the scooter it picked (by the name the list shows, exactly one
// match), never to whatever auto_connect would pick, and auto_connect starts no connection of its own beside it.
#if DEBUG
import XCTest
import VoltKit
@testable import Volt

/// A Bluetooth stand-in that only ever gets as far as connecting (no scooter answers, nothing is sent).
private final class SweepConnectingTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private(set) var opens = 0
    var link: ScooterLink { fatalError("never ready") }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { nil }
    var advertisedPid: String? { nil }
    func open() { opens += 1; events?.transportConnecting() }
    func attach(_ session: Session) {}
    func shutdown() {}
}

final class HardwareSweepLaunchTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var transports: [UUID: SweepConnectingTransport] = [:]

    override func setUp() {
        suite = "volt-sweep-launch-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        transports = [:]
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func makeModel(sweep: Bool) -> AppModel {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { ManualScheduler() })
        model.sweepHoldsConnection = sweep
        model.makeTransport = { [unowned self] id, _ in
            let t = SweepConnectingTransport()
            self.transports[id] = t
            return t
        }
        return model
    }

    @discardableResult
    private func save(_ model: AppModel, _ address: String, name: String = "", pid: String = "25382") -> SavedScooter {
        let s = SavedScooter(name: name, peripheralID: UUID(), hardwareAddress: address, advertisedPid: pid)
        model.store.put(s)
        try? model.keys.save("860012345678", for: s.id)
        return s
    }

    func testOpeningTheAppForASweepNeverConnectsByItself() {
        let model = makeModel(sweep: true)
        let a = save(model, "02:00:00:00:00:01", name: "Commuter")
        model.select(a.id)
        XCTAssertTrue(model.autoConnect)
        XCTAssertNil(model.autoConnectOnOpen())
        XCTAssertNil(model.connection)
        XCTAssertTrue(transports.isEmpty, "no Bluetooth connection was started")
    }

    func testTheSweepConnectsToItsPickNotTheActiveScooter() {
        let model = makeModel(sweep: true)
        let a = save(model, "02:00:00:00:00:01", name: "Commuter")
        let b = save(model, "02:00:00:00:00:02", name: "Spare")
        model.select(a.id) // auto_connect would pick this one
        // Launch order either way: the root's auto_connect, then the sweep's start.
        XCTAssertNil(model.autoConnectOnOpen())
        let controller = HardwareSweepController(model: model, options: .init(mode: .list))
        controller.start(arguments: ["Volt", "-VoltHardwareSweep", "list", "-VoltSweepScooter", "Spare"])
        XCTAssertEqual(model.connection?.scooterID, b.id)
        XCTAssertNil(transports[a.id], "the active scooter was never connected")
        XCTAssertEqual(transports[b.id]?.opens, 1)
        // Coming back to the front later starts nothing new and keeps the sweep's connection.
        XCTAssertNil(model.autoConnectOnOpen())
        XCTAssertEqual(model.connection?.scooterID, b.id)
        XCTAssertEqual(transports[b.id]?.opens, 1)
        XCTAssertEqual(transports.count, 1)
    }

    func testWithoutASweepAutoConnectStillWorks() {
        let model = makeModel(sweep: false)
        let a = save(model, "02:00:00:00:00:01")
        model.select(a.id)
        XCTAssertEqual(model.autoConnectOnOpen(), .connecting(a.id))
    }

    func testThePickUsesTheShownNameAndExactlyOneMatch() {
        let model = makeModel(sweep: true)
        let named = save(model, "02:00:00:00:00:01", name: "Commuter")
        let unnamed = save(model, "02:00:00:00:00:02")
        let shown = { (s: SavedScooter) in model.displayName(s) }
        let saved = model.store.scooters
        let modelName = model.displayName(unnamed)
        XCTAssertFalse(modelName.isEmpty)
        XCTAssertEqual(try HardwareSweepController.pick(["-VoltSweepScooter", "Commuter"], saved: saved, shown: shown).get().id, named.id)
        // An unnamed scooter is shown (and picked) by its model name.
        XCTAssertEqual(try HardwareSweepController.pick(["-VoltSweepScooter", modelName], saved: saved, shown: shown).get().id, unnamed.id)
        // No match, or several, is refused with the choices.
        guard case .failure(let none) = HardwareSweepController.pick(["-VoltSweepScooter", "Nope"], saved: saved, shown: shown) else {
            return XCTFail("matched nothing yet picked")
        }
        XCTAssertTrue(none.words.contains("No saved scooter is shown as \"Nope\"") && none.words.contains("\"Commuter\""), none.words)
        save(model, "02:00:00:00:00:03", name: "Commuter")
        guard case .failure(let two) = HardwareSweepController.pick(["-VoltSweepScooter", "Commuter"], saved: model.store.scooters,
                                                                     shown: shown) else { return XCTFail("two matches yet picked") }
        XCTAssertTrue(two.words.contains("More than one"), two.words)
        // Several saved and no name: refused.
        guard case .failure(let several) = HardwareSweepController.pick([], saved: model.store.scooters, shown: shown) else {
            return XCTFail("picked one of several")
        }
        XCTAssertTrue(several.words.contains("-VoltSweepScooter"), several.words)
        // One saved and no name: that one.
        XCTAssertEqual(try HardwareSweepController.pick([], saved: [named], shown: shown).get().id, named.id)
    }
}
#endif
