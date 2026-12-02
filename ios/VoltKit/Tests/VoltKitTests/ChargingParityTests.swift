// Replays ios/Parity/charging-v1.json (tests/ParityExportCharging.java) against VoltKit's charging port.
//
// Precision: integers, booleans, enums, labels and every status string must match exactly. Numbers are Java's
// Double.toString, parsed back to the same bits. A case marked libm (its value passes through log, exp or pow: the
// stock finish, the pack model, the voltage reference's weights, FastChargeTaper's taper and fit, the slow finish's
// fade, the slowdown's warming) may differ from the JDK's by 1e-9 relative; every other number must match bit for bit.
// The traces run whole charges through ChargeEstimator, so each of their numbers is compared within 1e-9 relative;
// the tests count how many matched exactly.
import Foundation
import XCTest
@testable import VoltKit

typealias Store = ChargeSessionStore

enum ChargingParity {
    static func load() throws -> [String: Any] { try Parity.load("charging-v1.json") }

    /// A number as Java wrote it (Double.toString), or nil for JSON null.
    static func num(_ value: Any?) -> Double? {
        guard let text = value as? String else { return nil }
        return Double(text)!
    }

    static func numbers(_ value: Any?) -> [Double] { (value as! [Any]).map { num($0)! } }

    static func charger(_ value: Any?) -> Store.Charger? {
        guard let name = value as? String else { return nil }
        return Store.Charger(rawValue: name)!
    }
}

/// Compares numbers exactly, or within 1e-9 relative where allowed, and counts both.
final class NumberCheck {
    var exact = 0, close = 0
    func check(_ swift: Double?, _ java: Double?, libm: Bool, _ context: @autoclosure () -> String,
               file: StaticString = #filePath, line: UInt = #line) {
        switch (swift, java) {
        case (nil, nil): exact += 1
        case let (s?, j?):
            if s.bitPattern == j.bitPattern || s.isNaN && j.isNaN { exact += 1; return }
            if libm && s.isFinite && j.isFinite && abs(s - j) <= 1e-9 * max(abs(s), abs(j)) { close += 1; return }
            XCTFail("\(context()): Swift \(s) vs Java \(j)", file: file, line: line)
        default:
            XCTFail("\(context()): Swift \(String(describing: swift)) vs Java \(String(describing: java))", file: file, line: line)
        }
    }
}

final class ChargingParityTests: XCTestCase {
    // MARK: - Results

    /// One result array (ParityExportCharging.result): charging, watts, amps, limit, full, target, label, status, flags,
    /// reference charger, sessions, planning limit and full (1: the displayed minutes), limitRate.
    func assertResult(_ r: ChargingEstimate.Result?, _ expect: Any?, _ json: [String: Any], _ numbers: NumberCheck, libm: Bool,
                      _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let e = expect as? [Any] else {
            XCTAssertNil(r, "\(context): Java has no result", file: file, line: line)
            return
        }
        guard let r else { XCTFail("\(context): Swift has no result", file: file, line: line); return }
        let labels = json["labels"] as! [String], statuses = json["statuses"] as! [String]
        XCTAssertEqual(r.charging ? 1 : 0, e[0] as! Int, "\(context): charging", file: file, line: line)
        numbers.check(r.inputWatts, ChargingParity.num(e[1]), libm: libm, "\(context): watts", file: file, line: line)
        numbers.check(r.inputAmps, ChargingParity.num(e[2]), libm: libm, "\(context): amps", file: file, line: line)
        numbers.check(r.remainingMinutesToLimit, ChargingParity.num(e[3]), libm: libm, "\(context): minutes to the limit", file: file, line: line)
        numbers.check(r.remainingMinutesToFull, ChargingParity.num(e[4]), libm: libm, "\(context): minutes to 100%", file: file, line: line)
        numbers.check(r.targetPercent, ChargingParity.num(e[5]), libm: false, "\(context): target", file: file, line: line)
        let label = e[6] as! Int, status = e[7] as! Int
        XCTAssertEqual(r.label, label < 0 ? nil : labels[label], "\(context): label", file: file, line: line)
        XCTAssertEqual(r.status, status < 0 ? nil : statuses[status], "\(context): status", file: file, line: line)
        let flags = (r.learnedToLimit ? 1 : 0) | (r.learnedToFull ? 2 : 0) | (r.referenceToLimit ? 4 : 0) | (r.referenceToFull ? 8 : 0)
            | (r.stockVoltageToFull ? 16 : 0) | (r.stockPackModel ? 32 : 0) | (r.provisional ? 64 : 0) | (r.provisionalFull ? 128 : 0)
        XCTAssertEqual(flags, e[8] as! Int, "\(context): sources (learned, reference, pack model, provisional)", file: file, line: line)
        XCTAssertEqual(r.referenceCharger, ChargingParity.charger(e[9]), "\(context): reference charger", file: file, line: line)
        XCTAssertEqual(r.learnedSessions, e[10] as! Int, "\(context): sessions", file: file, line: line)
        planning(r.planningMinutesToLimit, r.remainingMinutesToLimit, e[11], numbers, libm, "\(context): Charge done by's minutes to the limit", file, line)
        planning(r.planningMinutesToFull, r.remainingMinutesToFull, e[12], numbers, libm, "\(context): Charge done by's minutes to 100%", file, line)
        numbers.check(r.limitRate, ChargingParity.num(e[13]), libm: libm, "\(context): limitRate", file: file, line: line)
    }

