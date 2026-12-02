// Launch and navigation, as Android's: Home for the active scooter (ScooterProfiles.active), auto_connect (on by
// default) running BleController.connectLast's rules when the app opens, and the switcher making a scooter active.

import XCTest
import VoltKit
@testable import Volt

/// A Bluetooth stand-in that only ever gets as far as connecting (no scooter answers, nothing is sent).
private final class ConnectingTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private(set) var opens = 0
    /// When set, CoreBluetooth reports this instead of connecting (off, not allowed, unsupported).
    var unavailable: BluetoothAvailability?
    var link: ScooterLink { fatalError("never ready") }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { nil }
    var advertisedPid: String? { nil }
    func open() {
        opens += 1
        if let unavailable { events?.transportUnavailable(unavailable) } else { events?.transportConnecting() }
    }
    func attach(_ session: Session) {}
    func shutdown() {}
}

final class NavigationTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var transports: [UUID: ConnectingTransport] = [:]
    /// The saved list and Keychain, shared by every model a test makes (a relaunch reads the same ones).
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!
    /// What every new transport reports (nil: it connects).
    private var bluetooth: BluetoothAvailability?

    override func setUp() {
        suite = "volt-nav-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        transports = [:]
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        bluetooth = nil
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func makeModel() -> AppModel {
        let model = AppModel(storage: storage, secrets: secrets, settings: settings,
                             makeScheduler: { ManualScheduler() })
        model.makeTransport = { [unowned self] id, _ in
            let t = ConnectingTransport()
            t.unavailable = self.bluetooth
            self.transports[id] = t
            return t
        }
        return model
    }

    @discardableResult
    private func save(_ model: AppModel, _ address: String, key: String? = "860012345678") -> SavedScooter {
        let s = SavedScooter(peripheralID: UUID(), hardwareAddress: address, advertisedPid: "25382")
        model.store.put(s)
        if let key { try? model.keys.save(key, for: s.id) }
        return s
    }

    func testAutoConnectIsOnByDefaultUnderAndroidsName() {
        let model = makeModel()
        XCTAssertEqual(AppModel.autoConnectKey, "auto_connect")
        XCTAssertNil(settings.object(forKey: "auto_connect"))
        XCTAssertTrue(model.autoConnect, "Android: settings.getBoolean(\"auto_connect\", true)")
        model.autoConnect = false
        XCTAssertEqual(settings.object(forKey: "auto_connect") as? Bool, false)
        XCTAssertFalse(makeModel().autoConnect, "kept")
    }

    func testLaunchOpensHomeForTheActiveScooterAndConnects() {
        let model = makeModel()
        let first = save(model, "02:00:00:00:00:01")
        let second = save(model, "02:00:00:00:00:02")
        model.select(second.id)
        // A fresh launch reads the same settings.
        let launched = makeModel()
        XCTAssertEqual(launched.activeScooter?.id, second.id, "the one last used")
        XCTAssertNotEqual(launched.activeScooter?.id, first.id)
        XCTAssertEqual(launched.autoConnectOnOpen(), .connecting(second.id))
        XCTAssertEqual(launched.connection?.scooterID, second.id)
        XCTAssertEqual(launched.connection?.phase, .connecting)
        XCTAssertEqual(transports[second.id]?.opens, 1)
        // Opening again while it connects starts nothing new (Android: state is not DISCONNECTED).
        XCTAssertNil(launched.autoConnectOnOpen())
        XCTAssertEqual(launched.connectLast(), .alreadyConnecting)
        XCTAssertEqual(transports[second.id]?.opens, 1)
        // Home's lock card offers Cancel while connecting: it ends the attempt, and Home keeps the scooter's connection,
        // closed, with its last readings and Connect.
        XCTAssertTrue(DashboardState(launched.connection!).busy)
        launched.disconnect()
        launched.showIdle(second.id)
        XCTAssertEqual(launched.connection?.phase, .closed)
        XCTAssertEqual(launched.connection?.scooterID, second.id)
        XCTAssertTrue(DashboardState(launched.connection!).canConnect)
    }

    func testLaunchWithAutoConnectOffShowsHomeOfflineWithConnect() {
        let model = makeModel()
        let s = save(model, "02:00:00:00:00:01")
        model.autoConnect = false
        XCTAssertNil(model.autoConnectOnOpen())
        XCTAssertNil(model.connection, "nothing connects by itself")
        XCTAssertTrue(transports.isEmpty)
        XCTAssertEqual(model.activeScooter?.id, s.id, "Home still shows the active scooter")
        // Home's offline dashboard: an idle connection that never opens Bluetooth, with the lock card's Connect.
        model.showIdle(s.id)
        XCTAssertEqual(model.connection?.phase, .idle)
        XCTAssertEqual(transports[s.id]?.opens, 0)
        let state = DashboardState(model.connection!)
        XCTAssertTrue(state.canConnect)
        XCTAssertEqual(state.status, L.notConnected)
        // Connect (the lock card) runs connectLast's path by hand.
        XCTAssertEqual(model.connectLast(), .connecting(s.id))
        XCTAssertEqual(transports[s.id]?.opens, 1)
    }

    func testEmptyStateWithNoSavedScooter() {
        let model = makeModel()
        XCTAssertNil(model.activeScooter, "Home shows the Welcome")
        XCTAssertEqual(model.autoConnectOnOpen(), .noScooter)
        XCTAssertNil(model.connection)
    }

    func testConnectLastRefusesAScooterWithoutAKeyAndKeepsTheSimulation() {
        let model = makeModel()
        save(model, "02:00:00:00:00:01", key: nil)
        XCTAssertEqual(model.autoConnectOnOpen(), .notConfigured, "Profile.configured(): no owner key")
        XCTAssertTrue(transports.isEmpty)
        let sim = model.startSimulation()
        XCTAssertNil(model.autoConnectOnOpen(), "a running simulation is not disconnected")
        XCTAssertEqual(model.connectLast(), .simulation)
        XCTAssertTrue(model.connection === sim)
    }

    func testActiveRuleFallsBackToTheFirstSavedScooter() {
        let a = SavedScooter(hardwareAddress: "02:00:00:00:00:01"), b = SavedScooter(hardwareAddress: "02:00:00:00:00:02")
        XCTAssertNil(ActiveScooter.pick(id: nil, among: []))
        XCTAssertEqual(ActiveScooter.pick(id: nil, among: [a, b])?.id, a.id)
        XCTAssertEqual(ActiveScooter.pick(id: b.id.uuidString, among: [a, b])?.id, b.id)
        XCTAssertEqual(ActiveScooter.pick(id: UUID().uuidString, among: [a, b])?.id, a.id, "a forgotten active scooter")
        let model = makeModel()
        let x = save(model, "02:00:00:00:00:01", key: nil), y = save(model, "02:00:00:00:00:02", key: nil)
        model.select(y.id)
        XCTAssertTrue(model.forget(y.id, ownerConfirmedSaved: true))
        XCTAssertEqual(model.activeScooter?.id, x.id)
    }

    func testConnectingFromTheSwitcherMakesThatScooterActive() {
        let model = makeModel()
        let a = save(model, "02:00:00:00:00:01"), b = save(model, "02:00:00:00:00:02")
        XCTAssertEqual(model.activeScooter?.id, a.id)
        model.connect(b.id)
        XCTAssertEqual(model.activeScooter?.id, b.id)
        XCTAssertEqual(settings.string(forKey: "active"), b.id.uuidString)
        XCTAssertEqual(model.connection?.scooterID, b.id)
        // Leaving the simulation goes back to the active scooter and connects as opening the app does.
        model.startSimulation()
        model.exitSimulation()
        XCTAssertEqual(model.connection?.scooterID, b.id)
        XCTAssertEqual(model.connection?.phase, .connecting)
    }

    func testAddingAScooterMakesItActive() throws {
        let model = makeModel()
        let old = save(model, "02:00:00:00:00:01")
        let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "11:22:33:44:55:66"))
        let added = try model.add(sighting, keyText: "860012345678", name: "")
        XCTAssertNotEqual(added.id, old.id)
        XCTAssertEqual(model.activeScooter?.id, added.id, "ScooterProfiles.create selects the new profile")
    }

    // MARK: Bluetooth off, not allowed, unsupported (round 1, F03)

    private func homeState(_ why: BluetoothAvailability) -> (AppModel, SavedScooter, DashboardState) {
        bluetooth = why
        let model = makeModel()
        let s = save(model, "02:00:00:00:00:01")
        XCTAssertEqual(model.autoConnectOnOpen(), .connecting(s.id))
        XCTAssertEqual(model.connection?.phase, .waitingForBluetooth(why))
        return (model, s, DashboardState(model.connection!))
    }

    func testBluetoothOffSaysSoAndOffersConnect() {
        let (model, s, state) = homeState(.off)
        XCTAssertEqual(state.bluetooth, .off)
        XCTAssertEqual(state.bluetoothReason, "Bluetooth off", "Android's ble_bluetooth_off")
        XCTAssertEqual(state.status, "Bluetooth off")
        XCTAssertTrue(state.canConnect, "Android: DISCONNECTED, the lock card offers Connect")
        XCTAssertEqual(state.connectTitle, L.connect)
        XCTAssertFalse(state.busy)
        // Connect tries again from the start.
        bluetooth = nil
        model.connect(s.id, fresh: true)
        XCTAssertEqual(model.connection?.phase, .connecting)
        XCTAssertNil(DashboardState(model.connection!).bluetooth)
    }

    func testBluetoothNotAllowedSaysSoAndOffersTheSettingsApp() {
        let (_, _, state) = homeState(.unauthorized)
        XCTAssertEqual(state.bluetoothReason, "Bluetooth permission needed")
        XCTAssertTrue(state.canConnect)
        XCTAssertEqual(state.connectTitle, "Allow Bluetooth", "Android's Allow Nearby devices, here the Settings app")
        XCTAssertFalse(state.busy)
    }

    func testBluetoothUnsupportedSaysSoAndOffersNothing() {
        let (_, _, state) = homeState(.unsupported)
        XCTAssertEqual(state.bluetoothReason, "This phone does not support Bluetooth.")
        XCTAssertFalse(state.canConnect)
        XCTAssertFalse(state.busy, "no Cancel either")
    }

    func testTurningConnectAutomaticallyOnConnectsAtOnce() {
        let model = makeModel()
        let s = save(model, "02:00:00:00:00:01")
        model.autoConnect = false
        XCTAssertNil(model.connection)
        model.autoConnect = true
        XCTAssertEqual(model.connection?.scooterID, s.id, "ScooterService: applyWorkPolicy(true) on the change")
        XCTAssertEqual(model.connection?.phase, .connecting)
        // Turning it off leaves a connection alone, as Android's does.
        model.autoConnect = false
        XCTAssertEqual(model.connection?.phase, .connecting)
    }
}
