// First-run setup (Views/Setup): the QR code's seam, the connect step's stage, a made key from pick to the popup over
// a simulated scooter, and the popup's shown record. Keys are made up (ProtocolTest's identity, or one Volt made here).
import XCTest
import VoltKit
import UIKit
@testable import Volt

/// A scooter in range answering as a SimulatedScooter with the given owner key.
private final class SetupTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let owner: String
    let peripheral: UUID
    let address: HardwareAddress?
    var serial = "N2538000US0000001"
    /// The link drops just after it came up, before any reply.
    var dropAfterReady = false
    /// The owner check goes out, and the link drops before its reply arrives (the scooter may have taken the key).
    var dropOwnerCheckReply = false
    private(set) var opens = 0
    /// Each endFind (found or not): BluetoothTransport then drops the find target (and, unfound, the peripheral).
    private(set) var findEnded: [Bool] = []
    private(set) var scooter: SimulatedScooter?
    init(scheduler: ManualScheduler, owner: String, peripheral: UUID, address: HardwareAddress?) {
        self.scheduler = scheduler; self.owner = owner; self.peripheral = peripheral; self.address = address
    }
    var written: Int { scooter?.written.count ?? 0 }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral, hardwareAddress: address, advertisedPid: "25382") }
    var advertisedPid: String? { "25382" }
    func open() {
        opens += 1
        scooter = SimulatedScooter(owner: owner, style: .aes, serial: serial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
        if dropAfterReady { scheduler.after(101) { [weak self] in self?.scooter?.close(); self?.events?.transportLost() } }
        if dropOwnerCheckReply {
            scooter?.replyDelayMs = 60_000
            scheduler.after(1_500) { [weak self] in self?.scooter?.close(); self?.events?.transportLost() }
        }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
    func endFind(found: Bool) { findEnded.append(found) }
    /// The link drops now (the scooter goes out of range).
    func drop() { scooter?.close(); events?.transportLost() }
}

final class SetupScreensTests: XCTestCase {
    private var settings: UserDefaults!
    private let suite = "volt-setup-screens-tests"

    override func setUp() {
        settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func model(_ clock: ManualScheduler) -> AppModel {
        AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                 makeScheduler: { clock }, policyClock: clock)
    }

    /// Runs what the app queued on the main queue (a transport's connecting event).
    private func flushMain() {
        var done = false
        DispatchQueue.main.async { done = true }
        let end = Date().addingTimeInterval(30)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                        address: HardwareAddress(text: "02:00:00:00:00:01"))

    func testQRCodeTextGoesThroughTheIdentityStep() {
        let session = SetupSession()
        session.makeKey()
        XCTAssertFalse(SetupQRFeed.scanned("https://example.com", session: session))
        XCTAssertEqual(session.error, SetupText.qrNotKey)
        XCTAssertTrue(session.made, "a refused code changes nothing")
        XCTAssertTrue(SetupQRFeed.scanned("8600 1234 5678", session: session))
        XCTAssertNil(session.error)
        XCTAssertFalse(session.made, "a scanned key replaces a made one")
        XCTAssertEqual(session.identityText, "8600 1234 5678")
        XCTAssertEqual(session.key, "860012345678")
    }

    func testConnectStageFollowsThePhase() {
        XCTAssertEqual(SetupConnectState.of(nil), .stage(.looking))
        XCTAssertEqual(SetupConnectState.of(.connecting), .stage(.connecting))
        XCTAssertEqual(SetupConnectState.of(.searching), .stage(.connecting))
        XCTAssertEqual(SetupConnectState.of(.checkingOwner), .stage(.checking))
        XCTAssertEqual(SetupConnectState.of(.opening), .stage(.opening))
        XCTAssertEqual(SetupConnectState.of(.ready), .stage(.ready))
        XCTAssertEqual(SetupConnectState.of(.stopped("x")), .stopped("x"))
        // A stopped or closed attempt isn't busy: the row it was on waits (no spinner); a trying one spins.
        XCTAssertFalse(SetupConnectAttempt.busy(.stopped("x")))
        XCTAssertFalse(SetupConnectAttempt.busy(SetupConnectState.of(.closed)))
        XCTAssertTrue(SetupConnectAttempt.busy(.stage(.checking)))
        XCTAssertEqual(SetupConnectProgress.shownRow(busy: false, .inProgress), .notYet)
        XCTAssertEqual(SetupConnectProgress.shownRow(busy: true, .inProgress), .inProgress)
        XCTAssertEqual(SetupConnectProgress.shownRow(busy: false, .done), .done)
    }

    // MARK: the guide's ways in and out (OnboardingScreen.restart, back(), finish(), MoreScreen.addScooter)

    /// Welcome's Get started opens the path page as first-run setup (Skip); My scooters' Add a scooter opens it again
    /// over the page it came from (Cancel), and Cancel goes back there.
    func testTheGuideOpensFromWelcomeAndAgainFromMyScooters() {
        let router = Router()
        SetupSession.open(router: router, rerun: false)
        XCTAssertEqual(router.path, [.setup(.path)])
        XCTAssertFalse(SetupSession.shared.rerun)
        XCTAssertEqual(SetupLayout.end(.path, rerun: SetupSession.shared.rerun), .skip)
        SetupBack.finish(router: router, session: SetupSession.shared)
        XCTAssertEqual(router.path, [])

        router.path = [.settings, .scooters]
        SetupSession.open(router: router, rerun: true)
        XCTAssertEqual(router.path, [.settings, .scooters, .setup(.path)])
        XCTAssertTrue(SetupSession.shared.rerun)
        XCTAssertEqual(SetupLayout.end(.path, rerun: SetupSession.shared.rerun), .cancel)
        SetupSession.shared.path = .newKey
        router.path.append(.setup(.newKey))
        SetupBack.leave(router: router, session: SetupSession.shared)
        XCTAssertEqual(router.path, [.settings, .scooters], "Cancel returns to My scooters")
        XCTAssertFalse(SetupSession.shared.rerun)
        XCTAssertEqual(SetupSession.shared.path, .account, "setup's progress is dropped")

        // Welcome's "I already have an owner file": the owner-file page over the ways (no answers yet) and the first
        // question, as Android's import sits behind WAYS, whose Back goes to the first question (#994 F09).
        SetupSession.open(router: router, rerun: false, then: .ownerFile, path: .ownerFile)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.ways), .setup(.ownerFile)])
        XCTAssertEqual(SetupSession.shared.path, .ownerFile)
        SetupSession.shared.reset()
    }

    /// back() on the connect step stops an attempt that is still trying (stopConnecting) before the page before; Back
    /// anywhere else is the page before.
    func testBackFromConnectStopsTheAttempt() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession.shared
        session.reset()
        session.identityText = "8600 1234 5678"
        m.makeTransport = { _, _ in SetupStalledTransport() }
        let s = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        m.store.put(s)
        try? m.keys.save("860012345678", for: s.id)
        session.scooterID = s.id
        m.connect(s.id)
        flushMain()
        XCTAssertTrue(SetupConnectAttempt.busy(SetupConnectState.of(m.connection?.phase)))
        let router = Router()
        router.path = [.setup(.path), .setup(.identity), .setup(.connect)]
        SetupBack.back(.connect, router: router, model: m, session: session)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.identity)])
        XCTAssertEqual(m.connection?.phase, .closed, "the attempt stopped")
        XCTAssertFalse(SetupConnectAttempt.busy(SetupConnectState.of(m.connection?.phase)))
        SetupBack.back(.identity, router: router, model: m, session: session)
        XCTAssertEqual(router.path, [.setup(.path)])
        session.reset()
    }

    /// importFile's file: an owner setup file gives its key (through the identity step, as typed text) and its name;
    /// a file without a key is "Not an owner file."; a shared rider's file gives its key with role 1 (#777).
    func testOwnerFileReadsTheKeyAndName() throws {
        let owner = "{\"format\": \"navee-offline-owner-v1\", \"name\": \" Commuter \", \"owner_identity\": \"860012345678\", \"role\": 0}"
        let file = try XCTUnwrap(SetupOwnerFile.read(Data(owner.utf8)))
        XCTAssertEqual(file.name, "Commuter"); XCTAssertEqual(file.role, 0)
        XCTAssertEqual(SetupFlow.identity(file.text).key, "860012345678")
        XCTAssertEqual(SetupOwnerFileView.summary(file), "Commuter · owner")
        XCTAssertNil(SetupOwnerFile.read(Data("{\"name\": \"Commuter\"}".utf8)))
        XCTAssertNil(SetupOwnerFile.read(Data(repeating: 0x41, count: OwnerIdentityParser.maxInput + 1)))
        let shared = owner.replacingOccurrences(of: "\"role\": 0", with: "\"role\": 1")
        let sharedFile = try XCTUnwrap(SetupOwnerFile.read(Data(shared.utf8)))
        XCTAssertEqual(sharedFile.role, 1)
        XCTAssertEqual(SetupOwnerFileView.summary(sharedFile), "Commuter · shared rider")
        XCTAssertEqual(SetupFlow.identity(sharedFile.text).key, "860012345678")
        XCTAssertEqual(SetupFlow.identity(sharedFile.text).role, 1)
        let nameless = try XCTUnwrap(SetupOwnerFile.read(Data("{\"owner_identity\": \"860012345678\"}".utf8)))
        XCTAssertEqual(SetupOwnerFileView.summary(nameless), "owner")
        let session = SetupSession()
        SetupOwnerFileView.take(file, session: session)
        XCTAssertEqual(session.ownerFile, file); XCTAssertEqual(session.name, "Commuter"); XCTAssertFalse(session.ownerFileFailed)
    }

    /// MoreScreen.refresh: the checklist card shows until the active scooter has its owner key.
    func testSettingsChecklistShowsUntilAScooterIsSetUp() {
        let m = model(ManualScheduler())
        XCTAssertTrue(SetupChecklist.shown(m))
        let s = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        m.store.put(s)
        m.select(s.id)
        XCTAssertTrue(SetupChecklist.shown(m), "no key yet")
        try? m.keys.save("860012345678", for: s.id)
        XCTAssertFalse(SetupChecklist.shown(m))
    }

    /// Make a new owner key end to end: the record before the owner check, the tie on disk before the frame, the
    /// scooter accepts, its serial is saved, and only then is the popup due; Done records it shown.
    func testMadeKeyFromPickToThePopup() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let key = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: key, peripheral: sighting.id, address: sighting.address)
        }
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertEqual(m.keys.keyText(for: scooter.id), key)
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(scooter.id)!, key: key, settings: settings), "not before the scooter accepted")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(records.get(NewOwnerKey.key(scooter.id.uuidString)), sighting.address!.text, "tied to the scooter offered it")
        let accepted = m.store.scooter(scooter.id)!
        XCTAssertEqual(accepted.serial, "N2538000US0000001")
        XCTAssertTrue(MadeKeyPromptHost.due(accepted, key: key, settings: settings))
        MadeKeyPromptHost.recordShown(scooter.id, settings: settings)
        XCTAssertFalse(MadeKeyPromptHost.due(accepted, key: key, settings: settings), "shown once")
    }

    /// A scooter that already has an owner refuses the made key: the connection stops, the tie is undone (offered),
    /// and the key stays saved (it may be needed: no lockout); no popup.
    func testARefusedMadeKeyKeepsTheKeyAndShowsNoPopup() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let key = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertEqual(records.get(NewOwnerKey.key(scooter.id.uuidString)), NewOwnerKey.OFFERED)
        XCTAssertEqual(m.keys.keyText(for: scooter.id), key)
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(scooter.id)!, key: key, settings: settings))
    }

    /// A typed key: no made-key record, no popup.
    func testTypedKeyHasNoMadeKeyRecord() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertNil(records.get(NewOwnerKey.key(scooter.id.uuidString)))
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(scooter.id)!, key: "860012345678", settings: settings))
    }

    /// A typed key with a typo is refused; Back, the corrected key and the same scooter: it can be picked again, the
    /// corrected key goes to it, and the refused scooter entry and its key are gone (Android's mayRemoveCreated).
    func testACorrectedKeyAfterARefusalReplacesTheRefusedOne() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "8600 1234 5679"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        XCTAssertFalse(SetupConnectView.savedElsewhere(sighting, model: m, session: session), "its own refused scooter can be picked")
        session.identityText = "8600 1234 5678"
        session.useTyped()
        session.scooterID = nil
        let second = SetupConnectView.add(sighting, model: m, session: session)!
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertNil(m.store.scooter(first.id), "the refused entry goes")
        XCTAssertNil(m.keys.keyText(for: first.id))
        XCTAssertEqual(m.keys.keyText(for: second.id), "860012345678")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.saved.count, 1)
    }

    /// The edge swipe back comes back on setup pages (iOS turns it off with the bar hidden; a UI test outside the repository
    /// showed it, and that it works again with SetupSwipeBack), except where Back does more than step back.
    func testSwipeBackIsOnWhereBackIsAPlainStep() {
        for page in [SetupLayout.Page.path, .qr, .identity, .newKey, .ownerFile] { XCTAssertTrue(SetupSwipeBack.allowed(page), "\(page)") }
        XCTAssertFalse(SetupSwipeBack.allowed(.connect), "Back there also ends the attempt")
        XCTAssertFalse(SetupSwipeBack.allowed(.done), "Android's Back there is Go to Home")
        let controller = SetupSwipeBack.Controller()
        XCTAssertFalse(controller.gestureRecognizerShouldBegin(UIScreenEdgePanGestureRecognizer()), "nothing to go back to outside a stack")
    }

    /// #756 r1 F02: a saved scooter's key is corrected through the guide, on Add a scooter's pending path. The saved key
    /// stays until the scooter accepts the new one; no second entry; maintenance and the rest stay with the scooter.
    func testTheGuideUpdatesASavedScootersKeyOnlyOnceTheScooterAcceptsIt() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let saved = try m.add(sighting, keyText: "ABCDEF012345", name: "Commuter") // mistyped when it was saved
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        XCTAssertTrue(SetupConnectView.savedElsewhere(sighting, model: m, session: session))
        let picked = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertEqual(picked.id, saved.id, "the saved scooter, not a new entry")
        XCTAssertNil(session.createdID, "never this setup's own: nothing releases it")
        XCTAssertEqual(m.keys.keyText(for: saved.id), "ABCDEF012345", "the saved key stays until the owner check passes")
        XCTAssertEqual(m.keys.pendingKeyText(for: saved.id), "860012345678")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.keys.keyText(for: saved.id), "860012345678")
        XCTAssertFalse(m.keys.hasPending(for: saved.id))
        XCTAssertEqual(m.saved.map(\.id), [saved.id])
        XCTAssertEqual(m.saved.first?.name, "Commuter")
    }

    /// A refused key update leaves the saved key (keptPreviousKey); a key Volt made never goes to a saved scooter.
    func testARefusedKeyUpdateKeepsTheSavedKeyAndAMadeKeyIsRefused() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let saved = try m.add(sighting, keyText: "860012345678", name: "")
        SetupAcceptance.record(saved.id, settings: settings) // the saved key worked before
        let session = SetupSession()
        session.identityText = "1111 2222 3333"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        _ = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session))
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.keptPreviousKey))
        XCTAssertEqual(m.keys.keyText(for: saved.id), "860012345678")
        XCTAssertFalse(m.keys.hasPending(for: saved.id))
        let made = SetupSession()
        made.unownedTicked = true
        made.makeKey()
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: made))
        XCTAssertEqual(made.error, SetupText.pickSaved)
        XCTAssertEqual(m.keys.keyText(for: saved.id), "860012345678")
        XCTAssertEqual(m.saved.count, 1)
    }

    /// A key still waiting for its owner check is replaced only once the owner confirmed it saved (KeySaveSheet).
    func testAKeyUpdateNeverReplacesAWaitingKeyUnconfirmed() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let saved = try m.add(sighting, keyText: "860012345678", name: "")
        _ = try m.add(sighting, keyText: "ABCDEF012345", name: "") // waiting: the owner left before the check
        let session = SetupSession()
        session.identityText = "1111 2222 3333"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "111122223333", peripheral: sighting.id, address: sighting.address)
        }
        XCTAssertEqual(m.pendingKeyAtRisk(sighting, keyText: session.key!), "ABCDEF012345", "the view shows it first")
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertEqual(m.keys.pendingKeyText(for: saved.id), "ABCDEF012345")
        _ = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session, pendingKeySaved: true))
        XCTAssertEqual(m.keys.pendingKeyText(for: saved.id), "111122223333")
        XCTAssertEqual(m.keys.keyText(for: saved.id), "860012345678")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.keys.keyText(for: saved.id), "111122223333")
    }

    /// A made key is refused (the scooter has an owner); Set up another way, the key copied from the NAVEE app: the
    /// scooter isn't greyed out, the copied key connects as a new entry, and the made key stays saved without an
    /// address (it was offered, so it may be on a scooter: no lockout). Making a key again gives the same key.
    func testAnotherRouteAfterARefusedMadeKey() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        XCTAssertEqual(SetupNewKeyView.earlierMadeKey(model: m, session: session), made, "made again: the same key")
        XCTAssertFalse(SetupConnectView.savedElsewhere(sighting, model: m, session: session))
        session.identityText = "8600 1234 5678"
        session.useTyped()
        session.scooterID = nil
        let second = SetupConnectView.add(sighting, model: m, session: session)!
        XCTAssertNotEqual(second.id, first.id)
        let kept = m.store.scooter(first.id)!
        XCTAssertEqual(m.keys.keyText(for: first.id), made, "an offered made key is never dropped")
        XCTAssertNil(kept.hardwareAddress)
        XCTAssertNil(kept.peripheralID)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.connection?.scooterID, second.id)
    }

    // MARK: - Shared rider's key (role 1), as Android: OnboardingScreen's identity step keeps the role,
    // ScooterProfiles.create(name, identity, role) saves it, BleController.authenticate sends Protocol.auth(identity, 1,
    // role), and nothing changes it afterwards. Keys are ProtocolTest's identity.

    private func ownerChecks(_ transport: SetupTransport?) -> [OutboundFrame] {
        (transport?.scooter?.written ?? []).filter { $0.kind == .ownerCheck }
    }

    /// A backup line with role 1: saved as role 1 before the connection; the owner check carries role 1 (the frame's
    /// role byte, exactly OutboundFrame.ownerCheck(…, role: .sharedUser)); the role stays 1 after the check passed and
    /// on the next connection.
    func testASharedRidersKeyChecksInAsRoleOneAndStaysOne() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "{\"identity\": \"860012345678\", \"role\": 1}"
        XCTAssertEqual(session.key, "860012345678")
        XCTAssertEqual(session.role, 1)
        let transport = setupTransport(m, owner: "860012345678")
        let scooter = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, scooter.id), 1, "saved as role 1 before the connection")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        let check = try XCTUnwrap(ownerChecks(transport()).first)
        XCTAssertEqual(check.bytes[6], 1, "the role byte")
        XCTAssertEqual(check.bytes, OutboundFrame.ownerCheck(OwnerIdentity(hex: "860012345678")!, role: .sharedUser).bytes)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, scooter.id), 1, "never flipped by the owner check")
        m.connect(scooter.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 1, "the next connection checks in as role 1 too")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, scooter.id), 1)
    }

    /// Typed hex (and a backup line with role 0) is the owner's: role byte 0, and no role written at all (the profile
    /// reads 0, as Android's optInt).
    func testAnOwnersKeyChecksInAsRoleZero() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        XCTAssertEqual(session.role, 0)
        let transport = setupTransport(m, owner: "860012345678")
        let scooter = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session))
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes, OutboundFrame.ownerCheck(OwnerIdentity(hex: "860012345678")!, role: .owner).bytes)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, scooter.id), 0)
        // No role field (the profile's lastConnected is there once connected, #761 r1 F08).
        let kept = (settings.dictionary(forKey: "volt.backup.profileExtras.v1") as? [String: String])?[scooter.id.uuidString]
        XCTAssertFalse(kept?.contains("\"role\"") ?? false, kept ?? "")
        XCTAssertGreaterThan(AppBackupStorage.profileLastConnected(defaults: settings, scooter.id), 0, "reaching it marks it (#809 r1 F07)")
    }

    /// A refused shared key, then the same key as the owner's: saveIdentity reuses its created profile only for the same
    /// key in the same role, so the refused role-1 entry goes and a new role-0 one checks in as the owner.
    func testTheSameKeyInAnotherRoleIsANewEntry() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "{\"identity\": \"860012345678\", \"role\": 1}"
        _ = setupTransport(m, owner: "ABCDEF012345")
        let first = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session))
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        session.identityText = "8600 1234 5678"
        session.scooterID = nil
        let transport = setupTransport(m, owner: "860012345678")
        let second = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertNil(m.store.scooter(first.id), "the refused shared entry goes (never accepted)")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, second.id), 0)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 0)
    }

    /// A restored shared scooter (role 1 in its kept fields, as a backup restores it) connects as role 1.
    func testARestoredSharedScooterChecksInAsRoleOne() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let saved = try m.add(sighting, keyText: "860012345678", name: "")
        settings.set([saved.id.uuidString: "{\"role\":1,\"last_connected\":0}"], forKey: "volt.backup.profileExtras.v1")
        let transport = setupTransport(m, owner: "860012345678")
        m.connect(saved.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 1)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, saved.id), 1, "never flipped")
    }

    // MARK: - #777 r1: a key's role goes with the key

    /// F02: the owner's key added to a saved shared rider's scooter waits with role 0: its owner check sends role 0,
    /// the shared key and role stay until it passes, then the profile is the owner's (and its backup says so).
    func testAnOwnersKeyForASharedScooterChecksInAsTheOwner() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let shared = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared.id), 1)
        _ = try m.add(sighting, keyText: "8600 1234 5678", name: "")
        XCTAssertEqual(m.keys.keyText(for: shared.id), "ABCDEF012345", "the shared key stays until the owner's passes")
        XCTAssertEqual(m.keys.pendingKeyText(for: shared.id), "860012345678")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared.id), 1, "not before the check")
        let transport = setupTransport(m, owner: "860012345678")
        m.connect(shared.id, addPick: sighting.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes,
                       OutboundFrame.ownerCheck(OwnerIdentity(hex: "860012345678")!, role: .owner).bytes, "role byte 0 with the owner's key")
        XCTAssertEqual(m.keys.keyText(for: shared.id), "860012345678")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared.id), 0, "the owner's now: backups write role 0")
        XCTAssertNil((settings.dictionary(forKey: AppBackupStorage.PENDING_ROLES) as? [String: Int])?[shared.id.uuidString])
        // The next connection checks in as the owner too.
        m.connect(shared.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 0)
    }

    /// A refused owner's key for a shared scooter is dropped only because the scooter refused it, and the shared key
    /// and role stay; it was sent as the owner's (role 0), so the refusal is about the key, never the role.
    func testARefusedOwnersKeyLeavesTheSharedKeyAndRole() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let shared = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        SetupAcceptance.record(shared.id, settings: settings) // the shared key worked before
        _ = try m.add(sighting, keyText: "111122223333", name: "")
        let transport = setupTransport(m, owner: "860012345678")
        m.connect(shared.id, addPick: sighting.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 0, "sent as the owner's")
        XCTAssertEqual(m.connection?.phase, .stopped(L.keptPreviousKey))
        XCTAssertEqual(m.keys.keyText(for: shared.id), "ABCDEF012345")
        XCTAssertFalse(m.keys.hasPending(for: shared.id))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared.id), 1)
        XCTAssertNil((settings.dictionary(forKey: AppBackupStorage.PENDING_ROLES) as? [String: Int])?[shared.id.uuidString])
    }

    /// A shared rider's key never waits to replace a saved owner's key (no owner-key lockout): refused, nothing changes.
    func testASharedKeyNeverReplacesAnOwnersKey() throws {
        let m = model(ManualScheduler())
        let owner = try m.add(sighting, keyText: "860012345678", name: "Commuter")
        XCTAssertThrowsError(try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)) {
            guard case AppModel.AddError.sharedOverOwner(let why)? = $0 as? AppModel.AddError else { return XCTFail("\($0)") }
            XCTAssertEqual(why, TextCatalog.string("ios_add_shared_over_owner", "Commuter"))
        }
        XCTAssertEqual(m.keys.keyText(for: owner.id), "860012345678")
        XCTAssertFalse(m.keys.hasPending(for: owner.id))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, owner.id), 0)
    }

    /// A pending key from before roles were sent has no role kept: it is the owner's (Add took owner keys only).
    func testAnOldPendingKeyChecksInAsTheOwners() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        try m.keys.savePending("860012345678", for: s.id) // as an earlier build left it
        let transport = setupTransport(m, owner: "860012345678")
        m.connect(s.id, addPick: sighting.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 0)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 0)
    }

    /// #777 r2 F02: a shared rider typing their own saved key again (a bare key, no role given) keeps it, role 1, with
    /// nothing waiting; a bare new key is the owner's.
    func testTheSavedKeyTypedAgainKeepsItsRole() throws {
        let m = model(ManualScheduler())
        let shared = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        _ = try m.add(sighting, keyText: "abcd ef01 2345", name: "")
        XCTAssertFalse(m.keys.hasPending(for: shared.id))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared.id), 1)
        _ = try m.add(sighting, keyText: "860012345678", name: "")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, shared.id), 0)
        // The waiting key typed again keeps its own role; given in another role, that is a change to the waiting key,
        // made only once the owner confirmed it saved (#777 r3).
        _ = try m.add(sighting, keyText: "860012345678", name: "")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, shared.id), 0)
        XCTAssertThrowsError(try m.add(sighting, keyText: "860012345678", name: "", role: 1))
        _ = try m.add(sighting, keyText: "860012345678", name: "", pendingKeySaved: true, role: 1)
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, shared.id), 1)
    }

    /// #777 r2 F01/F04: a backup saved while the key was a shared rider's no longer counts once the profile is the
    /// owner's (restoring it would give a shared rider's access): Forget needs a new backup.
    func testARoleChangeNeedsANewBackup() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
        AppBackup.recordSaved(settings: settings, keys: m.keys, s.id)
        XCTAssertTrue(m.backupHoldsKeys(s.id))
        _ = try m.add(sighting, keyText: "860012345678", name: "", role: 0) // the same bytes, now as the owner's
        XCTAssertEqual(m.keys.pendingKeyText(for: s.id), "860012345678")
        _ = setupTransport(m, owner: "860012345678")
        m.connect(s.id, addPick: sighting.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 0)
        XCTAssertFalse(m.backupHoldsKeys(s.id), "the backup held it as a shared rider's")
        XCTAssertFalse(m.forget(s.id), "Forget needs a new backup")
        XCTAssertEqual(m.keys.keyText(for: s.id), "860012345678")
    }

    /// F03: My scooters' model line ends " · Shared rider" for a shared rider's scooter (MoreScreen's card).
    func testMyScootersMarksASharedRidersScooter() throws {
        let m = model(ManualScheduler())
        let shared = try m.add(sighting, keyText: "ABCDEF012345", name: "Shared", role: 1)
        let rows = m.rows()
        let row = try XCTUnwrap(rows.first { $0.id == shared.id })
        XCTAssertTrue(row.model.hasSuffix(TextCatalog.string("more_scooters_shared_suffix")), row.model)
    }

    /// #777 r1 F05, with #756's guide as Add a scooter: a shared rider's backup line for a saved scooter goes on the
    /// pending path with role 1 when the scooter is a shared rider's, and is refused (nothing saved) for an owner's.
    func testTheGuideTakesASharedLineForASavedScooter() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let shared = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        let session = SetupSession()
        session.identityText = "{\"identity\": \"860012345678\", \"role\": 1}"
        XCTAssertEqual(session.givenRole, 1)
        let transport = setupTransport(m, owner: "860012345678")
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, shared.id)
        XCTAssertEqual(m.keys.pendingKeyText(for: shared.id), "860012345678")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, shared.id), 1)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 1)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, shared.id), 1)

        let owned = try m.add(sightingB, keyText: "111122223333", name: "Commuter")
        let other = SetupSession()
        other.identityText = "{\"identity\": \"860012345678\", \"role\": 1}"
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: other))
        XCTAssertEqual(other.error, TextCatalog.string("ios_add_shared_over_owner", "Commuter"))
        XCTAssertEqual(m.keys.keyText(for: owned.id), "111122223333")
        XCTAssertFalse(m.keys.hasPending(for: owned.id))
    }

    /// The owner file's shared rider (role 1) is taken now, as Android takes it: Continue goes on with its role.
    func testAnOwnerFileForASharedRiderIsTaken() throws {
        let text = "{\"format\":\"navee-offline-owner-v1\",\"name\":\"Spare\",\"identity\":\"860012345678\",\"role\":1}"
        let file = try XCTUnwrap(SetupOwnerFile.read(Data(text.utf8)))
        XCTAssertEqual(file.role, 1)
        let session = SetupSession()
        session.identityText = file.text
        XCTAssertEqual(session.key, "860012345678")
        XCTAssertEqual(session.givenRole, 1)
    }

    // MARK: - #756 r2: an offered made key that a scooter may hold

    private let sightingB = ScanSighting(id: UUID(), name: "NAVEE", rssi: -60, advertisedPid: "25382",
                                         address: HardwareAddress(text: "02:00:00:00:00:02"))

    /// A made key offered to scooter A whose reply never came: tied to A on disk, not accepted.
    private func madeKeyWithALostReply(_ m: AppModel, _ clock: ManualScheduler) -> (SetupSession, SavedScooter, String) {
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: made, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true
            return t
        }
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertEqual(records.get(NewOwnerKey.key(first.id.uuidString)), sighting.address!.text, "tied to A before the frame")
        XCTAssertNil(m.store.scooter(first.id)?.serial, "never accepted")
        return (session, first, made)
    }

    /// F01: a key update for another saved scooter releases this setup's made key, which is tied to A: it stays whole,
    /// key, identifier and address, so Volt still finds A.
    func testAKeyUpdateKeepsATiedMadeKeysScooterWhole() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let savedB = try m.add(sightingB, keyText: "ABCDEF012345", name: "B")
        let (session, first, made) = madeKeyWithALostReply(m, clock)
        session.identityText = "8600 1234 5678"
        session.useTyped()
        session.scooterID = nil
        XCTAssertEqual(SetupConnectView.add(sightingB, model: m, session: session)?.id, savedB.id)
        let kept = try XCTUnwrap(m.store.scooter(first.id))
        XCTAssertEqual(m.keys.keyText(for: first.id), made)
        XCTAssertEqual(kept.peripheralID, sighting.id)
        XCTAssertEqual(kept.hardwareAddress, sighting.address?.text)
    }

    /// F02: the made-key route again with a different scooter B: refused before anything changes (the key is tied to
    /// A); A's profile still points at A, and nothing was sent to B. Picking A again reuses it.
    func testATiedMadeKeyIsNeverRepointedToAnotherScooter() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let (session, first, made) = madeKeyWithALostReply(m, clock)
        session.scooterID = nil
        XCTAssertTrue(SetupConnectView.tiedElsewhere(sightingB, model: m, session: session))
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        let kept = try XCTUnwrap(m.store.scooter(first.id))
        XCTAssertEqual(kept.peripheralID, sighting.id)
        XCTAssertEqual(kept.hardwareAddress, sighting.address?.text)
        XCTAssertEqual(m.keys.keyText(for: first.id), made)
        XCTAssertEqual(m.saved.count, 1, "no entry for B")
        XCTAssertFalse(SetupConnectView.tiedElsewhere(sighting, model: m, session: session))
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, first.id, "A again: the same entry")
    }

    /// F03: Try again after a refused key update offers the new key again; the saved key stays until it passes.
    func testTryAgainAfterARefusedKeyUpdateOffersTheNewKey() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let saved = try m.add(sighting, keyText: "ABCDEF012345", name: "")
        SetupAcceptance.record(saved.id, settings: settings) // the saved key worked before
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        var owner = "111111111111"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: owner, peripheral: sighting.id, address: sighting.address)
        }
        _ = try XCTUnwrap(SetupConnectView.add(sighting, model: m, session: session))
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.keptPreviousKey))
        XCTAssertFalse(m.keys.hasPending(for: saved.id))
        owner = "860012345678" // the scooter was out of reach, or the rider fixed it in the NAVEE app
        SetupConnectView.tryAgain(model: m, session: session)
        XCTAssertEqual(m.keys.pendingKeyText(for: saved.id), "860012345678", "the new key, offered again")
        XCTAssertEqual(m.keys.keyText(for: saved.id), "ABCDEF012345")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.keys.keyText(for: saved.id), "860012345678")
    }

    /// F04: a restored scooter with no key yet can take a made key: its record first, under that profile, then the key.
    func testARestoredKeylessScooterTakesAMadeKey() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = SavedScooter(name: "Restored", peripheralID: sighting.id, hardwareAddress: sighting.address?.text, advertisedPid: "25382")
        m.store.put(restored)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: made, peripheral: sighting.id, address: sighting.address)
        }
        XCTAssertTrue(SetupConnectView.savedElsewhere(sighting, model: m, session: session))
        XCTAssertEqual(SetupConnectView.keylessClaimant(sighting, model: m, session: session)?.id, restored.id)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertNotNil(records.get(NewOwnerKey.key(restored.id.uuidString)), "the made key's record")
        XCTAssertEqual(m.keys.keyText(for: restored.id), made)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.saved.count, 1)
        // A saved scooter that has a key is still refused a made key.
        let other = SetupSession()
        other.unownedTicked = true
        other.makeKey()
        XCTAssertNil(SetupConnectView.keylessClaimant(sighting, model: m, session: other))
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: other))
        XCTAssertEqual(other.error, SetupText.pickSaved)
    }

    // MARK: - #777 r3 follow-ups: the key and its role, together

    /// F1: a restored shared rider's profile with no key takes a bare key in its own role (1), and checks in as 1.
    func testARestoredKeylessSharedRiderKeepsItsRoleForABareKey() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = SavedScooter(name: "Spare", peripheralID: sighting.id, hardwareAddress: sighting.address?.text, advertisedPid: "25382")
        m.store.put(restored)
        settings.set([restored.id.uuidString: "{\"role\":1}"], forKey: "volt.backup.profileExtras.v1")
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        XCTAssertNil(session.givenRole)
        let transport = setupTransport(m, owner: "860012345678")
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, restored.id), 1)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(ownerChecks(transport()).first?.bytes[6], 1)
    }

    /// F2: a waiting owner's key with the saved shared key's bytes keeps its role when the bytes are typed bare again,
    /// and the same bytes given in the other role count as a change (shown first).
    func testAWaitingKeysRoleIsKeptAndProtected() throws {
        let m = model(ManualScheduler())
        let s = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
        _ = try m.add(sighting, keyText: "860012345678", name: "", role: 0)
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 0)
        _ = try m.add(sighting, keyText: "8600 1234 5678", name: "")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 0, "a bare key keeps the waiting key's role")
        XCTAssertNil(m.pendingKeyAtRisk(sighting, keyText: "860012345678"))
        XCTAssertEqual(m.pendingKeyAtRisk(sighting, keyText: "860012345678", role: 1), "860012345678", "the other role is a change")
        XCTAssertThrowsError(try m.add(sighting, keyText: "860012345678", name: "", role: 1)) {
            XCTAssertEqual($0 as? AppModel.AddError, .pendingKeyNotSaved)
        }
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 0)
    }

    /// F3: a promotion a stop interrupted is finished at launch: promoted, the profile takes the journalled role; not
    /// promoted, nothing changes. Either way the journal goes.
    func testAnInterruptedPromotionIsFinishedAtLaunch() throws {
        let m = model(ManualScheduler())
        let promoted = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
        let waiting = try m.add(sightingB, keyText: "ABCDEF012345", name: "", role: 1)
        try m.keys.savePending("111122223333", for: waiting.id)
        AppBackupStorage.setPendingRole(defaults: settings, waiting.id, role: 0)
        AppBackupStorage.setPromoting(defaults: settings, promoted.id, role: 0) // its key passed, then Volt stopped
        AppBackupStorage.setPromoting(defaults: settings, waiting.id, role: 0)  // stopped before the promotion
        m.finishPromotions()
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, promoted.id), 0)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, waiting.id), 1, "never promoted: unchanged")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, waiting.id), 0)
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING))
    }

    /// F6: a shared rider's line for an owner's scooter with a key waiting is refused with its own words first.
    func testASharedLineForAnOwnersScooterIsRefusedBeforeTheWaitingKeySheet() throws {
        let m = model(ManualScheduler())
        let owner = try m.add(sighting, keyText: "860012345678", name: "Commuter")
        _ = try m.add(sighting, keyText: "ABCDEF012345", name: "")
        XCTAssertNotNil(m.pendingKeyAtRisk(sighting, keyText: "111122223333", role: 1))
        XCTAssertEqual(m.sharedOverOwner(sighting, role: 1), TextCatalog.string("ios_add_shared_over_owner", "Commuter"))
        XCTAssertNil(m.sharedOverOwner(sighting, role: nil))
        XCTAssertEqual(m.keys.pendingKeyText(for: owner.id), "ABCDEF012345")
    }

    /// F7: the same bytes as the saved shared key, imported as the owner's and refused: Try again offers the owner's
    /// role again (the key and its role together), never the shared one.
    func testTryAgainAfterARefusedRoleChangeOffersTheNewRole() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
        SetupAcceptance.record(s.id, settings: settings) // the shared key worked before
        let session = SetupSession()
        session.identityText = "{\"identity\": \"860012345678\", \"role\": 0}"
        XCTAssertEqual(session.givenRole, 0)
        _ = setupTransport(m, owner: "111122223333") // refuses
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, s.id)
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 0)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.keptPreviousKey))
        XCTAssertFalse(m.keys.hasPending(for: s.id))
        SetupConnectView.tryAgain(model: m, session: session)
        XCTAssertEqual(m.keys.pendingKeyText(for: s.id), "860012345678")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 0, "the owner's role offered again")
    }

    // MARK: - #756 r3 follow-ups: made keys on restored scooters, and a second key after a lost reply

    private var records: NewOwnerKey.PrefRecords { NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings))) }

    /// A restored profile with no key, claiming `at` (optionally with the serial it kept).
    private func restoredKeyless(_ m: AppModel, at s: ScanSighting, serial: String? = nil) -> SavedScooter {
        let p = SavedScooter(name: "Restored", peripheralID: s.id, hardwareAddress: s.address?.text, advertisedPid: "25382", serial: serial)
        m.store.put(p)
        return p
    }

    /// F01: a made key tied to A (lost reply) is refused for scooter B even when B is a restored scooter with no key.
    func testATiedMadeKeyNeverGoesToARestoredScooter() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sightingB)
        let (session, first, _) = madeKeyWithALostReply(m, clock)
        session.scooterID = nil
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        XCTAssertNil(m.keys.keyText(for: restored.id), "B got nothing")
        XCTAssertNil(records.get(NewOwnerKey.key(restored.id.uuidString)))
        XCTAssertEqual(m.store.scooter(first.id)?.peripheralID, sighting.id, "A still matched")
    }

    /// F02: a made key refused by a restored scooter, then its own owner key (as imported) passes: the made-key record
    /// goes with the made key it replaced, so no write-down popup shows for the imported key.
    func testAnImportedKeyNeverGetsTheMadeKeyPopup() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        var owner = "860012345678"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: owner, peripheral: sighting.id, address: sighting.address)
        }
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        session.useTyped()
        session.identityText = "8600 1234 5678"
        session.scooterID = nil
        owner = "860012345678"
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.keys.keyText(for: restored.id), "860012345678")
        XCTAssertNil(records.get(NewOwnerKey.key(restored.id.uuidString)), "the made-key record retired")
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(restored.id)!, key: "860012345678", settings: settings))
    }

    /// F03/F04: a made key for a restored profile whose earlier popup was shown and which kept its serial: no popup
    /// before the scooter accepts this key, and its popup once it does.
    func testAMadeKeyOnARestoredProfileGetsItsOwnPopupOnlyOnceAccepted() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting, serial: "N2538000US0000001")
        MadeKeyPromptHost.recordShown(restored.id, settings: settings) // an earlier made key's popup
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: made, peripheral: sighting.id, address: sighting.address)
        }
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(restored.id)!, key: made, settings: settings), "not before the owner check")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertTrue(MadeKeyPromptHost.due(m.store.scooter(restored.id)!, key: made, settings: settings), "this key's popup")
    }

    /// F05: Back after a made key went to a restored scooter, then Continue: the same key, and the scooter can be picked
    /// again (no second key, no greyed row).
    func testAMadeKeyOnARestoredScooterResumes() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        _ = setupTransport(m, owner: "860012345678") // refuses the made key
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        clock.advance(3_000)
        session.scooterID = nil
        XCTAssertEqual(SetupNewKeyView.earlierMadeKey(model: m, session: session), made, "Continue: the same key")
        XCTAssertTrue(SetupConnectView.madeKeyMayPick(sighting, model: m, session: session))
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        XCTAssertEqual(m.keys.keyText(for: restored.id), made)
        XCTAssertEqual(m.saved.count, 1)
    }

    /// F06/F07: made key K1 offered to A (reply lost), then typed K2 for A: it goes on the key-update path, A refuses
    /// K2, and K1's tie to A stays (the refusal was K2's); Try again offers K2 again, never K1.
    func testASecondKeyRefusedAfterALostReplyKeepsTheFirstKeysTie() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let (session, first, made) = madeKeyWithALostReply(m, clock)
        _ = setupTransport(m, owner: made) // A holds K1 after all
        session.useTyped()
        session.identityText = "1111 2222 3333"
        session.scooterID = nil
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, first.id)
        XCTAssertNotNil(session.keyUpdatePick, "the key-update path")
        XCTAssertEqual(m.keys.pendingKeyText(for: first.id), "111122223333")
        clock.advance(3_000)
        // K1 never passed an owner check (its reply was lost): the stop says the scooter refused K2, never that K1
        // "worked before" (#831 r1 F01).
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        XCTAssertEqual(records.get(NewOwnerKey.key(first.id.uuidString)), sighting.address!.text, "K1 still tied to A")
        XCTAssertEqual(m.keys.keyText(for: first.id), made)
        SetupConnectView.tryAgain(model: m, session: session)
        XCTAssertEqual(m.keys.pendingKeyText(for: first.id), "111122223333", "Try again offers K2")
        // Another scooter afterwards: A's profile stays whole (still tied).
        session.scooterID = nil
        session.identityText = "4444 5555 6666"
        _ = SetupConnectView.add(sightingB, model: m, session: session)
        XCTAssertEqual(m.store.scooter(first.id)?.peripheralID, sighting.id)
        XCTAssertEqual(m.store.scooter(first.id)?.hardwareAddress, sighting.address?.text)
    }

    // MARK: - #785 r1 follow-ups: the restored scooter's made key goes to one scooter only

    /// F6: a made key given to restored scooter A, offered there (reply lost: tied to A), is refused for scooter B
    /// after Continue reuses it.
    func testARestoredScootersOfferedMadeKeyNeverGoesToAnotherScooter() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: made, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true
            return t
        }
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        clock.advance(3_000)
        XCTAssertEqual(records.get(NewOwnerKey.key(restored.id.uuidString)), sighting.address!.text, "tied to A")
        session.scooterID = nil
        XCTAssertEqual(SetupNewKeyView.earlierMadeKey(model: m, session: session), made)
        XCTAssertTrue(SetupConnectView.tiedElsewhere(sightingB, model: m, session: session))
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        XCTAssertEqual(m.saved.count, 1)
        XCTAssertEqual(m.keys.keyText(for: restored.id), made, "A keeps it")
    }

    /// F6: a made key given to restored scooter A but never offered goes back when B is picked: A is keyless again, and
    /// only B's new entry holds the key.
    func testARestoredScootersUnofferedMadeKeyMovesToTheNewPick() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        _ = setupTransport(m, owner: made)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        XCTAssertEqual(records.get(NewOwnerKey.key(restored.id.uuidString)), NewOwnerKey.MADE, "not offered yet")
        session.scooterID = nil
        let b = try XCTUnwrap(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertNotEqual(b.id, restored.id)
        XCTAssertNil(m.keys.keyText(for: restored.id), "A keyless again")
        XCTAssertNil(records.get(NewOwnerKey.key(restored.id.uuidString)))
        XCTAssertEqual(m.keys.keyText(for: b.id), made)
        XCTAssertNil(session.madeKeylessID)
    }

    /// F4: the restored scooter's made key isn't retried while another key waits for it (the owner check would send
    /// that one): refused with the saved-scooter words instead.
    func testARestoredScootersMadeKeyIsntRetriedOverAWaitingKey() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        _ = setupTransport(m, owner: "860012345678") // refuses the made key
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        clock.advance(3_000)
        try m.keys.savePending("860012345678", for: restored.id) // a typed key, its attempt left unfinished
        session.scooterID = nil
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertEqual(session.error, SetupText.pickSaved)
        XCTAssertEqual(m.keys.pendingKeyText(for: restored.id), "860012345678", "the waiting key stays")
    }

    /// F1: accepting a made key that waited (MadeKeyPromptHost.accepted) tells the popup host to check at once.
    func testAMadeKeysAcceptanceTellsThePopupHost() {
        let id = UUID()
        MadeKeyPromptHost.newKey(id, settings: settings)
        let told = expectation(forNotification: MadeKeyPromptHost.acceptedNotice, object: nil)
        MadeKeyPromptHost.accepted(id, settings: settings)
        wait(for: [told], timeout: 1)
        XCTAssertFalse((settings.stringArray(forKey: MadeKeyPromptHost.awaitingKey) ?? []).contains(id.uuidString))
    }

    // MARK: - #789 r1

    /// A key store whose writes or deletes to accounts ending in a suffix fail (the Keychain refusing).
    private final class FlakySecrets: SecretBackend {
        let inner = InMemorySecretBackend()
        var failWrites: String?
        var failDeletes: String?
        var failReads: String?
        func read(account: String) throws -> Data? {
            if let f = failReads, account.hasSuffix(f) { throw SecretStoreError.invalidKey }
            return try inner.read(account: account)
        }
        func write(_ data: Data, account: String) throws {
            if let f = failWrites, account.hasSuffix(f) { throw SecretStoreError.invalidKey }
            try inner.write(data, account: account)
        }
        func delete(account: String) throws {
            if let f = failDeletes, account.hasSuffix(f) { throw SecretStoreError.invalidKey }
            try inner.delete(account: account)
        }
    }

    /// P2: a made key given to a restored profile that kept its serial is sent without a tie (the serial rules), so the
    /// send itself is recorded; with the reply lost, another pick neither takes the key back nor gets it.
    func testASentMadeKeyOnARestoredProfileWithASerialIsKept() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting, serial: "N2538000US0000001")
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: made, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true
            return t
        }
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        clock.advance(3_000)
        XCTAssertFalse(SetupAcceptance.accepted(restored.id, settings: settings), "the reply was lost")
        XCTAssertTrue(NewOwnerKey.offered(records.get(NewOwnerKey.key(restored.id.uuidString))), "the send is recorded")
        session.scooterID = nil
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        XCTAssertEqual(m.keys.keyText(for: restored.id), made, "kept: the scooter may hold it")
        XCTAssertEqual(m.saved.count, 1)
    }

    /// P3 2: a key save that fails puts the old role back: the waiting key stays in its own role.
    func testAFailedSaveKeepsTheWaitingKeysRole() throws {
        let secrets = FlakySecrets()
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, settings: settings,
                         makeScheduler: { ManualScheduler() }, policyClock: ManualScheduler())
        let s = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
        _ = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 1)
        secrets.failWrites = ".pending"
        XCTAssertThrowsError(try m.add(sighting, keyText: "111122223333", name: "", pendingKeySaved: true, role: 0))
        XCTAssertEqual(m.keys.pendingKeyText(for: s.id), "ABCDEF012345")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 1, "the waiting key keeps its role")
    }

    /// P3 3: a made key taken back from a restored profile leaves it in the role it was restored with.
    func testATakenBackMadeKeyRestoresTheProfilesRole() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting)
        settings.set([restored.id.uuidString: "{\"role\":1}"], forKey: "volt.backup.profileExtras.v1")
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        _ = setupTransport(m, owner: session.key!)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, restored.id), 0, "a made key is the owner's")
        session.scooterID = nil
        _ = try XCTUnwrap(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertNil(m.keys.keyText(for: restored.id))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, restored.id), 1, "back to its restored role")
    }

    /// P3 4: Try again repeats the role the first attempt used, the waiting key's own for bare bytes.
    func testTryAgainRepeatsTheRoleTheAttemptUsed() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        try m.keys.savePending("860012345678", for: s.id)
        AppBackupStorage.setPendingRole(defaults: settings, s.id, role: 1)
        let session = SetupSession()
        session.identityText = "8600 1234 5678" // bare: keeps the waiting key's role 1
        _ = setupTransport(m, owner: "111122223333") // refuses
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, s.id)
        XCTAssertEqual(session.keyUpdateRole, 1)
        clock.advance(3_000)
        XCTAssertFalse(m.keys.hasPending(for: s.id))
        SetupConnectView.tryAgain(model: m, session: session)
        XCTAssertEqual(m.keys.pendingKeyText(for: s.id), "860012345678")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, s.id), 1, "the same role as the first attempt")
    }

    /// P3 5: a promotion whose delete failed (the saved key already is the waiting one) counts as done: the role is
    /// finished, now and at launch.
    func testAPromotionWhoseDeleteFailedIsFinished() throws {
        let secrets = FlakySecrets()
        let clock = ManualScheduler()
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
        let s = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        _ = try m.add(sighting, keyText: "860012345678", name: "", role: 0)
        secrets.failDeletes = ".pending"
        _ = setupTransport(m, owner: "860012345678")
        m.connect(s.id, addPick: sighting.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.keys.keyText(for: s.id), "860012345678")
        XCTAssertEqual(m.keys.promoted(s.id), true)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 0)
        // The same at launch, from the journal.
        AppBackupStorage.setProfileRole(defaults: settings, s.id, role: 1)
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 0)
        m.finishPromotions()
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 0)
    }

    // MARK: - #789 r2

    /// P2: a made key on a restored profile with a serial is refused, then retried: the retry's send is recorded too, so
    /// with its reply lost another scooter is refused and the key is kept.
    func testARetriedMadeKeyOnARestoredProfileIsRecordedAgain() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let restored = restoredKeyless(m, at: sighting, serial: "N2538000US0000001")
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        _ = setupTransport(m, owner: "860012345678") // the scooter still holds an old binding: refused
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        clock.advance(3_000)
        let k = NewOwnerKey.key(restored.id.uuidString)
        XCTAssertEqual(records.get(k), NewOwnerKey.OFFERED, "refused: offered, untied")
        // The owner clears the binding; the retry is accepted, and its reply is lost.
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: made, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true
            return t
        }
        _ = m.connect(restored.id, fresh: true)
        clock.advance(3_000)
        XCTAssertFalse(NewOwnerKey.tie(records.get(k)).isEmpty, "the retry's send is recorded as a tie")
        session.scooterID = nil
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        XCTAssertEqual(m.keys.keyText(for: restored.id), made, "kept: the scooter may hold it")
        XCTAssertEqual(m.saved.count, 1)
    }

    /// P3 2: a made key that can't be deleted when another scooter is picked stays, in the owner's role, and the pick
    /// saves nothing.
    func testAMadeKeyThatCantBeTakenBackKeepsTheOwnersRole() throws {
        let secrets = FlakySecrets()
        let clock = ManualScheduler()
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
        let restored = restoredKeyless(m, at: sighting)
        settings.set([restored.id.uuidString: "{\"role\":1}"], forKey: "volt.backup.profileExtras.v1")
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        _ = setupTransport(m, owner: made)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, restored.id)
        session.scooterID = nil
        secrets.failDeletes = restored.id.uuidString
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, SetupText.newSaveFailed)
        XCTAssertEqual(m.keys.keyText(for: restored.id), made)
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, restored.id), 0, "never labelled shared")
        XCTAssertEqual(records.get(NewOwnerKey.key(restored.id.uuidString)), NewOwnerKey.MADE, "its record stays")
        XCTAssertEqual(m.saved.count, 1)
    }

    /// P3 3: a shared rider's new shared key passes but the waiting copy can't be deleted: the copy keeps its role 1,
    /// now and at launch, and the role goes with the copy once it can be deleted.
    func testAWaitingCopyKeepsItsRoleUntilItGoes() throws {
        let secrets = FlakySecrets()
        let clock = ManualScheduler()
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
        let s = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        _ = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
        secrets.failDeletes = ".pending"
        _ = setupTransport(m, owner: "860012345678")
        m.connect(s.id, addPick: sighting.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.keys.keyText(for: s.id), "860012345678")
        XCTAssertTrue(m.keys.hasPending(for: s.id), "the delete failed")
        XCTAssertEqual(AppBackupStorage.pendingRoleEntry(defaults: settings, s.id), 1, "the copy keeps its role")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 1)
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 1) // a stop mid-promotion, as journalled
        let finish = { m.finishPromotions() }
        finish()
        XCTAssertEqual(AppBackupStorage.pendingRoleEntry(defaults: settings, s.id), 1, "still waiting: still role 1")
        secrets.failDeletes = nil
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 1)
        finish()
        XCTAssertFalse(m.keys.hasPending(for: s.id))
        XCTAssertNil(AppBackupStorage.pendingRoleEntry(defaults: settings, s.id), "gone with the copy")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 1)
    }

    /// P3 4: the saved key can't be read at launch: the promotion isn't known, so its journal stays; once readable, the
    /// promotion is finished with its role.
    func testAnUnreadableKeyKeepsThePromotionJournal() throws {
        let secrets = FlakySecrets()
        let clock = ManualScheduler()
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
        let s = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        _ = try m.add(sighting, keyText: "860012345678", name: "", role: 0)
        // Volt stopped after the saved-key write, before the waiting copy's delete.
        try secrets.inner.write(XCTUnwrap(secrets.inner.read(account: s.id.uuidString + ".pending")), account: s.id.uuidString)
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 0)
        secrets.failReads = s.id.uuidString
        XCTAssertNil(m.keys.promoted(s.id))
        m.finishPromotions()
        XCTAssertNotNil(settings.object(forKey: AppBackupStorage.PROMOTING), "kept for later")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 1)
        secrets.failReads = nil
        m.finishPromotions()
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 0, "the owner key is labelled the owner's")
    }

    // MARK: - #789 rounds 3-4: promotion recovery

    /// Launch recovery takes onOpened's steps after a promotion: the made-key record of the key it replaced goes
    /// (MadeKeyPromptHost.retired), and an account number's key gets its route word (AccountKeyOffers.promoted).
    func testRecoveryRetiresTheMadeKeyAndSavesTheAccountRoute() throws {
        let m = model(ManualScheduler())
        let s = try m.add(sighting, keyText: "860012345678", name: "", role: 0)
        _ = try records.write(NewOwnerKey.key(s.id.uuidString), NewOwnerKey.MADE) // the key it replaced was a made one
        AccountKeyOffers.pendingRoute(defaults: settings, s.id, key: "860012345678", route: KeyRoute.ACCOUNT_ID)
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 0, key: "860012345678") // promoted, then a stop
        m.finishPromotions()
        XCTAssertNil(records.get(NewOwnerKey.key(s.id.uuidString)), "no write-down popup for a key Volt didn't make")
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: settings, s.id), KeyRoute.saved(KeyRoute.ACCOUNT_ID))
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING))
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING_KEYS))
    }

    /// An open journal never puts its role on another key: a key saved since (the journal kept open by a locked
    /// Keychain) keeps the role it was saved with, and the journal goes.
    func testAnOpenJournalNeverLabelsAnotherKey() throws {
        let m = model(ManualScheduler())
        let s = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 0, key: "ABCDEF012345") // journalled for another key
        m.finishPromotions()
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 1, "the saved key keeps its own role")
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING))
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING_KEYS))
    }

    /// #829 r1 F03: the waiting copy is gone but the saved key can't be read (a locked Keychain at launch): the
    /// promotion isn't known, so the journal stays, fingerprint and all, and the owner key never keeps the shared
    /// rider's role for good. Once readable, it finishes.
    func testAnUnreadableSavedKeyKeepsTheJournalWhenNothingWaits() throws {
        let secrets = FlakySecrets()
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, settings: settings,
                         makeScheduler: { ManualScheduler() }, policyClock: ManualScheduler())
        let s = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        // The owner key's promotion went through (saved, waiting copy deleted), then Volt stopped before the role.
        try m.keys.save("860012345678", for: s.id)
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 0, key: "860012345678")
        XCTAssertFalse(m.keys.hasPending(for: s.id))
        secrets.failReads = s.id.uuidString // the saved slot only; the pending slot reads as empty
        m.finishPromotions()
        XCTAssertNotNil(settings.object(forKey: AppBackupStorage.PROMOTING), "kept: not known")
        XCTAssertNotNil(settings.object(forKey: AppBackupStorage.PROMOTING_KEYS), "with its fingerprint")
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 1, "unchanged until known")
        secrets.failReads = nil
        m.finishPromotions()
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 0, "the owner key is the owner's")
    }

    /// A journal the locked Keychain kept open finishes before a key edit reads or writes roles (and before Forget and
    /// a backup, through the same AppModel.finishPromotions).
    func testAnOpenJournalFinishesBeforeAKeyEdit() throws {
        let secrets = FlakySecrets()
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, settings: settings,
                         makeScheduler: { ManualScheduler() }, policyClock: ManualScheduler())
        let s = try m.add(sighting, keyText: "ABCDEF012345", name: "", role: 1)
        _ = try m.add(sighting, keyText: "860012345678", name: "", role: 0)
        // Volt stopped after the saved-key write; the next launch found the Keychain locked, so the journal stayed.
        try secrets.inner.write(XCTUnwrap(secrets.inner.read(account: s.id.uuidString + ".pending")), account: s.id.uuidString)
        AppBackupStorage.setPromoting(defaults: settings, s.id, role: 0, key: "860012345678")
        secrets.failReads = s.id.uuidString
        m.finishPromotions()
        XCTAssertNotNil(settings.object(forKey: AppBackupStorage.PROMOTING), "kept while the Keychain is locked")
        secrets.failReads = nil
        // Unlocked: the next key edit (another scooter here) finishes it first.
        _ = try m.add(sightingB, keyText: "111122223333", name: "")
        XCTAssertNil(settings.object(forKey: AppBackupStorage.PROMOTING))
        XCTAssertEqual(AppBackupStorage.profileRole(defaults: settings, s.id), 0, "the promoted owner key is the owner's")
        XCTAssertFalse(m.keys.hasPending(for: s.id))
    }

    /// #773 reconcile: an account number's key is recorded before every untied send too. Its scooter accepted it once
    /// (the serial rules, so offer() sends without a tie), then refused it (untied). A retry whose reply is lost is
    /// tied first: the record says which scooter may hold it, and the key is kept.
    func testAnUntiedAccountKeysRetryIsRecorded() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let key = AccountNumberKey.key("12345678").key!
        let p = restoredKeyless(m, at: sighting, serial: "N2538000US0000001")
        try m.keys.save(key, for: p.id)
        let offers = AccountKeyOffers.Records(settings)
        let k = NewOwnerKey.key(p.id.uuidString)
        _ = try offers.write(k, NewOwnerKey.OFFERED)
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: key, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true
            return t
        }
        _ = m.connect(p.id, fresh: true)
        drainMain(); clock.advance(3_000); drainMain()
        XCTAssertNotEqual(m.connection?.phase, .ready, "the reply was lost")
        XCTAssertEqual(offers.get(k), sighting.address!.text, "tied before the owner check")
        XCTAssertEqual(m.keys.keyText(for: p.id), key, "kept: the scooter may hold it")
    }

    // MARK: - #823 r1 F02: a typed key's send is held as a made or account key's is

    /// A mistyped key an unowned scooter took, its reply lost: the rider corrects the typo, and the key the scooter may
    /// hold (one the rider doesn't know) is kept, whole, with the scooter's identifier and address. The corrected key
    /// goes to the same scooter the pending way, so the saved key stays until the scooter accepts the new one.
    func testATypedKeyWhoseReplyWasLostIsKeptWhenCorrected() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679", right = "860012345678"
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: typo, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true // the scooter took the mistyped key; its answer never came
            return t
        }
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        let offers = AccountKeyOffers.Records(settings), k = NewOwnerKey.key(first.id.uuidString)
        XCTAssertEqual(offers.get(k), NewOwnerKey.MADE, "recorded before the scooter exists")
        clock.advance(3_000)
        XCTAssertFalse(SetupAcceptance.accepted(first.id, settings: settings), "the reply was lost")
        XCTAssertEqual(offers.get(k), sighting.address!.text, "tied before the owner check")
        // The rider sees the typo, goes back and types the right key.
        session.identityText = right
        session.scooterID = nil
        let second = SetupConnectView.add(sighting, model: m, session: session)
        let kept = m.store.scooter(first.id)
        XCTAssertNotNil(kept, "never released: the scooter may hold the mistyped key")
        XCTAssertEqual(m.keys.keyText(for: first.id), typo, "the key the scooter may hold is kept")
        XCTAssertEqual(kept?.peripheralID, sighting.id, "whole: its identifier")
        XCTAssertEqual(kept?.hardwareAddress, sighting.address!.text, "and its address")
        XCTAssertEqual(second?.id, first.id, "the corrected key goes to that scooter, the pending way")
        XCTAssertEqual(m.keys.pendingKeyText(for: first.id), right)
        XCTAssertEqual(m.saved.count, 1)
        XCTAssertFalse(MadeKeyPromptHost.due(kept!, key: typo, settings: settings), "no made-key popup for a typed key")
    }

    /// #989 F06 (Android's TypedKeyOfferValidation.anotherWayKeepsTie, rows W2-W6): the typed key's owner check went to
    /// the wrong scooter W and its reply was lost, so the key is tied to W. Picking the rider's own scooter R with the
    /// same key is refused ("went to another scooter first"), and Set up another way is the way on: W's scooter stays
    /// whole (key and tie, in My scooters), setup stops treating it as its own, and the same key picked next gets a
    /// scooter and a record of its own, tied to R. Nothing is released or deleted; W's scooter still refuses R.
    func testATiedTypedKeyHasAWayOnFromSetup() {
        let clock = ManualScheduler()
        let m = model(clock)
        let key = "860012345678", elsewhere = TextCatalog.string("ble_failed_new_key_elsewhere")
        lostReply(m, owner: key, address: sighting.address)
        let session = SetupSession()
        session.have = SetupWays.HAVE_YES
        session.path = .identity
        session.identityText = key
        let w = SetupConnectView.add(sighting, model: m, session: session)!
        let kW = NewOwnerKey.key(w.id.uuidString)
        XCTAssertFalse(SetupConnectView.tiedTypedKey(model: m, session: session, scooter: w.id), "W1: never offered yet, no way on")
        clock.advance(3_000)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(kW), sighting.address!.text, "tied to W, the reply lost")
        // W2: the attempt on W stopped: the way on shows (the footer adds it only while not busy).
        XCTAssertTrue(SetupConnectView.tiedTypedKey(model: m, session: session, scooter: w.id))
        XCTAssertFalse(SetupConnectView.tiedTypedKey(model: m, session: session, scooter: UUID()), "not another scooter's attempt")
        // W3: the same key picked for R: refused, the tie unchanged, the way on shown under the refusal.
        m.dropConnection()
        session.scooterID = nil
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, elsewhere)
        XCTAssertTrue(SetupConnectView.tiedTypedKey(model: m, session: session))
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(kW), sighting.address!.text, "tie unchanged")
        // W4: Set up another way: back to the routes; W's scooter kept whole, no longer setup's own.
        let router = Router()
        SetupConnectView.anotherWay(model: m, session: session, router: router)
        XCTAssertEqual(router.path.last, .setup(.ways), "back to the ways (#994), its first question behind it")
        XCTAssertEqual(router.path.first, .setup(.path))
        XCTAssertNil(session.createdID); XCTAssertNil(session.scooterID); XCTAssertNil(session.error)
        XCTAssertNotNil(m.store.scooter(w.id), "kept in My scooters")
        XCTAssertEqual(m.keys.keyText(for: w.id), key, "with the key W may hold")
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(kW), sighting.address!.text, "and its tie")
        XCTAssertFalse(SetupConnectView.tiedTypedKey(model: m, session: session), "setup's own scooter is none now")
        // W5: the same key typed again, R picked: a scooter of its own, recorded never offered before it exists.
        m.makeTransport = { [sightingB] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: key, peripheral: sightingB.id, address: sightingB.address)
        }
        let r = SetupConnectView.add(sightingB, model: m, session: session)
        XCTAssertNil(session.error)
        XCTAssertNotNil(r); XCTAssertNotEqual(r?.id, w.id)
        XCTAssertEqual(m.saved.count, 2)
        let kR = NewOwnerKey.key(r!.id.uuidString)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(kR), NewOwnerKey.MADE, "its own record, never offered")
        // W6: sent to R and tied to it; W's scooter still refuses R.
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready, "the owner check went to R")
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(kR), sightingB.address!.text, "tied to R")
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(kW), sighting.address!.text, "W's tie unchanged")
        XCTAssertEqual(NewOwnerKey.offer(AccountKeyOffers.Records(settings).get(kW), savedMac: nil, address: sightingB.address!.text), .ELSEWHERE)
        XCTAssertFalse(MadeKeyPromptHost.due(r!, key: key, settings: settings), "no made-key popup for a typed key")
        // #1016 r2: setup ends (skipped): a Couldn't connect report on W, whose attempts were made during setup before
        // Set up another way let go of it, still says so, as one on R does; another scooter's doesn't. #1037 r1 F02: W's
        // names the typed key's way it was tried with, never the way chosen after it.
        session.path = .restore
        session.endWithReport()
        XCTAssertEqual(session.report(for: w.id)["recorded"], .bool(true), "W's attempts were made during setup")
        XCTAssertEqual(session.report(for: w.id)["way"], .string(SetupFlow.Path.identity.rawValue), "the way W was tried with")
        XCTAssertEqual(session.report(for: r!.id)["recorded"], .bool(true))
        XCTAssertEqual(session.report(for: UUID())["recorded"], .bool(false))
    }

    /// #1037 r1 F02: a scooter "Set up another way" let go of keeps setup's report as it was then (the way it was tried
    /// with, the refusal it gave), during setup and once setup ends, not the way chosen after; a later pick that tries
    /// it again reports the way it's tried with then. Android's setUpAnotherWay drops setup's pointers to it, so its
    /// report says recorded false; the iPhone keeps them since #1016 r2 (IOS-ANDROID-DIFFERENCES).
    func testALetGoScooterReportsTheWayItWasTriedWith() {
        let m = model(ManualScheduler())
        let session = SetupSession()
        session.have = SetupWays.HAVE_YES
        session.navee = SetupWays.NAVEE_KEEP
        session.path = .identity
        let typed = UUID(), own = UUID(), restored = UUID()
        session.createdID = own
        session.scooterID = typed
        session.recordRefusal(SetupWays.SHOWN_OWNER_REJECTED)
        let tried = session.setupReport()
        XCTAssertEqual(tried["way"], .string(SetupFlow.Path.identity.rawValue))
        SetupConnectView.anotherWay(model: m, session: session, router: Router())
        XCTAssertEqual(session.createdID, own, "not tied: setup's own scooter stays until the next pick decides")
        XCTAssertNil(session.scooterID)
        // The restore way next: its scooter reports it; the let-go ones keep the typed key's way and its refusal.
        session.path = .restore
        session.refusalShown = nil
        session.scooterID = restored
        XCTAssertEqual(session.report(for: typed), tried, "during setup")
        XCTAssertEqual(session.report(for: own), tried, "setup's own, let go of with the typed key's way")
        XCTAssertEqual(session.report(for: restored)["way"], .string(SetupFlow.Path.restore.rawValue))
        // Picked again on the restore way: tried with it now.
        session.scooterID = typed
        XCTAssertEqual(session.report(for: typed)["way"], .string(SetupFlow.Path.restore.rawValue))
        session.endWithReport()
        XCTAssertNil(session.scooterID)
        XCTAssertEqual(session.report(for: own), tried, "after setup ends, as the review's trigger")
        XCTAssertEqual(session.report(for: own)["refusal_shown"], .string(SetupWays.SHOWN_OWNER_REJECTED))
        XCTAssertEqual(session.report(for: typed)["way"], .string(SetupFlow.Path.restore.rawValue), "tried again")
        XCTAssertEqual(session.report(for: UUID())["recorded"], .bool(false))
    }

    /// #989 F01 + F03: a typed key's tie and a made key's record merged onto setup's own scooter by a restore: setup
    /// releases it only when both let it go (Android's mayRemoveCreated); a made tie keeps it whole.
    func testAMergedMadeTieKeepsSetupsTypedScooter() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679", right = "860012345678"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: right, peripheral: sighting.id, address: sighting.address)
        }
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        m.dropConnection()
        let k = NewOwnerKey.key(first.id.uuidString)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), NewOwnerKey.MADE, "the typed key never offered")
        // A made record tied to another scooter lands on the same profile (a restore's merge).
        _ = try? NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings))).write(k, "02:00:00:00:00:7E")
        session.identityText = right
        session.scooterID = nil
        SetupConnectView.release(model: m, session: session)
        XCTAssertNotNil(m.store.scooter(first.id), "a made tie keeps it whole: that scooter may hold the key")
        XCTAssertEqual(m.keys.keyText(for: first.id), typo)
    }

    /// #831 r1 F03: after a relaunch Volt reconnects by the saved identifier, with no advertisement to read an address
    /// from. The scooter that took the typed key (tied to its address) is that very scooter, never "another scooter":
    /// the owner check goes out, and Try again recovers without a scan. Made and account keys share the path.
    func testAfterARelaunchTheTiedScooterIsStillItself() {
        let clock = ManualScheduler()
        let storage = InMemoryScooterListStorage(), secrets = InMemorySecretBackend()
        let m = AppModel(storage: storage, secrets: secrets, settings: settings, makeScheduler: { clock }, policyClock: clock)
        let typo = "860012345679"
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: typo, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true
            return t
        }
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        let k = NewOwnerKey.key(first.id.uuidString)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), sighting.address!.text, "tied to its address")
        m.dropConnection()
        // Volt relaunches: the same stores, a new model, and a reconnect by the saved identifier (no address heard).
        let again = AppModel(storage: storage, secrets: secrets, settings: settings, makeScheduler: { clock }, policyClock: clock)
        again.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: typo, peripheral: sighting.id, address: nil)
        }
        _ = again.connect(first.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(again.connection?.phase, .ready, "the owner check went to the scooter that holds the key")
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), sighting.address!.text, "still tied to the same address")
    }

    /// #831 r1 F01: the corrected key goes to the kept scooter the pending way; when the scooter refuses it, the stop
    /// never claims the mistyped key "worked before": it was never accepted.
    func testARefusedCorrectionNeverSaysTheKeptKeyWorked() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679", right = "860012345678"
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: typo, peripheral: sighting.id, address: sighting.address)
            t.dropOwnerCheckReply = true
            return t
        }
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        _ = setupTransport(m, owner: typo) // it holds the mistyped key and answers this time: the correction is refused
        session.identityText = right
        session.scooterID = nil
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, first.id)
        clock.advance(3_000)
        guard case .stopped(let why)? = m.connection?.phase else { return XCTFail("refused") }
        XCTAssertNotEqual(why, L.keptPreviousKey, "the mistyped key never passed an owner check")
        XCTAssertEqual(m.keys.keyText(for: first.id), typo, "and it is kept")
        XCTAssertFalse(m.keys.hasPending(for: first.id))
    }

    // MARK: - #831 r2: one identity check for key ties (KeyTie)

    /// The same scooter with no address heard (a rescan, a relaunch reconnect), or with the address heard.
    private var sightingNoAddress: ScanSighting {
        ScanSighting(id: sighting.id, name: "NAVEE", rssi: -50, advertisedPid: "25382", address: nil)
    }

    private func lostReply(_ m: AppModel, owner: String, address: HardwareAddress?) {
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: owner, peripheral: sighting.id, address: address)
            t.dropOwnerCheckReply = true
            return t
        }
    }

    /// F02: tied by identifier (no address advertised, "peripheral <id>"), then the profile learns the scooter's address:
    /// the next connection, address heard, is the tied scooter and the owner check goes out.
    func testATieByIdentifierStillMatchesOnceTheAddressIsKnown() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679"
        lostReply(m, owner: typo, address: nil)
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sightingNoAddress, model: m, session: session)!
        clock.advance(3_000)
        let k = NewOwnerKey.key(first.id.uuidString)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), NewOwnerKey.peripheralAddress(sighting.id.uuidString), "tied by identifier")
        m.dropConnection()
        m.store.record(first.id, peripheralID: sighting.id, address: sighting.address) // its address learned since
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: typo, peripheral: sighting.id, address: sighting.address)
        }
        _ = m.connect(first.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready, "the same scooter, seen by its address now")
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), NewOwnerKey.peripheralAddress(sighting.id.uuidString),
                       "the record keeps its one form")
    }

    /// F03: tied by address, then the rider picks the same scooter from a rescan that heard no address: it is the tied
    /// scooter (the identifier kept beside the tie), never "another scooter", and the saved address stays.
    func testATiedScooterRescannedWithNoAddressIsStillItself() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679"
        lostReply(m, owner: typo, address: sighting.address)
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(NewOwnerKey.key(first.id.uuidString)), sighting.address!.text)
        XCTAssertEqual(KeyTie.tiedPeripheral(defaults: settings, first.id.uuidString), sighting.id.uuidString, "kept beside the tie")
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: typo, peripheral: sighting.id, address: nil)
        }
        session.scooterID = nil
        XCTAssertEqual(SetupConnectView.add(sightingNoAddress, model: m, session: session)?.id, first.id, "not refused")
        XCTAssertNil(session.error)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.store.scooter(first.id)?.hardwareAddress, sighting.address!.text, "the saved address stays")
    }

    /// #843 r2: a tie by identifier learns its scooter's address at the connection that hears it (kept beside the tie),
    /// and from then on that identifier advertising another address is refused before anything is saved or sent.
    func testAnIdentifierTieKeepsTheAddressItLearnsAndRefusesAnother() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679"
        lostReply(m, owner: typo, address: nil)
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sightingNoAddress, model: m, session: session)!
        clock.advance(3_000)
        let k = NewOwnerKey.key(first.id.uuidString)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), NewOwnerKey.peripheralAddress(sighting.id.uuidString))
        XCTAssertNil(KeyTie.tiedAddress(defaults: settings, first.id.uuidString), "no address heard yet")
        m.dropConnection()
        m.store.record(first.id, peripheralID: sighting.id, address: sighting.address)
        lostReply(m, owner: typo, address: sighting.address)
        _ = m.connect(first.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(KeyTie.tiedAddress(defaults: settings, first.id.uuidString), sighting.address!.text, "kept beside the tie")
        m.dropConnection()
        let conflicting = ScanSighting(id: sighting.id, name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                       address: HardwareAddress(text: "02:00:00:00:00:7F"))
        session.scooterID = nil
        XCTAssertTrue(SetupConnectView.accountTiedElsewhere(conflicting, key: typo, model: m, session: session))
        XCTAssertNil(SetupConnectView.add(conflicting, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), NewOwnerKey.peripheralAddress(sighting.id.uuidString), "tie unchanged")
    }

    /// #869 r1: a "peripheral I" tie follows its scooter to a new identifier J (advertising I's known address), and J
    /// with that address moves beside the tie. The next unanswered retry under J is still the tied scooter, I
    /// advertising another address is still refused, and a later J connection that answers is ready.
    func testAnIdentifierTieThatFollowedItsScooterKeepsItAndStillRefusesAnother() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679"
        lostReply(m, owner: typo, address: nil)
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sightingNoAddress, model: m, session: session)!
        clock.advance(3_000)
        let k = NewOwnerKey.key(first.id.uuidString), byID = NewOwnerKey.peripheralAddress(sighting.id.uuidString)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), byID)
        m.dropConnection()
        m.store.record(first.id, peripheralID: sighting.id, address: sighting.address)
        lostReply(m, owner: typo, address: sighting.address)
        _ = m.connect(first.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(KeyTie.tiedAddress(defaults: settings, first.id.uuidString), sighting.address!.text)
        m.dropConnection()
        // iOS gives the same scooter a new identifier J; it advertises the address known for I.
        let j = UUID()
        func underJ(answers: Bool) {
            m.makeTransport = { [sighting] _, scheduler in
                let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: typo, peripheral: j, address: sighting.address)
                t.dropOwnerCheckReply = !answers
                return t
            }
        }
        for retry in 1...2 {
            underJ(answers: false)
            _ = m.connect(first.id, fresh: true)
            clock.advance(3_000)
            XCTAssertNotEqual(m.connection?.phase, .stopped(TextCatalog.string("ble_failed_new_key_elsewhere")), "J retry \(retry)")
            XCTAssertEqual(KeyTie.tiedPeripheral(defaults: settings, first.id.uuidString), j.uuidString, "J beside the tie")
            XCTAssertEqual(KeyTie.tiedAddress(defaults: settings, first.id.uuidString), sighting.address!.text, "with its address")
            XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), byID, "the record keeps its one form")
            m.dropConnection()
            // The profile now holds J too (Add or a reconnect records it): nothing about I is left but the tie itself.
            m.store.record(first.id, peripheralID: j, address: sighting.address)
        }
        // I advertising another address after the move: another scooter, refused before anything is saved or sent.
        let conflicting = ScanSighting(id: sighting.id, name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                       address: HardwareAddress(text: "02:00:00:00:00:7F"))
        session.scooterID = nil
        XCTAssertTrue(SetupConnectView.accountTiedElsewhere(conflicting, key: typo, model: m, session: session))
        XCTAssertNil(SetupConnectView.add(conflicting, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), byID, "tie unchanged")
        // J again, answering this time: the tied scooter, and the key passes.
        underJ(answers: true)
        _ = m.connect(first.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
    }

    /// #843 r1: the tied scooter's identifier advertising another address is another scooter. It's refused before
    /// anything is saved or sent: the profile keeps its address and the key stays tied to the first scooter.
    func testTheTiedIdentifierAdvertisingAnotherAddressIsRefused() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679"
        lostReply(m, owner: typo, address: sighting.address)
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        let k = NewOwnerKey.key(first.id.uuidString)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), sighting.address!.text)
        XCTAssertEqual(KeyTie.tiedPeripheral(defaults: settings, first.id.uuidString), sighting.id.uuidString)
        m.dropConnection()
        let conflicting = ScanSighting(id: sighting.id, name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                       address: HardwareAddress(text: "02:00:00:00:00:7F"))
        session.scooterID = nil
        XCTAssertTrue(SetupConnectView.accountTiedElsewhere(conflicting, key: typo, model: m, session: session))
        XCTAssertNil(SetupConnectView.add(conflicting, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        XCTAssertEqual(m.store.scooter(first.id)?.hardwareAddress, sighting.address!.text, "nothing saved from it")
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(k), sighting.address!.text, "still tied to the first scooter")
    }

    /// An old tie (address only, nothing kept beside it, as an earlier build left it) still reads: the saved profile's
    /// address for its own identifier is that scooter. A different peripheral with no address is still refused.
    func testAnOldTieStillReadsAndAStrangerIsStillRefused() {
        let clock = ManualScheduler()
        let m = model(clock)
        let (session, first, _) = madeKeyWithALostReply(m, clock)
        KeyTie.setTiedPeripheral(defaults: settings, first.id.uuidString, nil)
        session.scooterID = nil
        XCTAssertFalse(SetupConnectView.tiedElsewhere(sightingNoAddress, model: m, session: session), "the same scooter")
        let stranger = ScanSighting(id: UUID(), name: "NAVEE", rssi: -70, advertisedPid: "25382", address: nil)
        XCTAssertTrue(SetupConnectView.tiedElsewhere(stranger, model: m, session: session), "another peripheral, no address")
        XCTAssertNil(SetupConnectView.add(stranger, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
    }

    /// F01: a saved serial isn't proof the saved key worked (a restored profile's serial can be older than the key):
    /// only setup's own acceptance lets the stop say "Volt kept the key that worked before".
    func testASavedSerialAloneNeverSaysTheKeyWorked() throws {
        let clock = ManualScheduler()
        let m = model(clock)
        let p = restoredKeyless(m, at: sighting, serial: "N2538000US0000001")
        try m.keys.save("ABCDEF012345", for: p.id)
        _ = try m.add(sighting, keyText: "860012345678", name: "") // waits for the owner check
        _ = setupTransport(m, owner: "111122223333") // refuses
        m.connect(p.id, addPick: sighting.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        XCTAssertEqual(m.keys.keyText(for: p.id), "ABCDEF012345")
    }

    /// The same correction after the scooter refused the mistyped key: nothing holds it, so it goes as before and the
    /// corrected key gets a fresh scooter entry (one scooter in My scooters, not a dead copy per typo).
    func testARefusedTypedKeyIsStillReleasedWhenCorrected() {
        let clock = ManualScheduler()
        let m = model(clock)
        let typo = "860012345679", right = "860012345678"
        _ = setupTransport(m, owner: right) // refuses the typo
        let session = SetupSession()
        session.identityText = typo
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(AccountKeyOffers.Records(settings).get(NewOwnerKey.key(first.id.uuidString)), NewOwnerKey.OFFERED, "untied")
        session.identityText = right
        session.scooterID = nil
        let second = SetupConnectView.add(sighting, model: m, session: session)!
        XCTAssertNil(m.store.scooter(first.id), "released: the scooter refused it")
        XCTAssertNil(AccountKeyOffers.Records(settings).get(NewOwnerKey.key(first.id.uuidString)), "its record goes too")
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(m.keys.keyText(for: second.id), right)
        XCTAssertEqual(m.saved.count, 1)
    }

    /// Advance until the owner check passed (the session is opening: serial and status not read yet), then drop the link.
    private func dropAfterOwnerCheck(_ m: AppModel, _ clock: ManualScheduler, _ transport: () -> SetupTransport?) {
        for _ in 0..<5_000 where m.connection?.phase != .opening { clock.advance(1) }
        XCTAssertEqual(m.connection?.phase, .opening)
        transport()?.drop()
    }

    private func setupTransport(_ m: AppModel, owner: String) -> () -> SetupTransport? {
        var made: SetupTransport?
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: owner, peripheral: sighting.id, address: sighting.address)
            made = t
            return t
        }
        return { made }
    }

    /// A typed key passes the owner check, the link drops before the serial is saved, and the rider tries another
    /// route: the scooter may hold that key, so its entry stays whole (key, identifier, address) and claims the scooter.
    func testATypedKeyThatPassedIsNeverReleased() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        let transport = setupTransport(m, owner: "860012345678")
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        dropAfterOwnerCheck(m, clock, transport)
        XCTAssertNil(m.store.scooter(first.id)?.serial, "the serial wasn't saved")
        session.unownedTicked = true
        session.makeKey()
        session.scooterID = nil
        XCTAssertTrue(SetupConnectView.savedElsewhere(sighting, model: m, session: session))
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: session))
        let kept = m.store.scooter(first.id)!
        XCTAssertEqual(m.keys.keyText(for: first.id), "860012345678")
        XCTAssertEqual(kept.peripheralID, sighting.id)
        XCTAssertEqual(kept.hardwareAddress, sighting.address?.text)
        XCTAssertEqual(m.saved.count, 1)
    }

    /// A made key passes the owner check, the link drops before the serial, and the rider types a key instead: the made
    /// key's entry stays whole, and the next connection to it finishes and brings the write-down popup.
    func testAMadeKeyThatPassedIsNeverStripped() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let made = session.key!
        let transport = setupTransport(m, owner: made)
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        dropAfterOwnerCheck(m, clock, transport)
        session.identityText = "8600 1234 5678"
        session.useTyped()
        session.scooterID = nil
        // The entry is the scooter's now (accepted): the typed key goes on the pending path (keyUpdate), the scooter
        // refuses it, and the made key stays saved.
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, first.id)
        XCTAssertEqual(m.keys.pendingKeyText(for: first.id), "860012345678")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.keptPreviousKey))
        let kept = m.store.scooter(first.id)!
        XCTAssertEqual(m.keys.keyText(for: first.id), made)
        XCTAssertFalse(m.keys.hasPending(for: first.id))
        XCTAssertEqual(kept.peripheralID, sighting.id)
        XCTAssertEqual(kept.hardwareAddress, sighting.address?.text)
        _ = m.connect(first.id, fresh: true)
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertTrue(MadeKeyPromptHost.due(m.store.scooter(first.id)!, key: made, settings: settings))
    }

    /// The made key's record is written before the scooter is saved: a failed scooter save leaves no record behind.
    func testTheMadeKeyRecordComesFirst() {
        let m = model(ManualScheduler())
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertNotNil(records.get(NewOwnerKey.key(scooter.id.uuidString)))
    }

    func testNoKeyNoPick() {
        let m = model(ManualScheduler())
        let session = SetupSession()
        session.identityText = "8600 12"
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertTrue(m.saved.isEmpty)
    }

    // MARK: Find it nearby

    private let oldAddress = HardwareAddress(text: "02:00:00:00:00:09")!
    private let newAddress = HardwareAddress(text: "02:00:00:00:00:01")!

    /// A saved, accepted scooter at its old address, with its key.
    private func savedScooter(_ m: AppModel) -> SavedScooter {
        let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: oldAddress.text, advertisedPid: "25382",
                             serial: "N2538000US0000001")
        m.store.put(s)
        try? m.keys.save("860012345678", for: s.id)
        return s
    }

    private func findTransport(_ m: AppModel, _ peripheral: UUID, configure: @escaping (SetupTransport) -> Void = { _ in }) -> () -> SetupTransport? {
        var made: SetupTransport?
        m.makeTransport = { [newAddress] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: peripheral, address: newAddress)
            configure(t)
            made = t
            return t
        }
        return { made }
    }

    func testFindSheetShowsTheSameModelClosestFirst() {
        let m = model(ManualScheduler())
        let s = savedScooter(m)
        let other = SavedScooter(name: "Other", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:07", advertisedPid: "25382")
        m.store.put(other)
        let heard = [
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -75, advertisedPid: "25382", address: newAddress),
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "23452", address: HardwareAddress(text: "02:00:00:00:00:02")),
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -55, advertisedPid: "25382", address: HardwareAddress(text: "02:00:00:00:00:07")),
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -60, advertisedPid: "25382", address: oldAddress),
        ]
        let sheet = FindNearbyModel.sheet(heard, scooter: s, saved: m.saved)
        XCTAssertEqual(sheet.shown.map(\.mac), ["02:00:00:00:00:07", oldAddress.text, newAddress.text])
        XCTAssertEqual(sheet.hidden, 1, "the ST3 Pro is another model")
        XCTAssertEqual(sheet.preselected, oldAddress.text)
        XCTAssertEqual(sheet.shown.first?.savedElsewhere, true, "another saved scooter: shown, not pickable")
        XCTAssertEqual(FindNearbyModel.step(oldAddress.text, scooter: s, sightings: heard, saved: m.saved, confirmed: false), .CONNECT)
        XCTAssertEqual(FindNearbyModel.step(newAddress.text, scooter: s, sightings: heard, saved: m.saved, confirmed: false), .ASK)
        XCTAssertEqual(FindNearbyModel.step(newAddress.text, scooter: s, sightings: heard, saved: m.saved, confirmed: true), .FIND)
        XCTAssertEqual(FindNearbyModel.step("02:00:00:00:00:07", scooter: s, sightings: heard, saved: m.saved, confirmed: true), .REFUSE)
    }

    /// The confirmed find: the key goes to that scooter, its serial matches, the link is ready, and only then is the
    /// new address saved.
    func testAConfirmedFindSavesTheNewAddressAfterTheSerialMatches() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        _ = findTransport(m, peripheral)
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text, "nothing saved before the owner check")
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, newAddress.text)
        XCTAssertEqual(m.store.scooter(s.id)?.peripheralID, peripheral)
        XCTAssertEqual(c.findNotice, TextCatalog.string("ble_found_new_address", "Commuter"))
    }

    /// Another scooter's serial: refused, nothing saved, no retry.
    func testAFindWithAnotherSerialSavesNothing() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral) { $0.serial = "N2538000US0000002" }
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .stopped(TextCatalog.string("ble_failed_find_mismatch", "Commuter")))
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
        XCTAssertEqual(transport()?.opens, 1)
    }

    /// The link ends before the serial is compared: nothing saved, never retried at that address.
    func testAFindThatDropsFirstIsNotRetried() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral) { $0.dropAfterReady = true }
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .stopped(TextCatalog.string("ble_failed_find_unchecked", "Commuter")))
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
        XCTAssertEqual(transport()?.opens, 1)
    }

    /// A find is one attempt (Android's findAt: "a later connection is never a find"): after another serial, Connect
    /// on Home reuses the stopped connection, and the owner check never goes to that scooter again.
    func testAFindWithAnotherSerialThenConnectSendsNothing() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral) { $0.serial = "N2538000US0000002" }
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(10_000)
        XCTAssertEqual(transport()?.findEnded, [false])
        XCTAssertNil(c.findPick)
        XCTAssertTrue(m.connect(s.id) === c, "Connect reuses the stopped connection")
        clock.advance(3_000)
        XCTAssertEqual(transport()?.opens, 2)
        XCTAssertEqual(transport()?.written, 0, "no owner check to the unverified scooter")
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
    }

    /// A find whose link ended before the check, then the automatic connection when Volt comes back: nothing is sent.
    func testAnUncheckedFindThenAutoConnectSendsNothing() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral) { $0.dropAfterReady = true }
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .stopped(TextCatalog.string("ble_failed_find_unchecked", "Commuter")))
        transport()?.dropAfterReady = false
        Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.App.autoConnect, true)
        XCTAssertEqual(m.autoConnectOnOpen(), .connecting(s.id))
        clock.advance(3_000)
        XCTAssertEqual(transport()?.opens, 2)
        XCTAssertEqual(transport()?.written, 0)
        XCTAssertEqual(m.connection?.phase, .stopped(L.notThisScooter))
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
    }

    /// Try again on the stopped find: a plain connection, never the find again.
    func testTryAgainAfterAFailedFindSendsNothing() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral) { $0.serial = "N2538000US0000002" }
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(10_000)
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(transport()?.opens, 2)
        XCTAssertEqual(transport()?.written, 0)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
    }

    /// Another profile already holds the found scooter's serial (an old backup): the address isn't saved here
    /// (FindNearby.findOutcome: OTHER_SAVED).
    func testAFoundSerialAnotherProfileHoldsIsNotSaved() {
        let m = model(ManualScheduler())
        let s = savedScooter(m)
        m.store.put(SavedScooter(name: "Twin", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:07", advertisedPid: "25382",
                                 serial: "N2538000US0000001"))
        let candidate = ScooterCandidate(peripheralID: UUID(), hardwareAddress: newAddress, advertisedPid: "25382")
        _ = FindNearbyModel.saveFound(s.id, serial: "N2538000US0000001", candidate: candidate, store: m.store)
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
    }

    /// The find's serial matches, but another profile holds that serial (any case): the link ends with Android's
    /// refusal, nothing is saved, and no "found" notice.
    func testAFindRefusedForAnotherProfilesSerialSavesNothing() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        m.store.put(SavedScooter(name: "Twin", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:07", advertisedPid: "25382",
                                 serial: "n2538000us0000001"))
        let peripheral = UUID()
        let transport = findTransport(m, peripheral)
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(3_000)
        let refusal = TextCatalog.string("ble_failed_other_saved", "Twin")
        XCTAssertEqual(c.phase, .stopped(refusal))
        XCTAssertEqual(c.findNotice, refusal)
        // #975 F02: the activity keeps English words without the other scooter's name.
        XCTAssertTrue(c.events.lines.contains { $0.hasSuffix("  Not the saved scooter") }, "\(c.events.lines)")
        XCTAssertFalse(c.events.lines.contains { $0.contains("Twin") }, "\(c.events.lines)")
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
        XCTAssertNotEqual(m.store.scooter(s.id)?.peripheralID, peripheral)
        XCTAssertEqual(transport()?.findEnded, [false])
        XCTAssertEqual(transport()?.opens, 1)
    }

    /// Bluetooth goes off during a find: the find is dropped, so the connection that comes back with Bluetooth goes to
    /// the saved scooter.
    func testBluetoothOffEndsAFind() {
        let m = model(ManualScheduler())
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral)
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        c.transportUnavailable(.off)
        XCTAssertNil(c.findPick)
        XCTAssertEqual(transport()?.findEnded, [false])
    }

    /// Two other profiles at one address: an ambiguous match still counts as claimed.
    func testAnAddressTwoProfilesClaimIsClaimed() {
        let a = SavedScooter(name: "A", peripheralID: UUID(), hardwareAddress: newAddress.text, advertisedPid: "25382")
        let b = SavedScooter(name: "B", peripheralID: UUID(), hardwareAddress: newAddress.text, advertisedPid: "25382")
        let candidate = ScooterCandidate(peripheralID: UUID(), hardwareAddress: newAddress, advertisedPid: "25382")
        XCTAssertTrue(FindNearbyModel.claimed(candidate, by: [a, b]))
    }

    /// Without the confirmed pick, a scooter at another address never gets the key.
    func testNoKeyToAnotherAddressWithoutAConfirmedFind() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let transport = findTransport(m, UUID())
        let c = m.connect(s.id, fresh: true)!
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        XCTAssertEqual(transport()?.written, 0, "no owner check was sent")
        // A confirmed pick of another peripheral doesn't cover this one either.
        let c2 = m.connect(s.id, fresh: true, findAt: UUID())!
        clock.advance(3_000)
        XCTAssertEqual(c2.phase, .stopped(TextCatalog.string("ble_failed_find_unchecked", "Commuter")))
        XCTAssertEqual(transport()?.written, 0)
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
    }

    /// Another saved scooter's address is refused even when confirmed.
    func testAFindNeverTakesAnotherSavedScootersAddress() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        m.store.put(SavedScooter(name: "Other", peripheralID: UUID(), hardwareAddress: newAddress.text, advertisedPid: "25382"))
        let peripheral = UUID()
        let transport = findTransport(m, peripheral)
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(TextCatalog.string("ble_failed_find_unchecked", "Commuter")))
        XCTAssertEqual(transport()?.written, 0)
    }

    // MARK: Use your NAVEE account number (synthetic numbers only)

    /// Runs what the app queued on the main queue, so no scripted clock moves ahead of it.
    private func drainMain() {
        var done = false
        DispatchQueue.main.async { done = true }
        let end = Date().addingTimeInterval(30)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func accountTransport(_ m: AppModel, owner: String) {
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: owner, peripheral: sighting.id, address: sighting.address)
        }
    }

    /// The route reaches the connect step with the derived key: saved as a typed key is (no made-key record, no popup),
    /// with the account_id route word, and the scooter holding that key accepts it. The number is kept nowhere.
    func testAccountNumberReachesTheConnectStepWithItsKey() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        session.makeKey()
        let key = AccountNumberKey.key("12 345 678").key!
        XCTAssertEqual(key, "880000BC614E")
        session.useAccount(key)
        XCTAssertTrue(session.fromAccount)
        XCTAssertFalse(session.made, "the account's key replaces a made one")
        XCTAssertEqual(session.key, key, "and wins over typed text")
        accountTransport(m, owner: key)
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        XCTAssertEqual(m.keys.keyText(for: scooter.id), key)
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertNil(records.get(NewOwnerKey.key(scooter.id.uuidString)), "not a made key")
        drainMain()
        clock.advance(3_000)
        drainMain()
        XCTAssertEqual(m.connection?.phase, .ready)
        let accepted = m.store.scooter(scooter.id)!
        XCTAssertEqual(accepted.serial, "N2538000US0000001")
        XCTAssertFalse(MadeKeyPromptHost.due(accepted, key: key, settings: settings), "no made-key popup")
        // The route word, as a backup carries it; the number itself appears nowhere in the settings.
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: settings, scooter.id), KeyRoute.ACCOUNT_ID)
        let everything = "\(settings.dictionaryRepresentation())"
        XCTAssertFalse(everything.contains("12345678") || everything.contains("12 345 678"), "the account number is never stored")
    }

    /// A wrong number is refused by the scooter (which keeps its owner): the account route's words say so.
    func testAWrongAccountNumberIsRefusedWithItsWords() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.useAccount(AccountNumberKey.key("12345679").key!)
        accountTransport(m, owner: AccountNumberKey.key("12345678").key!)
        _ = SetupConnectView.add(sighting, model: m, session: session)!
        drainMain()
        clock.advance(3_000)
        drainMain()
        guard case .stopped(let why)? = m.connection?.phase else { return XCTFail("stopped") }
        XCTAssertEqual(why, L.failure(.ownerRejected(1)))
        XCTAssertEqual(SetupConnectAttempt.stoppedText(why, made: false, fromAccount: true), SetupText.accountRefused)
        XCTAssertEqual(SetupConnectAttempt.stoppedText(why, made: true, fromAccount: false), SetupText.newRefused)
        XCTAssertEqual(SetupConnectAttempt.stoppedText(why, made: false, fromAccount: false), why)
        XCTAssertEqual(SetupConnectAttempt.stoppedText("other", made: false, fromAccount: true), "other")
    }

    /// The derived key equals the one Volt holds for the picked scooter: say so and connect it, saving nothing new.
    func testAccountKeyVoltAlreadyHasForThatScooter() {
        let clock = ManualScheduler()
        let m = model(clock)
        let key = AccountNumberKey.key("12345678").key!
        let saved = SavedScooter(name: "Commuter", peripheralID: sighting.id, hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        m.store.put(saved)
        try! m.keys.save(key, for: saved.id)
        let session = SetupSession()
        session.useAccount(key)
        accountTransport(m, owner: key)
        let picked = SetupConnectView.add(sighting, model: m, session: session)
        XCTAssertEqual(picked?.id, saved.id)
        XCTAssertEqual(session.notice, SetupText.accountAlready("Commuter"))
        XCTAssertEqual(session.notice, "Volt already has this key for Commuter.")
        XCTAssertNil(session.error)
        XCTAssertEqual(session.scooterID, saved.id)
        XCTAssertNil(session.createdID, "nothing was created")
        XCTAssertEqual(m.store.scooters.count, 1, "no duplicate")
        XCTAssertNil(m.keys.pendingKeyText(for: saved.id))
        XCTAssertNil(AppBackupStorage.keyRoute(defaults: settings, saved.id), "the saved scooter's route is left as it was")
        drainMain()
        clock.advance(3_000)
        drainMain()
        XCTAssertEqual(m.connection?.scooterID, saved.id)
        XCTAssertEqual(m.connection?.phase, .ready)
    }

    /// A saved scooter with a different key: refused with words, nothing saved or replaced, nothing sent. The typed route
    /// still can't pick a saved scooter at all.
    func testAccountKeyDifferentFromTheSavedOne() {
        let clock = ManualScheduler()
        let m = model(clock)
        // Accepted before (its serial saved): its key is the scooter's, so another one is refused.
        let saved = SavedScooter(name: "Commuter", peripheralID: sighting.id, hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382",
                                 serial: "N2538000US0000001")
        m.store.put(saved)
        try! m.keys.save("860012345678", for: saved.id)
        let session = SetupSession()
        session.useAccount(AccountNumberKey.key("12345678").key!)
        XCTAssertTrue(SetupConnectView.savedElsewhere(sighting, model: m, session: session))
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertEqual(session.error, SetupText.accountOtherKey("Commuter"))
        XCTAssertNil(session.notice)
        XCTAssertNil(session.scooterID)
        XCTAssertEqual(m.keys.keyText(for: saved.id), "860012345678")
        XCTAssertNil(m.keys.pendingKeyText(for: saved.id), "no pending key either")
        XCTAssertEqual(m.store.scooters.count, 1)
        XCTAssertNil(m.connection)
        // A typed key for it goes #756's pending way instead (keyUpdate): the saved key stays until the scooter accepts.
        session.useTyped()
        session.identityText = "880000BC614E"
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, saved.id)
        XCTAssertEqual(m.keys.keyText(for: saved.id), "860012345678")
        XCTAssertEqual(m.keys.pendingKeyText(for: saved.id), "880000BC614E")
    }

    /// The page's refusal line and the session's route switches.
    func testAccountPageRefusalsAndRouteSwitches() {
        XCTAssertNil(SetupAccountNumberView.shownRefusal("", AccountNumberKey.key("")), "nothing while empty")
        XCTAssertEqual(SetupAccountNumberView.shownRefusal("  ", AccountNumberKey.key("  ")), "Enter your account number.")
        XCTAssertEqual(SetupAccountNumberView.shownRefusal("12.5", AccountNumberKey.key("12.5")), "Only the digits 0–9.")
        XCTAssertEqual(SetupAccountNumberView.shownRefusal("0", AccountNumberKey.key("0")), "0 isn't an account number.")
        XCTAssertEqual(SetupAccountNumberView.shownRefusal("281474976710656", AccountNumberKey.key("281474976710656")),
                       "That number is too long for an account number.")
        XCTAssertNil(SetupAccountNumberView.shownRefusal("12345678", AccountNumberKey.key("12345678")))
        let session = SetupSession()
        session.useAccount("880000BC614E")
        session.useTyped()
        XCTAssertFalse(session.fromAccount)
        session.useAccount("880000BC614E")
        session.makeKey()
        XCTAssertFalse(session.fromAccount)
        XCTAssertTrue(session.made)
        session.useAccount("880000BC614E")
        session.notice = "x"
        session.reset()
        XCTAssertFalse(session.fromAccount)
        XCTAssertNil(session.notice)
        XCTAssertEqual(SetupStep.accountNumber.id, "account_number")
        XCTAssertTrue(AreaRegistry.shared.hasPage(Route.setup(.accountNumber).page), "the page opens (SetupArea)")
    }

    // MARK: #773 r1

    /// r2 F12 (r1 F06): an account key that went to a scooter with no answer (the reply lost: an unowned scooter may now
    /// hold it) keeps its scooter whole, key, identifier and address, when the rider tries another number on another
    /// scooter. A typed key's profile is still released.
    func testALostReplyKeepsTheFirstScooterWhole() {
        let clock = ManualScheduler()
        let m = model(clock)
        let wrong = AccountNumberKey.key("12345679").key!, right = AccountNumberKey.key("12345678").key!
        m.makeTransport = { [sighting] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: right, peripheral: sighting.id, address: sighting.address)
            t.dropAfterReady = true
            return t
        }
        let session = SetupSession()
        session.useAccount(wrong)
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        let offers = AccountKeyOffers.Records(settings)
        XCTAssertEqual(offers.get(NewOwnerKey.key(first.id.uuidString)), NewOwnerKey.MADE, "recorded, not offered yet")
        drainMain(); clock.advance(150); drainMain()
        XCTAssertEqual(offers.get(NewOwnerKey.key(first.id.uuidString)), sighting.address!.text, "tied before the owner check")
        XCTAssertNil(NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings))).get(NewOwnerKey.key(first.id.uuidString)),
                     "never a made key's record")
        // The same key can't go to another scooter meanwhile.
        XCTAssertNil(SetupConnectView.add(sightingB, model: m, session: session))
        XCTAssertEqual(session.error, TextCatalog.string("ble_failed_new_key_elsewhere"))
        session.useAccount(AccountNumberKey.key("22222222").key!)
        let second = SetupConnectView.add(sightingB, model: m, session: session)!
        XCTAssertNotEqual(second.id, first.id)
        let kept = m.store.scooter(first.id)!
        XCTAssertEqual(m.keys.keyText(for: first.id), wrong, "the key the first scooter may hold is kept")
        XCTAssertEqual(kept.peripheralID, sighting.id, "whole: its identifier")
        XCTAssertEqual(kept.hardwareAddress, sighting.address!.text, "and its address")
        XCTAssertFalse(MadeKeyPromptHost.due(kept, key: wrong, settings: settings), "no made-key popup")

        // A typed key's unaccepted profile is still released, as before (the rider has that key).
        let n = model(ManualScheduler())
        n.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "000000000000", peripheral: sighting.id, address: sighting.address)
        }
        let typed = SetupSession()
        typed.identityText = "8600 1234 5678"
        let p = SetupConnectView.add(sighting, model: n, session: typed)!
        typed.identityText = "8600 1234 5679"
        _ = SetupConnectView.add(sightingB, model: n, session: typed)
        XCTAssertNil(n.store.scooter(p.id))
    }

    /// r2 F11: the scooter refused the key from a mistyped number: nothing holds it, so the corrected number leaves one
    /// scooter in My scooters, not a dead copy per wrong number.
    func testARefusalThenTheRightNumberLeavesOneScooter() {
        let clock = ManualScheduler()
        let m = model(clock)
        let right = AccountNumberKey.key("12345678").key!
        accountTransport(m, owner: right)
        let session = SetupSession()
        for wrong in ["12345679", "12345680"] {
            session.useAccount(AccountNumberKey.key(wrong).key!)
            let p = SetupConnectView.add(sighting, model: m, session: session)!
            drainMain(); clock.advance(3_000); drainMain()
            guard case .stopped(let why)? = m.connection?.phase else { return XCTFail("refused") }
            XCTAssertEqual(why, L.failure(.ownerRejected(1)))
            XCTAssertEqual(AccountKeyOffers.Records(settings).get(NewOwnerKey.key(p.id.uuidString)), NewOwnerKey.OFFERED, "untied")
        }
        session.useAccount(right)
        let final = SetupConnectView.add(sighting, model: m, session: session)!
        XCTAssertEqual(m.store.scooters.count, 1, "one scooter")
        XCTAssertEqual(m.store.scooters.first?.id, final.id)
        drainMain(); clock.advance(3_000); drainMain()
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.keys.keyText(for: final.id), right)
    }

    /// r2: a key never offered to any scooter (no owner check went out) is released on a retry, as before.
    func testANeverOfferedAccountKeyIsReleased() {
        let m = model(ManualScheduler())
        accountTransport(m, owner: "000000000000")
        let session = SetupSession()
        session.useAccount(AccountNumberKey.key("12345679").key!)
        let first = SetupConnectView.add(sighting, model: m, session: session)!
        session.useAccount(AccountNumberKey.key("12345678").key!)
        let second = SetupConnectView.add(sightingB, model: m, session: session)!
        XCTAssertNil(m.store.scooter(first.id))
        XCTAssertNil(m.keys.keyText(for: first.id))
        XCTAssertNil(AccountKeyOffers.Records(settings).get(NewOwnerKey.key(first.id.uuidString)), "its record goes too")
        XCTAssertEqual(m.store.scooters.map(\.id), [second.id])
    }

    /// F02: a mistyped number refused by the scooter can be corrected after leaving setup: the earlier profile, never
    /// accepted, takes the right key the pending way (the wrong one stays until the scooter accepts the new one).
    func testACorrectedNumberAfterLeavingSetup() {
        let clock = ManualScheduler()
        let m = model(clock)
        let wrong = AccountNumberKey.key("12345679").key!, right = AccountNumberKey.key("12345678").key!
        accountTransport(m, owner: right)
        let first = SetupSession()
        first.useAccount(wrong)
        let p = SetupConnectView.add(sighting, model: m, session: first)!
        drainMain(); clock.advance(3_000); drainMain()
        guard case .stopped? = m.connection?.phase else { return XCTFail("refused") }
        // Setup left and opened again: a new session knows nothing of the earlier one.
        let again = SetupSession()
        again.useAccount(right)
        let picked = SetupConnectView.add(sighting, model: m, session: again)
        XCTAssertEqual(picked?.id, p.id, "the same profile")
        XCTAssertNil(again.error)
        XCTAssertEqual(m.store.scooters.count, 1)
        XCTAssertEqual(m.keys.keyText(for: p.id), wrong, "the old key stays until the new one is accepted")
        XCTAssertEqual(m.keys.pendingKeyText(for: p.id), right)
        drainMain(); clock.advance(3_000); drainMain()
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.keys.keyText(for: p.id), right, "accepted: the new key is the saved one")
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: settings, p.id), KeyRoute.ACCOUNT_ID)
    }

    /// F03: a saved scooter with no key (restored from a backup without one) takes the account's key.
    func testAKeylessSavedScooterTakesTheAccountKey() {
        let clock = ManualScheduler()
        let m = model(clock)
        let key = AccountNumberKey.key("12345678").key!
        let saved = SavedScooter(name: "Commuter", peripheralID: sighting.id, hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        m.store.put(saved)
        accountTransport(m, owner: key)
        let session = SetupSession()
        session.useAccount(key)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, saved.id)
        XCTAssertNil(session.error)
        XCTAssertEqual(m.keys.keyText(for: saved.id), key)
        drainMain(); clock.advance(3_000); drainMain()
        XCTAssertEqual(m.connection?.phase, .ready)
    }

    /// F07: after a failed attempt, picking a scooter someone already saved never points this setup's own profile at it.
    func testAFailedAttemptsProfileIsNeverPointedAtASavedScooter() {
        let m = model(ManualScheduler())
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "000000000000", peripheral: sighting.id, address: sighting.address)
        }
        let b = SavedScooter(name: "Other", peripheralID: sightingB.id, hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        m.store.put(b)
        try! m.keys.save("0A0B0C0D0E0F", for: b.id)
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        let p = SetupConnectView.add(sighting, model: m, session: session)!
        // #756: a saved scooter takes a typed key the pending way (keyUpdate), and this setup's own scooter is released,
        // never pointed at B.
        XCTAssertEqual(SetupConnectView.add(sightingB, model: m, session: session)?.id, b.id)
        XCTAssertNotEqual(m.store.scooter(p.id)?.hardwareAddress, "02:00:00:00:00:02", "not pointed at B")
        XCTAssertEqual(m.store.scooters.filter { $0.hardwareAddress == "02:00:00:00:00:02" }.map(\.id), [b.id])
        XCTAssertEqual(m.keys.keyText(for: b.id), "0A0B0C0D0E0F")
    }

    /// F08: Add a scooter's owner-key form reaches the route; its save says and does what setup's pick does.
    func testAddAScooterAccountRoute() {
        XCTAssertTrue(AreaRegistry.shared.hasPage(Route.addAccount(UUID()).page))
        let clock = ManualScheduler()
        let m = model(clock)
        let key = AccountNumberKey.key("12345678").key!
        // A scooter not saved yet: added with the key and the route word.
        accountTransport(m, owner: key)
        guard case .success(let added) = AccountKeyPick.add(sighting, key: key, name: "", model: m) else { return XCTFail("added") }
        XCTAssertEqual(m.keys.keyText(for: added.id), key)
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: settings, added.id), KeyRoute.ACCOUNT_ID)
        // The same scooter again: Volt already has this key; nothing changes.
        let pick = AccountKeyPick.of(sighting, key: key, model: m)
        XCTAssertEqual(pick?.line(m)?.text, "Volt already has this key for UT5 MAX.")
        XCTAssertEqual(pick?.line(m)?.ok, true)
        guard case .success(let same) = AccountKeyPick.add(sighting, key: key, name: "", model: m) else { return XCTFail("same") }
        XCTAssertEqual(same.id, added.id)
        XCTAssertNil(m.keys.pendingKeyText(for: added.id))
        // Once accepted (serial saved), another number's key is refused with words and nothing saved.
        var accepted = m.store.scooter(added.id)!
        accepted.serial = "N2538000US0000001"
        m.store.put(accepted)
        let other = AccountNumberKey.key("12345679").key!
        XCTAssertEqual(AccountKeyPick.of(sighting, key: other, model: m)?.refused, true)
        guard case .failure(let why) = AccountKeyPick.add(sighting, key: other, name: "", model: m) else { return XCTFail("refused") }
        XCTAssertEqual(why.text, "Volt has a different key for UT5 MAX. Check the number. Nothing was saved.")
        XCTAssertEqual(m.keys.keyText(for: added.id), key)
        XCTAssertNil(m.keys.pendingKeyText(for: added.id))
    }

    /// F01: the "already has this key" line goes when the rider switches route.
    func testTheNoticeGoesWithTheRoute() {
        let session = SetupSession()
        for change in [{ session.useTyped() }, { session.makeKey() }, { session.useMade("88A1B2C3D4E5") }, { session.useAccount("880000BC614E") }] {
            session.notice = "x"
            change()
            XCTAssertNil(session.notice)
        }
    }

    // MARK: #773 r3

    /// r3 finding 1 (and 12): W1 goes to an unowned scooter and the reply is lost; a corrected number R for the same
    /// scooter is refused; a third pick, on any route, never deletes W1 or the scooter it may be on. R goes the key
    /// update's way (Try again offers R, not W1), and the kept scooter is never this setup's own again.
    func testALostReplyThenARefusedNumberThenAThirdPickKeepsTheFirstKey() {
        let clock = ManualScheduler()
        let m = model(clock)
        let w1 = AccountNumberKey.key("12345679").key!, r = AccountNumberKey.key("12345678").key!
        var opened = 0
        m.makeTransport = { [sighting] _, scheduler in
            opened += 1
            // The first connection's reply is lost; later ones reach a scooter that refuses R.
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "0A0B0C0D0E0F", peripheral: sighting.id, address: sighting.address)
            t.dropAfterReady = opened == 1
            return t
        }
        let session = SetupSession()
        session.useAccount(w1)
        let p1 = SetupConnectView.add(sighting, model: m, session: session)!
        drainMain(); clock.advance(150); drainMain()
        let offers = AccountKeyOffers.Records(settings)
        XCTAssertEqual(offers.get(NewOwnerKey.key(p1.id.uuidString)), sighting.address!.text, "W1 tied to the scooter")

        session.useAccount(r)
        let second = SetupConnectView.add(sighting, model: m, session: session)
        XCTAssertEqual(second?.id, p1.id, "the kept scooter takes R the key update's way")
        XCTAssertNil(session.createdID, "never this setup's own again")
        XCTAssertEqual(m.store.scooters.count, 1)
        XCTAssertEqual(m.keys.keyText(for: p1.id), w1)
        XCTAssertEqual(m.keys.pendingKeyText(for: p1.id), r)
        XCTAssertEqual(session.keyUpdatePick?.id, sighting.id, "Try again offers R")
        drainMain(); clock.advance(3_000); drainMain()
        guard case .stopped(let why)? = m.connection?.phase else { return XCTFail("R refused") }
        XCTAssertEqual(SetupConnectAttempt.stoppedText(why, made: false, fromAccount: true), SetupText.accountRefused)
        XCTAssertEqual(m.keys.keyText(for: p1.id), w1)
        XCTAssertEqual(offers.get(NewOwnerKey.key(p1.id.uuidString)), sighting.address!.text,
                       "the refused key was the pending R: W1's offer stays tied (offeringPending)")

        // Third picks: another number on the same scooter, then a typed key on another one.
        session.useAccount(AccountNumberKey.key("33333333").key!)
        _ = SetupConnectView.add(sighting, model: m, session: session)
        session.identityText = "8600 1234 5678"
        session.useTyped()
        _ = SetupConnectView.add(sightingB, model: m, session: session)
        let kept = m.store.scooter(p1.id)
        XCTAssertNotNil(kept, "the scooter W1 may be on is still saved")
        XCTAssertEqual(m.keys.keyText(for: p1.id), w1, "and W1 with it")
        XCTAssertEqual(kept?.peripheralID, sighting.id)
        XCTAssertEqual(kept?.hardwareAddress, sighting.address!.text)
    }

    /// r3 finding 3: the account route's pick of a scooter Volt has this key for records the picked identifier.
    func testTheSameKeyPickRecordsThePickedIdentifier() {
        let m = model(ManualScheduler())
        let key = AccountNumberKey.key("12345678").key!
        let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382",
                                 serial: "N2538000US0000001")
        m.store.put(saved)
        try! m.keys.save(key, for: saved.id)
        accountTransport(m, owner: key)
        let session = SetupSession()
        session.useAccount(key)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, saved.id)
        XCTAssertEqual(m.store.scooter(saved.id)?.peripheralID, sighting.id)
    }

    /// r3 finding 6: the route word waits for the account's key to be the saved one.
    func testTheRouteWordWaitsForTheKeyToBeSaved() {
        let m = model(ManualScheduler())
        let saved = SavedScooter(name: "Commuter", peripheralID: sighting.id, hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        m.store.put(saved)
        try! m.keys.save("860012345678", for: saved.id)
        accountTransport(m, owner: "0A0B0C0D0E0F")
        let session = SetupSession()
        session.useAccount(AccountNumberKey.key("12345678").key!)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, saved.id)
        XCTAssertNotNil(m.keys.pendingKeyText(for: saved.id))
        XCTAssertNil(AppBackupStorage.keyRoute(defaults: settings, saved.id), "the typed key isn't labelled account_id")
    }

    /// r3 finding 5: an account key promoted over a refused made key's record retires that record (#785's retired()),
    /// so the write-down popup never shows the account's key.
    func testAnAccountKeyPromotedOverAMadeRecordGetsNoPopup() {
        let clock = ManualScheduler()
        let m = model(clock)
        let key = AccountNumberKey.key("12345678").key!
        let saved = SavedScooter(name: "Commuter", peripheralID: sighting.id, hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        m.store.put(saved)
        try! m.keys.save("88A1B2C3D4E5", for: saved.id)
        let made = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        _ = try! made.write(NewOwnerKey.key(saved.id.uuidString), NewOwnerKey.OFFERED)
        accountTransport(m, owner: key)
        let session = SetupSession()
        session.useAccount(key)
        XCTAssertEqual(SetupConnectView.add(sighting, model: m, session: session)?.id, saved.id)
        drainMain(); clock.advance(3_000); drainMain()
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(m.keys.keyText(for: saved.id), key)
        XCTAssertNil(made.get(NewOwnerKey.key(saved.id.uuidString)), "the made-key record retired")
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(saved.id)!, key: key, settings: settings))
        XCTAssertEqual(AppBackupStorage.keyRoute(defaults: settings, saved.id), KeyRoute.ACCOUNT_ID, "route word at promotion")
    }
}
