// About › Connection activity (MoreScreen.commandEvidence): BleController.commandResults' tokens, their words, the
// result lines and the 35-line Activity window, over a real Session on the simulated scooter (no radio), and the
// event log's lines never carrying the owner key, a PIN or a frame's bytes.
import XCTest
@testable import VoltKit

final class CommandEvidenceTests: XCTestCase {
    final class Forward: SessionDelegate {
        let panel: ControlPanel
        var events: [String] = []
        init(_ panel: ControlPanel) { self.panel = panel }
        func sessionStateChanged(_ session: Session) {}
        func sessionEvent(_ session: Session, _ text: String) { events.append(text) }
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { panel.finished(outcome, session: session) }
    }

    struct Rig {
        let clock: ManualScheduler
        let scene: SimulationScene
        let session: Session
        let panel: ControlPanel
        let forward: Forward
        func run(_ seconds: Int) { for _ in 0..<seconds { scene.step(); clock.advance(1_000) } }
        var results: [String] { panel.commandResults.map { $0.key + "=" + $0.token } }
    }

    private func open() -> Rig {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        let panel = ControlPanel()
        panel.attach(session)
        let forward = Forward(panel)
        session.delegate = forward
        scene.scooter.session = session
        session.linkReady()
        let rig = Rig(clock: clock, scene: scene, session: session, panel: panel, forward: forward)
        rig.run(3)
        XCTAssertEqual(session.state, .ready)
        return rig
    }

    /// confirmMutation: Confirmed; mutationTimeout: Change not confirmed; a re-put keeps the control's first place
    /// (LinkedHashMap.put); a refusal leaves no result (BleController.refused only logs and says it).
    func testResultsAreAndroidsTokensInFirstResultOrder() {
        let rig = open()
        XCTAssertEqual(rig.results, [], "no change yet")
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        rig.run(1)
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        rig.run(1)
        XCTAssertEqual(rig.results, ["lock=Confirmed", "cruise_control=Confirmed"])
        guard case .sent = rig.panel.lock(true) else { return XCTFail("lock refused") }
        rig.run(1)
        XCTAssertEqual(rig.results, ["lock=Confirmed", "cruise_control=Confirmed"], "the lock keeps its place")
        rig.scene.scooter.appliesChanges = false
        guard case .sent = rig.panel.change("cruise_control", to: 0) else { return XCTFail("cruise refused") }
        rig.run(8)
        XCTAssertEqual(rig.session.state, .failed(.changeNotConfirmed))
        XCTAssertEqual(rig.results, ["lock=Confirmed", "cruise_control=Change not confirmed"])
    }

    /// BleController.close with a sent change: ProximityFollowUp.closedResult (no reconnect known): "Cancelled after
    /// disconnection" for an ordinary control.
    func testALinkDropAfterSendingIsCancelledAfterDisconnection() {
        let rig = open()
        rig.scene.scooter.acknowledgesChanges = false
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        rig.session.linkLost()
        XCTAssertEqual(rig.results, ["lock=Cancelled after disconnection"])
    }

