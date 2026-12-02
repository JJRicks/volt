// ChargeCapture (ScooterService's charge recording tick, which needs Android, so no Java golden cases) and the Java text
// conversions a journal depends on.
import XCTest
@testable import VoltKit

final class ChargeCaptureTests: XCTestCase {
    typealias Store = ChargeSessionStore
    static let WALL: Int64 = 1_800_000_000_000, MONO: Int64 = 1_000_000

    private func frame(_ offset: Int64, state: Double = 1, soc: Double, volts: Double = 50, amps: Double = -2, age: Int64 = 0) -> Store.Frame {
        let mono = Self.MONO + offset, at = mono - age
        func v(_ x: Double) -> Store.Value { Store.Value(x, mono: at, source: 0x72) }
        return Store.Frame(wall: Self.WALL + offset, mono: mono, state: v(state), soc: v(soc), voltage: v(volts), current: v(amps), temperature: nil)
    }
    private func link(connected: Bool = true, ready: Bool = true, recoverable: Bool = true) -> ChargeCapture.Link {
        ChargeCapture.Link(selectedProfile: "p1", savedSerial: "S1", transportSerial: connected ? "S1" : nil, boundProfile: connected ? "p1" : nil,
                           intentionalDisconnects: 0, permissions: true, bluetoothOn: true, connected: connected, ready: ready, recoverable: recoverable)
    }
    private func capture(rules: Store.AutomaticRules? = nil) throws -> (ChargeCapture, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("charge-capture-" + UUID().uuidString)
        let recorder = ChargeRecorder(library: try ChargeLibrary(directory: dir, rules: rules))
        return (ChargeCapture(recorder: recorder), dir)
    }
    private func tick(_ c: ChargeCapture, _ offset: Int64, _ f: Store.Frame, link l: ChargeCapture.Link? = nil, scheduled: Bool = false) -> [ChargeCapture.Event] {
        c.update(mono: Self.MONO + offset, wall: Self.WALL + offset, frame: f, link: l ?? link(), simulating: false, scheduledPause: scheduled, estimate: nil)
    }