    private func planning(_ value: Double?, _ shown: Double?, _ expect: Any, _ numbers: NumberCheck, _ libm: Bool, _ context: String,
                          _ file: StaticString, _ line: UInt) {
        if let same = expect as? Int {
            XCTAssertEqual(same, 1, context, file: file, line: line)
            XCTAssertTrue(value != nil && shown != nil && value!.bitPattern == shown!.bitPattern, "\(context): Java plans with the displayed minutes",
                          file: file, line: line)
        } else {
            numbers.check(value, ChargingParity.num(expect), libm: libm, context, file: file, line: line)
        }
    }

    // MARK: - Units

    static let libmUnits: Set<String> = ["stock.estimate", "stock.finishMinutes", "pack.estimate", "pack.inferStartAge", "voltage.match",
                                         "taper.minutes", "taper.cvPoint", "finish.minutes"]

    func testUnitsMatchJava() throws {
        let json = try ChargingParity.load()
        XCTAssertEqual(json["estimatorVersion"] as? String, ChargingEstimate.ESTIMATOR_VERSION)
        let numbers = NumberCheck()
        let units = json["units"] as! [[String: Any]]
        var seen: [String: Int] = [:]
        for (index, unit) in units.enumerated() {
            let fn = unit["fn"] as! String, args = unit["args"] as! [Any], expect = unit["expect"]
            let libm = Self.libmUnits.contains(fn)
            let context = "\(fn) #\(index) \(args)"
            seen[fn, default: 0] += 1
            let n = { (i: Int) -> Double in ChargingParity.num(args[i])! }
            let on = { (i: Int) -> Double? in ChargingParity.num(args[i]) }
            func one(_ value: Double?) { numbers.check(value, ChargingParity.num(expect), libm: libm, context) }
            func many(_ values: [Double]?) {
                guard let e = expect as? [Any] else { XCTAssertNil(values, context); return }
                guard let values else { XCTFail("\(context): Swift nil"); return }
                XCTAssertEqual(values.count, e.count, context)
                for (v, x) in zip(values, e) { numbers.check(v, ChargingParity.num(x), libm: libm, context) }
            }
            switch fn {
            case "stock.estimate": one(Ut5MaxStockChargeReference.estimate(n(0), n(1), n(2), n(3), n(4), args[5] as! Bool))
            case "stock.finishMinutes": one(Ut5MaxStockChargeReference.finishMinutes(n(0), n(1)))
            case "stock.bulkPlanningWeight": one(Ut5MaxStockChargeReference.bulkPlanningWeight(n(0), n(1)))
            case "fast.estimate": one(Ut5MaxFastChargeReference.estimate(n(0), n(1), n(2), n(3), n(4), args[5] as! Bool))
            case "pack.estimate":
                let e = Ut5MaxStockPackModel.estimate(n(0), n(1), n(2), n(3), n(4), n(5), n(6))
                many(e.map { [$0.display, $0.planning] })
            case "pack.inferStartAge":
                let minutes = ChargingParity.numbers(args[0]), amps = ChargingParity.numbers(args[1])
                one(Ut5MaxStockPackModel.inferStartAge(minutes, amps, minutes.count))
            case "voltage.match":
                let m = Ut5MaxStockVoltageReference.match(n(0), n(1), n(2), n(3))
                many(m.map { [$0.minutes, $0.weight] })
            case "taper.minutes": one(FastChargeTaper.minutes(n(0), n(1), n(2), nil))
            case "taper.cvPoint":
                let cv = FastChargeTaper.cvPoint(n(0), n(1), n(2), n(3))
                guard let e = expect as? [Any] else { XCTAssertNil(cv, context); continue }
                guard let cv else { XCTFail("\(context): Swift nil"); continue }
                for (i, v) in [cv.cvSoc, cv.bulk, cv.tail, cv.full].enumerated() { numbers.check(v, ChargingParity.num(e[i]), libm: true, context) }
                XCTAssertEqual(cv.stage, e[4] as! Bool, context); XCTAssertEqual(cv.deep, e[5] as! Bool, context)
                for (i, target) in [60.0, 80, 90, 95, 100].enumerated() {
                    numbers.check(cv.minutesTo(target), ChargingParity.num(e[6 + i]), libm: true, "\(context) to \(target)")
                }
            case "taper.bulkAh": one(FastChargeTaper.bulkAh(n(0)))
            case "finish.shape":
                let s = FinishAllowance.shape(args[0] as! Int, ChargingParity.charger(args[1]), n(2), n(3))
                guard let e = expect as? [Any] else { XCTAssertNil(s, context); continue }
                guard let s else { XCTFail("\(context): Swift nil"); continue }
                for (i, v) in [s.from, s.ccAhFrom, s.ccAhPerPercent, s.fadeMinutes, s.endFraction, s.amps].enumerated() {
                    numbers.check(v, ChargingParity.num(e[i]), libm: false, context)
                }
                XCTAssertEqual(s.seed, e[6] as! Bool, context)
            case "finish.fullAmps":
                let shape = args[0] as! Bool ? FinishAllowance.GT3_MAX_STOCK : FinishAllowance.generic(10.4)
                one(FinishAllowance.fullAmps(shape, n(1), n(2), args[3] as! Bool))
            case "finish.minutes":
                let shape = args[0] as! Bool ? FinishAllowance.GT3_MAX_STOCK : FinishAllowance.generic(10.4)
                one(FinishAllowance.minutes(shape, n(1), n(2), n(3), n(4), n(5)))
            case "usable.combine":
                let recordings = (args[0] as! [Any]).map { ChargingParity.numbers($0) }
                let l = UsableCapacity.combine(recordings)
                guard let e = expect as? [Any] else { XCTAssertNil(l, context); continue }
                guard let l else { XCTFail("\(context): Swift nil"); continue }
                numbers.check(l.ahPer100, ChargingParity.num(e[0]), libm: false, context)
                XCTAssertEqual(l.recordings, e[1] as! Int, context); XCTAssertEqual(l.provisional, e[2] as! Bool, context)
            case "usable.usable": one(UsableCapacity.usable(UsableCapacity.Learned(ahPer100: n(0), recordings: 2, provisional: false), n(1)))
            case "usable.minutes": one(UsableCapacity.minutes(n(0), n(1), n(2), n(3), n(4)))
            case "slowdown.coldExplains": XCTAssertEqual(ChargeSlowdown.coldExplains(on(0), n(1), n(2)), expect as! Bool, context)
            case "estimate.extraBulkMinutes": one(ChargingEstimate.extraBulkMinutes(n(0), n(1), n(2), n(3), on(4), n(5), n(6), n(7)))
            case "slowdown.risen":
                XCTAssertEqual(ChargeSlowdown.risen(ChargingParity.charger(args[0]), n(1), n(2), Int64(args[3] as! Int), Int64(args[4] as! Int),
                                                   Int64(args[5] as! Int)), expect as! Bool, context)
            case "matcher.estimate":
                let stage: [[Double]] = [[104.3, 53.79, 31.5], [102.1, 54.05, 23.5], [90.3, 54.09, 21.4], [77.9, 54.14, 18.4], [64.5, 54.19, 14.4],
                                         [52.6, 54.26, 9.4], [45.0, 54.30, 5.3], [39.1, 54.34, 1.3]]
                one(ChargeTaperMatcher.estimate(n(0), n(1), stage))
            case "learned.closer": XCTAssertEqual(LearnedChargerMatch.closer(n(0), n(1), n(2))?.rawValue, expect as? String, context)
            case "estimate.calculate":
                let state = ChargingEstimate.Value(on(0), args[8] as! Bool, 1)
                let volts = ChargingEstimate.Value(on(1), true, Int64(args[3] as! Int)), amps = ChargingEstimate.Value(on(2), true, Int64(args[4] as! Int))
                let soc = ChargingEstimate.Value(on(5), on(5) != nil, 1), rated = ChargingEstimate.Value(on(6), on(6) != nil, 1)
                let limit = ChargingEstimate.Value(on(7), on(7) != nil, 1)
                assertResult(ChargingEstimate.calculate(state, volts, amps, soc, rated, limit), expect, json, numbers, libm: false, context)
            case "estimate.knownFullCutoff": XCTAssertEqual(ChargingEstimate.knownFullCutoff(args[0] as? String), expect as? String, context)
            default: XCTFail("unknown unit \(fn)")
            }
        }
        XCTAssertGreaterThan(units.count, 3000)
        XCTAssertEqual(seen.count, 23, "every kind of unit case is replayed")
        print("charging units: \(units.count) cases, \(numbers.exact) numbers exact, \(numbers.close) within 1e-9 (libm)")
    }

