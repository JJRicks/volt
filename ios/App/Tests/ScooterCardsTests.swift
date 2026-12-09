// My scooters' cards and the connection details, against Android (MoreScreen.refreshProfiles, connectScooter,
// useScooter; MainActivity.showConnectionDetails): the state line and Current pill on the current card only, Android's
// four status words, Connect / Disconnect / Cancel on the current card and "Use this scooter" on the others, "Last
// connected" with DateUtils' relative span, Connect and Use acting in place, and the details' buttons, date and link.
// Two made-up scooters behind a simulated scooter on a ManualScheduler; the ride files go to a temporary folder.

import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class CardTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
    private(set) var opens = 0
    let serial: String

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?, serial: String) {
        self.scheduler = scheduler; self.candidate = candidate; self.serial = serial
    }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        opens += 1
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: serial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

final class ScooterCardsTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var root: URL!
    private var first: SavedScooter!
    private var second: SavedScooter!
    /// Connections made (each makes its transport); none is opened unless something connects.
    private var made = 0

    private let en = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC")!
    /// Dec 3 2026 18:00 UTC.
    private let now: Int64 = 1_796_320_800_000

    override func setUp() {
        suite = "volt-cards-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-cards-\(UUID().uuidString)", isDirectory: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.makeTransport = { [unowned self] id, scheduler in
            self.made += 1
            let saved = self.model.store.scooter(id)
            return CardTransport(scheduler: scheduler as! ManualScheduler, candidate: ScooterCandidate(peripheralID: saved?.peripheralID ?? UUID()),
                                 serial: saved?.serial ?? "N2538000US0000001")
        }
        first = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382",
                             serial: "N2538000US0000001")
        second = SavedScooter(name: "Spare", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "",
                              serial: "N2538000US0000002")
        model.store.put(first)
        model.store.put(second)
        try? model.keys.save(testKey, for: first.id)
        try? model.keys.save(testKey, for: second.id)
        model.select(first.id)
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

    private func card(selected: Bool, _ phase: ScooterConnection.Phase?, held: Bool = false, model name: String = "UT5 MAX",
                      shared: Bool = false, last: Int64? = nil) -> ScooterCardState {
        ScooterCardState.make(selected: selected, phase: phase, held: held, modelName: name, shared: shared, lastConnectedMs: last,
                              nowMs: now, zone: utc, locale: en)
    }

    // MARK: refreshProfiles

    func testTheCurrentCardSaysConnectedAndDisconnectsWithNoLastConnectedLine() {
        let c = card(selected: true, .ready, last: now - 60_000)
        XCTAssertTrue(c.current)
        XCTAssertTrue(c.stateLine)
        XCTAssertEqual(c.status, TextCatalog.string("more_scooters_connected"))
        XCTAssertEqual(c.action, TextCatalog.string("more_scooters_disconnect"))
        XCTAssertNil(c.lastConnected, "connected: Last connected hides")
    }

    func testEveryLinkInProgressIsConnectingWithCancel() {
        let phases: [ScooterConnection.Phase] = [.waitingForBluetooth(.unknown), .searching, .connecting, .reconnecting, .checkingOwner, .opening]
        for phase in phases {
            let c = card(selected: true, phase)
            XCTAssertEqual(c.status, TextCatalog.string("more_connecting"), "\(phase)")
            XCTAssertEqual(c.action, TextCatalog.string("common_cancel"), "\(phase)")
        }
    }

    func testOfflineWhenTheLinkIsDown() {
        for phase: ScooterConnection.Phase? in [nil, .idle, .closed] {
            let c = card(selected: true, phase, last: now - 5 * 60_000)
            XCTAssertEqual(c.status, TextCatalog.string("more_scooters_offline"))
            XCTAssertEqual(c.action, TextCatalog.string("more_connect"))
            XCTAssertEqual(c.lastConnected, TextCatalog.string("more_scooters_last_connected", "5 minutes ago"))
        }
    }

    /// #761 r1 F04: Bluetooth off, refused or missing isn't Connecting… with Cancel; the card keeps Connect and says why,
    /// and a stop says its reason (a refused key), in the earlier card's words.
    func testBluetoothOffAndAStopSayWhyAndKeepConnect() {
        let reasons: [(ScooterConnection.Phase, String)] = [(.waitingForBluetooth(.off), L.bluetoothOff),
                                                            (.waitingForBluetooth(.unauthorized), L.bluetoothDenied),
                                                            (.waitingForBluetooth(.unsupported), L.bluetoothUnsupported),
                                                            (.stopped("Owner identity rejected"), "Owner identity rejected")]
        for (phase, words) in reasons {
            let c = card(selected: true, phase)
            XCTAssertEqual(c.status, words, "\(phase)")
            XCTAssertEqual(c.action, TextCatalog.string("more_connect"), "\(phase)")
            XCTAssertFalse(ScooterCardState.connecting(phase), "\(phase)")
        }
        XCTAssertEqual(card(selected: false, .waitingForBluetooth(.off)).status, TextCatalog.string("more_scooters_offline"),
                       "another card says nothing of the current one's link")
        XCTAssertEqual(card(selected: true, .waitingForBluetooth(.off), held: true).status, TextCatalog.string("ble_release_held"),
                       "a held release says so first")
    }

    /// #761 r1 F05: a shared rider's key ends the card's model line with " · Shared rider", as MoreScreen's card does.
    func testASharedRidersCardSaysSo() {
        let suffix = TextCatalog.string("more_scooters_shared_suffix")
        XCTAssertEqual(card(selected: false, nil, shared: true).model, "UT5 MAX" + suffix)
        XCTAssertEqual(card(selected: false, nil, model: "", shared: true).model, TextCatalog.string("more_scooters_model_unknown") + suffix)
        XCTAssertEqual(card(selected: false, nil).model, "UT5 MAX", "an owner's: no suffix")
        // The card the page draws reads the profile's role.
        AppBackupStorage.setNewProfileRole(defaults: settings, second.id, role: 1)
        XCTAssertTrue(try XCTUnwrap(model.cardState(second.id)).model.hasSuffix(suffix))
        XCTAssertFalse(try XCTUnwrap(model.cardState(first.id)).model.hasSuffix(suffix))
    }

    /// #959: My scooters' NAVEE account number row: an owner's key from the NAVEE app shows its number, which the account
    /// number route turns back into the same key; none for a key no account sent, a made key (route word or record), or
    /// a shared scooter. Synthetic key (docs/iphone-account-number.md's example).
    func testTheAccountNumberRowIsForOwnerKeysFromTheNaveeAppOnly() throws {
        XCTAssertNil(try XCTUnwrap(model.cardState(first.id)).account, "860012345678: no account sent it")
        try model.keys.save("880000BC614E", for: first.id)
        let shown = try XCTUnwrap(model.cardState(first.id)?.account)
        XCTAssertEqual(shown.digits, "12345678")
        XCTAssertEqual(AccountNumberKey.key(shown.digits).key, "880000BC614E", "typed back, the same key")
        XCTAssertEqual("\(shown)", "hidden")
        XCTAssertNil(model.cardState(second.id)?.account, "the other card's key is its own")
        AppBackupStorage.keyRouteSaved(defaults: settings, first.id, route: KeyRoute.MADE)
        XCTAssertNil(model.cardState(first.id)?.account, "a key Volt made (its route word)")
        AppBackupStorage.keyRouteSaved(defaults: settings, first.id, route: KeyRoute.TYPED)
        XCTAssertNotNil(model.cardState(first.id)?.account)
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertTrue(try records.write(NewOwnerKey.key(first.id.uuidString), NewOwnerKey.OFFERED))
        XCTAssertNil(model.cardState(first.id)?.account, "a key Volt made (its record, whatever the word)")
        XCTAssertTrue(try records.write(NewOwnerKey.key(first.id.uuidString), nil))
        XCTAssertNotNil(model.cardState(first.id)?.account)
        AppBackupStorage.setNewProfileRole(defaults: settings, first.id, role: 1)
        XCTAssertNil(model.cardState(first.id)?.account, "a shared scooter: the key is the sharing owner's account")
    }

    /// #761 r1 F08: Last connected is the profile's lastConnected, kept current while the scooter's readings arrive, and
    /// Clear history leaves it.
    func testLastConnectedIsTheProfilesAndClearHistoryKeepsIt() throws {
        XCTAssertNil(try XCTUnwrap(model.cardState(first.id)).lastConnected, "never connected")
        model.connectScooterInPlace(first.id)
        clock.advance(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        let end = Date().addingTimeInterval(10)
        while AppBackupStorage.profileLastConnected(defaults: settings, first.id) == 0 && Date() < end {
            clock.advance(1_000); RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertGreaterThan(AppBackupStorage.profileLastConnected(defaults: settings, first.id), 0, "the readings mark it")
        model.disconnect()
        XCTAssertNotNil(try XCTUnwrap(model.cardState(first.id)).lastConnected)
        let cleared = expectation(description: "cleared")
        model.clearHistory(nil) { cleared.fulfill() }
        wait(for: [cleared], timeout: 10)
        XCTAssertNotNil(try XCTUnwrap(model.cardState(first.id)).lastConnected, "Clear history leaves the profile's value")
    }

    /// A Connect tap with Bluetooth off says so and keeps the scooter wanted, as Android's connectLast does (it posts its
    /// Bluetooth notice and keeps `wanted`, and Bluetooth coming back connects): the card keeps Connect (#761 r3).
    func testConnectWithBluetoothOffSaysSoAndKeepsTheScooterWanted() throws {
        model.connectScooterInPlace(first.id)
        let c = try XCTUnwrap(model.connection)
        c.transportUnavailable(.off)
        XCTAssertEqual(c.phase, .waitingForBluetooth(.off))
        XCTAssertEqual(model.cardState(first.id)?.action, TextCatalog.string("more_connect"), "not Cancel: Android's card is disconnected")
        model.connectScooterInPlace(first.id)
        XCTAssertEqual(model.rides.message?.text, L.bluetoothOff)
        XCTAssertEqual(c.phase, .waitingForBluetooth(.off), "still waiting for Bluetooth: it connects when Bluetooth comes back")
        XCTAssertIdentical(model.connection, c)
        XCTAssertEqual(model.cardState(first.id)?.action, TextCatalog.string("more_connect"))
    }

    /// #761 r2 F05: a scooter last connected before the profile kept the time takes its last-known readings' time once.
    func testAnEarlierLastKnownTimeSeedsLastConnectedOnce() throws {
        let seen = now - 5 * 60_000
        let battery = LastKnownReadings.Entry(key: "battery_percent", value: "67", number: 67, sourceCmd: 0x92)
        LastKnownStore(defaults: settings).save(LastKnownReadings(capturedWallMs: seen, entries: [battery]), for: second.id)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: settings, second.id), 0)
        XCTAssertNotNil(try XCTUnwrap(model.cardState(second.id)).lastConnected)
        XCTAssertEqual(AppBackupStorage.profileLastConnected(defaults: settings, second.id), seen, "kept on the profile")
        LastKnownStore(defaults: settings).remove(second.id)
        XCTAssertNotNil(try XCTUnwrap(model.cardState(second.id)).lastConnected, "then independent of the readings")
    }

    func testOtherCardsHaveNoStateLineUnlessAReleaseHoldsThem() {
        let other = card(selected: false, nil)
        XCTAssertFalse(other.current)
        XCTAssertFalse(other.stateLine)
        let held = card(selected: false, nil, held: true)
        XCTAssertTrue(held.stateLine, "a held release shows on every card it holds")
        XCTAssertFalse(held.current, "its Current pill only on the current card")
        XCTAssertEqual(held.status, TextCatalog.string("ble_release_held"))
        XCTAssertEqual(card(selected: true, .ready, held: true).status, TextCatalog.string("more_scooters_connected"))
    }

    func testAnUnknownModelAndANeverConnectedScooter() {
        let c = card(selected: false, nil, model: "")
        XCTAssertEqual(c.model, TextCatalog.string("more_scooters_model_unknown"))
        XCTAssertNil(c.lastConnected)
        XCTAssertNil(card(selected: false, nil, last: 0).lastConnected)
    }

    func testLastConnectedUsesAndroidsRelativeSpan() {
        func span(_ ago: Int64) -> String { ScooterCardState.relative(wallMs: now - ago, nowMs: now, zone: utc, locale: en) }
        let minute: Int64 = 60_000, hour = 60 * minute, day = 24 * hour
        XCTAssertEqual(span(30_000), "0 minutes ago")
        XCTAssertEqual(span(minute), "1 minute ago")
        XCTAssertEqual(span(59 * minute), "59 minutes ago")
        XCTAssertEqual(span(hour), "1 hour ago")
        XCTAssertEqual(span(23 * hour), "23 hours ago")
        XCTAssertEqual(span(day), "yesterday")
        // Calendar days, not 24-hour spans: 18:00 back 42 h is midnight yesterday; back 48 h is two days ago.
        XCTAssertEqual(span(42 * hour), "yesterday")
        XCTAssertEqual(span(48 * hour), "2 days ago")
        XCTAssertEqual(span(6 * day), "6 days ago")
        XCTAssertEqual(span(8 * day), "Nov 25, 2026")
        XCTAssertEqual(span(-5 * minute), "0 minutes ago", "a time ahead of now reads as now")
    }

    /// #761 r1 F06: zero takes its own plural form, as Android's ICU writes it (never the form for 2).
    func testZeroMinutesTakesZerosPluralForm() {
        func zero(_ id: String) -> String {
            ScooterCardState.relative(wallMs: now - 10_000, nowMs: now, zone: utc, locale: Locale(identifier: id))
        }
        XCTAssertEqual(ScooterCardState.zeroLike(Locale(identifier: "pl_PL")), 5)
        XCTAssertEqual(ScooterCardState.zeroLike(Locale(identifier: "fr_FR")), 1)
        XCTAssertEqual(ScooterCardState.zeroLike(Locale(identifier: "pt_BR")), 1)
        XCTAssertEqual(ScooterCardState.zeroLike(Locale(identifier: "pt_PT")), 2)
        XCTAssertEqual(ScooterCardState.zeroLike(Locale(identifier: "de_DE")), 2)
        XCTAssertTrue(zero("pl_PL").contains("0 minut") && !zero("pl_PL").contains("minuty"), zero("pl_PL"))
        XCTAssertTrue(zero("fr_FR").contains("0 minute") && !zero("fr_FR").contains("minutes"), zero("fr_FR"))
        XCTAssertTrue(zero("de_DE").contains("0 Minuten"), zero("de_DE"))
        XCTAssertFalse(zero("pl_PL").contains("w ciągu") || zero("en_US").hasPrefix("in "), "always in the past")
    }

    // MARK: connectScooter, useScooter

    func testUseSelectsAnotherScooterWithoutConnectingAndConnectWorksInPlace() throws {
        model.useScooter(second.id)
        XCTAssertEqual(model.activeScooter?.id, second.id)
        XCTAssertEqual(made, 1, "Home's offline connection only")
        XCTAssertEqual(model.connection?.scooterID, second.id)
        XCTAssertTrue(AppModel.disconnected(try XCTUnwrap(model.connection).phase), "nothing connects")
        XCTAssertEqual(model.cardState(second.id)?.status, TextCatalog.string("more_scooters_offline"))
        XCTAssertFalse(try XCTUnwrap(model.cardState(first.id)).stateLine)

        model.connectScooterInPlace(second.id)
        clock.advance(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        XCTAssertEqual(model.cardState(second.id)?.action, TextCatalog.string("more_scooters_disconnect"))
        // Disconnect on the same card.
        model.connectScooterInPlace(second.id)
        XCTAssertTrue(AppModel.disconnected(try XCTUnwrap(model.connection).phase))
        XCTAssertEqual(model.cardState(second.id)?.action, TextCatalog.string("more_connect"))
    }

    func testAStaleConnectOnACardThatIsNoLongerCurrentDoesNothing() {
        model.connectScooterInPlace(second.id)
        XCTAssertEqual(model.activeScooter?.id, first.id)
        XCTAssertNil(model.connection, "MoreScreen.connectScooter: never connects a scooter that isn't current")
    }

    func testCancelWhileConnectingStopsTheAttempt() throws {
        model.connectScooterInPlace(first.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertFalse(AppModel.disconnected(c.phase))
        XCTAssertEqual(model.cardState(first.id)?.action, TextCatalog.string("common_cancel"))
        model.connectScooterInPlace(first.id)
        XCTAssertTrue(AppModel.disconnected(c.phase))
    }

    func testUseEndsTheOldLinkFirst() throws {
        model.connectScooterInPlace(first.id)
        clock.advance(3_000)
        let old = try XCTUnwrap(model.connection)
        XCTAssertEqual(old.phase, .ready)
        model.useScooter(second.id)
        XCTAssertEqual(old.phase, .closed)
        XCTAssertEqual(model.activeScooter?.id, second.id)
    }

    // MARK: showConnectionDetails

    func testTheDetailsButtonsAndLastConnectedFollowTheDialog() throws {
        XCTAssertTrue(ConnectionDetailsSheet.mainFilled(.notConnected), "Connect is the dialog's primary")
        XCTAssertTrue(ConnectionDetailsSheet.mainFilled(.noPermission))
        XCTAssertFalse(ConnectionDetailsSheet.mainFilled(.ready), "Disconnect isn't: neither button is red")
        XCTAssertFalse(ConnectionDetailsSheet.mainFilled(.connecting))
        let date = Date(timeIntervalSince1970: Double(now) / 1000)
        let expected = DisplayTime.dateTime(wallMs: now, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale)
        XCTAssertEqual(ConnectionDetailsSheet.lastConnected(date), expected)
        XCTAssertTrue(expected.contains("2026"), "the full date, not the short recent form")
    }

    func testTheOwnerKeyLinkFollowsOnlyARefusedKey() throws {
        // A made-up key the simulated scooter refuses (ConnectionTests.testRefusedKeyStops).
        try model.keys.save("AAAAAAAAAAAA", for: first.id)
        model.connectScooterInPlace(first.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertFalse(ConnectionDetailsSheet.ownerRefused(c), "not while connecting")
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.failure(.ownerRejected(1))))
        XCTAssertTrue(ConnectionDetailsSheet.ownerRefused(c))
        // A new attempt: the link is no longer stopped.
        c.start()
        XCTAssertFalse(ConnectionDetailsSheet.ownerRefused(c))
    }
}
