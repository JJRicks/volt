// The Security page's writes end to end on the connection double (SimulatedScooter, scripted clock): the bytes the
// scooter receives equal Java's for the same inputs (ios/Parity/security-v1.json "frames"), each refusal BleController
// makes is made with its words, a PIN change is confirmed only by its own read, and Release ends only as Java's does.
// No radio, synthetic keys and PINs only.
import XCTest
@testable import VoltKit

final class SecuritySessionTests: XCTestCase {
    final class Recorder: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        var notices: [String] = []
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { outcomes.append(outcome) }
        func sessionNotice(_ session: Session, _ text: String) { notices.append(text) }
    }

    /// Java's bytes for a frame case of security-v1.json.
    private static let java: [String: [UInt8]] = {
        let json: [String: Any] = try! Parity.load("security-v1.json")
        var out: [String: [UInt8]] = [:]
        for item in json["frames"] as! [[String: Any]] {
            if let hex = item["bytes"] as? String { out[item["name"] as! String] = Hex.bytes(hex)! }
        }
        return out
    }()

    private func t(_ key: String) -> String { TextCatalog.string(key) }

    private func open(role: OwnerRole = .owner, serial: String = "N2538000US1234567", pid: String? = "2538",
                      pin: [UInt8]? = [0, 0, 0xff, 0xff, 0xff, 0xff]) -> (Session, SimulatedScooter, Recorder, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: serial, scheduler: clock)
        scooter.pinReply = pin
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, role: role, advertisedPid: pid, link: scooter, scheduler: clock)
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        return (session, scooter, recorder, clock)
    }

    private func parked(_ scooter: SimulatedScooter, _ clock: ManualScheduler) {
        scooter.push(0x92, [0, 0, 0, 0, 0])
        clock.advance(100)
    }

    /// The written security frames, as they reached the link.
    private func securityFrames(_ scooter: SimulatedScooter) -> [[UInt8]] {
        scooter.written.compactMap { f -> [UInt8]? in
            switch f.kind {
            case .pinRead: return f.bytes
            case .change(let c) where c.security: return f.bytes
            default: return nil
            }
        }
    }

    /// Every frame at the link is a read, the owner check, its reply, a PIN read, or an admitted change.
    private func assertOnlyAdmitted(_ scooter: SimulatedScooter) {
        for frame in scooter.written {
            switch frame.kind {
            case .read, .ownerCheck, .challengeReply: continue
            case .pinRead: XCTAssertEqual(frame.bytes, SecuritySessionTests.java["readPin true"])
            case .change(let change): XCTAssertEqual(frame.bytes, change.bytes)
            }
        }
    }

    // MARK: reading the PIN

    func testReadPinSendsJavasFrameAndKeepsOnlyTheState() {
        let (session, scooter, recorder, clock) = open(pin: [0, 1, 4, 8, 2, 1])
        XCTAssertNil(session.pinState)
        XCTAssertEqual(session.readPin(), .reading)
        XCTAssertEqual(session.readPin(), .nothing, "a read already out: nothing more")
        clock.advance(200)
        XCTAssertEqual(securityFrames(scooter), [SecuritySessionTests.java["readPin true"]!])
        XCTAssertEqual(session.pinState, PinRules.PinState(status: 0, enabled: true, configured: true))
        XCTAssertTrue(session.pinFresh)
        XCTAssertFalse(String(describing: session.pinState!).contains("4821"))
        clock.advance(Session.pinFreshMs)
        XCTAssertFalse(session.pinFresh, "fresh for ten seconds")
        XCTAssertTrue(recorder.notices.isEmpty)
        // A shared rider never reads the PIN: Android's words.
        let shared = open(role: .sharedUser)
        XCTAssertEqual(shared.0.readPin(), .notice(t("ble_pin_connect_owner")))
        XCTAssertEqual(shared.1.pinReads, 0)
        assertOnlyAdmitted(scooter)
    }

    func testAPinReadWithNoAnswerSaysSoAfterFourAndAHalfSeconds() {
        let (session, scooter, recorder, clock) = open(pin: nil)
        XCTAssertEqual(session.readPin(), .reading)
        clock.advance(Session.pinReadTimeoutMs - 100)
        XCTAssertTrue(session.pinReadPending)
        XCTAssertTrue(recorder.notices.isEmpty)
        clock.advance(200)
        XCTAssertFalse(session.pinReadPending)
        XCTAssertEqual(recorder.notices, [t("ble_pin_status_missing")])
        XCTAssertEqual(scooter.pinReads, 1)
    }

    func testARefusedPinReadIsKeptAsRejectedAndAMisshapenOneSaysUnavailable() {
        let (session, _, recorder, clock) = open(pin: [7])
        session.readPin(); clock.advance(200)
        XCTAssertEqual(session.pinState, PinRules.PinState(status: 7, enabled: nil, configured: false))
        let odd = open(pin: [0, 2, 1, 2, 3, 4])
        odd.0.readPin(); odd.3.advance(200)
        XCTAssertNil(odd.0.pinState)
        XCTAssertEqual(odd.2.notices, [t("ble_pin_state_unavailable")])
        XCTAssertTrue(recorder.notices.isEmpty)
    }

    // MARK: setting the PIN

    func testSetPinSendsJavasBytesAndIsConfirmedOnlyByItsOwnRead() {
        let (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        guard case .sent(let frame) = session.setPin("4821") else { return XCTFail("set refused") }
        XCTAssertEqual(frame.bytes, SecuritySessionTests.java["setPin 4821 true"])
        XCTAssertEqual(frame.request.kind, .pinSet)
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)])
        XCTAssertEqual(recorder.notices, [t("ble_pin_confirmed")])
        // The ack, then the follow-up PIN read (0x7A) and status read, as followUpReads("pin") = [0x7A, 0x70].
        XCTAssertEqual(securityFrames(scooter), [SecuritySessionTests.java["setPin 4821 true"]!, SecuritySessionTests.java["readPin true"]!])
        XCTAssertEqual(session.pinState, PinRules.PinState(status: 0, enabled: true, configured: true))
        assertOnlyAdmitted(scooter)
    }

    func testASetPinWhoseReadShowsOtherDigitsIsNeverConfirmed() {
        let (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.appliesChanges = false
        scooter.pinReply = [0, 1, 1, 1, 1, 1]
        guard case .sent = session.setPin("4821") else { return XCTFail("set refused") }
        clock.advance(Session.changeTimeoutMs + 100)
        // #783: the scooter acknowledged it, so the command log says UNCONFIRMED (CommandLog.expired).
        XCTAssertEqual(recorder.outcomes, [.notConfirmed(feature: "pin", lastRead: nil, logged: .UNCONFIRMED)])
        XCTAssertEqual(session.state, .failed(.changeNotConfirmed))
        XCTAssertFalse(recorder.notices.contains(t("ble_pin_confirmed")))
    }

    func testEveryPinFrameEqualsJavas() {
        for digits in ["0000", "9999", "1234", "0001", "5050", "7319"] {
            let (session, scooter, _, clock) = open()
            parked(scooter, clock)
            guard case .sent(let frame) = session.setPin(digits) else { return XCTFail("set \(digits) refused") }
            XCTAssertEqual(frame.bytes, SecuritySessionTests.java["setPin \(digits) true"], digits)
            clock.advance(1_000)
        }
        for bad in ["123", "12345", "12a4", "\u{661}\u{662}\u{663}\u{664}", ""] {
            let (session, scooter, _, clock) = open()
            parked(scooter, clock)
            XCTAssertEqual(session.setPin(bad), .notice(t("controls_refusal_pin_digits")), bad)
            XCTAssertTrue(scooter.changes.isEmpty)
        }
    }

    func testPinRefusalsUseAndroidsWords() {
        // Before a motion report: the UT5 MAX waits for its speed report (CapabilityResolver.noMotionNotice).
        var (session, scooter, _, clock) = open()
        XCTAssertEqual(session.setPin("1234"), .notice(t("ble_waiting_speed_report")))
        // Riding.
        scooter.push(0x92, [0, 0, 1, 40, 0]); clock.advance(100)
        XCTAssertEqual(session.setPin("1234"), .notice(t("ble_stop_scooter_first")))
        XCTAssertEqual(session.enablePin(true), .notice(t("ble_stop_scooter_first")))
        // A read is still allowed while riding: it changes nothing.
        XCTAssertEqual(session.readPin(), .reading)
        // A shared rider: the UT5 MAX's owner words.
        (session, scooter, _, clock) = open(role: .sharedUser)
        parked(scooter, clock)
        XCTAssertEqual(session.setPin("1234"), .notice(t("ble_pin_owner_only")))
        // A change already waiting.
        (session, scooter, _, clock) = open()
        parked(scooter, clock)
        scooter.acknowledgesChanges = false
        guard case .sent = session.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertEqual(session.setPin("1234"), .notice(t("ble_wait_current_change")))
        XCTAssertTrue(scooter.changes.allSatisfy { !$0.security })
    }

    // MARK: PIN on and off

    func testEnablePinReadsFirstThenSendsJavasBytes() {
        let (session, scooter, recorder, clock) = open(pin: [0, 0, 1, 2, 3, 4])
        parked(scooter, clock)
        // One tap (#964): the stale read is refreshed first, and the change goes out after it by itself.
        XCTAssertEqual(session.enablePin(true), .held("pin"))
        clock.advance(1_000)
        XCTAssertEqual(scooter.changes.filter(\.security).map(\.bytes), [SecuritySessionTests.java["enablePin true true true"]!])
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "pin", value: 1)])
        parked(scooter, clock)
        guard case .sent(let off) = session.enablePin(false) else { return XCTFail("disable refused") }
        XCTAssertEqual(off.bytes, SecuritySessionTests.java["enablePin false true true"])
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes.last, .confirmed(feature: "pin", value: 0))
        assertOnlyAdmitted(scooter)
    }

    func testEnablePinNeedsAPinSetAndOffWaitsForProximity() {
        let (session, scooter, _, clock) = open(pin: [0, 0, 0xff, 0xff, 0xff, 0xff])
        parked(scooter, clock)
        session.readPin(); clock.advance(200); parked(scooter, clock)
        XCTAssertEqual(session.enablePin(true), .notice(t("controls_refusal_pin_not_configured")))
        // Proximity unlock on (status byte 13 bit 0): the PIN can't go off first.
        var status = scooter.replies[.vehicle]!
        status[14] = 1
        scooter.replies[.vehicle] = status
        clock.advance(2_100); parked(scooter, clock)
        XCTAssertEqual(session.proximityValue, 1)
        XCTAssertEqual(session.enablePin(false), .notice(t("ble_pin_proximity_first")))
        XCTAssertTrue(scooter.changes.isEmpty)
    }

    // MARK: proximity unlock

    func testProximityNeedsAFreshPinReadAndThePairing() {
        let (session, scooter, recorder, clock) = open(pin: [0, 1, 1, 2, 3, 4])
        parked(scooter, clock)
        // No fresh PIN read: it goes out first (BleController.set's pinReadFirst), the change waiting for it (#964).
        XCTAssertEqual(session.setProximity(1), .held("proximity_key"))
        clock.advance(200); parked(scooter, clock)
        // PIN on and fresh, but this phone isn't paired: the released change says so, and nothing went out.
        XCTAssertEqual(recorder.notices, [t("ble_needs_bond")])
        XCTAssertTrue(scooter.changes.isEmpty)
        XCTAssertEqual(session.setProximity(1), .notice(t("ble_needs_bond")))
        session.bonded = true
        guard case .sent(let frame) = session.setProximity(1) else { return XCTFail("proximity refused") }
        XCTAssertEqual(frame.bytes, SecuritySessionTests.java["setProximity true true true on"])
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes, [.confirmed(feature: "proximity_key", value: 1)])
        XCTAssertEqual(session.proximityValue, 1)
        // Off needs neither the pairing nor the PIN.
        session.bonded = false
        parked(scooter, clock)
        guard case .sent(let off) = session.setProximity(0) else { return XCTFail("proximity off refused") }
        XCTAssertEqual(off.bytes, SecuritySessionTests.java["setProximity false true false none"])
        clock.advance(1_000)
        XCTAssertEqual(recorder.outcomes.last, .confirmed(feature: "proximity_key", value: 0))
        parked(scooter, clock)
        XCTAssertEqual(session.setProximity(0), .notice(TextCatalog.string("ble_already_set", ScooterCommands.find("proximity_key").label)))
        assertOnlyAdmitted(scooter)
    }

    func testProximityWithThePinOffSaysSetThePinFirst() {
        let (session, scooter, _, clock) = open(pin: [0, 0, 1, 2, 3, 4])
        session.bonded = true
        parked(scooter, clock)
        session.readPin(); clock.advance(200); parked(scooter, clock)
        XCTAssertEqual(session.setProximity(1), .notice(t("ble_needs_pin")))
        XCTAssertTrue(scooter.changes.isEmpty)
    }

    // MARK: Release this scooter

    func testReleaseSendsJavasFrameAndAStatusZeroEndsTheSessionFirst() {
        let (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        XCTAssertTrue(session.releaseDecision.available)
        guard case .sent(let frame) = session.releaseOwner() else { return XCTFail("release refused") }
        XCTAssertEqual(frame.bytes, SecuritySessionTests.java["ownerRelease"])
        XCTAssertEqual(frame.bytes, [0x55, 0xaa, 0x00, 0x50, 0x01, 0x01, 0x51, 0xfe, 0xfd])
        clock.advance(500)
        XCTAssertEqual(session.state, .closed, "the link ends before anyone hears RELEASED")
        XCTAssertTrue(scooter.closed)
        guard case .release(.RELEASED, let sentMs)? = recorder.outcomes.last else { return XCTFail("\(recorder.outcomes)") }
        XCTAssertNotNil(sentMs)
        assertOnlyAdmitted(scooter)
    }

    func testReleaseRefusedOrUnansweredKeepsTheScooter() {
        // Another status: refused, the link stays.
        var (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.releaseStatus = 3
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        clock.advance(500)
        XCTAssertEqual(recorder.outcomes.last, .release(.REJECTED, sentMs: recorder.outcomes.last.flatMap { if case .release(_, let ms) = $0 { return ms } else { return nil } }))
        XCTAssertEqual(recorder.notices, [t("ble_change_rejected")])
        XCTAssertEqual(session.state, .ready)
        // No answer in the window: not confirmed, and the link drops (the connection holds its reconnects).
        (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.releaseStatus = nil
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        clock.advance(Session.changeTimeoutMs + 100)
        guard case .release(.NOT_CONFIRMED, let sent)? = recorder.outcomes.last else { return XCTFail("\(recorder.outcomes)") }
        XCTAssertNotNil(sent)
        XCTAssertEqual(session.state, .failed(.changeNotConfirmed))
        // The link lost after the send: NOT_CONFIRMED with when it went out, for OwnerRelease.afterDrop.
        (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.releaseStatus = nil
        scooter.onRelease = { [weak session] in session?.linkLost() }
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        clock.advance(100)
        guard case .release(.NOT_CONFIRMED, let lostSent)? = recorder.outcomes.last else { return XCTFail("\(recorder.outcomes)") }
        XCTAssertNotNil(lostSent)
    }

    func testReleaseRefusalsUseAndroidsWords() {
        var (session, scooter, _, clock) = open()
        XCTAssertEqual(session.releaseOwner(), .notice(t("ble_waiting_speed_report")))
        scooter.push(0x92, [0, 0, 1, 40, 0]); clock.advance(100)
        XCTAssertEqual(session.releaseOwner(), .notice(t("ble_stop_scooter_first")))
        parked(scooter, clock)
        session.recording = true
        XCTAssertEqual(session.releaseOwner(), .notice(ControlsText.reasonRecording))
        (session, scooter, _, clock) = open(role: .sharedUser)
        parked(scooter, clock)
        XCTAssertEqual(session.releaseDecision.reason, .ownerOnly)
        XCTAssertEqual(session.releaseOwner(), .notice(ControlsText.reasonOwnerOnly))
        XCTAssertTrue(scooter.changes.isEmpty)
    }

    func testAQueuedReleaseIsCancelledWhenTheScooterMovesBeforeItGoesOut() {
        let (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        // A read is being written (slowly), so the release waits in the queue; the scooter starts moving meanwhile.
        scooter.writeDelayMs = 300
        session.readStatusNow()
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        scooter.push(0x92, [0, 0, 1, 40, 0])
        clock.advance(1_000)
        XCTAssertFalse(scooter.changes.contains { $0.request.kind == .release }, "never sent once moving")
        XCTAssertEqual(recorder.outcomes.last, .release(.NOT_SENT, sentMs: nil))
    }

    // MARK: Release in the command log (BleController.logMutation and refused: OwnerRelease.KEY and the outcome only)

    /// The finished release's command event, as the app's diagnostics build it (AppModel+Diagnostics' onCommand).
    private func logged(_ session: Session, _ recorder: Recorder) -> CommandLog.Command? {
        guard let outcome = recorder.outcomes.last else { return nil }
        return CommandLog.command(for: outcome, wallMs: 1_000, release: session.releaseEnd)
    }

    private func assertReleaseEvent(_ c: CommandLog.Command?, _ outcome: CommandLog.Outcome, code: Int = -1,
                                    reason: CapabilityResolver.Reason? = nil, sent: Bool, file: StaticString = #filePath, line: UInt = #line) {
        guard let c else { return XCTFail("no command event", file: file, line: line) }
        XCTAssertEqual(c.kind, .SET, file: file, line: line)
        XCTAssertEqual(c.origin, .user, file: file, line: line)
        XCTAssertEqual(c.key, OwnerRelease.KEY, file: file, line: line)
        XCTAssertEqual(c.outcome, outcome, file: file, line: line)
        XCTAssertEqual(c.code, code, file: file, line: line)
        XCTAssertEqual(c.reason, reason, file: file, line: line)
        XCTAssertNil(c.value, "a release never carries a value", file: file, line: line)
        XCTAssertNil(c.read, file: file, line: line)
        XCTAssertNil(c.time, file: file, line: line)
        if sent { XCTAssertGreaterThanOrEqual(c.elapsedMs, 0, file: file, line: line) } else { XCTAssertEqual(c.elapsedMs, -1, file: file, line: line) }
    }

    func testEachWayAReleaseEndsIsLoggedAsJavaLogsIt() {
        // Status 0: the scooter's ACK (CommandLog.reply), with the time since the send.
        var (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        clock.advance(500)
        assertReleaseEvent(logged(session, recorder), .ACK, sent: true)
        XCTAssertLessThanOrEqual(logged(session, recorder)!.elapsedMs, 500)
        // Another status: REJECTED with that status as its code.
        (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.releaseStatus = 3
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        clock.advance(500)
        assertReleaseEvent(logged(session, recorder), .REJECTED, code: 3, sent: true)
        // No reply in the window: TIMEOUT (BleController.releaseTimeout), about the window after the send.
        (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.releaseStatus = nil
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        clock.advance(Session.changeTimeoutMs + 100)
        assertReleaseEvent(logged(session, recorder), .TIMEOUT, sent: true)
        XCTAssertGreaterThanOrEqual(logged(session, recorder)!.elapsedMs, Session.changeTimeoutMs - 500)
        // The link lost after the send: INTERRUPTED (CommandLog.closed, sent with no ACK), as releaseQuickDrop logs it too.
        (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.releaseStatus = nil
        scooter.onRelease = { [weak session] in session?.linkLost() }
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        clock.advance(100)
        assertReleaseEvent(logged(session, recorder), .INTERRUPTED, sent: true)
        // Queued behind a read, then the scooter moves: refused by the re-check with its reason, never sent.
        (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.writeDelayMs = 300
        session.readStatusNow()
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        scooter.push(0x92, [0, 0, 1, 40, 0])
        clock.advance(1_000)
        assertReleaseEvent(logged(session, recorder), .REFUSED, reason: .moving, sent: false)
        // Queued, then the session closes: CANCELLED, never sent.
        (session, scooter, recorder, clock) = open()
        parked(scooter, clock)
        scooter.writeDelayMs = 300
        session.readStatusNow()
        guard case .sent = session.releaseOwner() else { return XCTFail("release refused") }
        session.close()
        XCTAssertEqual(recorder.outcomes.last, .release(.NOT_SENT, sentMs: nil))
        assertReleaseEvent(logged(session, recorder), .CANCELLED, sent: false)
    }

    func testARefusedReleaseIsLoggedWithTheGatesReason() {
        let (session, scooter, _, clock) = open()
        scooter.push(0x92, [0, 0, 1, 40, 0]); clock.advance(100)
        XCTAssertEqual(session.releaseOwner(), .notice(t("ble_stop_scooter_first")))
        let d = session.releaseDecision
        XCTAssertFalse(d.available)
        assertReleaseEvent(CommandLog.release(.notSent(reason: d.reason), wallMs: 1_000), .REFUSED, reason: .moving, sent: false)
    }

    /// The release's log entry holds its key name and outcome only: neither the owner key nor the frame's bytes reach the
    /// stored log or the diagnostics file, whatever way it ended.
    func testAReleaseLogEntryCarriesNoKeyAndNoFrame() throws {
        var events: [CommandLog.Command] = []
        var frameBytes: [UInt8] = []
        for status: Int? in [0, 3, nil] {
            let (session, scooter, recorder, clock) = open()
            parked(scooter, clock)
            scooter.releaseStatus = status
            guard case .sent(let frame) = session.releaseOwner() else { return XCTFail("release refused") }
            frameBytes = frame.bytes
            clock.advance(Session.changeTimeoutMs + 100)
            events.append(try XCTUnwrap(logged(session, recorder)))
        }
        XCTAssertEqual(events.map(\.outcome), [.ACK, .REJECTED, .TIMEOUT])
        let keyBytes = try XCTUnwrap(Hex.bytes(testOwner))
        func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
            hay.count >= needle.count && (0...(hay.count - needle.count)).contains { Array(hay[$0..<$0 + needle.count]) == needle }
        }
        // The stored log: no frame bytes (whole, or the release's command and payload), no owner key as bytes or text.
        let stored = try CommandLog.encode(events.map { .command($0) }, 1 << 16)
        XCTAssertFalse(contains(stored, frameBytes))
        XCTAssertFalse(contains(stored, Array(frameBytes[3...5])), "0x50 01 01: the release's command and data")
        XCTAssertFalse(contains(stored, keyBytes))
        let storedText = String(decoding: stored, as: UTF8.self).uppercased()
        for text in [testOwner, Hex.string(frameBytes), Hex.string(Array(frameBytes[3...5]))] {
            XCTAssertFalse(storedText.contains(text.uppercased()), text)
            XCTAssertFalse(storedText.replacingOccurrences(of: " ", with: "").contains(text.uppercased().replacingOccurrences(of: " ", with: "")), text)
        }
        // The diagnostics file: built (no identity found in it), with the key's name and the outcomes, and no frame hex.
        let file = try XCTUnwrap(DiagnosticsBundle(appVersion: "2.0.7", createdWallMs: 2_000, simulated: false)
            .commands(events.map { .command($0) }, loaded: true, healthy: true).json(identities: [testOwner]))
        XCTAssertTrue(file.contains("\"owner_release\""))
        XCTAssertTrue(file.contains("\"rejected\""))
        let flat = file.uppercased().replacingOccurrences(of: " ", with: "")
        XCTAssertFalse(flat.contains(Hex.string(frameBytes).uppercased().replacingOccurrences(of: " ", with: "")))
        XCTAssertFalse(flat.contains(testOwner.uppercased()))
    }

    /// Nothing but the Security functions reaches these opcodes: settings, the lock and the generic writer never do.
    func testOnlyTheSecurityFunctionsBuildTheirOpcodes() {
        let (session, scooter, _, clock) = open()
        parked(scooter, clock)
        XCTAssertEqual(session.change("pin", to: 1), .refused(.modelExcluded, ControlsText.reasonModelExcluded))
        if case .sent = session.change("proximity_key", to: 1) { XCTFail("proximity through the plain writer") }
        if case .sent = session.change("proximity_key", to: 0) { XCTFail("proximity through the plain writer") }
        for op in [0x50, 0x61, 0x63, 0x7a] {
            XCTAssertNil(WriteOpcode(rawValue: op))
            XCTAssertThrowsError(try WireCommands.write(op, [1]))
        }
        // The seal takes each kind's own opcode only.
        let pinRequest = MutationGate.Request(.pinSet, "pin", 1, .user)
        if case .admitted = ControlWriter.sealSecurity(pinRequest, try! WireCommands.proximity(true), 1, nil) { XCTFail("PIN sealed a proximity frame") }
        if case .admitted = ControlWriter.sealSecurity(pinRequest, try! WireCommands.pinEnable(true), 1, nil) { XCTFail("PIN_SET sealed a switch") }
        if case .admitted = ControlWriter.sealSecurity(MutationGate.Request(.release, OwnerRelease.KEY, 1, .user), Wire.lock(true), 1, nil) {
            XCTFail("RELEASE sealed another frame")
        }
        if case .admitted = ControlWriter.sealSecurity(MutationGate.Request(.set, "lock", 1, .user), Wire.lock(true), 1, nil) { XCTFail("SET through the security seal") }
        XCTAssertTrue(scooter.changes.isEmpty)
    }
}
