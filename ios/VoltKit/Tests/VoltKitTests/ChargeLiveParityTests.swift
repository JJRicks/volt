// Replays the Live charging groups of ios/Parity/charging-views-v1.json (tests/ParityExportChargingViews.java): the live
// card (ChargeLiveState) and its bar (ChargeLiveUpdate) over a grid of readings, the reposts' pace, the dial's number,
// the paused recording's words, the hold's rules, and scripted charges on a scripted clock (to the limit, an unplug, a
// gap, a schedule's pause, a lost link, Stops, a restart, the time limit) with the hold, the card and the bar after every
// step. Every value is compared exactly. The clock is "@" and the wall time in whole minutes, on both sides.
import Foundation
import XCTest
@testable import VoltKit

final class ChargeLiveParityTests: XCTestCase {
    typealias T = ChargingViewsParityTests
    static func clock(_ wall: Int64) -> String { "@" + String(JavaMath.floorDiv(wall, 60_000)) }
    static func s(_ x: String?) -> String { x ?? "<null>" }
    static func n(_ x: Int?) -> String { x.map(String.init) ?? "-" }

    static func card(_ s: ChargeLiveState) -> String {
        [s.kind.rawValue, s.title, s.text, Self.s(s.subText), Self.s(s.publicTitle), Self.s(s.publicText), Self.s(s.publicSubText), String(s.progress),
         String(s.max), n(s.watts), s.detail.id, n(s.percent), n(s.dialPercent), s.dialTitle, Self.s(s.finish)].joined(separator: "|")
    }
    static func update(_ u: ChargeLiveUpdate) -> String {
        var out = ""
        for g in u.segments { out += "\(g.length):\(g.role.rawValue)," }
        out += "/"
        for p in u.points { out += "\(p.position):\(p.role.rawValue)," }
        return out + "|\(u.progress)|\(T.b(u.indeterminate))|\(s(u.shortCritical))"
    }
    static func input(_ p: [String]) -> ChargeLiveState.Input {
        var i = ChargeLiveState.Input()
        i.percent = p[0] == "-" ? nil : Int(p[0])!
        i.percentStale = p[1] == "1"
        i.limit = p[2] == "-" ? nil : Int(p[2])!
        i.minutesLeft = T.pd(p[3])
        i.watts = T.pd(p[4])
        i.waiting = p[5] == "1"
        i.startWallMs = Int64(p[6])!
        i.doneByWallMs = Int64(p[7])!
        i.reconnecting = p[8] == "1"
        i.scooter = p[9] == "<null>" ? nil : p[9]
        i.detail = ChargeLiveState.Detail.of(p[10])
        i.nowWall = Int64(p[11])!
        return i
    }
    func cases(_ group: String) throws -> [(in: [String], out: [String])] {
        let list = try XCTUnwrap(try Parity.load("charging-views-v1.json")[group] as? [[String: Any]], group)
        return list.map { ($0["in"] as! [String], $0["out"] as! [String]) }
    }

    func testCards() throws {
        let all = try cases("liveCards")
        XCTAssertEqual(all.count, 1920)
        for c in all {
            let state = ChargeLiveState.of(Self.input(c.in), clock: Self.clock)
            let alert: Int? = c.out[3] == "-" ? nil : Int(c.out[3])!
            let actual = [Self.card(state), Self.update(ChargeLiveUpdate.of(state, alertAt: alert)), Self.update(ChargeLiveUpdate.of(state, alertAt: alert, chip: .finish)),
                          Self.n(alert), "[" + state.dedupeKey.joined(separator: ", ") + "]"]
            XCTAssertEqual(actual, c.out, "\(c.in)")
        }
    }

