// Replays ios/Parity/charging-views-v1.json (tests/ParityExportChargingViews.java): the charge history's estimate trace
// and chart series over saved journals, the HISTORY card's bars, the chart cursor's trace line, the time tile's switch
// and touch, the learned-curve charts and their words, ChargingFit's plans at every height where the plan's decision
// changes, ChargePictureFit, ChargePercentShade, the picture tables' placement, ChargeTrackShape, the charging pill and
// ChargeBarDrag (rules, gates, touches, commits). Every value is compared exactly (floats and doubles by their bits),
// except the tokens Java writes as "e": values through log10, pow, hypot or exp (niceCeiling, the chart scales, the
// cut-off's blur and phi), compared within 1e-8 relative because the JDK and Darwin's or glibc's libm may differ in
// the last bit.
import Foundation
import XCTest
@testable import VoltKit

final class ChargingViewsParityTests: XCTestCase {
    typealias Store = ChargeSessionStore
    static var cached: [String: Any]?
    func json() throws -> [String: Any] {
        if let cached = Self.cached { return cached }
        let loaded = try Parity.load("charging-views-v1.json")
        Self.cached = loaded
        return loaded
    }

    // MARK: Tokens

    @nonobjc static func pf(_ t: Substring) -> Float { Float(bitPattern: UInt32(t.dropFirst(), radix: 16)!) }
    @nonobjc static func pf(_ t: String) -> Float { pf(Substring(t)) }
    static func pd(_ t: String) -> Double? { t == "-" ? nil : Double(bitPattern: UInt64(t.dropFirst(), radix: 16)!) }
    static func f(_ x: Float) -> String { let h = String(x.bitPattern, radix: 16); return "f" + String(repeating: "0", count: 8 - h.count) + h }
    static func d(_ x: Double?) -> String {
        guard let x else { return "-" }
        let h = String(x.bitPattern, radix: 16)
        return "d" + String(repeating: "0", count: 16 - h.count) + h
    }
    /// A value through libm: Java's "e" token; non-finite ones travel as "d".
    static func e(_ x: Double) -> String { x.isFinite ? "e" + String(format: "%.9e", x) : d(x) }
    /// A float computed from a libm value: Java's "g" token.
    static func g(_ x: Float) -> String { x.isFinite ? "g" + String(format: "%.6e", Double(x)) : f(x) }
    static func b(_ x: Bool) -> String { x ? "1" : "0" }
    @nonobjc static func n(_ x: Int?) -> String { x.map(String.init) ?? "-" }
    @nonobjc static func n(_ x: Int64?) -> String { x.map { String($0) } ?? "-" }
    static func s(_ x: String?) -> String { x ?? "<null>" }
    static func floats(_ a: [Float]) -> String { a.map(f).joined(separator: ",") }
    static func parseFloats(_ t: String) -> [Float] { t.isEmpty ? [] : t.split(separator: ",").map(pf) }
    static func parseInts(_ t: String) -> [Int] { t.isEmpty || t == "-" ? [] : t.split(separator: ",").map { Int($0)! } }
    static func bool(_ t: String) -> Bool { t == "1" }

