// Review of an unfinished Experimental controls try in the app, on a test transport (a SimulatedScooter answering as
// a real UT5 MAX: no radio, no real scooter): the banner, Restore through the connection (only the journalled baseline,
// GUIDED_RESTORE), refused while a ride or charge records or a hold runs, Keep and Dismiss writing nothing (offline
// too), the launch recovery of a try cut short, and Record charges automatically waiting for the review.
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
private let testSerial = "N2538000EU0000001"

/// A UT5 MAX on a test transport whose kick-start survives a reconnect (the scooter keeps what it was set to).
private final class KeepingTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
    var kickStart: Int
    var acknowledges = true
    init(scheduler: ManualScheduler, candidate: ScooterCandidate?, kickStart: Int) {
        self.scheduler = scheduler; self.candidate = candidate; self.kickStart = kickStart
    }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        let s = SimulatedScooter(owner: testKey, style: .aes, serial: testSerial, scheduler: scheduler)
        if var status = s.replies[.vehicle] {
            status[3] = 0
            status[ScooterCommands.feature("start_speed")!.payloadOffset + 1] = UInt8(kickStart)
            s.replies[.vehicle] = status
        }
        s.acknowledgesChanges = acknowledges
        scooter = s
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() {
        if let status = scooter?.replies[.vehicle] { kickStart = Int(status[ScooterCommands.feature("start_speed")!.payloadOffset + 1]) }
        scooter?.close()
    }
}

