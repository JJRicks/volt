// The review of #692: the reference gate across a lost link, learned curves only for their own scooter, Java's wrapping
// clock arithmetic in charge alerts, and damaged restored curves dropped instead of trapping.
import XCTest
@testable import VoltKit

final class ChargingReviewTests: XCTestCase {
    typealias Frame = ChargeEstimator.Frame

    private func ut5Stock() -> ChargeEstimator {
        ChargeEstimator(setup: .init(profile: "a", serial: "s", referenceProduct: 2538, finishProduct: 2538, chosenCharger: .stock))
    }

    private func frame(_ t: Int64, _ amps: Double, linked: Bool = true) -> Frame {
        Frame(nowMs: t, chargingState: 1, soc: linked ? 89 : nil, volts: linked ? 53.0 : nil, amps: linked ? -amps : nil,
              frameMs: linked ? t : 0, ratedAh: 15.3, limit: 100, linked: linked)
    }

    /// F03: admitted at 89% and 106 W, the link lost with no estimate asked, back at 95.4 W: the current rate, not the
    /// stock reference's 20% grace (Android's changed() resets the gate when the reference can't be kept).
    func testLostLinkResetsTheReferenceGate() {
        let e = ut5Stock()
        for k in 0..<4 {
            let f = frame(10_000 + Int64(k) * 2_000, 2.0)
            e.observe(f)
            XCTAssertEqual(e.estimate(f).shown?.labelMsg?.key, .stockReference)
        }
        e.observe(frame(20_000, 0, linked: false))
        let back = frame(22_000, 1.8)
        e.observe(back)
        XCTAssertEqual(e.estimate(back).shown?.labelMsg?.key, .currentRate)

        // Without the lost link the same reading is still inside the admitted reference's grace.
        let kept = ut5Stock()
        for k in 0..<4 { let f = frame(10_000 + Int64(k) * 2_000, 2.0); kept.observe(f); _ = kept.estimate(f) }
        let near = frame(22_000, 1.8)
        kept.observe(near)
        XCTAssertEqual(kept.estimate(near).shown?.labelMsg?.key, .stockReference)

        // Changing the charger setting resets the gate too.
        kept.setup.chosenCharger = .highSpeed
        kept.setup.chosenCharger = .stock
        let after = frame(24_000, 1.8)
        kept.observe(after)
        XCTAssertEqual(kept.estimate(after).shown?.labelMsg?.key, .currentRate)
    }

    private func curve(_ profile: String) -> ChargeSessionStore.Curve {
        var minutes = [Double](repeating: .nan, count: 100), watts = [Double](repeating: .nan, count: 100)
        for bin in 20..<100 { minutes[bin] = 3; watts[bin] = 130 }
        let one = ChargeSessionStore.Evidence(minutes: minutes, watts: watts, finishing: nil)!
        return ChargeSessionStore.Curve(profile: profile, charger: .stock, sessions: [one, one, one])
    }

    /// F04: a curve that belongs to another scooter is never used, for the estimate or the learned charger match.
    func testAnotherScootersCurveIsNotUsed() {
        func run(_ owner: String) -> ChargingEstimate.Result? {
            let e = ChargeEstimator(setup: .init(profile: "b", serial: "s", referenceProduct: -1, finishProduct: 0, chosenCharger: .stock,
                                                 stockCurve: curve(owner)))
            let f = Frame(nowMs: 10_000, chargingState: 1, soc: 50, volts: 50, amps: -2.6, frameMs: 10_000, ratedAh: 12.8, limit: 100)
            e.observe(f)
            return e.estimate(f).shown
        }
        XCTAssertTrue(run("b")!.learnedToFull, "this scooter's own curve is used")
        let other = run("a")!
        XCTAssertFalse(other.learnedToFull || other.learnedToLimit, "another scooter's curve is not")
        XCTAssertEqual(other.labelMsg?.key, .currentRate)

        let auto = ChargeEstimator(setup: .init(profile: "b", serial: "s", referenceProduct: -1, finishProduct: 0, stockCurve: curve("a")))
        for k in 0..<6 {
            let t = 10_000 + Int64(k) * 2_000
            auto.observe(Frame(nowMs: t, chargingState: 1, soc: 50, volts: 50, amps: -2.6, frameMs: t, ratedAh: 12.8, limit: 100))
        }
        XCTAssertNil(auto.charger(20_000), "another scooter's curve names no charger")
    }

    /// F01: the smallest and largest saved times wrap as Java's longs do; nothing traps.
    func testExtremeSavedAlertTimesDoNotTrap() {
        for seen in ["-9223372036854775808", "9223372036854775807"] {
            let policy = ChargeAlertPolicy(.init(true, 80, true, 20, true, false),
                                           ChargeAlertPolicy.State.decode("session=1;start=40;best=60;fired=0;seen=\(seen);low=0"))
            _ = policy.step(5_000, 1_800_000_000_000, true, true, .connected, 1, 5_000, 61, 5_000)
            _ = policy.step(Int64.max, Int64.min, true, true, .reconnecting, 1, 5_000, 61, 5_000)
            // Reaching here is the check: the subtractions wrapped instead of trapping. The alert runs in
            // charging-v1.json hold Java's results for the same saved states.
            XCTAssertEqual(policy.state.encode().hasPrefix("session="), true)
        }
        XCTAssertEqual(ChargeAlertPolicy.javaAbs(Int64.min), Int64.min)
        let window = ChargeMeasureWindow()
        XCTAssertFalse(window.start("a", 10, 1, Int64.min, Int64.max))
    }

    /// F02: damaged restored curves come back nil.
    func testDamagedRestoredCurvesAreDropped() {
        let full = [Double](repeating: .nan, count: 100)
        func restored(minutes: [Double] = full, counts: [Int] = [Int](repeating: 0, count: 100),
                      finishing: [ChargeSessionStore.FinishingCurve] = [], sources: [UInt64] = []) -> ChargeSessionStore.Curve? {
            ChargeSessionStore.Curve(profile: "a", charger: .stock, qualifiedSessions: 2, minutes: minutes, watts: full, counts: counts,
                                     sources: [UInt64](repeating: 0, count: 100), singleWatts: [Bool](repeating: false, count: 100),
                                     familyWatts: full, finishing: finishing, finishingSource: sources)
        }
        XCTAssertNotNil(restored())
        XCTAssertNil(restored(minutes: [Double](repeating: 1, count: 99)))
        XCTAssertNil(restored(counts: [Int](repeating: -1, count: 100)))
        let finish = ChargeSessionStore.FinishingCurve(points: [.init(mono: 0, soc: 90, power: 50, voltage: 54)])!
        XCTAssertNil(restored(finishing: [finish], sources: []))
        XCTAssertNotNil(restored(finishing: [finish], sources: [1]))
        XCTAssertNil(ChargeSessionStore.FinishingCurve(points: []))
        XCTAssertNil(ChargeSessionStore.FinishingCurve(points: [.init(mono: 0, soc: -1, power: 50, voltage: 54)]))
        XCTAssertNil(ChargeSessionStore.FinishingCurve(points: [.init(mono: 0, soc: .nan, power: 50, voltage: 54)]))
        XCTAssertNil(ChargeSessionStore.FinishingCurve(points: [.init(mono: 0, soc: 90, power: 50, voltage: 54), .init(mono: 1, soc: 1e300, power: 1, voltage: 1)]))
        XCTAssertNil(ChargeSessionStore.Evidence(minutes: [1], watts: full, finishing: nil))
    }
}
