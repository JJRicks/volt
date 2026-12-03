// Replays the wire groups of ios/Parity/charging-views-v1.json (tests/ParityExportChargingViews.java): the cable's path
// and cells (ChargeWire), the pulses and landings over time, their modes, clock and schedule, the cells' light and the
// glow's rings (ChargeWirePulses), and each comet layer with every stroke and stamp it hands its sink (ChargeWireComet).
// The path's arc lengths go through hypot and the light through exp, cos, pow and log: those are "e" and "g" tokens,
// compared within 1e-8 (doubles) and 1e-6 (floats) relative. The pulses' timing, the cells' places and the colours'
// arithmetic are exact.
import Foundation
import XCTest
@testable import VoltKit

final class ChargeWireParityTests: XCTestCase {
    typealias T = ChargingViewsParityTests
    func cases(_ group: String) throws -> [(in: [String], out: [String])] {
        let list = try XCTUnwrap(try Parity.load("charging-views-v1.json")[group] as? [[String: Any]], group)
        return list.map { ($0["in"] as! [String], $0["out"] as! [String]) }
    }
    func expect(_ expected: [String], _ actual: [String], _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        if expected.count != actual.count || zip(expected, actual).contains(where: { !T.same($0, $1) }) {
            let first = zip(expected, actual).first { !T.same($0, $1) }
            XCTFail("\(context): \(expected.count) vs \(actual.count) lines; first difference \(String(describing: first))", file: file, line: line)
        }
    }
    static func hex(_ x: UInt32) -> String { String(x, radix: 16) }

    func testWire() throws {
        var wires: [Double: ChargeWire] = [:]
        func wire(_ token: String) -> ChargeWire {
            let ext = T.pd(token)!
            if let w = wires[ext] { return w }
            let w = ChargeWire(ChargeWireModels.UT5_MAX, ext: ext)
            wires[ext] = w
            return w
        }
        let plain = ChargeWire(ChargeWireModels.UT5_MAX)
        for c in try cases("wire") {
            let v = c.in
            let actual: [String]
            switch v[0] {
            case "path":
                let w = wire(v[1])
                actual = [T.e(w.ext), T.e(w.length), T.e(w.cableStart), T.e(w.step), String(w.count), String(w.cellCount), T.f(w.rx), T.f(w.ry), T.f(w.wall)]
            case "sample": let w = wire(v[1]), i = Int(v[2])!; actual = [T.g(w.xs[i]), T.g(w.ys[i])]
            case "at":
                let w = wire(v[1]), s = T.pd(v[2])!
                let p = w.point(s)
                actual = [T.g(p.0), T.g(p.1), T.g(w.xAt(s)), String(w.after(s))]
            case "cell": let i = Int(v[1])!; actual = [T.f(plain.cellX[i]), T.f(plain.cellY[i]), String(plain.cellRow[i]), String(plain.cellColumn[i])]
            case "row": actual = [T.f(plain.rowY[Int(v[1])!])]
            case "panel":
                actual = [T.d(plain.panelTop()), T.d(plain.panelBottom()), T.d(plain.panelRight()), T.d(plain.panelLeft(plain.panelTop())),
                          T.d(plain.panelLeft(500.25)), T.d(plain.panelLeft(plain.panelBottom()))]
            case "constants": actual = [T.d(ChargeWire.WALL), String(ChargeWire.HALF_COLUMNS)]
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "wire \(v)")
        }
    }

    static func state(_ s: ChargeWirePulses.State) -> String {
        var out = ""
        for i in 0..<s.pulses { out += "\(s.number[i]):\(T.d(s.progress[i])):\(s.mode[i]!.name)," }
        out += "/"
        for i in 0..<s.lands { out += "\(T.d(s.since[i])):\(s.landMode[i]!.name)," }
        return out
    }
    static func mode(_ name: String) -> ChargeWirePulses.Mode { name == "fast" ? ChargeWirePulses.FAST : ChargeWirePulses.STOCK }

