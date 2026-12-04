// First-run setup (Views/Setup): the QR code's seam, the connect step's stage, a made key from pick to the popup over
// a simulated scooter, and the popup's shown record. Keys are made up (ProtocolTest's identity, or one Volt made here).
import XCTest
import VoltKit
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
        XCTAssertEqual(SetupConnectProgress.stoppedRow(.stopped("x"), .checking, .inProgress), .notYet)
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
        XCTAssertNil((settings.dictionary(forKey: "volt.backup.profileExtras.v1") as? [String: String])?[scooter.id.uuidString])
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
        // The waiting key typed again keeps its own role; given with a role, it takes that one.
        _ = try m.add(sighting, keyText: "860012345678", name: "")
        XCTAssertEqual(AppBackupStorage.pendingRole(defaults: settings, shared.id), 0)
        _ = try m.add(sighting, keyText: "860012345678", name: "", role: 1)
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
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: session))
        let kept = m.store.scooter(first.id)!
        XCTAssertEqual(m.keys.keyText(for: first.id), made)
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
}
