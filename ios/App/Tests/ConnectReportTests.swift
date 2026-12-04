// Couldn't connect (PHASE50 part 2; MainActivity.maybeOfferConnectionReport over ConnectionReport): the offer after two
// failed first connections once the connection ended, its per-scooter answers, and the email's redaction. Synthetic
// fixtures only: the simulated scooter's test identity, a made-up name, address and peripheral.

import XCTest
import VoltKit
@testable import Volt

@MainActor
final class ConnectReportTests: XCTestCase {
    private let suite = "volt-connect-report-tests"
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var mode = ReachTransport.Mode.connectFails
    private let address = "02:00:00:00:00:52"
    private let scooterName = "Blue Commuter"

    override func setUpWithError() throws {
        settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock,
                         ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true))
        model.makeTransport = { [unowned self] id, scheduler in
            let saved = self.model.saved.first { $0.id == id }
            return ReachTransport(scheduler: scheduler, mode: self.mode,
                                  candidate: ScooterCandidate(peripheralID: saved?.peripheralID ?? UUID(), hardwareAddress: HardwareAddress(text: self.address)))
        }
        AppModel.connectOffered.removeAll()
    }

    override func tearDownWithError() throws {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        AppModel.connectOffered.removeAll()
    }

    /// A saved scooter that has never connected (no serial read yet) and has the simulation's test key.
    private func scooter(serial: String? = nil) -> SavedScooter {
        let s = SavedScooter(name: scooterName, peripheralID: UUID(), hardwareAddress: address, advertisedPid: SimulationScene.advertisedPid, serial: serial)
        model.store.put(s)
        try? model.keys.save(SimulationScene.ownerKey, for: s.id)
        return s
    }

    private func settle(_ ms: Int64, step: Int64 = 100) {
        var left = ms
        while left > 0 {
            clock.advance(step); left -= step
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
    }

    private var now: Int64 { 1_800_000_000_000 }

    /// Attempts `ms` of failing connects, then the rider stops trying (Android's DISCONNECTED).
    private func fail(_ s: SavedScooter, for ms: Int64) {
        model.connect(s.id)
        settle(ms)
        model.disconnect()
        settle(200)
    }

    /// Two failed first connections, then the connection ended: offered. Never while Volt is still trying.
    func testTwoFailedFirstConnectionsOfferTheReport() {
        let s = scooter()
        model.connect(s.id)
        settle(700)
        XCTAssertGreaterThanOrEqual(ConnectionReport.failedAttempts(model.connectJournal.records(s.id.uuidString)), 2)
        XCTAssertNil(model.connectReportScooter(nowMs: now), "still trying: not yet (Android offers only once DISCONNECTED)")
        model.disconnect()
        settle(200)
        XCTAssertEqual(model.connectReportScooter(nowMs: now)?.id, s.id)
        AppModel.connectOffered.insert(s.id.uuidString)
        XCTAssertNil(model.connectReportScooter(nowMs: now), "once per app session")
    }

    /// One failure is often just range or power: no offer.
    func testOneFailureIsNotEnough() {
        let s = scooter()
        fail(s, for: 400)
        XCTAssertEqual(ConnectionReport.failedAttempts(model.connectJournal.records(s.id.uuidString)), 1)
        XCTAssertNil(model.connectReportScooter(nowMs: now))
    }

    /// A scooter Volt reached before (Profile.lastConnected) is never offered, however often it fails now; nor is one
    /// that connected in this session (the journal stops at AUTHENTICATED_READY).
    func testNotAfterASuccess() {
        let known = scooter(serial: SimulationScene.serial)
        AppBackupStorage.markConnected(defaults: settings, known.id, nowMs: now - 86_400_000)
        fail(known, for: 2_000)
        XCTAssertNil(model.connectReportScooter(nowMs: now), "it connected before")

        var records = model.connectJournal.records(known.id.uuidString)
        records.append(ConnectionEventLog.Record(wallMs: now, elapsedMs: 10_000_000, reason: .AUTHENTICATED_READY, statusCode: 0, visible: true,
                                                 recording: false, phase: .READY, statusAgeMs: -1, frameAgeMs: -1)!)
        XCTAssertFalse(ConnectionReport.due(neverConnected: true, records, stored: nil, nowMs: now), "a success resets the count")

        let fresh = scooter()
        mode = .answer
        model.connect(fresh.id)
        settle(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        XCTAssertGreaterThan(AppBackupStorage.profileLastConnected(defaults: settings, fresh.id), 0, "reaching it records lastConnected")
        XCTAssertNil(model.connectReportScooter(nowMs: now), "connected: no offer")
    }

    /// #809 r1 F07: "never connected" is Profile.lastConnected == 0, as Android's: a serial restored from an owner file
    /// for a scooter this phone never reached doesn't hide the report.
    func testARestoredSerialDoesNotHideTheReport() {
        let restored = scooter(serial: SimulationScene.serial)
        fail(restored, for: 700)
        XCTAssertEqual(model.connectReportScooter(nowMs: now)?.id, restored.id)
    }

    /// #809 r1 F06 (P2): a scooter that links but never answers the owner check, the case the report is for: each
    /// silent owner check ends as Android's 18 s connect timer ends it (CONNECT_TIMEOUT), so two make the report due. Its email carries
    /// the link's MTU and those failures.
    func testTwoUnansweredOwnerChecksOfferTheReport() throws {
        let s = scooter()
        mode = .silentOwnerCheck
        model.connect(s.id)
        settle(Int64(ScooterConnection.ownerCheckDeadlineMs) * 2 + 2_000)
        let reasons = model.connectJournal.records(s.id.uuidString).map(\.reason)
        XCTAssertGreaterThanOrEqual(reasons.filter { $0 == .CONNECT_TIMEOUT }.count, 2, "\(reasons)")
        model.disconnect()
        settle(200)
        XCTAssertEqual(model.connectReportScooter(nowMs: now)?.id, s.id)
        let body = model.connectReportDraft(s.id, choice: .unsure).body
        XCTAssertTrue(body.contains("CONNECT_TIMEOUT"), body)
        XCTAssertTrue(body.contains("\"mtu\": 185") || body.contains("\"mtu\":185"), body)
        XCTAssertTrue(body.contains("Bluetooth MTU 185"), "the link's MTU line (BleController's)")
    }

    /// #809 r2: the report keeps the MTU of the last link that came up for the scooter across Try again's fresh
    /// connection, whose attempts never linked.
    func testTheMtuSurvivesAFreshConnection() throws {
        let s = scooter()
        mode = .silentOwnerCheck
        model.connect(s.id)
        settle(1_000)
        XCTAssertEqual(model.connectJournal.linkMtu(s.id.uuidString), 185)
        mode = .connectFails
        model.connect(s.id, fresh: true)
        settle(700)
        let body = model.connectReportDraft(s.id, choice: .unsure).body
        XCTAssertTrue(body.contains("\"mtu\": 185") || body.contains("\"mtu\":185"), body)
    }

    /// #809 r1 F10: the session's sends and receives reach the report as Android's lines (through the SAFE filter),
    /// never the owner check's commands.
    func testTheSessionsSendsAndReceivesReachTheReport() throws {
        let s = scooter()
        mode = .answer
        model.connect(s.id)
        settle(4_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        let activity = model.connectJournal.activity(s.id.uuidString)
        let sends = activity.filter { $0.dropFirst(10).hasPrefix("Send 0x") }
        let receives = activity.filter { $0.dropFirst(10).hasPrefix("Receive 0x") }
        XCTAssertFalse(sends.isEmpty, "\(activity)")
        XCTAssertFalse(receives.isEmpty, "\(activity)")
        XCTAssertTrue(sends.allSatisfy(ConnectionReport.safe), "\(sends)")
        XCTAssertTrue(receives.allSatisfy(ConnectionReport.safe), "\(receives)")
        XCTAssertTrue(activity.contains { $0.hasSuffix("Send 0x70 (7 bytes)") }, "the status read")
        for owner in ["0x30", "0x31"] { XCTAssertFalse(activity.contains { $0.contains(owner) }, "the owner check never: \(owner)") }
        let body = model.connectReportDraft(s.id, choice: .unsure).body
        XCTAssertTrue(body.contains("Send 0x70 (7 bytes)"), body)
    }

    /// Never and sent persist per scooter; Not now waits three days; another scooter is asked on its own.
    func testAnswersPersistPerScooter() {
        let a = scooter(), b = scooter()
        model.answerConnectReport(a.id, "never")
        fail(a, for: 700)
        XCTAssertNil(model.connectReportScooter(nowMs: now), "never")
        XCTAssertEqual(settings.string(forKey: "connect_report_" + a.id.uuidString), "never")
        fail(b, for: 700)
        XCTAssertEqual(model.connectReportScooter(nowMs: now)?.id, b.id, "A's answer is A's alone")
        model.answerConnectReport(b.id, "sent")
        XCTAssertNil(model.connectReportScooter(nowMs: now), "sent")
        model.answerConnectReport(b.id, ReportInvite.later(now))
        XCTAssertNil(model.connectReportScooter(nowMs: now + ReportInvite.LATER_MS - 1), "Not now: within three days")
        XCTAssertEqual(model.connectReportScooter(nowMs: now + ReportInvite.LATER_MS)?.id, b.id, "and asked again after")
        // Sending stores "sent" (Mail's sent result runs the draft's `sent`).
        model.answerConnectReport(b.id, ReportInvite.later(now))
        model.connectReportDraft(b.id, choice: .unsure).sent?()
        XCTAssertEqual(settings.string(forKey: ConnectionReport.PREFIX + b.id.uuidString), "sent")
    }

    /// The simulation is never offered (its connection logs no events).
    func testTheSimulationIsNeverOffered() {
        let c = model.startSimulation()
        settle(3_000)
        c.close()
        settle(500)
        XCTAssertNil(model.connectReportScooter(nowMs: now))
    }

    /// The email: this session's attempts and only the safe activity lines; no key, name, address, peripheral, scooter id
    /// or serial; the owner's model answer first; nothing attached.
    func testTheEmailIsRedacted() throws {
        let s = scooter()
        model.connect(s.id)
        settle(700)
        let c = try XCTUnwrap(model.connection)
        c.noteEvent("Connecting to " + scooterName)            // a notice naming the scooter: never shared
        c.noteEvent("Bluetooth MTU 185")                // a protocol step: shared
        c.noteEvent("Owner key " + SimulationScene.ownerKey) // never shared (and never logged by Volt)
        model.disconnect()
        settle(200)
        let choice = try XCTUnwrap(ScooterModels.Choice.listed(ScooterModels.series[0].models[0]))
        let draft = model.connectReportDraft(s.id, choice: choice)
        XCTAssertNil(draft.file, "nothing attached")
        XCTAssertEqual(draft.subject, ConnectionReport.subject(SimulationScene.advertisedPid))
        XCTAssertTrue(draft.body.hasPrefix("Scooter model, from the owner: " + choice.name), draft.body)
        XCTAssertTrue(draft.body.contains("\"reason\": \"CONNECT_FAILED\"") || draft.body.contains("\"reason\":\"CONNECT_FAILED\""), draft.body)
        XCTAssertTrue(draft.body.contains("Bluetooth MTU 185"))
        // #809 r1 F08: CoreBluetooth's code goes with the failure (status_code); no link came up, so the MTU is 23.
        XCTAssertTrue(draft.body.contains("\"status_code\": \(ReachTransport.failCode)") || draft.body.contains("\"status_code\":\(ReachTransport.failCode)"), draft.body)
        XCTAssertTrue(draft.body.contains("\"mtu\": 23") || draft.body.contains("\"mtu\":23"), draft.body)
        for secret in [SimulationScene.ownerKey, scooterName, address, address.replacingOccurrences(of: ":", with: ""), s.id.uuidString,
                       s.id.uuidString.lowercased(), s.peripheralID!.uuidString, SimulationScene.serial] {
            XCTAssertFalse(draft.body.contains(secret), "\(secret) in the email")
            XCTAssertFalse(draft.subject.contains(secret))
        }
    }
}
