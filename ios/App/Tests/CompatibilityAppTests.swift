// The compatibility check in the app: started from the model (refused while a ride or charge records), it runs on the
// connected scooter, Identify model waits for it, and its report travels in the email and the diagnostics file without
// a serial or key. Volt's offer to check a new model: once per Model ID per app session, and the owner's answer
// ("Not now" for three days, "Don't ask again", a sent report) kept across relaunches.
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
/// A synthetic serial of Model ID 39991's family (3999), so the advertised ID and the serial agree.
private let testSerial = "N3999000US0000001"

/// A scooter advertising Model ID 39991 (a model Volt has no report for): a SimulatedScooter answers each open.
private final class NewModelTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    var advertisedPid: String? = "39991"
    private(set) var scooter: SimulatedScooter?
    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: testSerial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

@MainActor
final class CompatibilityAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var folder: URL!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!

    override func setUpWithError() throws {
        suite = "volt-compat-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        clock = ManualScheduler(startMs: 0)
        AppModel.reportInvited.removeAll()
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "39991")
        scooter.serial = testSerial
        model = makeModel()
    }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: folder)
        m.makeTransport = { [unowned self] _, _ in NewModelTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!)) }
        m.store.put(scooter)
        try? m.keys.save(testKey, for: scooter.id)
        return m
    }

    override func tearDownWithError() throws {
        model.connection?.close()
        AppModel.reportInvited.removeAll()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func flushMain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    private func connect() {
        model.appVisible(true)
        flushMain(); clock.advance(3_000); flushMain()
        XCTAssertEqual(model.connection?.phase, .ready)
    }

    func testTheOfferAsksOncePerModelAndKeepsTheAnswerAcrossRelaunches() {
        connect()
        let now: Int64 = 1_800_000_000_000
        XCTAssertEqual(model.reportInviteModel(nowMs: now), "39991", "a model Volt has no report for")
        AppModel.reportInvited.insert("39991")
        XCTAssertNil(model.reportInviteModel(nowMs: now), "once per Model ID this app session")
        // Not now: asked again three days later, also after a relaunch (a new model on the same settings).
        model.answerReportInvite("39991", ReportInvite.later(now))
        model.connection?.close()
        AppModel.reportInvited.removeAll()
        model = makeModel()
        connect()
        XCTAssertNil(model.reportInviteModel(nowMs: now + ReportInvite.LATER_MS - 1))
        XCTAssertEqual(model.reportInviteModel(nowMs: now + ReportInvite.LATER_MS), "39991")
        for answer in ["never", "sent"] {
            model.answerReportInvite("39991", answer)
            XCTAssertNil(model.reportInviteModel(nowMs: now + 100 * ReportInvite.LATER_MS), answer)
        }
        // Not offered while something records (the check would refuse) or a check runs.
        settings.removeObject(forKey: ReportInvite.PREFIX + "39991")
        model.workReasonsSource = { WorkReasons(recording: true) }
        XCTAssertNil(model.reportInviteModel(nowMs: now))
        model.workReasonsSource = nil
        XCTAssertNil(model.startCompatibilityCheck())
        XCTAssertNil(model.reportInviteModel(nowMs: now), "not while the check runs")
    }

    /// A ride that starts during the check stops it at once, so the ride's battery reads resume (BleController.visibility:
    /// a recording that starts stops discovery). #778 r1 F08.
    func testARideStartedDuringTheCheckStopsIt() throws {
        connect()
        model.rides.open()
        // The rides folder opens on its own queue: wait in real time, not the scripted clock's.
        let deadline = Date().addingTimeInterval(60)
        while !model.rides.storageReady && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertNil(model.startCompatibilityCheck())
        clock.advance(1_000); flushMain()
        let c = try XCTUnwrap(model.connection)
        XCTAssertTrue(c.checking)
        XCTAssertEqual(model.rides.start(), .started)
        flushMain()
        XCTAssertFalse(c.checking, "the ride stopped the check")
        XCTAssertEqual(c.check?.interrupted, true)
        model.rides.stop()
    }

    /// The offer never opens during setup, over a sheet or riding mode, or with Volt out of sight (MainActivity's
    /// maybeInviteReport: onboarding, dialogs, resumed). #778 r1 F05, F04.
    func testTheOfferWaitsForAClearScreen() {
        XCTAssertTrue(CompatRootSheet.screenAllows(path: [], sheetsOpen: false, covered: false, active: true))
        XCTAssertTrue(CompatRootSheet.screenAllows(path: [.service], sheetsOpen: false, covered: false, active: true))
        XCTAssertFalse(CompatRootSheet.screenAllows(path: [Route.setup(.done)], sheetsOpen: false, covered: false, active: true),
                       "setup's You're connected page")
        XCTAssertFalse(CompatRootSheet.screenAllows(path: [.service, Route.setup(.connect)], sheetsOpen: false, covered: false, active: true))
        XCTAssertFalse(CompatRootSheet.screenAllows(path: [], sheetsOpen: true, covered: false, active: true))
        XCTAssertFalse(CompatRootSheet.screenAllows(path: [], sheetsOpen: false, covered: true, active: true), "riding mode or a sheet over the page")
        XCTAssertFalse(CompatRootSheet.screenAllows(path: [], sheetsOpen: false, covered: false, active: false))
    }

    func testTheCheckRunsFromTheAppAndItsReportGoesInTheEmail() throws {
        connect()
        model.workReasonsSource = { WorkReasons(chargeRecording: true) }
        XCTAssertEqual(model.startCompatibilityCheck(), TextCatalog.string("ble_stop_recording_first"))
        model.workReasonsSource = nil
        XCTAssertNil(model.startCompatibilityCheck())
        XCTAssertEqual(model.connection?.checking, true)
        XCTAssertEqual(model.identifyModel(), .checking, "Identify model waits for the check")
        clock.advance(40_000); flushMain()
        let c = try XCTUnwrap(model.connection)
        XCTAssertFalse(c.checking)
        XCTAssertEqual(c.check?.interrupted, false)
        let report = try XCTUnwrap(c.compatibilityReport())
        XCTAssertTrue(report.json().contains("\"pid\": \"39991\""))
        // The email: the owner's answer first, the report, and the diagnostics file carrying the same report.
        let flow = CompatFlow(model: "39991", scooter: scooter.id, invite: true, finished: nil)
        let draft = model.compatibilityDraft(report, flow: flow, choice: ScooterModels.Choice.listed("GT3 Max"))
        XCTAssertEqual(draft.subject, "Volt compatibility report · Model 39991")
        XCTAssertTrue(draft.body.hasPrefix("Scooter model, from the owner: GT3 Max\n\nThis came from Volt's read-only compatibility check."))
        XCTAssertTrue(draft.body.contains(report.summary()))
        // With the diagnostics file it says so; without it, nothing is attached (#778 r1 F07).
        XCTAssertTrue(draft.body(attached: false).contains("nothing is attached"))
        XCTAssertTrue(draft.body(attached: true).contains("With the diagnostics file attached"))
        XCTAssertFalse(draft.body(attached: true).contains("nothing is attached"))
        let caches = folder.appendingPathComponent("caches")
        let shared = ReportShareSheet.items(draft, attachment: draft.attachment(include: true), caches: caches, nowMs: 1_800_000_000_000)
        XCTAssertTrue((shared.first as? String)?.contains("With the diagnostics file attached") == true)
        let textOnly = ReportShareSheet.items(draft, attachment: draft.attachment(include: false), caches: caches, nowMs: 1_800_000_000_000)
        XCTAssertTrue((textOnly.first as? String)?.contains("nothing is attached") == true)
        let file = try XCTUnwrap(draft.file)
        XCTAssertTrue(file.contains("\"compatibility_report\": {") && file.contains("\"format\": \"volt-compat-report-v1\""))
        for secret in [testSerial, "0000001", testKey, "02:00:00:00:00:01", scooter.id.uuidString] {
            XCTAssertFalse(draft.body.uppercased().contains(secret.uppercased()) || file.uppercased().contains(secret.uppercased()), secret)
        }
        // Sending it ends the offer for this model.
        draft.sent?()
        XCTAssertEqual(settings.string(forKey: ReportInvite.PREFIX + "39991"), "sent")
    }
}