    // MARK: - Curves

    static func curves(_ json: [String: Any]) -> [Store.Curve] {
        (json["curves"] as! [[String: Any]]).map { item in
            let charger = ChargingParity.charger(item["charger"])!
            if let evidence = item["evidence"] as? [[String: Any]] {
                let sessions = evidence.map { e -> Store.Evidence in
                    let finish = (e["finish"] as? [Any]).map { points in
                        Store.FinishingCurve(points: points.map { p in
                            let v = ChargingParity.numbers(p)
                            return Store.FinishPoint(mono: Int64(v[0]), soc: v[1], power: abs(v[2]), voltage: v[3])
                        })
                    }
                    return Store.Evidence(minutes: ChargingParity.numbers(e["minutes"]), watts: ChargingParity.numbers(e["watts"]), finishing: finish)
                }
                return Store.Curve(profile: "fixture", charger: charger, sessions: sessions)
            }
            let s = item["state"] as! [String: Any]
            let finishing = (s["finishing"] as! [[String: Any]])
            return Store.Curve(profile: "fixture", charger: charger, qualifiedSessions: s["qualified"] as! Int,
                               minutes: ChargingParity.numbers(s["minutes"]), watts: ChargingParity.numbers(s["watts"]),
                               counts: s["counts"] as! [Int], sources: (s["sources"] as! [String]).map { UInt64($0)! },
                               singleWatts: s["singleWatts"] as! [Bool], familyWatts: ChargingParity.numbers(s["familyWatts"]),
                               finishing: finishing.map { f in
                                   Store.FinishingCurve(points: (f["points"] as! [Any]).map { p in
                                       let v = ChargingParity.numbers(p)
                                       return Store.FinishPoint(mono: Int64(v[0]), soc: v[1], power: v[2], voltage: v[3])
                                   })
                               },
                               finishingSource: finishing.map { UInt64($0["source"] as! String)! })
        }
    }

