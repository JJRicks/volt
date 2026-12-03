// The DEBUG wake log (WakeLogHook over VoltKit's WakeLog) against a simulated scooter on a ManualScheduler: the exact
// lines of a scripted run, quiet withholding polls while a change still goes out, -VoltWakeHold keeping the link
// without touching the saved setting, nothing written without -VoltWakeLog, and no key, payload or full serial in it.

#if DEBUG
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
private let testSerial = "N2538000US0000001"

private final class Lines: WakeLogSink {
    var lines: [String] = []
    func append(_ line: String) -> Bool { lines.append(line); return true }
}

/// A saved scooter's Bluetooth stand-in: a SimulatedScooter answers each open.
private final class WakeTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    var scooterKey = testKey
    private(set) var scooter: SimulatedScooter?
    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        scooter = SimulatedScooter(owner: scooterKey, style: .aes, serial: testSerial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

final class WakeLogTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transport: WakeTransport?
    private var lines: Lines!
    private var bgLeft = 29.5
    /// The key each new simulated scooter holds (a wrong one makes the owner check fail).
    private var transportKey = testKey

    override func setUp() {
        suite = "volt-wake-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler(startMs: 0)
        lines = Lines()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382", serial: testSerial)
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
        model.makeTransport = { [unowned self] _, _ in
            let t = WakeTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            t.scooterKey = self.transportKey
            self.transport = t
            return t
        }
    }

    override func tearDown() {
        ScooterConnection.debugSessionStarted = nil
        settings.removePersistentDomain(forName: suite)
    }

    /// Time the phone spent asleep: the hook's clock (sleep-inclusive in the app) runs ahead of the session's by this.
    private var sleptMs: Int64 = 0

    private func hook(_ arguments: [String]) -> WakeLogHook {
        let h = WakeLogHook(model: model, options: WakeLogOptions.parse(arguments), sink: lines,
                            monoMs: { [unowned self] in self.clock.nowMs + self.sleptMs },
                            wallMs: { [unowned self] in 1_764_720_000_000 + self.clock.nowMs },
                            backgroundLeft: { [unowned self] in self.bgLeft })
        h.start(state: .active, notifications: false)
        return h
    }

    /// The lines after the header, without the UTC column (checked separately).
    private var events: [String] { lines.lines.dropFirst(2).map { $0.split(separator: " ", maxSplits: 1).dropFirst().joined() } }

    func testTheExactLinesOfAScriptedRun() throws {
        let h = hook(["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "6"])
        model.appVisible(true)
        clock.advance(100 + 2_000 * 3 + 500) // connect, the owner check, the bundle, three polls
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        h.log.setState(.inactive); model.appVisible(false)
        h.log.setState(.background)
        clock.advance(30_000) // 20 s in the background, 6 s quiet, polls again
        c.transportLost()
        let text = events.joined(separator: "\n")
        XCTAssertEqual(lines.lines[0], "volt wake log · build " + (lines.lines[0].components(separatedBy: "build ").last!.components(separatedBy: " · model").first!) + " · model UT5 MAX · serial …0001")
        XCTAssertTrue(lines.lines[2].hasPrefix("2025-12-03T00:00:00.000Z 0 active "), lines.lines[2])
        XCTAssertEqual(events, WakeLogTests.expected, text)
    }

    /// One poll tick at `t` ms: the timer, then the status, battery and sign reads and their answers.
    private static func tick(_ t: Int, _ state: String, bgLeft: Bool = false) -> [String] {
        (bgLeft ? ["\(t) \(state) bg-left 29.5"] : []) + [
            "\(t) \(state) timer",
            "\(t) \(state) tx poll", "\(t + 22) \(state) rx 0x70 44",
            "\(t + 85) \(state) tx poll", "\(t + 107) \(state) rx 0x72 37",
            "\(t + 170) \(state) tx poll", "\(t + 190) \(state) rx 0x79 3",
        ]
    }

    /// Connect (the owner check, the opening bundle), three polls, the background, 20 s of polls, a 6 s quiet window
    /// (the timer fires, nothing is polled), polls again, and the link lost.
    static let expected: [String] = {
        var lines = [
            "0 active link connecting",
            "100 active tx owner-check", "121 active rx 0x30 18", "121 active tx owner-check", "141 active rx 0x31 1",
            "291 active tx owner-check", "311 active rx 0x30 1",
            "311 active tx read", "332 active rx 0x74 18", "376 active tx read", "396 active tx read", "398 active rx 0x70 44",
            "398 active link ready",
            "461 active tx read", "481 active tx read", "483 active rx 0x72 37", "502 active rx 0x73 17",
            "546 active tx read", "566 active tx read", "567 active rx 0x74 18",
            "631 active tx read", "651 active tx read", "671 active rx 0x79 3",
            "716 active tx read", "736 active tx read", "758 active rx 0x70 44", "801 active tx read",
        ]
        for t in [2311, 4311, 6311] { lines += tick(t, "active") }
        lines += ["6600 inactive state inactive", "6600 background state background", "6600 background bg-left 29.5"]
        for t in stride(from: 8311, through: 26311, by: 2000) { lines += tick(t, "background", bgLeft: true) }
        lines += ["28311 background bg-left 29.5", "28311 background timer", "28311 background quiet begin"]
        for t in [30311, 32311] { lines += ["\(t) background bg-left 29.5", "\(t) background timer"] }
        lines += ["34311 background bg-left 29.5", "34311 background timer", "34311 background quiet end"]
        lines += tick(34311, "background").dropFirst()
        lines += tick(36311, "background", bgLeft: true)
        lines += ["36600 background link lost: linkLost", "36600 background link connecting"]
        return lines
    }()

    func testQuietWithholdsPollsAndAChangeStillGoesOut() throws {
        let h = hook(["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "10"])
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        h.log.setState(.background); model.appVisible(false)
        clock.advance(21_000)
        let before = transport!.scooter!.written.count
        let quietStart = events.count
        c.lock(false)
        clock.advance(4_000)
        let during = Array(events[quietStart...])
        XCTAssertTrue(events.contains { $0.hasSuffix(" quiet begin") })
        XCTAssertFalse(during.contains { $0.hasSuffix(" tx poll") }, "\(during)")
        XCTAssertTrue(during.contains { $0.hasSuffix(" tx lock") }, "the rider's change goes out: \(during)")
        XCTAssertTrue(during.contains { $0.hasSuffix(" timer") }, "the timer still fires")
        XCTAssertTrue(transport!.scooter!.written.dropFirst(before).allSatisfy { if case .read = $0.kind { return true }; if case .change = $0.kind { return true }; return false })
        clock.advance(8_000)
        XCTAssertTrue(events.contains { $0.hasSuffix(" quiet end") })
        XCTAssertTrue(events.suffix(8).contains { $0.hasSuffix(" tx poll") }, "polls resume")
        XCTAssertEqual(c.phase, .ready, "the watchdog waits the quiet out")
    }

    func testHoldKeepsTheLinkAndLeavesTheSavedSettingAlone() throws {
        _ = hook(["Volt", "-VoltWakeHold"])
        XCTAssertNil(settings.object(forKey: AppModel.backgroundConnectionKey))
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        model.appVisible(false)
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertFalse(model.backgroundConnection)
        XCTAssertNil(settings.object(forKey: AppModel.backgroundConnectionKey), "the saved setting is untouched")
        XCTAssertTrue(lines.lines.isEmpty, "no -VoltWakeLog: nothing written")
    }

    func testWithoutHoldTheLinkStillEnds() throws {
        _ = hook(["Volt", "-VoltWakeLog"])
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        model.appVisible(false)
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .closed)
    }

    func testNothingIsWrittenWithoutTheLogArgument() throws {
        XCTAssertFalse(WakeLogOptions.parse(["Volt", "-VoltWakeHold", "-VoltWakeQuiet", "5"]).log)
        XCTAssertFalse(WakeLogOptions.parse(["Volt", "-VoltWakeLog", "-voltRender", "dashboard"]).any)
        XCTAssertFalse(WakeLogOptions.parse(["Volt", "-VoltWakeLog", "-VoltHardwareSweep", "list"]).any)
        XCTAssertFalse(WakeLogOptions.parse(["Volt"]).any, "no argument: install() does nothing at all")
        let h = hook(["Volt", "-VoltWakeQuiet", "5"])
        defer { withExtendedLifetime(h) {} }
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertTrue(lines.lines.isEmpty, "the sink is never handed a line without -VoltWakeLog")
    }

    func testTheLogHoldsNoKeyNoPayloadNoFullSerial() throws {
        let h = hook(["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "4"])
        model.appVisible(true)
        clock.advance(8_000)
        h.log.setState(.background); model.appVisible(false)
        clock.advance(30_000)
        model.connection?.lock(false)
        clock.advance(3_000)
        let text = lines.lines.joined(separator: "\n")
        let key = Data(Hex.bytes(testKey)!)
        XCTAssertFalse(text.contains(testKey))
        XCTAssertFalse(text.lowercased().contains("86 00 12"))
        XCTAssertFalse(text.data(using: .utf8)!.range(of: key) != nil)
        XCTAssertFalse(text.contains(testSerial), "only the serial's last 4")
        XCTAssertFalse(text.contains("02:00:00:00:00:01"))
        let allowed = try NSRegularExpression(pattern:
            "^\\S+ \\d+ (active|inactive|background) (state (active|inactive|background)|link (connecting|ready|(lost|failed): [a-zA-Z-]+)|scooter [A-Za-z0-9 ?]+ …[A-Za-z0-9?]{1,4}|session simulated|rx 0x[0-9A-F]{2} \\d+|tx (poll|read|change|lock|owner-check)|timer|poll-on-reply|bg-left ([0-9]+\\.[0-9]|unlimited)|quiet (begin|end))$")
        for line in lines.lines.dropFirst(2) {
            XCTAssertNotNil(allowed.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), line)
        }
    }

    // MARK: #722 review follow-ups

    func testAThirtySecondQuietWindowWithASilentScooterKeepsTheLink() throws {
        let h = hook(["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "30"])
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        h.log.setState(.background); model.appVisible(false)
        clock.advance(20_000 + 35_000) // the window, and the scooter says nothing the whole time
        XCTAssertTrue(events.contains { $0.hasSuffix(" quiet begin") })
        XCTAssertTrue(events.contains { $0.hasSuffix(" quiet end") })
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready, "the watchdog counts from the window's end")
        XCTAssertFalse(events.contains { $0.contains("signalLost") }, events.suffix(12).joined(separator: "\n"))
        let afterEnd = events.drop { !$0.hasSuffix(" quiet end") }
        XCTAssertTrue(afterEnd.contains { $0.hasSuffix(" tx poll") }, "polls resume")
    }

    func testComingBackToTheFrontEndsTheWindowAndALockGoesOut() throws {
        let h = hook(["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "120"])
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        h.log.setState(.background); model.appVisible(false)
        clock.advance(20_000 + 15_000) // 15 s into the window: the status is long stale
        XCTAssertFalse(events.contains { $0.hasSuffix(" quiet end") })
        h.log.setState(.active); model.appVisible(true)
        XCTAssertTrue(events.last?.hasSuffix(" quiet end") == true, "back in front: the window ends at once")
        clock.advance(2_500) // the next poll brings a fresh status
        let mark = events.count
        c.lock(false)
        clock.advance(2_000)
        XCTAssertTrue(events[mark...].contains { $0.hasSuffix(" tx lock") }, Array(events[mark...]).joined(separator: "\n"))
    }

    func testAFailureBeforeReadyGetsItsOwnLineAndIsntBlamedLater() throws {
        transportKey = "AAAAAAAAAAAA"
        let h = hook(["Volt", "-VoltWakeLog"])
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertTrue(events.contains { $0.contains(" link failed: owner") }, events.joined(separator: "\n"))
        XCTAssertNil(h.log.lastFailure)
        transportKey = testKey
        model.connect(scooter.id, fresh: true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        c.transportLost()
        XCTAssertEqual(events.last(where: { $0.contains("link lost") })?.split(separator: " ").last, "linkLost")
    }

    func testASimulatedSessionIsMarkedAndAnotherScooterIsNamed() throws {
        let h = hook(["Volt", "-VoltWakeLog"]) // the app keeps its hook (WakeLogHook.current)
        defer { withExtendedLifetime(h) {} }
        // The simulation's session (built as AppModel.startSimulation builds it).
        let sim = ScooterConnection(scooterID: nil, title: "Simulated", transport: SimulatedTransport(scheduler: clock, charge: .init()),
                                    scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        sim.start()
        clock.advance(1_000)
        XCTAssertTrue(events.contains { $0.hasSuffix(" session simulated") }, lines.lines.joined(separator: "\n"))
        sim.close()
        // Another saved scooter's session: an identity line with its model and the serial's last 4, never the full serial.
        let other = SavedScooter(name: "", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02",
                                 advertisedPid: "24182", serial: "N2418000US0000042")
        model.store.put(other)
        let t = WakeTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: other.peripheralID!))
        let c = ScooterConnection(scooterID: other.id, title: "Other", transport: t, scheduler: clock, saved: { other },
                                  allSaved: { [other] }, keyFor: { OwnerIdentity(hex: testKey) })
        c.start()
        clock.advance(1_000)
        XCTAssertTrue(events.contains { $0.hasSuffix(" …0042") }, events.joined(separator: "\n"))
        XCTAssertFalse(lines.lines.joined().contains("N2418000US0000042"))
        c.close()
    }

    /// #722 review 2: the elapsed column and the quiet window run on the hook's clock (SessionClock.continuousMs in the
    /// app, which keeps counting while the phone sleeps), not the session's awake clock. 25 s asleep in the background:
    /// the column jumps, and the window begins at the next tick although the session's clock moved only 2 s.
    func testTheElapsedColumnAndTheQuietWindowCountTimeAsleep() throws {
        let h = hook(["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "10"])
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        h.log.setState(.background); model.appVisible(false)
        let backgroundAt = clock.nowMs
        sleptMs = 25_000
        clock.advance(2_100)
        let begin = try XCTUnwrap(events.first { $0.hasSuffix(" quiet begin") }, events.suffix(10).joined(separator: "\n"))
        XCTAssertLessThan(clock.nowMs - backgroundAt, WakeLog.quietAfterMs, "the session's clock alone wouldn't start it")
        XCTAssertGreaterThanOrEqual(Int64(begin.split(separator: " ")[0])!, backgroundAt + 25_000)
        XCTAssertEqual(c.phase, .ready)
    }

    /// #722 review 8: poll reads already queued when the window begins are dropped, not sent into it. Slow writes keep
    /// each tick's reads queued past the next tick.
    func testPollsAlreadyQueuedDontGoOutAsQuietBegins() throws {
        let h = hook(["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "10"])
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        h.log.setState(.background); model.appVisible(false)
        clock.advance(17_000)
        transport!.scooter!.writeDelayMs = 1_500
        clock.advance(9_000)
        let window = Array(events.drop { !$0.hasSuffix(" quiet begin") }.dropFirst())
        XCTAssertFalse(window.isEmpty, events.suffix(20).joined(separator: "\n"))
        XCTAssertFalse(window.contains { $0.hasSuffix(" quiet end") })
        XCTAssertTrue(window.contains { $0.hasSuffix(" timer") }, window.joined(separator: "\n"))
        XCTAssertFalse(window.contains { $0.hasSuffix(" tx poll") || $0.hasSuffix(" tx read") }, "nothing is read: \(window)")
        transport!.scooter!.writeDelayMs = 5
        clock.advance(10_000)
        XCTAssertTrue(events.drop { !$0.hasSuffix(" quiet end") }.contains { $0.hasSuffix(" tx poll") }, "polls resume")
        XCTAssertEqual(c.phase, .ready)
    }

    /// #726 F01: after a simulated session, going back to the real scooter names it again.
    func testBackFromASimulationTheRealScooterIsNamedAgain() throws {
        let h = hook(["Volt", "-VoltWakeLog"])
        defer { withExtendedLifetime(h) {} }
        let sim = ScooterConnection(scooterID: nil, title: "Simulated", transport: SimulatedTransport(scheduler: clock, charge: .init()),
                                    scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        sim.start()
        clock.advance(1_000)
        sim.close()
        let mark = events.count
        let saved = scooter!
        let t = WakeTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: saved.peripheralID!))
        let c = ScooterConnection(scooterID: saved.id, title: "Mine", transport: t, scheduler: clock, saved: { saved },
                                  allSaved: { [saved] }, keyFor: { OwnerIdentity(hex: testKey) })
        c.start()
        clock.advance(1_000)
        XCTAssertTrue(events[mark...].contains { $0.hasSuffix(" scooter UT5 MAX …0001") }, events.joined(separator: "\n"))
        c.close()
    }

    /// #726 F03: a scooter new on this phone (no serial saved yet) is named with "…?" before its session reads one, and
    /// named again with the serial's last 4 once it does.
    func testANewScootersIdentityIsCompletedOnceItsSerialIsRead() throws {
        let h = hook(["Volt", "-VoltWakeLog"])
        defer { withExtendedLifetime(h) {} }
        let fresh = SavedScooter(name: "", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: "25382", serial: nil)
        model.store.put(fresh)
        let t = WakeTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: fresh.peripheralID!))
        let c = ScooterConnection(scooterID: fresh.id, title: "Fresh", transport: t, scheduler: clock, saved: { fresh },
                                  allSaved: { [fresh] }, keyFor: { OwnerIdentity(hex: testKey) })
        c.start()
        clock.advance(2_000)
        XCTAssertEqual(c.phase, .ready)
        let names = events.filter { $0.contains(" scooter ") }
        XCTAssertEqual(names.count, 2, names.joined(separator: "\n"))
        XCTAssertTrue(names[0].hasSuffix("…?"), names[0])
        XCTAssertTrue(names[1].hasSuffix(" scooter UT5 MAX …0001"), names[1])
        c.close()
    }
}
#endif