    /// Equal, token by token (space-separated), "e" tokens within 1e-8 relative.
    static func same(_ expected: String, _ actual: String) -> Bool {
        if expected == actual { return true }
        let a = expected.split(separator: " ", omittingEmptySubsequences: false), b = actual.split(separator: " ", omittingEmptySubsequences: false)
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) where x != y {
            // "e": a double through libm, within 1e-8; "g": a float computed from one, within 1e-6 (one float step).
            guard let kind = x.first, kind == "e" || kind == "g", y.first == kind, let u = Double(x.dropFirst()), let v = Double(y.dropFirst()) else { return false }
            let tolerance = kind == "e" ? 1e-8 : 1e-6
            if abs(u - v) > tolerance * Swift.max(abs(u), abs(v)) + 1e-30 { return false }
        }
        return true
    }
    func expect(_ expected: [String], _ actual: [String], _ context: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        if expected.count != actual.count || zip(expected, actual).contains(where: { !Self.same($0, $1) }) {
            XCTFail("\(context())\n expected \(expected)\n actual   \(actual)", file: file, line: line)
        }
    }
    func cases(_ group: String) throws -> [(in: [String], out: [String])] {
        let list = try XCTUnwrap(try json()[group] as? [[String: Any]], group)
        return list.map { ($0["in"] as! [String], $0["out"] as! [String]) }
    }

    // MARK: Recordings: ChargeEstimateHistory, ChargeChartData, ChargeHistoryBars.of

    func testRecordings() throws {
        let recordings = try XCTUnwrap(try json()["recordings"] as? [[String: Any]])
        XCTAssertEqual(recordings.count, 10)
        var points = 0
        for r in recordings {
            let name = r["name"] as! String, id = r["id"] as! String
            let session = try XCTUnwrap(Store.Session.parse(Data((r["journal"] as! String).utf8)), name)
            let history = Store.HistorySession(id: id, facts: Store.Facts.of(session), session: session)
            for (key, toLimit) in [("full", false), ("limit", true)] {
                let actual = ChargeEstimateHistory.build(history, toLimit: toLimit).map { p in
                    [Self.d(p.elapsedMinutes), String(p.wallMs), Self.d(p.remainingMinutes), Self.d(p.actualRemainingMinutes), Self.n(p.predictedFinishWallMs),
                     Self.n(p.actualFinishWallMs), Self.b(p.gap), Self.b(p.actualGap), p.estimate?.version ?? "-"].joined(separator: " ")
                }
                points += actual.count
                expect(r[key] as! [String], actual, "\(name) \(key)")
            }
            for (key, fahrenheit) in [("chartC", false), ("chartF", true)] {
                var actual: [String] = []
                for series in ChargeChartData.build(history, fahrenheit: fahrenheit) {
                    let c = series.chart
                    actual.append([c.key, series.label, c.unit, String(c.color, radix: 16), String(c.index), Self.e(c.scale.min), Self.e(c.scale.max),
                                   Self.b(c.available)].joined(separator: " "))
                    actual.append(c.values.map { "\($0.time):\(Self.d($0.value)):\($0.segment)" }.joined(separator: " "))
                    XCTAssertFalse(series.legend.isEmpty)
                }
                expect(r[key] as! [String], actual, "\(name) \(key)")
            }
            let charge = try XCTUnwrap(ChargeHistoryBars.of(history))
            XCTAssertEqual(r["charge"] as? String, [Self.d(charge.from), Self.d(charge.to), String(charge.ms)].joined(separator: ","), name)
        }
        XCTAssertGreaterThan(points, 1000)
        XCTAssertNil(ChargeHistoryBars.of(nil))
        XCTAssertTrue(ChargeEstimateHistory.build(nil, toLimit: false).isEmpty)
        XCTAssertTrue(ChargeChartData.build(nil, fahrenheit: false).isEmpty)
    }

    // MARK: Learned curves

    static func summary(_ c: [String: Any]) -> Store.Summary {
        let jump = (c["jump"] as! String).split(separator: ",").map { Int($0)! }
        let finish = (c["finish"] as! String).split(separator: " ").map { pd(String($0))! }
        let bins = (c["bins"] as! [String]).map { line -> Store.Summary.Bin in
            let t = line.split(separator: " ").map(String.init)
            return Store.Summary.Bin(percent: Int(t[0])!, coverage: Store.Summary.Coverage(rawValue: t[1])!, sessions: Int(t[2])!, minutes: pd(t[3]),
                                     watts: pd(t[4]), finishCovered: bool(t[5]), outsideTemperature: bool(t[6]))
        }
        return Store.Summary(charger: Store.Charger(rawValue: c["charger"] as! String)!, qualifiedSessions: c["sessions"] as! Int, finishStarts: finish,
                             bins: bins, jumpFrom: jump[0], jumpTo: jump[1], jumpRecordings: jump[2])
    }

    func testLearnedCurves() throws {
        let entries = try XCTUnwrap(try json()["summaries"] as? [[String: Any]])
        var summaries: [Store.Summary] = []
        for (index, c) in entries.enumerated() {
            if c["list"] != nil {
                let picked: [Store.Summary?] = [summaries[2], nil, summaries[6], summaries[0], summaries[4]]
                let order = LearnedCurveChart.of(picked).map { "\($0.charger.rawValue):\($0.recordings)" }.joined(separator: " ")
                XCTAssertEqual(order, c["order"] as? String)
                continue
            }
            let summary = Self.summary(c)
            summaries.append(summary)
            let chart = try XCTUnwrap(LearnedCurveChart.of(summary))
            XCTAssertEqual(chart.signature(), c["signature"] as? String, "summary \(index)")
            let tokens = [Self.n(chart.recordings), Self.n(chart.unlisted), Self.n(chart.finishFrom), Self.e(chart.scaleMax), Self.n(chart.slowest),
                          Self.d(chart.toFullMinutes), Self.n(chart.toFullFrom), Self.b(chart.outsideTemperature), Self.n(chart.jumpFrom), Self.n(chart.jumpTo),
                          chart.why().rawValue, Self.b(chart.any()), Self.n(chart.learnedFrom()), Self.n(chart.learnedTo()), Self.b(chart.jumps())].joined(separator: " ")
            expect([c["chart"] as! String], [tokens], "summary \(index) chart")
            XCTAssertEqual("[" + chart.runs.map(\.description).joined(separator: ", ") + "]", c["runs"] as? String)
            XCTAssertEqual("[" + chart.learned.map(\.description).joined(separator: ", ") + "]", c["learned"] as? String)
            XCTAssertEqual("[" + chart.gaps.map(\.description).joined(separator: ", ") + "]", c["gaps"] as? String)
            XCTAssertEqual("[" + chart.legend().map(\.rawValue).joined(separator: ", ") + "]", c["legend"] as? String)
            typealias W = LearnedCurveWords
            var words = [W.title(chart.charger), W.recordings(chart.recordings), W.axis(), W.finish()]
            if chart.scaleMax > 0 { words.append(W.minutes(chart.scaleMax)) }
            if chart.any() { words.append(W.learned(chart.learnedFrom(), chart.learnedTo())) }
            if chart.finishFrom >= 0 { words.append(W.finishFrom(chart.finishFrom)) }
            if chart.jumps() { words.append(W.jump(chart.jumpFrom, chart.jumpTo)) }
            words += chart.gaps.map(W.gap)
            if chart.unlisted > 0 { words.append(W.more(chart.unlisted)) }
            if chart.toFullMinutes.isFinite { words.append(W.toFull(chart.toFullFrom, chart.toFullMinutes)) }
            words += chart.runs.map { W.spokenRun($0.coverage, $0.from, $0.to) }
            words += chart.legend().map(W.kind)
            expect(c["words"] as! [String], words, "summary \(index) words")
        }
        XCTAssertGreaterThanOrEqual(summaries.count, 23)
        XCTAssertNil(LearnedCurveChart.of(nil as Store.Summary?))
        XCTAssertTrue(LearnedCurveChart.of(nil as [Store.Summary?]?).isEmpty)
    }

    func testNiceAndWords() throws {
        typealias W = LearnedCurveWords
        for c in try cases("nice") {
            let actual: [String]
            switch c.in[0] {
            case "minutes": actual = [W.minutes(Self.pd(c.in[1])!)]
            case "toFull": actual = [W.toFull(18, Self.pd(c.in[1])!)]
            case "counts": let k = Int(c.in[1])!; actual = [W.recordings(k), W.more(k), W.percent(k * 25)]
            case "states": actual = [W.emptyTitle(), W.empty(), W.unusable(), W.temperature(), W.tooLittle()]
            default: actual = [Self.e(LearnedCurveChart.niceCeiling(Self.pd(c.in[0])!))]
            }
            expect(c.out, actual, "nice \(c.in)")
        }
    }

    // MARK: History bars and the trace line

    func testBars() throws {
        var count = 0
        for c in try cases("bars") {
            let i = c.in
            let actual: [String]
            switch i[0] {
            case "max":
                let w = Self.pf(i[1])
                actual = [String(ChargeHistoryBars.maxBars(w)), String(ChargeHistoryBars.slots(w, 3)), String(ChargeHistoryBars.slots(w, 10))]
            case "width": actual = [Self.f(ChargeHistoryBars.barWidth(Self.pf(i[1]), Int(i[2])!))]
            case "fills":
                let charges: [ChargeHistoryBars.Charge?] = i[1].isEmpty ? [] : i[1].split(separator: ";").map { text in
                    let p = text.split(separator: ",").map(String.init)
                    return ChargeHistoryBars.Charge(from: Self.pd(p[0])!, to: Self.pd(p[1])!, ms: Int64(p[2])!)
                }
                let last = ChargeHistoryBars.last(charges)
                actual = [ChargeHistoryBars.fills(charges, Int(i[2])!).map { Self.d($0) }.joined(separator: ","),
                          ChargeHistoryBars.line(failed: false, charges).rawValue, ChargeHistoryBars.line(failed: true, charges).rawValue,
                          last.map { [Self.d($0.from), Self.d($0.to), String($0.ms)].joined(separator: ",") } ?? "-",
                          Self.d(charges.isEmpty ? 0 : charges[0]!.gained())]
            case "fills-null": actual = [ChargeHistoryBars.line(failed: false, nil).rawValue, String(ChargeHistoryBars.fills(nil, 3).count)]
            default: XCTFail("bars \(i)"); continue
            }
            count += 1
            expect(c.out, actual, "bars \(i)")
        }
        XCTAssertGreaterThan(count, 800)
    }

    func testTrace() throws {
        for c in try cases("trace") {
            if c.in[0] == "version" {
                let v: String? = c.in[1] == "<null>" ? nil : c.in[1]
                var actual = [Self.s(ChargeTraceDetail.shortVersion(v))]
                for r in [ChargeTraceDetail.Rung.full, .wrapped, .shortVersion, .noVersion] { actual.append(Self.s(ChargeTraceDetail.shown(v, r))) }
                expect(c.out, actual, "trace \(c.in)")
            } else {
                let r = ChargeTraceDetail.pick(fullLine: Self.pf(c.in[1]), version: Self.pf(c.in[2]), shortVersion: Self.pf(c.in[3]), room: Self.pf(c.in[4]))
                expect(c.out, [r.rawValue], "trace \(c.in)")
            }
        }
    }

    // MARK: The time tile

    static func sw(_ s: ChargeTimeReadings.Switch) -> String {
        [String(s.resting), String(s.target), String(s.direction), f(s.progress), b(s.dragging), b(s.atRest), f(s.goal),
         f(ChargeTimeReadings.dotFill(s, ChargeTimeReadings.LIMIT)), f(ChargeTimeReadings.dotFill(s, ChargeTimeReadings.FULL))].joined(separator: " ")
    }

    func testTimeTile() throws {
        typealias R = ChargeTimeReadings
        var scripts = 0
        for c in try cases("tile") {
            switch c.in[0] {
            case "fade":
                let p = Self.pf(c.in[1]), dir = Int(c.in[2])!
                expect(c.out, [Self.f(R.outgoingAlpha(p)), Self.f(R.incomingAlpha(p)), Self.f(R.outgoingShift(p, dir)), Self.f(R.incomingShift(p, dir))], "fade \(c.in)")
            case "tapDirection": expect(c.out, [String(R.tapDirection(Int(c.in[1])!, Self.bool(c.in[2])))], "tap \(c.in)")
            default:
                scripts += 1
                let touch = c.in.contains { $0.hasPrefix("begin") || $0 == "cut" }
                var s = R.Switch(), t = R.Touch()
                var actual: [String] = []
                for op in c.in {
                    let p = op.split(separator: " ").map(String.init)
                    var result = ""
                    switch p[0] {
                    case "tap": result = String(s.tap(p[1] == "1"))
                    case "step": s.step(Float(p[1])!)
                    case "startDrag": s.startDrag()
                    case "drag": s.drag(Float(p[1])!)
                    case "release": result = String(s.release(Int(p[1])!))
                    case "cancel": s.cancelDrag()
                    case "settle": s.settle()
                    case "rest": s.rest(Int(p[1])!)
                    case "begin": t.begin(p[1] == "1")
                    case "end": t.end()
                    case "cut": result = Self.b(t.cut())
                    case "changed": result = Self.b(t.changed(p[1] == "1"))
                    default: XCTFail(op)
                    }
                    actual.append(result + "|" + (touch ? "\(t.phase) \(Self.b(t.own)) \(Self.b(t.dead))" : Self.sw(s)))
                }
                expect(c.out, actual, "tile script \(c.in)")
            }
        }
        XCTAssertEqual(scripts, 16)
    }

    // MARK: ChargingFit

    static func plan(_ p: ChargingFit.Plan) -> String {
        [b(p.line), b(p.shortLine), b(p.percent), f(p.percentScale), String(p.stageHeight), String(p.photoHeight), b(p.track), b(p.readings),
         String(p.readingsGap), String(p.kept), b(p.photo)].joined(separator: " ")
    }

    func testPlans() throws {
        var count = 0
        for c in try cases("plans") {
            let v = c.in
            let inner = Int(v[0])!, line = Int(v[1])!, short = Int(v[2])!, percent = Int(v[3])!, readings = Int(v[4])!, density = Self.pf(v[5])
            let p = Self.bool(v[6]) ? ChargingFit.plan(inner, line, short, percent, readings, density, keepLine: true)
                : ChargingFit.plan(inner, line, short, percent, readings, density)
            expect(c.out, [Self.plan(p), String(p.stacked(line, short, ChargingFit.dp(4, density), readings))], "plan \(v)")
            // Text is never shrunk by a plan: the line keeps its words or takes its short form, never a scale.
            XCTAssertTrue(p.percentScale <= 1)
            count += 1
        }
        XCTAssertGreaterThan(count, 3000)
    }

    func testFitRules() throws {
        for c in try cases("fitRules") {
            let v = c.in
            let actual: [String]
            switch v[0] {
            case "photoStage": actual = [String(ChargingFit.photoStage(Self.pf(v[1])))]
            case "scaled":
                let h = Int(v[1])!, scale = Self.pf(v[2]), density = Self.pf(v[3])
                actual = [String(ChargingFit.scaled(h, scale)), Self.b(ChargingFit.readable(h, scale, density))]
            case "noPhotoTop": actual = [String(ChargingFit.noPhotoTop(Int(v[1])!, Int(v[2])!, Int(v[3])!))]
            case "tile":
                let t = ChargingFit.tile(clean: Self.bool(v[1]), Self.pf(v[2]), Self.pf(v[3]))
                actual = [String(t.insetDp), Self.b(t.icon), Self.f(t.labelMinScale)]
            case "extraFits":
                let inner = Int(v[1])!
                let without = ChargingFit.plan(inner, 40, 25, 180, 170, 2.625), with = ChargingFit.plan(inner, 40, 25, 180, 214, 2.625)
                actual = [Self.b(ChargingFit.extraFits(with, without)), Self.b(ChargingFit.extraFits(without, without))]
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "fit \(v)")
        }
    }

    // MARK: ChargePictureFit and the pictures

    static func fit(_ fit: ChargePictureFit.Fit, _ width: Float) -> String {
        [f(fit.text), f(fit.box), f(fit.percentTop), f(fit.floor), f(fit.shadeSize()), f(fit.boxShare(width))].joined(separator: " ")
    }

    func testSlots() throws {
        var count = 0
        for c in try cases("slots") {
            let v = c.in
            let i = v.prefix(5).map { Int($0)! }, x = v.dropFirst(5).map { Self.pf($0) }
            let slot = ChargePictureFit.cleanSlot(i[0], i[1], i[2], i[3], i[4], x[0], x[1], x[2], x[3], x[4], x[5], x[6], x[8])
            let grown = ChargePictureFit.cleanSlot(i[0], i[1], i[2], i[3], i[4], x[0], x[1], x[2], x[3], x[4], x[5], x[6], x[7], x[8])
            expect(c.out, [Self.plan(slot.plan), Self.fit(slot.fit, x[0]), Self.fit(grown.fit, x[0])], "slot \(v)")
            count += 1
        }
        XCTAssertGreaterThan(count, 1500)
    }

    func testPicture() throws {
        typealias P = ChargePictureFit
        for c in try cases("picture") {
            let v = c.in
            func x(_ k: Int) -> Float { Self.pf(v[k]) }
            let actual: [String]
            switch v[0] {
            case "widthBox": actual = [Self.f(P.widthBox(x(1)))]
            case "text": actual = [Self.f(P.text(x(1), x(2), x(3), x(4)))]
            case "clean":
                let fit = P.clean(x(1), x(2), x(3), x(4), x(5), x(6), x(7), x(8))
                actual = [Self.fit(fit, x(1)), Self.fit(P.attached(fit, x(4)), x(1))]
            case "widgets": actual = [Self.fit(P.widgets(x(1), x(2), x(3), x(4), x(5), x(6)), x(1))]
            case "layerHeight": actual = [String(P.layerHeight(Int32(v[1])!))]
            case "atRest":
                let rest = P.atRest(shown: Self.bool(v[1]), visible: Self.bool(v[2]), revealing: Self.bool(v[3]), editing: Self.bool(v[4]), closed: Self.bool(v[5]))
                actual = [Self.b(rest), Self.b(P.unclipped(rest, true)), Self.b(P.unclipped(rest, false))]
            case "cable":
                let ends = P.cableEnd(x(1), x(2), x(3))
                actual = [Self.f(ends.0), Self.f(ends.1), Self.b(P.needsRoom(ends, x(4)))]
            case "growth": actual = [Self.f(P.growth(x(1), x(2)))]
            case "sizeGrowth": actual = [Self.f(P.sizeGrowth(x(1), x(2), x(3)))]
            case "wirePlace":
                let m = try XCTUnwrap(ChargeWireModels.forKey(v[1]))
                let p = ChargeWireModels.place(m, Int(v[2])!, x(3), x(4))
                actual = [Self.f(p.scale), Self.f(p.left), Self.f(p.top), Self.f(p.width(m)), Self.f(p.height(m))]
            case "foldedPlace":
                let m = try XCTUnwrap(ChargeFolded.forKey(v[1]))
                let p = ChargeFolded.place(m, Int(v[2])!, x(3), x(4))
                actual = [Self.f(p.scale), Self.f(p.left), Self.f(p.top), String(m.width), String(m.height), String(m.tyreY)]
            case "forKey":
                let key: String? = v[1] == "<null>" ? nil : v[1]
                actual = [ChargeWireModels.forKey(key).map { "\($0.key) \($0.width)x\($0.height)" } ?? "-", ChargeFolded.forKey(key)?.key ?? "-"]
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "picture \(v)")
        }
        XCTAssertEqual(ChargeWireModels.all().count, 2)
        XCTAssertEqual(ChargeFolded.all().count, 15)
    }

    func testShadeAndTrack() throws {
        typealias S = ChargePercentShade
        var tolerant = 0
        for c in try cases("shade") {
            let v = c.in
            let actual: [String]
            switch v[0] {
            case "shade":
                let size = Self.pf(v[1]), em = Self.pf(v[2])
                actual = [Self.floats(S.halo(100.5, 250.25, 300, size, em)), Self.floats(S.cutoffBox(100.5, 250.25, 300, size, em)), Self.f(S.cutoffRadius(size)),
                          Self.f(S.cutoffSigma(size)), Self.f(S.cutoffReach(size)), Self.f(S.percentLeft(size))]
            case "alpha":
                tolerant += 1
                actual = [Self.e(S.cutoffAlpha(Self.parseFloats(v[1]), Self.pf(v[2]), Self.pf(v[3]), Self.pd(v[4])!, Self.pd(v[5])!))]
            case "mask":
                actual = [S.cutoffMask(Self.parseFloats(v[1]), Self.pf(v[2]), Self.pf(v[3]), Self.pf(v[4]), Self.pf(v[5]), Int(v[6])!, Int(v[7])!)
                    .map(String.init).joined(separator: ",")]
            case "phi": tolerant += 1; actual = [Self.e(S.phi(Self.pd(v[1])!))]
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "shade \(v)")
        }
        XCTAssertGreaterThan(tolerant, 400)
        for c in try cases("track") {
            let v = c.in
            if v[0] == "track" {
                let w = Self.pf(v[1]), thick = Self.pf(v[2]), level = Self.pd(v[3])!
                expect(c.out, [Self.f(ChargeTrackShape.fillEnd(w, thick, level)), Self.f(ChargeTrackShape.tickAt(w, level))], "track \(v)")
            } else {
                expect(c.out, [Self.floats(ChargeTrackShape.tickSpan(Self.pf(v[1]), Self.pf(v[2]), Self.pf(v[3]), Self.pf(v[4])))], "tickSpan \(v)")
            }
        }
    }

    // MARK: The pill and the bar

    func testPill() throws {
        typealias K = ChargingPillKind
        for c in try cases("pill") {
            let v = c.in
            let actual: [String]
            switch v[0] {
            case "kind":
                let cause: ChargeSlowdown.Cause? = v[3] == "-" ? nil : ChargeSlowdown.Cause(rawValue: v[3])!
                let k = K.of(hasLimit: Self.bool(v[1]), slowed: Self.bool(v[2]), cause: cause)
                actual = [k.rawValue.uppercased(), k.glyph, Self.b(k.accent), String(k.base(dark: true), radix: 16), String(k.base(dark: false), radix: 16),
                          String(k.ink(dark: true), radix: 16), String(k.ink(dark: false), radix: 16), String(K.alpha(dark: true)), String(K.alpha(dark: false))]
            case "rungs":
                let k = K(rawValue: v[1].lowercased())!
                actual = k.rungs(batteryTempC: Self.pd(v[2]), fahrenheit: Self.bool(v[3]), normal: "Charging to your 80% limit")
            case "pick": actual = [String(K.pick(Self.parseFloats(v[1]), Self.pf(v[2])))]
            case "glyphPx": actual = [String(K.glyphPx(Self.pf(v[1])))]
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "pill \(v)")
        }
    }

    func testBarRules() throws {
        typealias B = ChargeBarDrag
        let allowed = [50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100], sparse = [60, 80, 100]
        var gates = 0
        for c in try cases("bar") {
            let v = c.in
            func x(_ k: Int) -> Float { Self.pf(v[k]) }
            let actual: [String]
            switch v[0] {
            case "kind":
                let limit = Self.pd(v[2])
                actual = [String(B.kind(limitControl: Self.bool(v[1]), limit: limit, alertsOffered: Self.bool(v[3]), alertOn: Self.bool(v[4]))), Self.b(B.validPercent(limit))]
            case "limitValues": actual = [B.limitValues(v[1] == "-" ? nil : Self.parseInts(v[1])).map(String.init).joined(separator: ",")]
            case "steps": actual = [B.steps(Int(v[1])!, Int(v[2])!, Int(v[3])!).map(String.init).joined(separator: ",")]
            case "x":
                let p = Self.pd(v[1])!
                actual = [Self.f(B.fraction(p)), Self.f(B.x(p, x(2), x(3), rtl: Self.bool(v[4])))]
            case "percentAt": actual = [Self.d(B.percentAt(x(1), x(2), x(3), rtl: Self.bool(v[4])))]
            case "snap": let p = Self.pd(v[1])!; actual = [String(B.snap(p, allowed)!), String(B.snap(p, sparse)!)]
            case "step":
                let value = Int(v[1])!, dir = Int(v[2])!
                actual = [String(B.step(value, dir, allowed)), String(B.step(value, dir, sparse)), String(B.step(value, dir, []))]
            case "labelShown": actual = [Self.f(B.labelShown(x(1), pending: Self.bool(v[2]), focused: Self.bool(v[3])))]
            case "spoken":
                actual = [B.spokenState(pending: Self.bool(v[1]), confirming: v[2] == "<null>" ? nil : v[2], note: v[3] == "<null>" ? nil : v[3])]
            case "overhang":
                actual = [Self.b(B.overhang(x(1), x(2), width: x(3), foot: x(4), bottom: x(5))), Self.b(B.overhang(-1, x(2), width: x(3), foot: x(4), bottom: x(5)))]
            case "gate":
                gates += 1
                var s = B.LimitState()
                s.service = Self.bool(v[1]); s.knownEncoding = Self.bool(v[2]); s.lab = Self.bool(v[3]); s.rule = Self.bool(v[4]); s.ready = Self.bool(v[5])
                s.busy = Self.bool(v[6]); s.fresh = Self.bool(v[7]); s.available = Self.bool(v[8]); s.parkedOnly = Self.bool(v[9])
                s.actual = v[10] == "-" ? nil : Int(v[10])!
                s.choices = Self.parseInts(v[11])
                let gate = B.limitGate(s, v[12] == "-" ? nil : Int(v[12])!)
                actual = [gate.rawValue]
                // Never past the gate with a value the control does not offer.
                if gate == .ok, let value = Int(v[12]) { XCTAssertTrue(B.limitValues(s.choices).contains(value)) }
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "bar \(v)")
        }
        XCTAssertEqual(gates, 700)
        XCTAssertNil(B.snap(50, []))
    }

    func testGesturesAndCommits() throws {
        typealias G = ChargeBarDrag.Gesture
        for c in try cases("gestures") {
            var g = G()
            var actual: [String] = []
            var expected = c.out
            for (index, op) in c.in.enumerated() {
                let p = op.split(separator: " ").map(String.init)
                func x(_ k: Int) -> Float { Float(p[k])! }
                var result: String
                switch p[0] {
                case "down":
                    result = Self.b(g.down(x(1), x(2), markX: x(3), barY: x(4), above: x(5), below: x(6), halfWidth: x(7), live: p[8] == "1", value: Int(p[9])!))
                case "move":
                    let choices = Self.parseInts(p[7])
                    result = String(g.move(x(1), x(2), slop: x(3), start: x(4), end: x(5), rtl: p[6] == "1", allowed: choices))
                    // Java throws on a drag whose choices emptied (snap of none); the port answers NOTHING and keeps its state.
                    if expected[index].hasPrefix("throws|") {
                        XCTAssertEqual(result, String(G.NOTHING))
                        expected[index] = result + expected[index].dropFirst("throws".count)
                    }
                case "up": result = Self.n(g.up())
                case "cancel": result = Self.b(g.cancel(fingerDown: p[1] == "1"))
                default: XCTFail(op); continue
                }
                actual.append(result + "|\(g.phase) \(g.startValue) \(g.value) \(Self.b(g.dragging)) \(Self.b(g.active))")
            }
            expect(expected, actual, "gesture \(c.in)")
        }
        for c in try cases("commits") {
            var m = ChargeBarDrag.Commit()
            var actual: [String] = []
            for op in c.in {
                let p = op.split(separator: " ").map(String.init)
                var result = ""
                switch p[0] {
                case "report": m.report(p[1] == "-" ? nil : Int(p[1])!)
                case "ask": m.ask(Int(p[1])!)
                case "accepted": m.accepted()
                case "refused": m.refused()
                case "resolve": result = String(m.resolve(inFlight: p[1] == "1", actual: p[2] == "-" ? nil : Int(p[2])!))
                default: XCTFail(op)
                }
                actual.append(result + "|\(m.phase) \(Self.n(m.confirmed)) \(Self.n(m.target)) \(Self.n(m.shown)) \(Self.b(m.pending))")
            }
            expect(c.out, actual, "commit \(c.in)")
        }
    }
}