    func testAChargeToFullIsSavedComplete() throws {
        let (c, dir) = try capture()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(ChargeCapture.blocked(simulating: false, riding: false, linkedToActive: true, frame: frame(0, soc: 98)))
        XCTAssertEqual(ChargeCapture.blocked(simulating: false, riding: false, linkedToActive: true, frame: frame(0, soc: 100)), .batteryFull)
        XCTAssertEqual(ChargeCapture.blocked(simulating: false, riding: false, linkedToActive: true, frame: frame(0, state: 0, soc: 50)), .waitReadings)
        XCTAssertTrue(try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(0, soc: 98), wall: Self.WALL, mono: Self.MONO,
                                  disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true))
        XCTAssertEqual(tick(c, 10_000, frame(10_000, soc: 99)), [])
        // charging=off at 99%: one bounded poll for the last percent, then it ends.
        XCTAssertEqual(tick(c, 20_000, frame(20_000, state: 0, soc: 99, amps: 0)), [.refresh])
        XCTAssertEqual(tick(c, 26_000, frame(26_000, state: 0, soc: 100, amps: -0.1)), [.stopped(.complete, kept: true)])
        let saved = try c.recorder.library.recordings("p1")
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].stop, .complete)
    }

    func testChargingEndedAt99AfterTheBoundedPoll() throws {
        let (c, dir) = try capture()
        defer { try? FileManager.default.removeItem(at: dir) }
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(0, soc: 98), wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        XCTAssertEqual(tick(c, 10_000, frame(10_000, state: 0, soc: 99, amps: 0)), [.refresh])
        XCTAssertEqual(tick(c, 14_000, frame(14_000, state: 0, soc: 99, amps: 0)), [])
        XCTAssertEqual(tick(c, 15_000, frame(15_000, state: 0, soc: 99, amps: 0)), [.stopped(.chargingEnded, kept: true)])
    }

    func testTheChargerStoppingShortWaitsThenEnds() throws {
        let (c, dir) = try capture()
        defer { try? FileManager.default.removeItem(at: dir) }
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(0, soc: 50), wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        XCTAssertEqual(tick(c, 10_000, frame(10_000, state: 0, soc: 50, amps: 0)), [.notice])
        XCTAssertTrue(c.recorder.chargerPaused)
        XCTAssertEqual(tick(c, 20_000, frame(20_000, state: 0, soc: 50, amps: 0)), [])
        // Current comes back: resumed and sampled.
        XCTAssertEqual(tick(c, 30_000, frame(30_000, soc: 50)), [.notice])
        XCTAssertFalse(c.recorder.paused)
        // A manual recording waits 30 minutes before charging-ended.
        XCTAssertEqual(tick(c, 40_000, frame(40_000, state: 0, soc: 50, amps: 0)), [.notice])
        XCTAssertEqual(tick(c, 40_000 + Store.CHARGER_PAUSE_MAX_MS, frame(40_000 + Store.CHARGER_PAUSE_MAX_MS, state: 0, soc: 50, amps: 0)),
                       [.stopped(.chargingEnded, kept: true)])
    }

    func testAScheduleHoldPausesAndTheGraceKeepsIt() throws {
        let (c, dir) = try capture()
        defer { try? FileManager.default.removeItem(at: dir) }
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(0, soc: 50), wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        XCTAssertEqual(tick(c, 10_000, frame(10_000, state: 0, soc: 50, amps: 0), scheduled: true), [.notice])
        XCTAssertTrue(c.recorder.paused && !c.recorder.chargerPaused)
        // The plan is confirmed off: the pause holds for its grace, then a charger-off reading is the charger's.
        XCTAssertEqual(tick(c, 60_000, frame(60_000, state: 0, soc: 50, amps: 0)), [])
        XCTAssertEqual(tick(c, 10_000 + Store.PAUSE_RELEASE_GRACE_MS + 1, frame(10_000 + Store.PAUSE_RELEASE_GRACE_MS + 1, state: 0, soc: 50, amps: 0)),
                       [.stopped(.chargingEnded, kept: true)])
    }

    func testALossRecoversAndReadingsStoppingEnds() throws {
        let (c, dir) = try capture()
        defer { try? FileManager.default.removeItem(at: dir) }
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(0, soc: 50), wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        XCTAssertEqual(tick(c, 10_000, frame(10_000, soc: 50, age: 9000), link: link(connected: false)), [.recoveryBegan, .notice])
        XCTAssertEqual(tick(c, 60_000, frame(60_000, soc: 50, age: 50_000), link: link(connected: false)), [])
        XCTAssertEqual(tick(c, 70_000, frame(70_000, soc: 51)), [.recoveryResumed, .notice])
        XCTAssertEqual(c.recorder.sampleCount, 2)
        // Fresh frames stop arriving with the link up: after 30 s, READINGS_STOPPED.
        XCTAssertEqual(tick(c, 100_001, frame(100_001, soc: 51, age: 30_001)), [.stopped(.readingsStopped, kept: true)])
    }

    func testTheWrongScooterAndSimulationEndIt() throws {
        let (c, dir) = try capture()
        defer { try? FileManager.default.removeItem(at: dir) }
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(0, soc: 50), wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        var other = link()
        other.boundProfile = "p2"
        XCTAssertEqual(tick(c, 10_000, frame(10_000, soc: 50), link: other), [.stopped(.profileChanged, kept: true)])
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(20_000, soc: 50), wall: Self.WALL + 20_000, mono: Self.MONO + 20_000,
                    disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        XCTAssertEqual(c.update(mono: Self.MONO + 30_000, wall: Self.WALL + 30_000, frame: frame(30_000, soc: 50), link: link(), simulating: true,
                                scheduledPause: false, estimate: nil), [.stopped(.stopped, kept: true)])
    }

    func testAShortAutomaticRecordingIsNotKept() throws {
        let (c, dir) = try capture(rules: ChargeAutoRecordPolicy.keep)
        defer { try? FileManager.default.removeItem(at: dir) }
        let label = ChargeAutoRecordPolicy.label(nil, nil, 0, 0)
        XCTAssertEqual(label.source, .guess)
        try c.start(profile: "p1", serial: "S1", charger: label.charger, automatic: label, frame: frame(0, soc: 50), wall: Self.WALL, mono: Self.MONO,
                    disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        XCTAssertTrue(c.recorder.automatic)
        XCTAssertEqual(tick(c, 10_000, frame(10_000, state: 2, soc: 51)), [.stopped(.chargingEnded, kept: false)])
        XCTAssertEqual(try c.recorder.library.recordings("p1").count, 0)
    }

    func testJavaDoubleText() {
        let cases: [(Double, String)] = [(0, "0.0"), (-0.0, "-0.0"), (1, "1.0"), (100, "100.0"), (0.001, "0.001"), (0.0001, "1.0E-4"),
                                         (1e7, "1.0E7"), (9999999.5, "9999999.5"), (12345678.9, "1.23456789E7"), (-101.76804, "-101.76804"),
                                         (52.37 * -1.98, "-103.6926"), (1.0 / 3, "0.3333333333333333"), (2e-3, "0.002"), (1.5e300, "1.5E300"),
                                         (4.9e-324, "4.9E-324"), (.nan, "NaN"), (.infinity, "Infinity"), (-.infinity, "-Infinity")]
        for (value, text) in cases { XCTAssertEqual(ChargeJava.double(value), text, "\(value)") }
        XCTAssertEqual(ChargeJava.parseDouble(" 1.5d "), 1.5)
        XCTAssertEqual(ChargeJava.parseDouble("+1e1"), 10)
        XCTAssertEqual(ChargeJava.parseDouble("-Infinity"), -.infinity)
        XCTAssertNil(ChargeJava.parseDouble(""))
        XCTAssertNil(ChargeJava.parseDouble("1e"))
        XCTAssertNil(ChargeJava.parseDouble("inf"))
        XCTAssertNil(ChargeJava.parseDouble("1,5"))
        XCTAssertEqual(ChargeJava.parseLong("+7"), 7)
        XCTAssertNil(ChargeJava.parseLong("9223372036854775808"))
        XCTAssertNil(ChargeJava.parseInt("2147483648"))
        XCTAssertEqual(ChargeJava.lines("a\r\nb\rc\n\nd"), ["a", "b", "c", "", "d"])
    }

    func testBackupCarriesThePlainJournalAndRestoresIt() throws {
        let (c, dir) = try capture()
        defer { try? FileManager.default.removeItem(at: dir) }
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(0, soc: 50), wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0, estimate: nil, simulating: false, riding: false, linkedToActive: true)
        _ = tick(c, 10_000, frame(10_000, soc: 51))
        c.finish(.stopped)
        let library = c.recorder.library
        try library.maintain()
        let id = try XCTUnwrap(try library.recordings("p1").first?.id)
        let packed = try Data(contentsOf: dir.appendingPathComponent(id + ".csv"))
        XCTAssertTrue(ChargeGzip.compressed(packed), "maintain compresses a saved journal")
        let plain = try XCTUnwrap(library.backupJournal(id: id))
        XCTAssertTrue(String(decoding: plain, as: UTF8.self).hasPrefix("charge-v2,p1,STOCK,"))
        let moved = try XCTUnwrap(ChargeLibrary.reassignJournal(plain, profile: "p2"))
        XCTAssertEqual(ChargeLibrary.inspectJournal(moved)?.profile, "p2")
        XCTAssertNil(ChargeLibrary.reassignJournal(packed, profile: "p2"), "a backup holds plain journals")
        try library.restore([(id: "0000abcd-0000-4000-8000-000000000000", plain: moved)])
        XCTAssertEqual(try library.recordings("p2").count, 1)
        try library.clear("p2")
        XCTAssertEqual(try library.recordings("p2").count, 0)
        XCTAssertEqual(try library.recordings("p1").count, 1)
    }
}

