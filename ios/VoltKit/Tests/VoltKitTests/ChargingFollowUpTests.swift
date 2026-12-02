// The #692 r2 follow-ups that had to land before the app wires charging (work/council/FOLLOWUPS.md): learned usable
// capacity tagged with its profile, a restored finish validated as FinishingCurve.from validates a recording (golden
// cases: charging-v1.json's finishFrom), and saved charge-alert times outside the wall clock's range rejected.
import XCTest
@testable import VoltKit

final class ChargingFollowUpTests: XCTestCase {
    typealias Point = ChargeSessionStore.FinishPoint

    /// A valid finish: 88% to 100%, four readings a level below 96%, nine above, `step` ms apart (ParityExportCharging's
    /// finishPoints, without its first level, which from drops).
    static func points(start: Int64 = 1_000_000, step: Int64 = 20_000, from: Int = 88) -> [Point] {
        var points: [Point] = []
        var mono = start
        for bin in from..<100 {
            let samples = bin < 96 ? 4 : 9
            for k in 0..<samples {
                let watts = 110 * exp(-max(0, Double(bin - 95) + Double(k) / Double(samples)) / 2.2)
                points.append(Point(mono: mono, soc: Double(bin), power: (watts * 100).rounded() / 100, voltage: 54 + 0.02 * Double(bin - 88)))
                mono += step
            }
        }
        points.append(Point(mono: mono, soc: 100, power: 27.5, voltage: 54.3))
        return points
    }

    static func finish(_ points: [Point] = points()) -> ChargeSessionStore.FinishingCurve? { ChargeSessionStore.FinishingCurve(points: points) }

    /// FinishingCurve.from: the same start (or none) as Java for every recording in charging-v1.json.
    func testFinishFromMatchesJava() throws {
        let cases = try ChargingParity.load()["finishFrom"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 80)
        var kept = 0
        for (n, c) in cases.enumerated() {
            let points = (c["points"] as! [[String]]).map {
                Point(mono: Int64($0[0])!, soc: Double($0[1])!, power: Double($0[2])!, voltage: Double($0[3])!)
            }
            let expected = c["start"] as? Int
            let finish = ChargeSessionStore.FinishingCurve.from(points: points)
            XCTAssertEqual(finish.map { points.count - $0.points.count }, expected, "case \(n)")
            if let finish {
                kept += 1
                // What from keeps restores to the same curve, unless it holds a NaN power from accepts (Java's NaN < 1
                // is false) and a restore treats as damage.
                if finish.points.contains(where: { !$0.power.isFinite }) {
                    XCTAssertNil(ChargeSessionStore.FinishingCurve(points: finish.points), "case \(n)")
                    continue
                }
                let restored = ChargeSessionStore.FinishingCurve(points: finish.points)
                XCTAssertNotNil(restored, "case \(n): from's finish restores")
                XCTAssertEqual(restored?.minutesFromStart(100), finish.minutesFromStart(100), "case \(n)")
            }
        }
        XCTAssertGreaterThan(kept, 20)
    }

    /// #694 r1 (release-gated before any charge restore): a finish whose level starts below 0% is refused by both the
    /// restore and from, where the reach table would otherwise be indexed below 0. A finish from 0% still restores.
    func testNegativeStartFinishIsRefused() {
        let negative = Self.points(from: -12)
        XCTAssertNil(ChargeSessionStore.FinishingCurve(points: negative), "init(points:) refuses a start below 0%")
        XCTAssertNil(ChargeSessionStore.FinishingCurve.from(points: negative), "from(points:) refuses a start below 0%")
        // from starts at the first rise: -1% then 0% keeps the finish from 0%; the restore refuses the -1% reading.
        let minusOne = Self.points(from: -1)
        XCTAssertNil(ChargeSessionStore.FinishingCurve(points: minusOne))
        let fromZero = ChargeSessionStore.FinishingCurve.from(points: minusOne)
        XCTAssertEqual(fromZero?.points.first?.soc, 0)
        XCTAssertEqual(fromZero?.minutesFromStart(0), 0)
        let zero = Self.points(from: 0)
        XCTAssertNotNil(ChargeSessionStore.FinishingCurve(points: zero))
        XCTAssertEqual(ChargeSessionStore.FinishingCurve(points: zero)?.minutesFromStart(0), 0)
    }

