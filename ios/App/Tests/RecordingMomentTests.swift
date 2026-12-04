// Home's recording moment (RecordingView.bind) against a simulated scooter on a ManualScheduler: Trip at one decimal,
// Battery, Range marked as an estimate, the speed now beside the ribbon while the link is good, the pulse's look, and
// the problem look with no speed now once the link drops; plus the value pieces and the pulse's curve. Synthetic data only.

import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

final class RecordingMomentTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: RideScooterTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var odometer = 12_000

    override func setUp() {
        suite = "volt-recording-moment-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let storage = InMemoryScooterListStorage(), secrets = InMemorySecretBackend()
        model = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.rides.timerTicks = false
        model.rides.autoStartPolicy = AutoStartPolicy()
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.makeTransport = { [unowned self] _, _ in
            let t = RideScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// Runs the rides queue dry, then the main queue up to everything posted to it; real time only bounds a hang.
    private func settle(_ until: () -> Bool = { true }) {
        let end = Date().addingTimeInterval(30)
        repeat {
            model.rides.drain()
            var reached = false
            DispatchQueue.main.async { reached = true }
            while !reached && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        } while !until() && Date() < end
    }

    private func ride(seconds: Int, speedTenths: Int) {
        for i in 0..<seconds {
            if i % 4 == 0 { odometer += 1 }
            transport.ride(speedTenths: speedTenths, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.tick()
        }
        settle()
    }

    func testTheMomentsReadingsAndItsLink() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady }
        XCTAssertEqual(model.connection?.phase, .ready)
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 40, speedTenths: 184)
        let active = try XCTUnwrap(model.rides.active)
        let now = active.startWallMs + 40_000
        let m = RecordingMomentFacts(model: model, ride: active, nowWall: now, units: "mi")
        XCTAssertEqual(m.look, .RECORDING, "recording with a good link: the dot pulses (RecordingPill.pulses)")
        XCTAssertTrue(RecordingPill.pulses(m.look, motionEnabled: true))
        XCTAssertFalse(RecordingPill.pulses(m.look, motionEnabled: false), "Reduce Motion: still")
        XCTAssertNil(m.problem)
        let trip = try XCTUnwrap(m.readings[0].value?.text)
        XCTAssertNotNil(trip.range(of: #"^\d+\.\d mi$"#, options: .regularExpression), "Trip at one decimal, as Android's: \(trip)")
        XCTAssertNil(m.readings[0].shorter, "one unit: no short rung")
        let battery = try XCTUnwrap(m.readings[1].value?.text)
        XCTAssertTrue(battery.hasSuffix("%"), battery)
        if let range = m.readings[2].value?.text { XCTAssertTrue(range.hasPrefix("≈ ") && range.hasSuffix(" mi"), "the range as an estimate: \(range)") }
        XCTAssertEqual(m.speedNow, "11.4 mph now", "18.4 km/h now, beside the ribbon's label")
        XCTAssertTrue(m.spoken.hasSuffix("Opens the Ride page."), m.spoken)

        let dual = RecordingMomentFacts(model: model, ride: active, nowWall: now, units: "dual")
        XCTAssertEqual(dual.readings[0].shorter?.text, trip, "both units: the first alone as the short rung")
        XCTAssertEqual(dual.speedNow, "11.4 mph now", "the first unit only")

        // The link drops: the problem look (a still, hollow dot) and its words; no speed now.
        transport.dropWithBluetoothOff()
        for _ in 0..<3 { clock.advance(1_000); model.rides.tick() }
        settle()
        let lost = RecordingMomentFacts(model: model, ride: try XCTUnwrap(model.rides.active), nowWall: now + 3_000, units: "mi")
        XCTAssertEqual(lost.look, .RECORDING_PROBLEM)
        XCTAssertFalse(RecordingPill.pulses(lost.look, motionEnabled: true))
        XCTAssertNotNil(lost.problem)
        XCTAssertNil(lost.speedNow)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
    }

    /// RecordingView.styled: the numbers at the value's size, each unit with the space before it smaller.
    func testTheValuesPieces() {
        let dual = RideText.distance(1.5, units: "dual", decimals: 1)
        XCTAssertEqual(dual.text, "0.9 mi / 1.5 km")
        let pieces = RecordingMeasure.pieces(dual)
        XCTAssertEqual(pieces.map(\.text), ["0.9", " mi", " / 1.5", " km"])
        XCTAssertEqual(pieces.map(\.unit), [false, true, false, true])
        XCTAssertEqual(RecordingMeasure.pieces(RideFormatted.whole("73%")).map(\.unit), [false])
        XCTAssertEqual(RangeFigure.approx(37, units: "dual").text, "≈ 23 mi / 37 km")
        XCTAssertEqual(RangeFigure.approxPrimary(37, units: "dual").text, "≈ 23 mi")
    }

    /// The pulse: full to 30% over 0.8 s, easing in and out, and back.
    func testThePulsesCurve() {
        XCTAssertEqual(RecordingDot.alpha(0), 1, accuracy: 0.001)
        XCTAssertEqual(RecordingDot.alpha(0.8), 0.3, accuracy: 0.001)
        XCTAssertEqual(RecordingDot.alpha(0.4), 0.65, accuracy: 0.001)
        XCTAssertEqual(RecordingDot.alpha(1.6), 1, accuracy: 0.001)
        XCTAssertLessThan(RecordingDot.alpha(0.1), 1)
    }
}
