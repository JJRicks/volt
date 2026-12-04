// The read-only compatibility check in a real Session (BleController.startDiscovery and its tick), against the simulated
// scooter and against replayed reply patterns of other models: only the nine known reads go out, nothing is written,
// every other change waits while the owner's lock stops the check, a lost link interrupts it, and the finished check's
// report carries no serial or key.
import XCTest
@testable import VoltKit

final class SessionDiscoveryTests: XCTestCase {
    final class Recorder: SessionDelegate {
        var discoveryChanges = 0
        func sessionStateChanged(_ session: Session) {}
        func sessionDiscoveryChanged(_ session: Session) { discoveryChanges += 1 }
    }
    private var recorder = Recorder()

    private func open(advertisedPid: String? = "2538", serial: String = SimulatedScooter.defaultSerial,
                      configure: (SimulatedScooter) -> Void = { _ in }) -> (Session, SimulatedScooter, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: serial, scheduler: clock)
        configure(scooter)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: advertisedPid, link: scooter, scheduler: clock)
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        return (session, scooter, clock)
    }
    private func outcome(_ s: Session, _ cmd: Int) -> DiscoveryCoordinator.Outcome? { s.discovery?.reads.first { $0.cmd == cmd }?.outcome }
    private func random() -> (Int) -> Int { var r = JavaRandom(1); return { r.nextInt($0) } }

    func testTheCheckSendsOnlyKnownReadsAndItsReportKeepsNothingPrivate() throws {
        let (session, scooter, clock) = open()
        let before = scooter.written.count
        XCTAssertEqual(session.startDiscovery(), .started)
        XCTAssertTrue(session.discovering)
        XCTAssertEqual(session.startDiscovery(), .alreadyRunning)
        XCTAssertNil(session.compatibilityReport(appVersion: "2.0.7", simulated: false, random: random()), "no report while it runs")
        clock.advance(40_000)
        XCTAssertFalse(session.discovering)
        XCTAssertFalse(session.discovery!.interrupted)
        // The simulated scooter answers serial, status, firmware, battery and battery signs; the rest stay silent.
        for cmd in [0x74, 0x70, 0x73, 0x72, 0x79] { XCTAssertEqual(outcome(session, cmd), .READ_SUPPORTED, String(cmd, radix: 16)) }
        for cmd in [0x76, 0x7b] { XCTAssertEqual(outcome(session, cmd), .NO_RESPONSE, String(cmd, radix: 16)) }
        // Only reads, never a write or a PIN read, during the whole check.
        for frame in scooter.written.dropFirst(before) {
            guard case .read(let command) = frame.kind else { return XCTFail("not a read: \(frame)") }
            XCTAssertTrue(DiscoveryCoordinator.ORDER.contains(Int(command.rawValue)))
        }
        XCTAssertTrue(scooter.changes.isEmpty)
        XCTAssertGreaterThan(recorder.discoveryChanges, 3)
        let report = try XCTUnwrap(session.compatibilityReport(appVersion: "2.0.7", simulated: false, random: random()))
        let json = report.json(), summary = report.summary()
        XCTAssertTrue(json.contains("\"auth\": \"aes_extended\"") && json.contains("\"layer\": \"ut5_max\"") && json.contains("\"status_length\": 43"), json)
        XCTAssertTrue(json.contains("\"decisions\": [") && json.contains("\"tests\": []"))
        for secret in ["N2538000US0000001", "0000001", testOwner] {
            XCTAssertFalse(json.contains(secret) || summary.contains(secret), secret)
        }
        // A report from Volt's simulated scooter says so.
        XCTAssertTrue(try XCTUnwrap(session.compatibilityReport(appVersion: "2.0.7", simulated: true, random: random())).json().contains("\"simulated\": true"))
    }

    func testOtherChangesWaitAndTheOwnersLockStopsTheCheck() throws {
        let (session, scooter, clock) = open()
        XCTAssertEqual(session.startDiscovery(), .started)
        clock.advance(500)
        guard case .refused(let reason, _) = session.change("headlight", to: 1) else { return XCTFail("a setting goes out during the check") }
        XCTAssertEqual(reason, .discoveryActive)
        XCTAssertEqual(session.decision("headlight").reason, .discoveryActive)
        XCTAssertNotEqual(session.decision("lock").reason, .discoveryActive, "the lock stays available")
        // Unlocking (the simulated scooter is locked) stops the check first.
        guard case .sent = session.change("lock", to: 0) else { return XCTFail("the lock is refused during the check") }
        XCTAssertFalse(session.discovering)
        XCTAssertTrue(session.discovery!.interrupted)
        XCTAssertTrue(session.discovery!.reads.contains { $0.outcome == .INTERRUPTED })
        clock.advance(2_000)
        XCTAssertEqual(scooter.changes.count, 1)
        // The interrupted check still makes a report, with its interrupted reads.
        XCTAssertTrue(try XCTUnwrap(session.compatibilityReport(appVersion: "2.0.7", simulated: false, random: random())).json().contains("\"outcome\": \"interrupted\""))
    }

    func testALostLinkInterruptsTheCheckAndAStartNeedsAnIdleReadySession() {
        let (session, scooter, clock) = open()
        guard case .sent = session.change("lock", to: 0) else { return XCTFail("unlock") }
        XCTAssertEqual(session.startDiscovery(), .changePending, "a change in flight")
        clock.advance(2_000)
        XCTAssertEqual(session.startDiscovery(), .started)
        clock.advance(1_000)
        session.linkLost()
        XCTAssertFalse(session.discovering)
        XCTAssertTrue(session.discovery!.interrupted)
        let sentAfter = scooter.written.count
        clock.advance(30_000)
        XCTAssertEqual(scooter.written.count, sentAfter, "nothing more goes out")
        XCTAssertEqual(session.startDiscovery(), .notReady)
    }

    /// Identify model is refused while a check runs (BleController.identifyModel's "Stop the check first"), after a
    /// recording and a change in flight, as Android orders them.
    func testIdentifyModelWaitsForTheCheck() {
        XCTAssertEqual(IdentifyModel.refusal(simulating: false, recording: false, changing: false, checking: true, configured: true, known: true), .checking)
        XCTAssertEqual(IdentifyModel.refusal(simulating: false, recording: false, changing: true, checking: true, configured: true, known: true), .changeInProgress)
        XCTAssertEqual(IdentifyModel.refusal(simulating: false, recording: true, changing: false, checking: true, configured: true, known: true), .recording)
        XCTAssertNil(IdentifyModel.refusal(simulating: false, recording: false, changing: false, checking: false, configured: true, known: true))
        XCTAssertEqual(IdentifyModel.Refusal.checking.words, TextCatalog.string("ble_stop_check_first"))
    }

    /// A replay of another model's answers (an N65i-like scooter): a ten-byte settings read, a rejected fault history,
    /// an empty ride history and a riding report while the check runs.
    func testAReplayedOemScooter() throws {
        // A synthetic serial of that family (2213), so the replies are judged as that model's.
        let (session, scooter, clock) = open(advertisedPid: "22131", serial: "N2213000US0000001") { s in
            var status = [UInt8](repeating: 0, count: 11); status[3] = 1
            s.replies[.vehicle] = status
            s.replies[.faults] = [3]
            s.replies[.history] = [0]
            s.replies[.drive] = [0, 1, 2, 3, 4]
        }
        XCTAssertEqual(session.startDiscovery(), .started)
        clock.advance(1_000)
        scooter.push(0x91, [0, 0, 2, 0])
        clock.advance(40_000)
        XCTAssertEqual(outcome(session, 0x70), .READ_SUPPORTED, "ten bytes are enough off the UT5 MAX")
        XCTAssertEqual(outcome(session, 0x7b), .REJECTED)
        XCTAssertEqual(outcome(session, 0x76), .EMPTY_REPLY)
        XCTAssertEqual(outcome(session, 0x71), .READ_SUPPORTED)
        XCTAssertEqual(session.discovery!.passive.first { $0.cmd == 0x91 }?.outcome, .READ_SUPPORTED)
        let report = try XCTUnwrap(session.compatibilityReport(appVersion: "2.0.7", simulated: false, random: random()))
        XCTAssertTrue(report.json().contains("\"pid\": \"22131\"") && report.json().contains("\"format\": \"v0\""), report.json())
        XCTAssertTrue(report.summary().contains("0x7B optional: Rejected, code 3"))
        XCTAssertTrue(report.summary().contains("0x76 optional: Replied with no data (not proof of support)"))
        XCTAssertEqual(ReportInvite.model(session.descriptor), "", "the N65i already has a report")
    }
}