    /// A restored finish is checked as from checks a recording: damaged times, levels or power come back nil.
    func testRestoredFinishIsValidated() {
        let good = Self.points()
        XCTAssertNotNil(Self.finish(good))
        func damaged(_ i: Int, _ change: (inout Point) -> Void) -> [Point] {
            var p = good
            var point = p[i]
            change(&point)
            p[i] = point
            return p
        }
        func with(_ p: Point, mono: Int64? = nil, soc: Double? = nil, power: Double? = nil, voltage: Double? = nil) -> Point {
            Point(mono: mono ?? p.mono, soc: soc ?? p.soc, power: power ?? p.power, voltage: voltage ?? p.voltage)
        }
        let i = 30
        XCTAssertNil(Self.finish(damaged(i) { $0 = with($0, mono: good[i - 1].mono) }), "a time that doesn't move on")
        XCTAssertNil(Self.finish(damaged(i) { $0 = with($0, mono: good[i - 1].mono - 1) }), "a time that goes back")
        XCTAssertNil(Self.finish(damaged(i) { $0 = with($0, mono: good[i - 1].mono + 25_001) }), "a gap over MAX_GAP_MS")
        XCTAssertNotNil(Self.finish(Self.points(step: 25_000)), "the longest gap allowed")
        XCTAssertNil(Self.finish(damaged(i) { $0 = with($0, soc: good[i - 1].soc - 1) }), "a falling level")
        XCTAssertNil(Self.finish(damaged(i) { $0 = with($0, soc: .nan) }))
        XCTAssertNil(Self.finish(damaged(i) { $0 = with($0, power: .nan) }))
        XCTAssertNil(Self.finish(damaged(i) { $0 = with($0, voltage: .infinity) }))
        XCTAssertNil(Self.finish(Array(good.dropLast())), "not ending at 100%")
        XCTAssertNil(Self.finish(Self.points(step: 5_000)), "under ten minutes")
        XCTAssertNil(Self.finish([]))
        // Extreme times: Java's longs would wrap; here the step overflows, which is a break, and nothing traps.
        var extreme = good
        extreme[0] = with(good[0], mono: Int64.min)
        XCTAssertNil(Self.finish(extreme))
        extreme = Self.points(start: Int64.max - 2_000_000)
        let late = Self.finish(extreme)
        XCTAssertNotNil(late, "the latest times still fit")
        _ = late?.estimate(96, 60, nil)
        _ = late?.estimate(96, 60, 54.2)
        // A step from the latest time to the earliest is a break, not a wrap: the finish starts after it.
        let after = ChargeSessionStore.FinishingCurve.from(points: [Point(mono: Int64.max, soc: 99, power: 5, voltage: 54)]
                                                                + Self.points(start: Int64.min))
        XCTAssertEqual(after?.points.first?.soc, 89)
    }

    /// A learned usable capacity is this scooter's only: one tagged with another profile changes nothing.
    func testUsableCapacityFromAnotherScooterIsIgnored() {
        typealias Frame = ChargeEstimator.Frame
        func run(_ usable: UsableCapacity.Learned?) -> ChargingEstimate.Result? {
            let e = ChargeEstimator(setup: .init(profile: "a", serial: "s", referenceProduct: -1, finishProduct: 0, usable: usable))
            var last: ChargingEstimate.Result?
            for k in 0..<90 {
                let t = 10_000 + Int64(k) * 2_000
                let f = Frame(nowMs: t, chargingState: 1, soc: 40, volts: 50, amps: -2.5, frameMs: t, ratedAh: 12.8, limit: 100)
                e.observe(f)
                last = e.estimate(f).shown
            }
            return last
        }
        let none = run(nil)
        let mine = run(UsableCapacity.Learned(profile: "a", ahPer100: 10.4, recordings: 3, provisional: false))
        let other = run(UsableCapacity.Learned(profile: "b", ahPer100: 10.4, recordings: 3, provisional: false))
        XCTAssertNotNil(none?.remainingMinutesToFull)
        XCTAssertNotEqual(mine?.remainingMinutesToFull, none?.remainingMinutesToFull, "this scooter's capacity is used")
        XCTAssertEqual(other?.remainingMinutesToFull, none?.remainingMinutesToFull, "another scooter's is not")
        XCTAssertEqual(UsableCapacity.combine([[5.2, 50]], profile: "a")?.profile, "a")
    }

    /// Saved alert times outside the wall clock's range end the saved session on decode.
    func testOutOfRangeSavedAlertTimesAreRejected() {
        typealias State = ChargeAlertPolicy.State
        for seen in ["-1", "-9223372036854775808", "9223372036854775807", "253402300800000"] {
            let s = State.decode("session=1;start=40;best=60;fired=0;seen=\(seen);low=0")
            XCTAssertEqual(s.encode(), "session=0;start=0;best=0;fired=0;seen=0;low=0", seen)
        }
        for seen in ["0", "1800000000000", "253402300799999"] {
            XCTAssertEqual(State.decode("session=1;start=40;best=60;fired=0;seen=\(seen);low=0").encode(),
                           "session=1;start=40;best=60;fired=0;seen=\(seen);low=0", seen)
        }
    }
}