@MainActor
final class TestReviewAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var folder: URL!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transport: KeepingTransport!
    /// Every change frame any connection wrote.
    private var written: [MutationFrame] = []

    override func setUpWithError() throws {
        suite = "volt-review-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        clock = ManualScheduler(startMs: 0)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        scooter.serial = testSerial
        transport = KeepingTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: scooter.peripheralID!), kickStart: 3)
        model = makeModel()
    }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: folder)
        m.makeTransport = { [unowned self] _, _ in self.transport }
        m.store.put(scooter)
        try? m.keys.save(testKey, for: scooter.id)
        return m
    }

    override func tearDownWithError() throws {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func flushMain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    private func connect() -> (ScooterConnection, Session) {
        if model.connection == nil { model.appVisible(true) } else { _ = model.connect(scooter.id) }
        flushMain(); clock.advance(3_000); flushMain()
        XCTAssertEqual(model.connection?.phase, .ready)
        let c = model.connection!, s = c.session!
        transport.scooter!.push(0x92, [0, 0, 0, 0, 0]) // parked
        clock.advance(100)
        return (c, s)
    }
    private func drop() {
        written += transport.scooter?.changes ?? []
        model.disconnect()
        flushMain(); clock.advance(1_000); flushMain()
    }
    private var changes: [MutationFrame] { written + (transport.scooter?.changes ?? []) }

    /// A try of kick-start (3 →) `to` the scooter applied, cut off before its readback: unfinished, for review.
    private func interruptedTry(to: Int = 1) throws -> TestJournal.Entry {
        transport.acknowledges = false
        let (c, s) = connect()
        XCTAssertTrue(c.tryValue("start_speed", to: to))
        clock.advance(300)
        XCTAssertEqual(transport.scooter?.changes.count, 1)
        drop()
        // The scooter applied the write but never answered it (acknowledgesChanges off holds it back): it keeps it.
        transport.kickStart = to
        transport.acknowledges = true
        _ = s
        let e = try XCTUnwrap(model.testJournal.unresolved(scooter.id.uuidString).first)
        XCTAssertEqual(e.feature, "start_speed")
        return e
    }

    func testTheBannerOffersReviewAndRestoreWritesOnlyTheBaselineThroughTheConnection() throws {
        let e = try interruptedTry()
        // Offline: the banner, and only Dismiss on the card.
        let banner = try XCTUnwrap(TestReviewPage.banner(model.testReviewInputs()))
        XCTAssertEqual(banner.text, TextCatalog.string("main_test_try", ScooterCommands.feature("start_speed")!.label))
        XCTAssertFalse(banner.opensExperimental)
        XCTAssertEqual(TestReviewPage.screen(model.testReviewInputs(), recovery: true, parked: false).cards.first?.actions.map(\.kind), [.dismiss])
        XCTAssertNotNil(model.reviewAction(.restore, e.testId), "Restore needs the scooter")
        // Connected again: Restore to 3 km/h writes exactly the journalled baseline.
        let (_, s) = connect()
        XCTAssertEqual(s.reviewTest(e.testId)?.state, .restoreNeeded)
        let before = changes.count
        XCTAssertNil(model.reviewAction(.restore, e.testId))
        clock.advance(1_000)
        let restore = Array(changes.dropFirst(before))
        XCTAssertEqual(restore.map(\.request.value), [3])
        XCTAssertEqual(restore.first?.request.origin, .guidedRestore)
        XCTAssertEqual(s.tryDecision("start_speed").current, 3)
        XCTAssertEqual(model.testJournal.find(e.testId)?.restoration, TestJournal.confirmed)
        model.reviewAction(.close, e.testId)
        XCTAssertNil(TestReviewPage.banner(model.testReviewInputs()))
    }

    func testRestoreIsRefusedWhileARideOrChargeRecordsOrAHoldRuns() throws {
        let e = try interruptedTry()
        let (_, s) = connect()
        let before = changes.count
        for reasons in [WorkReasons(recording: true), WorkReasons(chargeRecording: true), WorkReasons(holding: true)] {
            model.workReasonsSource = { reasons }
            model.applyWorkPolicy()
            XCTAssertEqual(s.reviewDecision(try XCTUnwrap(model.testJournal.find(e.testId))).reason, .recording, "\(reasons)")
            let card = try XCTUnwrap(TestReviewPage.screen(model.testReviewInputs(), recovery: true, parked: false).cards.first)
            XCTAssertEqual(card.actions.first { $0.kind == .restore }?.enabled, false, "\(reasons)")
            XCTAssertNotNil(model.reviewAction(.restore, e.testId), "\(reasons)")
            XCTAssertNil(s.test, "nothing started")
            clock.advance(1_000)
            XCTAssertEqual(changes.count, before, "nothing written while \(reasons)")
        }
        model.workReasonsSource = { .none }
        model.applyWorkPolicy()
        XCTAssertNil(model.reviewAction(.restore, e.testId))
        clock.advance(1_000)
        XCTAssertEqual(changes.count, before + 1)
    }

    func testKeepAndDismissWriteNothingConnectedOrNot() throws {
        let kept = try interruptedTry()
        let (_, s) = connect()
        let before = changes.count
        XCTAssertNil(model.reviewAction(.keep, kept.testId))
        clock.advance(2_000)
        XCTAssertEqual(changes.count, before)
        XCTAssertEqual(model.testJournal.find(kept.testId)?.resolution, "kept")
        XCTAssertEqual(s.tryDecision("start_speed").current, 1)
        drop()
        // Another, dismissed while offline.
        let dismissed = try interruptedTry(to: 0)
        let count = changes.count
        XCTAssertNil(model.reviewAction(.dismiss, dismissed.testId))
        XCTAssertEqual(model.testJournal.find(dismissed.testId)?.resolution, "dismissed")
        XCTAssertEqual(changes.count, count)
        XCTAssertNil(TestReviewPage.banner(model.testReviewInputs()))
    }

    /// In a simulation nothing resolves the saved scooter's unfinished try (#897 r1): no card, Dismiss and Keep do
    /// nothing, no Connect; after the simulation its card is back and Restore still works on the scooter.
    func testASimulationNeverResolvesTheSavedScootersTry() throws {
        let e = try interruptedTry()
        let deadline = Date().addingTimeInterval(60)
        while model.rides.awaitingLibrary && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let sim = model.startSimulation()
        clock.advance(4_000)
        XCTAssertTrue(sim.isSimulated)
        let inputs = model.testReviewInputs()
        XCTAssertTrue(inputs.simulating)
        let screen = TestReviewPage.screen(inputs, recovery: true, parked: false)
        XCTAssertTrue(screen.cards.isEmpty)
        XCTAssertFalse(screen.connect, "no Connect button that can't connect")
        XCTAssertEqual(TestReviewPage.banner(inputs)?.text, TextCatalog.string("main_test_another"))
        for kind in [TestReviewPage.ActionKind.dismiss, .keep, .restore, .markRestored] {
            model.reviewAction(kind, e.testId)
            XCTAssertEqual(model.testJournal.find(e.testId)?.resolved, false, "\(kind)")
        }
        model.exitSimulation()
        flushMain()
        let (_, s) = connect()
        XCTAssertEqual(s.reviewTest(e.testId)?.state, .restoreNeeded)
        let before = changes.count
        XCTAssertNil(model.reviewAction(.restore, e.testId))
        clock.advance(1_000)
        XCTAssertEqual(Array(changes.dropFirst(before)).map(\.request.value), [3])
    }

    /// A try the last run left mid-step (Volt was killed waiting for the readback) is outstanding after the next launch.
    func testTheNextLaunchRecoversATryCutShort() throws {
        transport.acknowledges = false
        let (c, _) = connect()
        XCTAssertTrue(c.tryValue("start_speed", to: 1))
        clock.advance(300)
        let mid = try XCTUnwrap(model.testJournal.unresolved(scooter.id.uuidString).first)
        XCTAssertEqual(mid.phase, GuidedTest.Phase.targetPending.rawValue, "journalled before the write; Volt killed before its readback")
        // The next launch: a new AppModel on the same files.
        let next = makeModel()
        let recovered = try XCTUnwrap(next.testJournal.find(mid.testId))
        XCTAssertEqual(recovered.phase, GuidedTest.Phase.outstanding.rawValue)
        XCTAssertEqual(recovered.outcomes.last.flatMap(GuidedTest.Outcome.parse), .interrupted)
        XCTAssertNotNil(TestReviewPage.banner(next.testReviewInputs()))
    }

    /// Record charges automatically waits while an unfinished try may still be restored (ChargeAutoRecordPolicy.waits).
    func testChargeAutoRecordWaitsForTheReview() throws {
        let e = try interruptedTry()
        _ = connect()
        XCTAssertTrue(model.connection?.session?.restoreOutstanding == true)
        XCTAssertTrue(model.chargeFacts().waits)
        XCTAssertNil(model.reviewAction(.keep, e.testId))
        XCTAssertFalse(model.chargeFacts().waits)
    }

    /// #908 r1 F03/F04/F05: disconnected, the page is the saved scooter's (Android's descriptor offline is the profile's):
    /// a UT5 MAX's tries behind Connect, no Help verify (display units is verified there), and an interrupted try still
    /// reads Unfinished with its Review, on the page and in the sheet, which opens with nothing to send.
    func testDisconnectedThePageIsTheSavedScootersWithItsUnfinishedTry() throws {
        XCTAssertNil(model.connection, "not connected this launch")
        let never = ExperimentalPage.page(experimentalInputs(nil, model: model, units: "km"))
        XCTAssertTrue(never.connect)
        XCTAssertNil(never.notice)
        XCTAssertEqual(never.title, TextCatalog.string("more_lab_untested"))
        XCTAssertFalse(never.verifyRows.contains { $0.key == "display_units" }, "display units is verified on a UT5 MAX")
        XCTAssertTrue(never.tryRows.contains { $0.key == "start_speed" })
        XCTAssertFalse(never.tryRows.contains { $0.actionEnabled }, "nothing is tried without the scooter")

        _ = try interruptedTry()
        XCTAssertEqual(model.connection?.phase, .closed)
        let inputs = experimentalInputs(model.connection, model: model, units: "km")
        let page = ExperimentalPage.page(inputs)
        XCTAssertTrue(page.connect)
        let row = try XCTUnwrap(page.tryRows.first { $0.key == "start_speed" })
        XCTAssertEqual(row.status?.spoken, TextCatalog.string("more_lab_status_unfinished"))
        XCTAssertEqual(row.action, .review)
        XCTAssertTrue(row.actionEnabled)
        let sheet = try XCTUnwrap(ExperimentalPage.sheet(inputs, "start_speed", selected: nil))
        XCTAssertTrue(sheet.unfinished)
        XCTAssertFalse(sheet.controls)
        XCTAssertFalse(sheet.goEnabled)
        XCTAssertFalse(sheet.backEnabled)
    }

    /// #908 r1 F04: an idle connection (automatic connection off, nothing connecting) is disconnected: Connect, no
    /// "Connecting" notice. No saved scooter: no Help verify for a model there is none of (main's Connect state).
    func testAnIdleConnectionIsDisconnectedAndNoScooterHasNoHelpVerify() throws {
        model.autoConnect = false
        let saved = scooter!
        let idle = ScooterConnection(scooterID: saved.id, title: "Idle", transport: transport, scheduler: clock, saved: { saved },
                                     allSaved: { [saved] }, keyFor: { OwnerIdentity(hex: testKey) })
        XCTAssertEqual(idle.phase, .idle)
        let page = ExperimentalPage.page(experimentalInputs(idle, model: model, units: "km"))
        XCTAssertTrue(page.connect)
        XCTAssertNil(page.notice)
        model.store.remove(scooter.id)
        XCTAssertNil(model.activeScooter)
        let none = ExperimentalPage.page(experimentalInputs(nil, model: model, units: "km"))
        XCTAssertTrue(none.connect)
        XCTAssertTrue(none.verifyRows.isEmpty)
        XCTAssertTrue(none.tryRows.isEmpty)
        XCTAssertEqual(none.intro, TextCatalog.string("more_lab_empty_connect"))
    }

    /// #908 r1 F02: a sent report marks the tries it carried reported (BleController.markReported); until then, and for
    /// an entry changed since the report was built, they stay unreported.
    func testASentReportMarksItsTriesReported() throws {
        let e = try interruptedTry()
        let id = scooter.id.uuidString
        let report = try XCTUnwrap(CompatibilityReport.Builder(appVersion: "2.0.7", random: { _ in 7 }).tests(model.testJournal.all(id)).build())
        XCTAssertEqual(report.tree["experimental"]?.list?.count, 1)
        XCTAssertEqual(report.included, model.testJournal.revisions(id))
        XCTAssertFalse(try XCTUnwrap(model.testJournal.find(e.testId)).reported, "nothing is reported before a send")
        model.markReported(nil)
        XCTAssertFalse(try XCTUnwrap(model.testJournal.find(e.testId)).reported)
        model.markReported(report)
        XCTAssertTrue(try XCTUnwrap(model.testJournal.find(e.testId)).reported)
    }

    /// #908 r2 F02: with Bluetooth off or missing, the page's Connect shows (the wait isn't connecting) and its tap says
    /// why and tries again, as the last-seen banner's does, instead of nothing.
    func testConnectWithBluetoothOffOrMissingSaysWhy() throws {
        let (c, _) = connect()
        for why in [BluetoothAvailability.off, .unsupported] {
            c.transportUnavailable(why)
            XCTAssertEqual(c.phase, .waitingForBluetooth(why))
            XCTAssertTrue(ExperimentalPage.page(experimentalInputs(c, model: model, units: "km")).connect, "\(why)")
            XCTAssertEqual(ExperimentalConnect.tap(model, Router()), ScooterRow.status(.waitingForBluetooth(why)), "\(why)")
            flushMain(); clock.advance(3_000); flushMain()
        }
        XCTAssertNotEqual(ScooterRow.status(.waitingForBluetooth(.off)), ScooterRow.status(.waitingForBluetooth(.unsupported)))
    }

    /// #908 r2 F01: a report preview built before a review resolved a try is outdated (BleController.reportOutdated);
    /// the report shown and shared is rebuilt with the try as it is now.
    func testAReportBuiltBeforeAReviewIsRebuilt() throws {
        let e = try interruptedTry()
        let (c, _) = connect()
        let deadline = Date().addingTimeInterval(60)
        while !model.rides.storageReady && Date() < deadline { flushMain() }
        XCTAssertNil(model.startCompatibilityCheck())
        for _ in 0..<120 where c.checking { clock.advance(500); flushMain() }
        XCTAssertFalse(c.checking)
        let before = try XCTUnwrap(c.compatibilityReport())
        let tries = try XCTUnwrap(before.tree["experimental"]?.list)
        XCTAssertEqual(tries.first?.map?["restoration"], .string("outstanding"))
        XCTAssertFalse(c.reportOutdated(before))
        XCTAssertTrue(c.currentReport(before) === before, "an up-to-date report stays")
        // The review card resolves the try (Dismiss writes nothing): the preview's report no longer says how it ended.
        XCTAssertNil(model.reviewAction(.dismiss, e.testId))
        XCTAssertTrue(c.reportOutdated(before))
        let now = c.currentReport(before)
        XCTAssertFalse(now === before)
        XCTAssertFalse(c.reportOutdated(now))
        XCTAssertEqual(now.tree["experimental"]?.list?.first?.map?["restoration"], .string("declined"))
    }

    /// #887 r1 F01 / #894 r1 F01: before a connection has published its rows, a Home shortcut to a UT5 MAX try opens
    /// Experimental controls on that try, judged on the saved scooter's model (Android's quickAction offline), never
    /// Speed limits.
    func testAnOfflineShortcutToATryOpensExperimentalControls() throws {
        let saved = scooter!
        let idle = ScooterConnection(scooterID: saved.id, title: "Idle", transport: transport, scheduler: clock, saved: { saved },
                                     allSaved: { [saved] }, keyFor: { OwnerIdentity(hex: testKey) })
        XCTAssertTrue(idle.controls.sections.isEmpty, "no rows yet")
        let d = try XCTUnwrap(model.activeScooterDescriptor)
        for key in ["drive_speed_limit", "overspeed_control"] {
            XCTAssertTrue(ControlPanel.experimentalKeys(d).contains(key), key)
            var opened: [String] = []
            CleanHomeQuickLogic.perform("feature:" + key, connection: idle, rides: model.rides, open: { opened.append($0) }, descriptor: d)
            XCTAssertEqual(opened, [HubPages.serviceExperimental], key)
            XCTAssertEqual(SearchLanding.shared.takeInspect(), key)
        }
    }

    /// #894 r1 F03: connected, a Home setting tile for a UT5 MAX try reads its value from the Experimental row (the
    /// model's own mapping), as Android's tile does, not the no-reading dash; the row stays a try (no options).
    func testAHomeTileForAUt5TryHasItsValue() throws {
        let (c, s) = connect()
        for key in ["drive_speed_limit", "overspeed_control"] {
            let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, key), key)
            XCTAssertEqual(row.kind, .experimental, key)
            XCTAssertTrue(row.options.isEmpty, key)
            XCTAssertEqual(row.current, s.decision(key).current, key)
            XCTAssertNotNil(row.current, key)
            XCTAssertNotNil(row.currentText, key)
        }
    }

    /// #924 r1 F03/F04: Clean Home draws a UT5 MAX try with its value as any setting (overspeed control on or off, with
    /// its words for VoiceOver), and a Widgets setting tile shows a speed cap in the rider's units.
    func testUt5TryValuesOnCleanAndTheWidgetTile() throws {
        let (c, _) = connect()
        let speed = ScooterCommands.feature("drive_speed_limit")!.payloadOffset + 1
        let osc = ScooterCommands.feature("overspeed_control")!.payloadOffset + 1
        transport.scooter!.replies[.vehicle]![speed] = 128 | 12 // a 12 km/h cap
        transport.scooter!.replies[.vehicle]![osc] = 1
        clock.advance(3_000); flushMain()
        let oscRow = try XCTUnwrap(CleanHomeQuickLogic.row(c, "overspeed_control"))
        XCTAssertEqual(oscRow.kind, .experimental)
        XCTAssertEqual(oscRow.current, 1)
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:overspeed_control"))
        let item = CleanHomeQuickLogic.item("feature:overspeed_control", entry, connection: c, recording: false)
        XCTAssertEqual(item.state, QuickActionLayout.setting(1, off: 0, live: true), "On reads On, never the plain (Off) circle")
        XCTAssertEqual(item.spokenState, oscRow.currentText)
        XCTAssertNotNil(item.spokenState)
        XCTAssertFalse(item.lastSeen)

        let capRow = try XCTUnwrap(CleanHomeQuickLogic.row(c, "drive_speed_limit"))
        XCTAssertEqual(capRow.current, 12)
        let miles = SettingTile.valueText(capRow, units: "mi"), km = SettingTile.valueText(capRow, units: "km")
        XCTAssertTrue(miles.contains("mph"), miles)
        XCTAssertTrue(km.contains("km/h"), km)
        XCTAssertEqual(SettingTile.valueText(nil, units: "mi"), L.noReading)
    }

    /// #924 r1 F02: a short accepted status that leaves a UT5 MAX try's field out keeps its last value, marked last known,
    /// as an ordinary row does, never the dash.
    func testAUt5TryKeepsItsLastKnownValueThroughAShortStatus() throws {
        let (c, _) = connect()
        let osc = ScooterCommands.feature("overspeed_control")!.payloadOffset + 1
        transport.scooter!.replies[.vehicle]![osc] = 1
        clock.advance(3_000); flushMain()
        XCTAssertEqual(CleanHomeQuickLogic.row(c, "overspeed_control")?.current, 1)
        // A status frame that ends before byte 39 (still accepted): the field is absent.
        transport.scooter!.replies[.vehicle] = Array(transport.scooter!.replies[.vehicle]!.prefix(osc))
        clock.advance(3_000); flushMain()
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "overspeed_control"))
        XCTAssertEqual(row.current, 1, "the last value read stays")
        XCTAssertTrue(row.lastKnown)
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:overspeed_control"))
        let item = CleanHomeQuickLogic.item("feature:overspeed_control", entry, connection: c, recording: false)
        XCTAssertEqual(item.state, QuickActionLayout.setting(1, off: 0, live: false), "a last known value is dimmed")
        XCTAssertEqual(item.spokenState, row.currentText.map(ControlsText.lastKnownValue))
    }

    /// #929 r1 F01: a status older than its 7 s window (Android's ble.ready()) makes Clean Home's values last seen while
    /// the session is still open: dimmed and said as last known, then live again with the next status.
    func testAStaleStatusDimsCleanHomesValues() throws {
        let (c, s) = connect()
        let osc = ScooterCommands.feature("overspeed_control")!.payloadOffset + 1
        transport.scooter!.replies[.vehicle]![osc] = 1
        clock.advance(3_000); flushMain()
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:overspeed_control"))
        XCTAssertTrue(c.controls.statusFresh)
        XCTAssertEqual(CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false).state,
                       QuickActionLayout.setting(1, off: 0, live: true))
        transport.scooter!.silent = true
        clock.advance(8_000); flushMain()
        XCTAssertEqual(s.state, .ready, "still open")
        XCTAssertFalse(c.controls.statusFresh, "republished once the window passed")
        let stale = CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false)
        XCTAssertEqual(stale.state, QuickActionLayout.setting(1, off: 0, live: false))
        let words = try XCTUnwrap(CleanHomeQuickLogic.row(c, "overspeed_control")?.currentText)
        XCTAssertEqual(stale.spokenState, ControlsText.lastKnownValue(words))
        transport.scooter!.silent = false
        clock.advance(3_000); flushMain()
        XCTAssertTrue(c.controls.statusFresh)
        XCTAssertEqual(CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false).spokenState, words)
    }

    /// #933 F01/F04: Clean Home's circle and the Widgets setting tile go last known at the same moment, the first one
    /// past the status's own 7 s window; Home's refreshes in between (every 3 s, with no new status) don't push it later.
    /// #941 F04: the Widgets Shortcuts square goes with them (no state, 65%, ", last seen").
    func testTheTileAndTheCircleDimTogetherOnTheStatusWindow() throws {
        let (c, _) = connect()
        let osc = ScooterCommands.feature("overspeed_control")!.payloadOffset + 1
        transport.scooter!.replies[.vehicle]![osc] = 1
        clock.advance(3_000); flushMain()
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:overspeed_control"))
        func circle() -> CleanQuickItem { CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false) }
        func tile() -> SettingTile.Look {
            SettingTile.controlLook(CleanHomeQuickLogic.row(c, "overspeed_control"), c.controls, units: UnitPreferences.unitsDefault)
        }
        XCTAssertTrue(tile().live)
        XCTAssertEqual(circle().state, QuickActionLayout.setting(1, off: 0, live: true))
        transport.scooter!.silent = true
        clock.advance(500); flushMain()
        let observed = try XCTUnwrap(c.session?.status.observedMs)
        let window = CapabilityResolver.statusMaxAgeMs
        // Home's refresh every 3 s republishes the controls with no new status.
        var refreshes = 0
        while clock.nowMs + 3_000 < observed + window {
            clock.advance(3_000); flushMain(); c.publishControls(); flushMain()
            refreshes += 1
        }
        XCTAssertGreaterThanOrEqual(refreshes, 1)
        clock.advance(observed + window - clock.nowMs); flushMain()
        XCTAssertTrue(c.controls.statusFresh, "still within its window")
        XCTAssertTrue(tile().live)
        XCTAssertEqual(circle().state, QuickActionLayout.setting(1, off: 0, live: true))
        XCTAssertEqual(ShortcutsWidget.switchedOn(entry, c), true, "the square is lit")
        XCTAssertFalse(ShortcutsWidget.stale(entry, c))
        clock.advance(1); flushMain()
        XCTAssertEqual(c.session?.status.observedMs, observed, "no newer status came")
        XCTAssertEqual(c.session?.state, .ready, "still open")
        XCTAssertFalse(c.controls.statusFresh, "republished the first moment past the window")
        let look = tile(), item = circle()
        XCTAssertFalse(look.live)
        XCTAssertFalse(look.available)
        XCTAssertEqual(SettingTile.spokenValue(look), ControlsText.lastKnownValue(look.value))
        XCTAssertEqual(item.state, QuickActionLayout.setting(1, off: 0, live: false))
        XCTAssertEqual(item.spokenState, ControlsText.lastKnownValue(look.value), "the same words on both")
        XCTAssertNil(ShortcutsWidget.switchedOn(entry, c), "the square has no state, as the tile beside it")
        XCTAssertTrue(ShortcutsWidget.stale(entry, c), "drawn at 65% and said last seen")
        transport.scooter!.silent = false
        clock.advance(3_000); flushMain()
        XCTAssertTrue(tile().live)
        XCTAssertEqual(circle().state, QuickActionLayout.setting(1, off: 0, live: true))
        XCTAssertEqual(ShortcutsWidget.switchedOn(entry, c), true)
        XCTAssertFalse(ShortcutsWidget.stale(entry, c))
        // A page shortcut never dims; the lock follows its bar.
        let page = try XCTUnwrap(QuickAccessActions.catalog().first { $0.featureKey == nil })
        XCTAssertFalse(ShortcutsWidget.stale(page, c))
    }

    /// #941 F01: a lock push that comes after the status is looked at again when its own 7 s window ends. With the
    /// scooter's status silent, a 0x90 push 3 s after the status keeps the lock bar live past the status's window, and
    /// the bar goes last known at the first moment past the push's own, with no refresh between.
    func testALaterLockPushDimsTheLockBarOnItsOwnWindow() throws {
        let (c, _) = connect()
        transport.scooter!.silent = true
        clock.advance(500); flushMain()
        let observed = try XCTUnwrap(c.session?.status.observedMs)
        let window = CapabilityResolver.statusMaxAgeMs
        clock.advance(observed + 3_000 - clock.nowMs); flushMain()
        var home = [UInt8](repeating: 0, count: 19)
        home[2] = 3; home[3] = 80; home[7] = 30; home[8] = 1 // Sport, 80%, 30 km, unlocked
        transport.scooter!.push(0x90, home)
        clock.advance(100); flushMain()
        let pushed = try XCTUnwrap(c.session?.telemetry.metric("lock_status")?.updatedMs)
        XCTAssertGreaterThan(pushed, observed)
        XCTAssertTrue(c.controls.lock.live)
        clock.advance(observed + window + 1 - clock.nowMs); flushMain()
        XCTAssertFalse(c.controls.statusFresh, "the status's window has ended")
        XCTAssertTrue(c.controls.lock.live, "the push is still within its own")
        clock.advance(pushed + window - clock.nowMs); flushMain()
        XCTAssertTrue(c.controls.lock.live)
        clock.advance(1); flushMain()
        XCTAssertEqual(c.session?.state, .ready, "still open")
        XCTAssertFalse(c.controls.lock.live, "republished the first moment past the push's window")
        XCTAssertTrue(ShortcutsWidget.stale(try XCTUnwrap(QuickAccessActions.find("feature:lock")), c))
        let deadline = ScooterConnection.freshDeadline(c.controls, statusMs: observed, lockMs: pushed)
        XCTAssertNil(deadline, "nothing live is left to look at")
    }

    /// #929 r1 F03/F04: Clean Home says a speed in the rider's units, as the Widgets tile shows it; with both units the
    /// tile's shorter rung is the first unit alone, and no other setting has one.
    func testSpeedsFollowTheRidersUnitsOnCleanAndTheTileLadder() throws {
        let (c, _) = connect()
        let speed = ScooterCommands.feature("drive_speed_limit")!.payloadOffset + 1
        transport.scooter!.replies[.vehicle]![speed] = 128 | 20
        clock.advance(3_000); flushMain()
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:drive_speed_limit"))
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "drive_speed_limit"))
        for units in ["mi", "km", "dual"] {
            let spoken = CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false, units: units).spokenState
            XCTAssertEqual(spoken, SettingTile.valueText(row, units: units), units)
        }
        XCTAssertTrue(SettingTile.valueText(row, units: "dual").contains("mph") && SettingTile.valueText(row, units: "dual").contains("km/h"))
        XCTAssertEqual(SettingTile.shortValueText(row, units: "dual"), SettingTile.valueText(row, units: "mi"))
        XCTAssertNil(SettingTile.shortValueText(row, units: "mi"))
        XCTAssertNil(SettingTile.shortValueText(row, units: "km"))
        let osc = try XCTUnwrap(CleanHomeQuickLogic.row(c, "overspeed_control"))
        XCTAssertNil(SettingTile.shortValueText(osc, units: "dual"), "no shorter whole value for an on/off control")
        let rungs = SettingTile.rungs("31.1 mph / 50 km/h", "31.1 mph")
        XCTAssertEqual(rungs.first, SettingTile.Rung(words: "31.1 mph / 50 km/h", size: 19))
        XCTAssertEqual(rungs.last, SettingTile.Rung(words: "31.1 mph", size: SettingTile.valueSizes.last!))
        XCTAssertGreaterThanOrEqual(SettingTile.valueSizes.last!, 19 * 12 / 18, "never under Android's 12 sp floor (tiny text)")
    }

    /// Experimental controls' Review on an unfinished try's row is usable (it opens the review).
    func testTheUnfinishedRowsReviewIsUsable() throws {
        _ = try interruptedTry()
        let (c, _) = connect()
        let page = ExperimentalPage.page(experimentalInputs(c, model: model, units: "km"))
        let row = try XCTUnwrap(page.tryRows.first { $0.key == "start_speed" })
        XCTAssertEqual(row.action, .review)
        XCTAssertTrue(row.actionEnabled)
    }
}