    func testCurvesMatchJava() throws {
        let json = try ChargingParity.load()
        let numbers = NumberCheck()
        let items = json["curves"] as! [[String: Any]]
        let curves = Self.curves(json)
        var checked = 0
        for (c, (item, curve)) in zip(items, curves).enumerated() {
            for q in item["queries"] as! [[String: Any]] {
                let fn = q["fn"] as! String, args = ChargingParity.numbers(q["args"]), expect = q["expect"]
                let soc = args[0], x = args[1]
                let context = "curve \(c) \(fn)(\(soc), \(x))"
                func duration(_ d: Store.Duration?) {
                    guard let e = expect as? [Any] else { XCTAssertNil(d, context); return }
                    guard let d else { XCTFail("\(context): Swift nil"); return }
                    numbers.check(d.minutes, ChargingParity.num(e[0]), libm: false, context)
                    XCTAssertEqual(d.sessions, e[1] as! Int, context)
                    XCTAssertEqual(d.provisional, e[2] as! Bool, context); XCTAssertEqual(d.single, e[3] as! Bool, context)
                    numbers.check(d.joinedAt, ChargingParity.num(e[4]), libm: false, context)
                }
                switch fn {
                case "estimate": duration(curve.estimate(soc, x))
                case "estimateProvisional": duration(curve.estimateProvisional(soc, x))
                case "estimateJoined": duration(curve.estimateJoined(soc, x, true))
                case "estimateJoinedStrict": duration(curve.estimateJoined(soc, x, false))
                case "estimateFinishing": duration(curve.estimateFinishing(soc, x))
                case "estimateFinishingVolts":
                    let volts = c < 7 ? (curve.charger == .stock ? 50.2 : 51.0) : (curve.charger == .stock ? 52.5 : 53.0)
                    duration(curve.estimateFinishing(soc, x, volts + 0.3))
                case "powerMatch": XCTAssertEqual(curve.powerMatch(soc, x).rawValue, expect as? String, context)
                case "powerMatchSingle": XCTAssertEqual(curve.powerMatch(soc, x, true).rawValue, expect as? String, context)
                case "familyPowerMatch": XCTAssertEqual(curve.familyPowerMatch(soc, x).rawValue, expect as? String, context)
                case "familyWatts": numbers.check(curve.familyWatts(soc), ChargingParity.num(expect), libm: false, context)
                case "hasFinishingCoverage": XCTAssertEqual(curve.hasFinishingCoverage(soc), expect as! Bool, context)
                default: XCTFail("unknown query \(fn)")
                }
                checked += 1
            }
            for o in item["observed"] as! [[String: Any]] {
                let args = o["args"] as! [Any]
                let soc = ChargingParity.num(args[0])!, limit = ChargingParity.num(args[1]), volts = ChargingParity.num(args[2])!
                let amps = ChargingParity.num(args[3])!, provisional = args[4] as! Bool
                let now = ChargingEstimate.Value(soc, true, 9)
                let base = ChargingEstimate.calculate(ChargingEstimate.Value(1, true, 9), ChargingEstimate.Value(volts, true, 9),
                                                      ChargingEstimate.Value(amps, true, 9), now, ChargingEstimate.Value(12.8, true, 9),
                                                      ChargingEstimate.Value(limit, limit != nil, 9))
                assertResult(ChargingEstimate.withObservedCurve(base, now, curve, provisional), o["expect"], json, numbers, libm: false,
                             "curve \(c) withObservedCurve(\(soc), \(String(describing: limit)), \(amps), provisional \(provisional))")
                checked += 1
            }
        }
        XCTAssertEqual(curves.count, 9)
        XCTAssertGreaterThan(checked, 3000)
        print("charging curves: \(checked) cases, \(numbers.exact) numbers exact, \(numbers.close) within 1e-9")
    }

