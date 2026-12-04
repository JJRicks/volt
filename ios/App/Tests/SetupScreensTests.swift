// First-run setup (Views/Setup): the QR code's seam, the connect step's stage, a made key from pick to the popup over
// a simulated scooter, and the popup's shown record. Keys are made up (ProtocolTest's identity, or one Volt made here).
import XCTest
import VoltKit
import SwiftUI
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
        XCTAssertEqual(SetupSession.shared.path, .qr, "setup's progress is dropped")

        // Welcome's "I already have an owner file": the owner-file page over the path page.
        SetupSession.open(router: router, rerun: false, then: .ownerFile, path: .ownerFile)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.ownerFile)])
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
    /// a file without a key is "Not an owner file."; a shared rider's file is read but refused (role 1, for now).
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
        XCTAssertNil(SetupFlow.identity(sharedFile.text).key)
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

    /// Setup hides the navigation bar (SetupPage draws Android's header): iOS's edge swipe back must still be offered on
    /// a pushed setup page. The pop gesture's own delegate answers, as UIKit asks it when a swipe starts; at the stack's
    /// root it says no, so the probe tells the two apart.
    func testSwipeBackStaysOnSetupPagesWithTheBarHidden() throws {
        final class Stack: ObservableObject { @Published var path: [Int] = [] }
        func swipeOffered(pushed: Bool) throws -> Bool {
            let stack = Stack()
            let m = model(ManualScheduler())
            struct Host: View {
                @ObservedObject var stack: Stack
                var body: some View {
                    NavigationStack(path: $stack.path) {
                        Text("root").navigationDestination(for: Int.self) { _ in
                            SetupPage(page: .path, title: "x") { Text("a") } bottom: { EmptyView() }
                        }
                    }
                }
            }
            let host = UIHostingController(rootView: Host(stack: stack).environmentObject(m).environmentObject(Router()))
            // A window in the test host's scene, so SwiftUI lays the stack out as on screen.
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            // SwiftUI's stack keeps its UINavigationController among the hosting controller's children or behind its
            // views: look in both.
            func nav(_ vc: UIViewController) -> UINavigationController? {
                if let n = vc as? UINavigationController { return n }
                if let n = vc.navigationController { return n }
                for c in vc.children { if let n = nav(c) { return n } }
                return nil
            }
            func nav(in view: UIView) -> UINavigationController? {
                if let vc = view.next as? UIViewController, let n = nav(vc) { return n }
                for v in view.subviews { if let n = nav(in: v) { return n } }
                return nil
            }
            func tree(_ vc: UIViewController, _ depth: Int = 0) -> String {
                String(repeating: " ", count: depth) + "\(type(of: vc))\n" + vc.children.map { tree($0, depth + 1) }.joined()
            }
            // Wait (laying out) until the stack is there, then push and wait for the push: a slow runner takes longer.
            func settle(_ done: () -> Bool) {
                let end = Date().addingTimeInterval(10)
                repeat {
                    host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                } while !done() && Date() < end
            }
            settle { nav(host) ?? nav(in: window) != nil }
            if pushed {
                stack.path = [1]
                settle { (nav(host) ?? nav(in: window))?.viewControllers.count == 2 }
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            }
            guard let n = nav(host) ?? nav(in: window) else {
                // The hosting scene isn't in the foreground (seen on CI's iOS 18 runner): SwiftUI lays nothing out there.
                let state = scene?.activationState
                if state != .foregroundActive { throw XCTSkip("the test host's scene is not active (\(String(describing: state?.rawValue))): \(tree(host))") }
                XCTFail("no navigation controller: \(tree(host))"); return false
            }
            XCTAssertEqual(n.viewControllers.count, pushed ? 2 : 1)
            if pushed { XCTAssertTrue(n.isNavigationBarHidden, "the bar is hidden on a setup page") }
            let pop = try XCTUnwrap(n.interactivePopGestureRecognizer)
            return pop.isEnabled && (pop.delegate?.gestureRecognizerShouldBegin?(pop) ?? true)
        }
        let onSetupPage = try swipeOffered(pushed: true), atRoot = try swipeOffered(pushed: false)
        XCTAssertTrue(onSetupPage, "swipe back on a setup page")
        XCTAssertFalse(atRoot, "nothing to swipe back to at the root")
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
