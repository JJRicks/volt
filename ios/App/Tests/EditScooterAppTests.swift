// My scooters › Edit scooter (F3) in the app: the owner's model answer kept on any saved scooter (MainActivity.rememberModel)
// with the live connection's name and descriptor following, a default name following the answer, Save name for any
// scooter, and Release offered only on an owner's profile. A made-up scooter of a model Volt can't name (Model ID 39991)
// behind a simulated scooter on a ManualScheduler.

import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class EditTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "39991"
    private(set) var scooter: SimulatedScooter?
    let serial: String

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?, serial: String) {
        self.scheduler = scheduler; self.candidate = candidate; self.serial = serial
    }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: serial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

final class EditScooterAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var root: URL!
    private var scooter: SavedScooter!
    private let gt5 = ScooterModels.Choice.listed("GT5 Max")!

    override func setUp() {
        suite = "volt-edit-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-edit-\(UUID().uuidString)", isDirectory: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.makeTransport = { [unowned self] id, scheduler in
            let saved = self.model.store.scooter(id)
            return EditTransport(scheduler: scheduler as! ManualScheduler, candidate: ScooterCandidate(peripheralID: saved?.peripheralID ?? UUID()),
                                 serial: saved?.serial ?? "N3999100US0000001")
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: "39991", serial: "N3999100US0000001")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
        model.select(scooter.id)
        model.autoConnect = false
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    override func tearDown() {
        model.disconnect()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func connect() {
        model.connectScooterInPlace(scooter.id)
        clock.advance(3_000)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertEqual(model.connection?.phase, .ready)
    }

    /// Decision table rows 1, 3, 23: the answer names the scooter everywhere at once, the open connection included, and
    /// Not sure from Edit scooter clears it.
    func testTheAnswerNamesTheScooterAndItsLiveConnection() throws {
        connect()
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.title, L.genericScooter)
        XCTAssertEqual(ModelRegistry.modelName(c.session?.descriptor), "")
        model.rememberModel(scooter.id, gt5, cleared: false)
        XCTAssertEqual(model.store.scooter(scooter.id)?.ownerModel, "GT5 Max")
        XCTAssertEqual(model.displayName(model.store.scooter(scooter.id)!), "GT5 Max")
        XCTAssertEqual(model.rows().first?.model, "GT5 Max", "My scooters' model line")
        XCTAssertEqual(c.title, "GT5 Max", "Home's name follows at once")
        XCTAssertEqual(ModelRegistry.modelName(c.session?.descriptor), "GT5 Max")
        XCTAssertEqual(ModelRegistry.photo(model.homeDescriptor), ModelRegistry.photo(model.store.scooter(scooter.id)!.descriptor))
        XCTAssertFalse(ModelRegistry.photo(model.homeDescriptor).isEmpty, "pictured as a GT5 Max")
        // Not sure in a report keeps it; Not sure in Edit scooter clears it.
        model.rememberModel(scooter.id, .unsure, cleared: false)
        XCTAssertEqual(model.store.scooter(scooter.id)?.ownerModel, "GT5 Max")
        model.rememberModel(scooter.id, .unsure, cleared: true)
        XCTAssertEqual(model.store.scooter(scooter.id)?.ownerModel, "")
        XCTAssertEqual(c.title, L.genericScooter)
        XCTAssertEqual(ModelRegistry.modelName(c.session?.descriptor), "")
    }

    /// A connection that starts after the answer carries it from its first descriptor (Profile.descriptor).
    func testANewConnectionStartsWithTheAnswer() {
        model.rememberModel(scooter.id, gt5, cleared: false)
        connect()
        XCTAssertEqual(model.connection?.session?.ownerModel, "GT5 Max")
        XCTAssertEqual(model.connection?.title, "GT5 Max")
    }

    /// Row 19: the simulation never takes a saved scooter's answer.
    func testTheSimulationNeverTakesTheAnswer() {
        model.rememberModel(scooter.id, gt5, cleared: false)
        let c = model.startSimulation()
        clock.advance(3_000)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertEqual(c.session?.ownerModel, "")
        XCTAssertNotEqual(ModelRegistry.modelName(c.session?.descriptor), "GT5 Max")
        model.exitSimulation()
    }

    /// rememberModel's nameDefault: a name Volt chose (empty, or a restored one Android chose) follows the answer; a typed
    /// name stays.
    func testADefaultNameFollowsTheAnswerAndATypedOneStays() {
        var s = model.store.scooter(scooter.id)!
        s.name = "NAVEE scooter"; model.store.put(s)
        settings.set([scooter.id.uuidString: "{\"name_default\":true}"], forKey: AppBackupStorage.EXTRAS)
        model.rememberModel(scooter.id, gt5, cleared: false)
        XCTAssertEqual(model.store.scooter(scooter.id)?.name, "", "Android's own name follows the answer")
        XCTAssertEqual(model.displayName(model.store.scooter(scooter.id)!), "GT5 Max")
        s = model.store.scooter(scooter.id)!
        s.name = "Mine"; model.store.put(s)
        AppBackupStorage.nameTyped(defaults: settings, scooter.id)
        model.rememberModel(scooter.id, ScooterModels.Choice.listed("UT3 Max"), cleared: true)
        XCTAssertEqual(model.store.scooter(scooter.id)?.name, "Mine")
        XCTAssertEqual(model.store.scooter(scooter.id)?.ownerModel, "UT3 Max")
    }

    /// Rows 21-22: Save name trims, refuses a blank name, drops a restored name_default flag, and renames the open link.
    func testSaveNameForAnyScooter() {
        connect()
        settings.set([scooter.id.uuidString: "{\"name_default\":true}"], forKey: AppBackupStorage.EXTRAS)
        XCTAssertEqual(model.renameScooter(scooter.id, "   "), TextCatalog.string("more_scooters_enter_name"))
        XCTAssertEqual(model.store.scooter(scooter.id)?.name, "", "nothing saved")
        XCTAssertNil(model.renameScooter(scooter.id, "  Commuter "))
        XCTAssertEqual(model.store.scooter(scooter.id)?.name, "Commuter")
        XCTAssertFalse(AppBackupStorage.nameIsDefault(defaults: settings, scooter.id))
        XCTAssertEqual(model.connection?.title, "Commuter")
        XCTAssertNil(model.renameScooter(UUID(), "Gone"), "a scooter forgotten meanwhile: the sheet just closes")
    }

    /// Row 20: Release only on an owner's (role 0) profile (OwnerRelease.offered).
    func testReleaseOnlyForAnOwnersProfile() {
        XCTAssertTrue(model.releaseOffered(scooter.id))
        AppBackupStorage.setProfileRole(defaults: settings, scooter.id, role: 1)
        XCTAssertFalse(model.releaseOffered(scooter.id))
        AppBackupStorage.setProfileRole(defaults: settings, scooter.id, role: 0)
        XCTAssertTrue(model.releaseOffered(scooter.id))
    }

    /// Row 14: Forget takes the answer with the scooter.
    func testForgetTakesTheAnswer() {
        model.rememberModel(scooter.id, gt5, cleared: false)
        model.store.remove(scooter.id)
        model.store.put(SavedScooter(id: scooter.id, hardwareAddress: "02:00:00:00:00:03", advertisedPid: "39991"))
        XCTAssertEqual(model.store.scooter(scooter.id)?.ownerModel, "", "added again: no answer")
    }
}
