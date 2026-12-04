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

    /// RecordingFitTest.readings with Saira's own widths (#758 r1 F04): with units set to both, Trip and Range keep both
    /// units at 1x on every phone checked and on two panes; on the narrowest phone with large text they take their first
    /// unit, together; in miles, the mock-up's equal thirds at 20.
    func testTheReadingsRowWithSairasWidths() {
        func width(_ weight: Saira.Weight, _ size: CGFloat, _ text: String) -> Float {
            let font = UIFont(name: weight.rawValue, size: size) ?? .systemFont(ofSize: size)
            return Float((text as NSString).size(withAttributes: [.font: font]).width)
        }
        func row(_ content: Float, _ scale: Float, dual: Bool) -> [Float]? {
            let top = CGFloat(20 * scale), unit = CGFloat(13 * scale), label = CGFloat(13 * scale)
            let trip = dual ? width(.bold, top, "2.5") + width(.semibold, unit, " mi") + width(.bold, top, " / 4.0") + width(.semibold, unit, " km")
                : width(.bold, top, "2.5") + width(.semibold, unit, " mi")
            let range = dual ? width(.bold, top, "\u{2248} 23") + width(.semibold, unit, " mi") + width(.bold, top, " / 37") + width(.semibold, unit, " km")
                : width(.bold, top, "\u{2248} 23") + width(.semibold, unit, " mi")
            let battery = width(.bold, top, "73%")
            let labels = [width(.regular, label, "Trip"), width(.regular, label, "Battery"), width(.regular, label, "Range")]
            return RecordingFit.row(labels: labels, values: [trip + 2, battery + 2, range + 2], pads: [0, 13, 13], room: content - 16,
                                    top: Float(top), floor: 12 * scale)
        }
        XCTAssertNotNil(UIFont(name: Saira.Weight.bold.rawValue, size: 20), "Saira is bundled")
        for content: Float in [312, 328, 358, 380, 330] {
            let fit = row(content, 1, dual: true)
            XCTAssertNotNil(fit, "\(content) wide at 1x: both units")
            if let fit {
                XCTAssertGreaterThanOrEqual(fit[0], 12 - 0.01, "\(content): at the readable floor or larger")
                XCTAssertEqual(fit[1] + fit[2] + fit[3], content - 16, accuracy: 0.5, "\(content): the columns fill the row")
            }
        }
        XCTAssertNil(row(248, 1.4, dual: true), "280 wide at 1.4x: the first unit alone")
        let miles = row(358, 1, dual: false)
        XCTAssertEqual(miles?[0], 20, "miles at 390: full size")
        XCTAssertTrue(miles.map { $0[1] == $0[2] && $0[2] == $0[3] } ?? false, "the mock-up's equal thirds")
        let large = row(312, 1.3, dual: true)
        print("RecordingMomentTests: 344 wide at 1.3x, both units " + (large == nil ? "don't fit: the first unit" : "fit at \(large![0] / 1.3)"))
    }

    /// F02: connected only once the link is ready, as riding mode's REC pill: a reconnect's owner check is still
    /// reconnecting (no pulse, the words say so).
    func testConnectedOnlyWhenReady() {
        let f = RideController.Facts()
        XCTAssertEqual(RecordingMomentFacts.link(f, .ready), .CONNECTED)
        XCTAssertEqual(RecordingMomentFacts.link(f, .checkingOwner), .RECONNECTING)
        XCTAssertEqual(RecordingMomentFacts.link(f, .reconnecting), .RECONNECTING)
        XCTAssertEqual(RecordingMomentFacts.link(f, nil), .NOT_CONNECTED)
        XCTAssertEqual(RecordingMomentFacts.link(f, .closed), .NOT_CONNECTED)
        XCTAssertFalse(RecordingPill.pulses(RecordingFit.look(5_000, RecordingMomentFacts.link(f, .checkingOwner), off: false, paused: false),
                                            motionEnabled: true))
    }

    /// F01: a damaged journal's start near Int64.max never traps the tick's start.
    func testTheTickSaturates() {
        XCTAssertEqual(RecordingMomentFacts.tick(1_000).timeIntervalSince1970, 1.015, accuracy: 1e-6)
        XCTAssertGreaterThan(RecordingMomentFacts.tick(Int64.max - 3).timeIntervalSince1970, 9e15)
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