    func testRules() throws {
        for c in try cases("liveRules") {
            let v = c.in
            let actual: [String]
            switch v[0] {
            case "of":
                let id: String? = v[1] == "<null>" ? nil : v[1]
                actual = [ChargeLiveState.Detail.of(id).id, ChargeLiveState.Chip.of(id).id]
            case "finishAt": actual = [String(ChargeLiveHold.finishAt(v[1] == "-" ? nil : Int(v[1])!))]
            case "cardShown":
                let b = v.dropFirst().map { $0 == "1" }
                actual = [T.b(ChargeLiveHold.cardShown(chargeRecording: b[0], scheduleTest: b[1], rideOrSaving: b[2], measuring: b[3], alarm: b[4], alertWatch: b[5], hold: b[6]))]
            case "announced":
                actual = [T.b(ChargeLiveHold.alreadyAnnounced(fullAlert: v[1] == "1", chargeAlert: v[2] == "1", alertLevel: Int(v[3])!, doneLevel: Int(v[4])!,
                                                              sameScooter: v[5] == "1", thisCharge: v[6] == "1", showing: v[7] == "1"))]
            case "recordingStopped":
                actual = [T.b(ChargeLiveUpdate.recordingStopped(chargerPaused: v[1] == "1", schedulePaused: v[2] == "1", kind: ChargeLiveState.Kind(rawValue: v[3])!))]
            case "words":
                let state = ChargeLiveState.of(Self.input(Array(v.dropFirst(3))), clock: Self.clock)
                let w = ChargeLiveUpdate.words(state, recordingStopped: v[1] == "1", recordingTitle: "Charge recording is active",
                                               levelTitle: v[2] == "1" ? ChargeLiveUpdate.recordingLevelTitle : nil, recordingStatus: "Stock charger · charger stopped")
                actual = [w.title, w.text, Self.s(w.publicTitle), Self.s(w.publicText)]
            case "labels": actual = [ChargeLiveState.actionLabel(), ChargeLiveState.estimatingText(), ChargeLiveUpdate.recordingLevelTitle(64)]
            case "dial":
                let fit = ChargeLiveState.dialFit(v[1], v[2], size: T.pf(v[3]), floor: T.pf(v[4]), room: T.pf(v[5])) { text in
                    text.utf16.reduce(0.0) { $0 + ($1 == 0x20 ? 4 : 7) }
                }
                actual = [fit.text, T.f(fit.size)]
            default:
                // Reposts scripts.
                var r = ChargeLiveState.Reposts()
                var outs: [String] = []
                for op in v {
                    let p = op.split(separator: " ").map(String.init)
                    if p[0] == "reset" { r.reset(); outs.append(""); continue }
                    let now = Int64(p[1])!
                    let none = p[2] == "-" && p[0] == "post" && p[4] == "-"
                    let state: ChargeLiveState? = none ? nil : ChargeLiveState.of(Self.input([p[2], "0", p[3], T.d(30), p[4] == "-" ? "-" : T.d(Double(p[4])!), "0", "0", "0",
                                                                                             "0", "Blue", "details", "1800000000000"]), clock: Self.clock)
                    if p[0] == "post" { r.posted(state, now); outs.append("") } else { outs.append(T.b(r.due(state!, now))) }
                }
                actual = outs
            }
            XCTAssertEqual(actual, c.out, "\(v)")
        }
    }

    static func hold(_ h: ChargeLiveHold, _ now: Int64) -> String {
        let stops = h.stopped(now).map { "\($0.profile):\($0.best):\($0.ageMs)," }.joined()
        return "\(T.b(h.active)) \(T.b(h.reconnecting)) \(h.deadline) \(h.nextCheck) \(stops)"
    }

    func testScripts() throws {
        let scripts = try cases("liveScripts")
        XCTAssertEqual(scripts.count, 9)
        for c in scripts {
            let h = ChargeLiveHold()
            var actual: [String] = []
            var last: Int64 = 0
            for op in c.in {
                let p = op.split(separator: " ").map(String.init)
                var result = ""
                let now: Int64 = p.count > 1 && p[0] != "opened" && p[0] != "restore" ? Int64(p[1])! : p[0] == "restore" ? Int64(p[4])! : last
                last = now
                switch p[0] {
                case "leave", "step":
                    let f = ChargeLiveHold.Facts(enabled: p[2] == "1", connected: p[3] == "1", charging: p[4] == "-" ? nil : p[4] == "1", scheduled: p[5] == "1",
                                                 percent: p[6] == "-" ? nil : Int(p[6])!, limit: p[7] == "-" ? nil : Int(p[7])!, profile: p[8])
                    result = p[0] == "leave" ? T.b(h.leave(now, f)) : h.step(now, f).rawValue
                    var i = ChargeLiveState.Input()
                    i.percent = f.percent; i.limit = f.limit; i.minutesLeft = p[9] == "-" ? nil : Double(p[9])!
                    i.watts = p[10] == "-" ? nil : Double(p[10])!; i.waiting = f.scheduled && f.charging != true
                    i.startWallMs = i.waiting ? 1_800_000_000_000 + 1_200_000 : 0; i.reconnecting = h.reconnecting; i.scooter = "Blue"
                    i.nowWall = 1_800_000_000_000 + now
                    let state = ChargeLiveState.of(i, clock: Self.clock)
                    result += "|" + Self.card(state) + "|" + Self.update(ChargeLiveUpdate.of(state, alertAt: nil, chip: .finish))
                case "shown": h.shown()
                case "opened": h.opened(p[1])
                case "stop": h.stop(p[2] == "-" ? nil : Int(p[2])!, profile: p[3], nowMono: now)
                case "restore": h.restoreStopped(p[1] == "-" ? nil : p[1], best: Int(p[2])!, ageMs: Int64(p[3])!, nowMono: now)
                case "stopped": break
                default: XCTFail(op)
                }
                actual.append(result + "#" + Self.hold(h, now))
            }
            XCTAssertEqual(actual, c.out, "\(c.in)")
        }
    }
}