final class ChargeLearningTests: XCTestCase {
    func testTheSnapshotFillsTheEstimatorsSetupForItsScooterOnly() throws {
        let json = try ChargeRecorderParity.load()
        let texts = ChargeRecorderParity.texts(json)
        let dir = ChargeRecorderParity.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<5 {
            try Data(texts[i].utf8).write(to: dir.appendingPathComponent(String(format: "%08x-0000-4000-8000-000000000000.csv", i + 1)))
        }
        let snapshot = try ChargeLibrary(directory: dir).snapshot()
        let mine = snapshot.learned(into: ChargeEstimator.Setup(profile: "p-synthetic-1", serial: "S", referenceProduct: 0, finishProduct: 0))
        XCTAssertEqual(mine.stockCurve?.charger, .stock)
        XCTAssertEqual(mine.fastCurve?.charger, .highSpeed)
        XCTAssertEqual(mine.usable?.profile, "p-synthetic-1")
        XCTAssertEqual(ChargeEstimator(setup: mine).usableCapacity?.profile, "p-synthetic-1")
        let other = snapshot.learned(into: ChargeEstimator.Setup(profile: "p-synthetic-2", serial: "S", referenceProduct: 0, finishProduct: 0))
        XCTAssertNil(other.stockCurve)
        XCTAssertNil(other.fastCurve)
        XCTAssertNil(other.usable)
    }
}