    func testPulses() throws {
        typealias P = ChargeWirePulses
        var states = 0
        for c in try cases("pulses") {
            let v = c.in
            var actual: [String] = []
            switch v[0] {
            case "mode":
                let w = T.pd(v[1]), run = Int(v[2])!
                let running: P.Mode? = run == 0 ? nil : run == 1 ? P.STOCK : P.FAST
                actual = [P.mode(w).name, P.mode(running, w).name]
            case "modeFacts":
                let m = Self.mode(v[1])
                actual = [T.d(m.trip), T.d(m.period), T.d(m.trail), T.d(m.sweep), T.d(m.decay), T.e(m.peak), T.d(m.onCable())]
            case "timeScale": actual = [T.d(P.timeScale(T.pf(v[1])))]
            case "curves":
                let x = T.pd(v[1])!
                actual = [T.e(P.landing(x, 0.42)), T.d(P.easeIn(x)), x >= 0 && x <= 1 ? T.e(P.easeOut(x, 1.25)) : "-", T.d(P.headVisible(x)), T.d(P.head(1734.5, x))]
            case "slot": actual = [String(P.slot(Int64(v[1])!))]
            case "trail": actual = [T.d(P.trail(1734.5, Self.mode(v[1])))]
            case "state":
                states += 1
                let m = Self.mode(v[1])
                var st = P.State()
                var levels = [Float](repeating: 0, count: ChargeWire.HALF_COLUMNS)
                P.state(T.pd(v[2])!, m, &st)
                let energy = P.cells(st, m, &levels)
                actual = [Self.state(st), T.e(energy), levels.map(T.g).joined(separator: ",")]
            case "glow":
                var half = [Double](repeating: 0, count: P.GLOW_Z.count), profile = half, alpha = half
                let n = P.glowRings(T.pd(v[1])!, T.pd(v[2])!, &half, &profile)
                actual = [String(n)] + (0..<n).map { "\(T.d(half[$0])) \(T.e(profile[$0]))" }
                for peak in [0, 0.46, 1, 3] {
                    P.glowAlphas(peak, profile, n, &alpha)
                    actual.append((0..<n).map { T.e(alpha[$0]) }.joined(separator: " "))
                }
            case let op where op.hasPrefix("start"):
                var clock = P.Clock()
                for o in v {
                    let p = o.split(separator: " ").map(String.init)
                    if p[0] == "start" { clock.start(Int64(p[1])!, Float(p[2])!) } else if p[0] == "rescale" { clock.rescale(Int64(p[1])!, Float(p[2])!) }
                    actual.append("\(T.d(clock.seconds(Int64(p[1])!))) \(T.d(clock.divisor))")
                }
            case let op where op.hasPrefix("follow"):
                var sched = P.Schedule()
                var st = P.State()
                for o in v {
                    let p = o.split(separator: " ").map(String.init)
                    if p[0] == "follow" { actual.append(sched.follow(p[1] == "-" ? nil : Double(p[1])!, Double(p[2])!).name) }
                    else if p[0] == "reset" { sched.reset(); actual.append(sched.current?.name ?? "null") }
                    else { sched.state(Double(p[1])!, &st); actual.append(Self.state(st)) }
                }
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "pulses \(v.prefix(3))")
        }
        XCTAssertGreaterThan(states, 100)
    }

    final class Recorder: ChargeWireCometSink {
        var calls: [String] = []
        func piece(_ s0: Double, _ s1: Double, _ argb: UInt32, _ width: Float) { calls.append("p \(T.e(s0)) \(T.e(s1)) \(ChargeWireParityTests.hex(argb)) \(T.f(width))") }
        func cap(_ s: Double, _ argb: UInt32, _ radius: Float) { calls.append("c \(T.e(s)) \(ChargeWireParityTests.hex(argb)) \(T.f(radius))") }
        func glow(_ s: Double, _ layer: Int, _ alpha: Float) { calls.append("g \(T.e(s)) \(layer) \(T.g(alpha))") }
    }

    func testComet() throws {
        let palettes: [[UInt32]] = [[0xff22c55e, 0xff16a34a, 0xffbbf7d0, 0xff4ade80, 0xfff0fdf4], [0xff15803d, 0xff166534, 0xff86efac, 0xff22c55e, 0xffffffff]]
        let shares: [Float] = [1, 0.6]
        let comets = (0..<2).map { i in
            ChargeWireComet(cableWidth: 7.6, glowGreen: palettes[i][0], litCable: palettes[i][1], bodyHead: palettes[i][2], bodyTail: palettes[i][3],
                            core: palettes[i][4], glowShare: shares[i])
        }
        let w = ChargeWire(ChargeWireModels.UT5_MAX)
        var draws = 0
        for c in try cases("comet") {
            let v = c.in
            var actual: [String] = []
            switch v[0] {
            case "layer":
                let layer = comets[Int(v[1])!].layers[Int(v[2])!]
                actual = [T.b(layer.glow), T.b(layer.head), T.f(layer.width), T.d(layer.length), String(layer.pieces), layer.colors.map(Self.hex).joined(separator: ","),
                          String(layer.rings), T.e(layer.sigma), T.e(layer.radius), T.e(layer.spacing), T.e(layer.centre)]
                var r = 0.0
                while r <= 40 { actual.append(T.e(layer.stamp(r))); r += 3.7 }
                var t = -0.1
                while t <= 1.1 { actual.append(T.g(layer.stampAlpha(t))); t += 0.0625 }
                var u = -0.05
                while u <= 1.05 { actual.append(Self.hex(layer.colorAt(u))); u += 0.07 }
            case "stamp":
                let pi = Int(v[1])!
                let pixels = ChargeWireComet.stampPixels(comets[pi].layers[Int(v[2])!], palettes[pi][0], 12)
                actual = [pixels.map { String(Int32(bitPattern: $0)) }.joined(separator: ",")]
            case "draw":
                draws += 1
                let m = Self.mode(v[2])
                var st = ChargeWirePulses.State()
                ChargeWirePulses.state(T.pd(v[3])!, m, &st)
                let rec = Recorder()
                let drawn = comets[Int(v[1])!].draw(w, st, m, T.pd(v[4])!, T.pd(v[5])!, rec)
                actual = [String(drawn)] + rec.calls
            case "fadeAt": actual = [T.d(ChargeWireComet.fadeAt(T.pd(v[1])!, 1200, 1500))]
            case "mix":
                let t = T.pf(v[1])
                actual = [Self.hex(ChargeWireComet.mix(0xff102030, 0x80ffeedd, t)), Self.hex(ChargeWireComet.withAlpha(0x12345678, Int(Int32(t * 300)) - 20))]
            default: XCTFail("\(v)"); continue
            }
            expect(c.out, actual, "comet \(v)")
        }
        XCTAssertEqual(draws, 40)
    }
}
