// Recording a charge through the real controller (ChargeRecordingController over VoltKit's recorder), against the
// simulated UT5 MAX on its charger behind a saved scooter's stand-in transport (a real scooter's recording is refused in
// a simulation, as Android's is), on a scripted clock: a charge from plug-in to full with a charger pause and a
// Bluetooth gap, each other end (unplugged, ridden off, the link lost for good, stopped by hand, Volt ended mid-charge),
// the automatic recording's switch and hold, the refusals, and History, Clear and Export over what was recorded. What
// is on disk is read back with VoltKit's journal reader; the journal's bytes are Android's (ChargeRecorderParityTests).

import XCTest
import VoltKit
@testable import Volt

/// A saved scooter's transport answered by SimulationScene, its battery kept across reconnects; it can drop the link
/// and refuse to come back.
private final class ChargingTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private(set) var scene: SimulationScene
    private let scheduler: SessionScheduler
    private var running = false, generation = 0
    let candidate: ScooterCandidate?
    var advertisedPid: String? = SimulationScene.advertisedPid
    /// While false, open() does nothing (the scooter is gone).
    var reachable = true
    var pluggedIn = true { didSet { scene.pluggedIn = pluggedIn } }
    var speedRaw = 0 { didSet { scene.speedRaw = speedRaw } }
    /// While true, the scene sends nothing (a stretch with no message).
    var quiet = false

    init(scheduler: SessionScheduler, charge: SimulationScene.Charge, candidate: ScooterCandidate?) {
        self.scheduler = scheduler; self.candidate = candidate
        scene = SimulationScene(scheduler: scheduler, charge: charge)
    }

    var link: ScooterLink { scene.scooter }
    var isSimulated: Bool { false }

    func open() {
        guard reachable else { return }
        generation += 1; running = true
        if scene.scooter.closed {
            let battery = scene.battery, limit = scene.limit
            scene = SimulationScene(scheduler: scheduler, charge: SimulationScene.Charge(startPercent: battery, limit: limit))
            scene.pluggedIn = pluggedIn; scene.speedRaw = speedRaw
        }
        let g = generation
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.events?.transportReady()
            self.tick(g)
        }
    }

    func attach(_ session: Session) { scene.scooter.session = session }
    func shutdown() { running = false; generation += 1; scene.scooter.close() }

    /// The link drops (the scooter out of range): the connection reconnects if it can.
    func drop() {
        running = false; generation += 1; scene.scooter.close()
        events?.transportLost()
    }

    private func tick(_ g: Int) {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            if !self.quiet { self.scene.step() }
            self.tick(g)
        }
    }
}