    // MARK: - Traces

    func testTracesMatchJava() throws {
        let json = try ChargingParity.load()
        let curves = Self.curves(json)
        let statuses = json["statuses"] as! [String]
        let numbers = NumberCheck()
        var steps = 0, frames = 0
        let traces = json["traces"] as! [[String: Any]]
        for trace in traces {
            let name = trace["name"] as! String
            let setup = trace["setup"] as! [String: Any]
            let usable = (setup["usable"] as? [Any]).map {
                UsableCapacity.Learned(ahPer100: ChargingParity.num($0[0])!, recordings: $0[1] as! Int, provisional: $0[2] as! Bool)
            }
            let estimator = ChargeEstimator(setup: ChargeEstimator.Setup(
                profile: "fixture", serial: "serial", referenceProduct: setup["reference"] as! Int, finishProduct: setup["finish"] as! Int,
                chosenCharger: ChargingParity.charger(setup["chosen"]),
                stockCurve: (setup["stockCurve"] as? Int).map { curves[$0] }, fastCurve: (setup["fastCurve"] as? Int).map { curves[$0] },
                usable: usable))
            let alert = ChargingParity.num(setup["alert"])
            let base = Int64(trace["base"] as! Int)
            let frameList = (trace["frames"] as! [String]).map { line -> ChargeEstimator.Frame in
                let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                let d = { (i: Int) -> Double? in f[i].isEmpty ? nil : Double(f[i])! }
                let now = base + Int64(f[0])!
                let frameMs = Int64(f[5])!
                var frame = ChargeEstimator.Frame(nowMs: now, chargingState: d(1), soc: d(2), volts: d(3), amps: d(4),
                                                  frameMs: frameMs == -1 ? now : frameMs, temperatureC: d(6), ratedAh: d(7), limit: d(8))
                frame.linked = f[9] == "1"
                return frame
            }
            var expected: [Int: [Any]] = [:]
            for step in trace["steps"] as! [[Any]] { expected[step[0] as! Int] = step }
            for (i, f) in frameList.enumerated() {
                // The Java loop: observe, the computed estimate, the hold, then the alert's estimate on every frame.
                estimator.observe(f)
                let computed = estimator.computedEstimate(f, f.limit)
                let holding = estimator.hold.holding("fixture", f.nowMs)
                let shown = holding ? ChargingEstimate.estimating(computed) : computed
                var alertShown: ChargingEstimate.Result?
                if let alert {
                    let alertComputed = estimator.computedEstimate(f, alert)
                    alertShown = holding ? ChargingEstimate.estimating(alertComputed) : alertComputed
                }
                frames += 1
                guard let e = expected[i] else { continue }
                steps += 1
                let context = "\(name), frame \(i)"
                XCTAssertEqual(estimator.charger(f.nowMs), ChargingParity.charger(e[1]), "\(context): charger in effect")
                XCTAssertEqual(holding, e[2] as! Bool, "\(context): plug-in hold")
                let slowed = estimator.slowdown.state("fixture", f.nowMs)
                XCTAssertEqual(slowed.slowed, e[3] as! Bool, "\(context): slowed")
                XCTAssertEqual(slowed.cause?.rawValue, e[4] as? String, "\(context): slowdown cause")
                XCTAssertEqual(slowed.coldTail, e[5] as! Bool, "\(context): cold tail")
                numbers.check(slowed.warmRate, ChargingParity.num(e[6]), libm: true, "\(context): warm rate")
                let progress = estimator.progress.progress("fixture", f.nowMs)
                if let p = e[7] as? [Any] {
                    if let progress {
                        for (k, v) in [progress.ageMinutes, progress.startSoc].enumerated() {
                            numbers.check(v, ChargingParity.num(p[k]), libm: true, "\(context): progress \(k)")
                        }
                        XCTAssertEqual(progress.startObserved, p[2] as! Bool, "\(context): start seen")
                        XCTAssertEqual(progress.ageInferred, p[3] as! Bool, "\(context): age inferred")
                        for (k, v) in [progress.levelMinutes, progress.peakAmps, progress.lowMinutes].enumerated() {
                            numbers.check(v, ChargingParity.num(p[4 + k]), libm: false, "\(context): progress \(4 + k)")
                        }
                    } else { XCTFail("\(context): Swift has no progress") }
                } else { XCTAssertNil(progress, "\(context): progress") }
                let steady = estimator.current.steady("fixture", ChargingEstimate.Value(f.amps, f.amps != nil, f.frameMs), f.nowMs)
                numbers.check(steady?.number, ChargingParity.num(e[8]), libm: false, "\(context): averaged current")
                numbers.check(estimator.taper.tau(), ChargingParity.num(e[9]), libm: true, "\(context): taper tau")
                assertResult(computed, e[10], json, numbers, libm: true, "\(context): computed")
                if let same = e[11] as? Int {
                    XCTAssertEqual(same, 0); XCTAssertFalse(holding, "\(context): Java shows the computed estimate")
                } else {
                    assertResult(shown, e[11], json, numbers, libm: true, "\(context): shown")
                }
                numbers.check(ChargingEstimate.minutesToFullBesideLimit(shown, f.soc), ChargingParity.num(e[12]), libm: true, "\(context): beside the limit")
                let besideStatus = e[13] as! Int
                XCTAssertEqual(ChargingEstimate.statusBesideLimit(shown, f.soc), besideStatus < 0 ? nil : statuses[besideStatus], "\(context): status beside")
                let snapshot = ChargingEstimate.recordingSnapshot(computed)
                XCTAssertEqual(snapshot.fullSource?.rawValue ?? "", e[14] as! String, "\(context): recorded source to 100%")
                XCTAssertEqual(snapshot.limitSource?.rawValue ?? "", e[15] as! String, "\(context): recorded source to the limit")
                let cutoff = e[16] as! Int
                XCTAssertEqual(ChargingEstimate.knownFullCutoff(shown?.status), cutoff < 0 ? nil : statuses[cutoff], "\(context): known cutoff")
                if alert != nil {
                    assertResult(alertShown, e[17], json, numbers, libm: true, "\(context): alert estimate")
                    numbers.check(ChargingEstimate.minutesToAlert(alertShown, shown), ChargingParity.num(e[18]), libm: true, "\(context): minutes to the alert")
                }
            }
        }
        XCTAssertGreaterThan(traces.count, 30)
        print("charging traces: \(traces.count) charges, \(frames) frames, \(steps) steps checked, \(numbers.exact) numbers exact, "
              + "\(numbers.close) within 1e-9 (libm)")
    }
}