    func testTokensForEveryOutcome() {
        func token(_ o: ChangeOutcome, timedOut: Bool = false, simulated: Bool = false) -> String? {
            CommandEvidence.token(o, timedOut: timedOut, simulated: simulated).map { $0.key + "=" + $0.token }
        }
        XCTAssertEqual(token(.confirmed(feature: "headlight", value: 1)), "headlight=Setting confirmed by readback; light output not measured")
        XCTAssertEqual(token(.confirmed(feature: "auto_sensor", value: 1)), "auto_sensor=Setting confirmed by readback; light output not measured")
        XCTAssertEqual(token(.confirmed(feature: "turn_sound", value: 1)), "turn_sound=Confirmed")
        XCTAssertEqual(token(.clockAccepted), "clock_sync=Accepted; no clock readback available")
        XCTAssertEqual(token(.rejected(feature: "lock", status: 3)), "lock=Rejected (3)")
        XCTAssertEqual(token(.acceptedUnreadable(feature: "turn_sound")), "turn_sound=Accepted; state not exposed by firmware")
        XCTAssertEqual(token(.notConfirmed(feature: "lock", lastRead: nil), timedOut: true), "lock=Change not confirmed")
        XCTAssertEqual(token(.notConfirmed(feature: ProximityFollowUp.KEY, lastRead: nil, logged: .INTERRUPTED)),
                       "proximity_key=Not confirmed: disconnected before the scooter could be checked")
        XCTAssertEqual(token(.cancelled(feature: "lock", reason: .busy)), "lock=Cancelled before sending")
        XCTAssertEqual(token(.cancelled(feature: "lock", reason: nil)), "lock=Cancelled before sending")
        XCTAssertNil(token(.release(.RELEASED, sentMs: 1)))
        // The simulator: no result for a change it applies; only its never-confirming one (slowSimulated's NEVER).
        XCTAssertNil(token(.confirmed(feature: "lock", value: 0), simulated: true))
        XCTAssertEqual(token(.notConfirmed(feature: "lock", lastRead: nil), timedOut: true, simulated: true), "lock=Change not confirmed")
        XCTAssertEqual(CommandEvidence.closedToken(.reconnectingNative, read: nil),
                       "Sent; the scooter may have restarted Bluetooth. Reconnecting to confirm")
        XCTAssertEqual(CommandEvidence.recheckToken(.readsOther(value: 0)), "Not confirmed: after reconnecting the scooter reads off")
    }

    /// displayResult: the catalogue's words for a known token, Rejected with its code, any other token as it is.
    func testDisplayAndLines() {
        XCTAssertEqual(CommandEvidence.display(CommandEvidence.confirmed), "Confirmed")
        XCTAssertEqual(CommandEvidence.display("Rejected (3)"), "Rejected (3)")
        XCTAssertEqual(CommandEvidence.display("Cancelled after disconnection"), "Cancelled after disconnection")
        let lines = CommandEvidence.lines([("clock_sync", CommandEvidence.clockAccepted), ("no_such_control", "Confirmed"),
                                           ("cruise_control", CommandEvidence.notConfirmed)])
        XCTAssertEqual(lines, ["Local clock sync\nAccepted; no clock readback available",
                               TextCatalog.string("controls_feature_cruise_control") + "\nChange not confirmed"],
                       "a key the catalogue doesn't know is left out")
        let events = (1...50).map { "12:00:\($0)  line \($0)" }
        XCTAssertEqual(CommandEvidence.activity(events).count, 35)
        XCTAssertEqual(CommandEvidence.activity(events).first, "12:00:16  line 16")
        XCTAssertEqual(CommandEvidence.activity(events).last, "12:00:50  line 50")
        XCTAssertEqual(CommandEvidence.activity([]), [])
    }

    /// The event log never carries the owner key, a frame's bytes or a PIN: a session through the owner check, writes,
    /// a timeout and a drop writes only fixed words and small numbers; a line naming a PIN is never kept.
    func testEventLinesCarryNoKeyBytesOrPin() {
        let rig = open()
        guard case .sent = rig.panel.lock(false) else { return XCTFail("unlock refused") }
        rig.run(1)
        guard case .sent = rig.panel.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        rig.run(1)
        rig.scene.scooter.appliesChanges = false
        _ = rig.panel.change("cruise_control", to: 0)
        rig.run(8)
        XCTAssertFalse(rig.forward.events.isEmpty)
        let key = SimulationScene.ownerKey.lowercased()
        let longHex = try! NSRegularExpression(pattern: "[0-9A-Fa-f]{8,}|(?:[0-9A-Fa-f]{2}[ :]){3,}")
        for line in rig.forward.events {
            XCTAssertFalse(line.lowercased().contains(key), line)
            XCTAssertFalse(line.lowercased().contains(String(key.prefix(8))), line)
            XCTAssertNil(longHex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), "bytes in: " + line)
        }
        var log = DiagnosticsEventLog()
        log.add("Change finished: confirmed(feature: \"pin\", value: 1234)", wallMs: 0)
        log.add("Set pin 1234", wallMs: 0)
        log.add("Scooter switched on: live data again", wallMs: 0)
        XCTAssertEqual(log.lines.count, 1, "PIN lines are never kept")
    }
}