final class ChargeRecordingTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!
    private var root: URL!
    private var transports: [ChargingTransport] = []
    private var charge = SimulationScene.Charge(startPercent: 97, limit: 100)
    private let wallBase: Int64 = 1_800_000_000_000
    private var ids = 0

    override func setUp() {
        suite = "volt-charge-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("charge-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: SimulationScene.advertisedPid)
        model = makeModel()
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
        settle(500)
        // Opening the folder and reading what it holds run on the charge queue: on a busy machine they can land after the
        // first settle.
        let deadline = Date().addingTimeInterval(60)
        while (!charges.storageReady || charges.loading) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(charges.storageReady)
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        historyOffIfListed(m)
        m.makeTransport = { [unowned self] id, _ in
            let saved = self.model?.store.scooters.first { $0.id == id } ?? self.scooter!
            let t = ChargingTransport(scheduler: self.clock, charge: self.charge, candidate: ScooterCandidate(peripheralID: saved.peripheralID!))
            self.transports.append(t)
            return t
        }
        m.chargeSchedule.visibleSource = { true }
        m.chargeSchedule.wallSource = { [unowned self] in self.wallBase + self.clock.nowMs }
        m.charges.timerTicks = false
        m.charges.wall = { [unowned self] in self.wallBase + self.clock.nowMs }
        m.charges.newId = { [unowned self] in
            self.ids += 1
            return String(format: "00000000-0000-4000-8000-%012d", self.ids)
        }
        return m
    }

    private var charges: ChargeRecordingController { model.charges }
    private var transport: ChargingTransport { transports.last! }
    private var folder: URL { root.appendingPathComponent("charge-recordings", isDirectory: true) }

    /// Lets the scheduler and the main queue run; each step also runs the service's tick, as Android's does each second.
    private var sinceTick: Int64 = 0
    private func settle(_ ms: Int64 = 3_000, step: Int64 = 500) {
        var left = ms
        while left > 0 {
            clock.advance(step); left -= step
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            sinceTick += step
            if sinceTick >= 1_000 { sinceTick = 0; model.charges.tick() }
        }
        model.charges.drain()
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
    }

    @discardableResult
    private func connect() throws -> ScooterConnection {
        model.connect(scooter.id)
        settle(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        settle(6_000) // fresh paired readings
        return c
    }

    private func files(_ suffix: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(suffix) }.sorted()
    }

    /// The saved journal as VoltKit's reader reads it (the history's view of it).
    private func saved() throws -> ChargeSessionStore.HistorySession {
        let name = try XCTUnwrap(files(".csv").last)
        // Only after a stop: opening a library closes any running journal.
        XCTAssertTrue(files(".active").isEmpty)
        return try XCTUnwrap(try ChargeLibrary(directory: folder).recording(scooter.id.uuidString, id: String(name.dropLast(4))))
    }

    private func history() -> [ChargeSessionStore.HistorySession]? {
        var out: [ChargeSessionStore.HistorySession]?
        let done = expectation(description: "history")
        charges.loadHistory(profile: scooter.id.uuidString, full: 10) { out = $0; done.fulfill() }
        wait(for: [done], timeout: 60)
        return out
    }

    // MARK: a charge from plug-in to full

    /// Before any recording, the status line ("No charge recording yet") is worded when read: made in English at launch,
    /// then shown in German, it says the German words, and English again after (#1036 r2 sweep).
    func testTheStatusBeforeAnyRecordingFollowsTheShownLanguage() {
        XCTAssertEqual(charges.statusLine(), TextCatalog.render("service_charge_none", language: "en"))
        TextCatalog.chosenLanguage = "de"
        defer { TextCatalog.chosenLanguage = AppLanguages.english }
        XCTAssertEqual(charges.statusLine(), TextCatalog.render("service_charge_none", language: "de"))
        XCTAssertEqual(charges.statusText, TextCatalog.render("service_charge_none", language: "de"))
        TextCatalog.chosenLanguage = AppLanguages.english
        XCTAssertEqual(charges.statusLine(), TextCatalog.render("service_charge_none", language: "en"))
    }

    func testChargeWithAPauseAndAGapRecordedToFull() throws {
        let c = try connect()
        XCTAssertNil(charges.unavailable(), charges.unavailable() ?? "")
        XCTAssertTrue(charges.start(charger: .stock))
        XCTAssertEqual(charges.statusText, L.chargeStarted)
        XCTAssertEqual(files(".active").count, 1, "one running journal")
        XCTAssertEqual(model.workReasons.chargeRecording, true, "a recording keeps the connection out of sight")
        settle(60_000)
        let early = try XCTUnwrap(charges.active)
        XCTAssertGreaterThanOrEqual(early.samples, 5, "a sample every 10 s")
        XCTAssertEqual(charges.statusLine(), L.chargeStockSamples(early.samples))
        // The charger stops short of full: a charger pause, then it resumes.
        transport.pluggedIn = false
        settle(20_000)
        XCTAssertEqual(charges.active?.chargerPaused, true)
        XCTAssertEqual(charges.statusLine(), L.chargeStockChargerPaused)
        transport.pluggedIn = true
        settle(20_000)
        XCTAssertEqual(charges.active?.paused, false)
        // A Bluetooth gap: the link drops and comes back within recovery's time.
        transport.reachable = false
        transport.drop()
        settle(20_000)
        XCTAssertEqual(charges.active?.recovering, true, "recovering, not ended")
        transport.reachable = true
        transport.open()
        settle(15_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(charges.active?.recovering, false)
        // On to full: the 99% stage's taper, then 100%.
        var waited: Int64 = 0
        while charges.recording && waited < 3 * 3600_000 { settle(30_000, step: 1_000); waited += 30_000 }
        XCTAssertFalse(charges.recording)
        XCTAssertEqual(charges.statusText, L.chargeSavedFull)
        XCTAssertTrue(charges.statusIsOutcome)
        XCTAssertEqual(model.workReasons.chargeRecording, false)
        XCTAssertTrue(files(".active").isEmpty)
        let session = try saved()
        XCTAssertEqual(session.stop, .complete)
        XCTAssertEqual(session.charger, .stock)
        XCTAssertEqual(session.profile, scooter.id.uuidString)
        XCTAssertNotNil(session.observedCompleteMono, "100% observed")
        XCTAssertEqual(session.chargerPauses, 1)
        XCTAssertTrue(session.points.contains { $0.gap }, "the gap is marked, never drawn across")
        XCTAssertEqual(session.points.last?.batteryPercent, 100)
        XCTAssertTrue(session.points.allSatisfy { $0.batteryPercent >= 97 && $0.batteryPercent <= 100 })
        // History lists it, with the bar and the line Android gives the same recording.
        let list = try XCTUnwrap(history())
        XCTAssertEqual(list.count, 1)
        let bar = try XCTUnwrap(ChargeHistoryBars.of(list[0]))
        XCTAssertEqual(ChargeHistoryText.cardLine(ChargeHistoryBars.line(failed: false, [bar]), bar),
                       ChargeHistoryText.span(bar.from, bar.to) + " · " + ChargeHistoryText.duration(bar.ms))
        XCTAssertFalse(ChargeChartData.build(list[0], fahrenheit: false).isEmpty)
        XCTAssertEqual(charges.snapshot?.sessions, 1, "the snapshot learned from it")
    }

    // MARK: the other ends

    func testUnpluggedAtTheTopEndsChargingEnded() throws {
        charge = SimulationScene.Charge(startPercent: 99.2, limit: 100)
        try connect()
        XCTAssertTrue(charges.start(charger: .stock))
        settle(30_000)
        transport.pluggedIn = false
        settle(15_000)
        XCTAssertFalse(charges.recording)
        XCTAssertEqual(try saved().stop, .chargingEnded)
        XCTAssertEqual(charges.statusText, L.chargeStoppedReason(L.chargeStopLabel(.chargingEnded)))
    }

    func testLinkLostForGoodEndsAtRecoveryTimeout() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        XCTAssertTrue(charges.start(charger: .stock))
        settle(30_000)
        let rows = try XCTUnwrap(charges.active?.samples)
        transport.reachable = false
        transport.drop()
        settle(ChargeRecoveryPolicy.RECOVERY_TIMEOUT_MS + 10_000, step: 1_000)
        XCTAssertFalse(charges.recording)
        let session = try saved()
        XCTAssertEqual(session.stop, .recoveryTimeout)
        XCTAssertEqual(session.points.count, rows, "nothing recorded while the link was gone")
    }

    func testStoppedByHandSavesAndHoldsTheAutomaticStart() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        charges.autoEnabled = true
        try connect()
        settle(3_000)
        XCTAssertTrue(charges.recording, "Record charges automatically starts on a charging scooter")
        XCTAssertEqual(charges.active?.automatic, true)
        charges.stop()
        XCTAssertFalse(charges.recording)
        XCTAssertEqual(charges.holds, [scooter.id.uuidString], "a stop by hand holds this scooter")
        settle(30_000)
        XCTAssertFalse(charges.recording, "no new start while it keeps charging")
        // Unplugged: a fresh not-charging reading ends the hold; plugged in again, it records again.
        transport.pluggedIn = false
        settle(5_000)
        XCTAssertTrue(charges.holds.isEmpty)
        transport.pluggedIn = true
        settle(8_000)
        XCTAssertTrue(charges.recording)
    }

    func testAutomaticRecordingEndsWhenRiddenOffAndIsNotKeptWhenShort() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        charges.autoEnabled = true
        try connect()
        settle(3_000)
        XCTAssertTrue(charges.recording)
        settle(60_000)
        transport.speedRaw = 150 // 15 km/h
        settle(2_000)
        XCTAssertFalse(charges.recording, "moving off ends an automatic recording at once")
        XCTAssertEqual(charges.statusText, L.chargeNotKept, "under 10 minutes and 5%: not kept")
        XCTAssertTrue(files(".csv").isEmpty)
        XCTAssertTrue(charges.holds.isEmpty, "ended by itself: no hold")
    }

    /// #730 r1 F01 + F03 (ScooterService.chargerBasis, setChargeCharger): an automatic recording's label that counts is
    /// the charger the estimate uses; a family chosen during one the owner didn't label relabels it CHOSEN and is saved; once
    /// it is the owner's label the choice is closed until it ends, and a manual recording's charger is never changed.
    func testAChargerChosenDuringAnAutomaticRecordingLabelsIt() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        charges.autoEnabled = true
        let c = try connect()
        settle(3_000)
        let first = try XCTUnwrap(charges.active)
        XCTAssertTrue(first.automatic)
        XCTAssertNotEqual(first.labelSource, .chosen)
        XCTAssertTrue(charges.chargerChoosable(profile: c.scooterID?.uuidString))
        // The estimate follows the recording's label when it counts, else the setting (none: Automatic).
        let counted = ChargeAutoRecordPolicy.countsAsCharger(first.labelSource)
        XCTAssertEqual(c.chargeEstimator?.setup.recording, counted ? .init(charger: first.charger, source: first.labelSource) : nil)
        let other: ChargeSessionStore.Charger = first.charger == .stock ? .highSpeed : .stock
        c.setChosenCharger(other)
        let relabelled = try XCTUnwrap(charges.active)
        XCTAssertEqual(relabelled.charger, other)
        XCTAssertEqual(relabelled.labelSource, .chosen)
        XCTAssertEqual(c.chosenCharger, other, "saved as the setting, as any choice")
        XCTAssertEqual(c.chargeEstimator?.setup.recording, .init(charger: other, source: .chosen))
        XCTAssertEqual(c.chargeEstimator?.charger(clock.nowMs), other, "the charger in effect from then on")
        // The owner's label now: the choice is closed while it records.
        XCTAssertFalse(charges.chargerChoosable(profile: c.scooterID?.uuidString))
        c.setChosenCharger(first.charger)
        XCTAssertEqual(charges.active?.charger, other)
        XCTAssertEqual(c.chosenCharger, other, "refused: the setting stays")
        charges.stop()
        XCTAssertNil(c.chargeRecordingLabel(), "no recording: the setting again")
        XCTAssertTrue(charges.chargerChoosable(profile: c.scooterID?.uuidString))
    }

    func testAManualRecordingsChargerIsTheEstimatesAndKeepsItsLabel() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        let c = try connect()
        XCTAssertTrue(charges.start(charger: .highSpeed))
        settle(2_000)
        XCTAssertEqual(c.chargeRecordingLabel(), .init(charger: .highSpeed, source: nil))
        XCTAssertEqual(c.chargeEstimator?.charger(clock.nowMs), .highSpeed)
        c.setChosenCharger(.stock)
        XCTAssertEqual(charges.active?.charger, .highSpeed, "a manual recording's confirmed charger stays")
        XCTAssertNil(c.chosenCharger, "refused while it records")
        charges.stop()
    }

    func testAutomaticRecordingIsOffByDefault() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        XCTAssertFalse(charges.autoEnabled)
        try connect()
        settle(20_000)
        XCTAssertFalse(charges.recording)
        XCTAssertTrue(files(".active").isEmpty)
    }

    func testVoltEndedMidChargeClosesAsOfItsLastRow() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        XCTAssertTrue(charges.start(charger: .highSpeed))
        settle(40_000)
        let name = try XCTUnwrap(files(".active").first)
        let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        // Volt ends here (no stop runs, nothing more is written), and opens again hours later.
        model.charges.endedForTests = true
        // Nothing of the old Volt runs on: its link closed, its charge queue idle.
        model.connection?.close()
        model.charges.drain()
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8), text, "nothing written after the end")
        clock.advance(5 * 3600_000)
        let reopened = ChargeRecordingController(root: root, settings: settings, clock: clock)
        let opened = expectation(description: "open")
        reopened.open { opened.fulfill() }
        wait(for: [opened], timeout: 60)
        XCTAssertTrue(files(".active").isEmpty)
        let session = try saved()
        XCTAssertEqual(session.stop, .interrupted)
        let after = try String(contentsOf: folder.appendingPathComponent(try XCTUnwrap(files(".csv").first)), encoding: .utf8)
        XCTAssertEqual(after, text + "end,INTERRUPTED\n", "closed as of its last row, never as of now")
    }

    // MARK: refusals

    func testRefusalsInAndroidsWords() throws {
        XCTAssertEqual(charges.unavailable(), L.chargeConnectScooter)
        XCTAssertFalse(charges.start(charger: .stock))
        // A simulation never records a real charge.
        model.startSimulation(charge: SimulationScene.Charge(startPercent: 50, limit: 100))
        settle(8_000)
        XCTAssertEqual(charges.unavailable(), L.chargeSimulation)
        XCTAssertFalse(charges.start(charger: .stock))
        // A full battery (the scooter the app connects to after the simulation).
        charge = SimulationScene.Charge(startPercent: 100, limit: 100)
        model.exitSimulation()
        settle(3_000)
        try connect()
        XCTAssertEqual(charges.unavailable(), L.chargeWaitReadings, "full and not charging: no charging readings")
        XCTAssertTrue(files(".active").isEmpty && files(".csv").isEmpty, "nothing written by a refusal")
        // No charger named.
        XCTAssertFalse(charges.start(charger: nil))
    }

    func testOneRecordingAtATimeAndScooterChangeRefused() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        XCTAssertTrue(charges.start(charger: .stock))
        XCTAssertFalse(charges.start(charger: .stock))
        XCTAssertEqual(files(".active").count, 1)
        XCTAssertEqual(model.scooterChangeUnavailable(), L.stopRecordingFirst)
    }

    // MARK: History, Clear and Export

    func testClearForgetsWhatWasLearnedAndExportIsTheLibrarysJson() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        XCTAssertTrue(charges.start(charger: .stock))
        XCTAssertFalse(charges.clear(profile: scooter.id.uuidString), "never while a charge records")
        XCTAssertFalse(charges.export(profile: scooter.id.uuidString) { _ in XCTFail("refused") })
        settle(120_000, step: 1_000)
        charges.stop()
        settle(1_000)
        // The snapshot after a stop is made on the charge queue: give a busy machine time for it.
        let deadline = Date().addingTimeInterval(60)
        while (charges.loading || charges.snapshot?.sessions != 1) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(charges.snapshot?.sessions, 1)
        // Export: Android's JSON for this scooter, from a temporary file removed after the share sheet.
        var exported: URL?
        let done = expectation(description: "export")
        XCTAssertTrue(charges.export(profile: scooter.id.uuidString) { exported = $0; done.fulfill() })
        wait(for: [done], timeout: 60)
        let file = try XCTUnwrap(exported)
        let library = try ChargeLibrary(directory: folder)
        XCTAssertEqual(try Data(contentsOf: file), Data(try library.exportJson(scooter.id.uuidString).json.utf8))
        ChargeRecordingController.removeExport(file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        // Email to Volt: prepared (renamed, compressed when large) while the export still counts as running, so a second
        // export can't clear the folder under it (#817 r1).
        let started = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        var prepared: URL?
        let ready = expectation(description: "prepared")
        XCTAssertTrue(charges.export(profile: scooter.id.uuidString, prepare: { started.signal(); gate.wait(); return ChargeEmail.prepare($0) }) {
            prepared = $0; ready.fulfill()
        })
        XCTAssertEqual(started.wait(timeout: .now() + 60), .success)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(charges.exporting, "still exporting while it is prepared")
        XCTAssertFalse(charges.export(profile: scooter.id.uuidString) { _ in XCTFail("refused while the email is prepared") })
        gate.signal()
        wait(for: [ready], timeout: 60)
        XCTAssertFalse(charges.exporting)
        let mailed = try XCTUnwrap(prepared)
        XCTAssertEqual(mailed.lastPathComponent, ChargeSend.NAME)
        XCTAssertEqual(try Data(contentsOf: mailed), Data(try library.exportJson(scooter.id.uuidString).json.utf8))
        ChargeRecordingController.removeExport(mailed)
        // Preparing failed: nothing is handed on, nothing is left, and the reason is the status.
        var failed: URL?? = .none
        let refused = expectation(description: "prepare failed")
        var written: URL?
        XCTAssertTrue(charges.export(profile: scooter.id.uuidString, prepare: { written = $0; return nil }) { failed = .some($0); refused.fulfill() })
        wait(for: [refused], timeout: 60)
        XCTAssertEqual(failed, .some(nil))
        XCTAssertEqual(charges.statusText, L.chargeExportFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(written).deletingLastPathComponent().path))
        // Clear: the recordings and what they taught go; the estimate's setup learns nothing from them any more.
        let cleared = expectation(description: "clear")
        XCTAssertTrue(charges.clear(profile: scooter.id.uuidString) { cleared.fulfill() })
        wait(for: [cleared], timeout: 60)
        settle(500)
        XCTAssertEqual(charges.statusText, L.chargeCleared)
        XCTAssertEqual(history()?.count, 0)
        XCTAssertEqual(charges.snapshot?.sessions, 0)
        XCTAssertNil(charges.snapshot?.curve(scooter.id.uuidString, .stock))
        XCTAssertNil(model.connection?.chargeEstimator?.setup.stockCurve)
    }

    /// Two hundred saved recordings: the list reads summaries (points only for the newest ten) on the controller's queue,
    /// never the main thread, and a Clear started while it loads leaves a consistent, empty History.
    func testLargeHistoryLoadsOffTheMainThreadAndClearMidLoadIsSafe() throws {
        let profile = scooter.id.uuidString
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<200 {
            let start = wallBase + Int64(i) * 86_400_000
            var text = "charge-v2,\(profile),STOCK,\(start),\(1_000 + i)\n"
            for k in 0..<30 {
                text += "s,\(start + Int64(k) * 10_000),\(1_000 + i + k * 10_000),\(Double(40 + k)),50.0,-2.0,-100.0,23.0,0,,,,,,,0\n"
            }
            text += "end,COMPLETE\n"
            let file = folder.appendingPathComponent(String(format: "00000000-0000-4000-8000-%012d.csv", 1_000 + i))
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(start) / 1000)], ofItemAtPath: file.path)
        }
        var mainThread = true
        let read = expectation(description: "read")
        charges.loadHistory(profile: profile, full: 10) { list in
            XCTAssertEqual(list?.count, 200)
            XCTAssertEqual(list?.filter { !$0.light }.count, 10, "points only for the newest ten")
            read.fulfill()
        }
        // The read is on the queue: this thread returned at once.
        mainThread = false
        XCTAssertFalse(mainThread)
        wait(for: [read], timeout: 30)
        // Clear while a load runs.
        let second = expectation(description: "second load")
        charges.loadHistory(profile: profile, full: 10) { _ in second.fulfill() }
        let cleared = expectation(description: "clear")
        XCTAssertTrue(charges.clear(profile: profile) { cleared.fulfill() })
        wait(for: [second, cleared], timeout: 30)
        XCTAssertEqual(history()?.count, 0)
        XCTAssertEqual(charges.snapshot?.sessions, 0)
    }

    // MARK: learning

    /// Three stock charges written as Android writes them (the parity exporter's learned folder's shape).
    private func seedLearned() throws {
        let profile = scooter.id.uuidString
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for r in 0..<3 {
            let wall = wallBase + Int64(r) * 100_000_000, mono = 1_000_000 + Int64(r) * 100_000_000
            var text = "charge-v2,\(profile),STOCK,\(wall),\(mono)\n"
            var t: Int64 = 0
            for p in (r == 1 ? 55 : 30)..<100 {
                let minutes = p < 85 ? 1.6 + Double(r) * 0.05 : 1.6 + Double(p - 85) * 0.32
                let span = Int64((minutes * 60_000).rounded())
                var k: Int64 = 0
                while k < span {
                    let amps = p < 85 ? 1.98 : 1.98 * max(0.15, 1 - Double(p - 85) * 0.06)
                    let volts = ((46 + Double(p) * 0.075) * 100).rounded() / 100
                    let parts = ["s", String(wall + t), String(mono + t), ChargeJava.double(Double(p)), ChargeJava.double(volts),
                                 ChargeJava.double(-amps), ChargeJava.double(volts * -amps), "23.0", "0", "", "", "", "", "", "", "0"]
                    text += parts.joined(separator: ",") + "\n"
                    k += 10_000; t += 10_000
                }
            }
            text += "end,COMPLETE\n"
            let file = folder.appendingPathComponent(String(format: "00000000-0000-4000-8000-%012d.csv", 500 + r))
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(wall + t) / 1000)], ofItemAtPath: file.path)
        }
    }

    /// What the saved charges teach goes into the live estimate's setup (this scooter's curve, its usable capacity), and
    /// Clear takes it out again.
    func testLearnedCurveFeedsTheEstimateAndClearUnlearnsIt() throws {
        try seedLearned()
        // The snapshot made at open may still be on its way: read again once it has landed, and wait for this one.
        let deadline = Date().addingTimeInterval(60)
        while charges.loading && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        charges.reloadForRenders()
        while (charges.loading || charges.snapshot?.sessions != 3) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let profile = scooter.id.uuidString
        let learned = try XCTUnwrap(charges.snapshot?.curve(profile, .stock), "three stock charges teach a curve")
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        let c = try connect()
        let setup = try XCTUnwrap(c.chargeEstimator?.setup)
        XCTAssertEqual(setup.stockCurve?.qualifiedSessions, learned.qualifiedSessions)
        XCTAssertEqual(setup.stockCurve?.profile, profile)
        XCTAssertEqual(setup.usable?.profile, charges.snapshot?.usableCapacity[profile]?.profile)
        XCTAssertEqual(charges.learnedSummaries(profile)?.count, 1, "What Volt has learned shows the stock curve")
        let cleared = expectation(description: "clear")
        XCTAssertTrue(charges.clear(profile: profile) { cleared.fulfill() })
        wait(for: [cleared], timeout: 60)
        settle(1_000)
        XCTAssertNil(c.chargeEstimator?.setup.stockCurve, "cleared charges teach nothing")
        XCTAssertNil(c.chargeEstimator?.setup.usable)
        XCTAssertEqual(charges.learnedSummaries(profile)?.count, 0)
    }

    // MARK: a ride and a charge recording (ScooterService.startRide, AutoStartPolicy)

    private func openRides() {
        model.rides.open()
        // The rides folder opens on its own queue: wait in real time, not the scripted clock's.
        let deadline = Date().addingTimeInterval(60)
        while !model.rides.storageReady && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(model.rides.storageReady)
    }

    func testManualChargeRecordingRefusesARideByHand() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        openRides()
        XCTAssertTrue(charges.start(charger: .stock))
        XCTAssertEqual(model.rides.start(), .notStarted)
        XCTAssertEqual(model.rides.message?.text, L.rideChargeRecording)
        XCTAssertFalse(model.rides.recording)
        XCTAssertTrue(charges.recording, "the charge keeps recording")
        XCTAssertTrue(charges.holds.isEmpty)
    }

    func testRideByHandEndsAnAutomaticChargeRecordingAndHoldsIt() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        charges.autoEnabled = true
        try connect()
        openRides()
        settle(3_000)
        XCTAssertEqual(charges.active?.automatic, true)
        XCTAssertEqual(model.rides.start(), .started)
        XCTAssertTrue(model.rides.recording)
        XCTAssertFalse(charges.recording, "the automatic recording ended as a Stop")
        XCTAssertEqual(charges.holds, [scooter.id.uuidString], "and holds this scooter, as a Stop does")
        settle(10_000)
        XCTAssertFalse(charges.recording, "no automatic start while held and riding")
        model.rides.stop()
    }

    /// #866 r1: an automatic charge recording would end for a ride by hand, but the last ride's phone files are still
    /// being written: the start waits in the finishing words, and the charge keeps recording.
    func testARideByHandDuringAPhoneSaveKeepsTheAutomaticChargeAndSaysWhy() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        charges.autoEnabled = true
        try connect()
        openRides()
        settle(3_000)
        XCTAssertEqual(charges.active?.automatic, true)
        model.phone.rideStarted("charge-save-1", visible: true)
        let gate = DispatchSemaphore(value: 0)
        model.phone.queue.async { gate.wait() }
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        XCTAssertEqual(model.rides.start(), .notStarted)
        XCTAssertEqual(model.rides.message?.text, L.rideFinishing)
        XCTAssertTrue(charges.recording, "the automatic recording goes on")
        XCTAssertTrue(charges.holds.isEmpty)
        gate.signal()
        let end = Date().addingTimeInterval(10)
        while model.phone.isSaving && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    func testAutoRecordRidesWaitsWhileAChargeRecords() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        settings.set(true, forKey: PrefsRegistry.App.autoRecordRides.name)
        try connect()
        openRides()
        XCTAssertTrue(charges.start(charger: .stock))
        transport.speedRaw = 150
        settle(10_000)
        XCTAssertFalse(model.rides.recording, "no automatic ride while a charge records")
    }

    /// #730 r2 F04: an automatic ride start queued before a charge recording began re-reads it where the start is made.
    func testAQueuedRideStartSeesAChargeRecordingThatBeganSince() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        openRides()
        XCTAssertFalse(model.rides.queuedStartSeesChargeRecording)
        XCTAssertTrue(charges.start(charger: .stock))
        XCTAssertTrue(model.rides.queuedStartSeesChargeRecording, "told at once, not at the next look")
        charges.stop()
        settle(1_000)
        XCTAssertFalse(model.rides.queuedStartSeesChargeRecording)
    }

    // MARK: Home's estimate tips (EstimateTips; ScooterService.chargeRecordingsSaved, chargerTipFiles, fileChargeRecordingAs)

    /// No recording saved: Improve this estimate, after Keep the scooter on's suggestion and only while nothing records;
    /// Hide this tip keeps it away for good.
    func testTheRecordTipShowsUntilARecordingIsSavedOrItIsHidden() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        let tips = model.estimateTips
        XCTAssertEqual(tips.recordingsSaved(), false, "an empty folder: the snapshot answers")
        XCTAssertEqual(tips.tip(keepOn: false), .noRecordings)
        XCTAssertEqual(tips.tip(keepOn: true), .keepOn, "Keep the scooter on's suggestion comes first")
        XCTAssertFalse(tips.chargerShows(), "no learned curve: no far-off run")
        XCTAssertNil(tips.chargerFamily())
        XCTAssertTrue(charges.start(charger: .stock))
        XCTAssertNil(tips.tip(keepOn: false), "nothing while a charge records")
        charges.stop()
        settle(1_000)
        tips.hide(.noRecordings)
        XCTAssertEqual(settings.object(forKey: ChargeEstimateTip.Tip.noRecordings.hiddenKey) as? Bool, true)
        XCTAssertNil(tips.tip(keepOn: false), "hidden for good")
        XCTAssertEqual(tips.tip(keepOn: true), .keepOn, "the suggestion isn't the hidden tip")
    }

    /// The charger tip's Save this recording (#577 F03): only the automatic recording it offered, and only while its charger
    /// is still a guess; filed as the owner's choice. Never starts one.
    func testTheChargerTipFilesOnlyTheGuessItOffered() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        charges.autoEnabled = true
        model.connect(scooter.id)
        // The first look, before the charger is detected: no setting and nothing recorded, so a guess.
        for _ in 0..<40 where !charges.recording { settle(250, step: 250) }
        let c = try XCTUnwrap(model.connection)
        let profile = c.scooterID?.uuidString
        XCTAssertFalse(charges.fileAs(.highSpeed, profile: nil), "another scooter's or none")
        let first = try XCTUnwrap(charges.active)
        XCTAssertTrue(first.automatic)
        XCTAssertEqual(first.labelSource, .guess, "no setting and nothing recorded: a guess (ChargeAutoRecordPolicy)")
        let other: ChargeSessionStore.Charger = first.charger == .stock ? .highSpeed : .stock
        XCTAssertFalse(charges.fileAs(other, profile: profile, offered: first.startedMono + 1), "not the recording it offered")
        XCTAssertEqual(charges.active?.labelSource, .guess)
        XCTAssertTrue(charges.fileAs(other, profile: profile, offered: first.startedMono))
        XCTAssertEqual(charges.active?.charger, other)
        XCTAssertEqual(charges.active?.labelSource, .chosen)
        XCTAssertFalse(charges.fileAs(first.charger, profile: profile), "the owner's label now: not filed again")
        XCTAssertEqual(charges.active?.charger, other)
    }

    /// Off the simulation the test flags never show the charger tip; on it, they stand in for the far-off run.
    func testTheChargerTipsTestFlagsOnlyActOnTheSimulation() throws {
        charge = SimulationScene.Charge(startPercent: 60, limit: 100)
        try connect()
        let tips = model.estimateTips
        tips.chargerForTest = .highSpeed
        tips.filesForTest = true
        XCTAssertFalse(tips.chargerShows())
        XCTAssertNil(tips.chargerFamily())
        XCTAssertFalse(tips.chargerFiles())
        tips.chargerForTest = nil
        tips.filesForTest = false
    }
}
